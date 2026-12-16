/*
=============================================================
 Quality Checks: Gold Layer
=============================================================
 Purpose:
   Validates the star schema after running EXEC gold.load_gold:
   completeness vs. Silver, key uniqueness, referential integrity,
   and that measures were not changed on the way from Silver.

 How to read the results:
   Each check states its EXPECTATION. Most checks should return
   NO ROWS; a returned row points to a problem to investigate.
=============================================================
*/

USE ChicagoBikeShareDW;
GO

/* ==========================================================
   PART 1: Completeness - Gold matches Silver
   ========================================================== */

-- 1.1 Every Silver trip made it into the fact table
-- Expectation: no rows
SELECT
    (SELECT COUNT(*) FROM silver.divvy_trips) AS silver_trips,
    (SELECT COUNT(*) FROM gold.fact_trips)    AS gold_trips
WHERE (SELECT COUNT(*) FROM silver.divvy_trips) <> (SELECT COUNT(*) FROM gold.fact_trips);

-- 1.2 Measures were not changed between Silver and Gold
-- Expectation: no rows
SELECT s.total_duration, g.total_duration, s.total_distance, g.total_distance
FROM (SELECT SUM(duration_min) AS total_duration, SUM(distance_km) AS total_distance FROM silver.divvy_trips) s
CROSS JOIN (SELECT SUM(duration_min) AS total_duration, SUM(distance_km) AS total_distance FROM gold.fact_trips) g
WHERE s.total_duration <> g.total_duration OR s.total_distance <> g.total_distance;

-- 1.3 Row counts per Gold table (informational)
-- Expected: dim_date 365, dim_weather 365, dim_bike_type 2, dim_rider_type 2,
--           dim_station ~3,400 (+1 dockless row), fact_trips ~5.4M
SELECT 'dim_date' AS table_name, COUNT(*) AS row_count FROM gold.dim_date
UNION ALL SELECT 'dim_weather',    COUNT(*) FROM gold.dim_weather
UNION ALL SELECT 'dim_station',    COUNT(*) FROM gold.dim_station
UNION ALL SELECT 'dim_bike_type',  COUNT(*) FROM gold.dim_bike_type
UNION ALL SELECT 'dim_rider_type', COUNT(*) FROM gold.dim_rider_type
UNION ALL SELECT 'fact_trips',     COUNT(*) FROM gold.fact_trips;
GO

/* ==========================================================
   PART 2: Dimensions
   ========================================================== */

-- 2.1 dim_date covers every day with no gaps
-- Expectation: no rows
WITH ordered AS (
    SELECT full_date, LEAD(full_date) OVER (ORDER BY full_date) AS next_date
    FROM gold.dim_date
)
SELECT full_date, next_date
FROM ordered
WHERE next_date IS NOT NULL AND DATEDIFF(DAY, full_date, next_date) <> 1;

-- 2.2 dim_date attributes are consistent
-- Expectation: no rows
SELECT *
FROM gold.dim_date
WHERE date_key <> YEAR(full_date) * 10000 + MONTH(full_date) * 100 + DAY(full_date)
   OR day_of_week_num NOT BETWEEN 1 AND 7
   OR (is_weekend = 1 AND day_name NOT IN ('Saturday', 'Sunday'))
   OR (is_weekend = 0 AND day_name IN ('Saturday', 'Sunday'))
   OR (is_holiday = 1 AND holiday_name = 'n/a')
   OR (is_holiday = 0 AND holiday_name <> 'n/a');

-- 2.3 Holidays (informational)
-- Expected: 11 US federal holidays for 2025
SELECT full_date, day_name, holiday_name
FROM gold.dim_date
WHERE is_holiday = 1
ORDER BY full_date;

-- 2.4 Day-of-week numbering: Monday = 1 ... Sunday = 7
-- Expectation: 7 rows, Monday-1 through Sunday-7
SELECT DISTINCT day_of_week_num, day_name
FROM gold.dim_date
ORDER BY day_of_week_num;

-- 2.5 dim_weather keys line up with dim_date
-- Expectation: no rows
SELECT w.weather_key, w.weather_date
FROM gold.dim_weather w
LEFT JOIN gold.dim_date d ON d.date_key = w.weather_key
WHERE d.date_key IS NULL OR d.full_date <> w.weather_date;

