---------------------------------
--- Database creation -----------
---------------------------------

USE master
GO

IF DB_ID('partitioning_demo') IS NOT NULL
BEGIN
	ALTER DATABASE partitioning_demo SET SINGLE_USER WITH ROLLBACK IMMEDIATE
	DROP DATABASE partitioning_demo
END

CREATE DATABASE partitioning_demo
ON PRIMARY
(
	NAME = PARTITIONING_0_Dat,
	FILENAME = 'S:\Data\partitioning_demo_0_Dat.mdf',
	SIZE = 512MB,
	FILEGROWTH = 512MB
)
LOG ON
(
	name = PARTITIONING_0_Log,
	filename = 'S:\Logs\partitioning_demo_0_Log.ldf',
	size = 1024MB,
	filegrowth = 512MB
)
GO



---------------------------------
--- Database backup -------------
---------------------------------

ALTER DATABASE partitioning_demo SET RECOVERY FULL
GO

BACKUP DATABASE partitioning_demo TO DISK = 'NUL'
GO



---------------------------------
--- Database settings change ----
---------------------------------

ALTER DATABASE partitioning_demo SET DELAYED_DURABILITY = FORCED WITH NO_WAIT
GO

--ALTER DATABASE partitioning_demo MODIFY FILEGROUP [primary] AUTOGROW_ALL_FILES --Not necessary, we have only one file per filegroup
--GO

ALTER AUTHORIZATION ON DATABASE::partitioning_demo TO sa; 
GO



---------------------------------
--- Table creation --------------
---------------------------------

USE partitioning_demo
GO

CREATE TABLE dbo.T_Mode
(
	Mode_ID INT NOT NULL

	CONSTRAINT PK_Mode_ID PRIMARY KEY(Mode_ID)
)
GO

CREATE TABLE dbo.T_Data
(
	Data_Date DATETIME NOT NULL,
	Data_Value DECIMAL(18,3) NOT NULL,
	FK_Mode_ID INT NOT NULL

	CONSTRAINT PK_T_Data_1 PRIMARY KEY(Data_Date, FK_Mode_ID)
	CONSTRAINT FK_T_Data_T_Mode FOREIGN KEY(FK_Mode_ID) REFERENCES dbo.T_Mode(Mode_ID)
)
GO

CREATE NONCLUSTERED INDEX [NCI-1] ON dbo.T_Data(Data_Value)
GO



-----------------------------------------------------------
--- Populate tables dbo.T_Mode and dbo.T_Data --------
-----------------------------------------------------------


-- Generate data for the dbo.T_Mode table
USE partitioning_demo
GO
SET NOCOUNT ON

DECLARE @i INT = 0, @Min INT = 1, @Max INT = 300

WHILE @i <= @Max
BEGIN
	INSERT INTO dbo.T_Mode (Mode_ID) VALUES (@i)
	SET @i = @i + 1
END
GO


-- Generate data for the dbo.T_Data table --For every seconds since 01.01.2010 00:00:00
-- Takes a lot of time to complete

USE partitioning_demo
GO
SET NOCOUNT ON

DECLARE 
	@i BIGINT, 
	@NbLinesMax BIGINT,
	@StartDateTime DATETIME,
	@ValDate DATETIME, 
	@ValValue DECIMAL(18,3),
	@NbLinesFKValChannel INT,
	@FKValChannel INT

	SET @i = 0
	SET @NbLinesMax = 441504000 --441504000 - nb seconds in 14 years (from 2010 to 2024)
	SET @StartDateTime = DATEADD(yy, DATEDIFF(yy, 0, DATEADD(year, -15, GETDATE())), 0) --We start in 2010 : 01.01.2010 00:00:00
	SET @NbLinesFKValChannel = (SELECT COUNT(*) FROM partitioning_demo.dbo.T_Mode) - 1
	
