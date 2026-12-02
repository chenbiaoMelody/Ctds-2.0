# C-TDS core-chain end-to-end orchestration (WBS-4.1.1).
# Contract: docs/designs/WBS-4.1.1-hifi.md V1.0 (coding contract).
# Task card: docs/tasks/WBS-4.1.1-*.md (2026-11-30, core chain E2E orchestration).
#
# ASCII-only source, PowerShell 5.1 / 7 compatible, no third-party dependencies.
# The script only calls existing endpoints: zero business behaviour is added here.
#
# Usage (repo root):
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\e2e\core-chain-e2e.ps1 -Stage precheck
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\e2e\core-chain-e2e.ps1 -Stage all
#
# Exit codes: 0 = all PASS, 1 = FAIL, 2 = precheck not satisfied, 3 = parameter error.

param(
    [string]$RunId = "",
    # Stage values are validated at runtime (Initialize-Run) so a bad value exits 3 per C8.
    # ValidateSet would abort during parameter binding with exit code 1 (review finding P2-3).
    # Accepted: all, precheck, s1, s2, s3, s4, s5, s6, s7, s8, g1.
    [string]$Stage = "all",
    [string]$BaseUrlFile = "",
    [switch]$KeepGoing,
    [switch]$AllowNonLocal,
    [string]$ReportDir = ""
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2.0
Add-Type -AssemblyName System.Net.Http | Out-Null

# ---------------------------------------------------------------- run context

$script:RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$script:RunId = $RunId
$script:Stage = $Stage
$script:BaseUrlFile = $BaseUrlFile
$script:ReportDir = $ReportDir
$script:ContinueOnFail = [bool]$KeepGoing
$script:AllowNonLocal = [bool]$AllowNonLocal
$script:Aborted = $false
$script:Failed = $false
$script:PrecheckFailed = $false
$script:StartedAt = (Get-Date)
$script:Stages = New-Object System.Collections.Generic.List[object]
$script:CurrentStage = $null
$script:Calls = New-Object System.Collections.Generic.List[object]

# Default port map (hifi 1.3; kms 8081 is required by DID issuance and is listed
# here as the eleventh service - return E-5 of hifi section 7 records the erratum).
$script:BaseUrls = @{
    subject  = "http://127.0.0.1:8080"
    kms      = "http://127.0.0.1:8081"
    did      = "http://127.0.0.1:8082"
    space    = "http://127.0.0.1:8083"
    catalog  = "http://127.0.0.1:8084"
    contract = "http://127.0.0.1:8085"
    gateway  = "http://127.0.0.1:8086"
    delivery = "http://127.0.0.1:8087"
    connector = "http://127.0.0.1:8088"
    metering = "http://127.0.0.1:8089"
    evidence = "http://127.0.0.1:8090"
}

$script:HttpClient = New-Object System.Net.Http.HttpClient
$script:HttpClient.Timeout = [TimeSpan]::FromSeconds(15)

# 1x1 transparent PNG (mock certification channel needs a file name containing A1).
$script:PngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="

# Outbound product status uses the Chinese display name (catalog Q8-A track). The source
# file is ASCII-only, so the expected value is built from code points: U+5DF2 U+4E0A U+67B6.
$script:StatusListed = ([string][char]0x5DF2) + ([string][char]0x4E0A) + ([string][char]0x67B6)
# Product status DRAFT display name, code points U+672A U+4E0A U+67B6.
$script:StatusDraft = ([string][char]0x672A) + ([string][char]0x4E0A) + ([string][char]0x67B6)

# Business identifiers collected along the chain (report section 3).
$script:Ctx = @{
    subjectP = ""; subjectR = ""; usccP = ""; usccR = ""
    didP = ""; didR = ""; connectorNo = ""; spaceId = ""
    datasetId = ""; productId = ""; templateNo = ""; contractNo = ""
    orderNo = ""; deliveryNo = ""; billNo = ""; evidenceNo = ""
}

# ---------------------------------------------------------------- helpers

function Get-Field {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $prop = $Object.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $null }
    return $prop.Value
}

function Get-Text {
    param($Value)
    if ($null -eq $Value) { return "" }
    return [string]$Value
}

# Cast guard for numeric ids coming from state.json or a response body. A direct [long] cast
# throws on an empty/non-numeric value, which would kill the run before any report is written
# (review finding P2-2). Callers record a readable FAIL instead.
function ConvertTo-LongOrZero {
    param([string]$Value)
    $parsed = 0L
    if ([long]::TryParse($Value, [ref]$parsed)) { return $parsed }
    return 0L
}

function Test-PortOpen {
    param([string]$HostName, [int]$Port, [int]$TimeoutMs)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $pending = $client.BeginConnect($HostName, $Port, $null, $null)
        $ready = $pending.AsyncWaitHandle.WaitOne($TimeoutMs, $false)
        if (-not $ready) { return $false }
        $client.EndConnect($pending)
        return $client.Connected
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-ServicePort {
    param([string]$Service)
    $uri = [System.Uri]$script:BaseUrls[$Service]
    return $uri.Port
}

function Get-ServiceHost {
    param([string]$Service)
    $uri = [System.Uri]$script:BaseUrls[$Service]
    return $uri.Host
}

function Invoke-Call {
    param(
        [string]$StepId,
        [string]$Method,
        [string]$Service,
        [string]$Path,
        [string]$Subject = "",
        [string]$Roles = "",
        [object]$Body = $null,
        [System.Net.Http.HttpContent]$Content = $null,
        [string]$IdempotencyKey = "",
        [string]$ContractNoHeader = "",
        [string]$PurposeHeader = "",
        [switch]$Binary
    )
    $base = $script:BaseUrls[$Service]
    if ([string]::IsNullOrWhiteSpace($base)) { throw ("unknown service: " + $Service) }
    $uri = $base.TrimEnd("/") + $Path
    $request = [System.Net.Http.HttpRequestMessage]::new([System.Net.Http.HttpMethod]::new($Method), $uri)
    if ($Subject -ne "") { [void]$request.Headers.TryAddWithoutValidation("X-Ctds-Subject", $Subject) }
    if ($Roles -ne "") { [void]$request.Headers.TryAddWithoutValidation("X-Ctds-Roles", $Roles) }
    if ($IdempotencyKey -ne "") { [void]$request.Headers.TryAddWithoutValidation("X-Idempotency-Key", $IdempotencyKey) }
    if ($ContractNoHeader -ne "") { [void]$request.Headers.TryAddWithoutValidation("X-Ctds-Contract-No", $ContractNoHeader) }
    if ($PurposeHeader -ne "") { [void]$request.Headers.TryAddWithoutValidation("X-Ctds-Purpose", $PurposeHeader) }
    if ($null -ne $Content) {
        $request.Content = $Content
    } elseif ($null -ne $Body) {
        $json = $Body | ConvertTo-Json -Depth 12 -Compress
        $request.Content = [System.Net.Http.StringContent]::new($json, [System.Text.Encoding]::UTF8, "application/json")
    }

    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $status = 0
    $text = ""
    $bytes = [byte[]]@()
    $responseHeaders = @{}
    $transportError = ""
    try {
        $response = $script:HttpClient.SendAsync($request).GetAwaiter().GetResult()
        $status = [int]$response.StatusCode
        foreach ($header in $response.Headers) { $responseHeaders[$header.Key] = ($header.Value -join ",") }
        foreach ($header in $response.Content.Headers) { $responseHeaders[$header.Key] = ($header.Value -join ",") }
        if ($Binary) {
            $bytes = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        } else {
            $text = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        }
    } catch {
        $transportError = $_.Exception.Message
        $status = 0
    }
    $watch.Stop()

    $json = $null
    $code = ""
    if ($text -ne "") {
        try {
            $json = $text | ConvertFrom-Json
        } catch {
            $json = $null
        }
        $codeValue = Get-Field $json "code"
        if ($null -ne $codeValue) { $code = [string]$codeValue }
    }

    $script:Calls.Add([pscustomobject]@{
        ts        = (Get-Date).ToString("o")
        stepId    = $StepId
        method    = $Method
        path      = $Path
        status    = $status
        errorCode = $code
        elapsedMs = [int]$watch.ElapsedMilliseconds
    })

    return [pscustomobject]@{
        Status        = $status
        Text          = $text
        Json          = $json
        Data          = (Get-Field $json "data")
        Code          = $code
        ErrorCode     = $code
        Message       = (Get-Text (Get-Field $json "message"))
        Headers       = $responseHeaders
        Bytes         = $bytes
        TransportError = $transportError
        ElapsedMs     = [int]$watch.ElapsedMilliseconds
    }
}

function Test-HttpOk {
    param($Result)
    return ($Result.Status -ge 200 -and $Result.Status -lt 300)
}

function Begin-Stage {
    param([string]$Id, [string]$Name)
    $stage = [pscustomobject]@{
        id    = $Id
        name  = $Name
        ok    = $true
        steps = (New-Object System.Collections.Generic.List[object])
    }
    $script:Stages.Add($stage)
    $script:CurrentStage = $stage
    Write-Host ("==== {0} {1}" -f $Id, $Name)
}

function Record-Step {
    param(
        [string]$Id,
        [string]$Name,
        [string]$Expected,
        [string]$Actual,
        [bool]$Ok,
        [string]$ErrorCode = "",
        [string]$Note = ""
    )
    $step = [pscustomobject]@{
        id        = $Id
        name      = $Name
        ok        = [bool]$Ok
        skipped   = $false
        registered = $false
        expected  = $Expected
        actual    = $Actual
        errorCode = $ErrorCode
        note      = $Note
    }
    if ($null -ne $script:CurrentStage) { $script:CurrentStage.steps.Add($step) }
    if (-not $Ok) {
        if ($null -ne $script:CurrentStage) { $script:CurrentStage.ok = $false }
        $script:Failed = $true
    }
    $tag = "PASS"
    if (-not $Ok) { $tag = "FAIL" }
    Write-Host ("[{0}] {1} {2}" -f $Id, $tag, $Name)
    if (-not $Ok) {
        Write-Host ("        expected: {0}" -f $Expected)
        Write-Host ("        actual  : {0}" -f $Actual)
        if ($ErrorCode -ne "") { Write-Host ("        errorCode: {0}" -f $ErrorCode) }
        if ($Note -ne "") { Write-Host ("        hint    : {0}" -f $Note) }
        if (-not $script:ContinueOnFail) { $script:Aborted = $true }
    }
}

function Record-Skip {
    param([string]$Id, [string]$Name, [string]$Reason)
    $step = [pscustomobject]@{
        id        = $Id
        name      = $Name
        ok        = $true
        skipped   = $true
        registered = $false
        expected  = "skipped (registered in hifi section 7)"
        actual    = $Reason
        errorCode = ""
        note      = "skipped"
    }
    if ($null -ne $script:CurrentStage) { $script:CurrentStage.steps.Add($step) }
    Write-Host ("[{0}] SKIP {1} ({2})" -f $Id, $Name, $Reason)
}

# Registration line (P4~P7): recorded for the report but NOT counted as a verified step,
# because it states an expectation or a manual review duty rather than a measured assertion.
function Record-Note {
    param([string]$Id, [string]$Name, [string]$Detail)
    $step = [pscustomobject]@{
        id        = $Id
        name      = $Name
        ok        = $true
        skipped   = $false
        registered = $true
        expected  = "registration only (no assertion)"
        actual    = $Detail
        errorCode = ""
        note      = "registered"
    }
    if ($null -ne $script:CurrentStage) { $script:CurrentStage.steps.Add($step) }
    Write-Host ("[{0}] REG  {1}" -f $Id, $Name)
}

# Per-stage input guard. A per-stage run (e.g. -Stage s6) relies on identifiers saved by the
# earlier stages in state.json; when one is missing the run must stop with a readable report and
# exit 2 (precheck not satisfied) instead of a cast exception before artifacts are written.
function Test-StageInputs {
    param([string]$CheckId, [string[]]$Names)
    $missing = New-Object System.Collections.Generic.List[string]
    foreach ($name in $Names) {
        if ([string]::IsNullOrWhiteSpace([string]$script:Ctx[$name])) { $missing.Add($name) }
    }
    if ($missing.Count -eq 0) { return $true }
    Record-Step $CheckId "required identifiers present for this stage" ("non-empty: " + ($Names -join ", ")) ("missing=" + ($missing -join ",")) $false "" "run the earlier stages first with the same -RunId (state.json keeps the identifiers), or run the full -Stage all"
    $script:PrecheckFailed = $true
    $script:Aborted = $true
    return $false
}

function Get-VerdictText {
    param([bool]$Ok)
    if ($Ok) { return "PASS" }
    return "FAIL"
}

function Write-TextFile {
    param([string]$Path, [string]$Text)
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Text, $utf8)
}

