#Requires -Version 7.0
<#
.SYNOPSIS
  C-TDS benchmark dataset executor (WBS-4.2.1 hifi §2 / §4; task card D1).

.DESCRIPTION
  Three sub-commands against a DEDICATED bench schema only:
    seed     - run scripts/benchmark/catalog-seed.sql (10k datasets + 10k products)
    verify   - four dataset assertions (rows / products / keyword hit / category spread; A4 carries two conditions: 24 category rows AND spread <= 1)
    cleanup  - guard first ("non-benchmark rows in segment must be zero"), then delete
               within benchmark marker domain only, then verify zero remaining

  HARD SAFETY RULES (task card closing condition 8):
    * -DbName must match ^ctds_bench_[a-z0-9_]+$ ; anything else exits 2 WITHOUT
      opening any connection (ctds_catalog / ctds_subject are unreachable by design).
    * Password comes from env var CTDS_BENCH_DB_PASSWORD only (never command line),
      missing/blank exits 2 before any connection (charter red line 7).
    * cleanup exits 3 and performs ZERO deletes when the guard count is > 0 (DB-40).

  EXECUTION CHANNEL (honest note, documented in the manual):
    The host has no mysql client, so SQL is piped into the mysql client that ships
    inside the running MySQL container (`docker exec -i ... mysql`). -DbHost/-DbPort
    are therefore the IN-CONTAINER endpoint (default 127.0.0.1:3306, which is the
    container's own server). -DbContainer defaults to env CTDS_BENCH_DB_CONTAINER
    or 'sc-mysql'. The password is passed as `-e MYSQL_PWD` with no value, i.e.
    inherited from the docker CLI environment, so it never appears in argv.

  EXIT CODES:
    0 = success
    1 = seed/verify assertion failure, or cleanup delete batch failure (whole batch rolled back)
    2 = parameter / whitelist / password-channel violation
    3 = abort: guard tripped (cleanup) or channel unavailable
    4 = post-cleanup verification not zero, or result file write failure

.PARAMETER Command
  seed | verify | cleanup

.EXAMPLE
  $env:CTDS_BENCH_DB_PASSWORD = (docker exec sc-mysql printenv MYSQL_ROOT_PASSWORD)
  pwsh -File scripts/benchmark/bench-db.ps1 -Command seed
  pwsh -File scripts/benchmark/bench-db.ps1 -Command verify
  pwsh -File scripts/benchmark/bench-db.ps1 -Command cleanup
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('seed', 'verify', 'cleanup')]
    [string] $Command,

    [string] $DbHost = '127.0.0.1',
    [int] $DbPort = 3306,
    [string] $DbName = 'ctds_bench_catalog',
    [string] $DbUser = 'root',
    [string] $DbContainer = '',
    [int] $SpaceBase = 990001,
    [int] $RowTotal = 10000,
    [int] $PerSpace = 2500,
    [string] $OutFile = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)
# Native stdout (mysql client inside the container) is UTF-8; decode it as UTF-8 so
# guard samples with Chinese names stay readable in evidence logs.
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$ScriptDir = $PSScriptRoot
$SeedSql = Join-Path $ScriptDir 'catalog-seed.sql'
$CleanupSql = Join-Path $ScriptDir 'catalog-cleanup.sql'
$SpaceEnd = $SpaceBase + 3

function Fail {
    param([int] $Code, [string] $Message)
    Write-Host "[FAIL] $Message"
    exit $Code
}

