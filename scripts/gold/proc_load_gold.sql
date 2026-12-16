/*
=============================================================
 Stored Procedure: Load Gold Layer
=============================================================
 Rebuilds the whole star schema from Silver (full refresh):
   1. Empty the fact, then the dimensions (foreign-key order)
   2. Load dimensions: date, weather, station, bike type, rider type
   3. Load the fact, looking up every surrogate key

 Everything runs in ONE transaction: if any step fails, Gold rolls
 back to its previous state instead of being left half-built.

 Usage:
   EXEC gold.load_gold;
=============================================================
*/

USE ChicagoBikeShareDW;
GO

CREATE OR ALTER PROCEDURE gold.load_gold
AS
BEGIN
    SET NOCOUNT ON;
    SET DATEFIRST 7;   -- US default; day_of_week_num below does not depend on it anyway

    DECLARE @start DATETIME2 = SYSDATETIME();
    DECLARE @n_date INT, @n_weather INT, @n_station INT, @n_bike INT, @n_rider INT, @n_fact INT;
    DECLARE @first_date DATE, @last_date DATE;

    BEGIN TRY
        BEGIN TRANSACTION;
        PRINT '================ Loading Gold Layer ================';

        -- ---------------------------------------------------------
        -- Step 1: empty tables (fact first, because of foreign keys)
        -- ---------------------------------------------------------
        TRUNCATE TABLE gold.fact_trips;
        DELETE FROM gold.dim_date;
        DELETE FROM gold.dim_weather;
        DELETE FROM gold.dim_station;
        DELETE FROM gold.dim_bike_type;
        DELETE FROM gold.dim_rider_type;

        -- ---------------------------------------------------------
        -- Step 2a: dim_date - every day of every year that has trips
        -- ---------------------------------------------------------
        SELECT @first_date = DATEFROMPARTS(YEAR(MIN(ride_date)), 1, 1),
               @last_date  = DATEFROMPARTS(YEAR(MAX(ride_date)), 12, 31)
        FROM silver.divvy_trips;

        -- US federal holidays 2025 (add rows here when new years are loaded)
        DECLARE @holidays TABLE (holiday_date DATE PRIMARY KEY, holiday_name NVARCHAR(50));
        INSERT INTO @holidays VALUES
            ('2025-01-01', 'New Year''s Day'),
            ('2025-01-20', 'Martin Luther King Jr. Day'),
            ('2025-02-17', 'Presidents'' Day'),
            ('2025-05-26', 'Memorial Day'),
            ('2025-06-19', 'Juneteenth'),
            ('2025-07-04', 'Independence Day'),
            ('2025-09-01', 'Labor Day'),
            ('2025-10-13', 'Columbus Day'),
            ('2025-11-11', 'Veterans Day'),
            ('2025-11-27', 'Thanksgiving Day'),
            ('2025-12-25', 'Christmas Day');

        INSERT INTO gold.dim_date (
            date_key, full_date, [year], [quarter], month_num, month_name, week_of_year,
            day_of_week_num, day_name, is_weekend, is_holiday, holiday_name, season)
        SELECT
            YEAR(d.dt) * 10000 + MONTH(d.dt) * 100 + DAY(d.dt),
            d.dt,
            YEAR(d.dt),
            DATEPART(QUARTER, d.dt),
            MONTH(d.dt),
            DATENAME(MONTH, d.dt),
            DATEPART(ISO_WEEK, d.dt),
            dw.dow,
            DATENAME(WEEKDAY, d.dt),
            CASE WHEN dw.dow IN (6, 7) THEN 1 ELSE 0 END,
            CASE WHEN h.holiday_date IS NOT NULL THEN 1 ELSE 0 END,
            COALESCE(h.holiday_name, 'n/a'),
            CASE WHEN MONTH(d.dt) IN (12, 1, 2) THEN 'Winter'
                 WHEN MONTH(d.dt) IN (3, 4, 5)  THEN 'Spring'
                 WHEN MONTH(d.dt) IN (6, 7, 8)  THEN 'Summer'
                 ELSE 'Fall' END
        FROM GENERATE_SERIES(0, DATEDIFF(DAY, @first_date, @last_date)) gs
        CROSS APPLY (SELECT DATEADD(DAY, gs.value, @first_date) AS dt) d
        -- Monday = 1 ... Sunday = 7, whatever the server's DATEFIRST setting
        CROSS APPLY (SELECT (DATEPART(WEEKDAY, d.dt) + @@DATEFIRST - 2) % 7 + 1 AS dow) dw
        LEFT JOIN @holidays h ON h.holiday_date = d.dt;
        SET @n_date = @@ROWCOUNT;

        -- ---------------------------------------------------------
        -- Step 2b: dim_weather - one row per day
        -- ---------------------------------------------------------
        INSERT INTO gold.dim_weather (
            weather_key, weather_date, temp_max_c, temp_min_c, temp_avg_c,
            precipitation_mm, snowfall_mm, snow_depth_mm, wind_speed_kmh,
            weather_condition, temp_category)
        SELECT
            YEAR(weather_date) * 10000 + MONTH(weather_date) * 100 + DAY(weather_date),
            weather_date, temp_max_c, temp_min_c, temp_avg_c,
            precipitation_mm, snowfall_mm, snow_depth_mm, wind_speed_kmh,
            weather_condition, temp_category
        FROM silver.noaa_weather;
        SET @n_weather = @@ROWCOUNT;

        -- ---------------------------------------------------------
        -- Step 2c: dim_station - one row per station_id
        --   name   = the name used most often for that id
        --   coords = average of classic-bike trips (they always dock at
        --            the station); fall back to all trips if none
        -- ---------------------------------------------------------
        WITH stops AS (
            SELECT start_station_id AS station_id, start_station_name AS station_name,
                   bike_type, start_lat AS lat, start_lng AS lng
            FROM silver.divvy_trips
            UNION ALL
            SELECT end_station_id, end_station_name, bike_type, end_lat, end_lng
            FROM silver.divvy_trips
        ),
        names AS (
            SELECT station_id, station_name,
                   ROW_NUMBER() OVER (PARTITION BY station_id
                                      ORDER BY COUNT(*) DESC, station_name) AS rn
            FROM stops
            WHERE station_id <> 'n/a'
            GROUP BY station_id, station_name
        ),
        coords AS (
            SELECT station_id,
                   AVG(CASE WHEN bike_type = 'Classic' THEN lat END) AS classic_lat,
                   AVG(CASE WHEN bike_type = 'Classic' THEN lng END) AS classic_lng,
                   AVG(lat) AS all_lat,
                   AVG(lng) AS all_lng
            FROM stops
            WHERE station_id <> 'n/a'
            GROUP BY station_id
        )
        INSERT INTO gold.dim_station (station_key, station_id, station_name, latitude, longitude, is_dockless)
        SELECT
            ROW_NUMBER() OVER (ORDER BY n.station_id),
            n.station_id,
            n.station_name,
            CAST(COALESCE(c.classic_lat, c.all_lat) AS DECIMAL(9,6)),
            CAST(COALESCE(c.classic_lng, c.all_lng) AS DECIMAL(9,6)),
            0
        FROM names n
        JOIN coords c ON c.station_id = n.station_id
        WHERE n.rn = 1;
        SET @n_station = @@ROWCOUNT;

        -- Special row for dockless e-bike trips (key 0)
        INSERT INTO gold.dim_station (station_key, station_id, station_name, latitude, longitude, is_dockless)
        VALUES (0, 'n/a', 'No Station (Dockless)', NULL, NULL, 1);
        SET @n_station += 1;

        -- ---------------------------------------------------------
        -- Step 2d: small dimensions
        -- ---------------------------------------------------------
        INSERT INTO gold.dim_bike_type (bike_type_key, bike_type)
        SELECT ROW_NUMBER() OVER (ORDER BY bike_type), bike_type
        FROM (SELECT DISTINCT bike_type FROM silver.divvy_trips) b;
        SET @n_bike = @@ROWCOUNT;

        INSERT INTO gold.dim_rider_type (rider_type_key, rider_type, [description])
        SELECT ROW_NUMBER() OVER (ORDER BY rider_type), rider_type,
               CASE rider_type
                   WHEN 'Member' THEN 'Annual membership holder'
                   WHEN 'Casual' THEN 'Single-ride or day-pass customer'
                   ELSE 'n/a'
               END
        FROM (SELECT DISTINCT rider_type FROM silver.divvy_trips) r;
        SET @n_rider = @@ROWCOUNT;

        -- ---------------------------------------------------------
        -- Step 3: fact_trips - look up every surrogate key.
        -- Key columns are NOT NULL, so a failed lookup stops the load
        -- with an error instead of silently dropping trips.
        -- ---------------------------------------------------------
        INSERT INTO gold.fact_trips WITH (TABLOCK) (
            ride_id, date_key, weather_key, start_station_key, end_station_key,
            bike_type_key, rider_type_key, started_at, ended_at, start_hour,
            duration_min, distance_km)
        SELECT
            t.ride_id,
            d.date_key,
            w.weather_key,
            ss.station_key,
            es.station_key,
            bt.bike_type_key,
            rt.rider_type_key,
            t.started_at,
            t.ended_at,
            t.start_hour,
            t.duration_min,
            t.distance_km
        FROM silver.divvy_trips t
        LEFT JOIN gold.dim_date       d  ON d.full_date     = t.ride_date
        LEFT JOIN gold.dim_weather    w  ON w.weather_date  = t.ride_date
        LEFT JOIN gold.dim_station    ss ON ss.station_id   = t.start_station_id
        LEFT JOIN gold.dim_station    es ON es.station_id   = t.end_station_id
        LEFT JOIN gold.dim_bike_type  bt ON bt.bike_type    = t.bike_type
        LEFT JOIN gold.dim_rider_type rt ON rt.rider_type   = t.rider_type;
        SET @n_fact = @@ROWCOUNT;

        COMMIT TRANSACTION;

        -- Log after commit so the log reflects what is actually in Gold
        INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status)
        VALUES ('gold', 'dim_date',       @start, SYSDATETIME(), @n_date,    'SUCCESS'),
               ('gold', 'dim_weather',    @start, SYSDATETIME(), @n_weather, 'SUCCESS'),
               ('gold', 'dim_station',    @start, SYSDATETIME(), @n_station, 'SUCCESS'),
               ('gold', 'dim_bike_type',  @start, SYSDATETIME(), @n_bike,    'SUCCESS'),
               ('gold', 'dim_rider_type', @start, SYSDATETIME(), @n_rider,   'SUCCESS'),
               ('gold', 'fact_trips',     @start, SYSDATETIME(), @n_fact,    'SUCCESS');

        PRINT '>> dim_date:       ' + CAST(@n_date    AS NVARCHAR) + ' rows';
        PRINT '>> dim_weather:    ' + CAST(@n_weather AS NVARCHAR) + ' rows';
        PRINT '>> dim_station:    ' + CAST(@n_station AS NVARCHAR) + ' rows';
        PRINT '>> dim_bike_type:  ' + CAST(@n_bike    AS NVARCHAR) + ' rows';
        PRINT '>> dim_rider_type: ' + CAST(@n_rider   AS NVARCHAR) + ' rows';
        PRINT '>> fact_trips:     ' + CAST(@n_fact    AS NVARCHAR) + ' rows';
        PRINT '================ Gold Layer Complete ================';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status, error_message)
        VALUES ('gold', 'load_gold', @start, SYSDATETIME(), 0, 'FAILED', ERROR_MESSAGE());
        PRINT '!! Gold load failed: ' + ERROR_MESSAGE();
    END CATCH;
END;
GO
