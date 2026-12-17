# Naming Conventions

This document defines the naming rules for schemas, tables, columns, stored procedures, and files in this project.

## Table of Contents
1. [General Principles](#general-principles)
2. [Schemas](#schemas)
3. [Table Naming](#table-naming)
4. [Column Naming](#column-naming)
5. [Stored Procedures](#stored-procedures)
6. [Indexes and Variables](#indexes-and-variables)
7. [Data Values](#data-values)
8. [Files and Folders](#files-and-folders)
9. [Analytics Files](#analytics-files)

---

## General Principles
- **Naming Conventions**: Use snake_case, with lowercase letters and underscores (`_`) to separate words.
- **Language**: Use English for all names.
- **Avoid Reserved Words**: Do not use SQL reserved words as object names.

## Schemas
| Schema | Purpose |
|---|---|
| `bronze` | Raw data, loaded as-is from source files |
| `silver` | Cleaned, standardized, typed data |
| `gold` | Business-ready star schema for analysis |
| `meta` | ETL control and logging tables |

## Table Naming

### **Bronze Rules**
- All names must start with the source system name, and table names must match their original names without renaming.
- **`<sourcesystem>_<entity>`**  
  - `<sourcesystem>`: Name of the source system (e.g., `divvy`, `noaa`).  
  - `<entity>`: Exact table name from the source system.  
  - Example: `bronze.divvy_trips` → Trips information from Divvy.

### **Silver Rules**
- All names must start with the source system name, and table names must match their original names without renaming.
- **`<sourcesystem>_<entity>`**  
  - `<sourcesystem>`: Name of the source system (e.g., `divvy`, `noaa`).  
  - `<entity>`: Exact table name from the source system.  
  - Example: `silver.noaa_weather` → Weather information from the NOAA.

**Suffixes for helper tables:**
| Suffix | Meaning | Example |
|---|---|---|
| `_stage` | Temporary landing table for `BULK INSERT`, emptied on every load | `bronze.divvy_trips_stage` |
| `_rejected` | Rows that failed data quality rules, with the reason | `silver.divvy_trips_rejected` |

### Gold:
- All names must use meaningful, business-aligned names for tables, starting with the category prefix.
- **`<category>_<entity>`**  
  - `<category>`: Describes the role of the table, such as `dim` (dimension) or `fact` (fact table).  
  - `<entity>`: Descriptive name of the table, aligned with the business domain (e.g., `station`, `date`, `rider_type`).  
  - Examples:
    - `dim_station` → Dimension table for station data.  
    - `fact_trips` → Fact table containing trips information.  

| Prefix | Meaning | Examples |
|---|---|---|
| `fact_` | Fact table: events and measures | `fact_trips` |
| `dim_` | Dimension table: descriptive attributes | `dim_date`, `dim_station`, `dim_rider_type` |

### Meta: describe the purpose
| Table | Purpose |
|---|---|
| `meta.loaded_files` | Bronze files already loaded (incremental load) |
| `meta.silver_loaded_files` | Bronze files already processed by Silver |
| `meta.etl_log` | One row per load step: timing, row counts, status, errors |

## Column Naming

### Keys
| Pattern | Meaning | Example |
|---|---|---|
| `<entity>_key` | Surrogate key generated in the warehouse (Gold) | `station_key`, `rider_type_key` |
| `<entity>_id` | Identifier from the source system | `ride_id`, `station_id` |

Date-based keys use the `YYYYMMDD` integer format: `date_key = 20250704`.

### Suffixes by data type
| Suffix / Prefix | Meaning | Examples |
|---|---|---|
| `_at` | Timestamp (date + time) | `started_at`, `ended_at`, `loaded_at` |
| `_date` | Date only | `ride_date`, `weather_date` |
| `is_` | Yes/no flag (`BIT`: 1 = yes) | `is_weekend`, `is_holiday`, `is_dockless` |
| `_num` | Numeric version of a text attribute, used for sorting | `month_num`, `day_of_week_num` |
| `_name` | Text label | `station_name`, `month_name` |

### Unit suffixes for measures
Every measure states its unit in the name, so nobody has to guess.

| Suffix | Unit | Example |
|---|---|---|
| `_min` | Minutes | `duration_min` |
| `_km` | Kilometers | `distance_km` |
| `_c` | Degrees Celsius | `temp_avg_c` |
| `_mm` | Millimeters | `precipitation_mm`, `snowfall_mm` |
| `_kmh` | Kilometers per hour | `wind_speed_kmh` |

### Technical (metadata) columns
Added by the warehouse, not from the source.

| Column | Meaning |
|---|---|
| `source_file` | File the row came from (lineage) |
| `loaded_at` | When the row was loaded into Bronze |
| `dwh_create_date` | When the row was created in Silver |
| `rejected_at` | When the row was rejected |
| `reject_reason` | Data quality rule the row failed |

## Stored Procedures
- All stored procedures used for loading data must follow the naming pattern:
- **`load_<layer>`**.
  
  - `<layer>`: Represents the layer being loaded, such as `bronze`, `silver`, or `gold`.
  - Example: 
    - `load_bronze` → Stored procedure for loading data into the Bronze layer.
    - `load_silver` → Stored procedure for loading data into the Silver layer.

## Indexes and Variables
| Object | Pattern | Example |
|---|---|---|
| Nonclustered index | `IX_<schema>_<table>_<column>` | `IX_bronze_divvy_trips_source_file` |
| Variable / parameter | `@snake_case` | `@yyyymm`, `@analysis_start` |
| Temporary table | `#snake_case` | `#batch` |

## Data Values
| Rule | Example |
|---|---|
| Categories use **Title Case** | `Member`, `Casual`, `Classic`, `Electric`, `Heavy Rain` |
| Not applicable / missing ID | `n/a` |
| Missing station (dockless e-bike trips) | `No Station (Dockless)` |
| ETL status values are **UPPERCASE** | `SUCCESS`, `SKIPPED`, `FAILED` |

## Files and Folders
| Item | Pattern | Example |
|---|---|---|
| Table definitions | `scripts/<layer>/ddl_<layer>.sql` | `scripts/silver/ddl_silver.sql` |
| Load procedures | `scripts/<layer>/proc_load_<layer>.sql` | `scripts/gold/proc_load_gold.sql` |
| Data quality tests | `tests/quality_checks_<layer>.sql` | `tests/quality_checks_gold.sql` |
| Diagrams | `docs/<topic>.png` (+ `.drawio` source) | `docs/data_flow.png` |
| Raw data | `datasets/<source>/` | `datasets/divvy/`, `datasets/weather/` |

## Analytics Files
 
### File names: `<NN>_<topic>.sql`
| Part | Rule | Example |
|---|---|---|
| `<NN>` | Two-digit number giving the **reading order**, from general to specific | `01`, `02` |
| `<topic>` | Business area the file covers, in snake_case | `rider_behavior`, `weather_impact` |
 
The number keeps files in a logical order on GitHub; without it they would sort alphabetically.
 
| File | Covers |
|---|---|
| `01_overview.sql` | Data exploration and headline KPIs |
| `02_rider_behavior.sql` | Q1–Q3: member vs. casual, casual hotspots, seasonality |
| `03_weather_impact.sql` | Q4–Q6: rain and snow, weather sensitivity, temperature |
| `04_operations.sql` | Q7–Q8: station imbalance, peak hours |
 
A new topic gets the next number, e.g. `05_holiday_effects.sql`.
 
### Query labels: `Q<question>.<sub-question>`
Every query starts with a comment linking it to a business question in the README:
```sql
-- Q4.2 Fairer comparison: rain vs. dry WITHIN THE SAME MONTH
```
| Part | Meaning |
|---|---|
| `Q4` | Business question 4 in the README |
| `.2` | Second query answering that question |
 
Exploration queries that do not answer a business question use the file number instead: `-- 1.3 Trip duration distribution`.
 
### Rules for analytics queries
- **Read-only**: only `SELECT` statements; never change data.
- **Gold layer only**: query `gold.*` tables, never `bronze` or `silver`.
- **Readable output columns**: name results by meaning and unit, e.g. `avg_daily_trips`, `pct_casual`, `avg_duration_min`.
- **Percent columns** start with `pct_`; **averages** with `avg_`; **counts** use a plural noun (`trips`, `days`).
 
