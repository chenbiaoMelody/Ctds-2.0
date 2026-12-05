#Requires -Version 7.0
<#
.SYNOPSIS
  C-TDS step-load ramp driver (WBS-4.2.1 hifi §3; task card D2).

.DESCRIPTION
  Zero-dependency load generator: pwsh 7 + .NET HttpClient, per level C concurrent
  async loops for -DurationSeconds or until -MaxSamplesPerLevel samples (whichever
  comes first). Each measurement is preceded by -WarmupRequests discarded requests
  (JIT / connection pool warm-up). Metrics per level-repeat: samples, failed,
  errorRate, p50Ms, p95Ms, p99Ms, tps, durationSeconds. Percentiles use the
  nearest-rank method: sorted[ceil(p*n)-1].

  HONEST BOUNDARY (also written into the result JSON "boundary" block and the
  baseline report): client and server run on the same machine, the client is the
  pressure source, this is NOT a long steady-state run and NOT distributed.

  SAFETY: -Path is whitelisted to the two read endpoints; -BaseUrl host must be
  localhost / 127.0.0.1 (demo or production hosts are rejected with exit 2);
  HTTP redirects are disabled so the identity headers can never be carried to an
  off-whitelist host. The script does NOT judge the 500ms budget - it only
  produces numbers (hifi §3.5 / DB-145 lesson: no wall-clock assertion inside).

  EXIT CODES: 0 = all levels completed, no unstable level (not a pass/fail verdict)
              2 = parameter / whitelist violation
              3 = target unreachable (first probe or FIRST warmup request failed),
                  no samples collected, or ThreadJob module missing
              4 = result JSON write failure
              5 = JSON written but at least one level had errorRate > 5% (unstable)

.PARAMETER BaseUrl
  Target base URL, e.g. http://127.0.0.1:18084

.PARAMETER Path
  /api/v1/data-products (keyword leg, R6) or /api/v1/catalog/semantic-search (semantic leg)

.PARAMETER Query
  Raw query string, e.g. "keyword=基准检索关键词&pageNum=1&pageSize=10"

.PARAMETER Subject
  X-Ctds-Subject identity header (bench ADMITTED subject number)

.PARAMETER Roles
  X-Ctds-Roles header = ROLE NAME, not a permission code (default 'provider'; the
  bench subject acts as provider, which holds catalog.read). Passing a permission
  code such as 'catalog.read' resolves to an empty permission set -> 403 -> the run
  would look like "target unreachable".

