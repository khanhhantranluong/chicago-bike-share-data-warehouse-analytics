/*
=============================================================
 Analytics 01: Overview & Data Exploration
=============================================================
 Purpose:
   Get to know the Gold data before answering business questions:
   size, time range, headline KPIs, and how trips are distributed.
=============================================================
*/

USE ChicagoBikeShareDW;
GO

-- 1.1 Time range covered by the data
SELECT
    MIN(d.full_date) AS first_trip_date,
    MAX(d.full_date) AS last_trip_date,
    DATEDIFF(DAY, MIN(d.full_date), MAX(d.full_date)) + 1 AS days_covered
FROM gold.fact_trips f
JOIN gold.dim_date d ON d.date_key = f.date_key;

-- 1.2 Headline KPIs for 2025
SELECT
    COUNT(*)                                              AS total_trips,
    CAST(COUNT(*) / 365.0 AS DECIMAL(10,0))               AS avg_trips_per_day,
    CAST(AVG(f.duration_min) AS DECIMAL(10,1))            AS avg_duration_min,
    CAST(SUM(f.distance_km) AS DECIMAL(14,0))             AS total_distance_km,
    CAST(100.0 * SUM(CASE WHEN rt.rider_type = 'Member'   THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS pct_member,
    CAST(100.0 * SUM(CASE WHEN bt.bike_type  = 'Electric' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS pct_electric,
    COUNT(DISTINCT f.start_station_key) - 1               AS active_stations   -- minus the dockless row
FROM gold.fact_trips f
JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
JOIN gold.dim_bike_type  bt ON bt.bike_type_key  = f.bike_type_key;

-- 1.3 Trip duration distribution: how long are typical rides?
SELECT
    CASE
        WHEN duration_min < 5  THEN '1. Under 5 min'
        WHEN duration_min < 10 THEN '2. 5-10 min'
        WHEN duration_min < 20 THEN '3. 10-20 min'
        WHEN duration_min < 30 THEN '4. 20-30 min'
        WHEN duration_min < 60 THEN '5. 30-60 min'
        ELSE                        '6. 60+ min'
    END AS duration_band,
    COUNT(*) AS trips,
    CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER () AS DECIMAL(5,1)) AS pct_of_trips
FROM gold.fact_trips
GROUP BY
    CASE
        WHEN duration_min < 5  THEN '1. Under 5 min'
        WHEN duration_min < 10 THEN '2. 5-10 min'
        WHEN duration_min < 20 THEN '3. 10-20 min'
        WHEN duration_min < 30 THEN '4. 20-30 min'
        WHEN duration_min < 60 THEN '5. 30-60 min'
        ELSE                        '6. 60+ min'
    END
ORDER BY duration_band;

-- 1.4 Busiest and quietest days of the year
WITH daily AS (
    SELECT d.full_date, d.day_name, w.weather_condition, w.temp_avg_c, COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_date    d ON d.date_key    = f.date_key
    JOIN gold.dim_weather w ON w.weather_key = f.weather_key
    GROUP BY d.full_date, d.day_name, w.weather_condition, w.temp_avg_c
),
ranked AS (
    SELECT *,
           RANK() OVER (ORDER BY trips DESC) AS busiest_rank,
           RANK() OVER (ORDER BY trips ASC)  AS quietest_rank
    FROM daily
)
SELECT CASE WHEN busiest_rank <= 5 THEN 'Busiest' ELSE 'Quietest' END AS category,
       full_date, day_name, weather_condition, temp_avg_c, trips
FROM ranked
WHERE busiest_rank <= 5 OR quietest_rank <= 5
ORDER BY trips DESC;

-- 1.5 Bike type mix by rider type
SELECT
    rt.rider_type,
    bt.bike_type,
    COUNT(*) AS trips,
    CAST(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (PARTITION BY rt.rider_type) AS DECIMAL(5,1)) AS pct_within_rider_type
FROM gold.fact_trips f
JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
JOIN gold.dim_bike_type  bt ON bt.bike_type_key  = f.bike_type_key
GROUP BY rt.rider_type, bt.bike_type
ORDER BY rt.rider_type, bt.bike_type;
GO