WHILE @i <= @NbLinesMax
BEGIN
	SET @ValDate = DATEADD(SS, @i, @StartDateTime)
	SET @ValValue = ROUND(RAND(CHECKSUM(NEWID())) * (100000000000000), 3) --Generate random values for the Data_Value column
	SET @FKValChannel = ABS(CHECKSUM(NEWID()) % (@NbLinesFKValChannel - 1 + 1)) + 1 --Generate random values for the FK_Mode_ID column

	INSERT INTO dbo.T_Data (Data_Date, Data_Value, FK_Mode_ID) 
		VALUES (@ValDate, @ValValue, @FKValChannel)
	SET @i = @i + 1
END
GO



-- Generate data for the dbo.T_Data table --For every minute since 01.01.2010 00:00:00
USE partitioning_demo
GO
SET NOCOUNT ON

DECLARE 
	@i BIGINT, 
	@NbLinesMax BIGINT,
	@StartDateTime DATETIME,
	@DataDate DATETIME, 
	@DataValue DECIMAL(18,3),
	@NbLinesFKModeID INT,
	@FKModeID INT

	SET @i = 0
	SET @NbLinesMax = 7884000 --7884000 - nb minutes in 14 years (from 2010 to 2024)
	SET @StartDateTime = DATEADD(yy, DATEDIFF(yy, 0, DATEADD(year, -15, GETDATE())), 0) --We start in 2010 : 01.01.2010 00:00:00
	SET @NbLinesFKModeID = (SELECT COUNT(*) FROM partitioning_demo.dbo.T_Mode) - 1
	
WHILE @i <= @NbLinesMax
BEGIN
	SET @DataDate = DATEADD(mi, @i, @StartDateTime)
	SET @DataValue = ROUND(RAND(CHECKSUM(NEWID())) * (100000000000000), 3) --Generate random values for the Data_Value column
	SET @FKModeID = ABS(CHECKSUM(NEWID()) % (@NbLinesFKModeID - 1 + 1)) + 1 --Generate random values for the FK_Mode_ID column

	INSERT INTO dbo.T_Data (Data_Date, Data_Value, FK_Mode_ID) 
		VALUES (@DataDate, @DataValue, @FKModeID)
	SET @i = @i + 1
END
GO



---------------------------------
--- Filegroups creation ---------
---------------------------------

USE master
GO

DECLARE @Year INT = 2010, @YearLimit INT = 2060, @SQLCmd NVARCHAR(max) = ''
WHILE (@Year <= @YearLimit)
BEGIN
	SET @SQLCmd = @SQLCmd+'ALTER DATABASE partitioning_demo ADD FILEGROUP PARTITIONING_FG_'+CAST(@Year AS NVARCHAR(4))+'; '
	SET @SQLCmd = @SQLCmd+'ALTER DATABASE partitioning_demo ADD FILE (NAME = PARTITIONING_F_'+CAST(@Year AS NVARCHAR(4))+'_Dat, FILENAME = ''S:\Data\PARTITIONING_F_'+CAST(@Year AS NVARCHAR(4))+'_Dat.mdf'', SIZE = 64MB, FILEGROWTH = 64MB) TO FILEGROUP PARTITIONING_FG_'+CAST(@Year AS NVARCHAR(4))+';'
	SET @Year = @Year + 1
END
--PRINT @SQLCMD
EXEC(@SQLCMD)



------------------------------------
--- Partition function creation ----
------------------------------------

USE partitioning_demo
GO

DECLARE 
	@i INT = -15, 
	@PartitionYear DATETIME = 0, 
	@PartitionFunctionName NVARCHAR(50) = '',
	@SQLCMD NVARCHAR(MAX) = ''

SET @PartitionFunctionName = 'PF_T_Data'
SET @SQLCMD = 'CREATE PARTITION FUNCTION ' + @PartitionFunctionName + ' (DATETIME) AS RANGE RIGHT FOR VALUES ('

