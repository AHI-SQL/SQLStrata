/*
================================================================================
 03-load-sample-data.sql - Sample data
================================================================================
 dbo.T_Mode: modes 1 to ModeCount.
 dbo.T_Data: one row every SampleIntervalMinutes minutes from SampleStart to
 SampleEnd, with a random value and a random mode.

 The rows are generated set-based, one year per transaction, instead of one
 INSERT per row: 7.9 million rows load in a few minutes instead of hours.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

INSERT INTO dbo.T_Mode (Mode_ID)
SELECT TOP ($(ModeCount)) ROW_NUMBER() OVER (ORDER BY (SELECT NULL))
FROM sys.all_columns;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE
	@SampleStart     DATETIME = CAST('$(SampleStart)' AS DATE), -- DATE parses yyyy-mm-dd whatever the session language
	@SampleEnd       DATETIME = CAST('$(SampleEnd)' AS DATE),
	@IntervalMinutes INT      = $(SampleIntervalMinutes),
	@ModeCount       INT      = $(ModeCount),
	@YearStart       DATETIME,
	@YearEnd         DATETIME,
	@FirstRow        BIGINT,
	@LastRow         BIGINT,
	@Message         NVARCHAR(200);

-- Row n (from 0) is dated SampleStart + n * IntervalMinutes. Each year loads the
-- rows from FirstRow to LastRow, so the dates stay on the same grid across years.
SET @YearStart = @SampleStart;

WHILE @YearStart < @SampleEnd
BEGIN
	SET @YearEnd = DATEADD(YEAR, DATEDIFF(YEAR, 0, @YearStart) + 1, 0);
	IF @YearEnd > @SampleEnd
		SET @YearEnd = @SampleEnd;

	SET @FirstRow = (DATEDIFF_BIG(MINUTE, @SampleStart, @YearStart) + @IntervalMinutes - 1) / @IntervalMinutes;
	SET @LastRow  = (DATEDIFF_BIG(MINUTE, @SampleStart, @YearEnd)   + @IntervalMinutes - 1) / @IntervalMinutes - 1;

	BEGIN TRANSACTION;

	WITH Numbers AS
	(
		SELECT TOP (@LastRow - @FirstRow + 1)
			@FirstRow + ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS RowNumber
		FROM sys.all_columns AS a
			CROSS JOIN sys.all_columns AS b
	)
	INSERT INTO dbo.T_Data WITH (TABLOCK) (Data_Date, Data_Value, FK_Mode_ID)
	SELECT
		DATEADD(MINUTE, RowNumber * @IntervalMinutes, @SampleStart),
		ROUND(RAND(CHECKSUM(NEWID())) * 100000000000000, 3),
		ABS(CHECKSUM(NEWID()) % @ModeCount) + 1
	FROM Numbers;

	COMMIT TRANSACTION;

	SET @Message = CONCAT(CONVERT(CHAR(10), @YearStart, 120), ' to ', CONVERT(CHAR(10), @YearEnd, 120),
		': ', @LastRow - @FirstRow + 1, ' rows');
	RAISERROR(@Message, 0, 1) WITH NOWAIT;

	SET @YearStart = @YearEnd;
END;
GO
