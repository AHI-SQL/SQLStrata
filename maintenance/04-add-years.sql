/*
================================================================================
 maintenance\04-add-years.sql - Extend the partitioning beyond LastYear
================================================================================
 The partitions are created in advance up to LastYear (2060 by default). To go
 further: raise LastYear in sql\00-settings.sql, run sql\04-create-filegroups.sql
 to create the new filegroups and files, then this script. For each missing
 year it:
     1. marks the filegroup of the year as NEXT USED by PSCH_T_Data;
     2. adds the boundary January 1st of the year (SPLIT RANGE).
 The last partition (rows from the last boundary on) is split: run the script
 well before the new year, while that partition is still empty, so the split
 moves no data and takes no time.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

SET NOCOUNT ON;

DECLARE
	@Year          INT,
	@LastYear      INT = $(LastYear),
	@FileGroupName SYSNAME,
	@Sql           NVARCHAR(MAX),
	@Message       NVARCHAR(200);

SELECT @Year = YEAR(CAST(MAX(prv.value) AS DATETIME)) + 1
FROM sys.partition_functions AS pf
	JOIN sys.partition_range_values AS prv ON prv.function_id = pf.function_id
WHERE pf.name = N'PF_T_Data';

WHILE @Year <= @LastYear
BEGIN
	SET @FileGroupName = CONCAT(N'PARTITIONING_FG_', @Year);

	IF FILEGROUP_ID(@FileGroupName) IS NULL
	BEGIN
		SET @Message = CONCAT(N'Filegroup ', @FileGroupName, N' missing: run sql\04-create-filegroups.sql first.');
		THROW 50200, @Message, 1;
	END;

	SET @Sql = CONCAT(N'ALTER PARTITION SCHEME PSCH_T_Data NEXT USED ', QUOTENAME(@FileGroupName), N'; ',
		N'ALTER PARTITION FUNCTION PF_T_Data() SPLIT RANGE (''', @Year, N'0101'');');
	EXEC sys.sp_executesql @Sql;

	SET @Message = CONCAT(N'Partition ', @Year, N' added on ', @FileGroupName);
	RAISERROR(@Message, 0, 1) WITH NOWAIT;

	SET @Year += 1;
END;
GO
