<#
.SYNOPSIS
    End-to-end test of the partitioning scripts on a test SQL Server instance.

.DESCRIPTION
    Copies the repository to WorkFolder, points sql\00-settings.sql to a test
    database there, then runs the migration step by step as in production:
      - loads the source table, copies the history, builds the indexes;
      - writes new rows into dbo.T_Data while the copy is in progress;
      - checks that the swap refuses to run while rows are missing;
      - copies the delta, swaps, verifies;
      - fragments the 2024 partition and runs dbo.usp_MaintainPartition;
      - runs the Ola Hallengren job steps with @Execute = 'N' (if installed);
      - adds two years beyond LastYear (SPLIT) and archives 2010 (SWITCH).
    Each check prints PASS or FAIL; the script ends with exit code 1 on any
    failure. The test database is DROPPED and created again.

.EXAMPLE
    .\tests\Invoke-PartitioningTest.ps1 -ServerInstance . -WorkFolder D:\PartitioningTest -ToolsDatabase dba_tools -Cleanup
#>
[CmdletBinding()]
param(
    [string] $ServerInstance = '.',
    [Parameter(Mandatory)] [string] $WorkFolder,
    [string] $DatabaseName = 'partitioning_test',
    [int]    $SampleIntervalMinutes = 60,
    [string] $ToolsDatabase,
    [switch] $Cleanup
)

$ErrorActionPreference = 'Stop'
$script:Failures = 0
$RepoRoot = Split-Path -Parent $PSScriptRoot

function Write-Check([string] $Name, [bool] $Passed, [string] $Detail = '') {
    if ($Passed) { Write-Host "PASS  $Name $Detail" } else { Write-Host "FAIL  $Name $Detail"; $script:Failures++ }
}

# Runs a script file in SQLCMD mode from the copy of the repository; returns exit code and output.
function Invoke-SqlFile([string] $File) {
    Push-Location $Repo
    try {
        $output = & sqlcmd.exe -S $ServerInstance -E -C -b -I -i $File 2>&1 | Out-String
        return [pscustomobject] @{ ExitCode = $LASTEXITCODE; Output = $output }
    } finally { Pop-Location }
}

function Invoke-Step([string] $File) {
    $started = Get-Date
    $result = Invoke-SqlFile $File
    $seconds = [math]::Round(((Get-Date) - $started).TotalSeconds, 1)
    Write-Check $File ($result.ExitCode -eq 0) "($seconds s)"
    if ($result.ExitCode -ne 0) { Write-Host $result.Output; throw "Step failed: $File" }
    return $result.Output
}

# Runs a query and returns the first column of the first row.
function Get-SqlValue([string] $Query) {
    $value = & sqlcmd.exe -S $ServerInstance -E -C -b -I -d $DatabaseName -h -1 -W -Q "SET NOCOUNT ON; $Query" 2>&1
    if ($LASTEXITCODE -ne 0) { throw "Query failed: $Query`n$value" }
    return ($value | Where-Object { $_ -ne '' } | Select-Object -First 1)
}

