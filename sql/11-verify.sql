/*
================================================================================
 11-verify.sql - Checks of the partitioned dbo.T_Data
================================================================================
 Stops with an error if:
     - an index of dbo.T_Data is not on the partition scheme PSCH_T_Data;
     - a row sits in partition 1 (before the first boundary, PRIMARY);
     - a partition is not on the filegroup of its year;
     - dbo.T_Data_Old exists and has a different number of rows.
 Then lists the rows and size of each partition, for every index.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

SET NOCOUNT ON;

DECLARE @Count INT, @Rows BIGINT, @OldRows BIGINT, @Message NVARCHAR(400);

-- 1. Every index is aligned on the partition scheme.
SELECT @Count = COUNT(*)
FROM sys.indexes AS i
	LEFT JOIN sys.partition_schemes AS ps ON ps.data_space_id = i.data_space_id
WHERE i.object_id = OBJECT_ID(N'dbo.T_Data')
  AND (ps.name IS NULL OR ps.name <> N'PSCH_T_Data');
IF @Count > 0
	THROW 50010, 'dbo.T_Data has indexes outside PSCH_T_Data.', 1;

-- 2. Partition 1 (before the first boundary) is empty.
SELECT @Rows = SUM(row_count)
FROM sys.dm_db_partition_stats
WHERE object_id = OBJECT_ID(N'dbo.T_Data') AND index_id IN (0, 1) AND partition_number = 1;
IF @Rows > 0
	THROW 50011, 'dbo.T_Data has rows before the first boundary: raise the range of the partition function.', 1;

-- 3. Each partition from 2 on is on the filegroup of the year of its lower boundary.
SELECT @Count = COUNT(*)
FROM sys.partition_schemes AS ps
	JOIN sys.destination_data_spaces AS dds ON dds.partition_scheme_id = ps.data_space_id
	JOIN sys.filegroups AS fg ON fg.data_space_id = dds.data_space_id
	JOIN sys.partition_range_values AS prv ON prv.function_id = ps.function_id AND prv.boundary_id = dds.destination_id - 1
WHERE ps.name = N'PSCH_T_Data'
  AND fg.name <> CONCAT(N'PARTITIONING_FG_', YEAR(CAST(prv.value AS DATETIME)));
IF @Count > 0
	THROW 50012, 'Some partitions are not on the filegroup of their year.', 1;

-- 4. Same number of rows as the original table, before it is dropped.
SELECT @Rows = SUM(row_count)
FROM sys.dm_db_partition_stats
WHERE object_id = OBJECT_ID(N'dbo.T_Data') AND index_id IN (0, 1);

IF OBJECT_ID(N'dbo.T_Data_Old', N'U') IS NOT NULL
BEGIN
	SELECT @OldRows = SUM(row_count)
	FROM sys.dm_db_partition_stats
	WHERE object_id = OBJECT_ID(N'dbo.T_Data_Old') AND index_id IN (0, 1);

	IF @OldRows <> @Rows
	BEGIN
		SET @Message = CONCAT('dbo.T_Data has ', @Rows, ' rows, dbo.T_Data_Old ', @OldRows, '.');
		THROW 50013, @Message, 1;
	END;
END;

SET @Message = CONCAT('Checks passed: dbo.T_Data is partitioned, ', @Rows, ' rows.');
RAISERROR(@Message, 0, 1) WITH NOWAIT;

-- Rows and size of each partition, per index
SELECT
	i.name AS index_name,
	i.type_desc AS index_type,
	ps.partition_number,
	CONVERT(CHAR(10), CAST(prv.value AS DATETIME), 120) AS from_included,
	fg.name AS filegroup_name,
	ps.row_count,
	ps.used_page_count * 8 / 1024 AS used_mb
FROM sys.dm_db_partition_stats AS ps
	JOIN sys.indexes AS i ON i.object_id = ps.object_id AND i.index_id = ps.index_id
	JOIN sys.partition_schemes AS sch ON sch.data_space_id = i.data_space_id
	JOIN sys.destination_data_spaces AS dds ON dds.partition_scheme_id = sch.data_space_id AND dds.destination_id = ps.partition_number
	JOIN sys.filegroups AS fg ON fg.data_space_id = dds.data_space_id
	LEFT JOIN sys.partition_range_values AS prv ON prv.function_id = sch.function_id AND prv.boundary_id = ps.partition_number - 1
WHERE ps.object_id = OBJECT_ID(N'dbo.T_Data')
  AND ps.row_count > 0
ORDER BY i.index_id, ps.partition_number;
GO
