/*
================================================================================
 run-demo.sql - Runs the whole demo, from an empty instance to a partitioned
 dbo.T_Data and its maintenance procedure
================================================================================
 Run from the root of the repository, after editing sql\00-settings.sql:

     sqlcmd -S <server> -E -C -I -i run-demo.sql

 or open it in SSMS with Query > SQLCMD Mode enabled. The demo database is
 DROPPED and created again: test instance only.

 In a real migration the steps are run one by one, on different days:
     07 and 08 while the application runs, 09 several times, then the
     application stop, 09 one last time, 10 and 11.
================================================================================
*/
:on error exit

:r sql\01-create-database.sql
:r sql\02-create-source-tables.sql
:r sql\03-load-sample-data.sql
:r sql\04-create-filegroups.sql
:r sql\05-create-partition-function-and-scheme.sql
:r sql\06-create-partitioned-table.sql
:r sql\07-copy-history.sql
:r sql\08-create-partitioned-indexes.sql
:r sql\09-copy-delta.sql
:r sql\10-swap-tables.sql
:r sql\11-verify.sql
:r maintenance\01-create-procedure-maintain-partition.sql
