/*
================================================================================
 09-copy-delta.sql - Copy of the rows dated from CopyUpTo on
================================================================================
 Copies the rows of dbo.T_Data dated from CopyUpTo on that dbo.T_Data_Staging
 does not have yet (same primary key). It can run as often as needed:
     - while the application runs, to bring the copy close to the source;
     - one last time with the application stopped (no write to dbo.T_Data),
       right before 10-swap-tables.sql. This last run copies only the rows
       written since the previous run: the application stop lasts minutes.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @CopyUpTo DATETIME = CAST('$(CopyUpTo)' AS DATE), @Message NVARCHAR(200);

INSERT INTO dbo.T_Data_Staging (Data_Date, Data_Value, FK_Mode_ID)
SELECT s.Data_Date, s.Data_Value, s.FK_Mode_ID
FROM dbo.T_Data AS s
WHERE s.Data_Date >= @CopyUpTo
  AND NOT EXISTS
  (
	SELECT 1
	FROM dbo.T_Data_Staging AS t
	WHERE t.Data_Date  = s.Data_Date
	  AND t.FK_Mode_ID = s.FK_Mode_ID
  );

SET @Message = CONCAT(@@ROWCOUNT, ' rows copied from ', CONVERT(CHAR(10), @CopyUpTo, 120), ' on');
RAISERROR(@Message, 0, 1) WITH NOWAIT;
GO
