/*
=============================================================
 Analytics 03: Weather Impact
=============================================================
 Business goal: measure how weather changes demand, so Divvy can
 plan bike availability and time its promotions.

   Q4. How much do rain and snow reduce ridership vs. dry days?
   Q5. Are casual riders more sensitive to weather than members?
   Q6. In what temperature range is ridership highest?

 Method note:
   Weather is daily, so every query first counts trips PER DAY,
   then compares average daily trips between weather conditions.
   Comparing raw totals would be misleading, because there are far
   more dry days than snowy days.
=============================================================
*/

USE ChicagoBikeShareDW;
GO

/* -------------------- Q4: Rain and snow -------------------- */

-- Q4.1 Average daily trips by weather condition (whole year)
WITH daily AS (
    SELECT w.weather_key, w.weather_condition, COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_weather w ON w.weather_key = f.weather_key
    GROUP BY w.weather_key, w.weather_condition
),
by_condition AS (
    SELECT weather_condition, COUNT(*) AS days, AVG(trips * 1.0) AS avg_daily_trips
    FROM daily
    GROUP BY weather_condition
)
SELECT
    weather_condition,
    days,
    CAST(avg_daily_trips AS DECIMAL(10,0)) AS avg_daily_trips,
    CAST(100.0 * (avg_daily_trips - MAX(CASE WHEN weather_condition = 'Dry' THEN avg_daily_trips END) OVER ())
         / MAX(CASE WHEN weather_condition = 'Dry' THEN avg_daily_trips END) OVER () AS DECIMAL(6,1)) AS pct_vs_dry
FROM by_condition
ORDER BY avg_daily_trips DESC;

-- Q4.2 Fairer comparison: rain vs. dry WITHIN THE SAME MONTH
-- Snow only falls in winter, when ridership is low anyway, so the
-- whole-year comparison above mixes the weather effect with the season effect.
-- Comparing days inside the same month removes most of the season effect.
WITH daily AS (
    SELECT d.month_num, d.month_name, w.weather_key,
           CASE WHEN w.weather_condition = 'Dry' THEN 'Dry' ELSE 'Wet' END AS day_type,  -- Wet = Rain, Heavy Rain, Snow
           COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_date    d ON d.date_key    = f.date_key
    JOIN gold.dim_weather w ON w.weather_key = f.weather_key
    GROUP BY d.month_num, d.month_name, w.weather_key,
             CASE WHEN w.weather_condition = 'Dry' THEN 'Dry' ELSE 'Wet' END
)
SELECT
    month_num,
    month_name,
    SUM(CASE WHEN day_type = 'Dry' THEN 1 ELSE 0 END) AS dry_days,
    SUM(CASE WHEN day_type = 'Wet' THEN 1 ELSE 0 END) AS wet_days,
    CAST(AVG(CASE WHEN day_type = 'Dry' THEN trips * 1.0 END) AS DECIMAL(10,0)) AS avg_trips_dry_day,
    CAST(AVG(CASE WHEN day_type = 'Wet' THEN trips * 1.0 END) AS DECIMAL(10,0)) AS avg_trips_wet_day,
    CAST(100.0 * (AVG(CASE WHEN day_type = 'Wet' THEN trips * 1.0 END) - AVG(CASE WHEN day_type = 'Dry' THEN trips * 1.0 END))
         / AVG(CASE WHEN day_type = 'Dry' THEN trips * 1.0 END) AS DECIMAL(6,1)) AS pct_change_wet_vs_dry
FROM daily
GROUP BY month_num, month_name
ORDER BY month_num;

/* -------------------- Q5: Who is more weather-sensitive? -------------------- */

-- Q5.1 Average daily trips by weather condition, per rider type,
-- and the % change vs. dry days for each group
WITH daily AS (
    SELECT w.weather_key, w.weather_condition, rt.rider_type, COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_weather    w  ON w.weather_key     = f.weather_key
    JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
    GROUP BY w.weather_key, w.weather_condition, rt.rider_type
),
avg_by_group AS (
    SELECT rider_type, weather_condition, AVG(trips * 1.0) AS avg_daily_trips
    FROM daily
    GROUP BY rider_type, weather_condition
)
SELECT
    rider_type,
    weather_condition,
    CAST(avg_daily_trips AS DECIMAL(10,0)) AS avg_daily_trips,
    CAST(100.0 * (avg_daily_trips - MAX(CASE WHEN weather_condition = 'Dry' THEN avg_daily_trips END)
                                     OVER (PARTITION BY rider_type))
         / MAX(CASE WHEN weather_condition = 'Dry' THEN avg_daily_trips END)
           OVER (PARTITION BY rider_type) AS DECIMAL(6,1)) AS pct_vs_dry
