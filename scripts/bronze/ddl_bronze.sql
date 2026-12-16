/*
=============================================================
 DDL: Bronze Layer + ETL Metadata Tables
=============================================================
 Bronze stores the raw data exactly as received. Every column is
 stored as text so a bad value never breaks the load; types are
 fixed later in the Silver layer.
=============================================================
*/

USE ChicagoBikeShareDW;
GO

-- Staging table: matches the Divvy CSV columns 1:1 (BULK INSERT target)
IF OBJECT_ID('bronze.divvy_trips_stage', 'U') IS NOT NULL DROP TABLE bronze.divvy_trips_stage;
CREATE TABLE bronze.divvy_trips_stage (
    ride_id            NVARCHAR(50),
    rideable_type      NVARCHAR(50),
    started_at         NVARCHAR(50),
    ended_at           NVARCHAR(50),
    start_station_name NVARCHAR(255),
    start_station_id   NVARCHAR(50),
    end_station_name   NVARCHAR(255),
    end_station_id     NVARCHAR(50),
    start_lat          NVARCHAR(50),
    start_lng          NVARCHAR(50),
    end_lat            NVARCHAR(50),
    end_lng            NVARCHAR(50),
    member_casual      NVARCHAR(20)
);
GO

-- Bronze trips: all months appended, with the source file for lineage
IF OBJECT_ID('bronze.divvy_trips', 'U') IS NOT NULL DROP TABLE bronze.divvy_trips;
CREATE TABLE bronze.divvy_trips (
    ride_id            NVARCHAR(50),
    rideable_type      NVARCHAR(50),
    started_at         NVARCHAR(50),
    ended_at           NVARCHAR(50),
    start_station_name NVARCHAR(255),
    start_station_id   NVARCHAR(50),
    end_station_name   NVARCHAR(255),
    end_station_id     NVARCHAR(50),
    start_lat          NVARCHAR(50),
    start_lng          NVARCHAR(50),
    end_lat            NVARCHAR(50),
    end_lng            NVARCHAR(50),
    member_casual      NVARCHAR(20),
    source_file        NVARCHAR(100),
    loaded_at          DATETIME2 DEFAULT SYSDATETIME()
);
GO

-- Bronze weather: NOAA GHCN-Daily export (values arrive in US units: °F, inches, mph)
IF OBJECT_ID('bronze.noaa_weather', 'U') IS NOT NULL DROP TABLE bronze.noaa_weather;
CREATE TABLE bronze.noaa_weather (
    station      NVARCHAR(50),
    station_name NVARCHAR(255),
    obs_date     NVARCHAR(20),
    awnd         NVARCHAR(20),   -- avg wind speed (mph)
    prcp         NVARCHAR(20),   -- precipitation (inches)
    snow         NVARCHAR(20),   -- snowfall (inches)
    snwd         NVARCHAR(20),   -- snow depth (inches)
    tavg         NVARCHAR(20),   -- avg temp (°F) - empty for this station
    tmax         NVARCHAR(20),   -- max temp (°F)
    tmin         NVARCHAR(20)    -- min temp (°F)
);
GO

-- Tracks which files are already loaded (enables incremental loads)
IF OBJECT_ID('meta.loaded_files', 'U') IS NOT NULL DROP TABLE meta.loaded_files;
CREATE TABLE meta.loaded_files (
    file_name  NVARCHAR(100) PRIMARY KEY,
    row_count  INT,
    loaded_at  DATETIME2 DEFAULT SYSDATETIME()
);
GO

-- One row per load step, for monitoring and troubleshooting
IF OBJECT_ID('meta.etl_log', 'U') IS NOT NULL DROP TABLE meta.etl_log;
CREATE TABLE meta.etl_log (
    log_id        INT IDENTITY(1,1) PRIMARY KEY,
    layer         NVARCHAR(20),
    object_name   NVARCHAR(100),
    start_time    DATETIME2,
    end_time      DATETIME2,
    duration_sec  AS DATEDIFF(SECOND, start_time, end_time),
    rows_loaded   INT,
    status        NVARCHAR(20),   -- SUCCESS / SKIPPED / FAILED
    error_message NVARCHAR(4000)
);
GO