function Save-State {
    $path = Join-Path $script:ReportDir "state.json"
    Write-TextFile -Path $path -Text ($script:Ctx | ConvertTo-Json -Depth 5)
}

function Load-State {
    $path = Join-Path $script:ReportDir "state.json"
    if (-not (Test-Path $path)) { return }
    $saved = Get-Content -Path $path -Raw -Encoding UTF8 | ConvertFrom-Json
    foreach ($name in @("subjectP", "subjectR", "usccP", "usccR", "didP", "didR", "connectorNo",
            "spaceId", "datasetId", "productId", "templateNo", "contractNo", "orderNo",
            "deliveryNo", "billNo")) {
        $value = Get-Field $saved $name
        if ($null -ne $value) { $script:Ctx[$name] = [string]$value }
    }
    Write-Host ("[E2E] state loaded from " + $path)
}

# ---------------------------------------------------------------- setup

function Initialize-Run {
    if ($script:RunId -eq "") {
        $script:RunId = "E2E" + (Get-Date -Format "yyyyMMddHHmmss")
    }
    if ($script:RunId -notmatch '^E2E\d{14}$') {
        Write-Host ("[ERROR] -RunId must match ^E2E\d{14}$ (USCC construction needs a numeric tail); got: " + $script:RunId)
        exit 3
    }
    $validStages = @("all", "precheck", "s1", "s2", "s3", "s4", "s5", "s6", "s7", "s8", "g1")
    if ($validStages -notcontains $script:Stage) {
        Write-Host ("[ERROR] -Stage must be one of: " + ($validStages -join ", ") + "; got: " + $script:Stage)
        exit 3
    }
    $script:Ctx["runId"] = $script:RunId

    if ($script:ReportDir -eq "") {
        $script:ReportDir = Join-Path $script:RepoRoot ("build-output/e2e/" + $script:RunId)
    }
    New-Item -ItemType Directory -Force -Path $script:ReportDir | Out-Null

    if ($script:BaseUrlFile -ne "") {
        if (-not (Test-Path $script:BaseUrlFile)) {
            Write-Host ("[ERROR] -BaseUrlFile not found: " + $script:BaseUrlFile)
            exit 3
        }
        foreach ($line in Get-Content -Path $script:BaseUrlFile) {
            $trimmed = $line.Trim()
            if ($trimmed -eq "" -or $trimmed.StartsWith("#")) { continue }
            $parts = $trimmed.Split("=")
            if ($parts.Count -ne 2) {
                Write-Host ("[ERROR] -BaseUrlFile line must be service=url: " + $trimmed)
                exit 3
            }
            $name = $parts[0].Trim()
            if (-not $script:BaseUrls.ContainsKey($name)) {
                Write-Host ("[ERROR] unknown service in -BaseUrlFile: " + $name)
                exit 3
            }
            $script:BaseUrls[$name] = $parts[1].Trim()
        }
    }

    # Loopback-only safety boundary: a non-local target must be requested explicitly.
    $nonLocal = New-Object System.Collections.Generic.List[string]
    foreach ($name in $script:BaseUrls.Keys) {
        $uri = [System.Uri]$script:BaseUrls[$name]
        if ($uri.Host -ne "127.0.0.1" -and $uri.Host -ne "localhost" -and $uri.Host -ne "::1") {
            $nonLocal.Add($name + "=" + $uri.Host)
        }
    }
    if ($nonLocal.Count -gt 0 -and -not $script:AllowNonLocal) {
        Write-Host ("[ERROR] non-local targets refused: " + ($nonLocal -join ",") + " (pass -AllowNonLocal to override)")
        exit 3
    }

    Write-Host ("[E2E] runId={0} stage={1} reportDir={2}" -f $script:RunId, $script:Stage, $script:ReportDir)
    Load-State
}

# ---------------------------------------------------------------- precheck P1..P7

function Invoke-Precheck {
    Begin-Stage "P" "Precheck"

    # P1 service port liveness (eleven services: 8080..8090 including kms 8081).
    $missing = New-Object System.Collections.Generic.List[string]
    foreach ($service in @("subject", "kms", "did", "space", "catalog", "contract", "gateway", "delivery", "connector", "metering", "evidence")) {
        $hostName = Get-ServiceHost $service
        $port = Get-ServicePort $service
        $open = Test-PortOpen -HostName $hostName -Port $port -TimeoutMs 1500
        if (-not $open) { $missing.Add(("{0}:{1}" -f $service, $port)) }
    }
    $p1Ok = ($missing.Count -eq 0)
    Record-Step "P1" "eleven service ports reachable" "all ports open" ("missing=" + ($missing -join ",")) $p1Ok "" "start the services per hifi section 5 (base-url injection is mandatory; missing base-url means fail-closed, not bypass)"
    if (-not $p1Ok) { $script:PrecheckFailed = $true }

    # P2 identity header shape (subject <= 128, roles <= 512, <= 32 items) checked against the
    # exact role set this script sends; a violation is a parameter problem (exit 2 per C8).
    $subjectProbe = "E2E-reviewer-" + $script:RunId
    $rolesProbe = "applicant,reviewer,provider,requester,admin"
    $p2Ok = ($subjectProbe.Length -le 128) -and ($rolesProbe.Length -le 512) -and (($rolesProbe.Split(",")).Count -le 32)
    Record-Step "P2" "identity header shape" "subject<=128, roles<=512 and <=32 items" ("subjectLen=" + $subjectProbe.Length + ", rolesLen=" + $rolesProbe.Length) $p2Ok
    if (-not $p2Ok) { $script:PrecheckFailed = $true }

    # P3 RunId shape is enforced in Initialize-Run (exit 3 on violation); recorded as a note.
    Record-Note "P3" "run id shape" ("runId=" + $script:RunId + " enforced by ^E2E\d{14}$")

    # P4 delivery file source availability is proven by the real call in S6 (T6.1);
    # here we only record the expectation so a failure can be read correctly.
    Record-Note "P4" "delivery file source expectation" "ctds.delivery.files contains fileId=e2e-sample-01 bound to the product created in S4; proven at T6.1"

    # P5 contract template readiness: T5.1 empty list is handled by T5.1b.
    Record-Note "P5" "contract template readiness" "use the first ENABLED template or create one (T5.1b); proven at T5.1"

    # P6 gateway channel is only used by G1; a 401/403 is registered, never faked.
    Record-Note "P6" "gateway channel expectation" "G1 may be skipped when the gateway JWT gate rejects service identity headers; proven at TG1.1"

    # P7 demo database zero pollution: identifiers are listed in the report for manual review.
    Record-Note "P7" "demo database zero pollution" "this run targets ctds_e2e_* schemas only; identifiers are listed in report section 3 for manual review; audit and evidence rows are structurally non-deletable"

    Write-Host "[E2E] precheck done"
}

