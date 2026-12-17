/*
=============================================================
 Analytics 02: Rider Behavior (Member vs. Casual)
=============================================================
 Business goal: understand how casual riders differ from members,
 to find the best opportunities to convert casual riders into members.

   Q1. How do members and casual riders differ in trip count,
       duration, time of day, and day of week?
   Q2. Which stations are most popular with casual riders?
   Q3. How does demand change by month and season?
=============================================================
*/

USE ChicagoBikeShareDW;
GO

/* -------------------- Q1: Member vs. Casual -------------------- */

-- Q1.1 Trip profile by rider type
-- Median is shown next to average because a few very long trips pull the average up
SELECT DISTINCT
    rt.rider_type,
    COUNT(*)             OVER (PARTITION BY rt.rider_type) AS trips,
    CAST(100.0 * COUNT(*) OVER (PARTITION BY rt.rider_type) / COUNT(*) OVER () AS DECIMAL(5,1)) AS pct_of_trips,
    CAST(AVG(f.duration_min) OVER (PARTITION BY rt.rider_type) AS DECIMAL(6,1)) AS avg_duration_min,
    CAST(PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY f.duration_min)
         OVER (PARTITION BY rt.rider_type) AS DECIMAL(6,1))                     AS median_duration_min,
    CAST(AVG(f.distance_km) OVER (PARTITION BY rt.rider_type) AS DECIMAL(6,2))  AS avg_distance_km
FROM gold.fact_trips f
JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
ORDER BY rt.rider_type;

-- Q1.2 Round trips (start and end at the same station): a sign of leisure riding
SELECT
    rt.rider_type,
    COUNT(*) AS docked_trips,
    SUM(CASE WHEN f.start_station_key = f.end_station_key THEN 1 ELSE 0 END) AS round_trips,
    CAST(100.0 * SUM(CASE WHEN f.start_station_key = f.end_station_key THEN 1 ELSE 0 END)
         / COUNT(*) AS DECIMAL(5,1)) AS pct_round_trips
FROM gold.fact_trips f
JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
WHERE f.start_station_key <> 0 AND f.end_station_key <> 0   -- exclude dockless trips
GROUP BY rt.rider_type;

-- Q1.3 Time of day: share of each rider type's trips starting in each hour
-- Look for commute peaks (7-9 AM, 4-6 PM) vs. a single afternoon peak
SELECT
    f.start_hour,
    SUM(CASE WHEN rt.rider_type = 'Member' THEN 1 ELSE 0 END) AS member_trips,
    SUM(CASE WHEN rt.rider_type = 'Casual' THEN 1 ELSE 0 END) AS casual_trips,
    CAST(100.0 * SUM(CASE WHEN rt.rider_type = 'Member' THEN 1 ELSE 0 END)
         / SUM(SUM(CASE WHEN rt.rider_type = 'Member' THEN 1 ELSE 0 END)) OVER () AS DECIMAL(5,1)) AS pct_of_member_trips,
    CAST(100.0 * SUM(CASE WHEN rt.rider_type = 'Casual' THEN 1 ELSE 0 END)
         / SUM(SUM(CASE WHEN rt.rider_type = 'Casual' THEN 1 ELSE 0 END)) OVER () AS DECIMAL(5,1)) AS pct_of_casual_trips
FROM gold.fact_trips f
JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
GROUP BY f.start_hour
ORDER BY f.start_hour;

-- Q1.4 Day of week: average trips per day, by rider type
WITH daily AS (
    SELECT d.full_date, d.day_of_week_num, d.day_name, rt.rider_type, COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_date       d  ON d.date_key        = f.date_key
    JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
    GROUP BY d.full_date, d.day_of_week_num, d.day_name, rt.rider_type
)
SELECT
    day_of_week_num,
    day_name,
    CAST(AVG(CASE WHEN rider_type = 'Member' THEN trips * 1.0 END) AS DECIMAL(10,0)) AS avg_member_trips,
    CAST(AVG(CASE WHEN rider_type = 'Casual' THEN trips * 1.0 END) AS DECIMAL(10,0)) AS avg_casual_trips,
    CAST(100.0 * SUM(CASE WHEN rider_type = 'Casual' THEN trips END)
         / SUM(trips) AS DECIMAL(5,1)) AS pct_casual
FROM daily
GROUP BY day_of_week_num, day_name
ORDER BY day_of_week_num;

