/*
================================================================================
 01-create-database.sql - Demo database
================================================================================
 Creates the demo database in the FULL recovery model, like a production
 database. An existing database of the same name is DROPPED first: run this
 script on a test instance only.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE master;
GO

IF DB_ID(N'$(DatabaseName)') IS NOT NULL
BEGIN
	ALTER DATABASE [$(DatabaseName)] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
	DROP DATABASE [$(DatabaseName)];
END;
GO

CREATE DATABASE [$(DatabaseName)]
ON PRIMARY
(
	NAME = N'PARTITIONING_0_Dat',
	FILENAME = N'$(DataPath)$(DatabaseName)_0_Dat.mdf',
	SIZE = 512MB,
	FILEGROWTH = 512MB
)
LOG ON
(
	NAME = N'PARTITIONING_0_Log',
	FILENAME = N'$(LogPath)$(DatabaseName)_0_Log.ldf',
	SIZE = 1024MB,
	FILEGROWTH = 512MB
);
GO

ALTER AUTHORIZATION ON DATABASE::[$(DatabaseName)] TO sa;
ALTER DATABASE [$(DatabaseName)] SET RECOVERY FULL;
GO

-- A first full backup starts the log chain: without it, a database in FULL
-- recovery still behaves as in SIMPLE. NUL discards the backup: demo only.
BACKUP DATABASE [$(DatabaseName)] TO DISK = N'NUL';
GO
