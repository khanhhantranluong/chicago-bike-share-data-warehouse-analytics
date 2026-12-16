/*
=============================================================
 Quality Checks: Silver Layer
=============================================================
 Purpose:
   Validates the Silver layer after running EXEC silver.load_silver.
   Checks completeness, uniqueness, valid ranges, standardization,
   and consistency between sources.

 How to read the results:
   Each check states its EXPECTATION. Most checks should return
   NO ROWS; a returned row points to a problem to investigate.
=============================================================
*/

USE ChicagoBikeShareDW;
GO

/* ==========================================================
   PART 1: silver.divvy_trips
   ========================================================== */

-- 1.1 Reconciliation: every Bronze row is either accepted or rejected
-- Expectation: no rows (no row lost or double-counted)
WITH bronze_counts AS (
    SELECT source_file, COUNT(*) AS bronze_rows
    FROM bronze.divvy_trips
    GROUP BY source_file
),
silver_counts AS (
    SELECT source_file, COUNT(*) AS accepted_rows
    FROM silver.divvy_trips
    GROUP BY source_file
),
rejected_counts AS (
    SELECT source_file, COUNT(*) AS rejected_rows
    FROM silver.divvy_trips_rejected
    GROUP BY source_file
)
SELECT
    b.source_file,
    b.bronze_rows,
    COALESCE(s.accepted_rows, 0) AS accepted_rows,
    COALESCE(r.rejected_rows, 0) AS rejected_rows,
    b.bronze_rows - COALESCE(s.accepted_rows, 0) - COALESCE(r.rejected_rows, 0) AS difference
FROM bronze_counts b
LEFT JOIN silver_counts   s ON s.source_file = b.source_file
LEFT JOIN rejected_counts r ON r.source_file = b.source_file
WHERE b.bronze_rows <> COALESCE(s.accepted_rows, 0) + COALESCE(r.rejected_rows, 0);

-- 1.2 Overview: totals and rejection rate (informational)
-- Expected roughly: ~5.40M accepted, ~153K rejected (~2.8%)
SELECT
    (SELECT COUNT(*) FROM silver.divvy_trips)          AS accepted_rows,
    (SELECT COUNT(*) FROM silver.divvy_trips_rejected) AS rejected_rows,
    CAST(100.0 * (SELECT COUNT(*) FROM silver.divvy_trips_rejected)
         / NULLIF((SELECT COUNT(*) FROM bronze.divvy_trips), 0) AS DECIMAL(5,2)) AS rejection_rate_pct;

-- 1.3 Rejections by reason (informational)
SELECT reject_reason, COUNT(*) AS rows_rejected
FROM silver.divvy_trips_rejected
GROUP BY reject_reason
ORDER BY rows_rejected DESC;

-- 1.4 Duplicate or empty ride_id
-- Expectation: no rows
SELECT ride_id, COUNT(*) AS cnt
FROM silver.divvy_trips
GROUP BY ride_id
HAVING COUNT(*) > 1 OR ride_id IS NULL OR ride_id = '';

-- 1.5 NULLs in required columns
-- Expectation: no rows
SELECT *
FROM silver.divvy_trips
WHERE bike_type IS NULL OR rider_type IS NULL
   OR started_at IS NULL OR ended_at IS NULL
   OR ride_date IS NULL OR start_hour IS NULL OR duration_min IS NULL
   OR start_station_id IS NULL OR start_station_name IS NULL
   OR end_station_id IS NULL OR end_station_name IS NULL
   OR start_lat IS NULL OR start_lng IS NULL OR end_lat IS NULL OR end_lng IS NULL
   OR distance_km IS NULL;

-- 1.6 Duration outside the allowed range (1 minute to 24 hours)
-- Expectation: no rows
SELECT ride_id, started_at, ended_at, duration_min
FROM silver.divvy_trips
WHERE duration_min < 1 OR duration_min > 1440 OR ended_at < started_at;

-- 1.7 Derived columns match their source
-- Expectation: no rows
SELECT ride_id, started_at, ride_date, start_hour
FROM silver.divvy_trips
WHERE ride_date <> CAST(started_at AS DATE)
   OR start_hour <> DATEPART(HOUR, started_at)
   OR start_hour NOT BETWEEN 0 AND 23;

-- 1.8 Trips outside the analysis period
-- Expectation: no rows
SELECT ride_id, started_at
FROM silver.divvy_trips
WHERE started_at < '2025-01-01';

-- 1.9 Coordinates outside the Chicago service area
-- Expectation: no rows
SELECT ride_id, start_lat, start_lng, end_lat, end_lng
FROM silver.divvy_trips
WHERE start_lat NOT BETWEEN 41.60 AND 42.10 OR end_lat NOT BETWEEN 41.60 AND 42.10
   OR start_lng NOT BETWEEN -88.00 AND -87.50 OR end_lng NOT BETWEEN -88.00 AND -87.50;

-- 1.10 Standardized categories
-- Expectation: bike_type = Classic, Electric / rider_type = Casual, Member
SELECT 'bike_type' AS column_name, bike_type AS value, COUNT(*) AS cnt
FROM silver.divvy_trips GROUP BY bike_type
UNION ALL
SELECT 'rider_type', rider_type, COUNT(*)
FROM silver.divvy_trips GROUP BY rider_type;

-- 1.11 Station names still containing unwanted spaces or markers
-- Expectation: no rows
SELECT DISTINCT start_station_name AS station_name
FROM silver.divvy_trips
WHERE start_station_name <> TRIM(start_station_name)
   OR start_station_name LIKE '%*%'
   OR start_station_name LIKE '%(Temp)%'