# ---------------------------------------------------------------- S1 registration

function New-MultipartPng {
    $boundary = [System.Guid]::NewGuid().ToString("N")
    $multipart = [System.Net.Http.MultipartFormDataContent]::new($boundary)
    $bytes = [Convert]::FromBase64String($script:PngBase64)
    $filePart = [System.Net.Http.ByteArrayContent]::new($bytes)
    $filePart.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse("image/png")
    $multipart.Add($filePart, "file", "e2e-A1.png")
    # MultipartContent implements IEnumerable<HttpContent>, so a bare return would make
    # PowerShell enumerate (and unwrap) it. The unary comma keeps the content object intact.
    return ,$multipart
}

function Invoke-SubjectOnboarding {
    param([string]$Label, [string]$SubjectName, [string]$Uscc, [string]$RegisterSubject)

    $registerBody = @{
        subjectName  = $SubjectName
        uscc         = $Uscc
        subjectType  = "ENTERPRISE"
        regAddress   = "E2E demo registered address " + $script:RunId
        contactName  = "E2E contact"
        contactPhone = "13800000000"
        adminAccount = "e2e-admin"
    }
    $register = Invoke-Call -StepId ("T1.1-" + $Label) -Method POST -Service "subject" -Path "/api/v1/subject/registrations" -Subject $RegisterSubject -Roles "applicant" -Body $registerBody
    $subjectNo = [string](Get-Field $register.Data "subjectNo")
    $t11Ok = (Test-HttpOk $register) -and ($subjectNo -ne "")
    $recorded = $false
    if (-not $t11Ok -and $register.ErrorCode -eq "1004B0001") {
        $cached = [string]$script:Ctx["subjectP"]
        if ($Label -eq "R") { $cached = [string]$script:Ctx["subjectR"] }
        if ($cached -ne "") {
            $subjectNo = $cached
            $t11Ok = $true
            Record-Step ("T1.1-" + $Label) ("register " + $Label) "status=2xx or idempotent replay, data.subjectNo non-empty" ("status=" + $register.Status + ", replayed subjectNo=" + $subjectNo) $true $register.ErrorCode "1004B0001 = same USCC already registered; the first-run number was reused from state.json (hifi section 7 E-6)"
            $recorded = $true
        }
    }
    if (-not $t11Ok) {
        Record-Step ("T1.1-" + $Label) ("register " + $Label) "status=2xx, data.subjectNo non-empty" ("status=" + $register.Status + ", subjectNo=" + $subjectNo) $false $register.ErrorCode "check the uscc shape and the subject service database"
        return $subjectNo
    }
    if (-not $recorded) {
        Record-Step ("T1.1-" + $Label) ("register " + $Label) "status=2xx, data.subjectNo non-empty" ("status=" + $register.Status + ", subjectNo=" + $subjectNo) $true $register.ErrorCode
    }

    $upload = Invoke-Call -StepId ("T1.2-" + $Label) -Method POST -Service "subject" -Path ("/api/v1/subject/registrations/" + $subjectNo + "/certification/license") -Subject $RegisterSubject -Roles "applicant" -Content (New-MultipartPng)
    $recognizable = [string](Get-Field $upload.Data "recognizable")
    $ocr = Get-Field $upload.Data "ocrResult"
    $ocrName = [string](Get-Field $ocr "subjectName")
    $ocrUscc = [string](Get-Field $ocr "uscc")
    $ocrLegal = [string](Get-Field $ocr "legalPerson")
    $ocrAddress = [string](Get-Field $ocr "regAddress")
    $t12Ok = (Test-HttpOk $upload) -and ($recognizable -eq "true") -and ($ocrName -ne "") -and ($ocrUscc -ne "") -and ($ocrLegal -ne "") -and ($ocrAddress -ne "")
    Record-Step ("T1.2-" + $Label) "upload license image (mock channel A1)" "status=2xx, recognizable=true, ocrResult four elements non-empty" ("status=" + $upload.Status + ", recognizable=" + $recognizable) $t12Ok $upload.ErrorCode "file name must contain A1 (mock channel preset)"
    if (-not $t12Ok) { return $subjectNo }

    $confirmBody = @{
        subjectName = $ocrName
        uscc        = $ocrUscc
        legalPerson = $ocrLegal
        regAddress  = $ocrAddress
    }
    $confirm = Invoke-Call -StepId ("T1.3-" + $Label) -Method POST -Service "subject" -Path ("/api/v1/subject/registrations/" + $subjectNo + "/certification/license/confirmation") -Subject $RegisterSubject -Roles "applicant" -Body $confirmBody
    $t13Ok = (Test-HttpOk $confirm) -and ($confirm.Code -eq "0")
    Record-Step ("T1.3-" + $Label) "confirm license elements" "status=2xx, code=0" ("status=" + $confirm.Status + ", code=" + $confirm.Code) $t13Ok $confirm.ErrorCode "uscc must equal the OCR value (1004B0003 otherwise)"
    if (-not $t13Ok) { return $subjectNo }

    # 11010519491231002X is a public test vector (valid GB 11643 checksum, tail X not 8);
    # it does not describe a real person and is never echoed into the report or calls.jsonl.
    $verifyBody = @{
        legalPersonName = $ocrLegal
        legalPersonIdNo = "11010519491231002X"
    }
    $verify = Invoke-Call -StepId ("T1.4-" + $Label) -Method POST -Service "subject" -Path ("/api/v1/subject/registrations/" + $subjectNo + "/certification/legal-person-verifications") -Subject $RegisterSubject -Roles "applicant" -Body $verifyBody
    $conclusion = [string](Get-Field $verify.Data "conclusion")
    $t14Ok = (Test-HttpOk $verify) -and ($conclusion -eq "PASS")
    Record-Step ("T1.4-" + $Label) "legal person verification" "status=2xx, conclusion=PASS" ("status=" + $verify.Status + ", conclusion=" + $conclusion) $t14Ok $verify.ErrorCode "mock channel fails when the id number ends with 8"
    if (-not $t14Ok) { return $subjectNo }

    $approve = Invoke-Call -StepId ("T1.5-" + $Label) -Method POST -Service "subject" -Path ("/api/v1/subject/registrations/" + $subjectNo + "/review/approval") -Subject ("E2E-reviewer-" + $script:RunId) -Roles "reviewer"
    $approvedStatus = [string](Get-Field $approve.Data "status")
    $t15Ok = (Test-HttpOk $approve) -and ($approvedStatus -eq "ADMITTED")
    Record-Step ("T1.5-" + $Label) "manual review approval" "status=2xx, data.status=ADMITTED" ("status=" + $approve.Status + ", status=" + $approvedStatus) $t15Ok $approve.ErrorCode "manual node executed by script with the reviewer role (demo-period substitution)"
    if (-not $t15Ok) { return $subjectNo }

    $progress = Invoke-Call -StepId ("T1.6-" + $Label) -Method GET -Service "subject" -Path ("/api/v1/subject/registrations/" + $subjectNo + "/progress?uscc=" + $Uscc) -Subject $RegisterSubject -Roles "applicant"
    $progressStatus = [string](Get-Field $progress.Data "status")
    $t16Ok = (Test-HttpOk $progress) -and ($progressStatus -eq "ADMITTED")
    Record-Step ("T1.6-" + $Label) "registration progress query" "status=2xx, data.status=ADMITTED" ("status=" + $progress.Status + ", status=" + $progressStatus) $t16Ok $progress.ErrorCode "progress endpoint requires the uscc query parameter (hifi section 7 E-7)"

    return $subjectNo
}

function Invoke-S1 {
    Begin-Stage "S1" "Subject onboarding (provider and requester)"
    $tail = $script:RunId.Substring($script:RunId.Length - 6)
    $usccProvider = "91" + "110000" + "E2EP" + $tail
    $usccRequester = "91" + "110000" + "E2ER" + $tail
    $script:Ctx["usccP"] = $usccProvider
    $script:Ctx["usccR"] = $usccRequester

    $subjectP = Invoke-SubjectOnboarding -Label "P" -SubjectName ("E2E provider " + $script:RunId) -Uscc $usccProvider -RegisterSubject ("E2E-reg-P-" + $script:RunId)
    $script:Ctx["subjectP"] = $subjectP
    if ($script:Aborted) { return }

    $subjectR = Invoke-SubjectOnboarding -Label "R" -SubjectName ("E2E requester " + $script:RunId) -Uscc $usccRequester -RegisterSubject ("E2E-reg-R-" + $script:RunId)
    $script:Ctx["subjectR"] = $subjectR
}

# ---------------------------------------------------------------- S2 access (DID + connector)

