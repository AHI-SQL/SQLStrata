/*
================================================================================
 07-copy-history.sql - Copy of the rows dated before CopyUpTo
================================================================================
 Runs while the application keeps writing to dbo.T_Data: the rows dated
 before CopyUpTo must no longer change.

 One transaction per year, so a failure or a cancel loses one year at most.
 A year that already has rows in dbo.T_Data_Staging is skipped: the script can
 be run again after an interruption.

 Minimal logging: INSERT ... WITH (TABLOCK) into a heap writes only the page
 allocations to the log, provided the database is in the SIMPLE or
 BULK_LOGGED recovery model. The script switches to BULK_LOGGED for the copy
 and back to FULL at the end.
     - Take a log backup just before and just after: a log backup that
       contains minimally logged operations cannot be restored to a point in
       time inside it.
     - Each statement holds a table lock on dbo.T_Data_Staging only; the
       reads of dbo.T_Data take shared locks, as any large query would.
 Keep the database in FULL, and remove the two ALTER DATABASE below, if it is
 part of an availability group or uses log shipping: the copy is then fully
 logged, and the log must be sized for it.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

ALTER DATABASE CURRENT SET RECOVERY BULK_LOGGED;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE
	@CopyUpTo  DATETIME = CAST('$(CopyUpTo)' AS DATE),
	@YearStart DATETIME,
	@YearEnd   DATETIME,
	@Rows      BIGINT,
	@Message   NVARCHAR(200);

SELECT @YearStart = DATEADD(YEAR, DATEDIFF(YEAR, 0, MIN(Data_Date)), 0)
FROM dbo.T_Data;

WHILE @YearStart < @CopyUpTo
BEGIN
	SET @YearEnd = DATEADD(YEAR, 1, @YearStart);
	IF @YearEnd > @CopyUpTo
		SET @YearEnd = @CopyUpTo;

	IF EXISTS (SELECT 1 FROM dbo.T_Data_Staging WHERE Data_Date >= @YearStart AND Data_Date < @YearEnd)
	BEGIN
		SET @Message = CONCAT(CONVERT(CHAR(10), @YearStart, 120), ': already copied, skipped');
	END
	ELSE
	BEGIN
		BEGIN TRANSACTION;

		INSERT INTO dbo.T_Data_Staging WITH (TABLOCK) (Data_Date, Data_Value, FK_Mode_ID)
		SELECT Data_Date, Data_Value, FK_Mode_ID
		FROM dbo.T_Data
		WHERE Data_Date >= @YearStart
		  AND Data_Date <  @YearEnd;   -- half-open range: no row is lost or copied twice

		SET @Rows = @@ROWCOUNT;
		COMMIT TRANSACTION;

		SET @Message = CONCAT(CONVERT(CHAR(10), @YearStart, 120), ' to ', CONVERT(CHAR(10), @YearEnd, 120), ': ', @Rows, ' rows copied');
	END;

	RAISERROR(@Message, 0, 1) WITH NOWAIT;
	SET @YearStart = @YearEnd;
END;
GO

ALTER DATABASE CURRENT SET RECOVERY FULL;
GO