WHILE (@i <= 35)
BEGIN
	SET @PartitionYear = (SELECT DATEADD(yy, DATEDIFF(yy, 0, DATEADD(year, @i, GETDATE())), 0)) -- Start of a year, e.g. 2010-01-01 00:00:00.000
	IF (@i <> 35)
	BEGIN
		SET @SQLCMD = @SQLCMD + '''' + CAST(@PartitionYear AS NVARCHAR(150)) + ''', '
	END
	ELSE
	BEGIN
		SET @SQLCMD = @SQLCMD + '''' + CAST(@PartitionYear AS NVARCHAR(150)) + ''')'
	END
	SET @i = @i + 1
END	
--PRINT @SQLCMD
EXEC(@SQLCMD)



------------------------------------
--- Partition scheme creation ------
------------------------------------

USE partitioning_demo
GO

DECLARE
	@PartitionFunctionName NVARCHAR(50) = '',
	@PartitionSchemeName NVARCHAR(50) = '',
	@SQLCMD NVARCHAR(MAX) = '',
	@FGName NVARCHAR(100) = '', 
	@FGNames NVARCHAR(MAX) = ''

SET @PartitionFunctionName = 'PF_T_Data'
SET @PartitionSchemeName = 'PSCH_T_Data'
SET @SQLCMD = 'CREATE PARTITION SCHEME ' + @PartitionSchemeName + ' AS PARTITION ' + @PartitionFunctionName + ' TO (' 

DECLARE filegroup_cursor CURSOR FOR
    SELECT [name] FROM partitioning_demo.sys.filegroups ORDER BY data_space_id ASC
 
OPEN filegroup_cursor
FETCH filegroup_cursor INTO @FGName
 
WHILE @@FETCH_STATUS = 0
BEGIN
	SET @FGNames = @FGNames + '[' + @FGName + '],'
    FETCH filegroup_cursor INTO @FGName
END
 
CLOSE filegroup_cursor
DEALLOCATE filegroup_cursor
SET @FGNames = LEFT(@FGNames, LEN(@FGNames) - 1) --Remove the ',' character at the end
SET @SQLCMD = @SQLCMD + @FGNames + ')'

--PRINT @SQLCMD
EXEC(@SQLCMD)



------------------------------------
--- Destination table creation -----
------------------------------------

USE partitioning_demo
GO

CREATE TABLE dbo.T_Data_Staging
(
	Data_Date DATETIME NOT NULL,
	Data_Value DECIMAL(18,3) NOT NULL,
	FK_Mode_ID INT NOT NULL
) ON PSCH_T_Data(Data_Date)
GO



---------------------------------------------------------
--- Data copy from dbo.T_Data to dbo.T_Data_Staging -
---------------------------------------------------------

USE partitioning_demo
GO

DECLARE @YearToProcess INT, @BeginDataDate DATETIME, @EndDataDate DATETIME;
SET @YearToProcess = 2010
SET @BeginDataDate = DATEADD(yy, DATEDIFF(yy, 0, CAST(@YearToProcess AS NVARCHAR)), 0)
SET @EndDataDate = GETDATE() --DATEADD(ms, -3, DATEADD(yy, DATEDIFF(yy, 0, CAST(@YearToProcess AS NVARCHAR)) + 1, 0))

INSERT INTO dbo.T_Data_Staging WITH (TABLOCK)
(
	Data_Date,
	Data_Value,
	FK_Mode_ID
)
SELECT * FROM dbo.T_Data WHERE Data_Date BETWEEN @BeginDataDate AND @EndDataDate
GO



------------------------------------------------------------
--- Create the indexes in the dbo.T_Data_Staging table ---
------------------------------------------------------------

USE partitioning_demo
GO

ALTER TABLE dbo.T_Data_Staging ADD CONSTRAINT PK_T_Data_2 PRIMARY KEY(Data_Date, FK_Mode_ID)
GO
ALTER TABLE dbo.T_Data_Staging ADD CONSTRAINT FK_T_Data_T_Mode_2 FOREIGN KEY(FK_Mode_ID) REFERENCES dbo.T_Mode(Mode_Id)
GO
CREATE NONCLUSTERED INDEX [NCI-1-2] ON dbo.T_Data_Staging(Data_Value) ON PSCH_T_Data(Data_Date)
GO