.EXAMPLE
  pwsh -File scripts/benchmark/load-ramp.ps1 -BaseUrl http://127.0.0.1:18084 `
       -Path /api/v1/data-products -Query "keyword=基准检索关键词&pageNum=1&pageSize=10" `
       -Subject S20261205000999 -Roles provider
#>
[CmdletBinding()]
param(
    [string] $BaseUrl = 'http://127.0.0.1:18084',
    [string] $Path = '/api/v1/data-products',
    [string] $Query = 'keyword=基准检索关键词&pageNum=1&pageSize=10',
    [string] $Subject = 'S20261205000999',
    [string] $Roles = 'provider',
    [int[]] $Levels = @(1, 5, 10, 25, 50),
    [int] $DurationSeconds = 30,
    [int] $MaxSamplesPerLevel = 300,
    [int] $WarmupRequests = 20,
    [int] $Repeat = 3,
    [int] $TimeoutSeconds = 10,
    [string] $OutFile = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$AllowedPaths = @('/api/v1/data-products', '/api/v1/catalog/semantic-search')
$AllowedHosts = @('localhost', '127.0.0.1')

function Fail {
    param([int] $Code, [string] $Message)
    Write-Host "[FAIL] $Message"
    exit $Code
}

# ---------------------------------------------------------------------------
# 1. Parameter / whitelist guards (before any traffic)
# ---------------------------------------------------------------------------
if ($AllowedPaths -notcontains $Path) {
    Fail 2 "Path '$Path' rejected: allowed = $($AllowedPaths -join ', ')."
}
$baseUri = $null
if (-not [System.Uri]::TryCreate($BaseUrl, [System.UriKind]::Absolute, [ref] $baseUri)) {
    Fail 2 "BaseUrl '$BaseUrl' is not an absolute URI."
}
if ($AllowedHosts -notcontains $baseUri.Host) {
    Fail 2 "BaseUrl host '$($baseUri.Host)' rejected: only localhost / 127.0.0.1 (demo and production hosts are off limits)."
}
if ($Levels.Count -lt 1 -or @($Levels | Where-Object { $_ -lt 1 }).Count -gt 0) {
    Fail 2 'Levels must be a non-empty list of positive concurrency values.'
}
if ($Repeat -lt 1 -or $Repeat -gt 3) {
    Fail 2 'Repeat must be within 1..3 (DB-150 requires >=3 for the formal baseline; the tool cannot exceed 3).'
}
if ($DurationSeconds -lt 1 -or $MaxSamplesPerLevel -lt 1 -or $WarmupRequests -lt 0 -or $TimeoutSeconds -lt 1) {
    Fail 2 'DurationSeconds / MaxSamplesPerLevel / TimeoutSeconds must be positive; WarmupRequests must be >= 0.'
}
if ($Repeat -lt 3) {
    Write-Host "[warn] Repeat=$Repeat < 3 - this run is a smoke run, NOT a formal baseline sample set (DB-150)."
}
$targetUrl = $baseUri.ToString().TrimEnd('/') + $Path + '?' + $Query
$null = [System.Uri]::new($targetUrl)
if ($null -eq (Get-Command Start-ThreadJob -ErrorAction SilentlyContinue)) {
    Fail 3 'Start-ThreadJob is unavailable; run with PowerShell 7 (pwsh) which ships the ThreadJob module.'
}

$headers = [System.Collections.Generic.Dictionary[string, string]]::new()
$headers['X-Ctds-Subject'] = $Subject
$headers['X-Ctds-Roles'] = $Roles

function New-ProbeClient {
    $handler = [System.Net.Http.SocketsHttpHandler]::new()
    $handler.MaxConnectionsPerServer = 1024
    # Never follow redirects: identity headers must not travel to an off-whitelist host.
    $handler.AllowAutoRedirect = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($TimeoutSeconds)
    return $client
}

function Send-OneRequest {
    param([System.Net.Http.HttpClient] $Client)
    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $targetUrl)
    foreach ($key in $headers.Keys) {
        $null = $request.Headers.TryAddWithoutValidation($key, $headers[$key])
    }
    $status = 0
    $code = ''
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        $response = $Client.Send($request)
        $status = [int] $response.StatusCode
        $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $match = [regex]::Match($body, '"code"\s*:\s*"([^"]*)"')
        if ($match.Success) { $code = $match.Groups[1].Value }
        $response.Dispose()
    }
    catch {
        $status = 0
        $code = 'TRANSPORT'
    }
    finally {
        $request.Dispose()
        $watch.Stop()
    }
    return [pscustomobject]@{ statusCode = $status; bodyCode = $code; elapsedMs = $watch.Elapsed.TotalMilliseconds }
}

# ---------------------------------------------------------------------------
# 2. Reachability probe + warm-up (both are discarded from statistics)
# ---------------------------------------------------------------------------
$probe = Send-OneRequest -Client (New-ProbeClient)
if ($probe.statusCode -ne 200 -or $probe.bodyCode -ne '0') {
    Fail 3 "Target not ready: status=$($probe.statusCode) bodyCode='$($probe.bodyCode)' url=$targetUrl"
}
Write-Host "[ramp] target ok: $targetUrl (status=200 code=0, $([math]::Round($probe.elapsedMs, 2))ms)"

# ---------------------------------------------------------------------------
# 3. Worker (one async loop per concurrency slot)
# ---------------------------------------------------------------------------
$worker = {
    param([hashtable] $Context)
    $handler = [System.Net.Http.SocketsHttpHandler]::new()
    $handler.MaxConnectionsPerServer = [math]::Max(16, $Context.SampleCap)
    $handler.AllowAutoRedirect = $false
    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.Timeout = [TimeSpan]::FromSeconds($Context.TimeoutSeconds)

    $samples = [System.Collections.Generic.List[double]]::new()
    $failed = 0
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $deadline = $Context.DurationSeconds
    while ($samples.Count -lt $Context.SampleCap -and $watch.Elapsed.TotalSeconds -lt $deadline) {
        $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::Get, $Context.Url)
        foreach ($key in $Context.Headers.Keys) {
            $null = $request.Headers.TryAddWithoutValidation($key, $Context.Headers[$key])
        }
        $status = 0
        $code = ''
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        try {
            $response = $client.Send($request)
            $status = [int] $response.StatusCode
            $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $match = [regex]::Match($body, '"code"\s*:\s*"([^"]*)"')
            if ($match.Success) { $code = $match.Groups[1].Value }
            $response.Dispose()
        }
        catch {
            $status = 0
            $code = 'TRANSPORT'
        }
        finally {
            $request.Dispose()
            $stopwatch.Stop()
        }
        $samples.Add($stopwatch.Elapsed.TotalMilliseconds)
        if ($status -ne 200 -or $code -ne '0') { $failed++ }
    }
    $client.Dispose()
    $watch.Stop()
    return @{
        samples = $samples.ToArray()
        failed  = $failed
        elapsed = $watch.Elapsed.TotalSeconds
    }
}

function Get-Percentile {
    param([double[]] $Sorted, [double] $Percentile)
    if ($Sorted.Count -eq 0) { return 0.0 }
    $rank = [int] [math]::Ceiling($Percentile * $Sorted.Count) - 1
    if ($rank -lt 0) { $rank = 0 }
    if ($rank -ge $Sorted.Count) { $rank = $Sorted.Count - 1 }
    return [math]::Round($Sorted[$rank], 2)
}

function Get-Median {
    param([double[]] $Values)
    if ($Values.Count -eq 0) { return 0.0 }
    $sorted = @($Values | Sort-Object)
    $middle = [int] [math]::Floor($sorted.Count / 2)
    if ($sorted.Count % 2 -eq 1) { return [math]::Round([double] $sorted[$middle], 2) }
    return [math]::Round((([double] $sorted[$middle - 1]) + ([double] $sorted[$middle])) / 2.0, 2)
}

# ---------------------------------------------------------------------------
# 4. Ramp execution
# ---------------------------------------------------------------------------
$levelResults = [System.Collections.Generic.List[object]]::new()
$summary = [System.Collections.Generic.List[object]]::new()
$hasUnstableLevel = $false

foreach ($concurrency in $Levels) {
    $perWorkerCap = [int] [math]::Ceiling($MaxSamplesPerLevel / $concurrency)
    $repeatP95 = [System.Collections.Generic.List[double]]::new()
    $repeatTps = [System.Collections.Generic.List[double]]::new()
    $repeatErrorRate = [System.Collections.Generic.List[double]]::new()

    for ($repeatIndex = 1; $repeatIndex -le $Repeat; $repeatIndex++) {
        if ($WarmupRequests -gt 0) {
            $warmClient = New-ProbeClient
            $warmFailed = 0
            for ($w = 1; $w -le $WarmupRequests; $w++) {
                $warm = Send-OneRequest -Client $warmClient
                if ($warm.statusCode -ne 200 -or $warm.bodyCode -ne '0') {
                    $warmFailed++
                    if ($w -eq 1) {
                        $warmClient.Dispose()
                        Fail 3 "First warm-up request failed at concurrency=$concurrency repeat=$repeatIndex (status=$($warm.statusCode) bodyCode='$($warm.bodyCode)')."
                    }
                }
            }
            $warmClient.Dispose()
            if ($warmFailed -gt 0) {
                Write-Host "[warn] $warmFailed of $WarmupRequests warm-up requests failed at concurrency=$concurrency repeat=$repeatIndex (discarded samples; first request succeeded)."
            }
        }

        $context = @{
            Url             = $targetUrl
            Headers         = $headers
            TimeoutSeconds  = $TimeoutSeconds
            DurationSeconds = $DurationSeconds
            SampleCap       = $perWorkerCap
        }
        $jobs = 1..$concurrency | ForEach-Object {
            Start-ThreadJob -ScriptBlock $worker -ArgumentList $context
        }
        $null = $jobs | Wait-Job
        $workerResults = $jobs | Receive-Job
        $jobs | Remove-Job

        $allSamples = [System.Collections.Generic.List[double]]::new()
        $failed = 0
        $elapsed = 0.0
        foreach ($workerResult in $workerResults) {
            foreach ($sample in $workerResult.samples) { $allSamples.Add([double] $sample) }
            $failed += [int] $workerResult.failed
            if ([double] $workerResult.elapsed -gt $elapsed) { $elapsed = [double] $workerResult.elapsed }
        }
        if ($allSamples.Count -eq 0) {
            Fail 3 "No samples collected at concurrency=$concurrency repeat=$repeatIndex."
        }

        $sorted = [double[]] ($allSamples | Sort-Object)
        $samples = $allSamples.Count
        $errorRate = [math]::Round($failed / $samples, 4)
        $tps = if ($elapsed -gt 0) { [math]::Round($samples / $elapsed, 2) } else { 0.0 }
        $p50 = Get-Percentile -Sorted $sorted -Percentile 0.50
        $p95 = Get-Percentile -Sorted $sorted -Percentile 0.95
        $p99 = Get-Percentile -Sorted $sorted -Percentile 0.99
        $unstable = $errorRate -gt 0.05
        if ($unstable) { $hasUnstableLevel = $true }

        $levelResults.Add([ordered]@{
            concurrency     = $concurrency
            repeatIndex     = $repeatIndex
            samples         = $samples
            failed          = $failed
            errorRate       = $errorRate
            p50Ms           = $p50
            p95Ms           = $p95
            p99Ms           = $p99
            tps             = $tps
            durationSeconds = [math]::Round($elapsed, 2)
            unstable        = $unstable
        })
        $repeatP95.Add($p95)
        $repeatTps.Add($tps)
        $repeatErrorRate.Add($errorRate)

        $flag = if ($unstable) { ' UNSTABLE(errorRate>5%)' } else { '' }
        Write-Host ("[ramp] c={0,-3} r={1} samples={2,-5} failed={3,-4} err={4:P2} p50={5,8}ms p95={6,8}ms p99={7,8}ms tps={8,8}{9}" -f `
                $concurrency, $repeatIndex, $samples, $failed, $errorRate, $p50, $p95, $p99, $tps, $flag)
    }

    $summary.Add([ordered]@{
        concurrency  = $concurrency
        p95MedianMs  = Get-Median -Values ([double[]] $repeatP95.ToArray())
        p95WorstMs   = [math]::Round(($repeatP95 | Measure-Object -Maximum).Maximum, 2)
        tpsMedian    = Get-Median -Values ([double[]] $repeatTps.ToArray())
        errorRateMax = [math]::Round(($repeatErrorRate | Measure-Object -Maximum).Maximum, 4)
    })
    $last = $summary[$summary.Count - 1]
    Write-Host ("[ramp] level c={0} => p95 median={1}ms worst={2}ms tps median={3} errorRate max={4:P2}" -f `
            $concurrency, $last.p95MedianMs, $last.p95WorstMs, $last.tpsMedian, $last.errorRateMax)
}

# ---------------------------------------------------------------------------
# 5. Result JSON (stable schema, hifi §3.3)
# ---------------------------------------------------------------------------
$document = [ordered]@{
    card        = 'WBS-4.2.1'
    generatedAt = (Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz')
    target      = [ordered]@{
        baseUrl = $BaseUrl
        path    = $Path
        query   = $Query
        subject = $Subject
        roles   = $Roles
    }
    params      = [ordered]@{
        levels              = $Levels
        durationSeconds     = $DurationSeconds
        maxSamplesPerLevel  = $MaxSamplesPerLevel
        warmupRequests      = $WarmupRequests
        repeat              = $Repeat
        timeoutSeconds      = $TimeoutSeconds
        percentileMethod    = 'nearest-rank sorted[ceil(p*n)-1]'
        warmupScope         = 'per repeat (discarded)'
    }
    boundary    = [ordered]@{
        pressureSource = 'same-host-multithread-httpclient'
        steadyState    = $false
        longRun        = $false
        distributed    = $false
        note           = 'client and service on the same machine; not a long steady-state run; client-side capability bounds the achievable concurrency'
    }
    levels      = $levelResults
    summary     = $summary
}

if ([string]::IsNullOrWhiteSpace($OutFile)) {
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $repoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
    $OutFile = Join-Path $repoRoot "build-output/w421-bench/ramp-$stamp.json"
}
try {
    $dir = Split-Path -Parent $OutFile
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { $null = New-Item -ItemType Directory -Force -Path $dir }
    [System.IO.File]::WriteAllText($OutFile, ($document | ConvertTo-Json -Depth 8), [System.Text.UTF8Encoding]::new($false))
    Write-Host "[ramp] result json => $OutFile"
}
catch {
    Fail 4 "[ramp] result json write failed: $($_.Exception.Message)"
}
if ($hasUnstableLevel) {
    Write-Host '[ramp] exit 5: at least one level is unstable (errorRate > 5%). Results are written, but this run must NOT be used for capacity or acceptance judgement.'
    exit 5
}
exit 0
