/*
================================================================================
 05-create-partition-function-and-scheme.sql - Yearly partitions
================================================================================
 PF_T_Data: RANGE RIGHT on DATETIME, one boundary on January 1st of each year
 from FirstYear to LastYear. With RANGE RIGHT a boundary belongs to the
 partition on its right: January 1st, 00:00:00 starts its year.

     partition 1                 Data_Date <  FirstYear-01-01   -> PRIMARY (stays empty)
     partition 2                 FirstYear-01-01 <= Data_Date < FirstYear+1  -> PARTITIONING_FG_<FirstYear>
     ...
     last partition              Data_Date >= LastYear-01-01    -> PARTITIONING_FG_<LastYear>

 PSCH_T_Data maps each partition to its filegroup by name, in year order.

 The boundaries are fixed years, not computed from GETDATE(): the script gives
 the same result whenever it runs, and the boundaries are written as
 yyyymmdd, which SQL Server reads the same way in every session language.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

SET NOCOUNT ON;

DECLARE
	@Year        INT = $(FirstYear),
	@LastYear    INT = $(LastYear),
	@Boundaries  NVARCHAR(MAX) = N'',
	@FileGroups  NVARCHAR(MAX) = N'[PRIMARY]',
	@Sql         NVARCHAR(MAX);

IF EXISTS (SELECT 1 FROM sys.partition_functions WHERE name = N'PF_T_Data')
	THROW 50000, 'Partition function PF_T_Data already exists.', 1;

WHILE @Year <= @LastYear
BEGIN
	SET @Boundaries += CONCAT(CASE WHEN @Boundaries <> N'' THEN N', ' END, N'''', @Year, N'0101''');
	SET @FileGroups += CONCAT(N', ', QUOTENAME(CONCAT(N'PARTITIONING_FG_', @Year)));
	SET @Year += 1;
END;

SET @Sql = CONCAT(N'CREATE PARTITION FUNCTION PF_T_Data (DATETIME) AS RANGE RIGHT FOR VALUES (', @Boundaries, N');');
EXEC sys.sp_executesql @Sql;

SET @Sql = CONCAT(N'CREATE PARTITION SCHEME PSCH_T_Data AS PARTITION PF_T_Data TO (', @FileGroups, N');');
EXEC sys.sp_executesql @Sql;
GO

-- Partitions, their ranges and filegroups
SELECT
	dds.destination_id AS partition_number,
	CONVERT(CHAR(10), CAST(prv_low.value AS DATETIME), 120)  AS from_included,
	CONVERT(CHAR(10), CAST(prv_high.value AS DATETIME), 120) AS to_excluded,
	fg.name AS filegroup_name
FROM sys.partition_schemes AS ps
	JOIN sys.destination_data_spaces AS dds ON dds.partition_scheme_id = ps.data_space_id
	JOIN sys.filegroups AS fg ON fg.data_space_id = dds.data_space_id
	LEFT JOIN sys.partition_range_values AS prv_low  ON prv_low.function_id = ps.function_id  AND prv_low.boundary_id = dds.destination_id - 1
	LEFT JOIN sys.partition_range_values AS prv_high ON prv_high.function_id = ps.function_id AND prv_high.boundary_id = dds.destination_id
WHERE ps.name = N'PSCH_T_Data'
ORDER BY dds.destination_id;
GO