/* 
	Where to create the NONCLUSTERED Index ? Primary. Currently it's partitioned 
	Query 1 : SELECT [Data_Value] FROM [partitioning_demo].[dbo].[T_Data] WHERE [Data_Value] = 45090062236061.313
	It used the [NCI-1-2] and performs and index seek however it scans all partitions

	CREATE NONCLUSTERED INDEX [NCI-1-2] ON dbo.T_Data(Data_Value) ON [PRIMARY] ---> Query 1 -> No partition scan
	OR
	CREATE NONCLUSTERED INDEX [NCI-1-2] ON dbo.T_Data_Staging(Data_Value) ---> Query -> Scan all partitions
*/

SELECT [Data_Value], [Data_Date] FROM [partitioning_demo].[dbo].T_Data_Staging WHERE [Data_Value] = 45090062236061.313 and YEAR(Val_date) = 2023
SELECT [Data_Value] FROM [partitioning_demo].[dbo].T_Data_Staging WHERE [Data_Value] = 45090062236061.313 and Val_date < '2021-01-01'

--------------------
--- Table switch ---
--------------------

/*
USE partitioning_demo
GO

BEGIN TRANSACTION Table_Switch

EXEC sp_rename 'dbo.T_Data', 'T_Data_Old'
EXEC sp_rename 'dbo.T_Data_Staging', 'T_Data'

COMMIT TRANSACTION Table_Switch
*/

/* ALTER SCHEMA TRANSFER may be used */



-----------------------------
-- Get information ----------
-----------------------------

USE partitioning_demo
GO


--To Change to group by Year
/*select
	Data_Date, 
	$PARTITION.PF_T_Data(Data_Date) as PartitionNo 
		from partitioning_demo.dbo.T_Data_Staging
		group by Data_Date, $PARTITION.PF_T_Data(Data_Date)
		order by PartitionNo asc
*/


SELECT
	OBJECT_NAME(p.object_id) as obj_name,
	f.name, 
	p.partition_number, 
	p.rows,
	p.index_id,
	CASE
		WHEN p.index_id = 1 THEN 'CLUSTERED INDEX'
		WHEN p.index_id >= 2 THEN 'NONCLUSTERED INDEX'
	END AS index_info

	FROM sys.system_internals_allocation_units a
		JOIN sys.partitions p
			ON p.partition_id = a.container_id
		JOIN sys.filegroups f on a.filegroup_id = f.data_space_id
		
	WHERE p.object_id = OBJECT_ID (N'dbo.T_Data_Staging')
	ORDER BY f.name ASC
 

--------------------------------------
-- Maintenance plan : Ola Hallengren -
--------------------------------------

--------------------------------------------------------
-- Integrity check -------------------------------------
-- Description : Get the current filegroup and check it
--------------------------------------------------------

USE partitioning_demo
GO

-- Job : DatabaseIntegrityCheck - Current_FileGroup
-- Step : Integrity_Check_Main_Filegroups
-- Description : Check current filegroup in the partitioning_demo database
-- Schedule : every day
DECLARE @Databases NVARCHAR(100), @FilegroupsToCheck NVARCHAR(max)
SET @Databases = 'partitioning_demo'
SET @FilegroupsToCheck = @Databases + '.PARTITIONING_FG_' + CAST(YEAR(GETDATE()) AS NVARCHAR)

EXECUTE [dba_tools].[dbo].[DatabaseIntegrityCheck]
	@Databases = @Databases,
	@CheckCommands = 'CHECKFILEGROUP',
	@FileGroups = @FilegroupsToCheck,
	@LogToTable = 'Y'
GO