function Resolve-SubjectDid {
    param([string]$Label, [string]$SubjectNo)
    $records = Invoke-Call -StepId ("T2.1-" + $Label) -Method GET -Service "did" -Path ("/api/v1/did/records?subjectNo=" + $SubjectNo) -Subject ("E2E-operator-" + $script:RunId) -Roles "admin"
    $did = ""
    $list = Get-Field $records.Data "list"
    if ($null -ne $list) {
        foreach ($row in $list) {
            $candidate = [string](Get-Field $row "did")
            $state = [string](Get-Field $row "status")
            if ($candidate -ne "" -and ($did -eq "" -or $state -eq "ACTIVE")) { $did = $candidate }
        }
    }
    if ($did -ne "") {
        Record-Step ("T2.1-" + $Label) "read did issuance record" "status=2xx, list contains an issued did" ("status=" + $records.Status + ", did=" + $did) $true $records.ErrorCode
    } else {
        $issue = Invoke-Call -StepId ("T2.1b-" + $Label) -Method POST -Service "did" -Path "/api/v1/did/issuances" -Body @{ subjectNo = $SubjectNo }
        $did = [string](Get-Field $issue.Data "did")
        $state = [string](Get-Field $issue.Data "status")
        if ($state -eq "PENDING_ISSUE") {
            Start-Sleep -Seconds 3
            $retry = Invoke-Call -StepId ("T2.1b-" + $Label + "-retry") -Method POST -Service "did" -Path "/api/v1/did/issuances" -Body @{ subjectNo = $SubjectNo }
            $did = [string](Get-Field $retry.Data "did")
            $state = [string](Get-Field $retry.Data "status")
            $issue = $retry
        }
        $t21bOk = (Test-HttpOk $issue) -and ($did -ne "") -and ($state -eq "ACTIVE")
        $issueNote = "PENDING_ISSUE means KMS is unreachable: check CTDS_DID_KMS_BASEURL and the kms service"
        if (-not (Test-HttpOk $records)) { $issueNote = $issueNote + "; did record read returned status=" + $records.Status + ", issuance fallback used" }
        Record-Step ("T2.1b-" + $Label) "issue did" "status=2xx, did non-empty, status=ACTIVE" ("status=" + $issue.Status + ", did=" + $did + ", state=" + $state) $t21bOk $issue.ErrorCode $issueNote
    }

    $resolve = Invoke-Call -StepId ("T2.2-" + $Label) -Method GET -Service "did" -Path ("/api/v1/did/" + $did)
    $resolvedStatus = [string](Get-Field $resolve.Data "status")
    $t22Ok = (Test-HttpOk $resolve) -and ($resolvedStatus -eq "ACTIVE")
    Record-Step ("T2.2-" + $Label) "resolve did" "status=2xx, data.status=ACTIVE" ("status=" + $resolve.Status + ", status=" + $resolvedStatus) $t22Ok $resolve.ErrorCode
    return $did
}

function Invoke-S2 {
    Begin-Stage "S2" "Access (DID issuance and connector registration)"
    if (-not (Test-StageInputs -CheckId "S2-inputs" -Names @("subjectP", "subjectR"))) { return }
    $subjectP = [string]$script:Ctx["subjectP"]
    $subjectR = [string]$script:Ctx["subjectR"]

    $didP = Resolve-SubjectDid -Label "P" -SubjectNo $subjectP
    $script:Ctx["didP"] = $didP
    if ($script:Aborted) { return }

    $didR = Resolve-SubjectDid -Label "R" -SubjectNo $subjectR
    $script:Ctx["didR"] = $didR
    if ($script:Aborted) { return }

    $connectorBody = @{
        connectorName    = "E2E connector " + $script:RunId
        connectorType    = "STANDARD"
        connectorVersion = "1.0.0"
    }
    $apply = Invoke-Call -StepId "T2.4" -Method POST -Service "connector" -Path "/api/v1/connectors/registrations" -Subject $subjectP -Roles "applicant" -Body $connectorBody
    $applicationNo = [string](Get-Field $apply.Data "applicationNo")
    $t24Ok = (Test-HttpOk $apply) -and ($applicationNo -match '^CA\d{6}$')
    Record-Step "T2.4" "connector registration application" "status=2xx, applicationNo matches ^CA\d{6}$" ("status=" + $apply.Status + ", applicationNo=" + $applicationNo) $t24Ok $apply.ErrorCode
    if (-not $t24Ok) { return }

    $verify = Invoke-Call -StepId "T2.5" -Method POST -Service "connector" -Path ("/api/v1/connectors/registrations/" + $applicationNo + "/verification") -Subject ("E2E-connector-reviewer-" + $script:RunId) -Roles "admin"
    $verified = [string](Get-Field $verify.Data "verified")
    $connectorNo = [string](Get-Field $verify.Data "connectorNo")
    $binding = Get-Field $verify.Data "binding"
    $boundDid = [string](Get-Field $binding "did")
    $t25Ok = (Test-HttpOk $verify) -and ($verified -eq "true") -and ($connectorNo -match '^CN\d{6}$') -and ($boundDid -eq $didP)
    Record-Step "T2.5" "connector verification" "status=2xx, verified=true, connectorNo matches ^CN\d{6}$, binding.did=provider did" ("status=" + $verify.Status + ", verified=" + $verified + ", connectorNo=" + $connectorNo + ", boundDid=" + $boundDid) $t25Ok $verify.ErrorCode "manual node executed by script with the operator role (demo-period substitution)"
    $script:Ctx["connectorNo"] = $connectorNo
    if (-not $t25Ok) { return }

    $detail = Invoke-Call -StepId "T2.6" -Method GET -Service "connector" -Path ("/api/v1/connectors/" + $connectorNo) -Subject $subjectP -Roles "applicant"
    if ($detail.Status -eq 404) {
        Record-Skip "T2.6" "connector detail read-back" "endpoint not present (hifi section 7 E-1)"
        return
    }
    $detailStatus = [string](Get-Field $detail.Data "status")
    $t26Ok = (Test-HttpOk $detail) -and ($detailStatus -eq "REGISTERED")
    Record-Step "T2.6" "connector detail read-back" "status=2xx, data.status=REGISTERED" ("status=" + $detail.Status + ", status=" + $detailStatus) $t26Ok $detail.ErrorCode
}

# ---------------------------------------------------------------- S3 space

function Invoke-S3 {
    Begin-Stage "S3" "Logical space creation and enablement"
    if (-not (Test-StageInputs -CheckId "S3-inputs" -Names @("subjectP"))) { return }
    # The space domain has no permission annotations on create/enablement (owner + platform
    # operator are resolved in the application service), so the role code is a placeholder.
    $subjectP = [string]$script:Ctx["subjectP"]
    $spaceBody = @{
        name       = "E2E space " + $script:RunId
        sceneType  = "OTHER"
        accessMode = "INVITE"
        visibility = "PRIVATE"
    }
    $create = Invoke-Call -StepId "T3.1" -Method POST -Service "space" -Path "/api/v1/data-spaces" -Subject $subjectP -Roles "applicant" -Body $spaceBody
    $spaceId = [string](Get-Field $create.Data "id")
    $status = [string](Get-Field $create.Data "status")
    $t31Ok = (Test-HttpOk $create) -and ($spaceId -ne "") -and ($status -eq "CREATED")
    Record-Step "T3.1" "create logical space" "status=2xx, id non-empty, status=CREATED" ("status=" + $create.Status + ", id=" + $spaceId + ", spaceStatus=" + $status) $t31Ok $create.ErrorCode "the caller identity must be the space owner (no permission annotation; dynamic owner check)"
    $script:Ctx["spaceId"] = $spaceId
    if (-not $t31Ok) { return }

    $enable = Invoke-Call -StepId "T3.2" -Method POST -Service "space" -Path ("/api/v1/data-spaces/" + $spaceId + "/enablement") -Subject $subjectP -Roles "applicant"
    $enabledStatus = [string](Get-Field $enable.Data "status")
    $t32Ok = (Test-HttpOk $enable) -and ($enabledStatus -eq "ACTIVE")
    Record-Step "T3.2" "enable logical space" "status=2xx, status=ACTIVE" ("status=" + $enable.Status + ", spaceStatus=" + $enabledStatus) $t32Ok $enable.ErrorCode "enablement requires the owner subject to be ADMITTED"
}

# ---------------------------------------------------------------- S4 catalog