# ---------------------------------------------------------------------------
# 1. Parameter guards (no connection is opened before these all pass)
# ---------------------------------------------------------------------------
if ($DbName -notmatch '^ctds_bench_[a-z0-9_]+$') {
    Fail 2 "DbName '$DbName' rejected: only ctds_bench_* schemas are allowed (demo/production schemas are off limits)."
}
$AllowedDbHosts = @('localhost', '127.0.0.1')
if ($AllowedDbHosts -notcontains $DbHost) {
    Fail 2 "DbHost '$DbHost' rejected: only localhost / 127.0.0.1 (the MySQL client runs inside the container; any other host would ship the password elsewhere)."
}
$BenchPassword = $env:CTDS_BENCH_DB_PASSWORD
if ([string]::IsNullOrEmpty($BenchPassword)) {
    Fail 2 'CTDS_BENCH_DB_PASSWORD is not set (password channel = environment variable only).'
}
if ($RowTotal -lt 1 -or $PerSpace -lt 1 -or $SpaceBase -lt 1) {
    Fail 2 'RowTotal / PerSpace / SpaceBase must be positive integers.'
}
if ([string]::IsNullOrWhiteSpace($DbContainer)) {
    $DbContainer = if ([string]::IsNullOrWhiteSpace($env:CTDS_BENCH_DB_CONTAINER)) { 'sc-mysql' } else { $env:CTDS_BENCH_DB_CONTAINER }
}
if ($DbContainer -notmatch '^[A-Za-z0-9][A-Za-z0-9_.-]{0,62}$') {
    Fail 2 "DbContainer '$DbContainer' rejected: expected a docker container name."
}
if ($null -eq (Get-Command docker -ErrorAction SilentlyContinue)) {
    Fail 3 'docker CLI not found; the bench executor uses the MySQL client inside the database container.'
}
$env:MYSQL_PWD = $BenchPassword
$running = (& docker inspect -f '{{.State.Running}}' $DbContainer 2>&1 | Out-String).Trim()
if ($running -ne 'true') {
    Fail 3 "MySQL container '$DbContainer' is not running (docker inspect => '$running')."
}

