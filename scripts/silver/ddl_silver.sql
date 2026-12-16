/*
=============================================================
 DDL: Silver Layer
=============================================================
 Silver stores CLEANED data with proper data types:
   - silver.divvy_trips           : valid trips, cleaned + derived columns
   - silver.divvy_trips_rejected  : trips that failed a quality rule, with the reason
   - silver.noaa_weather          : weather converted to metric + weather categories
   - meta.silver_loaded_files     : which Bronze files Silver has already processed

 WARNING: Running this script drops and recreates these tables.
=============================================================
*/

USE ChicagoBikeShareDW;
GO

-- Cleaned trips
IF OBJECT_ID('silver.divvy_trips', 'U') IS NOT NULL DROP TABLE silver.divvy_trips;
CREATE TABLE silver.divvy_trips (
    ride_id            NVARCHAR(50)  NOT NULL PRIMARY KEY,
    bike_type          NVARCHAR(20),          -- Classic / Electric
    rider_type         NVARCHAR(10),          -- Member / Casual
    started_at         DATETIME2(3),
    ended_at           DATETIME2(3),
    ride_date          DATE,                  -- derived: date the trip started
    start_hour         TINYINT,               -- derived: 0-23
    duration_min       DECIMAL(10,2),         -- derived: trip length in minutes
    start_station_id   NVARCHAR(50),          -- 'n/a' for dockless e-bike trips
    start_station_name NVARCHAR(255),         -- 'No Station (Dockless)' when missing
    end_station_id     NVARCHAR(50),
    end_station_name   NVARCHAR(255),
    start_lat          DECIMAL(9,6),
    start_lng          DECIMAL(9,6),
    end_lat            DECIMAL(9,6),
    end_lng            DECIMAL(9,6),
    distance_km        DECIMAL(8,3),          -- derived: straight-line distance (haversine)
    source_file        NVARCHAR(100),
    dwh_create_date    DATETIME2 DEFAULT SYSDATETIME()
);
GO

-- Rejected trips (raw values kept so every rejection can be audited)
IF OBJECT_ID('silver.divvy_trips_rejected', 'U') IS NOT NULL DROP TABLE silver.divvy_trips_rejected;
CREATE TABLE silver.divvy_trips_rejected (
    ride_id        NVARCHAR(50),
    rideable_type  NVARCHAR(50),
    member_casual  NVARCHAR(20),
    started_at     NVARCHAR(50),
    ended_at       NVARCHAR(50),
    start_lat      NVARCHAR(50),
    start_lng      NVARCHAR(50),
    end_lat        NVARCHAR(50),
    end_lng        NVARCHAR(50),
    reject_reason  NVARCHAR(100),
    source_file    NVARCHAR(100),
    rejected_at    DATETIME2 DEFAULT SYSDATETIME()
);
GO

-- Cleaned weather (metric units)
IF OBJECT_ID('silver.noaa_weather', 'U') IS NOT NULL DROP TABLE silver.noaa_weather;
CREATE TABLE silver.noaa_weather (
    weather_date      DATE NOT NULL PRIMARY KEY,
    station_id        NVARCHAR(50),
    station_name      NVARCHAR(255),
    temp_max_c        DECIMAL(4,1),
    temp_min_c        DECIMAL(4,1),
    temp_avg_c        DECIMAL(4,1),           -- derived: (max + min) / 2, source TAVG is empty
    precipitation_mm  DECIMAL(6,1),
    snowfall_mm       DECIMAL(6,1),
    snow_depth_mm     DECIMAL(6,1),
    wind_speed_kmh    DECIMAL(5,1),
    weather_condition NVARCHAR(20),           -- derived: Snow / Heavy Rain / Rain / Dry
    temp_category     NVARCHAR(20),           -- derived: Freezing / Cold / Mild / Warm / Hot
    dwh_create_date   DATETIME2 DEFAULT SYSDATETIME()
);
GO

-- Tracks which Bronze files Silver has processed (incremental load)
IF OBJECT_ID('meta.silver_loaded_files', 'U') IS NOT NULL DROP TABLE meta.silver_loaded_files;
CREATE TABLE meta.silver_loaded_files (
    file_name      NVARCHAR(100) PRIMARY KEY,
    rows_accepted  INT,
    rows_rejected  INT,
    loaded_at      DATETIME2 DEFAULT SYSDATETIME()
);
GO

-- Index on Bronze so Silver can quickly pick out one file's rows
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = 'IX_bronze_divvy_trips_source_file')
    CREATE NONCLUSTERED INDEX IX_bronze_divvy_trips_source_file
    ON bronze.divvy_trips (source_file);
GO
