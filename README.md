# SQLStrata

**SQL Server table partitioning, one stratum per year: migration and maintenance.**

T-SQL scripts that partition a large, continuously used SQL Server table by year, **without stopping the application for more than a few minutes**, then maintain it partition by partition.

They accompany the blog post [Customer case study – SQL Server table partitioning](https://www.dbi-services.com/blog/customer-case-study-sql-server-table-partitioning/) (Amine Haloui, dbi services, February 2025) and reproduce the case on a demo database.

## Contents

- [The case](#the-case)
- [Design](#design)
- [Repository layout](#repository-layout)
- [Requirements](#requirements)
- [Running the demo](#running-the-demo)
- [Migration runbook](#migration-runbook)
- [Maintenance](#maintenance)
- [Adding years, archiving and purging](#adding-years-archiving-and-purging)
- [Querying a partitioned table](#querying-a-partitioned-table)
- [Tests](#tests)
- [Changes from the script of the blog post](#changes-from-the-script-of-the-blog-post)
- [Before using it on a real database](#before-using-it-on-a-real-database)

## The case

A customer table of about 1 TB and several billion rows, fed continuously by several sources and read by reports:

- old data had to be archived, and deleted selectively, without disturbing the applications;
- index maintenance, statistics updates and integrity checks no longer fit in the maintenance window;
- the data files sat on an MBR volume, limited to 2 TB.

The table, `dbo.T_Data`, references a small table, `dbo.T_Mode`. It is written to all the time, so it cannot be rebuilt in place on a partition scheme. Instead, a partitioned copy is filled next to it while the application runs; the application then stops for a few minutes, the last rows are copied, and the two tables are swapped.

## Design

| Object | Definition |
|---|---|
| Partitioning column | `Data_Date DATETIME NOT NULL`, first key column of the clustered primary key |
| Partition function `PF_T_Data` | `RANGE RIGHT`, one boundary on January 1st of each year, 2010 to 2060 |
| Partition scheme `PSCH_T_Data` | one filegroup per year; partition 1 (before 2010) on `PRIMARY`, kept empty |
| Filegroups and files | `PARTITIONING_FG_<year>` holding `PARTITIONING_F_<year>_Dat.ndf`, created in advance up to 2060 |
| Indexes | all **aligned** on `PSCH_T_Data(Data_Date)`, with incremental statistics |

```text
partition   1   Data_Date <  2010-01-01                 PRIMARY (empty)
partition   2   2010-01-01 <= Data_Date < 2011-01-01    PARTITIONING_FG_2010
...
partition  52   Data_Date >= 2060-01-01                 PARTITIONING_FG_2060
```

Why these choices:

- **RANGE RIGHT** on a date: each boundary, January 1st at 00:00:00, opens its year. With RANGE LEFT the midnight of January 1st would fall into the previous year.
- **One filegroup per year**: each year can be checked (`DBCC CHECKFILEGROUP`), backed up, restored or moved to another volume on its own. The customer put the new files on a GPT volume, which removes the 2 TB limit.
- **Filegroups created in advance**: no job has to create next year's filegroup in time. An empty 64 MB file per year costs little.
- **Aligned indexes**: needed to switch a partition in or out (archiving, purging), and to rebuild a single partition.
- **Incremental statistics** (`STATISTICS_INCREMENTAL = ON`): one statistics object per partition. The nightly job updates the current year only, instead of sampling the whole table.

## Repository layout

```text
run-demo.sql                       Runs sql\01 to sql\11 and creates the maintenance procedure
sql\
    00-settings.sql                Settings (SQLCMD variables): names, paths, years, sample size
    01-create-database.sql         Demo database, FULL recovery
    02-create-source-tables.sql    dbo.T_Mode and dbo.T_Data, not partitioned
    03-load-sample-data.sql        Sample rows, set-based (7.9 million rows in about a minute)
    04-create-filegroups.sql       One filegroup and one file per year
    05-create-partition-function-and-scheme.sql
    06-create-partitioned-table.sql   dbo.T_Data_Staging, heap on the partition scheme
    07-copy-history.sql            Copy of the rows before CopyUpTo, minimally logged, year by year
    08-create-partitioned-indexes.sql Primary key, foreign key and index, aligned
    09-copy-delta.sql              Copy of the rows from CopyUpTo on (repeatable)
    10-swap-tables.sql             The partitioned table takes the place of dbo.T_Data
    11-verify.sql                  Checks, then rows and size per partition
    12-sample-queries.sql          Partition elimination
maintenance\
    01-create-procedure-maintain-partition.sql   dbo.usp_MaintainPartition
    02-integrity-checks.sql        DBCC CHECKFILEGROUP: current year daily, past years weekly
    03-index-maintenance.sql       Current partition, then IndexOptimize for everything else
    04-add-years.sql               SPLIT: partitions beyond LastYear
    05-archive-year.sql            SWITCH: a past year out to dbo.T_Data_Archive
tests\
    Invoke-SQLStrataTest.ps1       End-to-end test on a test instance
```

## Requirements

- **SQL Server 2017 or later**, any edition (partitioning is in every edition since SQL Server 2016 SP1). The scripts use `STRING_AGG` (2017), `CREATE OR ALTER`, `DATEDIFF_BIG` and `TRUNCATE TABLE ... WITH (PARTITIONS ...)` (2016). Online partition rebuilds (`@Online = 1`) need the Enterprise or Developer edition.
- **sqlcmd**, or SSMS with *Query > SQLCMD Mode* enabled: the scripts use `:setvar` and `:r`.
- For the scripts of `maintenance\` that call them: the [maintenance solution of Ola Hallengren](https://ola.hallengren.com) installed in the database named by `ToolsDatabase` (`dba_tools` by default).
- Tested on SQL Server 2022 CU12 Developer edition (16.0.4115.5), Windows Server 2025.

## Running the demo

1. Edit `sql\00-settings.sql`: at least `DataPath` and `LogPath`. The folders must exist.
2. From the root of the repository:

   ```cmd
   sqlcmd -S <server> -E -C -I -i run-demo.sql
   ```

`-I` sets `QUOTED_IDENTIFIER ON`, as SSMS does. The script **drops and recreates** the demo database: use a test instance. With the default settings (one row per minute from 2010 to 2024, 7,889,760 rows) the whole demo runs in about two minutes on a 4-vCPU test VM.

## Migration runbook

On a real database the scripts are run one by one, at different moments:

| When | Script | Application |
|---|---|---|
| Days before | `04`, `05`: filegroups, files, partition function and scheme | running |
| | `06`: empty partitioned table `dbo.T_Data_Staging` | running |
| | `07`: copy of the history, up to `CopyUpTo` | running |
| | `08`: indexes of the partitioned table | running |
| Up to the stop | `09`: copy of the rows written since `CopyUpTo`, as often as needed | running |
| **Stop** | `09` one last time: only the rows written since the previous run | **stopped** |
| | `10`: swap, in one transaction | **stopped** |
| | `11`: checks | **stopped** |
| After | application restarted and checked, then `DROP TABLE dbo.T_Data_Old` | running |

Notes:

- **`07` and the recovery model.** The copy into a heap with `TABLOCK` is minimally logged only in the `BULK_LOGGED` or `SIMPLE` recovery model: the script switches to `BULK_LOGGED` and back to `FULL`. Take a log backup just before and just after: a log backup that contains minimally logged operations cannot be restored to a point in time inside it. In an availability group, or with log shipping, keep `FULL` (remove the two `ALTER DATABASE`): the copy is then fully logged, and the log must be sized for it.
- **`07` can be run again** after an interruption: each year is one transaction, and the years already copied are skipped.
- **Rows before `CopyUpTo` must no longer change**: they are copied once. Choose `CopyUpTo` accordingly.
- **Index-first variant.** The blog post also describes creating the indexes before the copy. The copy then sorts the rows as it goes: tempdb can grow a lot, and the memory grant of the `INSERT` may need the hints `MIN_GRANT_PERCENT` and `MAX_GRANT_PERCENT`.
- **`10` refuses to swap** if the two tables do not have the same number of rows, and rolls everything back on any error. It gives the partitioned table and its constraints the original names (`PK_T_Data`, `FK_T_Data_T_Mode`, `IX_T_Data_Data_Value`), the original ones get the suffix `_Old`, and the object permissions of the original table are granted again on the new one.

## Maintenance

| SQL Server Agent job | Schedule | Script |
|---|---|---|
| Integrity check, current year | daily | `maintenance\02-integrity-checks.sql`, first step: `PARTITIONING_FG_<current year>` and `PRIMARY` |
| Integrity check, past years | weekly | `maintenance\02-integrity-checks.sql`, second step: every other filegroup |
| Index maintenance | daily | `maintenance\03-index-maintenance.sql`: `dbo.usp_MaintainPartition`, then `IndexOptimize` |

The current year is read from the partition scheme, so the jobs follow the change of year on their own. The scripts are delivered with `@Execute = 'N'` (or `0`): they print the commands without running them. Set `'Y'` (or `1`) in the jobs.

**`dbo.usp_MaintainPartition`.** `IndexOptimize` works on whole indexes: it would rebuild every partition of every year. The past years do not change; only the current partition receives rows. The procedure works on that partition only:

| Fragmentation of the partition | Action |
|---|---|
| below `@ReorganizeThreshold` (5 %) | none |
| from 5 % to `@RebuildThreshold` (20 %) | `ALTER INDEX ... REORGANIZE PARTITION = n` |
| above 20 % | `ALTER INDEX ... REBUILD PARTITION = n` (`ONLINE` if `@Online = 1`) |

Partitions under `@MinPageCount` pages (1,000) are skipped. The incremental statistics are then updated for that partition only (`UPDATE STATISTICS ... WITH RESAMPLE ON PARTITIONS (n)`), and the other statistics of the table if rows changed.

```sql
EXEC dbo.usp_MaintainPartition;                              -- dbo.T_Data, partition of today
EXEC dbo.usp_MaintainPartition @PartitionDate = '20240101';  -- partition of 2024
EXEC dbo.usp_MaintainPartition @Execute = 0;                 -- print the commands only
```

`IndexOptimize` then handles every other index of the user databases, with `dbo.T_Data` excluded (`@Indexes = 'ALL_INDEXES, -partitioning_demo.dbo.T_Data'`).

## Adding years, archiving and purging

**Beyond 2060**: raise `LastYear` in `sql\00-settings.sql`, run `sql\04-create-filegroups.sql`, then `maintenance\04-add-years.sql`. For each new year it marks the filegroup `NEXT USED` and splits the last partition. Run it while that partition is still empty: the split then moves no data.

**Archiving a year**: `maintenance\05-archive-year.sql` (variable `ArchiveYear`) moves all the rows of a past year to `dbo.T_Data_Archive` with `ALTER TABLE ... SWITCH PARTITION`. It is a metadata change: instant, whatever the number of rows, and almost nothing is written to the log. The rows stay in the filegroup of their year. The archive table is created on the first run, on the same partition scheme, with the same aligned indexes.

**Purging it**, once backed up or exported:

```sql
TRUNCATE TABLE dbo.T_Data_Archive WITH (PARTITIONS (2));  -- 2 = partition of 2010
```

`SWITCH` and `TRUNCATE` need a schema modification lock for a moment: they wait for the running queries, and block the new ones while they wait. Run them in a quiet period.

## Querying a partitioned table

Measured on the demo data (`sql\12-sample-queries.sql`, `SET STATISTICS IO ON`):

| Query | Partitions read | Logical reads |
|---|---|---|
| `WHERE Data_Date >= '20230601' AND Data_Date < '20230701'` | 1 | 164 |
| `WHERE Data_Value = @Value` | all (one seek in each) | 44 |
| `WHERE Data_Value = @Value AND Data_Date >= '20230101' AND Data_Date < '20240101'` | 1 | 3 |

A filter on `Data_Date` lets the optimizer read only the partitions of that range (partition elimination). Write the range as it is: `YEAR(Data_Date) = 2023` applies a function to the column and prevents both partition elimination and index seeks.

The aligned index on `Data_Value` is the trade-off of this design: without a filter on `Data_Date`, a query seeks in every partition. If such queries are frequent and critical, that index can be created `ON [PRIMARY]` (non-aligned) instead, but `SWITCH` then becomes impossible until it is dropped.

## Tests

`tests\Invoke-SQLStrataTest.ps1` runs the whole migration on a test instance, step by step as in production, and checks each result. It runs on the SQL Server machine (Windows PowerShell 5.1 and `sqlcmd`):

```powershell
.\tests\Invoke-SQLStrataTest.ps1 -ServerInstance . -WorkFolder D:\SQLStrataTest -ToolsDatabase dba_tools -Cleanup
```

Among its 42 checks: the copy can be resumed; rows written during the copy are caught by the delta; the swap refuses to run while rows are missing; the partitioned table gets the original names; a fragmented partition of 2024 is rebuilt while the other partitions are left untouched; its incremental statistics are updated; the integrity check jobs select the right filegroups; `IndexOptimize` leaves `dbo.T_Data` out; two years can be added; a year can be archived and purged.

Last run, 2026-12-10, SQL Server 2022 CU12 Developer, 4 vCPU, 8 GB, all checks passed:

| Step (7,889,760 rows) | Duration |
|---|---|
| `03` sample data | 63 s |
| `04` 51 filegroups and files | 5 s |
| `07` copy of 7,624,800 rows, minimally logged | 4 s |
| `08` primary key, foreign key and index | 17 s |
| `09` delta, 265,461 rows | 8 s |
| `10` swap | 2 s |

## Changes from the script of the blog post

The original single script, `partitioning-setup.sql`, was split into the steps above. Along the way:

- **Fixed**:
  - sample queries on a column that does not exist (`Val_date`);
  - copy of every row instead of one year (`BETWEEN @Begin AND GETDATE()`);
  - minimal logging requested in the `FULL` recovery model, where it cannot happen;
  - index maintenance acting on every table of the database, with a partition number that could match several rows;
  - `IndexOptimize` exclusions written without the table name, which excluded nothing.
- **Deterministic**:
  - partition boundaries from fixed years instead of `GETDATE()`;
  - boundaries written as `yyyymmdd`, read the same way in every session language (the original text dates depended on it);
  - filegroups mapped by name instead of by internal identifier.
- **Faster**: set-based sample data instead of one `INSERT` per row. `DELAYED_DURABILITY = FORCED` is therefore no longer needed.
- **Safer**:
  - the swap checks the row counts and runs in one transaction;
  - the copy is repeatable and resumable;
  - the swap restores the original names and permissions;
  - checks after the migration.
- **Added**:
  - incremental statistics;
  - adding years (`SPLIT`), archiving (`SWITCH`) and purging (`TRUNCATE ... PARTITIONS`);
  - an end-to-end test.

## Before using it on a real database

- `10-swap-tables.sql` does not handle triggers, foreign keys of other tables that reference `dbo.T_Data`, views or functions created `WITH SCHEMABINDING`, replication, change data capture or change tracking: check them first.
- Column-level permissions are not copied by the swap, only object-level ones.
- Size the log and tempdb for `08` (index creation, `SORT_IN_TEMPDB = ON`).
- Run the whole procedure on a restored copy of the production database first, and time each step.
