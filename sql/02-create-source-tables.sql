/*
================================================================================
 02-create-source-tables.sql - Tables before partitioning
================================================================================
 Reproduces the situation of the customer: dbo.T_Data, a large table fed
 continuously, references dbo.T_Mode. dbo.T_Data is not partitioned: all its
 rows sit in the PRIMARY filegroup.
================================================================================
*/
:r sql\00-settings.sql
:on error exit

USE [$(DatabaseName)];
GO

CREATE TABLE dbo.T_Mode
(
	Mode_ID INT NOT NULL,
	CONSTRAINT PK_T_Mode PRIMARY KEY CLUSTERED (Mode_ID)
);
GO

CREATE TABLE dbo.T_Data
(
	Data_Date  DATETIME      NOT NULL,
	Data_Value DECIMAL(18,3) NOT NULL,
	FK_Mode_ID INT           NOT NULL,
	CONSTRAINT PK_T_Data PRIMARY KEY CLUSTERED (Data_Date, FK_Mode_ID),
	CONSTRAINT FK_T_Data_T_Mode FOREIGN KEY (FK_Mode_ID) REFERENCES dbo.T_Mode (Mode_ID)
);
GO

CREATE NONCLUSTERED INDEX IX_T_Data_Data_Value ON dbo.T_Data (Data_Value);
GO