FROM avg_by_group
ORDER BY rider_type, avg_daily_trips DESC;

-- Q5.2 Same question, summer only (June-August), to remove the season effect
WITH daily AS (
    SELECT w.weather_key,
           CASE WHEN w.weather_condition = 'Dry' THEN 'Dry' ELSE 'Wet' END AS day_type,
           rt.rider_type, COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_weather    w  ON w.weather_key     = f.weather_key
    JOIN gold.dim_date       d  ON d.date_key        = f.date_key
    JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
    WHERE d.season = 'Summer'
    GROUP BY w.weather_key,
             CASE WHEN w.weather_condition = 'Dry' THEN 'Dry' ELSE 'Wet' END,
             rt.rider_type
)
SELECT
    rider_type,
    CAST(AVG(CASE WHEN day_type = 'Dry' THEN trips * 1.0 END) AS DECIMAL(10,0)) AS avg_trips_dry_day,
    CAST(AVG(CASE WHEN day_type = 'Wet' THEN trips * 1.0 END) AS DECIMAL(10,0)) AS avg_trips_wet_day,
    CAST(100.0 * (AVG(CASE WHEN day_type = 'Wet' THEN trips * 1.0 END) - AVG(CASE WHEN day_type = 'Dry' THEN trips * 1.0 END))
         / AVG(CASE WHEN day_type = 'Dry' THEN trips * 1.0 END) AS DECIMAL(6,1)) AS pct_change_wet_vs_dry
FROM daily
GROUP BY rider_type;

/* -------------------- Q6: Temperature -------------------- */

-- Q6.1 Average daily trips by 5 °C temperature band
WITH daily AS (
    SELECT w.weather_key,
           CAST(FLOOR(w.temp_avg_c / 5) * 5 AS INT) AS temp_band_from_c,
           COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_weather w ON w.weather_key = f.weather_key
    GROUP BY w.weather_key, w.temp_avg_c
)
SELECT
    temp_band_from_c,
    temp_band_from_c + 5 AS temp_band_to_c,
    COUNT(*) AS days,
    CAST(AVG(trips * 1.0) AS DECIMAL(10,0)) AS avg_daily_trips
FROM daily
GROUP BY temp_band_from_c
ORDER BY temp_band_from_c;

-- Q6.2 Average daily trips by temperature category, per rider type
WITH daily AS (
    SELECT w.weather_key, w.temp_category, rt.rider_type, COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_weather    w  ON w.weather_key     = f.weather_key
    JOIN gold.dim_rider_type rt ON rt.rider_type_key = f.rider_type_key
    GROUP BY w.weather_key, w.temp_category, rt.rider_type
)
SELECT
    temp_category,
    COUNT(DISTINCT weather_key) AS days,
    CAST(AVG(CASE WHEN rider_type = 'Member' THEN trips * 1.0 END) AS DECIMAL(10,0)) AS avg_member_trips,
    CAST(AVG(CASE WHEN rider_type = 'Casual' THEN trips * 1.0 END) AS DECIMAL(10,0)) AS avg_casual_trips
FROM daily
GROUP BY temp_category
ORDER BY CASE temp_category
             WHEN 'Freezing' THEN 1 WHEN 'Cold' THEN 2 WHEN 'Mild' THEN 3
             WHEN 'Warm' THEN 4 ELSE 5 END;

-- Q6.3 Correlation between daily temperature and daily trips (Pearson r)
-- r close to +1 = warmer days have many more trips
WITH daily AS (
    SELECT w.weather_key, CAST(w.temp_avg_c AS FLOAT) AS x, CAST(COUNT(*) AS FLOAT) AS y
    FROM gold.fact_trips f
    JOIN gold.dim_weather w ON w.weather_key = f.weather_key
    GROUP BY w.weather_key, w.temp_avg_c
)
SELECT
    COUNT(*) AS days,
    CAST((COUNT(*) * SUM(x * y) - SUM(x) * SUM(y))
         / (SQRT(COUNT(*) * SUM(x * x) - SUM(x) * SUM(x))
          * SQRT(COUNT(*) * SUM(y * y) - SUM(y) * SUM(y))) AS DECIMAL(4,3)) AS pearson_r_temp_vs_trips
FROM daily;
GO