UNION
SELECT DISTINCT end_station_name
FROM silver.divvy_trips
WHERE end_station_name <> TRIM(end_station_name)
   OR end_station_name LIKE '%*%'
   OR end_station_name LIKE '%(Temp)%';

-- 1.12 Dockless labels are consistent ('n/a' id <=> 'No Station (Dockless)' name)
-- Expectation: no rows
SELECT ride_id, start_station_id, start_station_name, end_station_id, end_station_name
FROM silver.divvy_trips
WHERE (start_station_id = 'n/a' AND start_station_name <> 'No Station (Dockless)')
   OR (start_station_id <> 'n/a' AND start_station_name =  'No Station (Dockless)')
   OR (end_station_id   = 'n/a' AND end_station_name   <> 'No Station (Dockless)')
   OR (end_station_id   <> 'n/a' AND end_station_name   =  'No Station (Dockless)');

-- 1.13 Dockless trips by bike type (informational)
-- Expected: only Electric bikes are dockless; Classic bikes must start/end at a dock
SELECT bike_type,
       SUM(CASE WHEN start_station_id = 'n/a' THEN 1 ELSE 0 END) AS dockless_starts,
       SUM(CASE WHEN end_station_id   = 'n/a' THEN 1 ELSE 0 END) AS dockless_ends
FROM silver.divvy_trips
GROUP BY bike_type;

-- 1.14 Unrealistic speed: faster than 40 km/h on average (informational)
-- A few rows are normal (GPS noise on short e-bike trips); many rows = a problem
SELECT TOP 20 ride_id, bike_type, duration_min, distance_km,
       CAST(distance_km / (duration_min / 60.0) AS DECIMAL(6,1)) AS avg_speed_kmh
FROM silver.divvy_trips
WHERE distance_km / (duration_min / 60.0) > 40
ORDER BY avg_speed_kmh DESC;

-- 1.15 Silver processed exactly the files that Bronze loaded
-- Expectation: no rows
SELECT b.file_name AS bronze_file, s.file_name AS silver_file
FROM meta.loaded_files b
FULL OUTER JOIN meta.silver_loaded_files s ON s.file_name = b.file_name
WHERE b.file_name IS NULL OR s.file_name IS NULL;
GO

/* ==========================================================
   PART 2: silver.noaa_weather
   ========================================================== */

-- 2.1 Missing days in 2025 (GENERATE_SERIES needs SQL Server 2022+)
-- Expectation: no rows
SELECT DATEADD(DAY, gs.value, CAST('2025-01-01' AS DATE)) AS missing_date
FROM GENERATE_SERIES(0, 364) AS gs
WHERE NOT EXISTS (
    SELECT 1 FROM silver.noaa_weather w
    WHERE w.weather_date = DATEADD(DAY, gs.value, CAST('2025-01-01' AS DATE))
);

-- 2.2 NULLs in measurement columns
-- Expectation: no rows
SELECT *
FROM silver.noaa_weather
WHERE temp_max_c IS NULL OR temp_min_c IS NULL OR temp_avg_c IS NULL
   OR precipitation_mm IS NULL OR snowfall_mm IS NULL
   OR snow_depth_mm IS NULL OR wind_speed_kmh IS NULL
   OR weather_condition IS NULL OR temp_category IS NULL;

-- 2.3 Temperature logic: min <= avg <= max, and within plausible Chicago range
-- Expectation: no rows
SELECT weather_date, temp_min_c, temp_avg_c, temp_max_c
FROM silver.noaa_weather
WHERE temp_min_c > temp_max_c
   OR temp_avg_c NOT BETWEEN temp_min_c AND temp_max_c
   OR temp_min_c < -40 OR temp_max_c > 45;

-- 2.4 Negative or implausible precipitation, snow, wind
-- Expectation: no rows
SELECT weather_date, precipitation_mm, snowfall_mm, snow_depth_mm, wind_speed_kmh
FROM silver.noaa_weather
WHERE precipitation_mm < 0 OR snowfall_mm < 0 OR snow_depth_mm < 0 OR wind_speed_kmh < 0
   OR precipitation_mm > 300 OR wind_speed_kmh > 150;

-- 2.5 Unit conversion spot check against Bronze
-- Expectation: no rows (Silver = Bronze converted, rounded to 0.1)
SELECT s.weather_date,
       b.tmax AS tmax_f, s.temp_max_c,
       b.prcp AS prcp_in, s.precipitation_mm
FROM silver.noaa_weather s
JOIN bronze.noaa_weather b ON TRY_CONVERT(DATE, b.obs_date) = s.weather_date
WHERE ABS(s.temp_max_c - (TRY_CONVERT(DECIMAL(6,2), b.tmax) - 32) * 5 / 9) > 0.1
   OR ABS(s.precipitation_mm - TRY_CONVERT(DECIMAL(6,2), b.prcp) * 25.4) > 0.1;

-- 2.6 Category distribution (informational)
-- Expected values: Dry / Rain / Heavy Rain / Snow and Freezing / Cold / Mild / Warm / Hot
SELECT 'weather_condition' AS column_name, weather_condition AS value, COUNT(*) AS days
FROM silver.noaa_weather GROUP BY weather_condition
UNION ALL
SELECT 'temp_category', temp_category, COUNT(*)
FROM silver.noaa_weather GROUP BY temp_category
ORDER BY column_name, days DESC;
GO

/* ==========================================================
   PART 3: Cross-source consistency
   ========================================================== */

-- 3.1 Every trip date has a matching weather record
-- Expectation: no rows
SELECT DISTINCT t.ride_date
FROM silver.divvy_trips t
WHERE NOT EXISTS (SELECT 1 FROM silver.noaa_weather w WHERE w.weather_date = t.ride_date)
ORDER BY t.ride_date;
GO
