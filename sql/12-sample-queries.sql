/*
================================================================================
 12-sample-queries.sql - Partition elimination
================================================================================
 Run with the actual execution plan (Ctrl+M in SSMS): the property "Actual
 Partition Count" of the seek or scan shows how many partitions were read.
 STATISTICS IO gives the same information as logical reads.
================================================================================
*/
:r sql\00-settings.sql

USE [$(DatabaseName)];
GO

SET STATISTICS IO ON;
GO

-- Partition number of a date, computed by the partition function
SELECT $PARTITION.PF_T_Data('20230615') AS partition_of_2023_06_15;

-- Rows per partition, computed from the data (slow on a large table: reads everything)
SELECT $PARTITION.PF_T_Data(Data_Date) AS partition_number, MIN(Data_Date) AS first_row, COUNT_BIG(*) AS row_count
FROM dbo.T_Data
GROUP BY $PARTITION.PF_T_Data(Data_Date)
ORDER BY partition_number;

-- A filter on Data_Date reads one partition: 1 partition of the clustered index
SELECT COUNT_BIG(*) AS rows_in_june_2023
FROM dbo.T_Data
WHERE Data_Date >= '20230601' AND Data_Date < '20230701';

-- A filter on Data_Value alone seeks in every partition of the aligned index
DECLARE @Value DECIMAL(18,3) = (SELECT TOP (1) Data_Value FROM dbo.T_Data WHERE Data_Date >= '20230615' ORDER BY Data_Date);
SELECT Data_Date, Data_Value FROM dbo.T_Data WHERE Data_Value = @Value;

-- The same filter with a range on Data_Date seeks in one partition only.
-- Write the range as it is (no YEAR(Data_Date) = 2023: a function on the
-- column prevents partition elimination and index seeks).
SELECT Data_Date, Data_Value FROM dbo.T_Data WHERE Data_Value = @Value AND Data_Date >= '20230101' AND Data_Date < '20240101';
GO

SET STATISTICS IO OFF;
GO