-- Q1.5 Weekday vs. weekend vs. holiday
SELECT
    CASE WHEN d.is_holiday = 1 THEN 'Holiday'
         WHEN d.is_weekend = 1 THEN 'Weekend'
         ELSE 'Weekday' END AS day_type,
    COUNT(DISTINCT d.date_key) AS days,
    CAST(1.0 * COUNT(*) / COUNT(DISTINCT d.date_key) AS DECIMAL(10,0)) AS avg_trips_per_day,
    CAST(100.0 * SUM(CASE WHEN rt.rider_type = 'Casual' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS pct_casual,
    CAST(AVG(f.duration_min) AS DECIMAL(6,1)) AS avg_duration_min
FROM gold.fact_trips f
JOIN gold.dim_date       d  ON d.date_key        = f.date_key
JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
GROUP BY CASE WHEN d.is_holiday = 1 THEN 'Holiday'
              WHEN d.is_weekend = 1 THEN 'Weekend'
              ELSE 'Weekday' END
ORDER BY avg_trips_per_day DESC;

/* -------------------- Q2: Casual hotspots -------------------- */

-- Q2.1 Top 10 start stations for casual riders
-- High casual volume + high casual share = best places for membership promotions
WITH station_trips AS (
    SELECT
        s.station_name,
        COUNT(*) AS total_trips,
        SUM(CASE WHEN rt.rider_type = 'Casual' THEN 1 ELSE 0 END) AS casual_trips
    FROM gold.fact_trips f
    JOIN gold.dim_station    s  ON s.station_key     = f.start_station_key
    JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
    WHERE s.is_dockless = 0
    GROUP BY s.station_name
)
SELECT TOP 10
    RANK() OVER (ORDER BY casual_trips DESC) AS [rank],
    station_name,
    casual_trips,
    total_trips,
    CAST(100.0 * casual_trips / total_trips AS DECIMAL(5,1)) AS pct_casual
FROM station_trips
ORDER BY casual_trips DESC;

-- Q2.2 For comparison: top 10 start stations for members
WITH station_trips AS (
    SELECT
        s.station_name,
        COUNT(*) AS total_trips,
        SUM(CASE WHEN rt.rider_type = 'Member' THEN 1 ELSE 0 END) AS member_trips
    FROM gold.fact_trips f
    JOIN gold.dim_station    s  ON s.station_key     = f.start_station_key
    JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
    WHERE s.is_dockless = 0
    GROUP BY s.station_name
)
SELECT TOP 10
    RANK() OVER (ORDER BY member_trips DESC) AS [rank],
    station_name,
    member_trips,
    total_trips,
    CAST(100.0 * member_trips / total_trips AS DECIMAL(5,1)) AS pct_member
FROM station_trips
ORDER BY member_trips DESC;

/* -------------------- Q3: Seasonality -------------------- */

-- Q3.1 Trips by month and rider type, with casual share
SELECT
    d.month_num,
    d.month_name,
    COUNT(*) AS total_trips,
    SUM(CASE WHEN rt.rider_type = 'Member' THEN 1 ELSE 0 END) AS member_trips,
    SUM(CASE WHEN rt.rider_type = 'Casual' THEN 1 ELSE 0 END) AS casual_trips,
    CAST(100.0 * SUM(CASE WHEN rt.rider_type = 'Casual' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,1)) AS pct_casual
FROM gold.fact_trips f
JOIN gold.dim_date       d  ON d.date_key        = f.date_key
JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
GROUP BY d.month_num, d.month_name
ORDER BY d.month_num;

-- Q3.2 By season: how much bigger is summer than winter, for each rider type?
WITH seasonal AS (
    SELECT d.season, rt.rider_type, COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_date       d  ON d.date_key        = f.date_key
    JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
    GROUP BY d.season, rt.rider_type
)
SELECT
    rider_type,
    SUM(CASE WHEN season = 'Winter' THEN trips END) AS winter_trips,
    SUM(CASE WHEN season = 'Spring' THEN trips END) AS spring_trips,
    SUM(CASE WHEN season = 'Summer' THEN trips END) AS summer_trips,
    SUM(CASE WHEN season = 'Fall'   THEN trips END) AS fall_trips,
    CAST(1.0 * SUM(CASE WHEN season = 'Summer' THEN trips END)
         / SUM(CASE WHEN season = 'Winter' THEN trips END) AS DECIMAL(5,1)) AS summer_to_winter_ratio
FROM seasonal
GROUP BY rider_type;
GO