-- 2.6 dim_station: one row per station_id, names not empty
-- Expectation: no rows
SELECT station_id, COUNT(*) AS cnt
FROM gold.dim_station
GROUP BY station_id
HAVING COUNT(*) > 1
UNION ALL
SELECT station_id, 0
FROM gold.dim_station
WHERE station_name IS NULL OR TRIM(station_name) = '';

-- 2.7 dim_station: exactly one dockless row, with key 0
-- Expectation: 1 row -> 0 | n/a | No Station (Dockless) | 1
SELECT station_key, station_id, station_name, is_dockless
FROM gold.dim_station
WHERE is_dockless = 1;

-- 2.8 dim_station: real stations have coordinates inside Chicago
-- Expectation: no rows
SELECT station_key, station_id, station_name, latitude, longitude
FROM gold.dim_station
WHERE is_dockless = 0
  AND (latitude IS NULL OR longitude IS NULL
       OR latitude NOT BETWEEN 41.60 AND 42.10
       OR longitude NOT BETWEEN -88.00 AND -87.50);

-- 2.9 Station names shared by several station_ids (informational)
-- Not an error (e.g. a station that moved and got a new id), but worth knowing
-- when grouping by station_name in Power BI
SELECT station_name, COUNT(*) AS ids_with_this_name
FROM gold.dim_station
GROUP BY station_name
HAVING COUNT(*) > 1
ORDER BY ids_with_this_name DESC;

-- 2.10 Small dimensions
-- Expectation: Classic, Electric / Casual, Member
SELECT 'dim_bike_type' AS table_name, bike_type_key AS [key], bike_type AS value FROM gold.dim_bike_type
UNION ALL
SELECT 'dim_rider_type', rider_type_key, rider_type FROM gold.dim_rider_type;
GO

/* ==========================================================
   PART 3: Fact table
   ========================================================== */

-- 3.1 Referential integrity (foreign keys enforce this; double-check anyway)
-- Expectation: no rows
SELECT f.ride_id
FROM gold.fact_trips f
LEFT JOIN gold.dim_date       d  ON d.date_key        = f.date_key
LEFT JOIN gold.dim_weather    w  ON w.weather_key     = f.weather_key
LEFT JOIN gold.dim_station    ss ON ss.station_key    = f.start_station_key
LEFT JOIN gold.dim_station    es ON es.station_key    = f.end_station_key
LEFT JOIN gold.dim_bike_type  bt ON bt.bike_type_key  = f.bike_type_key
LEFT JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
WHERE d.date_key IS NULL OR w.weather_key IS NULL
   OR ss.station_key IS NULL OR es.station_key IS NULL
   OR bt.bike_type_key IS NULL OR rt.rider_type_key IS NULL;

-- 3.2 Keys point to the right rows (spot check vs. Silver)
-- Expectation: no rows
SELECT TOP 100 f.ride_id
FROM gold.fact_trips f
JOIN silver.divvy_trips   t  ON t.ride_id      = f.ride_id
JOIN gold.dim_date        d  ON d.date_key     = f.date_key
JOIN gold.dim_station     ss ON ss.station_key = f.start_station_key
JOIN gold.dim_rider_type  rt ON rt.rider_type_key = f.rider_type_key
WHERE d.full_date <> t.ride_date
   OR ss.station_id <> t.start_station_id
   OR rt.rider_type <> t.rider_type;

-- 3.3 weather_key always equals date_key
-- Expectation: no rows
SELECT TOP 100 ride_id, date_key, weather_key
FROM gold.fact_trips
WHERE date_key <> weather_key;

-- 3.4 Dockless trips are electric bikes only
-- Expectation: no rows
SELECT bt.bike_type, COUNT(*) AS dockless_trips
FROM gold.fact_trips f
JOIN gold.dim_bike_type bt ON bt.bike_type_key = f.bike_type_key
WHERE (f.start_station_key = 0 OR f.end_station_key = 0)
  AND bt.bike_type <> 'Electric'
GROUP BY bt.bike_type;

-- 3.5 Sanity check: trips by month and rider type (informational)
-- Expected: summer months highest, winter lowest; Members > Casual overall
SELECT d.month_num, d.month_name, rt.rider_type, COUNT(*) AS trips
FROM gold.fact_trips f
JOIN gold.dim_date d        ON d.date_key        = f.date_key
JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
GROUP BY d.month_num, d.month_name, rt.rider_type
ORDER BY d.month_num, rt.rider_type;
GO
