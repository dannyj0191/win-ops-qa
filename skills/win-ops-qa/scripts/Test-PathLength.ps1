<#
.SYNOPSIS
    装机匠 · 路径长度检查脚本（只读，Windows PowerShell 5.1 兼容）

.DESCRIPTION
    用于诊断"安装失败是因为完整路径超过系统限制（MAX_PATH 260）"类问题：
    1) 读取长路径支持开关 LongPathsEnabled；
    2) 报告用户目录 / LOCALAPPDATA / TEMP / PATH 的字符长度；
    3) 扫描指定目录下最长的完整路径，统计 >= 阈值 与 >= 260 的条目数，列出 Top 10 最长路径。
    本脚本不修改任何系统设置、不写注册表、不删文件（仅写出报告文件本身）。

.PARAMETER Path
    要扫描的目录，可多个（如 -Path "D:\LangBot","C:\Users\Administrator\AppData\Local\LangBot"）。
    不传则只报告开关与环境路径长度。

.PARAMETER Threshold
    关注阈值（默认 200）。完整路径长度 >= 阈值的条目计入"偏长"，>= 260 计入"超限"。

.PARAMETER OutFile
    可选：把报告同时写入 Markdown 文件。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File Test-PathLength.ps1 -Path "D:\LangBot" -Threshold 200
#>
[CmdletBinding()]
param(
    [string[]]$Path = @(),
    [int]$Threshold = 200,
    [string]$OutFile = ''
)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
$now = Get-Date

$out = New-Object System.Collections.Generic.List[string]
$issues = New-Object System.Collections.Generic.List[string]
function Add-Line([string]$t = '') { [void]$out.Add($t) }
function Add-Issue([string]$t) { [void]$issues.Add($t) }
function Esc([object]$v) {
    if ($null -eq $v) { return '' }
    $s = [string]$v
    $s = $s.Replace('|', '\|').Replace("`r`n", ' ').Replace("`n", ' ').Replace("`r", ' ')
    return $s.Trim()
}

# 兼容 powershell -File 调用：多值参数可能作为单个字符串传入
$Path = @($Path | ForEach-Object { $_ -split '[,;]+' } | Where-Object { $_ })

Add-Line '# 路径长度检查报告（只读）'
Add-Line ''
Add-Line ('- 采集时间：' + $now.ToString('yyyy-MM-dd HH:mm:ss'))
Add-Line ('- 计算机名：' + $env:COMPUTERNAME)
Add-Line ('- 关注阈值：' + $Threshold + ' 字符；系统限制：MAX_PATH = 260 字符')
Add-Line ''
Add-Line '> 本报告由 Test-PathLength.ps1 生成：**纯只读检查，未修改任何系统状态**。'
Add-Line ''

# ============ 1. 长路径开关 ============
Add-Line '## 1. 长路径支持开关'
Add-Line ''
Add-Line '| 项目 | 值 | 说明 |'
Add-Line '|---|---|---|'
$lpVal = $null
try {
    $lpVal = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -ErrorAction Stop).LongPathsEnabled
} catch { $lpVal = $null }
if ($null -eq $lpVal) {
    Add-Line '| LongPathsEnabled | 不可用 | 读取注册表失败，按未开启处理 |'
    Add-Issue '无法读取长路径开关（LongPathsEnabled），MAX_PATH 260 限制可能生效'
} elseif ([int]$lpVal -eq 1) {
    Add-Line '| LongPathsEnabled | 1（开启） | 已启用长路径支持；注意部分旧工具/脚本仍按 260 字符截断 |'
} else {
    Add-Line ('| LongPathsEnabled | ' + $lpVal + '（关闭） | MAX_PATH 260 限制生效 |')
    Add-Issue '未启用长路径支持（LongPathsEnabled=0）：完整路径超过 260 字符的安装（venv/site-packages/node_modules 等）可能失败，建议装到短路径，或经用户确认后开启长路径'
}
Add-Line ''

# ============ 2. 关键路径长度 ============
Add-Line '## 2. 关键环境路径长度'
Add-Line ''
Add-Line '| 路径类型 | 长度（字符） | 路径 | 判定 |'
Add-Line '|---|---|---|---|'
$keyPaths = @(
    @{ Name = '用户目录 (USERPROFILE)'; Value = [string]$env:USERPROFILE },
    @{ Name = 'LOCALAPPDATA'; Value = [string]$env:LOCALAPPDATA },
    @{ Name = 'TEMP'; Value = [string]$env:TEMP },
    @{ Name = '当前目录'; Value = (Get-Location).Path }
)
foreach ($kp in $keyPaths) {
    $len = $kp.Value.Length
    $flag = '正常'
    if ($len -ge 45) { $flag = '偏长' }
    if ($len -ge 80) { $flag = '过长' }
    Add-Line ('| ' + $kp.Name + ' | ' + $len + ' | ' + (Esc $kp.Value) + ' | ' + $flag + ' |')
    if ($kp.Name -eq '用户目录 (USERPROFILE)' -and $len -ge 45) {
        Add-Issue ('用户目录路径较长（' + $len + ' 字符），安装目录建议选短路径（如 D:\App），避免完整路径超过 260 字符')
    }
}
$pathLen = ([string]$env:PATH).Length
$pathFlag = '正常'
if ($pathLen -ge 1500) { $pathFlag = '偏长' }
if ($pathLen -ge 2047) { $pathFlag = '过长' }
Add-Line ('| PATH 环境变量 | ' + $pathLen + ' | （系统 + 用户合并） | ' + $pathFlag + ' |')
if ($pathLen -ge 2047) {
    Add-Issue ('PATH 环境变量过长（' + $pathLen + ' 字符），部分旧工具/脚本可能截断 PATH，建议清理无效条目')
}
Add-Line ''

