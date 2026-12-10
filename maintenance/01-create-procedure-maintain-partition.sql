/*
================================================================================
 maintenance\01-create-procedure-maintain-partition.sql
================================================================================
 Creates dbo.usp_MaintainPartition in the demo database.

 The maintenance solution of Ola Hallengren (IndexOptimize) works on whole
 indexes: it cannot rebuild or reorganize one partition. On a table split by
 year, only the partition of the current year receives new rows and gets
 fragmented; the past years do not change. dbo.usp_MaintainPartition works on
 that partition only:
     - fragmentation below @ReorganizeThreshold %: nothing;
     - from @ReorganizeThreshold to @RebuildThreshold %: REORGANIZE PARTITION;
     - above @RebuildThreshold %: REBUILD PARTITION (ONLINE if @Online = 1,
       Enterprise or Developer edition);
     - partitions smaller than @MinPageCount pages are skipped;
     - then updates the statistics: incremental statistics on this partition
       only (ON PARTITIONS), other statistics of the table if rows changed.
 @Execute = 0 prints the commands without running them.

 Examples:
     EXEC dbo.usp_MaintainPartition;                               -- dbo.T_Data, partition of today
     EXEC dbo.usp_MaintainPartition @PartitionDate = '20240101';   -- partition of 2024
     EXEC dbo.usp_MaintainPartition @Execute = 0;                  -- show only
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

CREATE OR ALTER PROCEDURE dbo.usp_MaintainPartition
	@SchemaName           SYSNAME  = N'dbo',
	@TableName            SYSNAME  = N'T_Data',
	@PartitionDate        DATETIME = NULL,     -- the partition holding this date; NULL = now
	@ReorganizeThreshold  FLOAT    = 5,
	@RebuildThreshold     FLOAT    = 20,
	@MinPageCount         BIGINT   = 1000,
	@Online               BIT      = 0,
	@UpdateStatistics     BIT      = 1,
	@Execute              BIT      = 1
AS
BEGIN
	SET NOCOUNT ON;
	SET XACT_ABORT ON;

	DECLARE
		@ObjectId        INT = OBJECT_ID(QUOTENAME(@SchemaName) + N'.' + QUOTENAME(@TableName)),
		@QualifiedName   NVARCHAR(300) = QUOTENAME(@SchemaName) + N'.' + QUOTENAME(@TableName),
		@FunctionName    SYSNAME,
		@PartitionNumber INT,
		@Sql             NVARCHAR(MAX),
		@IndexId         INT,
		@IndexName       SYSNAME,
		@Fragmentation   FLOAT,
		@PageCount       BIGINT,
		@Action          NVARCHAR(20),
		@StatsName       SYSNAME,
		@IsIncremental   BIT;

	DECLARE @Actions TABLE
	(
		object_name        NVARCHAR(300),
		index_or_stats     SYSNAME,
		partition_number   INT,
		fragmentation_pct  DECIMAL(5,2) NULL,
		page_count         BIGINT NULL,
		action             NVARCHAR(20),
		command            NVARCHAR(MAX) NULL
	);

	IF @ObjectId IS NULL
		THROW 50100, 'Table not found.', 1;

	-- Partition function of the table, through the data space of its heap or clustered index
	SELECT @FunctionName = pf.name
	FROM sys.indexes AS i
		JOIN sys.partition_schemes AS ps ON ps.data_space_id = i.data_space_id
		JOIN sys.partition_functions AS pf ON pf.function_id = ps.function_id
	WHERE i.object_id = @ObjectId AND i.index_id IN (0, 1);

	IF @FunctionName IS NULL
		THROW 50101, 'The table is not partitioned.', 1;

	SET @PartitionDate = ISNULL(@PartitionDate, GETDATE());
	SET @Sql = N'SET @PartitionNumber = $PARTITION.' + QUOTENAME(@FunctionName) + N'(@PartitionDate);';
	EXEC sys.sp_executesql @Sql, N'@PartitionDate DATETIME, @PartitionNumber INT OUTPUT',
		@PartitionDate = @PartitionDate, @PartitionNumber = @PartitionNumber OUTPUT;

	-- Indexes: fragmentation of the leaf level of the partition
	DECLARE index_cursor CURSOR LOCAL FAST_FORWARD FOR
		SELECT i.index_id, i.name
		FROM sys.indexes AS i
			JOIN sys.partition_schemes AS ps ON ps.data_space_id = i.data_space_id
		WHERE i.object_id = @ObjectId
		  AND i.index_id > 0
		  AND i.is_disabled = 0
		  AND i.is_hypothetical = 0
		ORDER BY i.index_id;

	OPEN index_cursor;
	FETCH NEXT FROM index_cursor INTO @IndexId, @IndexName;

	WHILE @@FETCH_STATUS = 0
	BEGIN
		-- An empty partition returns no row: keep 0, not the values of the previous index.
		SELECT @Fragmentation = 0, @PageCount = 0;

		SELECT @Fragmentation = avg_fragmentation_in_percent, @PageCount = page_count
		FROM sys.dm_db_index_physical_stats(DB_ID(), @ObjectId, @IndexId, @PartitionNumber, 'LIMITED')
		WHERE index_level = 0 AND alloc_unit_type_desc = N'IN_ROW_DATA';

		SET @Action = CASE
			WHEN @PageCount < @MinPageCount             THEN N'NONE (small)'
			WHEN @Fragmentation < @ReorganizeThreshold  THEN N'NONE'
			WHEN @Fragmentation <= @RebuildThreshold    THEN N'REORGANIZE'
			ELSE N'REBUILD'
		END;

		SET @Sql = CASE @Action
			WHEN N'REORGANIZE' THEN CONCAT(N'ALTER INDEX ', QUOTENAME(@IndexName), N' ON ', @QualifiedName,
				N' REORGANIZE PARTITION = ', @PartitionNumber, N';')
			WHEN N'REBUILD' THEN CONCAT(N'ALTER INDEX ', QUOTENAME(@IndexName), N' ON ', @QualifiedName,
				N' REBUILD PARTITION = ', @PartitionNumber, N' WITH (SORT_IN_TEMPDB = ON',
				CASE WHEN @Online = 1 THEN N', ONLINE = ON' END, N');')
		END;

		INSERT INTO @Actions VALUES (@QualifiedName, @IndexName, @PartitionNumber, @Fragmentation, @PageCount, @Action, @Sql);

		IF @Sql IS NOT NULL
		BEGIN
			RAISERROR(@Sql, 0, 1) WITH NOWAIT;
			IF @Execute = 1
				EXEC sys.sp_executesql @Sql;
		END;

		FETCH NEXT FROM index_cursor INTO @IndexId, @IndexName;
	END;

	CLOSE index_cursor;
	DEALLOCATE index_cursor;

	-- Statistics: incremental ones on this partition, the others if rows changed
	IF @UpdateStatistics = 1
	BEGIN
		DECLARE stats_cursor CURSOR LOCAL FAST_FORWARD FOR
			SELECT s.name, s.is_incremental
			FROM sys.stats AS s
				CROSS APPLY sys.dm_db_stats_properties(s.object_id, s.stats_id) AS sp
			WHERE s.object_id = @ObjectId
			  AND (s.is_incremental = 1 OR sp.modification_counter > 0);

		OPEN stats_cursor;
		FETCH NEXT FROM stats_cursor INTO @StatsName, @IsIncremental;

		WHILE @@FETCH_STATUS = 0
		BEGIN
			SET @Sql = CONCAT(N'UPDATE STATISTICS ', @QualifiedName, N' (', QUOTENAME(@StatsName), N')',
				CASE WHEN @IsIncremental = 1 THEN CONCAT(N' WITH RESAMPLE ON PARTITIONS (', @PartitionNumber, N')') END, N';');

			INSERT INTO @Actions VALUES (@QualifiedName, @StatsName,
				CASE WHEN @IsIncremental = 1 THEN @PartitionNumber END, NULL, NULL, N'UPDATE STATISTICS', @Sql);

			RAISERROR(@Sql, 0, 1) WITH NOWAIT;
			IF @Execute = 1
				EXEC sys.sp_executesql @Sql;

			FETCH NEXT FROM stats_cursor INTO @StatsName, @IsIncremental;
		END;

		CLOSE stats_cursor;
		DEALLOCATE stats_cursor;
	END;

	SELECT * FROM @Actions;
END;
GO
