/*
================================================================================
 maintenance\03-index-maintenance.sql - Indexes and statistics
================================================================================
 Two SQL Server Agent job steps, every night:
     1. dbo.usp_MaintainPartition: partition of the current year of dbo.T_Data
        (indexes and statistics), see 01-create-procedure-maintain-partition.sql;
     2. IndexOptimize of Ola Hallengren for every other index and statistic of
        the user databases. dbo.T_Data is excluded: IndexOptimize would
        rebuild its indexes whole, every partition of every year.
 @Execute = 0 / 'N' prints the commands without running them: change it in the jobs.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

------------------------------------------------------------------------------
-- Step 1: partition of the current year of dbo.T_Data
------------------------------------------------------------------------------
EXECUTE dbo.usp_MaintainPartition
	@SchemaName = N'dbo',
	@TableName  = N'T_Data',
	@Execute    = 0;
GO

------------------------------------------------------------------------------
-- Step 2: every other index and statistic
------------------------------------------------------------------------------
EXECUTE [$(ToolsDatabase)].dbo.IndexOptimize
	@Databases              = N'USER_DATABASES',
	@Indexes                = N'ALL_INDEXES, -$(DatabaseName).dbo.T_Data',
	@FragmentationLow       = NULL,
	@FragmentationMedium    = N'INDEX_REORGANIZE,INDEX_REBUILD_ONLINE,INDEX_REBUILD_OFFLINE',
	@FragmentationHigh      = N'INDEX_REBUILD_ONLINE,INDEX_REBUILD_OFFLINE',
	@FragmentationLevel1    = 5,
	@FragmentationLevel2    = 30,
	@UpdateStatistics       = N'ALL',
	@OnlyModifiedStatistics = N'Y',
	@LogToTable             = N'Y',
	@Execute                = N'N';
GO