function Invoke-S4 {
    Begin-Stage "S4" "Data resource registration and product listing"
    if (-not (Test-StageInputs -CheckId "S4-inputs" -Names @("subjectP", "spaceId"))) { return }
    $subjectP = [string]$script:Ctx["subjectP"]
    $spaceId = [string]$script:Ctx["spaceId"]
    # Registration requires intro, controlled-vocabulary tags, category and level. The tag
    # must come from the seeded vocabulary, so the first semantic term is read at runtime
    # instead of hardcoding a (non-ASCII) term name in this ASCII-only script.
    $terms = Invoke-Call -StepId "T4.1-terms" -Method GET -Service "catalog" -Path "/api/v1/tag-vocabularies/SEMANTIC_TAG/terms?pageSize=10" -Subject $subjectP -Roles "provider"
    $termRows = Get-Field $terms.Data "list"
    $tagName = ""
    if ($null -ne $termRows) {
        foreach ($row in $termRows) {
            if ($tagName -eq "") { $tagName = [string](Get-Field $row "termName") }
        }
    }
    if ($tagName -eq "") {
        $termHint = "seed the SEMANTIC_TAG vocabulary (Flyway V-seed) before running the chain"
        if ($terms.Status -eq 0) { $termHint = "catalog service unreachable: check port 8084 and the catalog service log" }
        Record-Step "T4.1" "register data resource" "one semantic term available" ("status=" + $terms.Status + ", terms=0") $false $terms.ErrorCode $termHint
        return
    }

    # The declared category must be a node of the controlled category tree; read the first
    # leaf so the script follows the platform seed instead of hardcoding a category code.
    $categories = Invoke-Call -StepId "T4.1-categories" -Method GET -Service "catalog" -Path "/api/v1/catalog/categories" -Subject $subjectP -Roles "provider"
    $categoryCode = ""
    $categoryNodes = $categories.Data
    if ($null -ne $categoryNodes) {
        foreach ($node in $categoryNodes) {
            $children = Get-Field $node "children"
            if ($null -ne $children -and (@($children)).Count -gt 0) {
                $categoryCode = [string](Get-Field (@($children))[0] "categoryName")
            } else {
                $categoryCode = [string](Get-Field $node "categoryName")
            }
            if ($categoryCode -ne "") { break }
        }
    }
    if ($categoryCode -eq "") {
        $categoryHint = "seed the controlled category tree before running the chain"
        if ($categories.Status -eq 0) { $categoryHint = "catalog service unreachable: check port 8084 and the catalog service log" }
        Record-Step "T4.1" "register data resource" "one controlled category available" ("status=" + $categories.Status + ", categories=0") $false $categories.ErrorCode $categoryHint
        return
    }

    $datasetBody = @{
        name            = "E2E dataset " + $script:RunId
        type            = "DATASET"
        intro           = "E2E core chain demo dataset"
        tags            = @($tagName)
        declareCategory = $categoryCode
        declareLevel    = "L1"
    }
    $register = Invoke-Call -StepId "T4.1" -Method POST -Service "catalog" -Path ("/api/v1/data-spaces/" + $spaceId + "/datasets") -Subject $subjectP -Roles "provider" -Body $datasetBody
    $datasetId = [string](Get-Field $register.Data "id")
    $t41Ok = (Test-HttpOk $register) -and ($datasetId -ne "")
    Record-Step "T4.1" "register data resource" "status=2xx, dataset id non-empty" ("status=" + $register.Status + ", datasetId=" + $datasetId) $t41Ok $register.ErrorCode
    $script:Ctx["datasetId"] = $datasetId
    if (-not $t41Ok) { return }

    # Pricing model must be billable: a FREE product is rejected at out-billing time with
    # 1011C0015, which would break the W8 billing leg. PER_CALL keeps the metering leg proven.
    $datasetValue = ConvertTo-LongOrZero $datasetId
    if ($datasetValue -le 0) {
        Record-Step "T4.2" "wrap data product (PER_CALL billable tier)" "numeric dataset id from T4.1" ("datasetId=" + $datasetId) $false "" "the dataset id is not numeric: check the T4.1 response or the state.json of this run"
        return
    }
    $productBody = @{
        datasetId    = $datasetValue
        productName  = "E2E product " + $script:RunId
        intro        = "E2E core chain verification product"
        productType  = "DATASET"
        pricingModel = "PER_CALL"
        priceAmount  = 1.00
    }
    $createProduct = Invoke-Call -StepId "T4.2" -Method POST -Service "catalog" -Path "/api/v1/data-products" -Subject $subjectP -Roles "provider" -Body $productBody
    $productId = [string](Get-Field $createProduct.Data "productId")
    $productStatus = [string](Get-Field $createProduct.Data "status")
    $t42Ok = (Test-HttpOk $createProduct) -and ($productId -ne "") -and ($productStatus -eq $script:StatusDraft)
    Record-Step "T4.2" "wrap data product (PER_CALL billable tier)" "status=2xx, productId non-empty, status=draft (not listed)" ("status=" + $createProduct.Status + ", productId=" + $productId + ", productStatus=" + $productStatus) $t42Ok $createProduct.ErrorCode "PER_CALL tier with priceAmount keeps the billing leg usable (hifi section 7 E-11)"
    $script:Ctx["productId"] = $productId
    if (-not $t42Ok) { return }

    $publish = Invoke-Call -StepId "T4.3" -Method POST -Service "catalog" -Path ("/api/v1/data-products/" + $productId + "/publish") -Subject $subjectP -Roles "provider"
    $publishedStatus = [string](Get-Field $publish.Data "status")
    $t43Ok = (Test-HttpOk $publish) -and ($publishedStatus -eq $script:StatusListed)
    Record-Step "T4.3" "publish data product" "status=2xx, status=listed (Chinese display name)" ("status=" + $publish.Status + ", productStatus=" + $publishedStatus) $t43Ok $publish.ErrorCode "hardcoded Chinese literal is the actual outbound display name (hifi section 7 E-3)"
}

# ---------------------------------------------------------------- S5 order and contract