function Set-Setting([string] $Name, [string] $Value) {
    $file = Join-Path $Repo 'sql\00-settings.sql'
    $text = [IO.File]::ReadAllText($file)
    $text = [regex]::Replace($text, "(?m)^:setvar\s+$Name\s+.*$", ":setvar $Name `"$Value`"")
    [IO.File]::WriteAllText($file, $text)
}

# --- Copy of the repository, with the test settings ---------------------------------------------
$Repo = Join-Path $WorkFolder 'repo'
$DataFolder = Join-Path $WorkFolder 'Data\'
if (Test-Path $Repo) { Remove-Item $Repo -Recurse -Force }
New-Item -ItemType Directory -Force -Path $Repo, $DataFolder | Out-Null
Copy-Item -Path (Join-Path $RepoRoot '*') -Destination $Repo -Recurse -Exclude '.git'

Set-Setting 'DatabaseName' $DatabaseName
Set-Setting 'DataPath' $DataFolder
Set-Setting 'LogPath' $DataFolder
Set-Setting 'SampleIntervalMinutes' $SampleIntervalMinutes
Set-Setting 'YearFileSizeMB' '8'
Set-Setting 'YearFileGrowthMB' '64'
if ($ToolsDatabase) { Set-Setting 'ToolsDatabase' $ToolsDatabase }

# --- Migration -------------------------------------------------------------------------------------
'sql\01-create-database.sql', 'sql\02-create-source-tables.sql', 'sql\03-load-sample-data.sql',
'sql\04-create-filegroups.sql', 'sql\05-create-partition-function-and-scheme.sql',
'sql\06-create-partitioned-table.sql', 'sql\07-copy-history.sql',
'sql\08-create-partitioned-indexes.sql' | ForEach-Object { Invoke-Step $_ | Out-Null }

$expected = [long] (Get-SqlValue "SELECT DATEDIFF_BIG(MINUTE, '20100101', '20250101') / $SampleIntervalMinutes")
$loaded = [long] (Get-SqlValue 'SELECT COUNT_BIG(*) FROM dbo.T_Data')
Write-Check 'sample data loaded' ($loaded -eq $expected) "($loaded rows, expected $expected)"

$recovery = Get-SqlValue 'SELECT recovery_model_desc FROM sys.databases WHERE name = DB_NAME()'
Write-Check 'recovery model back to FULL after the copy' ($recovery -eq 'FULL') "($recovery)"

$history = [long] (Get-SqlValue "SELECT COUNT_BIG(*) FROM dbo.T_Data WHERE Data_Date < '20240701'")
$copied = [long] (Get-SqlValue 'SELECT COUNT_BIG(*) FROM dbo.T_Data_Staging')
Write-Check 'history copied up to CopyUpTo, nothing after' ($copied -eq $history) "($copied rows)"

$rerun = Invoke-Step 'sql\07-copy-history.sql'
Write-Check 'copy of the history can run again (years skipped)' ($rerun -match 'already copied, skipped')

# The application keeps writing while the copy runs: new rows in 2025, and late rows in 2024.
Get-SqlValue @"
INSERT INTO dbo.T_Data (Data_Date, Data_Value, FK_Mode_ID)
SELECT DATEADD(MINUTE, n * 7, '20250101'), n, 1 + n % 300
FROM (SELECT TOP (500) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS n FROM sys.all_columns) AS t;
INSERT INTO dbo.T_Data (Data_Date, Data_Value, FK_Mode_ID) VALUES ('20241231 23:59:59', 1, 1);
SELECT @@ROWCOUNT;
"@ | Out-Null

$swap = Invoke-SqlFile 'sql\10-swap-tables.sql'
$stillSource = Get-SqlValue "SELECT CASE WHEN OBJECT_ID('dbo.T_Data_Old') IS NULL AND OBJECT_ID('dbo.T_Data_Staging') IS NOT NULL THEN 'unchanged' ELSE 'changed' END"
Write-Check 'swap refused while rows are missing' (($swap.ExitCode -ne 0) -and ($swap.Output -match 'Row counts differ') -and ($stillSource -eq 'unchanged'))

$delta = Invoke-Step 'sql\09-copy-delta.sql'
Write-Check 'delta copy' ($delta -match '\b(\d+) rows copied') "($($delta.Trim()))"
$delta2 = Invoke-Step 'sql\09-copy-delta.sql'
Write-Check 'second delta copy finds nothing' ($delta2 -match '\b0 rows copied')

Invoke-Step 'sql\10-swap-tables.sql' | Out-Null
$verify = Invoke-Step 'sql\11-verify.sql'
Write-Check 'verification' ($verify -match 'Checks passed')

$names = Get-SqlValue @"
SELECT STRING_AGG(name, ',') WITHIN GROUP (ORDER BY name)
FROM (SELECT name FROM sys.indexes WHERE object_id = OBJECT_ID('dbo.T_Data') AND name IS NOT NULL
      UNION ALL SELECT name FROM sys.foreign_keys WHERE parent_object_id = OBJECT_ID('dbo.T_Data')) AS n
"@
Write-Check 'original names given to the partitioned table' ($names -eq 'FK_T_Data_T_Mode,IX_T_Data_Data_Value,PK_T_Data') "($names)"

$scheme = Get-SqlValue "SELECT COUNT(*) FROM sys.partitions WHERE object_id = OBJECT_ID('dbo.T_Data') AND index_id = 1"
Write-Check 'clustered index spread over 52 partitions' ($scheme -eq '52') "($scheme)"

Invoke-Step 'sql\12-sample-queries.sql' | Out-Null

# The application has been checked: the original table can go.
Get-SqlValue 'DROP TABLE dbo.T_Data_Old; SELECT 1' | Out-Null

# --- Maintenance -----------------------------------------------------------------------------------
Invoke-Step 'maintenance\01-create-procedure-maintain-partition.sql' | Out-Null

# Rows between the existing ones in 2024: page splits fragment the partition of 2024.
Get-SqlValue @"
INSERT INTO dbo.T_Data (Data_Date, Data_Value, FK_Mode_ID)
SELECT DATEADD(SECOND, 30, Data_Date), Data_Value, FK_Mode_ID
FROM dbo.T_Data WHERE Data_Date >= '20240101' AND Data_Date < '20240401';
SELECT @@ROWCOUNT;
"@ | Out-Null

$partition2024 = Get-SqlValue "SELECT `$PARTITION.PF_T_Data('20240615')"
$before = [double] (Get-SqlValue "SELECT avg_fragmentation_in_percent FROM sys.dm_db_index_physical_stats(DB_ID(), OBJECT_ID('dbo.T_Data'), 1, $partition2024, 'LIMITED') WHERE index_level = 0")
$other = Get-SqlValue "SELECT CONVERT(VARCHAR(30), MAX(p.partition_id)) FROM sys.partitions p WHERE p.object_id = OBJECT_ID('dbo.T_Data') AND p.index_id = 1 AND p.partition_number = $partition2024 - 1"
$maintain = Get-SqlValue "EXEC dbo.usp_MaintainPartition @PartitionDate = '20240615', @MinPageCount = 10; SELECT 'done'"
$after = [double] (Get-SqlValue "SELECT avg_fragmentation_in_percent FROM sys.dm_db_index_physical_stats(DB_ID(), OBJECT_ID('dbo.T_Data'), 1, $partition2024, 'LIMITED') WHERE index_level = 0")
Write-Check 'partition 2024 fragmented, then rebuilt by usp_MaintainPartition' (($before -gt 20) -and ($after -lt 5)) ("({0:N1} % -> {1:N1} %)" -f $before, $after)
$otherAfter = Get-SqlValue "SELECT CONVERT(VARCHAR(30), MAX(p.partition_id)) FROM sys.partitions p WHERE p.object_id = OBJECT_ID('dbo.T_Data') AND p.index_id = 1 AND p.partition_number = $partition2024 - 1"
Write-Check 'other partitions left untouched' ($other -eq $otherAfter)

$statsDate = Get-SqlValue "SELECT CONVERT(VARCHAR(10), MAX(last_updated), 120) FROM sys.dm_db_incremental_stats_properties(OBJECT_ID('dbo.T_Data'), 1) WHERE partition_number = $partition2024"
Write-Check 'incremental statistics of the partition updated' ($statsDate -eq (Get-Date -Format 'yyyy-MM-dd')) "($statsDate)"

$dryRun = Get-SqlValue "EXEC dbo.usp_MaintainPartition @PartitionDate = '20240615', @MinPageCount = 0, @ReorganizeThreshold = 0, @RebuildThreshold = 100, @Execute = 0; SELECT 'done'"
Write-Check 'usp_MaintainPartition with @Execute = 0 runs' ($dryRun -ne $null)

if ($ToolsDatabase) {
    $integrity = Invoke-Step 'maintenance\02-integrity-checks.sql'
    $currentFileGroup = 'PARTITIONING_FG_' + (Get-Date).Year
    Write-Check 'daily check: current year and PRIMARY' (($integrity -match "DBCC CHECKFILEGROUP \(\[$currentFileGroup\]\)") -and ($integrity -match 'DBCC CHECKFILEGROUP \(\[PRIMARY\]\)'))
    # The output of the second job step starts at the second list of parameters.
    $weeklyPart = $integrity.Substring($integrity.LastIndexOf("@Databases = '"))
    Write-Check 'weekly check: past years, without the current year' (($weeklyPart -match 'CHECKFILEGROUP \(\[PARTITIONING_FG_2010\]\)') -and ($weeklyPart -notmatch "\[$currentFileGroup\]") -and ($weeklyPart -notmatch '\[PRIMARY\]'))

    Invoke-Step 'maintenance\03-index-maintenance.sql' | Out-Null

    # Same @Indexes filter as the job, with thresholds that select every index: dbo.T_Mode must
    # appear, dbo.T_Data must not.
    $forced = & sqlcmd.exe -S $ServerInstance -E -C -b -I -Q "EXECUTE [$ToolsDatabase].dbo.IndexOptimize @Databases = '$DatabaseName', @Indexes = 'ALL_INDEXES, -$DatabaseName.dbo.T_Data', @FragmentationLow = 'INDEX_REBUILD_OFFLINE', @FragmentationMedium = 'INDEX_REBUILD_OFFLINE', @FragmentationHigh = 'INDEX_REBUILD_OFFLINE', @MinNumberOfPages = 0, @Execute = 'N'" 2>&1 | Out-String
    Write-Check 'IndexOptimize leaves dbo.T_Data out' (($forced -match '\[T_Mode\]') -and ($forced -notmatch '\[T_Data\]'))
}

# --- Two more years, then archive of 2010 ------------------------------------------------------------
Set-Setting 'LastYear' '2062'
Invoke-Step 'sql\04-create-filegroups.sql' | Out-Null
Invoke-Step 'maintenance\04-add-years.sql' | Out-Null
$verify = Invoke-Step 'sql\11-verify.sql'
$partitions = Get-SqlValue "SELECT COUNT(*) FROM sys.partitions WHERE object_id = OBJECT_ID('dbo.T_Data') AND index_id = 1"
Write-Check 'years 2061 and 2062 added on their filegroups' (($partitions -eq '54') -and ($verify -match 'Checks passed')) "($partitions partitions)"

$rows2010 = [long] (Get-SqlValue "SELECT COUNT_BIG(*) FROM dbo.T_Data WHERE Data_Date < '20110101'")
$total = [long] (Get-SqlValue 'SELECT COUNT_BIG(*) FROM dbo.T_Data')
Invoke-Step 'maintenance\05-archive-year.sql' | Out-Null
$archived = [long] (Get-SqlValue 'SELECT COUNT_BIG(*) FROM dbo.T_Data_Archive')
$left = [long] (Get-SqlValue 'SELECT COUNT_BIG(*) FROM dbo.T_Data')
Write-Check 'year 2010 switched out to dbo.T_Data_Archive' (($archived -eq $rows2010) -and ($left -eq $total - $rows2010)) "($archived rows)"
$again = Invoke-SqlFile 'maintenance\05-archive-year.sql'
Write-Check 'archiving the same year twice is refused' (($again.ExitCode -ne 0) -and ($again.Output -match 'already in dbo.T_Data_Archive'))
Get-SqlValue "TRUNCATE TABLE dbo.T_Data_Archive WITH (PARTITIONS (2)); SELECT 1" | Out-Null
$purged = [long] (Get-SqlValue 'SELECT COUNT_BIG(*) FROM dbo.T_Data_Archive')
Write-Check 'archived year purged with TRUNCATE ... WITH (PARTITIONS)' ($purged -eq 0)

# --- End --------------------------------------------------------------------------------------------
if ($Cleanup) {
    & sqlcmd.exe -S $ServerInstance -E -C -b -Q "ALTER DATABASE [$DatabaseName] SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE [$DatabaseName];" | Out-Null
    Remove-Item $WorkFolder -Recurse -Force
}

if ($script:Failures -eq 0) { Write-Host 'ALL CHECKS PASSED'; exit 0 }
Write-Host "$script:Failures CHECK(S) FAILED"
exit 1
