# Partitioning

## Overview

This project contains a SQL Server setup script that demonstrates how to build and maintain a partitioned database.

The main goal of the solution is to:

- create a demo database dedicated to partitioning
- generate a large time-based dataset
- create yearly filegroups and files
- define a partition function and partition scheme on a `DATETIME` column
- move data into a partitioned staging table
- prepare a table switch strategy
- provide maintenance examples for integrity checks, index maintenance, and statistics updates

The repository currently centers on one main script:

- `partitioning-setup.sql`

The `Others/` folder is intentionally excluded from Git through `.gitignore`.

## What The Solution Does

At a high level, the SQL script builds a full partitioning lab around a table that stores timestamped data.

The workflow is:

1. Create a fresh demo database named `partitioning_demo`
2. Set the database to `FULL` recovery model and initialize the backup chain
3. Create the source tables
4. Generate reference and fact data
5. Create yearly filegroups and data files
6. Create a partition function
7. Create a partition scheme
8. Create a partitioned staging table
9. Copy data from the original non-partitioned table into the partitioned table
10. Add indexes and constraints on the partitioned table
11. Prepare a table switch approach
12. Provide maintenance scripts for integrity checks and index maintenance

## Main Objects Created By The Script

The script creates the following main database objects:

- database: `partitioning_demo`
- reference table: `dbo.T_Mode`
- source data table: `dbo.T_Data`
- partitioned target table: `dbo.T_Data_Staging`
- partition function: `PF_T_Data`
- partition scheme: `PSCH_T_Data`

## Detailed Functional Flow

### 1. Database Creation

The script starts by dropping and recreating `partitioning_demo` if it already exists.

It creates:

- one primary data file
- one log file

The file paths are hard-coded to:

- `S:\Data`
- `S:\Logs`

This means the target SQL Server environment must already provide those paths, or the script must be adapted before execution.

### 2. Recovery Model And Backup Initialization

After creating the database, the script:

- switches the database to `FULL` recovery model
- runs a backup to `NUL`

This is a common step to initialize the backup chain in a lab or setup scenario.

### 3. Base Table Creation

The script creates:

- `dbo.T_Mode`, a small lookup table containing mode identifiers
- `dbo.T_Data`, the original non-partitioned fact table

`dbo.T_Data` stores:

- `Data_Date`
- `Data_Value`
- `FK_Mode_ID`

It also creates a nonclustered index on `Data_Value`.

### 4. Data Generation

The script includes two possible data-generation patterns for `dbo.T_Data`:

- one row per second over a very large time window
- one row per minute over a large time window

The per-second section is explicitly marked as very expensive and time-consuming.

The data generation logic:

- starts around the beginning of year 2010
- generates random decimal values for `Data_Value`
- generates random foreign key values for `FK_Mode_ID`

This makes the script useful as a partitioning performance and maintenance lab rather than only a schema example.

### 5. Filegroup Creation

The script dynamically creates yearly filegroups from:

- `2010`
- to `2060`

For each year, it:

- creates one filegroup
- adds one data file tied to that filegroup

The naming convention is based on:

- `PARTITIONING_FG_<year>`
- `PARTITIONING_F_<year>_Dat`

This models a yearly storage layout where each time slice can be managed independently.

### 6. Partition Function Creation

The script creates a partition function named `PF_T_Data`.

Important characteristics:

- partitioning column type: `DATETIME`
- partition strategy: `RANGE RIGHT`
- one boundary value per year

The boundaries are generated dynamically from approximately 15 years in the past to 35 years in the future relative to the current date.

This gives the solution:

- historical partitions
- current partitions
- future-ready empty partitions

### 7. Partition Scheme Creation

The script then creates a partition scheme named `PSCH_T_Data`.

It reads the available filegroups from the database and maps them to the partition function, so partitions are distributed across the created yearly filegroups.

### 8. Partitioned Destination Table

The script creates `dbo.T_Data_Staging` on the partition scheme:

