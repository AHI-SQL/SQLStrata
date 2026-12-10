/*
================================================================================
 maintenance\05-archive-year.sql - Take a past year out of dbo.T_Data
================================================================================
 Moves all the rows of ArchiveYear from dbo.T_Data to dbo.T_Data_Archive with
 ALTER TABLE ... SWITCH PARTITION: a metadata change, instant whatever the
 number of rows, no data copied and almost nothing written to the log.
 The rows stay in the filegroup of their year.

 dbo.T_Data_Archive is created on the first run, with the same columns and
 the same aligned indexes as dbo.T_Data, on the same partition scheme: the two
 tables must match for SWITCH. It has no foreign key.

 Then, when the archive is no longer needed (after a backup or an export):
     TRUNCATE TABLE dbo.T_Data_Archive WITH (PARTITIONS (<partition number>));
 empties that year, again without logging every row.

 SWITCH needs a schema modification lock on dbo.T_Data for a moment: it waits
 for the running queries, and blocks the new ones while it waits. Run it in a
 quiet period.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

:setvar ArchiveYear "2010"

USE [$(DatabaseName)];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

IF OBJECT_ID(N'dbo.T_Data_Archive', N'U') IS NULL
BEGIN
	CREATE TABLE dbo.T_Data_Archive
	(
		Data_Date  DATETIME      NOT NULL,
		Data_Value DECIMAL(18,3) NOT NULL,
		FK_Mode_ID INT           NOT NULL,
		CONSTRAINT PK_T_Data_Archive PRIMARY KEY CLUSTERED (Data_Date, FK_Mode_ID)
			WITH (STATISTICS_INCREMENTAL = ON) ON PSCH_T_Data (Data_Date)
	)
	ON PSCH_T_Data (Data_Date);

	CREATE NONCLUSTERED INDEX IX_T_Data_Archive_Data_Value
		ON dbo.T_Data_Archive (Data_Value)
		WITH (STATISTICS_INCREMENTAL = ON)
		ON PSCH_T_Data (Data_Date);
END;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE
	@PartitionNumber INT = $PARTITION.PF_T_Data(DATEFROMPARTS($(ArchiveYear), 1, 1)),
	@CurrentNumber   INT = $PARTITION.PF_T_Data(GETDATE()),
	@Rows            BIGINT,
	@Message         NVARCHAR(400);

IF @PartitionNumber >= @CurrentNumber
	THROW 50300, 'Only a past year can be archived.', 1;

IF EXISTS (SELECT 1 FROM sys.dm_db_partition_stats
           WHERE object_id = OBJECT_ID(N'dbo.T_Data_Archive') AND index_id IN (0, 1)
             AND partition_number = @PartitionNumber AND row_count > 0)
	THROW 50301, 'This year is already in dbo.T_Data_Archive: purge it first.', 1;

SELECT @Rows = row_count
FROM sys.dm_db_partition_stats
WHERE object_id = OBJECT_ID(N'dbo.T_Data') AND index_id IN (0, 1) AND partition_number = @PartitionNumber;

ALTER TABLE dbo.T_Data SWITCH PARTITION @PartitionNumber TO dbo.T_Data_Archive PARTITION @PartitionNumber;

SET @Message = CONCAT('Year $(ArchiveYear) (partition ', @PartitionNumber, ', ', @Rows,
	' rows) moved to dbo.T_Data_Archive. To purge it: TRUNCATE TABLE dbo.T_Data_Archive WITH (PARTITIONS (',
	@PartitionNumber, '));');
RAISERROR(@Message, 0, 1) WITH NOWAIT;
GO