function Invoke-S5 {
    Begin-Stage "S5" "Ordering and contract signing"
    if (-not (Test-StageInputs -CheckId "S5-inputs" -Names @("subjectP", "subjectR", "productId"))) { return }
    # The contract domain maps only `provider` / `admin` roles to `contract.deal`, so the
    # requester also sends the `provider` role code (role = permission bundle, not the party;
    # registered as hifi section 7 E-23 and disclosed in report section 5).
    $subjectP = [string]$script:Ctx["subjectP"]
    $subjectR = [string]$script:Ctx["subjectR"]
    $productId = [string]$script:Ctx["productId"]

    $templateNo = ""
    $templateVersion = 1
    $list = Invoke-Call -StepId "T5.1" -Method GET -Service "contract" -Path "/api/v1/contract-templates" -Subject $subjectR -Roles "provider"
    $items = Get-Field $list.Data "list"
    if ($null -ne $items) {
        foreach ($row in $items) {
            if ($templateNo -eq "") {
                $templateNo = [string](Get-Field $row "templateNo")
                $templateVersion = [int](Get-Field $row "currentVersion")
            }
        }
    }
    if ($templateNo -ne "") {
        Record-Step "T5.1" "browse enabled contract templates" "status=2xx, at least one ENABLED template" ("status=" + $list.Status + ", templateNo=" + $templateNo + ", version=" + $templateVersion) $true $list.ErrorCode
    } else {
        $t51Ok = (Test-HttpOk $list)
        Record-Step "T5.1" "browse enabled contract templates" "status=2xx, list may be empty" ("status=" + $list.Status + ", total=0") $t51Ok $list.ErrorCode
        if (-not $t51Ok) { return }

        $frameworkSlots = @(
            @{ key = "subject_matter"; name = "Subject matter"; required = $true; guide = "Describe the data and the authorization scope" },
            @{ key = "scope"; name = "Scope"; required = $true; guide = "Field and record scope" },
            @{ key = "term"; name = "Term"; required = $true; guide = "Authorization period" },
            @{ key = "purpose_and_restrictions"; name = "Purpose and restrictions"; required = $true; guide = "Allowed purpose" },
            @{ key = "security_confidentiality"; name = "Security and confidentiality"; required = $true; guide = "Protection obligations" },
            @{ key = "liability"; name = "Liability"; required = $true; guide = "Breach liability" },
            @{ key = "dispute_resolution"; name = "Dispute resolution"; required = $true; guide = "Dispute handling" },
            @{ key = "data_format_delivery"; name = "Data format and delivery"; required = $true; guide = "Format and delivery mode" },
            @{ key = "data_update_obligation"; name = "Data update obligation"; required = $true; guide = "Update cadence" },
            @{ key = "data_quality_commitment"; name = "Data quality commitment"; required = $false; guide = "Optional quality commitment" }
        )
        $templateBody = @{
            name            = "E2E authorization template " + $script:RunId
            type            = "PUBLIC_DATA_AUTHORIZATION"
            clauseFramework = @{ slots = $frameworkSlots }
        }
        $createTemplate = Invoke-Call -StepId "T5.1b" -Method POST -Service "contract" -Path "/api/v1/contract-templates" -Subject $subjectP -Roles "admin" -Body $templateBody
        $templateNo = [string](Get-Field $createTemplate.Data "templateNo")
        $templateVersion = [int](Get-Field $createTemplate.Data "currentVersion")
        $t51bOk = (Test-HttpOk $createTemplate) -and ($templateNo -ne "") -and ($templateVersion -ge 1)
        Record-Step "T5.1b" "create authorization template (V1)" "status=2xx, templateNo non-empty, currentVersion>=1" ("status=" + $createTemplate.Status + ", templateNo=" + $templateNo + ", version=" + $templateVersion) $t51bOk $createTemplate.ErrorCode "maintainer must be ADMITTED and hold the admin role (hifi section 7 E-4)"
    }
    $script:Ctx["templateNo"] = $templateNo
    if ($script:Aborted) { return }

    $detail = Invoke-Call -StepId "T5.2" -Method GET -Service "contract" -Path ("/api/v1/contract-templates/" + $templateNo) -Subject $subjectR -Roles "provider"
    $detailVersion = [int](Get-Field $detail.Data "currentVersion")
    $framework = Get-Field $detail.Data "clauseFramework"
    $slots = Get-Field $framework "slots"
    $requiredKeys = New-Object System.Collections.Generic.List[string]
    if ($null -ne $slots) {
        foreach ($slot in $slots) {
            $isRequired = [string](Get-Field $slot "required")
            if ($isRequired -eq "true") { $requiredKeys.Add([string](Get-Field $slot "key")) }
        }
    }
    $t52Ok = (Test-HttpOk $detail) -and ($detailVersion -ge 1) -and ($requiredKeys.Count -ge 1)
    Record-Step "T5.2" "read template detail and required slots" "status=2xx, currentVersion>=1, required slots non-empty" ("status=" + $detail.Status + ", version=" + $detailVersion + ", requiredSlots=" + $requiredKeys.Count) $t52Ok $detail.ErrorCode
    if (-not $t52Ok) { return }
    $templateVersion = $detailVersion

    $slotValues = @{}
    foreach ($key in $requiredKeys) {
        $slotValues[$key] = "E2E demo agreed value for " + $key
    }
    $today = (Get-Date).ToString("yyyy-MM-dd")
    $endDate = (Get-Date).AddDays(365).ToString("yyyy-MM-dd")
    $clauseValues = @{
        slots    = $slotValues
        strategy = @{
            quota            = @{ enabled = $true; maxCount = 10 }
            term             = @{ enabled = $true; startDate = $today; endDate = $endDate }
            purpose          = @{ enabled = $false }
            territory        = @{ enabled = $false }
            noRedistribution = @{ enabled = $false }
        }
    }
    $productValue = ConvertTo-LongOrZero $productId
    if ($productValue -le 0) {
        Record-Step "T5.3" "create order (order and contract draft in one transaction)" "numeric product id from S4" ("productId=" + $productId) $false "" "the product id is not numeric: check state.json / the T4.2 response of this run"
        return
    }
    $orderBody = @{
        requestId         = $script:RunId + "-order"
        productId         = $productValue
        templateNo        = $templateNo
        templateVersionNo = $templateVersion
        clauseValues      = $clauseValues
    }
    $order = Invoke-Call -StepId "T5.3" -Method POST -Service "contract" -Path "/api/v1/orders" -Subject $subjectR -Roles "provider" -Body $orderBody
    $orderNo = [string](Get-Field $order.Data "orderNo")
    $contractNo = [string](Get-Field $order.Data "contractNo")
    $contractStatus = [string](Get-Field $order.Data "contractStatus")
    $t53Ok = (Test-HttpOk $order) -and ($orderNo -ne "") -and ($contractNo -ne "") -and ($contractStatus -eq "NEGOTIATING")
    Record-Step "T5.3" "create order (order and contract draft in one transaction)" "status=2xx, orderNo and contractNo non-empty, contractStatus=NEGOTIATING" ("status=" + $order.Status + ", orderNo=" + $orderNo + ", contractNo=" + $contractNo + ", contractStatus=" + $contractStatus) $t53Ok $order.ErrorCode "term.startDate must not be earlier than the submission date"
    $script:Ctx["orderNo"] = $orderNo
    $script:Ctx["contractNo"] = $contractNo
    if (-not $t53Ok) { return }

    $confirmP = Invoke-Call -StepId "T5.4" -Method POST -Service "contract" -Path ("/api/v1/contracts/" + $contractNo + "/confirmations") -Subject $subjectP -Roles "provider"
    $confirmations = Get-Field $confirmP.Data "confirmations"
    $providerConfirmed = [string](Get-Field $confirmations "provider")
    $t54Ok = (Test-HttpOk $confirmP) -and ($providerConfirmed -eq "true")
    Record-Step "T5.4" "provider confirms clause version" "status=2xx, confirmations.provider=true" ("status=" + $confirmP.Status + ", providerConfirmed=" + $providerConfirmed) $t54Ok $confirmP.ErrorCode
    if (-not $t54Ok) { return }

    $confirmR = Invoke-Call -StepId "T5.5" -Method POST -Service "contract" -Path ("/api/v1/contracts/" + $contractNo + "/confirmations") -Subject $subjectR -Roles "provider"
    $confirmations2 = Get-Field $confirmR.Data "confirmations"
    $providerConfirmed2 = [string](Get-Field $confirmations2 "provider")
    $requesterConfirmed2 = [string](Get-Field $confirmations2 "requester")
    $statusAfterConfirm = [string](Get-Field $confirmR.Data "status")
    $t55Ok = (Test-HttpOk $confirmR) -and ($providerConfirmed2 -eq "true") -and ($requesterConfirmed2 -eq "true") -and ($statusAfterConfirm -eq "PENDING_SIGNATURE")
    Record-Step "T5.5" "requester confirms clause version" "status=2xx, both confirmations true, status=PENDING_SIGNATURE" ("status=" + $confirmR.Status + ", provider=" + $providerConfirmed2 + ", requester=" + $requesterConfirmed2 + ", contractStatus=" + $statusAfterConfirm) $t55Ok $confirmR.ErrorCode
    if (-not $t55Ok) { return }

    $signP = Invoke-Call -StepId "T5.6" -Method POST -Service "contract" -Path ("/api/v1/contracts/" + $contractNo + "/signatures") -Subject $subjectP -Roles "provider" -Body @{ did = [string]$script:Ctx["didP"] }
    $partyRole = [string](Get-Field $signP.Data "partyRole")
    $statusAfterSignP = [string](Get-Field $signP.Data "status")
    $t56Ok = (Test-HttpOk $signP) -and ($partyRole -eq "PROVIDER") -and ($statusAfterSignP -eq "PARTIALLY_SIGNED")
    Record-Step "T5.6" "provider signs contract" "status=2xx, partyRole=PROVIDER, status=PARTIALLY_SIGNED" ("status=" + $signP.Status + ", partyRole=" + $partyRole + ", contractStatus=" + $statusAfterSignP) $t56Ok $signP.ErrorCode "signature uses the DID demo-signature endpoint; CTDS_DID_DEMO_SIGNATURE_ENABLED must be true"
    if (-not $t56Ok) { return }

    $signR = Invoke-Call -StepId "T5.7" -Method POST -Service "contract" -Path ("/api/v1/contracts/" + $contractNo + "/signatures") -Subject $subjectR -Roles "provider" -Body @{ did = [string]$script:Ctx["didR"] }
    $partyRoleR = [string](Get-Field $signR.Data "partyRole")
    $statusEffective = [string](Get-Field $signR.Data "status")
    $effectiveAt = [string](Get-Field $signR.Data "effectiveAt")
    $t57Ok = (Test-HttpOk $signR) -and ($partyRoleR -eq "REQUESTER") -and ($statusEffective -eq "EFFECTIVE") -and ($effectiveAt -ne "")
    Record-Step "T5.7" "requester signs contract (effective)" "status=2xx, partyRole=REQUESTER, status=EFFECTIVE, effectiveAt non-empty" ("status=" + $signR.Status + ", partyRole=" + $partyRoleR + ", contractStatus=" + $statusEffective + ", effectiveAt=" + $effectiveAt) $t57Ok $signR.ErrorCode
}

# ---------------------------------------------------------------- S6 delivery

function Invoke-S6 {
    Begin-Stage "S6" "File delivery and encrypted package download"
    if (-not (Test-StageInputs -CheckId "S6-inputs" -Names @("subjectR", "contractNo"))) { return }
    $subjectR = [string]$script:Ctx["subjectR"]
    $contractNo = [string]$script:Ctx["contractNo"]
    $deliveryBody = @{
        contractNo   = $contractNo
        deliveryType = "FILE"
        fileId       = "e2e-sample-01"
    }
    $create = Invoke-Call -StepId "T6.1" -Method POST -Service "delivery" -Path "/api/v1/deliveries" -Subject $subjectR -Roles "requester" -Body $deliveryBody -IdempotencyKey ($script:RunId + "-delivery")
    $retried = $false
    $firstErrorCode = $create.ErrorCode
    if (-not (Test-HttpOk $create) -and $create.ErrorCode -eq "1009S0003") {
        # Existing delivery defect (hifi section 7 E-21): the first package build on a fresh
        # storage root fails after the package is written, and an immediate retry still fails
        # (measured 2026-12-01). A retry after a short settle delay succeeds; C7 allows at most
        # one retry and the first failure is disclosed in the step note instead of being hidden.
        $retried = $true
        Start-Sleep -Seconds 120
        $create = Invoke-Call -StepId "T6.1-retry" -Method POST -Service "delivery" -Path "/api/v1/deliveries" -Subject $subjectR -Roles "requester" -Body $deliveryBody -IdempotencyKey ($script:RunId + "-delivery")
    }
    $deliveryNo = [string](Get-Field $create.Data "deliveryNo")
    $result = [string](Get-Field $create.Data "result")
    $t61Ok = (Test-HttpOk $create) -and ($deliveryNo -ne "") -and ($result -eq "SUCCESS")
    $deliveryNote = "fileId must exist in ctds.delivery.files and be bound to the product created in S4"
    if ($retried) { $deliveryNote = "first attempt failed with " + $firstErrorCode + " (existing defect E-21), one retry performed per C7" }
    Record-Step "T6.1" "request FILE delivery" "status=2xx, deliveryNo non-empty, result=SUCCESS" ("status=" + $create.Status + ", deliveryNo=" + $deliveryNo + ", result=" + $result) $t61Ok $create.ErrorCode $deliveryNote
    $script:Ctx["deliveryNo"] = $deliveryNo
    if (-not $t61Ok) { return }

    $package = Invoke-Call -StepId "T6.2" -Method GET -Service "delivery" -Path ("/api/v1/deliveries/" + $deliveryNo + "/package") -Subject $subjectR -Roles "requester" -Binary
    $sm3 = ""
    if ($package.Headers.ContainsKey("X-Ctds-Sm3")) { $sm3 = [string]$package.Headers["X-Ctds-Sm3"] }
    $length = $package.Bytes.Length
    $t62Ok = ($package.Status -eq 200) -and ($sm3 -ne "") -and ($length -gt 0)
    Record-Step "T6.2" "download encrypted package" "status=200, X-Ctds-Sm3 non-empty, byteLength>0" ("status=" + $package.Status + ", sm3=" + $sm3 + ", byteLength=" + $length) $t62Ok $package.ErrorCode
}

# ---------------------------------------------------------------- S7 metering and billing

