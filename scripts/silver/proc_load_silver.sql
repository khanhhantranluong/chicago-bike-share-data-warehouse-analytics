/*
=============================================================
 Stored Procedures: Load Silver Layer
=============================================================
 silver.load_trips    - incremental: cleans each Bronze file that Silver
                        has not processed yet; bad rows go to the rejected table
 silver.load_weather  - full reload: converts NOAA data to metric + categories
 silver.load_silver   - runs both

 Usage:
   EXEC silver.load_silver;
   SELECT reject_reason, COUNT(*) FROM silver.divvy_trips_rejected GROUP BY reject_reason;

 Data quality rules for trips (checked in this order, first match wins):
   1. Missing ride_id
   2. Invalid timestamp          - started_at / ended_at cannot be converted
   3. Duplicate ride_id          - already in Silver, or repeated in the same file
   4. Before analysis period     - started before @analysis_start
   5. Negative duration          - ended before it started
   6. Under 1 minute             - false starts / re-docks
   7. Over 24 hours              - lost or stolen bikes, system errors
   8. Missing coordinates
   9. Outside service area       - coordinates outside the Chicago-area box
  10. Unknown bike type / Unknown rider type
=============================================================
*/

USE ChicagoBikeShareDW;
GO

CREATE OR ALTER PROCEDURE silver.load_trips
    @analysis_start DATE = '2025-01-01'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @file NVARCHAR(100), @start DATETIME2, @accepted INT, @rejected INT;

    -- Files that Bronze has loaded but Silver has not processed yet
    DECLARE file_cursor CURSOR LOCAL FAST_FORWARD FOR
        SELECT b.file_name
        FROM meta.loaded_files b
        WHERE NOT EXISTS (SELECT 1 FROM meta.silver_loaded_files s WHERE s.file_name = b.file_name)
        ORDER BY b.file_name;

    OPEN file_cursor;
    FETCH NEXT FROM file_cursor INTO @file;

    WHILE @@FETCH_STATUS = 0
    BEGIN
        SET @start = SYSDATETIME();
        BEGIN TRY
            BEGIN TRANSACTION;

            -- Step 1: convert text to proper types into a temp table
            -- NULLIF(TRIM(x), '') matters: SQL Server converts an empty string to 0 (numbers)
            -- or 1900-01-01 (dates) instead of NULL, which would hide missing values.
            IF OBJECT_ID('tempdb..#batch') IS NOT NULL DROP TABLE #batch;

            SELECT
                b.*,
                TRY_CONVERT(DATETIME2(3), NULLIF(TRIM(b.started_at), '')) AS st,
                TRY_CONVERT(DATETIME2(3), NULLIF(TRIM(b.ended_at), ''))   AS en,
                TRY_CONVERT(FLOAT, NULLIF(TRIM(b.start_lat), ''))         AS slat,
                TRY_CONVERT(FLOAT, NULLIF(TRIM(b.start_lng), ''))         AS slng,
                TRY_CONVERT(FLOAT, NULLIF(TRIM(b.end_lat), ''))           AS elat,
                TRY_CONVERT(FLOAT, NULLIF(TRIM(b.end_lng), ''))           AS elng,
                CASE LOWER(TRIM(b.rideable_type))
                    WHEN 'classic_bike'  THEN 'Classic'
                    WHEN 'electric_bike' THEN 'Electric'
                END AS bike_type_clean,
                CASE LOWER(TRIM(b.member_casual))
                    WHEN 'member' THEN 'Member'
                    WHEN 'casual' THEN 'Casual'
                END AS rider_type_clean,
                ROW_NUMBER() OVER (PARTITION BY b.ride_id ORDER BY b.started_at) AS rn,
                CAST(NULL AS NVARCHAR(100)) AS reject_reason
            INTO #batch
            FROM bronze.divvy_trips b
            WHERE b.source_file = @file;

            -- Step 2: apply the data quality rules
            UPDATE b
            SET reject_reason = CASE
                WHEN NULLIF(TRIM(ride_id), '') IS NULL                    THEN 'Missing ride_id'
                WHEN st IS NULL OR en IS NULL                             THEN 'Invalid timestamp'
                WHEN rn > 1
                  OR EXISTS (SELECT 1 FROM silver.divvy_trips s WHERE s.ride_id = b.ride_id)
                                                                          THEN 'Duplicate ride_id'
                WHEN st < @analysis_start                                 THEN 'Before analysis period'
                WHEN en < st                                              THEN 'Negative duration'
                WHEN DATEDIFF(SECOND, st, en) < 60                        THEN 'Under 1 minute'
                WHEN DATEDIFF(SECOND, st, en) > 86400                     THEN 'Over 24 hours'
                WHEN slat IS NULL OR slng IS NULL OR elat IS NULL OR elng IS NULL
                                                                          THEN 'Missing coordinates'
                WHEN slat NOT BETWEEN 41.60 AND 42.10 OR elat NOT BETWEEN 41.60 AND 42.10
                  OR slng NOT BETWEEN -88.00 AND -87.50 OR elng NOT BETWEEN -88.00 AND -87.50
                                                                          THEN 'Outside service area'
                WHEN bike_type_clean IS NULL                              THEN 'Unknown bike type'
                WHEN rider_type_clean IS NULL                             THEN 'Unknown rider type'
            END
            FROM #batch b;

            -- Step 3: valid rows -> silver.divvy_trips (cleaned + derived columns)
            INSERT INTO silver.divvy_trips (
                ride_id, bike_type, rider_type, started_at, ended_at,
                ride_date, start_hour, duration_min,
                start_station_id, start_station_name, end_station_id, end_station_name,
                start_lat, start_lng, end_lat, end_lng, distance_km, source_file)
            SELECT
                TRIM(ride_id),
                bike_type_clean,
                rider_type_clean,
                st,
                en,
                CAST(st AS DATE),
                DATEPART(HOUR, st),
                CAST(DATEDIFF(SECOND, st, en) / 60.0 AS DECIMAL(10,2)),
                -- Station cleaning: trim spaces, drop '*' and ' (Temp)' markers,
                -- label missing stations (dockless e-bikes) instead of leaving NULL
                COALESCE(NULLIF(TRIM(start_station_id), ''), 'n/a'),
                COALESCE(NULLIF(TRIM(REPLACE(REPLACE(start_station_name, ' (Temp)', ''), '*', '')), ''),
                         'No Station (Dockless)'),
                COALESCE(NULLIF(TRIM(end_station_id), ''), 'n/a'),
                COALESCE(NULLIF(TRIM(REPLACE(REPLACE(end_station_name, ' (Temp)', ''), '*', '')), ''),
                         'No Station (Dockless)'),
                CAST(slat AS DECIMAL(9,6)),
                CAST(slng AS DECIMAL(9,6)),
                CAST(elat AS DECIMAL(9,6)),
                CAST(elng AS DECIMAL(9,6)),
                -- Haversine formula: straight-line distance between start and end (km)
                CAST(6371 * 2 * ASIN(SQRT(
                      POWER(SIN(RADIANS(elat - slat) / 2), 2)
                    + COS(RADIANS(slat)) * COS(RADIANS(elat))
                    * POWER(SIN(RADIANS(elng - slng) / 2), 2)
                )) AS DECIMAL(8,3)),
                source_file
            FROM #batch
            WHERE reject_reason IS NULL;
            SET @accepted = @@ROWCOUNT;

            -- Step 4: invalid rows -> silver.divvy_trips_rejected
            INSERT INTO silver.divvy_trips_rejected (
                ride_id, rideable_type, member_casual, started_at, ended_at,
                start_lat, start_lng, end_lat, end_lng, reject_reason, source_file)
            SELECT ride_id, rideable_type, member_casual, started_at, ended_at,
                   start_lat, start_lng, end_lat, end_lng, reject_reason, source_file
            FROM #batch
            WHERE reject_reason IS NOT NULL;
            SET @rejected = @@ROWCOUNT;

            -- Step 5: mark the file as processed and log it
            INSERT INTO meta.silver_loaded_files (file_name, rows_accepted, rows_rejected)
            VALUES (@file, @accepted, @rejected);

            COMMIT TRANSACTION;

            INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status)
            VALUES ('silver', @file, @start, SYSDATETIME(), @accepted, 'SUCCESS');
            PRINT '>> ' + @file + ': ' + CAST(@accepted AS NVARCHAR) + ' accepted, '
                        + CAST(@rejected AS NVARCHAR) + ' rejected';
        END TRY
        BEGIN CATCH
            IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;   -- undo the partial load of this file
            INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status, error_message)
            VALUES ('silver', @file, @start, SYSDATETIME(), 0, 'FAILED', ERROR_MESSAGE());
            PRINT '!! Failed ' + @file + ': ' + ERROR_MESSAGE();
        END CATCH;

        FETCH NEXT FROM file_cursor INTO @file;
    END;

    CLOSE file_cursor;
    DEALLOCATE file_cursor;
