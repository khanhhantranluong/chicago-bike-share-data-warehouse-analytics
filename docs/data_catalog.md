# Data Catalog: Gold Layer

## Overview
The Gold layer is the business-ready layer of the warehouse. It is modeled as a **star schema**: one fact table (`fact_trips`) surrounded by five dimension tables. All Gold objects are **tables** rebuilt from the Silver layer by `EXEC gold.load_gold`, and they are the only objects Power BI connects to.

| Object | Type | Grain (one row = …) | Approx. rows |
|---|---|---|---|
| `gold.fact_trips` | Fact | One valid Divvy trip | ~5.4M |
| `gold.dim_date` | Dimension | One calendar day in 2025 | 365 |
| `gold.dim_weather` | Dimension | One day of weather at Chicago O'Hare | 365 |
| `gold.dim_station` | Dimension | One Divvy station (plus one dockless row) | ~3,400 |
| `gold.dim_bike_type` | Dimension | One bike type | 2 |
| `gold.dim_rider_type` | Dimension | One rider type | 2 |

**Relationships:** every dimension relates to `fact_trips` as **one-to-many**. `dim_station` is a **role-playing dimension**: it joins to the fact twice, once as the start station and once as the end station.

---

## 1. gold.fact_trips
**Purpose:** Stores one row per valid bike trip, with keys to every dimension and the trip measures used in analysis.
**Source:** `silver.divvy_trips` (trips that passed all data quality rules).

| Column | Data Type | Description |
|---|---|---|
| `ride_id` | NVARCHAR(50) | Unique trip identifier from Divvy (degenerate dimension), e.g. `455D43BD91D73437`. |
| `date_key` | INT | Foreign key to `dim_date`. Date the trip started, in `YYYYMMDD` format, e.g. `20250704`. |
| `weather_key` | INT | Foreign key to `dim_weather`. Same value as `date_key`; links the trip to that day's weather. |
| `start_station_key` | INT | Foreign key to `dim_station` for the station where the trip started. |
| `end_station_key` | INT | Foreign key to `dim_station` for the station where the trip ended. |
| `bike_type_key` | INT | Foreign key to `dim_bike_type`. |
| `rider_type_key` | INT | Foreign key to `dim_rider_type`. |
| `started_at` | DATETIME2(3) | Trip start timestamp (local Chicago time), e.g. `2025-07-05 17:15:08.456`. |
| `ended_at` | DATETIME2(3) | Trip end timestamp (local Chicago time). |
| `start_hour` | TINYINT | Hour of day the trip started (0–23). Used for time-of-day analysis. |
| `duration_min` | DECIMAL(10,2) | Trip length in minutes. Always between 1 and 1,440 (24 hours). |
| `distance_km` | DECIMAL(8,3) | Straight-line distance between start and end coordinates (haversine formula). This is not the actual route ridden, and round trips show ~0 km. |

---

## 2. gold.dim_date
**Purpose:** Calendar attributes for slicing trips by time: day of week, month, season, weekends, and US federal holidays.
**Source:** Generated in SQL for every day of 2025.

| Column | Data Type | Description |
|---|---|---|
| `date_key` | INT | Primary key in `YYYYMMDD` format, e.g. `20250704`. |
| `full_date` | DATE | Calendar date, e.g. `2025-07-04`. |
| `year` | INT | Calendar year, e.g. `2025`. |
| `quarter` | INT | Calendar quarter (1–4). |
| `month_num` | INT | Month number (1–12). Use to sort `month_name` in Power BI. |
| `month_name` | NVARCHAR(10) | Month name, e.g. `July`. |
| `week_of_year` | INT | ISO week number (1–53). |
| `day_of_week_num` | INT | Day of week, Monday = 1 through Sunday = 7. Use to sort `day_name`. |
| `day_name` | NVARCHAR(10) | Day name, e.g. `Friday`. |
| `is_weekend` | BIT | `1` for Saturday and Sunday, otherwise `0`. |
| `is_holiday` | BIT | `1` for US federal holidays, otherwise `0`. |
| `holiday_name` | NVARCHAR(50) | Holiday name, e.g. `Independence Day`; `n/a` on regular days. |
| `season` | NVARCHAR(10) | Meteorological season: `Winter` (Dec–Feb), `Spring` (Mar–May), `Summer` (Jun–Aug), `Fall` (Sep–Nov). |

---