# ============ 3. 目录扫描 ============
Add-Line '## 3. 目录最长路径扫描'
Add-Line ''
if ($Path.Count -eq 0) {
    Add-Line '未指定 -Path，跳过目录扫描。'
} else {
    foreach ($dir in $Path) {
        Add-Line ('### ' + (Esc $dir))
        Add-Line ''
        if (-not (Test-Path -LiteralPath $dir)) {
            Add-Line '目录不存在，跳过。'
            Add-Line ''
            continue
        }
        $scanErr = @()
        $items = @(Get-ChildItem -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue -ErrorVariable +scanErr)
        $total = $items.Count
        $maxLen = 0
        $maxPath = ''
        $overThr = 0
        $over260 = 0
        $entries = New-Object System.Collections.Generic.List[object]
        foreach ($it in $items) {
            $fp = $it.FullName
            if (-not $fp) { continue }
            $len = $fp.Length
            if ($len -gt $maxLen) { $maxLen = $len; $maxPath = $fp }
            if ($len -ge 260) { $over260++ }
            if ($len -ge $Threshold) { $overThr++ }
            [void]$entries.Add([pscustomobject]@{ Len = $len; Path = $fp })
        }
        $errCount = @($scanErr).Count
        Add-Line '| 指标 | 值 |'
        Add-Line '|---|---|'
        Add-Line ('| 条目总数（文件+目录） | ' + $total + ' |')
        Add-Line ('| 最长完整路径长度 | ' + $maxLen + ' 字符 |')
        Add-Line ('| >= ' + $Threshold + ' 字符的条目 | ' + $overThr + ' |')
        Add-Line ('| >= 260 字符（MAX_PATH）的条目 | ' + $over260 + ' |')
        Add-Line ('| 枚举告警 | ' + $errCount + ' 条（超长路径/权限不足会导致枚举中断） |')
        Add-Line ''
        $verdict = '正常'
        if ($over260 -gt 0) { $verdict = '超限' }
        elseif ($overThr -gt 0 -or $maxLen -ge 240) { $verdict = '偏长' }
        Add-Line ('判定：**' + $verdict + '**（阈值 ' + $Threshold + '，上限 260）')
        Add-Line ''
        if ($maxLen -gt 0) {
            Add-Line '最长路径：'
            Add-Line ''
            Add-Line '```text'
            Add-Line $maxPath
            Add-Line '```'
            Add-Line ''
        }
        if ($overThr -gt 0) {
            Add-Line ('Top 10 最长路径（>= ' + $Threshold + ' 字符的条目）：')
            Add-Line ''
            Add-Line '| 长度 | 路径 |'
            Add-Line '|---|---|'
            $top = @($entries | Sort-Object Len -Descending | Select-Object -First 10)
            foreach ($t in $top) {
                Add-Line ('| ' + $t.Len + ' | ' + (Esc $t.Path) + ' |')
            }
            Add-Line ''
        }
        if ($verdict -eq '超限') {
            Add-Issue ('目录 ' + $dir + ' 存在 ' + $over260 + ' 条 >= 260 字符的路径，安装/运行可能失败，建议迁移到短路径或经确认后开启长路径')
        } elseif ($verdict -eq '偏长') {
            Add-Issue ('目录 ' + $dir + ' 最长路径 ' + $maxLen + ' 字符，接近 260 上限，继续嵌套（更新/插件/依赖）可能超限')
        }
    }
}

# ============ 4. 结论 ============
Add-Line '## 4. 结论与建议'
Add-Line ''
if ($issues.Count -eq 0) {
    Add-Line '- 未发现路径长度相关风险。'
} else {
    $idx = 0
    foreach ($it in $issues) {
        $idx++
        Add-Line ('' + $idx + '. ' + $it)
    }
}
Add-Line '- 以上为纯只读检查结果，未修改任何系统状态；开启长路径（需管理员 + 重启）或迁移目录须先出变更确认单并经用户确认。'

$text = ($out.ToArray() -join [Environment]::NewLine)
if ($OutFile) {
    try {
        $odir = Split-Path -Parent $OutFile
        if ($odir -and -not (Test-Path -LiteralPath $odir)) { [void](New-Item -ItemType Directory -Path $odir -Force) }
        $enc = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllLines($OutFile, $out.ToArray(), $enc)
        Write-Output ('报告已写入: ' + $OutFile)
    } catch {
        Write-Output ('写入文件失败: ' + $_.Exception.Message)
    }
}
Write-Output $text