function Invoke-S7 {
    Begin-Stage "S7" "Metering collection and billing"
    if (-not (Test-StageInputs -CheckId "S7-inputs" -Names @("subjectR", "contractNo"))) { return }
    $subjectR = [string]$script:Ctx["subjectR"]
    $contractNo = [string]$script:Ctx["contractNo"]
    $operator = "E2E-operator-" + $script:RunId

    $collect = Invoke-Call -StepId "T7.1" -Method POST -Service "metering" -Path "/api/v1/metering/collect" -Subject $operator -Roles "admin"
    $collectedTotal = [string](Get-Field $collect.Data "collectedTotal")
    $collectedValue = 0
    $parsed = [int]::TryParse($collectedTotal, [ref]$collectedValue)
    $t71Ok = (Test-HttpOk $collect) -and $parsed -and ($collectedValue -ge 1)
    Record-Step "T7.1" "collect metering flows" "status=2xx, collectedTotal>=1" ("status=" + $collect.Status + ", collectedTotal=" + $collectedTotal) $t71Ok $collect.ErrorCode "collection only reads FILE or SANDBOX_EXPORT deliveries with result SUCCESS"
    if (-not $t71Ok) { return }

    $flows = Invoke-Call -StepId "T7.2" -Method GET -Service "metering" -Path ("/api/v1/metering/contracts/" + $contractNo + "/flows") -Subject $subjectR -Roles "requester"
    $items = Get-Field $flows.Data "items"
    $itemCount = 0
    if ($null -ne $items) { $itemCount = @($items).Count }
    $t72Ok = (Test-HttpOk $flows) -and ($itemCount -ge 1)
    Record-Step "T7.2" "read contract metering flows" "status=2xx, items non-empty" ("status=" + $flows.Status + ", items=" + $itemCount) $t72Ok $flows.ErrorCode
    if (-not $t72Ok) { return }

    $period = (Get-Date).ToString("yyyy-MM")
    $outbill = Invoke-Call -StepId "T7.3" -Method POST -Service "metering" -Path "/api/v1/billing/bills" -Subject $operator -Roles "admin" -Body @{ contractNo = $contractNo; period = $period }
    $billNo = [string](Get-Field $outbill.Data "billNo")
    $billStatus = [string](Get-Field $outbill.Data "status")
    $billDetails = Get-Field $outbill.Data "details"
    $detailCount = 0
    if ($null -ne $billDetails) { $detailCount = @($billDetails).Count }
    $t73Ok = (Test-HttpOk $outbill) -and ($billNo -ne "") -and ($billStatus -eq "ISSUED") -and ($detailCount -ge 1)
    Record-Step "T7.3" "issue bill for current period" "status=2xx, billNo non-empty, status=ISSUED, details non-empty" ("status=" + $outbill.Status + ", billNo=" + $billNo + ", billStatus=" + $billStatus + ", details=" + $detailCount) $t73Ok $outbill.ErrorCode "409 1011C0010 means the same contract and period were already billed"
    $script:Ctx["billNo"] = $billNo
    if (-not $t73Ok) { return }

    $confirm = Invoke-Call -StepId "T7.4" -Method POST -Service "metering" -Path ("/api/v1/billing/bills/" + $billNo + "/confirm") -Subject $operator -Roles "admin"
    $confirmedStatus = [string](Get-Field $confirm.Data "status")
    $t74Ok = (Test-HttpOk $confirm) -and ($confirmedStatus -eq "CONFIRMED")
    Record-Step "T7.4" "confirm bill" "status=2xx, status=CONFIRMED" ("status=" + $confirm.Status + ", billStatus=" + $confirmedStatus) $t74Ok $confirm.ErrorCode
}

# ---------------------------------------------------------------- S8 evidence

function Invoke-S8 {
    Begin-Stage "S8" "Evidence records verification"
    if (-not (Test-StageInputs -CheckId "S8-inputs" -Names @("contractNo", "deliveryNo"))) { return }
    $contractNo = [string]$script:Ctx["contractNo"]
    $deliveryNo = [string]$script:Ctx["deliveryNo"]
    $auditor = "E2E-auditor-" + $script:RunId

    # Automatic instrumentation keys the contract stage by contract number and the delivery
    # stage by delivery number, so both business numbers are queried (hifi section 7 E-12).
    $contractRecords = Invoke-Call -StepId "T8.1-contract" -Method GET -Service "evidence" -Path ("/api/v1/evidence/records?businessNo=" + $contractNo + "&pageSize=50") -Subject $auditor -Roles "admin"
    $deliveryRecords = Invoke-Call -StepId "T8.1-delivery" -Method GET -Service "evidence" -Path ("/api/v1/evidence/records?businessNo=" + $deliveryNo + "&pageSize=50") -Subject $auditor -Roles "admin"

    $contractEffective = 0
    $deliveryCreated = 0
    $evidenceNumbers = New-Object System.Collections.Generic.List[string]
    foreach ($response in @($contractRecords, $deliveryRecords)) {
        $rows = Get-Field $response.Data "list"
        if ($null -eq $rows) { continue }
        foreach ($row in $rows) {
            $operation = [string](Get-Field $row "operationType")
            if ($operation -eq "CONTRACT_EFFECTIVE") { $contractEffective = $contractEffective + 1 }
            if ($operation -eq "DELIVERY_CREATED") { $deliveryCreated = $deliveryCreated + 1 }
            $evidenceNo = [string](Get-Field $row "evidenceNo")
            if ($evidenceNo -ne "" -and ($operation -eq "CONTRACT_EFFECTIVE" -or $operation -eq "DELIVERY_CREATED")) {
                if (-not $evidenceNumbers.Contains($evidenceNo)) { $evidenceNumbers.Add($evidenceNo) }
            }
        }
    }
    $t81Ok = (Test-HttpOk $contractRecords) -and (Test-HttpOk $deliveryRecords) -and ($contractEffective -ge 1) -and ($deliveryCreated -ge 1)
    Record-Step "T8.1" "query evidence records by contract number and delivery number" "status=2xx both, CONTRACT_EFFECTIVE>=1 and DELIVERY_CREATED>=1" ("contractStatus=" + $contractRecords.Status + ", deliveryStatus=" + $deliveryRecords.Status + ", contractEffective=" + $contractEffective + ", deliveryCreated=" + $deliveryCreated) $t81Ok $contractRecords.ErrorCode "records are written by automatic instrumentation; the script never writes evidence"
    if (-not $t81Ok) { return }

    $allPass = $true
    $conclusions = New-Object System.Collections.Generic.List[string]
    foreach ($evidenceNo in $evidenceNumbers) {
        $verify = Invoke-Call -StepId ("T8.2-" + $evidenceNo) -Method POST -Service "evidence" -Path ("/api/v1/evidence/records/" + $evidenceNo + "/verify") -Subject $auditor -Roles "admin"
        $conclusion = [string](Get-Field $verify.Data "conclusion")
        $conclusions.Add($evidenceNo + "=" + $conclusion)
        if ($conclusion -ne "PASS") { $allPass = $false }
    }
    $t82Ok = ($evidenceNumbers.Count -ge 1) -and $allPass
    $script:Ctx["evidenceNo"] = ($evidenceNumbers -join ",")
    Record-Step "T8.2" "verify each evidence record" "every conclusion=PASS" ($conclusions -join "; ") $t82Ok "" "NOT_ON_CHAIN or MISMATCH is reported honestly and never cached as PASS"
}

# ---------------------------------------------------------------- G1 gateway

function Invoke-G1 {
    Begin-Stage "G1" "Gateway data product fetch (optional)"
    if (-not (Test-StageInputs -CheckId "G1-inputs" -Names @("subjectR", "contractNo", "productId"))) { return }
    $subjectR = [string]$script:Ctx["subjectR"]
    $contractNo = [string]$script:Ctx["contractNo"]
    $productId = [string]$script:Ctx["productId"]
    $call = Invoke-Call -StepId "TG1.1" -Method GET -Service "gateway" -Path ("/api/v1/data-products/" + $productId) -Subject $subjectR -ContractNoHeader $contractNo -PurposeHeader "E2E core chain verification"
    if ($call.Status -eq 401 -or $call.Status -eq 403) {
        Record-Skip "TG1.1" "gateway product fetch" ("gateway auth gate rejected service identity headers (status=" + $call.Status + ", hifi section 7 E-2)")
        return
    }
    $tG1Ok = ($call.Status -eq 200) -and ($call.Code -eq "0" -or $call.Code -eq "")
    Record-Step "TG1.1" "gateway product fetch" "status=200 with product payload" ("status=" + $call.Status + ", code=" + $call.Code) $tG1Ok $call.ErrorCode "gateway delivery surface only routes /api/v1/data-products/** into the decision chain"
}

# ---------------------------------------------------------------- artifacts

