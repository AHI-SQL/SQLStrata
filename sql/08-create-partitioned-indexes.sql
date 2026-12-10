/*
================================================================================
 08-create-partitioned-indexes.sql - Indexes of the partitioned table
================================================================================
 Recreates on dbo.T_Data_Staging the primary key, the foreign key and the
 nonclustered index of dbo.T_Data. The names end with _Staging until the swap
 (10-swap-tables.sql), which gives them the names of the original table.

 Every index is ALIGNED: built on PSCH_T_Data(Data_Date), like the table.
 An aligned index is required to SWITCH a partition in or out, and lets each
 partition be rebuilt or reorganized on its own (maintenance\).
 The partitioning column must be part of every unique index: Data_Date is
 already the first key column of the primary key.

 Trade-off of the aligned nonclustered index on Data_Value: a query that
 filters on Data_Value without Data_Date seeks once in every partition
 (52 seeks with the default settings) instead of once. Add a filter on
 Data_Date whenever possible: the optimizer then reads only the partitions of
 that range (partition elimination, see 12-sample-queries.sql). If such
 queries are frequent, the index can be built ON [PRIMARY] instead
 (non-aligned), at the cost of partition SWITCH, which needs every index of
 the table to be aligned.

 STATISTICS_INCREMENTAL = ON keeps one statistics object per partition: the
 maintenance updates the statistics of the current year only, instead of
 sampling the whole table.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

ALTER TABLE dbo.T_Data_Staging
	ADD CONSTRAINT PK_T_Data_Staging PRIMARY KEY CLUSTERED (Data_Date, FK_Mode_ID)
	WITH (SORT_IN_TEMPDB = ON, STATISTICS_INCREMENTAL = ON)
	ON PSCH_T_Data (Data_Date);
GO

ALTER TABLE dbo.T_Data_Staging WITH CHECK
	ADD CONSTRAINT FK_T_Data_Staging_T_Mode FOREIGN KEY (FK_Mode_ID) REFERENCES dbo.T_Mode (Mode_ID);
GO

CREATE NONCLUSTERED INDEX IX_T_Data_Staging_Data_Value
	ON dbo.T_Data_Staging (Data_Value)
	WITH (SORT_IN_TEMPDB = ON, STATISTICS_INCREMENTAL = ON)
	ON PSCH_T_Data (Data_Date);
GO
