# C-TDS gate runner selftest (DB-07 + ADR-018；历史条目 WBS-2.2.7 编号保留原文).
# Purpose: prove - reproducibly and in seconds, not by a one-off manual probe - that the runner
# really keeps its robustness promises:
#   S1 untracked locked file      -> SKIP row, later stages still run, report produced, exit 0
#   S2 git-TRACKED locked file    -> ERROR row, exit 2 (a committed file must never silently escape)
#   S3 invalid JAVA_HOME          -> ERROR rows + exit 2, plus a REVERSE PROBE (same fixture, toolchain
#                                    stages off -> exit 0) proving the ERROR comes from the injected fault
#   S4 unwritable report path     -> ERROR row + exit 2, and the report is still printed to stdout
#   S5 exclude entry matching a git-tracked path -> ERROR row + exit 2 (the R1 machine guard)
#   S6 fake secret inside docs/logs/*.md -> FAIL row naming that file (the DB-16 regression anchor:
#                                    committed dev logs MUST be scanned again)
#   S7 a stage throwing (unreadable ADR file) -> the outer fallback records a runner ERROR row, the
#                                    report is STILL produced and the exit code is 2 (never 1)
#   S8 devLogNaming FAIL + invalid JAVA_HOME ERRORs coexist -> exit 1, verdict "RED (also ...)"
#                                    (the R2 anchor, DB-17 N1: a real red light must never be masked
#                                    by environment/config errors - now asserted on every run)
#   S9 Maven goals containing an illegal character -> that stage reports ERROR "NOT executed"
#                                    (the R5 anchor, DB-17 N2: a command is never launched from an
#                                    illegal config; regression of the allowlist order fails here)
#   S10 frontendTypeCheck wiring (config V1.3, 清债卡4) -> stub typecheck exit 1 = FAIL/RED/exit 1,
#                                    exit 0 = PASS/GREEN/exit 0 (red/green double probe: the npm-loop
#                                    stage is genuinely executed and a type failure can never be green)
#   S11 metric stages fail-visible (config V1.4, 清债卡1/DB-06) -> coverage/mutationTest/sast in a
#                                    bare fixture: FAIL/ERROR rows + verdict RED, NEVER a silent PASS;
#                                    coverage threshold-polarity probe (10% < 70% must FAIL); the probe
#                                    strips CI env vars (GITHUB_ACTIONS/CI) around its runner call
#                                    (DB-07 V5: the CI-env coverage deferral would turn it SKIP - the
#                                    deferral's three forms are anchored by S17 instead);
#                                    reverse probe (stages off) -> GREEN (fail-visible, not fail-silent)
#   S11b mvn nonzero-exit branch (清债卡1 复审尾巴) -> stub mvn exits 3 = coverage FAIL naming the
#                                    exit code (the threshold probe's exit-0 stub no longer covers
#                                    the "mvn exit != 0 -> FAIL" branch)
#   S11c sast engine unavailable (DB-07 V1.2 §3-ter) -> stub docker (writes stderr then exits 1):
#                                    sast ERROR row, report STILL written, exit 2, no runner-crash row
#                                    (regression anchor for the V4 first run where a bare
#                                    `docker image inspect 2>&1` aborted the whole gate under
#                                    $ErrorActionPreference=Stop and lost all evidence)
#   S12 mvn success-state log (DB-43 ①) -> stub mvn exit 0: compile PASS AND
#                                    %TEMP%\ctds-gate-compile-out.log EXISTS, carrying the
#                                    stage/command/exitCode summary + full original output
#                                    (structural fix of the "0-byte log" lesson: success is
#                                    evidenced too; the PASS report row keeps its original format)
#   S13 npm failure full-output log (DB-43 ③) -> stub npm exit 1: frontendTypeCheck FAIL, out.log
#                                    carries exitCode + stdout/stderr markers (the DB-44 "error
#                                    text unobtainable" loss scenario's positive anchor) and the
#                                    report FAIL row carries the full-output path
#   S14 timeout process-tree cleanup (DB-43 Q1-A / 跟踪-23) -> stub mvn starts a grandchild then
#                                    hangs with timeoutSeconds=2: FAIL "timed out", out.log
#                                    "(TIMED OUT)", grandchild PID GONE (taskkill /T; the old
#                                    Kill()-only behaviour leaves the grandchild alive = red)
#   S15 gateSelfTest executor wiring (DB-07 编排师裁定 C, config V1.8) -> fixture with
#                                    gateSelfTest.enabled=true + a stub selftest script: exit 0 =
#                                    gateSelfTest PASS row + exit 0 (PASS detail carries the parsed
#                                    "SELFTEST PASS - N assertion(s)" summary), a spaced-path stub
#                                    (tool under "scripts/gates dir/") anchors the -File quoting,
#                                    exit 1 = FAIL row + exit 1 (self-check FAILED + full-output
#                                    path), a hanging stub with timeoutSeconds=2 = FAIL "timed out
#                                    after 2s" (executor timeout branch), exit 2 = ERROR row + exit 2
#                                    (harness error, not a code verdict), missing tool = ERROR row +
#                                    exit 2; PASS probes also anchor the first-stage row order, and a
#                                    closing guard scan asserts every non-S15 fixture config keeps the
#                                    stage disabled (recursion guard as a machine check). The recursion
#                                    guard (fixtures force the stage off) is what makes a stub - not the
#                                    real selftest - the right probe here; the real chain is covered
#                                    by the standalone baseline run and the post-enable full gate (V3).
#   S16 short-form 8.3 RepoRoot     -> same fixture content as S6, but the runner is invoked with the
#                                    repo root in 8.3 short form (CI's %TEMP% is a short path): the
#                                    scan-hit row must STILL be repo-relative - the entry point must
#                                    expand the root to its long form (run-3 evidence: cmd "cd" does
#                                    not expand short names; the fix is Get-Item -LiteralPath)
#   S17 CI coverage threshold deferral (DB-07 V5, config V1.11, ADR-018 V1.8) -> stub mvn (exit 0 +
#                                    writes a 45% jacoco.xml) + stub docker (exit 1 = no daemon /
#                                    prints linux = usable; prepended fixture bin shadows any real
#                                    tools): CI env + no Linux Docker = coverage SKIP row carrying the
#                                    MEASURED value + deferral reason + exit 0/GREEN; local env + no
#                                    Docker = FAIL row + exit 1/RED with NO deferral text (local
#                                    verdict semantics unchanged); CI + Linux Docker = FAIL row +
#                                    exit 1 (no deferral when a real verdict is measurable)
#   S18 detached stage-process sweep (DB-45, 卡2a Q3-A, ADR-018 V1.9) -> stub mvn starts a middle
#                                    JVM (Middle.java, maven-JVM stand-in) which spawns a DETACHED
#                                    grandchild JVM (Boot.java, surefire-booter stand-in: its cmdline
#                                    carries <RepoRoot>\target\surefire\classes = the double feature)
#                                    and exits; compile timeoutSeconds=2 -> the runner times out and
#                                    must sweep the detached grandchild (taskkill /T misses it: the
#                                    middle layer already exited, so the grandchild is outside the
#                                    parent-child snapshot - the 2026-10-16 cascade false-red form).
#                                    Reverse probe: a bystander node whose cmdline carries RepoRoot
#                                    but NOT the surefire segment must SURVIVE (narrow match, no
#                                    collateral). The selftest kills any surviving stub itself so a
#                                    run never leaks an orphan process (S14 precedent). Red-phase
#                                    evidence (old runner: grandchild survives AND hangs the runner
#                                    on the inherited stdout pipe) is taken by a one-off script and
#                                    archived under build-output/ - see the S18 block comment.
#                                   卡2b N1/N4: a SECOND bystander (node, cmdline carries RepoRoot AND
#                                    \target\surefire\) is started BEFORE the runner -> it must SURVIVE
#                                    the sweep (pre-existing snapshot + creation-time window; old
#                                    runner killed it = red archive); S18 fixture config now uses
#                                    $realJavaHome18 (the old code passed the not-yet-defined
#                                    $realJavaHome, i.e. an empty javaHome on machines without env).
#   S19 config visibility (卡2b B4/B10) -> S19-a: fixture config with stages.structureCheck removed ->
#                                    config.stages.structureCheck ERROR + "missing stage section" +
#                                    exit 2 + report still written; S19-b: ordinary fixture (many
#                                    stages disabled WITHOUT a PENDING status) -> frontendTest.disabled
#                                    SKIP + "visible by policy" + exit 0/GREEN.
#   S20 stale jacoco.exec pre-clean (DB-144, config V1.14, ADR-018 V1.12) -> fixture carries a TRUNCATED
#                                    target/jacoco.exec (the 2026-12-01 timeout kill left one behind;
#                                    the next run's jacoco:report failed with "Unknown block type 0" =
#                                    deterministic RED with no code change). Stub mvn exits 4 if that
#                                    file still exists when Maven starts (proving the pre-clean runs
#                                    BEFORE mvn); with the fix the stale file is gone -> exit 0 +
#                                    coverage PASS + numeric branch reached. Unfixed runner = stub exit
#                                    4 = FAIL row -> this scenario fails (red-phase anchor).
#   S21 benchmark out of the normal surface (DB-145, config V1.16, ADR-018 V1.14) -> 墙钟性能基准
#                                    CatalogSemanticSearchBenchmarkIntegrationTest（快态 P95 106ms / 慢态
#                                    1354~1440ms，阈值 500ms）必须：① 配置登记 stages.benchmark
#                                    （enabled=false + status=PENDING-MANUAL，缺段即 fail-closed）；
#                                    ② 该类挂 @EnabledIfSystemProperty(named="ctds.bench", matches="true")
#                                    显式开关（默认不进 mvn test）；③ 强度常量 500 / 10000 / 50 原样保留
#                                    （防"移出常态面"被偷换成"放宽阈值"）；④ 门禁报告出 benchmark PENDING
#                                    可见行且 GREEN 语义不变（不静默消失）。红相 = 旧树（无开关/无登记）
#                                    下 ①②③④ 断言失败——本探针即"不得静默移除基准"的机器锚。
#   Opening self-heal sweep (卡2b N5) -> before S1, Remove-StaleSelftestProcesses kills leftovers whose
#                                    cmdline carries ctds-gates-selftest- AND \target\surefire\ (ancestor
#                                    chain excluded, best-effort); concurrent selftest runs are NOT
#                                    supported (honest boundary).
# How: every scenario builds a hermetic fixture repo under %TEMP% (git init + git add, cheap stages
# only), generates its config FROM THE REAL gates-config.json (so the real exclude list is what gets
# exercised), runs scripts/gates/run-gates.ps1 against it and asserts on the report file / stdout /
# exit code. Nothing outside %TEMP% is touched; the fixtures are deleted when all scenarios pass.
# DB-07 (config V1.8): every fixture FORCES gateSelfTest off (recursion guard - with the stage
# enabled in the real config, a fixture inheriting it would make the runner invoke selftest again,
# forever); S15 is the only scenario that turns it back on, with a stub in place of the real script.
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\gates\selftest.ps1 [-KeepFixture]
# Exit codes: 0 = all scenarios passed, 1 = assertion failure, 2 = harness error (fixture/env problem).
param(
    [switch]$KeepFixture
)
$ErrorActionPreference = "Continue"
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$scriptDir = $PSScriptRoot
$runner = Join-Path $scriptDir "run-gates.ps1"
$realConfig = Join-Path $scriptDir "gates-config.json"
$script:assertions = 0
$script:failures = 0

function Assert-True([bool]$condition, [string]$label) {
    $script:assertions++
    if ($condition) { Write-Output ("    [ok]   " + $label) }
    else { $script:failures++; Write-Output ("    [FAIL] " + $label) }
}
function Assert-Contains([string]$text, [string]$needle, [string]$label) {
    if ($text -eq $null) { $text = "" }
    Assert-True ($text.Contains($needle)) ($label + "  <expected: " + $needle + ">")
}
function Assert-NotContains([string]$text, [string]$needle, [string]$label) {
    if ($text -eq $null) { $text = "" }
    Assert-True (-not $text.Contains($needle)) ($label + "  <must not contain: " + $needle + ">")
}
function Read-Report([string]$path) {
    if (-not (Test-Path $path)) { return "" }
    return [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
}

# ---------- fixture helpers ----------
function New-Fixture([string]$name) {
    $dir = Join-Path $script:workDir ("fixture-" + $name)
    foreach ($sub in @("", "docs", "docs\adr", "docs\logs", "src")) {
        $p = $dir
        if ($sub -ne "") { $p = Join-Path $dir $sub }
        if (-not (Test-Path $p)) { New-Item -ItemType Directory -Path $p -Force | Out-Null }
    }
    [System.IO.File]::WriteAllText((Join-Path $dir "AGENTS.md"), "# fixture AGENTS (selftest)" + [Environment]::NewLine, $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $dir "README.md"), "# fixture README (selftest)" + [Environment]::NewLine, $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $dir ".gitignore"), "node_modules/" + [Environment]::NewLine, $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $dir "docs\03-charter.md"), "# fixture charter" + [Environment]::NewLine, $utf8NoBom)
    $adrFields = "背景 决策 理由 备选 业务影响说明 影响范围 可替换性"
    [System.IO.File]::WriteAllText((Join-Path $dir "docs\adr\ADR-001-fixture.md"), ("# ADR-001 fixture - " + $adrFields) + [Environment]::NewLine, $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $dir "docs\logs\Ctds-fixture-26-01-01-0000.md"), "# fixture dev log" + [Environment]::NewLine, $utf8NoBom)
    return $dir
}
function Initialize-FixtureGit([string]$dir) {
    & git -C $dir init --quiet 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { throw ("fixture git init failed in " + $dir) }
    & git -C $dir add -A 2>$null | Out-Null
    if ($LASTEXITCODE -ne 0) { throw ("fixture git add failed in " + $dir) }
}
function Set-StageEnabled($cfgObj, [string]$stageName, [bool]$enabled) {
    $prop = $cfgObj.stages.PSObject.Properties[$stageName]
    if (-not $prop) { throw ("stage not found in gates-config.json: " + $stageName) }
    $prop.Value.enabled = $enabled
}
# Cheap config = the REAL config with only the toolchain/frontend stages switched off (they need a real
# project and minutes). Optionally force the three Maven stages on (S3) and/or inject extra excludes (S5).
function New-FixtureConfig([string]$dir, [string]$fileName, [bool]$mavenStages, [string]$javaHome, [string[]]$extraExclude) {
    $cfgText = [System.IO.File]::ReadAllText($realConfig, [System.Text.Encoding]::UTF8)
    $cfgObj = ConvertFrom-Json -InputObject $cfgText
    foreach ($n in @("compile", "lint", "unitTest", "frontendTypeCheck", "frontendLint", "frontendTest", "frontendE2E", "coverage", "mutationTest", "sast")) { Set-StageEnabled $cfgObj $n $false }
    # DB-07（编排师裁定 C，config V1.8）：fixture 一律强制 gateSelfTest 关闭——真实 config 翻位
    # （enabled=true）后 fixture 不再继承 true，杜绝"门禁→selftest→fixture 门禁→selftest"无限递归；
    # S15 在自己的 fixture 里显式改回 true 并配 stub selftest，验证执行器接线（递归守卫正面锚）。
    # 同步补回 status:PENDING-SELFTEST：真实 config 启用时已按 ADR-018 V1.4 先例移除该字段
    # （coverage/mutationTest/sast 等同径），而 PENDING 循环要求 enabled=false 且 status 形如
    # PENDING* 才出可见行——fixture 须显式重建"关闭态"才能演练 S1 的"关闭态可见性"锚。
    Set-StageEnabled $cfgObj "gateSelfTest" $false
    # 补属性再设值（同 S14 timeoutSeconds 模式）：ConvertFrom-Json 对象直接赋不存在的属性在 PS 5.1 抛错
    Add-Member -InputObject $cfgObj.stages.gateSelfTest -MemberType NoteProperty -Name status -Value "PENDING-SELFTEST" -Force
    if ($mavenStages) {
        foreach ($n in @("compile", "lint", "unitTest")) { Set-StageEnabled $cfgObj $n $true }
        $cfgObj.toolchain.javaHome = $javaHome
    }
    if ($extraExclude -and $extraExclude.Count -gt 0) { $cfgObj.secretsExcludePaths = @($cfgObj.secretsExcludePaths) + $extraExclude }
    $path = Join-Path $dir $fileName
    [System.IO.File]::WriteAllText($path, ($cfgObj | ConvertTo-Json -Depth 10), $utf8NoBom)
    return $path
}
function Invoke-Runner([string]$repo, [string]$cfgPath, [string]$reportPath, [string]$scenario, [switch]$detached) {
    $outFile = Join-Path $script:workDir ($scenario + ".out.txt")
    $runnerArgs = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", $runner, "-RepoRoot", $repo, "-ConfigPath", $cfgPath, "-Scenario", $scenario)
    if ($reportPath -ne "") { $runnerArgs += @("-ReportPath", $reportPath) }
    if ($detached) {
        # S14 专用（DB-43）：超时注入的孙进程在旧实现下会幸存并继承本重定向句柄，
        # `& powershell *> $outFile` 将永远等不到 EOF（红相期挂起）。Start-Process +
        # WaitForExit 只等待直接子进程退出；不重定向 std（S14 断言全在报告文件上，
        # 运行器正常路径对 stdout 零输出）——带 -RedirectStandardOutput 时
        # Start-Process -PassThru 的 ExitCode 不刷新（已实测复证），故此处不重定向。
        # Start-Process 不会自动给含空格的参数加引号，这里逐元素补齐。
        $quoted = @()
        foreach ($a in $runnerArgs) { if ($a -match '\s') { $quoted += ('"' + $a + '"') } else { $quoted += $a } }
        $sp = Start-Process -FilePath "powershell" -ArgumentList $quoted -WindowStyle Hidden -PassThru
        $sp.WaitForExit()
        $code = $sp.ExitCode
    } else {
        & powershell @runnerArgs *> $outFile
        $code = $LASTEXITCODE
    }
    $text = ""
    if (Test-Path $outFile) { try { $text = Get-Content -Path $outFile -Raw } catch { $text = "" } }
    return [pscustomobject]@{ ExitCode = $code; Stdout = $text }
}