-- Job : DatabaseIntegrityCheck - Current_FileGroup
-- Step : Integrity_Check_Primary_Filegroups
-- Check all primary filegroup in all user databases
-- Schedule : every day
DECLARE @FilegroupsToCheck NVARCHAR(max) = '', @SQLCMD NVARCHAR(max)
SET @FilegroupsToCheck = (SELECT '[' + [name] + '].PRIMARY,' FROM master.sys.databases WHERE [name] NOT IN ('master','model','msdb','tempdb') FOR XML PATH(''))
SET @FilegroupsToCheck = LEFT(@FilegroupsToCheck, LEN(@FilegroupsToCheck) - 1)

EXECUTE [dba_tools].[dbo].[DatabaseIntegrityCheck]
	@Databases = 'ALL_DATABASES',
	@CheckCommands = 'CHECKFILEGROUP',
	@FileGroups = @FilegroupsToCheck,
	@LogToTable = 'Y'
GO


-- Job : DatabaseIntegrityCheck - Not_Used_FileGroup
-- Step : Integrity_Check_Filegroups
-- Check all the other filegroups in the partitioning_demo database
-- Schedule : every week/month
DECLARE @Database NVARCHAR(250), @FilegroupsToCheck NVARCHAR(MAX)
SET @Database = 'partitioning_demo'
SET @FilegroupsToCheck = 'ALL_FILEGROUPS, -' + @Database + '.PRIMARY, -' + @Database + '.PARTITIONING_FG_' + CAST(YEAR(GETDATE()) AS NVARCHAR)

EXECUTE [dba_tools].[dbo].[DatabaseIntegrityCheck]
	@Databases = 'partitioning_demo',
	@CheckCommands = 'CHECKFILEGROUP',
	@FileGroups = @FilegroupsToCheck,
	@LogToTable = 'Y'
GO



--------------------------------------------------------
-- Index maintenance -----------------------------------
-- Description : Maintains indexes on T_Data table ---
--------------------------------------------------------

USE partitioning_demo
GO

DECLARE 
	@FGToCheck NVARCHAR(250),
	@PartitionToCheck INT

SET @FGToCheck = 'PARTITIONING_FG_' + CAST(YEAR(GETDATE()) AS NVARCHAR)
SET @PartitionToCheck = (
SELECT
	DISTINCT
	p.partition_number
	FROM sys.system_internals_allocation_units a
		JOIN sys.partitions p
			ON p.partition_id = a.container_id
		JOIN sys.filegroups f on a.filegroup_id = f.data_space_id
	WHERE f.[name] = @FGToCheck)

PRINT @PartitionToCheck

ALTER INDEX [PK_T_Data_2] ON [dbo].[T_Data_Staging] REBUILD PARTITION = @PartitionToCheck
ALTER INDEX [NCI-1-2] ON [dbo].[T_Data_Staging] REBUILD PARTITION = @PartitionToCheck
EXEC sp_updatestats

--Maintain all the others indexes
EXECUTE [dba_tools].[dbo].[IndexOptimize]
@Databases = 'USER_DATABASES',
@UpdateStatistics = 'ALL',
@Indexes = 'ALL_INDEXES,-[partitioning_demo].[dbo].[PK_T_Data_2],-[partitioning_demo].[dbo].[NCI-1-2]',
@LogToTable = 'Y'



---------------------------------------------------------------------
-- Index maintenance ------------------------------------------------
-- Description : Maintains indexes on T_Data table. ---------------
-- It rebuilds or reorganizes indexes based on their fragmentation -- 
-- The 2 main indexes, the partitioned ones -------------------------
---------------------------------------------------------------------


USE partitioning_demo
GO

DECLARE
	@IndexName NVARCHAR(250),
	@IndexId INT, 
	@ObjectId INT,
	@PartitionNumber INT,
	@SchemaName NVARCHAR(50),
	@TableName NVARCHAR(100),
	@IndexFragmentationValue INT,
	@IndexFragmentationLowThreshold INT,
	@IndexFragmentationHighThreshold INT,
	@FilegroupToCheck NVARCHAR(250),
	@PartitionToCheck INT,
	@SQLCMD NVARCHAR(MAX) = ''