- storage target: `PSCH_T_Data(Data_Date)`

This makes the staging table the partitioned version of the source dataset.

### 9. Data Migration Into The Partitioned Table

The script inserts data from `dbo.T_Data` into `dbo.T_Data_Staging` using:

- `WITH (TABLOCK)`

This is the migration step that turns the original data into partitioned data.

At the moment, the script shows the migration for a processing range starting from year 2010 and ending at `GETDATE()`.

### 10. Constraints And Indexes On The Partitioned Table

After loading data into the partitioned table, the script adds:

- a primary key
- a foreign key to `dbo.T_Mode`
- a nonclustered index on `Data_Value`

It also includes comments about an important design choice:

- whether the nonclustered index should remain partitioned
- or be created on `PRIMARY` to avoid scanning all partitions for some lookup patterns

This is one of the practical tuning topics illustrated by the script.

### 11. Table Switch Preparation

The script includes a commented block showing how to rename:

- `dbo.T_Data` to `T_Data_Old`
- `dbo.T_Data_Staging` to `T_Data`

This demonstrates the final cutover idea once the partitioned table is ready.

It also mentions that `ALTER SCHEMA TRANSFER` could be used depending on the migration strategy.

### 12. Inspection Queries

The script provides diagnostic queries to:

- inspect partition numbers
- inspect filegroup allocation
- inspect row counts by partition and index type

These queries help validate that the partitioned table is actually distributed across the expected filegroups.

## Maintenance Strategy Included In The Script

The solution does not stop at table creation. It also proposes a maintenance approach.

### Integrity Checks

The script contains examples built around Ola Hallengren-style procedures located in:

- `[dba_tools].[dbo].[DatabaseIntegrityCheck]`

The examples show how to:

- check the current year filegroup daily
- check all primary filegroups in user databases daily
- check older filegroups less frequently

This is a key partitioning benefit: maintenance can target only the relevant storage slices instead of treating all filegroups equally.

### Index Maintenance

The script includes multiple patterns for index maintenance:

- direct rebuild of the current partition for key indexes
- global maintenance of the other indexes through `[dba_tools].[dbo].[IndexOptimize]`
- a more advanced cursor-based approach that reorganizes or rebuilds partitions depending on fragmentation thresholds

The advanced logic:

- detects the current year's filegroup
- finds the corresponding partition number
- reads fragmentation from `sys.dm_db_index_physical_stats`
- chooses no action, `REORGANIZE`, or `REBUILD` based on fragmentation percentage

### Statistics Maintenance

The script also includes statistics maintenance examples using:

- `sp_updatestats`
- `[dbo].[IndexOptimize]` with update-statistics options

## Dependencies And Assumptions

This project assumes:

- Microsoft SQL Server
- an environment where `S:\Data` and `S:\Logs` exist, or equivalent paths after adaptation
- enough storage space for the generated dataset
- access to maintenance procedures from a `dba_tools` database for the maintenance section

The maintenance examples specifically rely on procedures typically associated with the Ola Hallengren maintenance solution or a customized deployment of those procedures:

- `DatabaseIntegrityCheck`
- `IndexOptimize`

If those procedures are not installed, the maintenance part of the script will need to be adapted or skipped.

## How To Use The Project

Typical usage is:

1. Review and adapt file paths and sizing values
2. Review and adapt the data-generation volume
3. Run `partitioning-setup.sql` in SQL Server Management Studio or another SQL execution tool
4. Validate filegroups, partitions, and row distribution
5. Optionally execute the maintenance sections according to your environment

## Important Notes

- This is a demo/lab-oriented solution, not a fully parameterized deployment framework
- The data-generation sections can produce a very large number of rows
- The script uses hard-coded storage paths and database names
- The maintenance examples assume supporting DBA tooling is already present
- The final table switch is intentionally left commented so it can be reviewed before execution

## Repository Files

```text
partitioning/
|-- .gitignore
|-- partitioning-setup.sql
`-- README.md
```
