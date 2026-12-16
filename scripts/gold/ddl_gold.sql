/*
=============================================================
 DDL: Gold Layer (Star Schema)
=============================================================
 Gold is the business-ready layer that Power BI connects to.
   Fact:       gold.fact_trips
   Dimensions: gold.dim_date, gold.dim_weather, gold.dim_station,
               gold.dim_bike_type, gold.dim_rider_type

 Gold objects are TABLES (not views): building dim_station means
 aggregating ~11M station visits, and doing that on every Power BI
 refresh would be slow in a Docker container. The tables are rebuilt
 by EXEC gold.load_gold.

 WARNING: Running this script drops and recreates the Gold tables.
=============================================================
*/
USE ChicagoBikeShareDW;
GO

-- Drop the fact first: it references the dimensions (foreign keys)
IF OBJECT_ID('gold.fact_trips', 'U')     IS NOT NULL DROP TABLE gold.fact_trips;
IF OBJECT_ID('gold.dim_date', 'U')       IS NOT NULL DROP TABLE gold.dim_date;
IF OBJECT_ID('gold.dim_weather', 'U')    IS NOT NULL DROP TABLE gold.dim_weather;
IF OBJECT_ID('gold.dim_station', 'U')    IS NOT NULL DROP TABLE gold.dim_station;
IF OBJECT_ID('gold.dim_bike_type', 'U')  IS NOT NULL DROP TABLE gold.dim_bike_type;
IF OBJECT_ID('gold.dim_rider_type', 'U') IS NOT NULL DROP TABLE gold.dim_rider_type;
GO

CREATE TABLE gold.dim_date (
    date_key        INT          NOT NULL PRIMARY KEY,   -- YYYYMMDD
    full_date       DATE         NOT NULL,
    [year]          INT          NOT NULL,
    [quarter]       INT          NOT NULL,
    month_num       INT          NOT NULL,
    month_name      NVARCHAR(10) NOT NULL,
    week_of_year    INT          NOT NULL,               -- ISO week
    day_of_week_num INT          NOT NULL,               -- Monday = 1 ... Sunday = 7
    day_name        NVARCHAR(10) NOT NULL,
    is_weekend      BIT          NOT NULL,
    is_holiday      BIT          NOT NULL,
    holiday_name    NVARCHAR(50) NOT NULL,               -- 'n/a' on regular days
    season          NVARCHAR(10) NOT NULL
);

CREATE TABLE gold.dim_weather (
    weather_key       INT          NOT NULL PRIMARY KEY, -- YYYYMMDD, same as date_key
    weather_date      DATE         NOT NULL,
    temp_max_c        DECIMAL(4,1),
    temp_min_c        DECIMAL(4,1),
    temp_avg_c        DECIMAL(4,1),
    precipitation_mm  DECIMAL(6,1),
    snowfall_mm       DECIMAL(6,1),
    snow_depth_mm     DECIMAL(6,1),
    wind_speed_kmh    DECIMAL(5,1),
    weather_condition NVARCHAR(20),
    temp_category     NVARCHAR(20)
);

CREATE TABLE gold.dim_station (
    station_key  INT           NOT NULL PRIMARY KEY,     -- 0 = dockless row
    station_id   NVARCHAR(50)  NOT NULL UNIQUE,
    station_name NVARCHAR(255) NOT NULL,
    latitude     DECIMAL(9,6),                           -- NULL for the dockless row
    longitude    DECIMAL(9,6),
    is_dockless  BIT           NOT NULL
);

CREATE TABLE gold.dim_bike_type (
    bike_type_key INT          NOT NULL PRIMARY KEY,
    bike_type     NVARCHAR(20) NOT NULL UNIQUE
);

CREATE TABLE gold.dim_rider_type (
    rider_type_key INT           NOT NULL PRIMARY KEY,
    rider_type     NVARCHAR(10)  NOT NULL UNIQUE,
    [description]  NVARCHAR(100) NOT NULL
);

CREATE TABLE gold.fact_trips (
    ride_id           NVARCHAR(50)  NOT NULL PRIMARY KEY,
    date_key          INT           NOT NULL REFERENCES gold.dim_date (date_key),
    weather_key       INT           NOT NULL REFERENCES gold.dim_weather (weather_key),
    start_station_key INT           NOT NULL REFERENCES gold.dim_station (station_key),
    end_station_key   INT           NOT NULL REFERENCES gold.dim_station (station_key),
    bike_type_key     INT           NOT NULL REFERENCES gold.dim_bike_type (bike_type_key),
    rider_type_key    INT           NOT NULL REFERENCES gold.dim_rider_type (rider_type_key),
    started_at        DATETIME2(3)  NOT NULL,
    ended_at          DATETIME2(3)  NOT NULL,
    start_hour        TINYINT       NOT NULL,
    duration_min      DECIMAL(10,2) NOT NULL,
    distance_km       DECIMAL(8,3)  NOT NULL
);
GO