SET @FilegroupToCheck = 'PARTITIONING_FG_' + CAST(YEAR(GETDATE()) AS NVARCHAR)
SET @PartitionNumber = (
SELECT
	DISTINCT
	p.partition_number
	FROM sys.system_internals_allocation_units a
		JOIN sys.partitions p
			ON p.partition_id = a.container_id
		JOIN sys.filegroups f on a.filegroup_id = f.data_space_id
	WHERE f.[name] = @FilegroupToCheck)


DECLARE index_cursor CURSOR FOR
	SELECT DISTINCT idx.[name], idx.index_id, idx.[object_id], pts.partition_number, scs.[name], obj.[name]
	
	FROM sys.indexes idx 
		INNER JOIN sys.partitions pts
			ON idx.object_id = pts.object_id
		INNER JOIN sys.objects obj
			ON idx.object_id = obj.object_id
		INNER JOIN sys.schemas scs
			ON obj.schema_id = scs.schema_id
	WHERE  pts.partition_number = @PartitionNumber

OPEN index_cursor
FETCH index_cursor INTO @IndexName, @IndexId, @ObjectId, @PartitionNumber, @SchemaName, @TableName
 
WHILE @@FETCH_STATUS = 0
BEGIN
	
	SELECT @IndexFragmentationValue = MAX(avg_fragmentation_in_percent)
		FROM sys.dm_db_index_physical_stats(DB_ID('partitioning_demo'), @ObjectId, @IndexId, @PartitionNumber, 'LIMITED') 
		WHERE alloc_unit_type_desc = 'IN_ROW_DATA' AND index_level = 0
	
	IF (@IndexFragmentationValue < 5)
	BEGIN
		PRINT 'No action to perform for the index : [' + @IndexName + '] ON [' + @SchemaName + '].[' + @TableName + ']'
	END
	ELSE IF (@IndexFragmentationValue BETWEEN 5 AND 20)
	BEGIN
		SET @SQLCMD = @SQLCMD + 'ALTER INDEX [' + @IndexName + '] ON [' + @SchemaName + '].[' + @TableName + '] REORGANIZE PARTITION = ' + CAST(@PartitionNumber AS NVARCHAR) + ';' + CHAR(13)
	END
	ELSE IF (@IndexFragmentationValue > 20)
	BEGIN
		SET @SQLCMD = @SQLCMD + 'ALTER INDEX [' + @IndexName + '] ON [' + @SchemaName + '].[' + @TableName + '] REBUILD PARTITION = ' + CAST(@PartitionNumber AS NVARCHAR) + ';' + CHAR(13)
	END

    FETCH index_cursor INTO @IndexName, @IndexId, @ObjectId, @PartitionNumber, @SchemaName, @TableName
END

CLOSE index_cursor
DEALLOCATE index_cursor

PRINT @SQLCMD
--EXEC(@SQLCMD)


--Maintain all the others indexes
EXECUTE [dba_tools].[dbo].[IndexOptimize]
@Databases = 'USER_DATABASES',
@UpdateStatistics = 'ALL',
@Indexes = 'ALL_INDEXES,-[partitioning_demo].[dbo].[PK_T_Data_2],-[partitioning_demo].[dbo].[NCI-1-2]',
@LogToTable = 'Y'

--Update statistics (non-index statistics) 
EXECUTE [dbo].[IndexOptimize]
    @Databases = 'USER_DATABASES' ,
    @FragmentationLow = NULL ,
    @FragmentationMedium = NULL ,
    @FragmentationHigh = NULL ,
    @UpdateStatistics = 'ALL' ,
    @OnlyModifiedStatistics = N'Y' ,
    @LogToTable = N'Y';