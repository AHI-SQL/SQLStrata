/*
================================================================================
 10-swap-tables.sql - The partitioned table takes the place of dbo.T_Data
================================================================================
 Run with the application stopped, right after the last run of
 09-copy-delta.sql. In one transaction:
     1. checks that dbo.T_Data_Staging has as many rows as dbo.T_Data;
     2. renames dbo.T_Data to dbo.T_Data_Old, with its constraints and index;
     3. renames dbo.T_Data_Staging to dbo.T_Data, with its constraints and
        index, which take the names of the original table;
     4. grants on the new dbo.T_Data the permissions that were granted on the
        original table (they stay attached to the renamed object otherwise).
 Any error rolls everything back: dbo.T_Data is then left as it was.

 sp_rename needs a schema modification lock on both tables: it waits for the
 running queries. The swap itself takes a second.

 Not handled here, to check on a real database: triggers, foreign keys of
 other tables that reference dbo.T_Data, views and functions created WITH
 SCHEMABINDING, replication, change data capture or change tracking.

 Keep dbo.T_Data_Old until the application has been checked, then drop it.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @SourceRows BIGINT, @TargetRows BIGINT, @Message NVARCHAR(400), @Grants NVARCHAR(MAX);

IF OBJECT_ID(N'dbo.T_Data_Staging', N'U') IS NULL OR OBJECT_ID(N'dbo.T_Data_Old', N'U') IS NOT NULL
	THROW 50000, 'Nothing to swap: dbo.T_Data_Staging is missing, or dbo.T_Data_Old already exists.', 1;

BEGIN TRANSACTION;

-- Exclusive locks: no row can be written between the count and the rename.
SELECT @SourceRows = COUNT_BIG(*) FROM dbo.T_Data WITH (TABLOCKX, HOLDLOCK);
SELECT @TargetRows = COUNT_BIG(*) FROM dbo.T_Data_Staging WITH (TABLOCKX, HOLDLOCK);

IF @SourceRows <> @TargetRows
BEGIN
	SET @Message = CONCAT('Row counts differ: dbo.T_Data ', @SourceRows, ', dbo.T_Data_Staging ', @TargetRows,
		'. Run 09-copy-delta.sql again with the application stopped.');
	THROW 50001, @Message, 1;
END;

-- Permissions granted on the original table, to grant again on the new one.
SELECT @Grants = STRING_AGG(CAST(
	CONCAT(CASE WHEN p.state = 'W' THEN N'GRANT' ELSE p.state_desc END, N' ', p.permission_name,
		N' ON dbo.T_Data TO ', QUOTENAME(USER_NAME(p.grantee_principal_id)),
		CASE WHEN p.state = 'W' THEN N' WITH GRANT OPTION' END, N';') AS NVARCHAR(MAX)), NCHAR(10))
FROM sys.database_permissions AS p
WHERE p.major_id = OBJECT_ID(N'dbo.T_Data')
  AND p.class = 1
  AND p.minor_id = 0;

EXEC sys.sp_rename N'dbo.T_Data', N'T_Data_Old', N'OBJECT';
EXEC sys.sp_rename N'dbo.PK_T_Data', N'PK_T_Data_Old', N'OBJECT';
EXEC sys.sp_rename N'dbo.FK_T_Data_T_Mode', N'FK_T_Data_Old_T_Mode', N'OBJECT';
EXEC sys.sp_rename N'dbo.T_Data_Old.IX_T_Data_Data_Value', N'IX_T_Data_Old_Data_Value', N'INDEX';

EXEC sys.sp_rename N'dbo.T_Data_Staging', N'T_Data', N'OBJECT';
EXEC sys.sp_rename N'dbo.PK_T_Data_Staging', N'PK_T_Data', N'OBJECT';
EXEC sys.sp_rename N'dbo.FK_T_Data_Staging_T_Mode', N'FK_T_Data_T_Mode', N'OBJECT';
EXEC sys.sp_rename N'dbo.T_Data.IX_T_Data_Staging_Data_Value', N'IX_T_Data_Data_Value', N'INDEX';

IF @Grants IS NOT NULL
	EXEC sys.sp_executesql @Grants;

COMMIT TRANSACTION;

SET @Message = CONCAT('dbo.T_Data is now partitioned: ', @TargetRows, ' rows. The original table is dbo.T_Data_Old.');
RAISERROR(@Message, 0, 1) WITH NOWAIT;
GO
