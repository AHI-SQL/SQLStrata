/*
================================================================================
 04-create-filegroups.sql - One filegroup and one file per year
================================================================================
 Creates PARTITIONING_FG_<year>, holding the file PARTITIONING_F_<year>_Dat,
 for every year from FirstYear to LastYear. Existing filegroups and files are
 kept, so the script can be run again, for example after raising LastYear.

 One filegroup per year lets each year be checked (DBCC CHECKFILEGROUP),
 backed up, restored or moved to another volume on its own. On the customer
 server the files went to a new GPT volume: an MBR volume is limited to 2 TB.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

SET NOCOUNT ON;

DECLARE
	@Year          INT = $(FirstYear),
	@LastYear      INT = $(LastYear),
	@FileGroupName SYSNAME,
	@FileName      SYSNAME,
	@Sql           NVARCHAR(MAX);

WHILE @Year <= @LastYear
BEGIN
	SET @FileGroupName = CONCAT(N'PARTITIONING_FG_', @Year);
	SET @FileName      = CONCAT(N'PARTITIONING_F_', @Year, N'_Dat');

	IF FILEGROUP_ID(@FileGroupName) IS NULL
	BEGIN
		SET @Sql = CONCAT(N'ALTER DATABASE ', QUOTENAME(DB_NAME()), N' ADD FILEGROUP ', QUOTENAME(@FileGroupName), N';');
		EXEC sys.sp_executesql @Sql;
	END;

	IF FILE_ID(@FileName) IS NULL
	BEGIN
		SET @Sql = CONCAT(N'ALTER DATABASE ', QUOTENAME(DB_NAME()), N' ADD FILE (NAME = ', QUOTENAME(@FileName),
			N', FILENAME = N''$(DataPath)', @FileName, N'.ndf''',
			N', SIZE = $(YearFileSizeMB)MB, FILEGROWTH = $(YearFileGrowthMB)MB) TO FILEGROUP ', QUOTENAME(@FileGroupName), N';');
		EXEC sys.sp_executesql @Sql;
	END;

	SET @Year += 1;
END;

SELECT fg.name AS filegroup_name, df.name AS file_name, df.physical_name, df.size / 128 AS size_mb
FROM sys.filegroups AS fg
	LEFT JOIN sys.database_files AS df ON df.data_space_id = fg.data_space_id
ORDER BY fg.data_space_id;
GO