# ---------- 卡2b N5：开场自愈清扫（外部中断遗留的 selftest 孙进程） ----------
# 背景：selftest 被外部中断（关闭窗口 / 杀父进程）时，fixture 内脱缰的 surefire 形态进程可能存活；
# 旧实现无兜底（2026-10-18 实证 PID 1052）。治疗 = 每次开场清扫：命令行同时含
# "ctds-gates-selftest-"（本 harness 的 fixture 工作目录前缀）与 "\target\surefire\"；沿
# ParentProcessId 上溯排除自身/祖先链（上限 64 层）；best-effort 强杀并返回清理计数。
# 诚实边界：并发 selftest 不受支持（可能互相清扫 Boot）；非 surefire 形态残留不在本卡范围。
function Remove-StaleSelftestProcesses() {
    $cleaned = 0
    try {
        $selfAndAncestors = New-Object System.Collections.Generic.HashSet[string]
        $walker = $PID
        $guard = 0
        while ($walker -and $walker -gt 0 -and $guard -lt 64) {
            $guard++
            $null = $selfAndAncestors.Add([string]$walker)
            $parentOf = $null
            try {
                $node = Get-CimInstance Win32_Process -Filter ("ProcessId = " + $walker) -ErrorAction SilentlyContinue
                if ($node) { $parentOf = $node.ParentProcessId }
            } catch { $parentOf = $null }
            if ($null -eq $parentOf -or $parentOf -le 0) { break }
            $walker = $parentOf
        }
        $stale = Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
            Where-Object {
                $_.CommandLine -ne $null -and
                $_.CommandLine -like '*ctds-gates-selftest-*' -and
                $_.CommandLine -like '*\target\surefire\*' -and
                (-not $selfAndAncestors.Contains([string]$_.ProcessId))
            }
        foreach ($victim in $stale) {
            try {
                $alive = Get-Process -Id $victim.ProcessId -ErrorAction SilentlyContinue
                if ($alive) {
                    Stop-Process -Id $victim.ProcessId -Force -ErrorAction SilentlyContinue
                    $cleaned++
                }
            } catch { }
        }
    } catch { }
    return $cleaned
}

# ================= harness =================
if (-not (Test-Path $runner)) { Write-Output ("[HARNESS-ERROR] runner not found: " + $runner); exit 2 }
if (-not (Test-Path $realConfig)) { Write-Output ("[HARNESS-ERROR] config not found: " + $realConfig); exit 2 }
if (-not (Get-Command git -ErrorAction SilentlyContinue)) { Write-Output "[HARNESS-ERROR] git not found on PATH (fixtures need a real index)"; exit 2 }
if (-not (Get-Command powershell -ErrorAction SilentlyContinue)) { Write-Output "[HARNESS-ERROR] powershell not found on PATH"; exit 2 }
$script:workDir = Join-Path $env:TEMP ("ctds-gates-selftest-" + (Get-Date -Format "yyyyMMdd-HHmmss"))
New-Item -ItemType Directory -Path $script:workDir -Force | Out-Null
# DB-43：%TEMP%\ctds-gate-<stage>-out.log 是固定名（= 最近一次该阶段运行，含 selftest fixture
# 运行——已知特性，README 变更条目有述）。开场统一清理：上一次运行（或上一次 selftest）的
# 残留会让本次"out.log 存在性"类断言假绿，故每次开场先清到白纸状态。
foreach ($stale in (Get-ChildItem $env:TEMP -Filter "ctds-gate-*-out.log" -ErrorAction SilentlyContinue)) {
    Remove-Item $stale.FullName -Force -ErrorAction SilentlyContinue
}
Write-Output ("C-TDS gate runner selftest - scenario workdir: " + $script:workDir)
Write-Output ("runner: " + $runner)