function Write-Artifacts {
    Save-State
    $finishedAt = (Get-Date)
    $verdict = "PASS"
    if ($script:Failed) { $verdict = "FAIL" }

    $summaryStages = New-Object System.Collections.Generic.List[object]
    foreach ($stage in $script:Stages) {
        $steps = New-Object System.Collections.Generic.List[object]
        foreach ($step in $stage.steps) {
            $steps.Add([ordered]@{
                id         = $step.id
                ok         = $step.ok
                skipped    = $step.skipped
                registered = $step.registered
                expected   = $step.expected
                actual     = $step.actual
                errorCode  = $step.errorCode
                note       = $step.note
            })
        }
        $summaryStages.Add([ordered]@{ id = $stage.id; name = $stage.name; ok = $stage.ok; steps = $steps })
    }
    $summary = [ordered]@{
        runId      = $script:RunId
        startedAt  = $script:StartedAt.ToString("o")
        finishedAt = $finishedAt.ToString("o")
        verdict    = $verdict
        stage      = $script:Stage
        stages     = $summaryStages
        identifiers = [ordered]@{
            subjectProvider = $script:Ctx["subjectP"]
            subjectRequester = $script:Ctx["subjectR"]
            didProvider     = $script:Ctx["didP"]
            didRequester    = $script:Ctx["didR"]
            connectorNo     = $script:Ctx["connectorNo"]
            spaceId         = $script:Ctx["spaceId"]
            datasetId       = $script:Ctx["datasetId"]
            productId       = $script:Ctx["productId"]
            templateNo      = $script:Ctx["templateNo"]
            orderNo         = $script:Ctx["orderNo"]
            contractNo      = $script:Ctx["contractNo"]
            deliveryNo      = $script:Ctx["deliveryNo"]
            billNo          = $script:Ctx["billNo"]
            evidenceNo      = $script:Ctx["evidenceNo"]
        }
    }
    # Artifacts carry the stage suffix so per-stage runs never overwrite each other's evidence.
    $summaryPath = Join-Path $script:ReportDir ("summary-" + $script:Stage + ".json")
    Write-TextFile -Path $summaryPath -Text ($summary | ConvertTo-Json -Depth 10)

    $callsPath = Join-Path $script:ReportDir ("calls-" + $script:Stage + ".jsonl")
    $callLines = New-Object System.Collections.Generic.List[string]
    foreach ($call in $script:Calls) { $callLines.Add(($call | ConvertTo-Json -Compress)) }
    Write-TextFile -Path $callsPath -Text ($callLines -join "`r`n")

    $md = New-Object System.Collections.Generic.List[string]
    $md.Add("# C-TDS Core Chain E2E Report (WBS-4.1.1)")
    $md.Add("")
    $md.Add("- Run ID: " + $script:RunId)
    $md.Add("- Stage scope: " + $script:Stage)
    $md.Add("- Started: " + $script:StartedAt.ToString("yyyy-MM-dd HH:mm:ss"))
    $md.Add("- Finished: " + $finishedAt.ToString("yyyy-MM-dd HH:mm:ss"))
    $md.Add("- Verdict: **" + $verdict + "**")
    $targets = New-Object System.Collections.Generic.List[string]
    foreach ($name in ($script:BaseUrls.Keys | Sort-Object)) { $targets.Add($name + "=" + $script:BaseUrls[$name]) }
    $md.Add("- Targets: " + ($targets -join ", "))
    $md.Add("- Data scope: the script never inspects schemas; run it against dedicated E2E schemas (ctds_e2e_*) only")
    $md.Add("")
    $md.Add("## 1. Stage verdicts")
    $md.Add("")
    $md.Add("| Stage | Name | Verdict | PASS | FAIL | SKIP | REG |")
    $md.Add("| --- | --- | --- | --- | --- | --- | --- |")
    foreach ($stage in $script:Stages) {
        $stagePass = 0
        $stageFail = 0
        $stageSkip = 0
        $stageReg = 0
        foreach ($step in $stage.steps) {
            if ($step.registered) { $stageReg = $stageReg + 1 }
            elseif ($step.skipped) { $stageSkip = $stageSkip + 1 }
            elseif ($step.ok) { $stagePass = $stagePass + 1 }
            else { $stageFail = $stageFail + 1 }
        }
        $md.Add("| " + $stage.id + " | " + $stage.name + " | " + (Get-VerdictText $stage.ok) + " | " + $stagePass + " | " + $stageFail + " | " + $stageSkip + " | " + $stageReg + " |")
    }
    $md.Add("")
    $md.Add("## 2. Step detail")
    $md.Add("")
    $md.Add("| Step | Check | Verdict | Expected | Actual | Error code | Note |")
    $md.Add("| --- | --- | --- | --- | --- | --- | --- |")
    foreach ($stage in $script:Stages) {
        foreach ($step in $stage.steps) {
            $stepVerdict = "PASS"
            if ($step.registered) { $stepVerdict = "REG" }
            elseif ($step.skipped) { $stepVerdict = "SKIP" }
            elseif (-not $step.ok) { $stepVerdict = "FAIL" }
            $md.Add("| " + $step.id + " | " + $step.name + " | " + $stepVerdict + " | " + $step.expected + " | " + $step.actual + " | " + $step.errorCode + " | " + $step.note + " |")
        }
    }
    $md.Add("")
    $md.Add("## 3. Business identifier chain")
    $md.Add("")
    $md.Add("- Provider subject: " + $script:Ctx["subjectP"])
    $md.Add("- Requester subject: " + $script:Ctx["subjectR"])
    $md.Add("- Provider DID: " + $script:Ctx["didP"])
    $md.Add("- Requester DID: " + $script:Ctx["didR"])
    $md.Add("- Connector number: " + $script:Ctx["connectorNo"])
    $md.Add("- Space id: " + $script:Ctx["spaceId"])
    $md.Add("- Dataset id: " + $script:Ctx["datasetId"])
    $md.Add("- Product id: " + $script:Ctx["productId"])
    $md.Add("- Template number: " + $script:Ctx["templateNo"])
    $md.Add("- Order number: " + $script:Ctx["orderNo"])
    $md.Add("- Contract number: " + $script:Ctx["contractNo"])
    $md.Add("- Delivery number: " + $script:Ctx["deliveryNo"])
    $md.Add("- Bill number: " + $script:Ctx["billNo"])
    $md.Add("- Evidence numbers: " + $script:Ctx["evidenceNo"])
    $md.Add("")
    $md.Add("## 4. Manual-node substitutions (demo period)")
    $md.Add("")
    $md.Add("- T1.5 subject review approval is executed by the script with the reviewer role; it stands in for the manual review node and is never presented as a human decision.")
    $md.Add("- T2.5 connector verification is executed by the script with the operator role; it stands in for the manual verification node.")
    $md.Add("")
    $md.Add("## 5. Skipped items and honest boundaries")
    $md.Add("")
    $md.Add("- G1 is skipped when the gateway JWT gate rejects service identity headers (registered as E-2, never faked).")
    $md.Add("- D1 delivery-completion has no endpoint: the SUCCESS result of the create call is the completion verdict.")
    $md.Add("- Policy binding has no dedicated endpoint: strategy clause values travel with the order (registered as E-0).")
    $md.Add("- Metering only reads FILE or SANDBOX_EXPORT deliveries, so the chain uses FILE delivery.")
    $md.Add("- Contract calls carry the provider role code for both parties: the contract domain maps only provider/admin roles to contract.deal, so the role is a permission bundle and not the contractual party (registered as E-23).")
    $md.Add("- The product uses the PER_CALL tier with priceAmount 1.00: a FREE product is refused at out-billing time with 1011C0015 (registered as E-11, pending confirmation).")
    $md.Add("- A per-stage run depends on state.json from the same RunId; when an identifier is missing the run stops with a readable FAIL and exit code 2 instead of a crash.")
    $md.Add("- KeepGoing continues across stages only; inside a stage the first failed assertion still stops that stage.")
    $md.Add("- Replaying S1 on an already onboarded RunId is not covered by the measured evidence (registered as E-25); replay S6/S8 is covered by the idempotency checks.")
    $md.Add("")
    $md.Add("## 6. How to read")
    $md.Add("")
    $md.Add("Section 2 lists one row per assertion: expected versus actual. A run is green only when no row is FAIL. REG rows are precheck registration notes (no measured assertion) and are excluded from the PASS count; SKIP rows are items the run could not verify and are registered in hifi section 7 instead of being reported as PASS. Machine-readable evidence is in summary.json (each step carries ok/skipped/registered); per-call audit is in calls.jsonl (no request bodies, no personal data).")
    $md.Add("")
    $reportPath = Join-Path $script:ReportDir ("report-" + $script:Stage + ".md")
    Set-Content -Path $reportPath -Value $md -Encoding UTF8

    Write-Host ("[E2E] verdict={0}" -f $verdict)
    Write-Host ("[E2E] report: " + $reportPath)
    Write-Host ("[E2E] summary: " + $summaryPath)
    Write-Host ("[E2E] calls: " + $callsPath)
}

# ---------------------------------------------------------------- main

Initialize-Run

if ($script:Stage -eq "all" -or $script:Stage -eq "precheck") { Invoke-Precheck }

if (-not $script:Aborted -and -not $script:PrecheckFailed) {
    if ($script:Stage -eq "all" -or $script:Stage -eq "s1") { Invoke-S1 }
    if (-not $script:Aborted -and ($script:Stage -eq "all" -or $script:Stage -eq "s2")) { Invoke-S2 }
    if (-not $script:Aborted -and ($script:Stage -eq "all" -or $script:Stage -eq "s3")) { Invoke-S3 }
    if (-not $script:Aborted -and ($script:Stage -eq "all" -or $script:Stage -eq "s4")) { Invoke-S4 }
    if (-not $script:Aborted -and ($script:Stage -eq "all" -or $script:Stage -eq "s5")) { Invoke-S5 }
    if (-not $script:Aborted -and ($script:Stage -eq "all" -or $script:Stage -eq "s6")) { Invoke-S6 }
    if (-not $script:Aborted -and ($script:Stage -eq "all" -or $script:Stage -eq "s7")) { Invoke-S7 }
    if (-not $script:Aborted -and ($script:Stage -eq "all" -or $script:Stage -eq "s8")) { Invoke-S8 }
    if (-not $script:Aborted -and ($script:Stage -eq "all" -or $script:Stage -eq "g1")) { Invoke-G1 }
}

Write-Artifacts

if ($script:PrecheckFailed) { exit 2 }
if ($script:Failed) { exit 1 }
exit 0
