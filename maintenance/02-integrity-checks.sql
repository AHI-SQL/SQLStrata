/*
================================================================================
 maintenance\02-integrity-checks.sql - DBCC CHECKFILEGROUP by filegroup
================================================================================
 Uses DatabaseIntegrityCheck of Ola Hallengren (https://ola.hallengren.com),
 installed in ToolsDatabase.

 A full DBCC CHECKDB of a 1 TB table no longer fits in the night. The past
 years do not change: they are checked once a week; the filegroup of the
 current year, which receives the new rows, and PRIMARY are checked every day.
 The current filegroup is read from the partition scheme, so the jobs follow
 the change of year on their own.

 Each part below is one SQL Server Agent job step. @Execute = 'N' prints the
 commands without running them: set it to 'Y' in the jobs.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

------------------------------------------------------------------------------
-- Job "Partitioning - Integrity check - current year", every day:
-- filegroup of the current year and PRIMARY
------------------------------------------------------------------------------
DECLARE @CurrentFileGroup SYSNAME, @FileGroups NVARCHAR(MAX);

SELECT @CurrentFileGroup = fg.name
FROM sys.partition_schemes AS ps
	JOIN sys.destination_data_spaces AS dds ON dds.partition_scheme_id = ps.data_space_id
	JOIN sys.filegroups AS fg ON fg.data_space_id = dds.data_space_id
WHERE ps.name = N'PSCH_T_Data'
  AND dds.destination_id = $PARTITION.PF_T_Data(GETDATE());

SET @FileGroups = CONCAT(DB_NAME(), N'.', @CurrentFileGroup, N', ', DB_NAME(), N'.PRIMARY');

EXECUTE [$(ToolsDatabase)].dbo.DatabaseIntegrityCheck
	@Databases     = N'$(DatabaseName)',
	@CheckCommands = N'CHECKFILEGROUP',
	@FileGroups    = @FileGroups,
	@LogToTable    = N'Y',
	@Execute       = N'N';
GO

------------------------------------------------------------------------------
-- Job "Partitioning - Integrity check - past years", every week:
-- every other filegroup
------------------------------------------------------------------------------
DECLARE @CurrentFileGroup SYSNAME, @FileGroups NVARCHAR(MAX);

SELECT @CurrentFileGroup = fg.name
FROM sys.partition_schemes AS ps
	JOIN sys.destination_data_spaces AS dds ON dds.partition_scheme_id = ps.data_space_id
	JOIN sys.filegroups AS fg ON fg.data_space_id = dds.data_space_id
WHERE ps.name = N'PSCH_T_Data'
  AND dds.destination_id = $PARTITION.PF_T_Data(GETDATE());

SET @FileGroups = CONCAT(N'ALL_FILEGROUPS, -', DB_NAME(), N'.', @CurrentFileGroup, N', -', DB_NAME(), N'.PRIMARY');

EXECUTE [$(ToolsDatabase)].dbo.DatabaseIntegrityCheck
	@Databases     = N'$(DatabaseName)',
	@CheckCommands = N'CHECKFILEGROUP',
	@FileGroups    = @FileGroups,
	@LogToTable    = N'Y',
	@Execute       = N'N';
GO
