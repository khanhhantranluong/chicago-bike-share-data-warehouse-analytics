/*
=============================================================
 Analytics 04: Station Operations
=============================================================
 Business goal: help Divvy keep bikes where riders need them.

   Q7. Which stations have the biggest imbalance between bikes
       taken out and bikes returned? (candidates for rebalancing)
   Q8. When are the peak hours at the busiest stations?
=============================================================
*/

USE ChicagoBikeShareDW;
GO

/* -------------------- Q7: Station imbalance -------------------- */

-- Q7.1 Net flow per station over the year
-- net_flow > 0: more bikes arrive than leave (bikes pile up)
-- net_flow < 0: more bikes leave than arrive (station runs empty)
WITH departures AS (
    SELECT start_station_key AS station_key, COUNT(*) AS trips_out
    FROM gold.fact_trips
    WHERE start_station_key <> 0
    GROUP BY start_station_key
),
arrivals AS (
    SELECT end_station_key AS station_key, COUNT(*) AS trips_in
    FROM gold.fact_trips
    WHERE end_station_key <> 0
    GROUP BY end_station_key
),
flows AS (
    SELECT
        s.station_name,
        COALESCE(d.trips_out, 0) AS trips_out,
        COALESCE(a.trips_in, 0)  AS trips_in,
        COALESCE(a.trips_in, 0) - COALESCE(d.trips_out, 0) AS net_flow
    FROM gold.dim_station s
    LEFT JOIN departures d ON d.station_key = s.station_key
    LEFT JOIN arrivals   a ON a.station_key = s.station_key
    WHERE s.is_dockless = 0
      AND COALESCE(d.trips_out, 0) + COALESCE(a.trips_in, 0) >= 1000   -- skip rarely used stations
)
SELECT issue, [rank], station_name, trips_out, trips_in, net_flow, net_bikes_per_day
FROM (
    SELECT TOP 10 'Bikes pile up' AS issue,
           ROW_NUMBER() OVER (ORDER BY net_flow DESC) AS [rank],
           station_name, trips_out, trips_in, net_flow,
           CAST(1.0 * net_flow / 365 AS DECIMAL(6,1)) AS net_bikes_per_day
    FROM flows ORDER BY net_flow DESC
) pile_up
UNION ALL
SELECT issue, [rank], station_name, trips_out, trips_in, net_flow, net_bikes_per_day
FROM (
    SELECT TOP 10 'Runs empty' AS issue,
           ROW_NUMBER() OVER (ORDER BY net_flow ASC) AS [rank],
           station_name, trips_out, trips_in, net_flow,
           CAST(1.0 * net_flow / 365 AS DECIMAL(6,1)) AS net_bikes_per_day
    FROM flows ORDER BY net_flow ASC
) runs_empty
ORDER BY issue, [rank];

-- Q7.2 Hourly pattern at the most imbalanced station:
-- does the imbalance come from a specific time of day?
WITH moves AS (                          -- +1 for every arrival, -1 for every departure
    SELECT end_station_key   AS station_key, 1  AS movement FROM gold.fact_trips WHERE end_station_key   <> 0
    UNION ALL
    SELECT start_station_key AS station_key, -1 AS movement FROM gold.fact_trips WHERE start_station_key <> 0
),
top_station AS (
    SELECT TOP 1 station_key
    FROM moves
    GROUP BY station_key
    ORDER BY ABS(SUM(movement)) DESC
),
hourly AS (
    SELECT f.start_hour AS hour_of_day, 'out' AS direction
    FROM gold.fact_trips f
    WHERE f.start_station_key = (SELECT station_key FROM top_station)
    UNION ALL
    SELECT DATEPART(HOUR, f.ended_at), 'in'
    FROM gold.fact_trips f
    WHERE f.end_station_key = (SELECT station_key FROM top_station)
)
SELECT
    s.station_name,
    h.hour_of_day,
    SUM(CASE WHEN h.direction = 'out' THEN 1 ELSE 0 END) AS bikes_out,
    SUM(CASE WHEN h.direction = 'in'  THEN 1 ELSE 0 END) AS bikes_in,
    SUM(CASE WHEN h.direction = 'in'  THEN 1 ELSE -1 END) AS net_flow
FROM hourly h
CROSS JOIN top_station ts
JOIN gold.dim_station s ON s.station_key = ts.station_key
GROUP BY s.station_name, h.hour_of_day
ORDER BY h.hour_of_day;

/* -------------------- Q8: Peak hours -------------------- */

-- Q8.1 Peak departure hour at the 10 busiest stations, weekdays vs. weekends
WITH top_stations AS (
    SELECT TOP 10 f.start_station_key AS station_key, COUNT(*) AS trips
    FROM gold.fact_trips f
    WHERE f.start_station_key <> 0
    GROUP BY f.start_station_key
    ORDER BY COUNT(*) DESC
),
hourly AS (
    SELECT
        f.start_station_key AS station_key,
        CASE WHEN d.is_weekend = 1 THEN 'Weekend' ELSE 'Weekday' END AS day_type,
        f.start_hour,
        COUNT(*) AS trips
    FROM gold.fact_trips f
    JOIN gold.dim_date d ON d.date_key = f.date_key
    WHERE f.start_station_key IN (SELECT station_key FROM top_stations)
    GROUP BY f.start_station_key,
             CASE WHEN d.is_weekend = 1 THEN 'Weekend' ELSE 'Weekday' END,
             f.start_hour
),
ranked AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY station_key, day_type ORDER BY trips DESC) AS rn
    FROM hourly
)
SELECT
    s.station_name,
    ts.trips AS total_trips,
    MAX(CASE WHEN r.day_type = 'Weekday' THEN r.start_hour END) AS weekday_peak_hour,
    MAX(CASE WHEN r.day_type = 'Weekend' THEN r.start_hour END) AS weekend_peak_hour
FROM ranked r
JOIN top_stations ts ON ts.station_key = r.station_key
JOIN gold.dim_station s ON s.station_key = r.station_key
WHERE r.rn = 1
GROUP BY s.station_name, ts.trips
ORDER BY ts.trips DESC;

-- Q8.2 System-wide demand by hour: weekday vs. weekend (average trips per day)
SELECT
    f.start_hour,
    CAST(1.0 * SUM(CASE WHEN d.is_weekend = 0 THEN 1 ELSE 0 END)
         / (SELECT COUNT(*) FROM gold.dim_date WHERE is_weekend = 0) AS DECIMAL(8,0)) AS avg_trips_weekday,
    CAST(1.0 * SUM(CASE WHEN d.is_weekend = 1 THEN 1 ELSE 0 END)
         / (SELECT COUNT(*) FROM gold.dim_date WHERE is_weekend = 1) AS DECIMAL(8,0)) AS avg_trips_weekend
FROM gold.fact_trips f
JOIN gold.dim_date d ON d.date_key = f.date_key
GROUP BY f.start_hour
ORDER BY f.start_hour;
GO
