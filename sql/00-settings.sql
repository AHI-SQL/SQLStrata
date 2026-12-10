/*
================================================================================
 00-settings.sql - Settings shared by every script of the project
================================================================================
 The scripts use SQLCMD variables: run them with sqlcmd, or in SSMS with
 Query > SQLCMD Mode enabled. Edit the values below, then run run-demo.sql
 from the root of the repository (sqlcmd resolves :r paths from the current
 directory):

     sqlcmd -S <server> -E -C -I -i run-demo.sql

 Every other script starts with ":r sql\00-settings.sql", so it can also be
 run on its own.
================================================================================
*/

-- Demo database and the folders of its files (end the paths with a backslash;
-- SQL Server does not create the folders).
:setvar DatabaseName        "partitioning_demo"
:setvar DataPath            "S:\Data\"
:setvar LogPath             "S:\Logs\"

-- Database holding the maintenance solution of Ola Hallengren
-- (https://ola.hallengren.com), used by the scripts of maintenance\.
:setvar ToolsDatabase       "dba_tools"

-- One filegroup, one file and one partition per year, from FirstYear to LastYear.
-- The filegroups are created in advance, so no job has to create them later.
:setvar FirstYear           "2010"
:setvar LastYear            "2060"
:setvar YearFileSizeMB      "64"
:setvar YearFileGrowthMB    "64"

-- Sample data: one dbo.T_Data row every SampleIntervalMinutes minutes, from
-- SampleStart (included) to SampleEnd (excluded), spread over ModeCount modes.
-- 1 minute from 2010 to 2025 gives 7,889,760 rows, as in the blog post.
:setvar SampleStart         "2010-01-01"
:setvar SampleEnd           "2025-01-01"
:setvar SampleIntervalMinutes "1"
:setvar ModeCount           "300"

-- Rows dated before CopyUpTo are copied while the application keeps running
-- (07-copy-history.sql); the rows from CopyUpTo on are copied during the
-- short application stop (09-copy-delta.sql). Format yyyy-mm-dd.
:setvar CopyUpTo            "2024-07-01"