try {

# ---------- 卡2b N5：开场自愈清扫（workDir 创建后、场景前；清理数 > 0 时显式输出） ----------
$staleCleaned = Remove-StaleSelftestProcesses
if ($staleCleaned -gt 0) {
    Write-Output ("opening self-heal sweep: cleaned " + $staleCleaned + " stale selftest process(es)")
}

# ---------- S1: untracked locked file -> SKIP, gate not aborted ----------
Write-Output ""
Write-Output "S1 [untracked locked file] expect: SKIP row, later stages run, report produced, exit 0"
$fix = New-Fixture "s1"
Initialize-FixtureGit $fix
$untrackedLocked = Join-Path $fix "docs\zz-gate-lock-untracked.txt"
[System.IO.File]::WriteAllText($untrackedLocked, "selftest fixture: untracked and locked" + [Environment]::NewLine, $utf8NoBom)
$cfg = New-FixtureConfig $fix "cfg-s1.json" $false "" $null
$rep = Join-Path $script:workDir "s1-report.md"
$lockStream = [System.IO.File]::Open($untrackedLocked, 'Open', 'Read', 'None')
try {
    $r = Invoke-Runner $fix $cfg $rep "selftest-s1-untracked-locked"
    Assert-True ($r.ExitCode -eq 0) ("S1 exit code 0 (got " + $r.ExitCode + ")")
    $repText = Read-Report $rep
    Assert-Contains $repText "secretsScan.skipped" "S1 report carries the SKIP row"
    Assert-Contains $repText "zz-gate-lock-untracked.txt" "S1 the skipped file is named in the report"
    Assert-Contains $repText "| structureCheck | PASS |" "S1 later stages still ran (gate was NOT aborted)"
    Assert-Contains $repText "secretsScan.excludeGuard | PASS |" "S1 exclude guard ran and passed"
    Assert-Contains $repText "gateSelfTest | PENDING | PENDING-SELFTEST" "S1 fixture configs (gateSelfTest forced off by the recursion guard) still show the PENDING row"
    Assert-Contains $repText "-> GREEN" "S1 verdict GREEN"
    Assert-Contains $repText "- ExitCode: 0" "S1 report header declares exit code 0 (consistent with the process exit code)"
    Assert-Contains $repText "- Scenario: selftest-s1-untracked-locked" "S1 report records the Scenario label"
    Assert-Contains $repText "- ConfigSha256: " "S1 report records the config hash (third-party can re-verify)"
} finally { $lockStream.Close() }

# ---------- S2: git-tracked locked file -> ERROR (R3) ----------
Write-Output ""
Write-Output "S2 [git-tracked locked file] expect: ERROR row, exit 2 (committed files may never be skipped)"
$fix = New-Fixture "s2"
$trackedLocked = Join-Path $fix "docs\zz-gate-lock-tracked.txt"
[System.IO.File]::WriteAllText($trackedLocked, "selftest fixture: tracked and then locked" + [Environment]::NewLine, $utf8NoBom)
Initialize-FixtureGit $fix
$cfg = New-FixtureConfig $fix "cfg-s2.json" $false "" $null
$rep = Join-Path $script:workDir "s2-report.md"
$lockStream = [System.IO.File]::Open($trackedLocked, 'Open', 'Read', 'None')
try {
    $r = Invoke-Runner $fix $cfg $rep "selftest-s2-tracked-locked"
    Assert-True ($r.ExitCode -eq 2) ("S2 exit code 2 (got " + $r.ExitCode + ")")
    $repText = Read-Report $rep
    Assert-Contains $repText "secretsScan.unreadable | ERROR |" "S2 report carries an ERROR row for the unreadable committed file"
    Assert-Contains $repText "zz-gate-lock-tracked.txt" "S2 the blocked file is named in the report"
    Assert-NotContains $repText "secretsScan.skipped" "S2 a committed file must NOT be downgraded to SKIP"
    Assert-Contains $repText "-> ERROR" "S2 verdict ERROR"
} finally { $lockStream.Close() }

# ---------- S3: invalid JAVA_HOME -> ERROR/2, with reverse probe ----------
Write-Output ""
Write-Output "S3 [invalid JAVA_HOME] expect: ERROR rows, exit 2 + reverse probe (same fixture, stages off -> exit 0)"
$fix = New-Fixture "s3"
Initialize-FixtureGit $fix
$savedJavaHome = $env:JAVA_HOME
Remove-Item Env:JAVA_HOME -ErrorAction SilentlyContinue
try {
    $cfg = New-FixtureConfig $fix "cfg-s3-bad.json" $true (Join-Path $fix "no-such-jdk") $null
    $rep = Join-Path $script:workDir "s3-report.md"
    $r = Invoke-Runner $fix $cfg $rep "selftest-s3-invalid-java-home"
    Assert-True ($r.ExitCode -eq 2) ("S3 exit code 2 (got " + $r.ExitCode + ")")
    $repText = Read-Report $rep
    Assert-Contains $repText "| compile | ERROR |" "S3 compile stage reports ERROR"
    Assert-Contains $repText "JAVA_HOME not found" "S3 the ERROR names the actual cause"
    Assert-Contains $repText "-> ERROR (environment/config" "S3 verdict is an environment ERROR, not a code verdict"
    # 反向探针：同一 fixture、同一 harness，只把工具链阶段关掉 -> 必须 GREEN/0。
    # 若这里也失败，说明失败来自 harness/环境本身，而不是被注入的故障。
    $cfgControl = New-FixtureConfig $fix "cfg-s3-control.json" $false "" $null
    $repControl = Join-Path $script:workDir "s3-control-report.md"
    $rControl = Invoke-Runner $fix $cfgControl $repControl "selftest-s3-control-probe"
    Assert-True ($rControl.ExitCode -eq 0) ("S3 reverse probe exit code 0 (got " + $rControl.ExitCode + ")")
    Assert-Contains (Read-Report $repControl) "-> GREEN" "S3 reverse probe verdict GREEN (so the S3 ERROR is attributable to the injected fault)"
} finally {
    if ($savedJavaHome) { $env:JAVA_HOME = $savedJavaHome }
}

# ---------- S4: unwritable report path -> ERROR/2, report still printed ----------
Write-Output ""
Write-Output "S4 [unwritable report path] expect: ERROR row, exit 2, report still printed to stdout"
$fix = New-Fixture "s4"
Initialize-FixtureGit $fix
$cfg = New-FixtureConfig $fix "cfg-s4.json" $false "" $null
$badReport = Join-Path $fix "no-such-dir\gate-report.md"
$r = Invoke-Runner $fix $cfg $badReport "selftest-s4-unwritable-report"
Assert-True ($r.ExitCode -eq 2) ("S4 exit code 2 (got " + $r.ExitCode + ")")
Assert-Contains $r.Stdout "runner.reportPath | ERROR |" "S4 stdout report carries the ERROR row"
Assert-Contains $r.Stdout "- ExitCode: 2" "S4 the printed report declares the real exit code"
Assert-Contains $r.Stdout "[WARN] report could not be written" "S4 stdout warns that no report file exists"
Assert-True (-not (Test-Path $badReport)) "S4 no report file was produced (as expected)"

# ---------- S5: exclude entry hiding a git-tracked path -> ERROR (R1 guard) ----------
Write-Output ""
Write-Output "S5 [exclude entry hits a tracked path] expect: excludeGuard ERROR row, exit 2"
$fix = New-Fixture "s5"
Initialize-FixtureGit $fix
$cfg = New-FixtureConfig $fix "cfg-s5.json" $false "" @("docs/logs")
$rep = Join-Path $script:workDir "s5-report.md"
$r = Invoke-Runner $fix $cfg $rep "selftest-s5-exclude-hides-tracked"
Assert-True ($r.ExitCode -eq 2) ("S5 exit code 2 (got " + $r.ExitCode + ")")
$repText = Read-Report $rep
Assert-Contains $repText "secretsScan.excludeGuard | ERROR |" "S5 the guard refuses the exclude entry"
Assert-Contains $repText "hit git-TRACKED paths" "S5 the guard explains why"
Assert-Contains $repText "docs/logs/Ctds-fixture-26-01-01-0000.md" "S5 the guard names the file that would have escaped"
Assert-Contains $repText "-> ERROR" "S5 verdict ERROR"

# ---------- S6: a fake secret inside a committed dev log IS scanned (DB-16 regression anchor) ----------
Write-Output ""
Write-Output "S6 [fake secret in docs/logs] expect: FAIL row naming that file, exit 1 (committed dev logs are scanned)"
$fix = New-Fixture "s6"
$logFile = Join-Path $fix "docs\logs\Ctds-fixture-26-01-01-0000.md"
# 这份"假凭据"必须在运行时命中密钥规则，因此按片段拼装而不是整串写进源码——否则门禁会（正确地）
# 把 selftest.ps1 自己判为命中（2026-09-15 第 2 轮自查中确实发生过，即报告 gate-report-20260915-160629.md）。
$fakeCredentialLine = ('pass' + 'word = "Fixture' + 'NotAReal' + 'Secret01"')
[System.IO.File]::WriteAllText($logFile, ("# fixture dev log" + [Environment]::NewLine + $fakeCredentialLine + [Environment]::NewLine), $utf8NoBom)
Initialize-FixtureGit $fix
$cfg = New-FixtureConfig $fix "cfg-s6.json" $false "" $null
$rep = Join-Path $script:workDir "s6-report.md"
$r = Invoke-Runner $fix $cfg $rep "selftest-s6-devlog-scanned"
Assert-True ($r.ExitCode -eq 1) ("S6 exit code 1 (got " + $r.ExitCode + ")")
$repText = Read-Report $rep
Assert-Contains $repText "secretsScan | FAIL | Pattern hit in docs/logs/Ctds-fixture-26-01-01-0000.md" "S6 the committed dev log was actually scanned"
Assert-Contains $repText "-> RED" "S6 verdict RED"

# ---------- S16: short-form (8.3) RepoRoot -> relative paths still correct (DB-07 V4 复跑 3 取证修复锚) ----------
# CI 的 %TEMP% 本身是 8.3 短路径（C:\Users\RUNNER~1\...）：fixture 建于其下，runner 收到的
# -RepoRoot 是短路径，而 Get-ChildItem 返回长路径 FullName——入口必须把仓库根展开成长路径，
# 否则 Get-RelRepoPath 前缀剥离失配、走全路径兜底：入库文件被判"未入库"（S2 降级 SKIP）、
# 扫描命中路径不再是仓库相对路径（复跑 3 的 S2×4+S6×1 五断言失败；修复批 864f9d2 用的
# cmd /c "cd /d <短路径> && cd" 不展开短名——本地实测原样回显，改用 Get-Item -LiteralPath）。
# 本场景用短路径 RepoRoot 重放 S6 断言，把该类回归钉成机器断言。8.3 别名不可用的卷
# （8dot3name 关闭）下 %~sI 原样返回长路径——探针退化为长路径运行，不失真、不假绿。
Write-Output ""
Write-Output "S16 [short-form 8.3 RepoRoot] expect: scan hit row still repo-RELATIVE, exit 1"
$fix = New-Fixture "s16"
$logFile16 = Join-Path $fix "docs\logs\Ctds-fixture-26-01-01-0000.md"
# 同 S6：假凭据按片段拼装，避免门禁把 selftest.ps1 自己判为命中
$fakeCredentialLine16 = ('pass' + 'word = "Fixture' + 'NotAReal' + 'Secret01"')
[System.IO.File]::WriteAllText($logFile16, ("# fixture dev log" + [Environment]::NewLine + $fakeCredentialLine16 + [Environment]::NewLine), $utf8NoBom)
Initialize-FixtureGit $fix
$cfg16 = New-FixtureConfig $fix "cfg-s16.json" $false "" $null
$rep16 = Join-Path $script:workDir "s16-report.md"
$shortFix16 = $fix
try {
    $s16Short = ([string](cmd.exe /c ("for %I in (""" + $fix + """) do @echo %~sI"))).Trim()
    if ($s16Short -ne "" -and (Test-Path -LiteralPath $s16Short)) { $shortFix16 = $s16Short }
} catch { }
$r16 = Invoke-Runner $shortFix16 $cfg16 $rep16 "selftest-s16-short-repo-root"
Assert-True ($r16.ExitCode -eq 1) ("S16 exit code 1 (got " + $r16.ExitCode + ")")
$rep16Text = Read-Report $rep16
Assert-Contains $rep16Text "secretsScan | FAIL | Pattern hit in docs/logs/Ctds-fixture-26-01-01-0000.md" "S16 the scan hit is repo-RELATIVE even when RepoRoot was given in 8.3 short form"
Assert-Contains $rep16Text "-> RED" "S16 verdict RED"

# ---------- S17: CI coverage threshold deferral (DB-07 V5, config V1.11, ADR-018 V1.8) ----------
# 口径（门禁变更流程四件套齐备）：CI 环境且无 Linux 容器 Docker → coverage 阈值判定降级 SKIP
# （jacoco 照常执行、实测值如实入报告；CI 物理上测不出章程口径覆盖率——Testcontainers 集成测试
# 静默 skip，实证复跑 4 = overall 45.61% 对阈值 core>=80/overall>=70），权威判定面 = 有 Docker 的
# 本地门禁；本地无 Docker 维持 FAIL（可修复环境不开口子）；CI 有 Linux Docker 不降级。三探针全
# 密封：stub mvn.cmd（exit 0 + 写 45% jacoco.xml——模块名 fake 不在 coreModules，只触发 overall
# 判定）+ stub docker.cmd（exit 1 = 无 daemon / 输出 linux = 可用）；PATH 前插 fixture\bin 遮蔽
# 宿主机真 mvn/docker——本机 Docker 运行状态不影响探针。环境变量注入/恢复沿 S3（JAVA_HOME）先例；
# 收尾清理 %TEMP%\ctds-gate-coverage-out.log（探针 B/C 的 FAIL 落盘）——不留白纸外残留干扰后续场景。
Write-Output ""
Write-Output "S17 [CI coverage defer] expect: CI+no-docker = SKIP/exit 0; local+no-docker = FAIL/exit 1; CI+docker-linux = FAIL/exit 1"
$fix17 = New-Fixture "s17"
Initialize-FixtureGit $fix17
$binDir17 = Join-Path $fix17 "bin"
New-Item -ItemType Directory -Path $binDir17 -Force | Out-Null
$stubMvn17 = "@echo off" + [Environment]::NewLine +
    "mkdir `"%CD%\services\fake\target\site\jacoco`" 2>nul" + [Environment]::NewLine +
    ">`"%CD%\services\fake\target\site\jacoco\jacoco.xml`" echo ^<?xml version=`"1.0`" encoding=`"UTF-8`"?^>" + [Environment]::NewLine +
    ">>`"%CD%\services\fake\target\site\jacoco\jacoco.xml`" echo ^<report name=`"fake`"^>^<counter type=`"LINE`" missed=`"55`" covered=`"45`"/^>^</report^>" + [Environment]::NewLine +
    "exit /b 0" + [Environment]::NewLine
[System.IO.File]::WriteAllText((Join-Path $binDir17 "mvn.cmd"), $stubMvn17, $utf8NoBom)
$cfg17 = New-FixtureConfig $fix17 "cfg-s17.json" $false "" $null
$cfg17Obj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg17, [System.Text.Encoding]::UTF8))
$cfg17Obj.stages.coverage.enabled = $true
# javaHome 继承真实 config（与宿主机门禁同口径，前置探测必过）；stub 经 PATH 前插生效
[System.IO.File]::WriteAllText($cfg17, ($cfg17Obj | ConvertTo-Json -Depth 10), $utf8NoBom)
$s17Saved = @{ GH = $env:GITHUB_ACTIONS; CI = $env:CI; PATH = $env:PATH }
try {
    $env:PATH = $binDir17 + ";" + $s17Saved.PATH
    # 探针 A：CI 环境 + 无 Linux Docker（stub exit 1）→ SKIP / exit 0 / GREEN
    [System.IO.File]::WriteAllText((Join-Path $binDir17 "docker.cmd"), ("@echo off" + [Environment]::NewLine + "exit /b 1" + [Environment]::NewLine), $utf8NoBom)
    $env:GITHUB_ACTIONS = "true"
    $rep17a = Join-Path $script:workDir "s17-a-report.md"
    $r17a = Invoke-Runner $fix17 $cfg17 $rep17a "selftest-s17-ci-no-docker"
    Assert-True ($r17a.ExitCode -eq 0) ("S17-a exit code 0 (got " + $r17a.ExitCode + ")")
    $rep17aText = Read-Report $rep17a
    Assert-Contains $rep17aText "| coverage | SKIP |" "S17-a coverage verdict DEFERRED to SKIP in CI without Linux Docker"
    Assert-Contains $rep17aText "overall line 45% (45/100)" "S17-a the MEASURED value is still reported (data not lost)"
    Assert-Contains $rep17aText "threshold verdict DEFERRED" "S17-a the deferral is explicit on the row"
    Assert-Contains $rep17aText "authoritative coverage verdict = local gate with Docker" "S17-a the authoritative surface is named"
    Assert-Contains $rep17aText "-> GREEN" "S17-a a deferred coverage does not block GREEN"
    # 探针 B：本地形态（无 CI 变量）+ 同一无 Docker stub → FAIL / exit 1 / RED，且无降级字样
    Remove-Item Env:GITHUB_ACTIONS -ErrorAction SilentlyContinue
    Remove-Item Env:CI -ErrorAction SilentlyContinue
    $rep17b = Join-Path $script:workDir "s17-b-report.md"
    $r17b = Invoke-Runner $fix17 $cfg17 $rep17b "selftest-s17-local-no-docker"
    Assert-True ($r17b.ExitCode -eq 1) ("S17-b exit code 1 (got " + $r17b.ExitCode + ")")
    $rep17bText = Read-Report $rep17b
    Assert-Contains $rep17bText "| coverage | FAIL |" "S17-b local env keeps the threshold FAIL (no deferral locally)"
    Assert-Contains $rep17bText "overall 45% < 70%" "S17-b the threshold breach detail is unchanged"
    Assert-NotContains $rep17bText "DEFERRED" "S17-b no deferral text leaks into a local verdict"
    Assert-Contains $rep17bText "-> RED" "S17-b verdict RED"
    # 探针 C：CI 环境 + Linux Docker 可用（stub 输出 linux）→ 不降级，阈值 FAIL / exit 1 / RED
    [System.IO.File]::WriteAllText((Join-Path $binDir17 "docker.cmd"), ("@echo off" + [Environment]::NewLine + "echo linux" + [Environment]::NewLine + "exit /b 0" + [Environment]::NewLine), $utf8NoBom)
    $env:GITHUB_ACTIONS = "true"
    $rep17c = Join-Path $script:workDir "s17-c-report.md"
    $r17c = Invoke-Runner $fix17 $cfg17 $rep17c "selftest-s17-ci-docker-linux"
    Assert-True ($r17c.ExitCode -eq 1) ("S17-c exit code 1 (got " + $r17c.ExitCode + ")")
    $rep17cText = Read-Report $rep17c
    Assert-Contains $rep17cText "| coverage | FAIL |" "S17-c CI WITH Linux Docker does NOT defer"
    Assert-Contains $rep17cText "overall 45% < 70%" "S17-c the threshold verdict applies unchanged"
    Assert-Contains $rep17cText "-> RED" "S17-c verdict RED"
    # 卡2b C2/C6/C7 —— 三个新探针（D 执行层失败不降级 / E OSType 大小写反向锚 / F CI 变量单形态 OR）
    $binDir17Fail = Join-Path $fix17 "bin-fail"
    New-Item -ItemType Directory -Path $binDir17Fail -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $binDir17Fail "mvn.cmd"), ("@echo off" + [Environment]::NewLine + "exit /b 3" + [Environment]::NewLine), $utf8NoBom)
    [System.IO.File]::WriteAllText((Join-Path $binDir17Fail "docker.cmd"), ("@echo off" + [Environment]::NewLine + "exit /b 1" + [Environment]::NewLine), $utf8NoBom)
    # 探针 D：CI 环境 + 无 Linux Docker，但 coverage 执行层失败（stub mvn exit 3）→ FAIL 不降级
    $env:PATH = $binDir17Fail + ";" + $s17Saved.PATH
    $env:GITHUB_ACTIONS = "true"
    Remove-Item Env:CI -ErrorAction SilentlyContinue
    $rep17d = Join-Path $script:workDir "s17-d-report.md"
    $r17d = Invoke-Runner $fix17 $cfg17 $rep17d "selftest-s17-ci-exec-failure"
    Assert-True ($r17d.ExitCode -eq 1) ("S17-d exit code 1 (got " + $r17d.ExitCode + ")")
    $rep17dText = Read-Report $rep17d
    Assert-Contains $rep17dText "| coverage | FAIL |" "S17-d execution-layer failure is NEVER deferred to SKIP"
    Assert-Contains $rep17dText "mvn coverage exit 3" "S17-d the FAIL names the real Maven exit code"
    Assert-NotContains $rep17dText "DEFERRED" "S17-d no deferral text on an execution-layer failure"
    Assert-Contains $rep17dText "-> RED" "S17-d verdict RED"
    # 探针 E：CI + Docker 探测输出 "Linux"（大小写混写）→ -ieq 命中、不降级；45% 阈值 FAIL
    $env:PATH = $binDir17 + ";" + $s17Saved.PATH
    [System.IO.File]::WriteAllText((Join-Path $binDir17 "docker.cmd"), ("@echo off" + [Environment]::NewLine + "echo Linux" + [Environment]::NewLine + "exit /b 0" + [Environment]::NewLine), $utf8NoBom)
    $env:GITHUB_ACTIONS = "true"
    Remove-Item Env:CI -ErrorAction SilentlyContinue
    $rep17e = Join-Path $script:workDir "s17-e-report.md"
    $r17e = Invoke-Runner $fix17 $cfg17 $rep17e "selftest-s17-ci-docker-linux-mixedcase"
    Assert-True ($r17e.ExitCode -eq 1) ("S17-e exit code 1 (got " + $r17e.ExitCode + ")")
    $rep17eText = Read-Report $rep17e
    Assert-Contains $rep17eText "| coverage | FAIL |" "S17-e OSType comparison is case-insensitive (-ieq): mixed case 'Linux' still means usable"
    Assert-Contains $rep17eText "overall 45% < 70%" "S17-e the threshold verdict applies unchanged"
    Assert-NotContains $rep17eText "DEFERRED" "S17-e no deferral when a Linux Docker daemon IS available"
    Assert-Contains $rep17eText "-> RED" "S17-e verdict RED"
    # 探针 F：仅 CI=true（无 GITHUB_ACTIONS）+ 无 Docker → SKIP/GREEN（OR 语义单形态锚）
    [System.IO.File]::WriteAllText((Join-Path $binDir17 "docker.cmd"), ("@echo off" + [Environment]::NewLine + "exit /b 1" + [Environment]::NewLine), $utf8NoBom)
    Remove-Item Env:GITHUB_ACTIONS -ErrorAction SilentlyContinue
    $env:CI = "true"
    $rep17f = Join-Path $script:workDir "s17-f-report.md"
    $r17f = Invoke-Runner $fix17 $cfg17 $rep17f "selftest-s17-ci-var-only"
    Assert-True ($r17f.ExitCode -eq 0) ("S17-f exit code 0 (got " + $r17f.ExitCode + ")")
    $rep17fText = Read-Report $rep17f
    Assert-Contains $rep17fText "| coverage | SKIP |" "S17-f CI=true alone triggers the CI form (OR semantics anchored)"
    Assert-Contains $rep17fText "threshold verdict DEFERRED" "S17-f the deferral is explicit on the row"
    Assert-Contains $rep17fText "-> GREEN" "S17-f a deferred coverage does not block GREEN"
} finally {
    $env:PATH = $s17Saved.PATH
    if ($null -eq $s17Saved.GH) { Remove-Item Env:GITHUB_ACTIONS -ErrorAction SilentlyContinue } else { $env:GITHUB_ACTIONS = $s17Saved.GH }
    if ($null -eq $s17Saved.CI) { Remove-Item Env:CI -ErrorAction SilentlyContinue } else { $env:CI = $s17Saved.CI }
    Remove-Item (Join-Path $env:TEMP "ctds-gate-coverage-out.log") -Force -ErrorAction SilentlyContinue
}

# ---------- S18: detached stage-process sweep (DB-45, 卡2a Q3-A 双特征窄匹配兜底清扫) ----------
# 背景（DB-45，2026-10-16 实证）：coverage 段超时后，已脱离父链的 surefire fork 孙进程幸存，
# 继续写 target 产物把后续 frontendTest 挤到 39 例超时 = 级联假红。taskkill /T 只按父子快照
# 清理——中间层（maven JVM）退出后，孙进程（surefire booter）不在 cmd 进程树内即漏网。
# 本场景忠实复刻该形态：stub mvn 起中间层 Middle.java（maven JVM 模拟，JVM 进程），Middle 用
# ProcessBuilder 显式重定向 std 起孙进程 Boot.java（surefire booter 模拟，同为 JVM；boot class
# 路径天然含 <RepoRoot>\target\surefire\classes = 双特征②，特征① = 命令行含本次运行 RepoRoot）
# 后立即退出；stub mvn 随后挂起至 compile 超时。旧实现：孙进程幸存（红相，且孙进程经 cmd 链
# 继承运行器 stdout 管道写端——Windows 句柄继承硬约束（cmd/libuv/.NET/Java 的 CreateProcess 均
# bInheritHandles=TRUE），node spawn / PowerShell Start-Process / 原生 .NET / Java ProcessBuilder
# 四种构造均已实测无法阻断——运行器 .Result 挂死，红相取证见一次性脚本与归档日志）；新实现
# （Stop-DetachedStageProcesses 双特征窄匹配）：孙进程在 WaitForExit 续段等待前被清（绿相）。
# 反探针（bystander）：命令行含 RepoRoot 但不含 \target\surefire\ —— 双特征不命中，必须幸存
# （窄匹配不误伤）。红相期幸存进程由 selftest 收杀防泄漏（同 S14 先例）。
# 孙进程 PID 由孙进程自写（Boot.java 写 ProcessHandle pid）；pid 文件缺失即探针无效，断言显式
# 失败而非恒真放行。javac 用真 JAVA_HOME 编译（失败同样显式红灯——探针无效不放行）。
# bystander 命令行由 CIM 实读校验（须含 RepoRoot 路径段且不含 \target\surefire\ 段——防"幸存"
# 断言恒真：若某种环境不记录 node 命令行，该进程本就不在特征面内，须显式失败而非放行）。
Write-Output ""
Write-Output "S18 [detached stage-process sweep] expect: timeout FAIL + detached surefire-form grandchild CLEANED + bystander SURVIVES"
$fix = New-Fixture "s18"
# CI 的 %TEMP% 为 8.3 短路径（C:\Users\RUNNER~1\...）：fixture 根先解析为长路径再派生全部探针
# 路径——运行器入口会把 -RepoRoot 展开为长路径（Resolve-LongDirPath，DB-07 V1.3），若孙进程
# 命令行持短路径，兜底清扫双特征（含 <RepoRoot>\ 段）将失配 → 孙进程持 cmd stdout 管道 →
# 运行器 ReadToEnd 永不 EOF、挂死至 gateSelfTest 段 300s 超时（PR #4 第二次 CI 复跑实证）。
$fix = (Get-Item -LiteralPath $fix).FullName
Initialize-FixtureGit $fix
$stubDir18 = Join-Path $fix "stub-bin"
New-Item -ItemType Directory -Path $stubDir18 -Force | Out-Null
# surefire fork 形态：孙进程 boot class 路径段 = <RepoRoot>\target\surefire\classes（双特征之②，
# 特征之① = 命令行含本次运行 RepoRoot——class 目录位于 fixture 内，绝对路径天然满足）
$surefireDir18 = Join-Path $fix "target\surefire"
$sfClsDir18 = Join-Path $surefireDir18 "classes"
New-Item -ItemType Directory -Path $surefireDir18 -Force | Out-Null
New-Item -ItemType Directory -Path $sfClsDir18 -Force | Out-Null
$booterPidFile18 = Join-Path $fix "booter.pid"
$booterOutFile18 = Join-Path $fix "booter-out.txt"
$booterErrFile18 = Join-Path $fix "booter-err.txt"
$bystanderJs18 = Join-Path $fix "bystander.js"
# 卡2b N1：并行 surefire 形态 bystander——命令行含 RepoRoot + \target\surefire\，且在运行器
# **启动之前**创建（模拟开发者同时手动 mvn test）；新运行器必须靠运行前快照/时间窗放过它。
$parallelJs18 = Join-Path $surefireDir18 "parallel.js"
$stubMarker18 = "DB45-S18-STUB-MARKER"
# Middle（maven JVM 模拟）：ProcessBuilder 显式重定向 std 到文件起孙进程（Boot）后立即退出
# ——中间层退出后孙进程脱离 cmd 进程树，taskkill /T 漏网（DB-45 实证形态）。单引号 here-string：
# Java 源码含双引号，绝不能被 selftest 侧变量展开污染。
[System.IO.File]::WriteAllText((Join-Path $surefireDir18 "Middle.java"), @'
import java.io.File;
public class Middle {
  public static void main(String[] args) throws Exception {
    ProcessBuilder pb = new ProcessBuilder("java", "-cp", System.getProperty("java.class.path"), "Boot", args[0]);
    pb.redirectOutput(new File(args[1]));
    pb.redirectError(new File(args[2]));
    pb.start();
    System.exit(0);
  }
}
'@, $utf8NoBom)
# Boot（surefire booter 模拟）：自报 PID（ProcessHandle，Java 9+）后永久挂起
[System.IO.File]::WriteAllText((Join-Path $surefireDir18 "Boot.java"), @'
import java.nio.file.*;
public class Boot {
  public static void main(String[] args) throws Exception {
    Files.write(Paths.get(args[0]), String.valueOf(ProcessHandle.current().pid()).getBytes());
    Thread.currentThread().join();
  }
}
'@, $utf8NoBom)
# 编译探针类（真 javac；失败 = 探针无效，显式红灯而非恒真放行）。
# 注意：本场景先于 S12 段的 $realJavaHome 定义执行（S18 位于 S17 之后），故此处内联解析——
# 且口径与运行器一致（run-gates.ps1:493-494：**env JAVA_HOME 优先、config toolchain.javaHome
# 兜底**）：CI runner 无本机 config 路径（Temurin 经 env JAVA_HOME 暴露），只读 config 会把
# "探针在该环境未编译成功"误判为探针无效（PR #4 首跑 RED 实证：3 条有效性锚按设计显式红）；
# 两者皆空时退化为 PATH 上的 javac（Get-Command 语义），解析失败仍走下方显式红灯。诚实边界：
# 与运行器唯一口径差 = 运行器两皆空记 ERROR（exit 2）而本处仍尝试 PATH；该差只会更易落到红
# （runner 记 ERROR 时下方 exit 1 / lint PASS 断言必红），不产生假绿。
$realJavaHome18 = $env:JAVA_HOME
if (-not $realJavaHome18) {
    $realJavaHome18 = (ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($realConfig, [System.Text.Encoding]::UTF8))).toolchain.javaHome
}
$javac18 = "javac"
if ($realJavaHome18) { $javac18 = Join-Path $realJavaHome18 "bin\javac.exe" }
$javacOk18 = $false
try {
    & $javac18 -encoding UTF-8 -d $sfClsDir18 (Join-Path $surefireDir18 "Middle.java") (Join-Path $surefireDir18 "Boot.java") 2>&1 | Out-Null
    $javacOk18 = ($LASTEXITCODE -eq 0)
} catch { $javacOk18 = $false }
Assert-True $javacOk18 "S18 javac compiled Middle/Boot into <RepoRoot>\target\surefire\classes (probe valid)"
# bystander（反探针）：命令行含 RepoRoot 但不含 \target\surefire\ —— 双特征不命中，必须幸存
[System.IO.File]::WriteAllText($bystanderJs18, "setInterval(function () {}, 1000);" + [Environment]::NewLine, $utf8NoBom)
[System.IO.File]::WriteAllText($parallelJs18, "setInterval(function () {}, 1000);" + [Environment]::NewLine, $utf8NoBom)
[System.IO.File]::WriteAllText((Join-Path $stubDir18 "mvn.cmd"),
    ("@echo off" + [Environment]::NewLine +
     "echo " + $stubMarker18 + [Environment]::NewLine +
     "echo %* | findstr /c:`"compile`" >nul" + [Environment]::NewLine +
     "if errorlevel 1 exit /b 0" + [Environment]::NewLine +
     "start /b java -cp `"" + $sfClsDir18 + "`" Middle `"" + $booterPidFile18 + "`" `"" + $booterOutFile18 + "`" `"" + $booterErrFile18 + "`" >nul 2>&1" + [Environment]::NewLine +
     "ping -n 61 127.0.0.1 >nul 2>&1" + [Environment]::NewLine +
     "exit /b 0" + [Environment]::NewLine),
    $utf8NoBom)
$cfg18 = New-FixtureConfig $fix "cfg-s18.json" $true $realJavaHome18 $null
$cfgObj18 = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg18, [System.Text.Encoding]::UTF8))
# compile 段在真配置中无 timeoutSeconds 属性——先补属性再设值（同 S14 模式）
Add-Member -InputObject $cfgObj18.stages.compile -MemberType NoteProperty -Name timeoutSeconds -Value 2 -Force
[System.IO.File]::WriteAllText($cfg18, ($cfgObj18 | ConvertTo-Json -Depth 10), $utf8NoBom)
$rep18 = Join-Path $script:workDir "s18-report.md"
$outLog18 = Join-Path $env:TEMP "ctds-gate-compile-out.log"
# bystander 在调用运行器前启动（独立进程；双特征保证其不被清扫，祖先链保护为双保险）
$bystander18 = Start-Process -FilePath "node" -ArgumentList $bystanderJs18 -WindowStyle Hidden -PassThru
# 卡2b N1：并行 surefire 形态 bystander 同样在运行器启动前创建——它命中双特征，但属于"运行前
# 已存在"，新运行器必须放过（旧运行器会把它当脱缰孙进程清掉 = 红相，归档见 build-output/）。
$parallel18 = Start-Process -FilePath "node" -ArgumentList $parallelJs18 -WindowStyle Hidden -PassThru
$savedPath18 = $env:PATH
try {
    $env:PATH = $stubDir18 + ";" + $env:PATH
    $r18 = Invoke-Runner $fix $cfg18 $rep18 "selftest-s18-detached-sweep" -detached
} finally { $env:PATH = $savedPath18 }
Assert-True ($r18.ExitCode -eq 1) ("S18 exit code 1 (got " + $r18.ExitCode + ")")
$rep18Text = Read-Report $rep18
Assert-Contains $rep18Text "| compile | FAIL |" "S18 compile FAIL on timeout (the sweep hooks the timeout branch)"
Assert-Contains $rep18Text "timed out after 2s" "S18 the FAIL names the timeout budget"
Assert-Contains $rep18Text "full output:" "S18 the timeout FAIL row carries the full-output path"
Assert-Contains $rep18Text "| lint | PASS |" "S18 the other Maven stages still ran (gate was NOT aborted)"
Assert-True (Test-Path $outLog18) "S18 out.log EXISTS for the timeout state"
$out18 = ""
if (Test-Path $outLog18) { $out18 = [System.IO.File]::ReadAllText($outLog18, [System.Text.Encoding]::UTF8) }
Assert-Contains $out18 "(TIMED OUT)" "S18 out.log marks the TIMED OUT state"
Assert-Contains $out18 $stubMarker18 "S18 out.log carries the partial output captured before the timeout"
$booterPid18 = 0
# 探针有效性锚：PID 文件由孙进程自写（启动后第一件事）——缺失 = 孙进程从未成功启动，
# 此时"已死"断言恒真（假绿），必须显式失败而不是放行（红相纪律：探针无效即红灯）
Assert-True (Test-Path $booterPidFile18) "S18 the grandchild wrote its own PID file (probe valid: the detached process really started)"
if (Test-Path $booterPidFile18) {
    $booterPidText18 = ([System.IO.File]::ReadAllText($booterPidFile18, [System.Text.Encoding]::UTF8)).Trim()
    $null = [int]::TryParse($booterPidText18, [ref]$booterPid18)
}
Assert-True ($booterPid18 -gt 0) ("S18 the grandchild PID is a positive integer (got " + $booterPid18 + ")")
$booterAlive18 = $false
if ($booterPid18 -gt 0) { $booterAlive18 = $null -ne (Get-Process -Id $booterPid18 -ErrorAction SilentlyContinue) }
Assert-True (-not $booterAlive18) ("S18 the detached surefire-form grandchild was swept (pid " + $booterPid18 + " alive=" + $booterAlive18 + ")")
$bystanderAlive18 = $false
# 反探针有效性锚：bystander 命令行必须确实携带特征①（fixture RepoRoot 路径段）且不携带特征②
# （\target\surefire\）——否则"幸存"断言恒真（该进程本就不在特征面内、未被杀也不为过），
# 必须显式失败（与孙进程 PID 自报锚同纪律：探针无效即红灯，红相纪律不放行）
$bystanderCmd18 = ""
try { $bystanderCmd18 = (Get-CimInstance Win32_Process -Filter ("ProcessId = " + $bystander18.Id) -ErrorAction SilentlyContinue).CommandLine } catch { }
Assert-True ($bystanderCmd18 -like "*$fix*") ("S18 bystander cmdline carries the repo-root segment (probe valid; got: [" + $bystanderCmd18 + "])")
Assert-True ($bystanderCmd18 -notlike '*\target\surefire\*') ("S18 bystander cmdline has NO surefire segment (probe valid; got: [" + $bystanderCmd18 + "])")
try { $bystanderAlive18 = $null -ne (Get-Process -Id $bystander18.Id -ErrorAction SilentlyContinue) } catch { }
Assert-True $bystanderAlive18 ("S18 bystander (repo-root-only cmdline, no surefire segment) SURVIVES (pid " + $bystander18.Id + " alive=" + $bystanderAlive18 + ")")
# 卡2b N1 反探针：运行前已存在的"并行 surefire 形态"进程必须幸存（旧运行器把它当脱缰进程清掉）。
# 有效性锚：CIM 实读其命令行确实同时携带 RepoRoot 段与 \target\surefire\ 段——否则"幸存"恒真。
$parallelCmd18 = ""
try { $parallelCmd18 = (Get-CimInstance Win32_Process -Filter ("ProcessId = " + $parallel18.Id) -ErrorAction SilentlyContinue).CommandLine } catch { }
Assert-True ($parallelCmd18 -like "*$fix*") ("S18/N1 pre-existing parallel bystander cmdline carries the repo-root segment (probe valid; got: [" + $parallelCmd18 + "])")
Assert-True ($parallelCmd18 -like '*\target\surefire\*') ("S18/N1 pre-existing parallel bystander cmdline carries the surefire segment (probe valid; got: [" + $parallelCmd18 + "])")
$parallelAlive18 = $null -ne (Get-Process -Id $parallel18.Id -ErrorAction SilentlyContinue)
Assert-True $parallelAlive18 ("S18/N1 PRE-EXISTING surefire-form parallel build SURVIVES the timeout sweep (pid " + $parallel18.Id + " alive=" + $parallelAlive18 + ")")
# 兜底：红相期旧实现漏网时由 selftest 收杀，绝不留孤儿进程（同 S14 先例）
if ($booterAlive18) { try { Stop-Process -Id $booterPid18 -Force -ErrorAction SilentlyContinue } catch { } }
try { Stop-Process -Id $bystander18.Id -Force -ErrorAction SilentlyContinue } catch { }
try { Stop-Process -Id $parallel18.Id -Force -ErrorAction SilentlyContinue } catch { }
foreach ($f in @("booter.pid", "booter-out.txt", "booter-err.txt")) {
    $p = Join-Path $fix $f
    if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
}
foreach ($n in @("compile", "lint", "unitTest")) {
    $p = Join-Path $env:TEMP ("ctds-gate-" + $n + "-out.log")
    if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
}

# ---------- S7: a stage throwing -> outer fallback: runner ERROR, report still produced, exit 2 ----------
Write-Output ""
Write-Output "S7 [stage throws - outer fallback] expect: runner ERROR row, exit 2, report STILL produced"
$fix = New-Fixture "s7"
Initialize-FixtureGit $fix
# adrFieldsCheck 读 ADR 内容时没有 try 保护 -> 锁定该文件即可稳定触发脚本级兜底路径
$lockedAdr = Join-Path $fix "docs\adr\ADR-001-fixture.md"
$cfg = New-FixtureConfig $fix "cfg-s7.json" $false "" $null
$rep = Join-Path $script:workDir "s7-report.md"
$lockStream = [System.IO.File]::Open($lockedAdr, 'Open', 'Read', 'None')
try {
    $r = Invoke-Runner $fix $cfg $rep "selftest-s7-runner-crash"
    Assert-True ($r.ExitCode -eq 2) ("S7 exit code 2 (got " + $r.ExitCode + ")")
    Assert-True (Test-Path $rep) "S7 the report file was STILL produced (evidence is never lost on a crash)"
    $repText = Read-Report $rep
    Assert-Contains $repText "runner | ERROR |" "S7 the fallback records an ERROR row (never a code FAIL)"
    Assert-Contains $repText "runner aborted by unexpected error" "S7 the crash reason is visible in the report"
    Assert-Contains $repText "-> ERROR (runner crashed" "S7 verdict says the runner crashed - not that the code is bad"
    Assert-Contains $repText "- ExitCode: 2" "S7 the report declares exit code 2 (consistent with the process)"
} finally { $lockStream.Close() }

# ---------- S8: FAIL + ERROR coexist -> RED/1 (R2 anchor, DB-17 N1) ----------
Write-Output ""
Write-Output "S8 [naming FAIL + bad JAVA_HOME ERRORs] expect: exit 1, verdict 'RED (also ...)' - env errors must NOT mask the red light"
$fix = New-Fixture "s8"
Initialize-FixtureGit $fix
# 真红灯：一个不符合命名规则的入库开发日志（devLogNamingCheck FAIL）
[System.IO.File]::WriteAllText((Join-Path $fix "docs\logs\zz-bad-log-name.md"), "# fixture bad log name" + [Environment]::NewLine, $utf8NoBom)
# 环境错误：Maven 阶段启用但 JAVA_HOME 指向不存在路径（compile/lint/unitTest 各记一条 ERROR）。
# 与 S3 同构：必须先接管 $env:JAVA_HOME，否则本机真实 JAVA_HOME 会压过配置里的假路径（真跑 mvn）
$savedJavaHome = $env:JAVA_HOME
Remove-Item Env:JAVA_HOME -ErrorAction SilentlyContinue
try {
$cfg = New-FixtureConfig $fix "cfg-s8.json" $true (Join-Path $fix "no-such-jdk") $null
$rep = Join-Path $script:workDir "s8-report.md"
$r = Invoke-Runner $fix $cfg $rep "selftest-s8-fail-plus-error"
Assert-True ($r.ExitCode -eq 1) ("S8 exit code 1 (got " + $r.ExitCode + ")")
$repText = Read-Report $rep
Assert-Contains $repText "| devLogNamingCheck | FAIL |" "S8 the real red light (bad log name) is present"
Assert-Contains $repText "zz-bad-log-name" "S8 the FAIL is attributable to the injected file (not another FAIL source)"
Assert-Contains $repText "| compile | ERROR |" "S8 the environment ERROR (bad JAVA_HOME) is present"
Assert-Contains $repText "JAVA_HOME not found" "S8 the ERROR names its cause"
Assert-Contains $repText "-> RED (also" "S8 verdict is RED with the ERROR count visible (not a masked GREEN/ERROR-only run)"
} finally {
    if ($savedJavaHome) { $env:JAVA_HOME = $savedJavaHome }
}

# ---------- S9: illegal chars in Maven goals -> stage SKIPPED, command NOT executed (R5 anchor, DB-17 N2) ----------
Write-Output ""
Write-Output "S9 [Maven goals with illegal char] expect: compile ERROR 'NOT executed' (a command is never launched from an illegal config)"
$fix = New-Fixture "s9"
Initialize-FixtureGit $fix
$savedJavaHome = $env:JAVA_HOME
Remove-Item Env:JAVA_HOME -ErrorAction SilentlyContinue
try {
$cfg = New-FixtureConfig $fix "cfg-s9.json" $true (Join-Path $fix "no-such-jdk") $null
# 在派生配置上注入 cmd.exe 元字符（'&' 不在 allowlist 内）；假 JAVA_HOME 使该断言同时对
# "allowlist 检查被移除/被挪到 JAVA_HOME 检查之后"两类回归敏感（任一回归都会失去 NOT executed 行文）
$cfgObj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg, [System.Text.Encoding]::UTF8))
$cfgObj.stages.compile.goals = "clean package & whoami"
[System.IO.File]::WriteAllText($cfg, ($cfgObj | ConvertTo-Json -Depth 10), $utf8NoBom)
$rep = Join-Path $script:workDir "s9-report.md"
$r = Invoke-Runner $fix $cfg $rep "selftest-s9-illegal-goals"
Assert-True ($r.ExitCode -eq 2) ("S9 exit code 2 (got " + $r.ExitCode + ")")
$repText = Read-Report $rep
Assert-Contains $repText "| compile | ERROR |" "S9 compile reports ERROR (stage refused)"
Assert-Contains $repText "stage SKIPPED, command NOT executed" "S9 the R5 promise: no command is launched from an illegal config"
Assert-Contains $repText "stages.compile.goals" "S9 the ERROR names the offending config field"
} finally {
    if ($savedJavaHome) { $env:JAVA_HOME = $savedJavaHome }
}

# ---------- S10: frontendTypeCheck wiring (清债卡4, config V1.3) - red/green double probe ----------
# The stage must be genuinely executed via the npm loop (config goals "run typecheck" -> fixture
# package.json script). vue-tsc itself is not installed in fixtures, so the probe substitutes a
# stub script whose exit code stands in for the type-check verdict:
#   red probe   (exit 1) -> frontendTypeCheck FAIL, verdict RED, exit 1  (a type failure can NEVER be green)
#   green probe (exit 0) -> frontendTypeCheck PASS, verdict GREEN, exit 0 (wiring works end to end)
Write-Output ""
Write-Output "S10 [frontendTypeCheck wiring] expect: stub typecheck exit 1 -> FAIL/RED/1; exit 0 -> PASS/GREEN/0"
$fix = New-Fixture "s10"
Initialize-FixtureGit $fix
$fixFrontend = Join-Path $fix "frontend"
New-Item -ItemType Directory -Path $fixFrontend -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $fixFrontend "exit1.js"), "process.exit(1)" + [Environment]::NewLine, $utf8NoBom)
[System.IO.File]::WriteAllText((Join-Path $fixFrontend "exit0.js"), "process.exit(0)" + [Environment]::NewLine, $utf8NoBom)
$pkgJson = Join-Path $fixFrontend "package.json"
$cfg = New-FixtureConfig $fix "cfg-s10.json" $false "" $null
# New-FixtureConfig turns every frontend stage off (S1-S9 fixtures have no frontend/package.json);
# S10 is the one scenario that exercises this stage, so re-enable it on the derived config (S9 pattern).
$cfgObj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg, [System.Text.Encoding]::UTF8))
$cfgObj.stages.frontendTypeCheck.enabled = $true
[System.IO.File]::WriteAllText($cfg, ($cfgObj | ConvertTo-Json -Depth 10), $utf8NoBom)
$rep = Join-Path $script:workDir "s10-report.md"
# red probe: the stub typecheck exits 1 -> the gate must turn RED (never silently green)
[System.IO.File]::WriteAllText($pkgJson, ('{"name":"fixture-frontend","version":"0.0.0","private":true,"scripts":{"typecheck":"node exit1.js"}}' + [Environment]::NewLine), $utf8NoBom)
$r = Invoke-Runner $fix $cfg $rep "selftest-s10-frontend-typecheck-red"
Assert-True ($r.ExitCode -eq 1) ("S10 red probe exit code 1 (got " + $r.ExitCode + ")")
$repText = Read-Report $rep
Assert-Contains $repText "| frontendTypeCheck | FAIL |" "S10 red probe: the failing typecheck turns the stage FAIL"
Assert-Contains $repText "npm run typecheck exit 1" "S10 red probe: the FAIL names the actual command and exit code"
Assert-Contains $repText "-> RED" "S10 red probe verdict RED"
# green probe: same fixture, stub exits 0 -> PASS and GREEN (so the red above is attributable to the stub)
[System.IO.File]::WriteAllText($pkgJson, ('{"name":"fixture-frontend","version":"0.0.0","private":true,"scripts":{"typecheck":"node exit0.js"}}' + [Environment]::NewLine), $utf8NoBom)
$repGreen = Join-Path $script:workDir "s10-green-report.md"
$rGreen = Invoke-Runner $fix $cfg $repGreen "selftest-s10-frontend-typecheck-green"
Assert-True ($rGreen.ExitCode -eq 0) ("S10 green probe exit code 0 (got " + $rGreen.ExitCode + ")")
$repGreenText = Read-Report $repGreen
Assert-Contains $repGreenText "| frontendTypeCheck | PASS |" "S10 green probe: the passing typecheck turns the stage PASS"
Assert-Contains $repGreenText "-> GREEN" "S10 green probe verdict GREEN (so the S10 red is attributable to the injected type failure)"

# ---------- S11: quality metric stages wiring (DB-06/清债卡1, config V1.4) - fail-visible + reverse probe ----------
# The three metric stages (coverage / mutationTest / sast) must never pass silently in a fixture that
# cannot support them: a stub mvn.cmd on PATH (fixture dir prepended to PATH, restored in finally)
# exits 0, so coverage reaches its parse/threshold branch and must FAIL on the hand-crafted
# LOW-coverage jacoco.xml (100/1000 = 10% < 70%); mutationTest cannot find module classes (FAIL via
# badMods); sast finds no source sets (ERROR). The KEY assertion is that no stage reports PASS (a
# short-circuited "always PASS" implementation would turn this scenario green and fail S11).
# Threshold-polarity probe (评审④裁决采纳，任务卡验收口径"阈值未达标必红"): without this probe the
# "-lt threshold" polarity could invert with every table still green. mutationTest/sast threshold
# branches are exempt (registered in ADR-018 影响范围行): a real PIT/semgrep fixture is not feasible
# and their numeric paths are anchored by the real-repo reports.
# S11b (复审尾巴修复): the exit-0 stub means S11's coverage FAIL comes from the threshold branch, so
# the "mvn exit != 0 -> FAIL" branch lost its fixture coverage when the stub replaced the real Maven
# failure (复审 P3-3). S11b re-anchors it with a second stub that exits 3.
# Reverse probe: all three disabled -> GREEN/0 (so any red above is attributable to the stages).
Write-Output ""
Write-Output "S11 [metric stages fail-visible] expect: coverage FAIL + mutationTest FAIL/ERROR + sast ERROR, verdict RED, exit 1"
$fix = New-Fixture "s11"
Initialize-FixtureGit $fix
# low-coverage report for the threshold-polarity probe: 100 covered / 900 missed = 10% < 70%
$fakeJacocoDir = Join-Path $fix "common\fakecore\target\site\jacoco"
New-Item -ItemType Directory -Path $fakeJacocoDir -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $fakeJacocoDir "jacoco.xml"),
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><report name="fakecore"><counter type="LINE" missed="900" covered="100"/></report>',
    $utf8NoBom)
# stub mvn.cmd: always exit 0 (lets the coverage stage reach its parse/threshold branch)
$stubDir = Join-Path $fix "stub-bin"
New-Item -ItemType Directory -Path $stubDir -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $stubDir "mvn.cmd"), "@echo off" + [Environment]::NewLine + "exit /b 0" + [Environment]::NewLine, $utf8NoBom)
$cfg = New-FixtureConfig $fix "cfg-s11.json" $false "" $null
$cfgObj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg, [System.Text.Encoding]::UTF8))
$cfgObj.stages.coverage.enabled = $true
$cfgObj.stages.mutationTest.enabled = $true
$cfgObj.stages.sast.enabled = $true
[System.IO.File]::WriteAllText($cfg, ($cfgObj | ConvertTo-Json -Depth 10), $utf8NoBom)
$rep = Join-Path $script:workDir "s11-report.md"
$savedPath = $env:PATH
$savedGh = $env:GITHUB_ACTIONS
$savedCi = $env:CI
try {
    $env:PATH = $stubDir + ";" + $env:PATH
    # DB-07 V5（2026-10-17）：coverage 环境自适应判定后，S11 的阈值极性探针必须锚定"阈值判定
    # 本身"——CI 形态（GITHUB_ACTIONS/CI=true）会触发降级 SKIP，本探针即失效（CI 复跑 5 实证：
    # S11 三断言失败、exit 2 无 FAIL 行；本机全绿系无 CI 变量——"本地全绿 ≠ CI 全绿"又一实证，
    # 环境形态差异清单增"CI 环境变量"一项）。降级三形态由 S17 专责锚定；此处显式剥离 CI 变量
    # （沿 S3 先例），finally 恢复——本机（无 CI 变量）行为零变化。
    Remove-Item Env:GITHUB_ACTIONS -ErrorAction SilentlyContinue
    Remove-Item Env:CI -ErrorAction SilentlyContinue
    $r = Invoke-Runner $fix $cfg $rep "selftest-s11-metric-stages"
} finally {
    $env:PATH = $savedPath
    if ($null -eq $savedGh) { Remove-Item Env:GITHUB_ACTIONS -ErrorAction SilentlyContinue } else { $env:GITHUB_ACTIONS = $savedGh }
    if ($null -eq $savedCi) { Remove-Item Env:CI -ErrorAction SilentlyContinue } else { $env:CI = $savedCi }
}
Assert-True ($r.ExitCode -eq 1) ("S11 exit code 1 (got " + $r.ExitCode + ")")
$repText = Read-Report $rep
Assert-Contains $repText "| coverage | FAIL |" "S11 coverage FAIL row present (exit-0 stub lets the threshold branch drive it)"
Assert-Contains $repText "overall line 10%" "S11 threshold probe: the low-coverage report reaches the numeric branch (10% parsed)"
Assert-Contains $repText "< 70%" "S11 threshold probe: below-threshold coverage turns FAIL (polarity anchored)"
Assert-True (-not ($repText -match "\| coverage \| PASS \|")) "S11 coverage must NEVER report PASS in a fixture without reports"
Assert-True (-not ($repText -match "\| mutationTest \| PASS \|")) "S11 mutationTest must NEVER report PASS in a fixture"
Assert-True (-not ($repText -match "\| sast \| PASS \|")) "S11 sast must NEVER report PASS in a fixture"
Assert-Contains $repText "-> RED" "S11 verdict RED (coverage FAIL drives it)"
# reverse probe: same fixture, all three stages off -> GREEN/0
$cfgControl = New-FixtureConfig $fix "cfg-s11-control.json" $false "" $null
$repControl = Join-Path $script:workDir "s11-control-report.md"
$rControl = Invoke-Runner $fix $cfgControl $repControl "selftest-s11-control-probe"
Assert-True ($rControl.ExitCode -eq 0) ("S11 reverse probe exit code 0 (got " + $rControl.ExitCode + ")")
Assert-Contains (Read-Report $repControl) "-> GREEN" "S11 reverse probe verdict GREEN (so the S11 red is attributable to the metric stages)"
# ---------- S11b: mvn nonzero-exit branch probe (清债卡1 复审尾巴修复) ----------
# The S11 stub exits 0, so its coverage FAIL comes from the threshold branch; the "mvn exit != 0 ->
# FAIL" branch in the coverage stage lost its fixture coverage when the stub replaced the real Maven
# failure (复审 P3-3). S11b re-anchors it: a second stub exits 3 -> coverage FAIL must name the exit.
Write-Output ""
Write-Output "S11b [mvn nonzero-exit branch] expect: coverage FAIL naming 'mvn coverage exit 3', verdict RED, exit 1"
$stubFailDir = Join-Path $fix "stub-bin-fail"
New-Item -ItemType Directory -Path $stubFailDir -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $stubFailDir "mvn.cmd"), "@echo off" + [Environment]::NewLine + "exit /b 3" + [Environment]::NewLine, $utf8NoBom)
$cfgExit = New-FixtureConfig $fix "cfg-s11b.json" $false "" $null
$cfgExitObj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfgExit, [System.Text.Encoding]::UTF8))
$cfgExitObj.stages.coverage.enabled = $true
[System.IO.File]::WriteAllText($cfgExit, ($cfgExitObj | ConvertTo-Json -Depth 10), $utf8NoBom)
$repExit = Join-Path $script:workDir "s11b-report.md"
$savedPath2 = $env:PATH
try {
    $env:PATH = $stubFailDir + ";" + $env:PATH
    $rExit = Invoke-Runner $fix $cfgExit $repExit "selftest-s11b-mvn-exit"
} finally { $env:PATH = $savedPath2 }
Assert-True ($rExit.ExitCode -eq 1) ("S11b exit code 1 (got " + $rExit.ExitCode + ")")
$repExitText = Read-Report $repExit
Assert-Contains $repExitText "| coverage | FAIL |" "S11b nonzero mvn exit turns coverage FAIL"
Assert-Contains $repExitText "mvn coverage exit 3" "S11b the FAIL names the real Maven exit code"

# ---------- S11c: sast engine unavailable must NOT abort the run (DB-07 V1.2 §3-ter) ----------
# V4 首跑实证：裸 `docker image inspect <image> 2>&1` 在 PS 5.1 + $ErrorActionPreference=Stop 下
# 被 native stderr 抛出，整轮中止（runner 行 ERROR + 报告未写出）。本锚用 stub docker（写 stderr
# 后 exit 1）锚定"引擎不可用 = sast ERROR 行 + 报告照常写出 + exit 2"，不再以整轮崩溃形态出现。
# 载体自适应：本机无 semgrep 时走 docker 分支（直接锚定修复点）；若机器装有 semgrep 则走原生分支
# 并在 fixture 无源集处记 ERROR——两条路径都必须满足同一组断言（不中止、报告可核、fail-closed）。
Write-Output ""
Write-Output "S11c [sast engine unavailable] expect: sast ERROR row + report written + exit 2, no runner crash"
$fix = New-Fixture "s11c"
Initialize-FixtureGit $fix
$stubDockerDir = Join-Path $fix "stub-docker"
New-Item -ItemType Directory -Path $stubDockerDir -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $stubDockerDir "docker.cmd"),
    ("@echo off" + [Environment]::NewLine + "echo failed to connect to the docker API at npipe:////./pipe/docker_engine 1>&2" + [Environment]::NewLine + "exit /b 1" + [Environment]::NewLine),
    $utf8NoBom)
$cfg11c = New-FixtureConfig $fix "cfg-s11c.json" $false "" $null
$cfg11cObj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg11c, [System.Text.Encoding]::UTF8))
$cfg11cObj.stages.sast.enabled = $true
[System.IO.File]::WriteAllText($cfg11c, ($cfg11cObj | ConvertTo-Json -Depth 10), $utf8NoBom)
$rep11c = Join-Path $script:workDir "s11c-report.md"
$savedPath11c = $env:PATH
try {
    $env:PATH = $stubDockerDir + ";" + $env:PATH
    $r11c = Invoke-Runner $fix $cfg11c $rep11c "selftest-s11c-sast-engine-unavailable"
} finally { $env:PATH = $savedPath11c }
Assert-True ($r11c.ExitCode -eq 2) ("S11c exit code 2 (got " + $r11c.ExitCode + ")")
Assert-True (Test-Path $rep11c) "S11c the report is still written (the old bug lost all evidence)"
$rep11cText = Read-Report $rep11c
Assert-Contains $rep11cText "- ExitCode: 2" "S11c printed report declares the real exit code"
Assert-Contains $rep11cText "| sast | ERROR |" "S11c sast reports ERROR when the engine is unavailable"
Assert-True (-not ($rep11cText -match "\| runner \|")) "S11c no runner-crash row (the run must not abort mid-way)"

# ---------- S12: mvn success-state log (DB-43 ① - success must be evidenced too) ----------
# stub mvn exit 0 + marker output -> compile PASS and %TEMP%\ctds-gate-compile-out.log must exist
# with the machine-checkable summary (stage/command/exitCode) and the full original output.
# The PASS report row keeps its ORIGINAL format (no path appended - 最小改动, hifi §2.2-3).
Write-Output ""
Write-Output "S12 [mvn success-state log] expect: compile PASS + out.log with 'exitCode: 0' + stub marker"
$fix = New-Fixture "s12"
Initialize-FixtureGit $fix
$stubDir12 = Join-Path $fix "stub-bin"
New-Item -ItemType Directory -Path $stubDir12 -Force | Out-Null
$stubMarker12 = "DB43-S12-STUB-MARKER"
[System.IO.File]::WriteAllText((Join-Path $stubDir12 "mvn.cmd"), "@echo off" + [Environment]::NewLine + "echo " + $stubMarker12 + [Environment]::NewLine + "exit /b 0" + [Environment]::NewLine, $utf8NoBom)
# 真配置里的 javaHome 原样传入（不写死机器路径；env JAVA_HOME 在时由 runner 优先使用）
$realJavaHome = (ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($realConfig, [System.Text.Encoding]::UTF8))).toolchain.javaHome
$cfg12 = New-FixtureConfig $fix "cfg-s12.json" $true $realJavaHome $null
$rep12 = Join-Path $script:workDir "s12-report.md"
$outLog12 = Join-Path $env:TEMP "ctds-gate-compile-out.log"
$savedPath12 = $env:PATH
try {
    $env:PATH = $stubDir12 + ";" + $env:PATH
    $r12 = Invoke-Runner $fix $cfg12 $rep12 "selftest-s12-mvn-success-log"
} finally { $env:PATH = $savedPath12 }
Assert-True ($r12.ExitCode -eq 0) ("S12 exit code 0 (got " + $r12.ExitCode + ")")
$rep12Text = Read-Report $rep12
Assert-Contains $rep12Text "| compile | PASS |" "S12 compile PASS (stub exit 0)"
Assert-Contains $rep12Text "- ExitCode: 0" "S12 report header declares exit code 0"
Assert-NotContains $rep12Text "full output:" "S12 the PASS row keeps its original format (no path appended)"
Assert-True (Test-Path $outLog12) "S12 out.log EXISTS for the success state (the 0-byte-log lesson fixed)"
$out12 = ""
if (Test-Path $outLog12) { $out12 = [System.IO.File]::ReadAllText($outLog12, [System.Text.Encoding]::UTF8) }
Assert-Contains $out12 "stage: compile" "S12 out.log carries the stage summary line"
Assert-Contains $out12 "exitCode: 0" "S12 out.log carries exitCode: 0 (machine-checkable proof)"
Assert-Contains $out12 $stubMarker12 "S12 out.log carries the full original output (stub marker)"
foreach ($n in @("compile", "lint", "unitTest")) {
    $p = Join-Path $env:TEMP ("ctds-gate-" + $n + "-out.log")
    if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
}

# ---------- S13: npm failure full-output log (DB-43 ③ - failure evidence is never lost) ----------
# stub npm exits 1 with markers on stdout/stderr -> frontendTypeCheck FAIL, out.log carries the
# exitCode and both markers (DB-44 "error text unobtainable" positive anchor), and the report
# FAIL row carries the full-output path.
Write-Output ""
Write-Output "S13 [npm failure full-output log] expect: FAIL + out.log 'exitCode: 1' + markers + report 'full output:'"
$fix = New-Fixture "s13"
Initialize-FixtureGit $fix
$fixFrontend13 = Join-Path $fix "frontend"
New-Item -ItemType Directory -Path $fixFrontend13 -Force | Out-Null
$stubMarker13 = "DB43-S13-STUB-MARKER"
[System.IO.File]::WriteAllText((Join-Path $fixFrontend13 "fail1.js"),
    ("process.stdout.write('" + $stubMarker13 + "-out\n'); process.stderr.write('" + $stubMarker13 + "-err\n'); process.exit(1)" + [Environment]::NewLine),
    $utf8NoBom)
$pkgJson13 = Join-Path $fixFrontend13 "package.json"
[System.IO.File]::WriteAllText($pkgJson13, ('{"name":"fixture-frontend","version":"0.0.0","private":true,"scripts":{"typecheck":"node fail1.js"}}' + [Environment]::NewLine), $utf8NoBom)
$cfg13 = New-FixtureConfig $fix "cfg-s13.json" $false "" $null
$cfgObj13 = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg13, [System.Text.Encoding]::UTF8))
$cfgObj13.stages.frontendTypeCheck.enabled = $true
[System.IO.File]::WriteAllText($cfg13, ($cfgObj13 | ConvertTo-Json -Depth 10), $utf8NoBom)
$rep13 = Join-Path $script:workDir "s13-report.md"
$outLog13 = Join-Path $env:TEMP "ctds-gate-frontendTypeCheck-out.log"
$r13 = Invoke-Runner $fix $cfg13 $rep13 "selftest-s13-npm-failure-log"
Assert-True ($r13.ExitCode -eq 1) ("S13 exit code 1 (got " + $r13.ExitCode + ")")
$rep13Text = Read-Report $rep13
Assert-Contains $rep13Text "| frontendTypeCheck | FAIL |" "S13 the failing typecheck turns the stage FAIL"
Assert-Contains $rep13Text "full output:" "S13 the FAIL row carries the full-output path marker"
Assert-True (Test-Path $outLog13) "S13 out.log EXISTS (failure evidence is no longer lost)"
$out13 = ""
if (Test-Path $outLog13) { $out13 = [System.IO.File]::ReadAllText($outLog13, [System.Text.Encoding]::UTF8) }
Assert-Contains $out13 "exitCode: 1" "S13 out.log carries exitCode: 1"
Assert-Contains $out13 ($stubMarker13 + "-out") "S13 out.log carries the stdout marker (error text obtainable)"
Assert-Contains $out13 ($stubMarker13 + "-err") "S13 out.log carries the stderr marker"
if (Test-Path $outLog13) { Remove-Item $outLog13 -Force -ErrorAction SilentlyContinue }

# ---------- S14: timeout process-tree cleanup (DB-43 Q1-A / 跟踪-23 剩余) ----------
# stub mvn behaves per stage: for the compile goal it starts a grandchild (node, writes its PID
# to a file) then hangs; for the other goals it exits 0 immediately (so only ONE grandchild is
# ever spawned). compile timeoutSeconds=2 -> the runner times out and must clean the WHOLE tree.
# The old Kill()-only behaviour leaves the grandchild alive (red); taskkill /T cleans it (green).
# Both the grandchild and the hang-loop redirect to nul so they never hold the runner's stdout
# pipe (an inherited pipe handle would block the harness redirection - a red-phase-only hang).
# The selftest kills any surviving grandchild itself so a red run never leaks an orphan process.
Write-Output ""
Write-Output "S14 [timeout process-tree cleanup] expect: FAIL 'timed out' + out.log '(TIMED OUT)' + grandchild PID gone"
$fix = New-Fixture "s14"
Initialize-FixtureGit $fix
$stubDir14 = Join-Path $fix "stub-bin"
New-Item -ItemType Directory -Path $stubDir14 -Force | Out-Null
$childPidFile14 = Join-Path $fix "child.pid"
$childJs14 = Join-Path $fix "child.js"
$stubMarker14 = "DB43-S14-STUB-MARKER"
[System.IO.File]::WriteAllText($childJs14, "require('fs').writeFileSync(process.argv[2], String(process.pid)); try { require('fs').closeSync(1); } catch (e) {} try { require('fs').closeSync(2); } catch (e) {} setInterval(function () {}, 1000);" + [Environment]::NewLine, $utf8NoBom)
[System.IO.File]::WriteAllText((Join-Path $stubDir14 "mvn.cmd"),
    ("@echo off" + [Environment]::NewLine +
     "echo " + $stubMarker14 + [Environment]::NewLine +
     "echo %* | findstr /c:`"compile`" >nul" + [Environment]::NewLine +
     "if errorlevel 1 exit /b 0" + [Environment]::NewLine +
     "start /b node `"" + $childJs14 + "`" `"" + $childPidFile14 + "`" >nul 2>&1" + [Environment]::NewLine +
     "ping -n 61 127.0.0.1 >nul 2>&1" + [Environment]::NewLine +
     "exit /b 0" + [Environment]::NewLine),
    $utf8NoBom)
$cfg14 = New-FixtureConfig $fix "cfg-s14.json" $true $realJavaHome $null
$cfgObj14 = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg14, [System.Text.Encoding]::UTF8))
# compile 段在真配置中无 timeoutSeconds 属性（仅 unitTest 有）——先补属性再设值（V1.5 起的可配置面）
Add-Member -InputObject $cfgObj14.stages.compile -MemberType NoteProperty -Name timeoutSeconds -Value 2 -Force
[System.IO.File]::WriteAllText($cfg14, ($cfgObj14 | ConvertTo-Json -Depth 10), $utf8NoBom)
$rep14 = Join-Path $script:workDir "s14-report.md"
$outLog14 = Join-Path $env:TEMP "ctds-gate-compile-out.log"
$savedPath14 = $env:PATH
try {
    $env:PATH = $stubDir14 + ";" + $env:PATH
    $r14 = Invoke-Runner $fix $cfg14 $rep14 "selftest-s14-timeout-tree" -detached
} finally { $env:PATH = $savedPath14 }
Assert-True ($r14.ExitCode -eq 1) ("S14 exit code 1 (got " + $r14.ExitCode + ")")
$rep14Text = Read-Report $rep14
Assert-Contains $rep14Text "| compile | FAIL |" "S14 compile FAIL on timeout"
Assert-Contains $rep14Text "timed out after 2s" "S14 the FAIL names the timeout budget"
Assert-Contains $rep14Text "timeout sentinel -1 is NOT a process exit code" "S14 the timeout row explicitly separates the -1 sentinel from a process exit code"
Assert-Contains $rep14Text "full output:" "S14 the timeout FAIL row carries the full-output path"
Assert-Contains $rep14Text "| lint | PASS |" "S14 the other Maven stages still ran (gate was NOT aborted)"
Assert-True (Test-Path $outLog14) "S14 out.log EXISTS for the timeout state"
$out14 = ""
if (Test-Path $outLog14) { $out14 = [System.IO.File]::ReadAllText($outLog14, [System.Text.Encoding]::UTF8) }
Assert-Contains $out14 "(TIMED OUT)" "S14 out.log marks the TIMED OUT state"
Assert-Contains $out14 "[sentinel: -1 is not a process exit code]" "S14 out.log separates the -1 sentinel from a real process exit code"
Assert-Contains $out14 $stubMarker14 "S14 out.log carries the partial output captured before the timeout"
$childPid14 = 0
if (Test-Path $childPidFile14) {
    $childPidText14 = ([System.IO.File]::ReadAllText($childPidFile14, [System.Text.Encoding]::UTF8)).Trim()
    $null = [int]::TryParse($childPidText14, [ref]$childPid14)
}
$childAlive14 = $false
if ($childPid14 -gt 0) { $childAlive14 = $null -ne (Get-Process -Id $childPid14 -ErrorAction SilentlyContinue) }
Assert-True (-not $childAlive14) ("S14 the grandchild was cleaned up with the tree (pid " + $childPid14 + " alive=" + $childAlive14 + ")")
# 兜底：红相期旧实现仅杀 cmd.exe，node 幸存——由 selftest 收杀掉，绝不留孤儿进程
if ($childAlive14) { try { Stop-Process -Id $childPid14 -Force -ErrorAction SilentlyContinue } catch { } }
foreach ($n in @("compile", "lint", "unitTest")) {
    $p = Join-Path $env:TEMP ("ctds-gate-" + $n + "-out.log")
    if (Test-Path $p) { Remove-Item $p -Force -ErrorAction SilentlyContinue }
}

# ---------- S15: gateSelfTest executor wiring (DB-07 编排师裁定 C, config V1.8, ADR-018 V1.5) ----------
# enabled=true 时执行器必须实跑 <tool> 并把退出码映射为报告行：0=PASS / 1=FAIL / 2=ERROR；
# tool 指向不存在文件 = ERROR。绿/红/ERROR/缺文件四探针。stub 只写标记输出——fixture 内跑真实
# selftest 会递归（门禁→selftest→fixture 门禁→selftest），故用 stub 验证接线与映射；真实
# selftest 的回归由 V2 基线与启用后 V3 全量门禁（真实链）覆盖。
Write-Output ""
Write-Output "S15 [gateSelfTest executor] expect: exit 0 -> PASS row/exit 0; exit 1 -> FAIL row/exit 1; exit 2 -> ERROR row/exit 2; tool missing -> ERROR row/exit 2"
$s15Probes = @(
    @{ Name = "green";   Code = 0;    Verdict = "PASS" },
    @{ Name = "spaces";  Code = 0;    Verdict = "PASS" },
    @{ Name = "red";     Code = 1;    Verdict = "FAIL" },
    @{ Name = "error";   Code = 2;    Verdict = "ERROR" },
    @{ Name = "hang";    Code = 1;    Verdict = "FAIL" },
    @{ Name = "missing"; Code = $null; Verdict = "ERROR" },
    @{ Name = "illegal"; Code = 2;    Verdict = "ERROR" }
)
foreach ($probe in $s15Probes) {
    $fix15 = New-Fixture ("s15-" + $probe.Name)
    Initialize-FixtureGit $fix15
    $gstDir15 = Join-Path $fix15 "scripts\gates"
    New-Item -ItemType Directory -Path $gstDir15 -Force | Out-Null
    $cfg15 = New-FixtureConfig $fix15 ("cfg-s15-" + $probe.Name + ".json") $false "" $null
    $cfg15Obj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg15, [System.Text.Encoding]::UTF8))
    $cfg15Obj.stages.gateSelfTest.enabled = $true
    $stubMarker15 = ""
    if ($probe.Name -eq "hang") {
        # hang 探针（④ F-2）：stub 挂起 60s，fixture config 把该段 timeoutSeconds 设为 2——锚定
        # 执行器超时分支（FAIL "timed out after 2s" + full output 取证）；S14 同款 detached 调用
        # （超时注入场景不重定向 std，断言全在报告文件上）
        $stubMarker15 = "DB07-S15-STUB-HANG"
        # [Console]::Out + Flush：PS 5.1 重定向 stdout 时输出经 PowerShell 缓冲，挂起中被 kill 会丢失
        # ——直写进程 stdout 并 flush，保证"stub 确已启动且其输出已进入取证"可被断言
        [System.IO.File]::WriteAllText((Join-Path $gstDir15 "selftest.ps1"),
            ("[Console]::Out.WriteLine('" + $stubMarker15 + "'); [Console]::Out.Flush()" + [Environment]::NewLine + "Start-Sleep -Seconds 60" + [Environment]::NewLine + "exit 0" + [Environment]::NewLine),
            $utf8NoBom)
        Add-Member -InputObject $cfg15Obj.stages.gateSelfTest -MemberType NoteProperty -Name timeoutSeconds -Value 2 -Force
    } elseif ($probe.Name -eq "missing") {
        # 缺文件探针：tool 指向不存在的脚本（fixture 内连 stub 都不放）
        $cfg15Obj.stages.gateSelfTest.tool = "scripts/gates/zz-no-such-selftest.ps1"
    } elseif ($probe.Name -eq "illegal") {
        # 卡2b B1：tool 含非法字符 '&'——白名单必须早于 Join-Path/Test-Path/进程启动；
        # 不放置 stub（若校验顺序被回退，旧行为会是 "selftest script not found" 而非 "NOT executed"）。
        $cfg15Obj.stages.gateSelfTest.tool = "scripts/gates/selftest.ps1 & whoami"
    } else {
        $stubMarker15 = ("DB07-S15-STUB-" + $probe.Name.ToUpper())
        $stubBody15 = "Write-Output '" + $stubMarker15 + "'" + [Environment]::NewLine
        if ($probe.Code -eq 0) {
            # 退出 0 的探针 stub 还打印 selftest 末行摘要——验证执行器 PASS 详情的摘要解析分支
            $stubBody15 += "Write-Output 'SELFTEST PASS - 3 assertion(s), 0 failure(s)'" + [Environment]::NewLine
        }
        $stubBody15 += "exit " + $probe.Code + [Environment]::NewLine
        if ($probe.Name -eq "spaces") {
            # 空格路径探针：stub 放"scripts\gates dir"（带空格目录）、tool 指向它——锚定执行器
            # argLine 必须给 -File 路径加引号（仓库根路径含空格：E:\AI Projects\...；未加引号会被
            # powershell 命令行解析截断成" cannot find path"类失败）
            $spacedDir15 = Join-Path $fix15 "scripts\gates dir"
            New-Item -ItemType Directory -Path $spacedDir15 -Force | Out-Null
            [System.IO.File]::WriteAllText((Join-Path $spacedDir15 "selftest.ps1"), $stubBody15, $utf8NoBom)
            $cfg15Obj.stages.gateSelfTest.tool = "scripts/gates dir/selftest.ps1"
        } else {
            [System.IO.File]::WriteAllText((Join-Path $gstDir15 "selftest.ps1"), $stubBody15, $utf8NoBom)
        }
    }
    [System.IO.File]::WriteAllText($cfg15, ($cfg15Obj | ConvertTo-Json -Depth 10), $utf8NoBom)
    $rep15 = Join-Path $script:workDir ("s15-" + $probe.Name + "-report.md")
    if ($probe.Name -eq "hang") {
        # hang 探针走 detached（S14 同款：超时注入不重定向 std，断言全在报告文件上）
        $r15 = Invoke-Runner $fix15 $cfg15 $rep15 ("selftest-s15-gateselftest-" + $probe.Name) -detached
    } else {
        $r15 = Invoke-Runner $fix15 $cfg15 $rep15 ("selftest-s15-gateselftest-" + $probe.Name)
    }
    $rep15Text = Read-Report $rep15
    if ($probe.Name -eq "missing") {
        Assert-True ($r15.ExitCode -eq 2) ("S15 missing probe exit code 2 (got " + $r15.ExitCode + ")")
        Assert-Contains $rep15Text "| gateSelfTest | ERROR |" "S15 missing probe: gateSelfTest reports ERROR"
        Assert-Contains $rep15Text "selftest script not found" "S15 missing probe: the ERROR names the missing script"
    } elseif ($probe.Name -eq "illegal") {
        # 卡2b B1：非法 tool 字符 = 拒绝执行（ERROR/2），且行文必须证明"命令没有启动"
        Assert-True ($r15.ExitCode -eq 2) ("S15 illegal probe exit code 2 (got " + $r15.ExitCode + ")")
        Assert-Contains $rep15Text "| gateSelfTest | ERROR |" "S15 illegal probe: gateSelfTest reports ERROR"
        Assert-Contains $rep15Text "Illegal characters" "S15 illegal probe: the ERROR names the illegal-character cause"
        Assert-Contains $rep15Text "stage SKIPPED, command NOT executed" "S15 illegal probe: the R5 promise - no command is launched from an illegal tool value"
        Assert-NotContains $rep15Text "selftest script not found" "S15 illegal probe: the whitelist runs BEFORE path resolution (old order regression would print 'not found')"
    } else {
        Assert-True ($r15.ExitCode -eq $probe.Code) ("S15 " + $probe.Name + " probe exit code " + $probe.Code + " (got " + $r15.ExitCode + ")")
        Assert-Contains $rep15Text ("| gateSelfTest | " + $probe.Verdict + " |") ("S15 " + $probe.Name + " probe: gateSelfTest reports " + $probe.Verdict)
        if ($probe.Code -eq 0) {
            Assert-Contains $rep15Text "3 assertions, 0 failures" ("S15 " + $probe.Name + " probe: PASS detail carries the parsed selftest summary")
            Assert-NotContains $rep15Text "gateSelfTest | PENDING" ("S15 " + $probe.Name + " probe: no PENDING row when the executor ran (no silent double-bookkeeping)")
            # ④ F-1：行序锚——执行器必须位于全阶段之首（selftest 开场/收尾清理及其 fixture 均写
            # %TEMP% 固定名 ctds-gate-*-out.log；置首保护本运行先前阶段的失败取证，下移即破坏）
            Assert-True ($rep15Text.IndexOf("| gateSelfTest |") -lt $rep15Text.IndexOf("| secretsScan |")) ("S15 " + $probe.Name + " probe: the executor row precedes secretsScan (first-stage invariant)")
        } else {
            if ($probe.Name -eq "hang") {
                # 超时行按既有口径（同 mvn/npm 段）不带输出尾段——行文锚 + full output 取证深锚
                Assert-Contains $rep15Text "timed out after 2s" "S15 hang probe: the FAIL names the timeout budget (executor timeout branch anchored)"
                Assert-Contains $rep15Text "full output:" "S15 hang probe: the FAIL row carries the full-output path"
                $mHang = [regex]::Match($rep15Text, "full output: (.+ctds-gate-gateSelfTest-out\.log)")
                if ($mHang.Success -and (Test-Path $mHang.Groups[1].Value.Trim())) {
                    $hangOut = [System.IO.File]::ReadAllText($mHang.Groups[1].Value.Trim(), [System.Text.Encoding]::UTF8)
                    Assert-Contains $hangOut "stage: gateSelfTest" "S15 hang probe: out.log carries the stage summary line (DB-43 format)"
                    Assert-Contains $hangOut "exitCode: -1 (TIMED OUT)" "S15 hang probe: out.log marks the TIMED OUT state"
                    Assert-Contains $hangOut $stubMarker15 "S15 hang probe: out.log carries the stub output captured before the kill"
                } else {
                    Assert-True $false "S15 hang probe: the reported out.log path is present and readable"
                }
            } else {
                # marker 仅对真实生成 stub 的探针断言（missing 探针无 stub，marker 为空——避免恒真断言）
                if ($stubMarker15 -ne "") {
                    Assert-Contains $rep15Text $stubMarker15 ("S15 " + $probe.Name + " probe: the stub marker reached the report evidence")
                }
                Assert-Contains $rep15Text "full output:" ("S15 " + $probe.Name + " probe: the " + $probe.Verdict + " row carries the full-output path")
                if ($probe.Name -eq "red") {
                    Assert-Contains $rep15Text "runner self-check FAILED" "S15 red probe: the FAIL says the gate cannot vouch for this run"
                }
                if ($probe.Name -eq "error") {
                    Assert-Contains $rep15Text "harness error" "S15 error probe: the ERROR says exit 2 is not a code verdict"
                }
            }
        }
    }
}

# ---------- S19: config visibility (卡2b B4 + B10) ----------
# B10：缺段必须 fail-closed（config.stages.<name> ERROR + exit 2 + 报告照写），不得静默跳过；
# B4：enabled=false 且无 PENDING* 状态必须有 <name>.disabled SKIP 可见行（GREEN 语义不变）。
# 旧运行器两者都静默（红相归档见 build-output/card2b-red-b10-*.log / -b4-*.log）。
Write-Output ""
Write-Output "S19 [config visibility] expect: S19-a missing stage -> ERROR/exit 2; S19-b disabled-without-PENDING -> visible SKIP/GREEN"
$fix19a = New-Fixture "s19a"
Initialize-FixtureGit $fix19a
$cfg19a = New-FixtureConfig $fix19a "cfg-s19a.json" $false "" $null
$cfg19aObj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg19a, [System.Text.Encoding]::UTF8))
$cfg19aObj.stages.PSObject.Properties.Remove("structureCheck")
[System.IO.File]::WriteAllText($cfg19a, ($cfg19aObj | ConvertTo-Json -Depth 10), $utf8NoBom)
$rep19a = Join-Path $script:workDir "s19a-report.md"
$r19a = Invoke-Runner $fix19a $cfg19a $rep19a "selftest-s19a-missing-stage"
Assert-True ($r19a.ExitCode -eq 2) ("S19-a exit code 2 (got " + $r19a.ExitCode + ")")
Assert-True (Test-Path $rep19a) "S19-a the report is still written for a broken config (evidence is never lost)"
$rep19aText = Read-Report $rep19a
Assert-Contains $rep19aText "config.stages.structureCheck | ERROR |" "S19-a a missing stage section is reported as config.stages.<name> ERROR"
Assert-Contains $rep19aText "missing stage section" "S19-a the ERROR explains that the stage would have been silently skipped"
Assert-Contains $rep19aText "-> ERROR" "S19-a verdict ERROR (environment/config, exit 2)"
$fix19b = New-Fixture "s19b"
Initialize-FixtureGit $fix19b
$cfg19b = New-FixtureConfig $fix19b "cfg-s19b.json" $false "" $null
$rep19b = Join-Path $script:workDir "s19b-report.md"
$r19b = Invoke-Runner $fix19b $cfg19b $rep19b "selftest-s19b-disabled-visible"
Assert-True ($r19b.ExitCode -eq 0) ("S19-b exit code 0 (got " + $r19b.ExitCode + ")")
$rep19bText = Read-Report $rep19b
Assert-Contains $rep19bText "frontendTest.disabled | SKIP |" "S19-b a disabled stage without PENDING status is visible as <name>.disabled SKIP"
Assert-Contains $rep19bText "visible by policy" "S19-b the SKIP row explains the policy (no silent disables)"
Assert-Contains $rep19bText "-> GREEN" "S19-b the visibility row does not change the GREEN semantics"

# ---------- S20: stale jacoco.exec must not poison the next coverage run (DB-144) ----------
# 背景（2026-12-01 实证）：JaCoCo agent 默认 append 写 target/jacoco.exec；coverage 段被超时强杀后
# 留下截断 exec，下一轮同模块 jacoco:report 报 "Unknown block type 0" —— 上一轮的失败变成下一轮的
# 确定性失败（代码零改动，gate-report-20261201-213657 PASS=14/FAIL=1；清 exec 后 73/73 复绿）。
# 探针：fixture 放一个截断 exec（8 字节 0x00 等价故障样本）；stub mvn 在"文件仍存在"时 exit 4
# （证明段首清理必须先于 mvn 启动）；高覆盖 jacoco.xml（900/1000 = 90% >= 70%）让数值分支可达。
# 修复后 = exit 0 + coverage PASS + exec 已不在；未修复 = stub exit 4 -> coverage FAIL（红相锚）。
Write-Output ""
Write-Output "S20 [stale jacoco.exec pre-clean] expect: coverage PASS, exit 0, stale exec removed before mvn starts"
$fix20 = New-Fixture "s20"
Initialize-FixtureGit $fix20
$staleExecDir20 = Join-Path $fix20 "common\fakecore\target"
New-Item -ItemType Directory -Path $staleExecDir20 -Force | Out-Null
[System.IO.File]::WriteAllBytes((Join-Path $staleExecDir20 "jacoco.exec"), [byte[]](0, 0, 0, 0, 0, 0, 0, 0))
$fakeJacocoDir20 = Join-Path $fix20 "common\fakecore\target\site\jacoco"
New-Item -ItemType Directory -Path $fakeJacocoDir20 -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $fakeJacocoDir20 "jacoco.xml"),
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><report name="fakecore"><counter type="LINE" missed="100" covered="900"/></report>',
    $utf8NoBom)
# stub mvn.cmd：存量 exec 仍在 = 运行器没有执行段首清理 -> exit 4（红）；已清理 -> exit 0（绿）
$stubDir20 = Join-Path $fix20 "stub-bin"
New-Item -ItemType Directory -Path $stubDir20 -Force | Out-Null
$stubMvn20 = "@echo off" + [Environment]::NewLine + 'if exist "common\fakecore\target\jacoco.exec" exit /b 4' + [Environment]::NewLine + "exit /b 0" + [Environment]::NewLine
[System.IO.File]::WriteAllText((Join-Path $stubDir20 "mvn.cmd"), $stubMvn20, $utf8NoBom)
$cfg20 = New-FixtureConfig $fix20 "cfg-s20.json" $false "" $null
$cfg20Obj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfg20, [System.Text.Encoding]::UTF8))
$cfg20Obj.stages.coverage.enabled = $true
[System.IO.File]::WriteAllText($cfg20, ($cfg20Obj | ConvertTo-Json -Depth 10), $utf8NoBom)
$rep20 = Join-Path $script:workDir "s20-report.md"
$savedPath20 = $env:PATH
$savedGh20 = $env:GITHUB_ACTIONS
$savedCi20 = $env:CI
try {
    $env:PATH = $stubDir20 + ";" + $env:PATH
    # 沿 S11 先例剥离 CI 变量：CI 形态会触发 coverage 降级探测（docker info），本探针的判定
    # 与降级无关且应锚定"本地语义"（finally 恢复，本机行为零变化）。
    Remove-Item Env:GITHUB_ACTIONS -ErrorAction SilentlyContinue
    Remove-Item Env:CI -ErrorAction SilentlyContinue
    $r20 = Invoke-Runner $fix20 $cfg20 $rep20 "selftest-s20-stale-jacoco-exec"
} finally {
    $env:PATH = $savedPath20
    if ($null -eq $savedGh20) { Remove-Item Env:GITHUB_ACTIONS -ErrorAction SilentlyContinue } else { $env:GITHUB_ACTIONS = $savedGh20 }
    if ($null -eq $savedCi20) { Remove-Item Env:CI -ErrorAction SilentlyContinue } else { $env:CI = $savedCi20 }
}
Assert-True ($r20.ExitCode -eq 0) ("S20 exit code 0 (got " + $r20.ExitCode + ")")
$rep20Text = Read-Report $rep20
Assert-Contains $rep20Text "| coverage | PASS |" "S20 coverage PASS with a stale truncated exec present before the run"
Assert-Contains $rep20Text "overall line 90%" "S20 the fake report reaches the numeric branch (90% parsed)"
Assert-True (-not $rep20Text.Contains("mvn coverage exit 4")) "S20 the stale exec must be removed BEFORE mvn starts (stub exits 4 when it still exists)"
Assert-True (-not (Test-Path (Join-Path $staleExecDir20 "jacoco.exec"))) "S20 the stale jacoco.exec is gone after the run (pre-cleaned, never appended)"

# ---------- S21: benchmark out of the normal surface (DB-145, config V1.16) ----------
# 背景（2026-12-04 实证）：语义检索基准以 10k 造数 + 50 轮断言墙钟 P95 ≤500ms，同代码同造数存在
# 快态 106ms / 慢态 1354~1440ms 两态，留在门禁 unitTest 常态面即按环境随机打红（全仓门禁 RED 唯一根因）。
# 裁定方案① = 移出常态面 + 显式开关，断言强度不降。本场景把该决定锚成四条机器断言：
# ① 配置登记（enabled=false + PENDING-MANUAL，且 unitTest goals 未夹带开关 → 不得偷偷跑或偷偷不跑）
# ② 源码开关（@EnabledIfSystemProperty(named = "ctds.bench", matches = "true")）
# ③ 强度常量（500ms / 10000 行 / 50 轮逐字保留——防"移出"被偷换成"放宽"）
# ④ 门禁报告可见（benchmark PENDING 行 + GREEN 语义不变——不静默消失）
Write-Output ""
Write-Output "S21 [benchmark out of normal surface] expect: registered PENDING-MANUAL, opt-in switch, strength kept, visible row"
$repoRoot21 = Split-Path (Split-Path $scriptDir -Parent) -Parent
$realCfg21 = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($realConfig, [System.Text.Encoding]::UTF8))
$bm21 = $realCfg21.stages.benchmark
Assert-True ($null -ne $bm21) "S21 real config registers stages.benchmark (removing the section fails closed)"
Assert-True ($null -ne $bm21 -and $bm21.enabled -eq $false) "S21 stages.benchmark is disabled (not executed by the runner)"
Assert-True ($null -ne $bm21 -and $bm21.status.ToString() -eq "PENDING-MANUAL") "S21 stages.benchmark status is PENDING-MANUAL (manual benchmark, not a gate verdict)"
Assert-True ($realCfg21.stages.unitTest.goals -notmatch 'ctds\.bench') "S21 unitTest goals never smuggle the benchmark switch (default surface stays deterministic)"
$benchSrc21 = Join-Path $repoRoot21 "services\catalog-service\src\test\java\com\ctds\catalog\CatalogSemanticSearchBenchmarkIntegrationTest.java"
Assert-True (Test-Path $benchSrc21) "S21 benchmark test source exists at its canonical path"
$benchText21 = ""
if (Test-Path $benchSrc21) { $benchText21 = [System.IO.File]::ReadAllText($benchSrc21, [System.Text.Encoding]::UTF8) }
Assert-Contains $benchText21 '@EnabledIfSystemProperty(named = "ctds.bench", matches = "true")' "S21 benchmark carries the opt-in switch (default: not run by mvn test)"
Assert-Contains $benchText21 "P95_BUDGET_MS = 500L" "S21 strength kept: P95 budget 500ms unchanged"
Assert-Contains $benchText21 "ROWS_10K = 10000" "S21 strength kept: 10k dataset unchanged"
Assert-Contains $benchText21 "ROUNDS_10K = 50" "S21 strength kept: 50 rounds unchanged"
$fix21 = New-Fixture "s21"
Initialize-FixtureGit $fix21
$cfg21 = New-FixtureConfig $fix21 "cfg-s21.json" $false "" $null
$rep21 = Join-Path $script:workDir "s21-report.md"
$r21 = Invoke-Runner $fix21 $cfg21 $rep21 "selftest-s21-benchmark-pending"
Assert-True ($r21.ExitCode -eq 0) ("S21 exit code 0 (got " + $r21.ExitCode + ")")
$rep21Text = Read-Report $rep21
Assert-Contains $rep21Text "| benchmark | PENDING | PENDING-MANUAL" "S21 the manual benchmark is visible in every gate report (no silent removal)"
Assert-Contains $rep21Text "-> GREEN" "S21 the PENDING row keeps the GREEN semantics (SKIP/PENDING never fail a gate)"

# ---------- S15 收尾护栏（④ F-8）：把递归守卫从"约定"升级为"机器强制" ----------
# New-FixtureConfig 集中强制关闭 + 补回 status；若未来新场景绕过该 helper 直接复制真实 config
# （enabled=true）当 fixture 配置，将触发"门禁→selftest→fixture 门禁→selftest"无限递归。
# 收尾前统一扫描本运行产生的全部 fixture 配置（S15 显式开启的 cfg-s15-*.json 按名豁免）。
Write-Output ""
Write-Output "S15 guard scan: every non-S15 fixture config must keep gateSelfTest in the disabled state"
$s15GuardBad = @()
foreach ($cfgGuardFile in (Get-ChildItem $script:workDir -Recurse -Filter "cfg*.json" -ErrorAction SilentlyContinue)) {
    if ($cfgGuardFile.Name -like "cfg-s15-*.json") { continue }
    $cfgGuardObj = ConvertFrom-Json -InputObject ([System.IO.File]::ReadAllText($cfgGuardFile.FullName, [System.Text.Encoding]::UTF8))
    $gstGuard = $cfgGuardObj.stages.gateSelfTest
    if ($null -eq $gstGuard -or $gstGuard.enabled -ne $false -or $gstGuard.status -notlike "PENDING*") {
        $s15GuardBad += ($cfgGuardFile.Name + " (enabled=" + $(if ($null -eq $gstGuard) { "<absent>" } else { $gstGuard.enabled }) + ", status=" + $(if ($null -eq $gstGuard) { "<absent>" } else { $gstGuard.status }) + ")")
    }
}
Assert-True ($s15GuardBad.Count -eq 0) ("S15 guard scan: all non-S15 fixture configs keep gateSelfTest disabled + PENDING status" + $(if ($s15GuardBad.Count -gt 0) { " <violations: " + ($s15GuardBad -join " ; ") + ">" } else { "" }))

} catch {
    Write-Output ""
    Write-Output ("[HARNESS-ERROR] " + $_.Exception.Message + " | " + $_.ScriptStackTrace)
    Write-Output ("fixture workdir kept for inspection: " + $script:workDir)
    exit 2
}

Write-Output ""
if ($script:failures -eq 0) {
    Write-Output ("SELFTEST PASS - " + $script:assertions + " assertion(s), 0 failure(s)")
} else {
    Write-Output ("SELFTEST FAIL - " + $script:assertions + " assertion(s), " + $script:failures + " failure(s)")
}
# DB-43：收尾统一清理本次运行产生的全部 out.log（S11/S11b 的 coverage/mutationTest FAIL 也会
# 落盘——fixture 运行写的是同一固定名，绝不把 fixture 产物留在真实门禁的记录位上）
foreach ($produced in (Get-ChildItem $env:TEMP -Filter "ctds-gate-*-out.log" -ErrorAction SilentlyContinue)) {
    Remove-Item $produced.FullName -Force -ErrorAction SilentlyContinue
}
if ($KeepFixture -or $script:failures -gt 0) {
    Write-Output ("fixture workdir kept for inspection: " + $script:workDir)
} else {
    Remove-Item -Path $script:workDir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output "fixture workdir removed (all scenarios passed)"
}
if ($script:failures -gt 0) { exit 1 }
exit 0
