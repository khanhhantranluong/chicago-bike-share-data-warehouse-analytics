/*
=============================================================
 Stored Procedures: Load Bronze Layer
=============================================================
 bronze.load_divvy_month  
    - loads ONE monthly Divvy file (incremental: skips a file that is already in meta.loaded_files)
 bronze.load_weather      
    - full reload of the NOAA weather file
 bronze.load_bronze       
    - runs everything for a given year

 Usage:
   EXEC bronze.load_bronze @year = 2025;
   EXEC bronze.load_divvy_month @yyyymm = '202601';   -- add a new month later

 File location: CSVs must be inside the Docker container, e.g.
   docker cp ./datasets sqlserver:/var/opt/mssql/datasets
=============================================================
*/

USE ChicagoBikeShareDW;
GO

CREATE OR ALTER PROCEDURE bronze.load_divvy_month
    @yyyymm    CHAR(6),
    @base_path NVARCHAR(200) = '/var/opt/mssql/datasets/divvy/'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @file  NVARCHAR(100) = @yyyymm + '-divvy-tripdata.csv';
    DECLARE @start DATETIME2 = SYSDATETIME();
    DECLARE @rows  INT;
    DECLARE @sql   NVARCHAR(MAX);

    -- Incremental: skip files already loaded
    IF EXISTS (SELECT 1 FROM meta.loaded_files WHERE file_name = @file)
    BEGIN
        INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status)
        VALUES ('bronze', @file, @start, SYSDATETIME(), 0, 'SKIPPED');
        PRINT '>> Skipped (already loaded): ' + @file;
        RETURN;
    END;

    BEGIN TRY
        TRUNCATE TABLE bronze.divvy_trips_stage;

        SET @sql = N'BULK INSERT bronze.divvy_trips_stage
                     FROM ''' + @base_path + @file + N'''
                     WITH (
                        FORMAT = ''CSV'', 
                        FIRSTROW = 2, 
                        FIELDQUOTE = ''"'',
                        FIELDTERMINATOR = '','', 
                        ROWTERMINATOR = ''0x0d0a'', 
                        TABLOCK
                    );';  -- Divvy files use Windows line endings (CRLF)
        EXEC sp_executesql @sql;

        INSERT INTO bronze.divvy_trips (
            ride_id, 
            rideable_type, 
            started_at, 
            ended_at,
            start_station_name, 
            start_station_id, 
            end_station_name, 
            end_station_id,
            start_lat, 
            start_lng, 
            end_lat, 
            end_lng, 
            member_casual, 
            source_file
        )
        SELECT ride_id, 
            rideable_type, 
            started_at, 
            ended_at,
            start_station_name, 
            start_station_id, 
            end_station_name, 
            end_station_id,
            start_lat, 
            start_lng, 
            end_lat, 
            end_lng, 
            member_casual, 
            @file
        FROM bronze.divvy_trips_stage;
        SET @rows = @@ROWCOUNT;

        INSERT INTO meta.loaded_files (file_name, row_count) VALUES (@file, @rows);

        INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status)
            VALUES ('bronze', @file, @start, SYSDATETIME(), @rows, 'SUCCESS');

        PRINT '>> Loaded ' + @file + ': ' + CAST(@rows AS NVARCHAR) + ' rows';
    END TRY
    BEGIN CATCH
        INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status, error_message)
        VALUES ('bronze', @file, @start, SYSDATETIME(), 0, 'FAILED', ERROR_MESSAGE());
        PRINT '!! Failed ' + @file + ': ' + ERROR_MESSAGE();
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE bronze.load_weather
    @file_path NVARCHAR(300) = '/var/opt/mssql/datasets/weather/noaa_chicago_ohare_2025.csv'
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @start DATETIME2 = SYSDATETIME();
    DECLARE @rows  INT;
    DECLARE @sql   NVARCHAR(MAX);

    BEGIN TRY
        TRUNCATE TABLE bronze.noaa_weather;
        SET @sql = N'BULK INSERT bronze.noaa_weather
                     FROM ''' + @file_path + N'''
                     WITH (
                        FORMAT = ''CSV'', 
                        FIRSTROW = 2, 
                        FIELDQUOTE = ''"'',
                        FIELDTERMINATOR = '','', 
                        ROWTERMINATOR = ''0x0d0a'', 
                        TABLOCK);';  -- NOAA file uses Unix line endings (LF)
        EXEC sp_executesql @sql;
        SELECT @rows = COUNT(*) FROM bronze.noaa_weather;

        INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status)
        VALUES ('bronze', 'noaa_weather', @start, SYSDATETIME(), @rows, 'SUCCESS');
        PRINT '>> Loaded weather: ' + CAST(@rows AS NVARCHAR) + ' rows';
    END TRY
    BEGIN CATCH
        INSERT INTO meta.etl_log (layer, object_name, start_time, end_time, rows_loaded, status, error_message)
        VALUES ('bronze', 'noaa_weather', @start, SYSDATETIME(), 0, 'FAILED', ERROR_MESSAGE());
        PRINT '!! Failed weather: ' + ERROR_MESSAGE();
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE bronze.load_bronze
    @year INT = 2025
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @m INT = 1;
    DECLARE @yyyymm CHAR(6);

    PRINT '================ Loading Bronze Layer ================';
    WHILE @m <= 12
    BEGIN
        SET @yyyymm = CAST(@year AS CHAR(4)) + RIGHT('0' + CAST(@m AS VARCHAR(2)), 2);
        EXEC bronze.load_divvy_month @yyyymm = @yyyymm;
        SET @m += 1;
    END;

    EXEC bronze.load_weather;
    PRINT '================ Bronze Layer Complete ================';
END;
GO