# ---------------------------------------------------------------------------
# 2. SQL helpers (single source of truth = the two .sql files)
# ---------------------------------------------------------------------------
function Split-SqlStatements {
    param([string] $SqlText)
    $stripped = [regex]::Replace($SqlText, '(?m)^\s*--.*$', '')
    return @($stripped -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}

function Read-SqlFile {
    param([string] $Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        Fail 3 "SQL asset not found: $Path"
    }
    $text = (Get-Content -LiteralPath $Path -Raw -Encoding utf8).Replace('@SPACE_BASE@', "$SpaceBase").Replace('@ROW_TOTAL@', "$RowTotal").Replace('@PER_SPACE@', "$PerSpace")
    return (Split-SqlStatements -SqlText $text)
}

function Invoke-MysqlBatch {
    param([string] $SqlText, [string] $Label)
    $arguments = @('exec', '-i', '-e', 'MYSQL_PWD', $DbContainer,
        'mysql', '-h', $DbHost, '-P', "$DbPort", '-u', $DbUser,
        '-N', '-B', '--default-character-set=utf8mb4', $DbName)
    $output = $SqlText | & docker @arguments 2>&1 | Out-String
    $code = $LASTEXITCODE
    if ($code -ne 0) {
        Write-Host $output
        Fail 1 "[$Label] mysql exited with $code."
    }
    return @($output -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
}

# ---------------------------------------------------------------------------
# 3. Sub-commands
# ---------------------------------------------------------------------------
function Invoke-Seed {
    if (-not (Test-Path -LiteralPath $SeedSql)) {
        Fail 3 "Seeding asset not found: $SeedSql"
    }
    $statements = Read-SqlFile -Path $SeedSql
    Write-Host "[seed] db=$DbName space=$SpaceBase..$SpaceEnd rows=$RowTotal perSpace=$PerSpace statements=$($statements.Count)"
    $batch = ($statements -join ";`n") + ';'
    $null = Invoke-MysqlBatch -SqlText $batch -Label 'seed'
    Write-Host '[seed] dataset statements executed (one session, SESSION cte_max_recursion_depth preserved).'
    exit 0
}

function Get-CategorySpreadMaxDeviation {
    param([string[]] $Rows)
    $expected = [double]$RowTotal / 24.0
    $maxDeviation = 0.0
    foreach ($row in $Rows) {
        $parts = $row -split "`t"
        if ($parts.Count -lt 2) { continue }
        $count = 0
        if (-not [int]::TryParse($parts[1], [ref] $count)) { continue }
        $deviation = [math]::Abs($count - $expected)
        if ($deviation -gt $maxDeviation) { $maxDeviation = $deviation }
    }
    return [math]::Round($maxDeviation, 2)
}

function Invoke-Verify {
    $segment = "d.space_id BETWEEN $SpaceBase AND $SpaceEnd"
    $expectedKeywordHit = [int][math]::Floor($RowTotal / 5)
    $sql = @(
        "SELECT COUNT(*) FROM dataset WHERE space_id BETWEEN $SpaceBase AND $SpaceEnd;",
        "SELECT COUNT(*) FROM data_product p JOIN dataset d ON p.dataset_id = d.id WHERE $segment;",
        "SELECT COUNT(*) FROM data_product p JOIN dataset d ON p.dataset_id = d.id WHERE $segment AND p.intro LIKE '%基准检索关键词%';",
        "SELECT p.category_code, COUNT(*) FROM data_product p JOIN dataset d ON p.dataset_id = d.id WHERE $segment GROUP BY p.category_code;"
    ) -join "`n"
    $lines = Invoke-MysqlBatch -SqlText $sql -Label 'verify'
    if ($lines.Count -lt 3) {
        Fail 1 "[verify] unexpected output ($($lines.Count) lines)."
    }
    $datasets = [int]$lines[0]
    $products = [int]$lines[1]
    $keywordHit = [int]$lines[2]
    $categoryRows = @()
    if ($lines.Count -gt 3) { $categoryRows = $lines[3..($lines.Count - 1)] }
    $categoryCount = $categoryRows.Count
    $maxDeviation = Get-CategorySpreadMaxDeviation -Rows $categoryRows
    # A4 must fail on an empty/partial category result: a blank result would otherwise
    # yield deviation 0.0 and pass vacuously (hifi V1.1 §2.3).
    $categorySpreadOk = ($categoryCount -eq 24 -and $maxDeviation -le 1)

    $assertions = @(
        [pscustomobject]@{ Id = 'A1'; Name = 'datasets in segment'; Expected = $RowTotal; Actual = $datasets; Pass = ($datasets -eq $RowTotal) },
        [pscustomobject]@{ Id = 'A2'; Name = 'products in segment'; Expected = $RowTotal; Actual = $products; Pass = ($products -eq $RowTotal) },
        [pscustomobject]@{ Id = 'A3'; Name = 'keyword hits'; Expected = $expectedKeywordHit; Actual = $keywordHit; Pass = ($keywordHit -eq $expectedKeywordHit) },
        [pscustomobject]@{ Id = 'A4'; Name = 'category rows=24 and spread max deviation (<=1)'; Expected = '24 rows / <=1'; Actual = "$categoryCount rows / $maxDeviation"; Pass = $categorySpreadOk }
    )

    Write-Host "[verify] db=$DbName space=$SpaceBase..$SpaceEnd"
    foreach ($a in $assertions) {
        $verdict = if ($a.Pass) { 'PASS' } else { 'FAIL' }
        Write-Host ("  {0} {1,-38} expected={2} actual={3} [{4}]" -f $a.Id, $a.Name, $a.Expected, $a.Actual, $verdict)
    }
    $failedAssertions = @($assertions | Where-Object { -not $_.Pass })
    $allPass = $failedAssertions.Count -eq 0
    Write-Host ("[verify] verdict=" + $(if ($allPass) { 'PASS' } else { 'FAIL' }))

    if ([string]::IsNullOrWhiteSpace($OutFile)) {
        $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
        $repoRoot = [System.IO.Path]::GetFullPath((Join-Path $ScriptDir '..\..'))
        $OutFile = Join-Path $repoRoot "build-output/w421-bench/verify-$stamp.json"
    }
    $json = [ordered]@{
        card = 'WBS-4.2.1'
        command = 'verify'
        generatedAt = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
        target = [ordered]@{ dbName = $DbName; spaceBase = $SpaceBase; spaceEnd = $SpaceEnd }
        expected = [ordered]@{ datasets = $RowTotal; products = $RowTotal; keywordHit = $expectedKeywordHit; categoryCount = 24; categorySpreadMaxDeviation = 1 }
        datasets = $datasets
        products = $products
        keywordHit = $keywordHit
        categoryCount = $categoryCount
        categorySpreadMaxDeviation = $maxDeviation
        verdict = $(if ($allPass) { 'PASS' } else { 'FAIL' })
        assertions = $assertions
    }
    try {
        $dir = Split-Path -Parent $OutFile
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Force -Path $dir }
        [System.IO.File]::WriteAllText($OutFile, ($json | ConvertTo-Json -Depth 6), [System.Text.UTF8Encoding]::new($false))
        Write-Host "[verify] result json => $OutFile"
    }
    catch {
        Fail 4 "[verify] result json write failed: $($_.Exception.Message)"
    }
    exit $(if ($allPass) { 0 } else { 1 })
}

function Invoke-Cleanup {
    $statements = Read-SqlFile -Path $CleanupSql
    $firstDelete = -1
    for ($i = 0; $i -lt $statements.Count; $i++) {
        if ($statements[$i] -match '^(?i)DELETE\b') { $firstDelete = $i; break }
    }
    if ($firstDelete -le 0) {
        Fail 3 '[cleanup] cleanup SQL layout unexpected: guard block or delete block not found.'
    }
    # The delete block starts at START TRANSACTION when present, so the whole batch
    # (BEGIN ... COMMIT) travels in one mysql session and rolls back as a unit.
    $deleteStart = $firstDelete
    if ($statements[$firstDelete - 1] -match '(?i)^START\s+TRANSACTION$') { $deleteStart = $firstDelete - 1 }
    if ($deleteStart -le 0) {
        Fail 3 '[cleanup] cleanup SQL layout unexpected: guard block or delete block not found.'
    }
    $guardBlock = $statements[0..($deleteStart - 1)]
    $deleteBlock = $statements[$deleteStart..($statements.Count - 1)]

    # 1) Guard + pre-delete counts: nothing is deleted until the guard passes.
    $pre = Invoke-MysqlBatch -SqlText (($guardBlock -join ";`n") + ';') -Label 'cleanup-guard'
    if ($pre.Count -lt 5) {
        Fail 3 "[cleanup] guard output unexpected ($($pre.Count) lines); aborting without any delete."
    }
    $nonBenchDatasets = [int]$pre[0]
    $nonBenchProducts = [int]$pre[1]
    $orphanProducts = [int]$pre[2]
    $datasetsBefore = [int]$pre[3]
    $productsBefore = [int]$pre[4]

    Write-Host "[cleanup] db=$DbName space=$SpaceBase..$SpaceEnd"
    Write-Host "[cleanup] guard: non_benchmark_datasets=$nonBenchDatasets non_benchmark_products=$nonBenchProducts orphan_products=$orphanProducts (all must be 0)"
    if ($nonBenchDatasets -gt 0 -or $nonBenchProducts -gt 0 -or $orphanProducts -gt 0) {
        Write-Host '[cleanup] GUARD TRIPPED - segment holds non-benchmark or orphan rows. ZERO deletes performed.'
        $detailSql = @(
            "SELECT data_no, name FROM dataset WHERE space_id BETWEEN $SpaceBase AND $SpaceEnd AND (data_no NOT LIKE 'DSBENCH%' OR name NOT LIKE '基准资源-%') LIMIT 5;",
            "SELECT p.product_name FROM data_product p JOIN dataset d ON p.dataset_id = d.id WHERE d.space_id BETWEEN $SpaceBase AND $SpaceEnd AND p.product_name NOT LIKE '基准产品-%' LIMIT 5;",
            "SELECT COALESCE(p.product_name, '<null>'), COALESCE(p.dataset_id, '<null>') FROM data_product p LEFT JOIN dataset d ON p.dataset_id = d.id WHERE p.dataset_id IS NULL OR p.product_name IS NULL OR d.id IS NULL LIMIT 5;"
        ) -join "`n"
        $detail = Invoke-MysqlBatch -SqlText $detailSql -Label 'cleanup-guard-detail'
        foreach ($row in $detail) { Write-Host "  sample: $row" }
        exit 3
    }

    Write-Host "[cleanup] will delete: datasets=$datasetsBefore products=$productsBefore (benchmark marker domain only, single transaction)"
    $post = Invoke-MysqlBatch -SqlText (($deleteBlock -join ";`n") + ';') -Label 'cleanup-delete'
    if ($post.Count -lt 3) {
        Fail 4 "[cleanup] post-verify output unexpected ($($post.Count) lines); cleanup not confirmed."
    }
    $remainingDatasets = [int]$post[$post.Count - 3]
    $remainingProducts = [int]$post[$post.Count - 2]
    $remainingOrphans = [int]$post[$post.Count - 1]
    Write-Host "[cleanup] remaining: datasets=$remainingDatasets products=$remainingProducts orphan=$remainingOrphans (all must be 0)"
    if ($remainingDatasets -ne 0 -or $remainingProducts -ne 0 -or $remainingOrphans -ne 0) {
        Fail 4 '[cleanup] cleanup incomplete - do not sign off.'
    }
    Write-Host '[cleanup] OK: guard passed, marker-domain delete done, segment empty.'
    exit 0
}

switch ($Command) {
    'seed' { Invoke-Seed }
    'verify' { Invoke-Verify }
    'cleanup' { Invoke-Cleanup }
}
