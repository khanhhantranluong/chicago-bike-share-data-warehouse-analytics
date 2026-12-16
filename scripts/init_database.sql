/*
=============================================================
 Create Database and Schemas
=============================================================
 Purpose:
   Creates the 'ChicagoBikeShareDW' database and the schemas
   bronze, silver, gold (Medallion layers) and meta (ETL logging).

 WARNING:
   Running this script DROPS the 'ChicagoBikeShareDW' database if it exists.
   All data in it will be permanently deleted.
=============================================================
*/
USE master;
GO

IF EXISTS (SELECT 1 FROM sys.databases WHERE name = 'ChicagoBikeShareDW')
BEGIN
    ALTER DATABASE ChicagoBikeShareDW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE ChicagoBikeShareDW;
END;
GO

CREATE DATABASE ChicagoBikeShareDW;
GO

USE ChicagoBikeShareDW;
GO

CREATE SCHEMA bronze;
GO
CREATE SCHEMA silver;
GO
CREATE SCHEMA gold;
GO
CREATE SCHEMA meta;
GO
