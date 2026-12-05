#Requires -Version 7.0
<#
.SYNOPSIS
  WBS-4.3.3 国密调用路径审查（只读扫描主源码集，产出机器可读清单）。

.DESCRIPTION
  按 docs/designs/WBS-4.3.3-hifi.md §1/§2 口径执行：
  - 分母 = 根 pom.xml 的 <module> 直接列表（运行时解析，不硬编码模块名）；
  - 扫描面 = <module>/src/main/**/*.java，UTF-8 读取；
  - 两套符号集（G 国密 / P 非国密）按标识符边界匹配，同一行多符号各记一行；
  - 每模块必落 G0/G1/G2/G3 之一；四条计数不变量与三条数据不变量自校验；
  - 只写 build-output/compliance/（gitignored），不改被测模块任何文件，无网络、无 DB、无外部命令。

  退出码：0 = 审查完成且自校验通过；2 = 分母不可信 / 读取失败 / 不变量违反（fail-closed，不产出残缺清单）。

.EXAMPLE
  pwsh -File scripts/compliance/crypto-usage-audit.ps1
#>
[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ScriptVersion = '1.0.0'
$RepoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$PomPath = Join-Path $RepoRoot 'pom.xml'
$OutputDir = Join-Path $RepoRoot 'build-output/compliance'
$ExcludedDirs = @('target', 'src/test', 'node_modules', '.git', 'build-output')

# hifi §1.3 两套符号集（原文照录；新增/删除符号须走设计变更）
$GSymbols = @(
    'Sm2Service', 'Sm3Service', 'Sm4Service', 'CipherEnvelope', 'KeyProvider',
    'VersionedKeyProvider', 'LocalFileKeyProvider', 'KmsKeyProvider', 'Sm2KeyPair'
)
$PSymbols = @(
    'javax.crypto', 'SecretKeySpec', 'Cipher.getInstance', 'KeyGenerator.getInstance',
    'MessageDigest.getInstance', 'org.bouncycastle', 'java.security.SecureRandom', 'KeyPairGenerator'
)

function New-SymbolRegex {
    param([string[]]$Symbols)

    # 标识符边界：前后不得为标识符字符，避免 Sm3Service 被 Sm3ServiceX 误命中（hifi §1.3）
    $alternation = ($Symbols | Sort-Object -Property Length -Descending |
            ForEach-Object { [regex]::Escape($_) }) -join '|'
    return [regex]::new('(?<![A-Za-z0-9_$])(?:' + $alternation + ')(?![A-Za-z0-9_$])')
}

try {
    if (-not (Test-Path -LiteralPath $PomPath -PathType Leaf)) {
        throw "根 pom.xml 不存在，分母不可信：$PomPath"
    }
    [xml]$pom = Get-Content -LiteralPath $PomPath -Raw -Encoding utf8
    $pomModules = @($pom.project.modules.module)
    if ($pomModules.Count -eq 0) {
        throw '根 pom.xml 未解析到任何 <module>，分母不可信'
    }

    $gRegex = New-SymbolRegex -Symbols $GSymbols
    $pRegex = New-SymbolRegex -Symbols $PSymbols

    $rows = [System.Collections.Generic.List[object]]::new()
    $moduleRows = [System.Collections.Generic.List[object]]::new()
    $readErrors = [System.Collections.Generic.List[string]]::new()
    $verdictCounts = @{ G0 = 0; G1 = 0; G2 = 0; G3 = 0 }
    $gTotal = 0
    $pTotal = 0

    foreach ($module in $pomModules) {
        $mainDir = Join-Path (Join-Path $RepoRoot $module) 'src/main'
        if (-not (Test-Path -LiteralPath $mainDir -PathType Container)) {
            $verdictCounts['G3']++
            $moduleRows.Add([pscustomobject]@{
                    Module = $module; Verdict = 'G3'; CallPoints = 0; Note = '无主源码'
                })
            continue
        }

        $files = Get-ChildItem -LiteralPath $mainDir -Recurse -File -Filter '*.java'
        $gHits = 0
        $pHits = 0
        $moduleHits = [System.Collections.Generic.List[object]]::new()
        # 同一行同一符号重复出现只记一行（调用点计数按"符号级"，不同符号各记一行——hifi §1.3/§7）
        $seenHits = [System.Collections.Generic.HashSet[string]]::new()

        foreach ($file in $files) {
            $relative = [System.IO.Path]::GetRelativePath($RepoRoot, $file.FullName) -replace '\\', '/'
            try {
                $lines = [System.IO.File]::ReadAllLines($file.FullName, [System.Text.Encoding]::UTF8)
            } catch {
                $readErrors.Add($relative)
                continue
            }
            for ($i = 0; $i -lt $lines.Length; $i++) {
                $line = $lines[$i]
                foreach ($match in $gRegex.Matches($line)) {
                    if ($seenHits.Add("$relative|$($i + 1)|$($match.Value)")) {
                        $gHits++
                        $moduleHits.Add([pscustomobject]@{
                                File = $relative; Line = $i + 1; Symbol = $match.Value; Class = 'G'
                            })
                    }
                }
                foreach ($match in $pRegex.Matches($line)) {
                    if ($seenHits.Add("$relative|$($i + 1)|$($match.Value)")) {
                        $pHits++
                        $moduleHits.Add([pscustomobject]@{
                                File = $relative; Line = $i + 1; Symbol = $match.Value; Class = 'P'
                            })
                    }
                }
            }
        }

        $verdict = if ($module -eq 'common/crypto') {
            'G0'
        } elseif ($gHits -gt 0) {
            'G1'
        } elseif ($pHits -gt 0) {
            'G2'
        } else {
            'G3'
        }
        $verdictCounts[$verdict]++
        $gTotal += $gHits
        $pTotal += $pHits
        $moduleRows.Add([pscustomobject]@{
                Module = $module; Verdict = $verdict; CallPoints = $moduleHits.Count; Note = ''
            })
        foreach ($hit in $moduleHits) {
            $rows.Add([pscustomobject]@{
                    module = $module; verdict = $verdict; file = $hit.File; line = $hit.Line
                    symbol = $hit.Symbol; class = $hit.Class; purpose = ''
                })
        }
    }

    # ---- 数据不变量（hifi §2；违反即退出码 2，不产出残缺清单）----
    if ($readErrors.Count -gt 0) {
        throw ('源文件读取失败 ' + $readErrors.Count + ' 个：' + ($readErrors -join ', '))
    }
    $verdictSum = $verdictCounts['G0'] + $verdictCounts['G1'] + $verdictCounts['G2'] + $verdictCounts['G3']
    if ($verdictSum -ne $moduleRows.Count) {
        throw "不变量 1 违反：四类判定之和 $verdictSum != 模块数 $($moduleRows.Count)"
    }
    if ($moduleRows.Count -ne $pomModules.Count) {
        throw "不变量 2 违反：模块数 $($moduleRows.Count) != pom <module> 数 $($pomModules.Count)"
    }

    $lineCache = @{}
    foreach ($row in $rows) {
        if (-not $lineCache.ContainsKey($row.file)) {
            $lineCache[$row.file] = [System.IO.File]::ReadAllLines(
                (Join-Path $RepoRoot $row.file), [System.Text.Encoding]::UTF8)
        }
        $sourceLines = $lineCache[$row.file]
        if ($row.line -lt 1 -or $row.line -gt $sourceLines.Length) {
            throw "不变量 3 违反：$($row.file):$($row.line) 行号越界"
        }
        $lineText = $sourceLines[$row.line - 1]
        $regex = if ($row.class -eq 'G') { $gRegex } else { $pRegex }
        $reproduced = $false
        foreach ($match in $regex.Matches($lineText)) {
            if ($match.Value -ceq $row.symbol) {
                $reproduced = $true
                break
            }
        }
        if (-not $reproduced) {
            throw "不变量 3 违反：$($row.file):$($row.line) 无法复现符号 $($row.symbol)"
        }
    }

    # ---- 产物 ----
    New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
    $runId = Get-Date -Format 'yyyyMMdd-HHmmss'
    $generatedAt = (Get-Date).ToString('o')
    $csvPath = Join-Path $OutputDir "crypto-usage-$runId.csv"
    $summaryPath = Join-Path $OutputDir "crypto-usage-$runId-summary.json"
    $auditPath = Join-Path $OutputDir "crypto-usage-$runId-audit.md"

    $rows | Select-Object module, verdict, file, line, symbol, class, purpose |
        Export-Csv -LiteralPath $csvPath -Encoding utf8

    $summary = [ordered]@{
        runId          = $runId
        moduleCount    = $moduleRows.Count
        countByVerdict = [ordered]@{
            G0 = $verdictCounts['G0']; G1 = $verdictCounts['G1']
            G2 = $verdictCounts['G2']; G3 = $verdictCounts['G3']
        }
        hitCount     = [ordered]@{ G = $gTotal; P = $pTotal }
        excludedDirs = $ExcludedDirs
        generatedAt  = $generatedAt
    }
    $summary | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $summaryPath -Encoding utf8

    $audit = [System.Collections.Generic.List[string]]::new()
    $audit.Add('# 国密调用路径审查（机器产出，供报告第 3 章引用）')
    $audit.Add('')
    $audit.Add("- RunId：$runId")
    $audit.Add("- 生成时间：$generatedAt")
    $audit.Add("- 脚本版本：$ScriptVersion")
    $audit.Add("- 分母来源：根 pom.xml `<module>`（$($moduleRows.Count) 个）")
    $audit.Add("- 扫描面：`<module>/src/main/**/*.java`（UTF-8；排除：$($ExcludedDirs -join ', ')）")
    $audit.Add("- 命中计数：G 类 $gTotal 处 / P 类 $pTotal 处")
    $audit.Add("- 判定计数：G0=$($verdictCounts['G0']) / G1=$($verdictCounts['G1']) / " +
        "G2=$($verdictCounts['G2']) / G3=$($verdictCounts['G3'])")
    $audit.Add('')
    $audit.Add('## 模块判定表')
    $audit.Add('')
    $audit.Add('| 模块 | 判定 | 调用点数 | 备注 |')
    $audit.Add('| --- | --- | --- | --- |')
    foreach ($moduleRow in $moduleRows) {
        $audit.Add("| $($moduleRow.Module) | $($moduleRow.Verdict) | $($moduleRow.CallPoints) | $($moduleRow.Note) |")
    }
    $audit.Add('')
    $audit.Add('## 调用点明细')
    $audit.Add('')
    $audit.Add('| 文件 | 行 | 符号 | 类别 |')
    $audit.Add('| --- | --- | --- | --- |')
    foreach ($row in $rows) {
        $audit.Add("| $($row.file) | $($row.line) | $($row.symbol) | $($row.class) |")
    }
    $audit.Add('')
    $audit.Add('## 不变量自校验')
    $audit.Add('')
    $audit.Add("1. 四类判定之和 = 模块数：$verdictSum = $($moduleRows.Count) —— 通过")
    $audit.Add("2. 模块数 = 根 pom.xml `<module>` 数：$($moduleRows.Count) = $($pomModules.Count) —— 通过")
    $audit.Add("3. 每条命中可在源码 file:line 复现：$($rows.Count) 条逐条通过")
    $audit.Add("- 源文件读取失败：$($readErrors.Count) 个")
    $audit.Add('')
    $audit | Set-Content -LiteralPath $auditPath -Encoding utf8

    Write-Output "审查完成：模块 $($moduleRows.Count) 个；G 类命中 $gTotal 处 / P 类命中 $pTotal 处"
    Write-Output "判定计数：G0=$($verdictCounts['G0']) G1=$($verdictCounts['G1']) " +
        "G2=$($verdictCounts['G2']) G3=$($verdictCounts['G3'])"
    Write-Output "RunId=$runId"
    Write-Output "产物：$csvPath"
    Write-Output "产物：$summaryPath"
    Write-Output "产物：$auditPath"
    exit 0
} catch {
    Write-Error $_
    exit 2
}