## 3. gold.dim_weather
**Purpose:** Daily weather conditions, used to measure how weather affects ridership.
**Source:** `silver.noaa_weather` (NOAA GHCN-Daily, station USW00094846, Chicago O'Hare International Airport). All values are converted to metric in the Silver layer.

| Column | Data Type | Description |
|---|---|---|
| `weather_key` | INT | Primary key in `YYYYMMDD` format; matches `date_key`. |
| `weather_date` | DATE | Date of the observation. |
| `temp_max_c` | DECIMAL(4,1) | Maximum temperature (°C). |
| `temp_min_c` | DECIMAL(4,1) | Minimum temperature (°C). |
| `temp_avg_c` | DECIMAL(4,1) | Average temperature (°C), calculated as (max + min) / 2 because the source `TAVG` field is empty. |
| `precipitation_mm` | DECIMAL(6,1) | Total precipitation (mm). Includes melted snow. |
| `snowfall_mm` | DECIMAL(6,1) | New snowfall (mm). |
| `snow_depth_mm` | DECIMAL(6,1) | Snow depth on the ground (mm). |
| `wind_speed_kmh` | DECIMAL(5,1) | Average daily wind speed (km/h). |
| `weather_condition` | NVARCHAR(20) | Daily category: `Snow` (any snowfall), `Heavy Rain` (≥ 10 mm), `Rain` (≥ 1 mm), otherwise `Dry`. |
| `temp_category` | NVARCHAR(20) | Category based on `temp_avg_c`: `Freezing` (< 0 °C), `Cold` (0–10), `Mild` (10–20), `Warm` (20–27), `Hot` (≥ 27). |

**Limitation:** O'Hare is about 25 km from downtown Chicago, where most stations are, so local conditions may differ slightly.

---

## 4. gold.dim_station
**Purpose:** One row per Divvy station, with a clean name and coordinates for mapping.
**Source:** Start and end stations from `silver.divvy_trips`.

| Column | Data Type | Description |
|---|---|---|
| `station_key` | INT | Surrogate primary key generated in the warehouse. `0` = the dockless row. |
| `station_id` | NVARCHAR(50) | Station identifier from Divvy, e.g. `CHI00285`; `n/a` for the dockless row. |
| `station_name` | NVARCHAR(255) | Cleaned station name, e.g. `Lincoln Ave & Diversey Pkwy`. |
| `latitude` | DECIMAL(9,6) | Station latitude. |
| `longitude` | DECIMAL(9,6) | Station longitude. |
| `is_dockless` | BIT | `1` for the special `No Station (Dockless)` row, otherwise `0`. |

**Business rules:**
- **One row per `station_id`.** Some IDs appear with more than one name in the source; the **most frequently used name** is kept.
- **Coordinates** are the average of **classic-bike** trips at that station. Classic bikes always dock at the station, while e-bike coordinates are rounded to 2 decimal places.
- **Dockless trips:** electric bikes can be parked away from a station. These trips point to a single row named `No Station (Dockless)` and are excluded from station-level analysis.

---

## 5. gold.dim_bike_type
**Purpose:** Type of bike used for the trip.
**Source:** `silver.divvy_trips.bike_type`.

| Column | Data Type | Description |
|---|---|---|
| `bike_type_key` | INT | Surrogate primary key. |
| `bike_type` | NVARCHAR(20) | `Classic` (pedal bike, must dock at a station) or `Electric` (pedal-assist e-bike, can be parked dockless). |

---

## 6. gold.dim_rider_type
**Purpose:** Type of customer who took the trip. This is the central dimension for the business question of converting casual riders into members.
**Source:** `silver.divvy_trips.rider_type`.

| Column | Data Type | Description |
|---|---|---|
| `rider_type_key` | INT | Surrogate primary key. |
| `rider_type` | NVARCHAR(10) | `Member` or `Casual`. |
| `description` | NVARCHAR(100) | `Member`: annual membership holder. `Casual`: single-ride or day-pass customer. |

---

## Data Lineage
```
Divvy monthly CSVs ─► bronze.divvy_trips ─► silver.divvy_trips ─► gold.fact_trips
                                                              ├─► gold.dim_station
                                                              ├─► gold.dim_bike_type
                                                              └─► gold.dim_rider_type
NOAA daily CSV ─────► bronze.noaa_weather ─► silver.noaa_weather ─► gold.dim_weather
(generated in SQL) ──────────────────────────────────────────────► gold.dim_date
```
