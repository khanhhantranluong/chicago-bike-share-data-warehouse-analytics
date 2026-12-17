# 🚲 Chicago Bike-Share Data Warehouse & Analytics

![SQL Server](https://img.shields.io/badge/SQL%20Server-2022-CC2927?logo=microsoftsqlserver&logoColor=white)
![T-SQL](https://img.shields.io/badge/Language-T--SQL-blue)
![Docker](https://img.shields.io/badge/Runs%20on-Docker-2496ED?logo=docker&logoColor=white)
![VS Code](https://img.shields.io/badge/Editor-VS%20Code-007ACC?logo=visualstudiocode&logoColor=white)
![License](https://img.shields.io/badge/License-MIT-green)

An end-to-end **SQL Server data warehouse** that integrates **5.4 million Divvy bike-share trips** with **NOAA daily weather data** for Chicago (2025), from raw CSV files to a business-ready star schema and a set of SQL analyses on rider behavior, weather impact, and station operations.

---

## 📌 Key Insights

| # | Insight | Evidence |
|---|---|---|
| 1 | **Casual riders ride for leisure, members ride to get somewhere.** | Casual trips last **63% longer** on average (19.9 vs. 12.2 min) and are **3.7× more likely** to be round trips (8.1% vs. 2.2%). |
| 2 | **Weekends belong to casual riders.** | Casual share rises from **31.1%** on weekdays to **46.7%** on weekends; on Saturdays, casual riders almost match members (7,607 vs. 8,459 trips per day). |
| 3 | **Casual demand is extremely seasonal.** | Casual trips are **11.8×** higher in summer than in winter (members: **3.6×**). Casual share climbs from 17% in January to 42% in June–August. |
| 4 | **Temperature drives demand more than rain.** | Daily trips and temperature are strongly correlated (**r = 0.906**). Rainy days cut trips by only **~7%**, while snowy days have **75% fewer** trips. |
| 5 | **Casual riders are more weather-sensitive.** | In summer, wet days reduce casual trips by **17.9%** but member trips by only **12.4%**. |

➡️ See [Analysis & Findings](#-analysis--findings) for the full results and [Recommendations](#-recommendations) for what Divvy could do with them.

---

## 📖 Table of Contents
1. [Project Overview](#-project-overview)
2. [Data Architecture](#️-data-architecture)
3. [Data Sources](#-data-sources)
4. [Data Flow](#-data-flow)
5. [ETL Pipeline](#️-etl-pipeline)
6. [Data Integration](#-data-integration)
7. [Data Model](#-data-model)
8. [Data Quality Testing](#-data-quality-testing)
9. [Analysis & Findings](#-analysis--findings)
10. [Recommendations](#-recommendations)
11. [Tech Stack](#️-tech-stack)
12. [Repository Structure](#-repository-structure)
13. [How to Run](#️-how-to-run)
14. [Challenges & Lessons Learned](#-challenges--lessons-learned)
15. [Limitations](#️-limitations)
16. [License & Data Sources](#-license--data-sources)

---

## 🎯 Project Overview

### Business Context
**Divvy** is Chicago's public bike-share system. Riders are either **members** (annual pass) or **casual riders** (single ride or day pass). Converting casual riders into members is a key growth goal, and keeping bikes available at the right stations is a constant operational challenge.

### Objectives
**Part 1: Data Engineering.** Build a SQL Server data warehouse that:
- Loads 12 monthly trip files and a daily weather file
- Supports **incremental loading**, so new monthly files can be added without reloading history
- Logs every ETL run for monitoring
- Cleans data with explicit, auditable quality rules
- Integrates trips and weather into a **star schema** for analysis

**Part 2: Data Analysis.** Use SQL to answer eight business questions:

| Area | # | Question |
|---|---|---|
| Rider behavior | Q1 | How do members and casual riders differ in trip count, duration, time of day, and day of week? |
| | Q2 | Which stations are most popular with casual riders? |
| | Q3 | How does demand change by month and season? |
| Weather impact | Q4 | How much do rain and snow reduce ridership compared with dry days? |
| | Q5 | Are casual riders more sensitive to weather than members? |
| | Q6 | In what temperature range is ridership highest? |
| Operations | Q7 | Which stations have the biggest imbalance between bikes taken and bikes returned? |
| | Q8 | When are the peak hours at the busiest stations? |

---

## 🏛️ Data Architecture

The warehouse follows the **Medallion Architecture** (Bronze → Silver → Gold).

![Data Architecture](docs/data_architecture.png)

| Layer | Purpose | Object Type | Load Method | Transformations |
|---|---|---|---|---|
| 🥉 **Bronze** | Store raw data exactly as received | Tables | Trips: **incremental** (one file at a time)<br>Weather: full load | None (all columns stored as text) |
| 🥈 **Silver** | Clean, standardize, and type the data | Tables | Trips: **incremental**<br>Weather: full load | Type conversion, 10 quality rules, standardization, unit conversion, derived columns |
| 🥇 **Gold** | Business-ready star schema | Tables | Full refresh in one transaction | Integration of trips + weather, surrogate keys, business rules |
| ⚙️ **Meta** | Control and monitoring | Tables | Written by every procedure | Tracks loaded files and logs every run |

---

## 📦 Data Sources

| Source | Description | Format | Size | Grain |
|---|---|---|---|---|
| **Divvy Trip Data** | Every bike-share trip in Chicago, Jan–Dec 2025 | 12 monthly CSV files | ~1.1 GB, 5,552,994 rows | One row per trip |
| **NOAA Daily Weather** | Daily weather at Chicago O'Hare International Airport (station `USW00094846`), 2025 | 1 CSV file | 365 rows | One row per day |
 
**Divvy columns:** ride ID, bike type, start/end time, start/end station (name, ID, coordinates), rider type.
**NOAA columns:** max/min temperature, precipitation, snowfall, snow depth, average wind speed.
 
The **NOAA weather file is included** in this repository (`datasets/weather/`, 40 KB, public domain). The **Divvy trip files are not included** because of their size (~1.1 GB) and license; download links are in [How to Run](#️-how-to-run).
 
---

## 🔀 Data Flow

![Data Flow](docs/data_flow.png)

- Trips and weather travel through Bronze and Silver **separately**, and only meet in Gold.
- Silver splits trips into **valid rows** (`silver.divvy_trips`) and **rejected rows** (`silver.divvy_trips_rejected`), so no data is silently deleted.
- One Silver trips table produces **four Gold tables**: the fact table plus the station, bike type, and rider type dimensions.
- `gold.dim_date` has no source file: it is **generated in SQL** from the date range of the trips.

---

## ⚙️ ETL Pipeline

### 🥉 Bronze: Raw Load with Incremental Loading and Logging

**What it does:** loads each CSV file as-is into SQL Server using `BULK INSERT`.

**Key features:**
- **Incremental loading.** `meta.loaded_files` records every file that has been loaded successfully. Before loading, the procedure checks this table and **skips** files that are already there. A new month is added with one command:
  ```sql
  EXEC bronze.load_divvy_month @yyyymm = '202601';
  ```
- **ETL logging.** Every run writes a row to `meta.etl_log` with start/end time, duration, row count, and status (`SUCCESS`, `SKIPPED`, or `FAILED`), plus the error message on failure.
- **Error isolation.** Each file is loaded inside `TRY...CATCH`: if one file fails, it is logged and the remaining months still load.
- **Crash recovery.** A file is only marked as loaded after it fully succeeds. If a run is interrupted, the next run deletes any partial rows for that file and reloads it.
- **Lineage.** Every row stores the `source_file` it came from.
- **All columns stored as text.** A malformed value can never break the load; types are fixed in Silver.

| Procedure | Purpose |
|---|---|
| `bronze.load_bronze` | Entry point: loads all 12 months for a year, then weather |
| `bronze.load_divvy_month` | Loads one monthly trip file (incremental) |
| `bronze.load_weather` | Reloads the weather file (full load; only 365 rows) |

### 🥈 Silver: Cleaning, Standardization, and Enrichment

**Trips (incremental, one Bronze file at a time, each inside a transaction):**

1. **Type conversion:** text → `DATETIME2`, `FLOAT`/`DECIMAL`. Empty strings are converted to `NULL` first, because SQL Server would otherwise turn them into `0` or `1900-01-01`.
2. **Data quality rules.** Each trip is checked against 10 rules; the first rule it fails becomes its `reject_reason`, and the row goes to `silver.divvy_trips_rejected` instead of being deleted.

| Rule | Rows rejected |
|---|---|
| Under 1 minute (false starts, re-docks) | 147,372 |
| Over 24 hours (lost or stolen bikes) | 5,585 |
| Missing coordinates | 159 |
| Before analysis period (trips starting in 2024) | 53 |
| Negative duration | 29 |
| Outside the Chicago service area | 12 |
| Missing ride_id, invalid timestamp, duplicate ride_id, unknown bike/rider type | 0 |
| **Total rejected** | **153,210 (2.8%)** |
| **Valid trips** | **5,399,784** |

3. **Standardization:**
   - Station names: trimmed (8,000+ names had extra spaces) and cleaned of `*` and `(Temp)` markers
   - Labels: `classic_bike` → `Classic`, `member` → `Member`
   - Missing stations labeled `No Station (Dockless)`. Profiling showed **only electric bikes** have missing stations, because e-bikes can be parked away from docks. This is a feature of the service, not a data error.
4. **Derived columns:** `ride_date`, `start_hour`, `duration_min`, and `distance_km` (straight-line distance using the haversine formula).

**Weather (full load):**
- **Unit conversion:** °F → °C, inches → mm, mph → km/h
- **Missing average temperature:** the source `TAVG` field is empty for this station, so it is calculated as (max + min) / 2
- **Categories:** `weather_condition` (Dry / Rain / Heavy Rain / Snow) and `temp_category` (Freezing / Cold / Mild / Warm / Hot)

### 🥇 Gold: Star Schema

`gold.load_gold` rebuilds the whole star schema **inside one transaction**: if any step fails, Gold rolls back to its previous state instead of being left half-built.

- **Surrogate keys** for every dimension; date keys use the `YYYYMMDD` format (e.g. `20250704`).
- **Station cleanup:** some station IDs appear with several names in the source, so `dim_station` keeps the **most frequently used name**. Coordinates are the average of **classic-bike** trips, because classic bikes always dock at the station while e-bike coordinates are rounded.
- **No silent data loss:** all foreign key columns in the fact table are `NOT NULL`, so a trip that cannot be matched to a dimension stops the load with an error instead of disappearing.
- **US federal holidays** are flagged in `dim_date`.

Gold is built as **tables rather than views**: building `dim_station` means aggregating ~11 million station visits, which would be too slow to repeat on every query.

---

## 🔗 Data Integration

Trips and weather are joined on **`ride_date = weather_date`** (one weather day : many trips).

| Challenge | Detail | How it's handled |
|---|---|---|
| **Different grain** | Trips are timestamped to the second; weather is daily | `started_at` is reduced to `ride_date` in Silver before joining |
| **Different units** | NOAA reports °F, inches, and mph | Converted to °C, mm, and km/h in Silver |
| **Different location detail** | Thousands of stations across the city, but one weather station at O'Hare airport | Accepted and documented as a limitation |
| **Trips crossing midnight** | A trip can start at 23:50 and end at 00:20 the next day | A trip belongs to the day it **started** |
| **Missing days** | A missing weather day would leave trips without weather | Checked in `quality_checks_silver.sql`; Gold also fails loudly because foreign keys are `NOT NULL` |

Station data has no separate source file: station names and coordinates are embedded in every trip, so `dim_station` is **extracted** from the trips in Gold.

---

## ⭐ Data Model

![Data Model](docs/data_model.png)

| Table | Type | Grain (one row = …) | Rows |
|---|---|---|---|
| `gold.fact_trips` | Fact | One valid trip | 5,399,784 |
| `gold.dim_date` | Dimension | One calendar day | 365 |
| `gold.dim_weather` | Dimension | One day of weather | 365 |
| `gold.dim_station` | Dimension | One station (+1 dockless row) | ~3,400 |
| `gold.dim_bike_type` | Dimension | One bike type | 2 |
| `gold.dim_rider_type` | Dimension | One rider type | 2 |

`dim_station` is a **role-playing dimension**: the fact table references it twice, as `start_station_key` and `end_station_key`.

📄 Column-level documentation: [docs/data_catalog.md](docs/data_catalog.md)
📄 Naming rules: [docs/naming_conventions.md](docs/naming_conventions.md)

---

## ✅ Data Quality Testing

Each layer has its own test script in `tests/`. Every check states its expected result, and most are written to return **no rows** when the data is correct.

| Script | Checks | Examples |
|---|---|---|
| `quality_checks_silver.sql` | 22 | Every Bronze row is either accepted or rejected (per file); no duplicate or `NULL` keys; durations and coordinates within valid ranges; station names fully cleaned; no missing weather days; unit conversions match Bronze; every trip date has weather |
| `quality_checks_gold.sql` | 18 | Fact row count equals Silver; **total duration and distance match Silver exactly**; no gaps in `dim_date`; one row per station ID; referential integrity; dockless trips are e-bikes only |

---

## 📊 Analysis & Findings

All analysis queries are in [`analytics/`](analytics/) and read only from the Gold layer.

| File | Questions |
|---|---|
| [`01_overview.sql`](analytics/01_overview.sql) | Data exploration and headline KPIs |
| [`02_rider_behavior.sql`](analytics/02_rider_behavior.sql) | Q1–Q3 |
| [`03_weather_impact.sql`](analytics/03_weather_impact.sql) | Q4–Q6 |
| [`04_operations.sql`](analytics/04_operations.sql) | Q7–Q8 |

### Overview (2025)
| Metric | Value |
|---|---|
| Total trips | **5,399,784** |
| Member share | **64.5%** |
| Electric bike share | **64.0%** |
| Busiest month | **August** (766,648 trips) |
| Quietest month | **January** (135,736 trips) |

### Q1. Member vs. Casual

| Metric | Member | Casual |
|---|---|---|
| Average duration | 12.2 min | 19.9 min |
| Median duration | 8.7 min | 11.9 min |
| Round trips (same start and end station) | 2.2% | 8.1% |

**Average trips per day by day of week:**

| Day | Member | Casual | Casual share |
|---|---|---|---|
| Monday | 9,487 | 4,216 | 30.8% |
| Tuesday | 10,625 | 4,171 | 28.2% |
| Wednesday | 10,193 | 4,014 | 28.3% |
| Thursday | 10,869 | 4,767 | 30.5% |
| Friday | 9,972 | 5,893 | 37.1% |
| **Saturday** | 8,459 | **7,607** | **47.4%** |
| Sunday | 7,203 | 6,095 | 45.8% |

**Findings:**
- Members ride **shorter, more direct trips** that peak on weekdays, consistent with commuting.
- Casual riders take **longer trips**, are almost **4× as likely to return to their starting station**, and ride most on weekends, all signs of **leisure use**.
- Both groups peak at **5 PM**.

### Q2. Casual Hotspots

| Rank | Station | Casual trips | Casual share |
|---|---|---|---|
| 1 | Navy Pier | 41,987 | 79.1% |
| 2 | DuSable Lake Shore Dr & Monroe St | 24,073 | 79.0% |
| 3 | Michigan Ave & Oak St | 18,393 | 65.6% |
| 4 | DuSable Lake Shore Dr & North Blvd | 16,053 | 58.4% |
| 5 | Millennium Park | 14,667 | 70.8% |

**Finding:** casual riders cluster at **lakefront and tourist landmarks**, while the top member stations (e.g. Kingsbury St & Kinzie St, Clinton St & Washington Blvd) are in the **downtown business district**.

### Q3. Seasonality

| Season | Member trips | Casual trips |
|---|---|---|
| Winter (Dec–Feb) | 343,792 | 77,482 |
| Spring (Mar–May) | 780,370 | 363,763 |
| Summer (Jun–Aug) | 1,253,032 | 910,623 |
| Fall (Sep–Nov) | 1,106,950 | 563,772 |
| **Summer ÷ Winter** | **3.6×** | **11.8×** |

**Finding:** member riding continues year-round, while casual riding almost disappears in winter. Casual share ranges from **17.2% in January to 42.3% in June**.

### Q4. Rain and Snow

| Weather | Days | Avg trips per day | vs. Dry |
|---|---|---|---|
| Dry | 265 | 16,049 | — |
| Rain (1–10 mm) | 48 | 14,896 | **−7.2%** |
| Heavy Rain (≥ 10 mm) | 21 | 14,590 | **−9.1%** |
| Snow | 31 | 4,046 | **−74.8%** |

**Finding:** rain has a **surprisingly small** effect on daily ridership. The snow figure overstates the weather effect, because snow only falls in winter, when ridership is already low. Query `Q4.2` separates the two by comparing wet and dry days **within the same month**.

### Q5. Weather Sensitivity by Rider Type
To remove the season effect, wet and dry days are compared **in summer only** (June–August):

| Rider type | Change on wet days vs. dry days |
|---|---|
| Member | **−12.4%** |
| Casual | **−17.9%** |

**Finding:** casual riders are about **1.4× more sensitive** to bad weather than members, consistent with leisure riding being optional and commuting less so.

### Q6. Temperature
- Correlation between daily average temperature and daily trips: **r = 0.906** (very strong).
- Temperature explains far more of the day-to-day variation in demand than rain does.

### Q7. Station Imbalance

| Issue | Station | Net bikes per day |
|---|---|---|
| Bikes pile up | St. Clair St & Erie St | **+5.5** |
| Bikes pile up | Franklin St & Monroe St | +4.2 |
| Bikes pile up | DuSable Lake Shore Dr & North Blvd | +2.9 |
| Runs empty | Columbus Dr & Randolph St | **−4.1** |
| Runs empty | Field Museum | −4.0 |
| Runs empty | Cityfront Plaza Dr & Pioneer Ct | −3.8 |

**Finding:** these stations steadily gain or lose bikes every day, so they need regular rebalancing. Query `Q7.2` shows at which hours the imbalance builds up.

### Q8. Peak Hours
- System-wide demand peaks at **5 PM**, followed by 4 PM and 6 PM, for both rider types.
- Query `Q8.1` lists the weekday and weekend peak hour for each of the 10 busiest stations.

---

## 💡 Recommendations

1. **Target membership campaigns at lakefront stations on summer weekends.** Navy Pier and the Lake Shore Drive stations are where casual riders are concentrated, and summer weekends are when they ride most.
2. **Launch campaigns in spring, not summer.** Casual share rises steeply from March to June; reaching riders early gives them a full season to get value from a membership.
3. **Offer a "weekend" or "summer" membership.** Casual demand is 11.8× higher in summer and peaks on weekends, so a seasonal pass may convert riders who would never buy an annual one.
4. **Plan bike availability with the temperature forecast.** Temperature (r = 0.906) is a much better demand signal than rain, which reduces trips by only ~7%.
5. **Schedule maintenance on cold and snowy days.** Ridership drops by ~75% on snowy days, so taking bikes out of service then has the smallest impact on riders.
6. **Prioritize rebalancing at the most imbalanced stations**, such as St. Clair St & Erie St (bikes pile up) and Columbus Dr & Randolph St (runs empty).

---

## 🛠️ Tech Stack

| Tool | Usage |
|---|---|
| **SQL Server 2022** | Database engine, running in a Docker container |
| **T-SQL** | DDL, stored procedures, transformations, quality checks, analysis |
| **Docker Desktop** | Runs SQL Server on macOS |
| **VS Code + SQL Server (mssql) extension** | Writing and running queries |
| **Draw.io** | Architecture, data flow, and data model diagrams |
| **Git & GitHub** | Version control |

---

## 📂 Repository Structure

```
chicago-bikeshare-data-warehouse/
│
├── analytics/                           # Business analysis queries (read from Gold only)
│   ├── 01_overview.sql
│   ├── 02_rider_behavior.sql
│   ├── 03_weather_impact.sql
│   └── 04_operations.sql
│
├── datasets/
│   ├── divvy/                           # 12 monthly trip files (not committed, see How to Run)
│   └── weather/
│       └── noaa_chicago_ohare_2025.csv  # NOAA daily weather (included)
│
├── docs/                                # Documentation and diagrams
│   ├── data_architecture.png
│   ├── data_flow.png
│   ├── data_model.png
│   ├── data_catalog.md                  # Column-level description of the Gold layer
│   └── naming_conventions.md            # Naming rules for all objects and files
│
├── scripts/                             # Builds the warehouse
│   ├── init_database.sql                # Creates the database and schemas
│   ├── bronze/
│   │   ├── ddl_bronze.sql               # Bronze tables + meta tables
│   │   └── proc_load_bronze.sql         # Incremental load with logging
│   ├── silver/
│   │   ├── ddl_silver.sql
│   │   └── proc_load_silver.sql         # Cleaning, quality rules, unit conversion
│   └── gold/
│       ├── ddl_gold.sql                 # Star schema tables
│       └── proc_load_gold.sql           # Builds dimensions and fact
│
├── tests/                               # Data quality checks
│   ├── quality_checks_silver.sql
│   └── quality_checks_gold.sql
│
├── LICENSE
└── README.md
```

---

## ▶️ How to Run

> Built on **macOS**, with SQL Server running in **Docker**. On Windows, install SQL Server directly and skip steps 1, 3, and 4.

### 1. Start SQL Server in Docker
```bash
docker run -e 'ACCEPT_EULA=Y' -e 'MSSQL_SA_PASSWORD=<YourStrongPassword>' \
  -p 1433:1433 --name sqlserver --platform linux/amd64 \
  --restart unless-stopped \
  -d mcr.microsoft.com/mssql/server:2022-latest
```
Give Docker at least **4–6 GB of memory** (Docker Desktop → Settings → Resources) and make sure you have **20 GB+ of free disk space**.

### 2. Download the data
- **Divvy:** download the 12 files `202501` to `202512` from the [Divvy trip data index](https://divvy-tripdata.s3.amazonaws.com/index.html), unzip them into `datasets/divvy/`.
- **NOAA:** already included at `datasets/weather/noaa_chicago_ohare_2025.csv`. To rebuild it yourself, order **Daily Summaries** for station `GHCND:USW00094846` (2025-01-01 to 2025-12-31) from [NOAA Climate Data Online](https://www.ncei.noaa.gov/cdo-web/datasets/GHCND/stations/GHCND:USW00094846/detail) with the columns `PRCP, SNOW, SNWD, TMAX, TMIN, AWND`.

### 3. Copy the data into the container
```bash
docker cp ./datasets sqlserver:/var/opt/mssql/datasets
```
⚠️ If `/var/opt/mssql/datasets` already exists in the container, `docker cp` nests the folder (`datasets/datasets/...`). Remove it first with `docker exec -u root sqlserver rm -rf /var/opt/mssql/datasets`.

### 4. Give SQL Server permission to read the files
```bash
docker exec -u root sqlserver chown -R mssql /var/opt/mssql/datasets
```

### 5. Build and load the warehouse
Run in this order:

| Step | Script / command |
|---|---|
| 1 | `scripts/init_database.sql` |
| 2 | `scripts/bronze/ddl_bronze.sql`, then `scripts/bronze/proc_load_bronze.sql` |
| 3 | `EXEC bronze.load_bronze @year = 2025;` |
| 4 | `scripts/silver/ddl_silver.sql`, then `scripts/silver/proc_load_silver.sql` |
| 5 | `EXEC silver.load_silver;` |
| 6 | `tests/quality_checks_silver.sql` |
| 7 | `scripts/gold/ddl_gold.sql`, then `scripts/gold/proc_load_gold.sql` |
| 8 | `EXEC gold.load_gold;` |
| 9 | `tests/quality_checks_gold.sql` |
| 10 | Any file in `analytics/` |

Check the ETL log at any time:
```sql
SELECT * FROM meta.etl_log ORDER BY log_id;
```

---

## 🧗 Challenges & Lessons Learned

| Challenge | What happened | Solution |
|---|---|---|
| **SQL Server crashed mid-load** | The session was killed while loading July, the largest file (~150 MB). | Increased Docker's memory, switched the database to `SIMPLE` recovery to keep the transaction log small, and added cleanup of partial rows. Incremental loading meant the rerun **skipped the 6 months already loaded** and resumed from July. |
| **Disk filled up to 100%** | Repeated loads and a growing transaction log filled the disk, and Docker stopped. | Freed space, truncated the staging table, and shrank the log file. Lesson: check free space before heavy loads. |
| **Hidden line-ending mismatch** | Divvy files use Windows line endings (CRLF), the NOAA file uses Unix (LF). The wrong setting would leave an invisible character in the last column, so filters like `= 'member'` would silently fail. | Profiled both files and set `ROWTERMINATOR` separately for each. |
| **Empty strings hiding missing values** | SQL Server converts `''` to `0` (numbers) or `1900-01-01` (dates) instead of `NULL`. | Wrapped every conversion in `NULLIF(TRIM(x), '')`. |
| **Station data inconsistencies** | Some station IDs had several names, and some names had several IDs. | One row per ID in `dim_station`, keeping the most frequently used name. |
| **Seasonality distorting the weather analysis** | Whole-year numbers made snow look like it cut ridership by 75%, mixing the weather effect with the winter effect. | Added within-month and summer-only comparisons. |
| **`docker cp` nested folders** | Copying into an existing folder created `datasets/datasets/`, so `BULK INSERT` couldn't find the files. | Removed the old folder before copying. The `TRY...CATCH` logging made the cause easy to find. |

---

## ⚠️ Limitations

- **One weather station.** Weather comes from O'Hare airport, ~25 km from downtown, where most stations are. Local conditions (e.g. lake-effect weather along the shore) may differ.
- **Daily weather only.** A short afternoon storm and a full day of rain both count as a "rain day". Hourly weather data would allow a more precise analysis.
- **Day boundaries.** NOAA daily summaries generally use local standard time, while Divvy timestamps follow daylight saving time, so from March to November the two "days" can be offset by about one hour.
- **Straight-line distance.** `distance_km` is the direct distance between start and end points, not the actual route ridden. Round trips show ~0 km.
- **No rider IDs.** Trips are anonymized, so the data shows trips, not individual riders. It is not possible to tell how many unique people ride, or whether a casual rider later became a member.
- **One year of data.** Findings describe 2025 only and may not hold in years with unusual weather.

---

## 📜 License & Data Sources
 
**Code:** licensed under the [MIT License](LICENSE).
 
**Data:**
- **Divvy trip data:** © Lyft Bikes and Scooters, LLC ("Bikeshare"), provided under the [Divvy Data License Agreement](https://divvybikes.com/data-license-agreement). Source: https://divvybikes.com/system-data. **Not redistributed** in this repository; download from the source.
- **Weather data:** NOAA National Centers for Environmental Information (NCEI), Global Historical Climatology Network – Daily (GHCN-D), station USW00094846 (Chicago O'Hare International Airport). Public domain; **included** in `datasets/weather/` for reproducibility.

## 🙏 Acknowledgements
The warehouse architecture (Medallion layers, naming conventions) was inspired by the SQL Data Warehouse course by Baraa Khatib Salkini ([Data With Baraa](https://www.youtube.com/@DataWithBaraa)). The dataset selection, incremental ETL with logging, data quality framework, weather integration, star schema design, and analysis are my own work.

---

## 👋 About Me
 
Hi, I'm **Han Tran**! I study **Business Analytics and Psychology** at DePauw University (Class of 2029). Psychology made me curious about *why* people behave the way they do; analytics gives me the tools to find out at scale. This project is a good example: the most interesting question wasn't "how many trips?" but "what makes a casual rider different from a member, and what would make them stay?"
 
**What I've been up to:**
- 📊 **Data Analyst Intern** at FPT Software: built star-schema models, 25+ DAX measures, and Power BI dashboards on ~100K orders
- 🤝 **Pro-bono consultant** for a local café: designing customer surveys and analyzing sales data
- 🥈 **2nd place**, Tenzer Data Visualization Contest (Tableau), Fall 2025
- 👩‍💻 **Secretary**, Women in Computer Science at DePauw
 
I'm looking for **data analyst internship opportunities**. If you have questions about this project or just want to talk data, I'd love to hear from you.
 
📫 [LinkedIn](https://www.linkedin.com/in/khanh-han-tran-45387a417/) · [Email](mailto:khanhhantran_2029@depauw.edu) · [GitHub](https://github.com/khanhhantranluong)
