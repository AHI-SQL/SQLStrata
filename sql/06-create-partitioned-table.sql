/*
================================================================================
 06-create-partitioned-table.sql - Partitioned copy of dbo.T_Data
================================================================================
 dbo.T_Data is in continuous use and cannot be rebuilt in place on the
 partition scheme without a long outage. A partitioned copy is filled next to
 it, then the two tables are swapped (10-swap-tables.sql).

 dbo.T_Data_Staging is created as a heap on the partition scheme, without any
 index: the bulk copy is faster, and minimally logged (07-copy-history.sql).
 The indexes are created after the copy (08-create-partitioned-indexes.sql).

 Alternative, also described in the blog post: create the indexes first, then
 copy. The copy then sorts the rows into the indexes as it goes; tempdb can
 grow a lot, and the memory grant of the INSERT may need the query hints
 MIN_GRANT_PERCENT and MAX_GRANT_PERCENT.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

CREATE TABLE dbo.T_Data_Staging
(
	Data_Date  DATETIME      NOT NULL,
	Data_Value DECIMAL(18,3) NOT NULL,
	FK_Mode_ID INT           NOT NULL
)
ON PSCH_T_Data (Data_Date);
GO