END;
GO

CREATE OR ALTER PROCEDURE silver.load_weather
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME();
    DECLARE @rows INT;

    BEGIN TRY
        TRUNCATE TABLE silver.noaa_weather;

        INSERT INTO silver.noaa_weather (
            weather_date, station_id, station_name,
            temp_max_c, temp_min_c, temp_avg_c,
            precipitation_mm, snowfall_mm, snow_depth_mm, wind_speed_kmh,
            weather_condition, temp_category)
        SELECT
            w.weather_date, w.station_id, w.station_name,
            c.temp_max_c, c.temp_min_c, c.temp_avg_c,
            c.precipitation_mm, c.snowfall_mm, c.snow_depth_mm, c.wind_speed_kmh,
            CASE
                WHEN c.snowfall_mm > 0       THEN 'Snow'
                WHEN c.precipitation_mm >= 10 THEN 'Heavy Rain'
                WHEN c.precipitation_mm >= 1  THEN 'Rain'
                ELSE 'Dry'
            END,
            CASE
                WHEN c.temp_avg_c < 0  THEN 'Freezing'
                WHEN c.temp_avg_c < 10 THEN 'Cold'
                WHEN c.temp_avg_c < 20 THEN 'Mild'
                WHEN c.temp_avg_c < 27 THEN 'Warm'
                ELSE 'Hot'
            END
        FROM (
            -- Convert text to numbers; keep one row per date
            SELECT
                TRY_CONVERT(DATE, obs_date)          AS weather_date,
                TRIM(station)                        AS station_id,
                TRIM(station_name)                   AS station_name,
                TRY_CONVERT(DECIMAL(6,2), tmax)      AS tmax_f,
                TRY_CONVERT(DECIMAL(6,2), tmin)      AS tmin_f,
                TRY_CONVERT(DECIMAL(6,2), tavg)      AS tavg_f,
                TRY_CONVERT(DECIMAL(6,2), prcp)      AS prcp_in,
                TRY_CONVERT(DECIMAL(6,2), snow)      AS snow_in,
                TRY_CONVERT(DECIMAL(6,2), snwd)      AS snwd_in,
                TRY_CONVERT(DECIMAL(6,2), awnd)      AS awnd_mph,
                ROW_NUMBER() OVER (PARTITION BY TRY_CONVERT(DATE, obs_date) ORDER BY station) AS rn
            FROM bronze.noaa_weather
        ) w
        -- Unit conversions: °F -> °C, inches -> mm, mph -> km/h
        CROSS APPLY (
            SELECT
                CAST((w.tmax_f - 32) * 5 / 9 AS DECIMAL(4,1)) AS temp_max_c,
                CAST((w.tmin_f - 32) * 5 / 9 AS DECIMAL(4,1)) AS temp_min_c,
                CAST((COALESCE(w.tavg_f, (w.tmax_f + w.tmin_f) / 2) - 32) * 5 / 9 AS DECIMAL(4,1)) AS temp_avg_c,
                CAST(w.prcp_in * 25.4 AS DECIMAL(6,1))     AS precipitation_mm,
                CAST(w.snow_in * 25.4 AS DECIMAL(6,1))     AS snowfall_mm,
                CAST(w.snwd_in * 25.4 AS DECIMAL(6,1))     AS snow_depth_mm,
                CAST(w.awnd_mph * 1.609344 AS DECIMAL(5,1)) AS wind_speed_kmh
        ) c
        WHERE w.weather_date IS NOT NULL
          AND w.rn = 1;
        SET @rows = @@ROWCOUNT;

        INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status)
        VALUES ('silver', 'noaa_weather', @start, SYSDATETIME(), @rows, 'SUCCESS');
        PRINT '>> Weather: ' + CAST(@rows AS NVARCHAR) + ' days loaded';
    END TRY
    BEGIN CATCH
        INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status, error_message)
        VALUES ('silver', 'noaa_weather', @start, SYSDATETIME(), 0, 'FAILED', ERROR_MESSAGE());
        PRINT '!! Failed weather: ' + ERROR_MESSAGE();
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE silver.load_silver
AS
BEGIN
    SET NOCOUNT ON;
    PRINT '================ Loading Silver Layer ================';
    EXEC silver.load_trips;
    EXEC silver.load_weather;
    PRINT '================ Silver Layer Complete ================';
END;
GO
