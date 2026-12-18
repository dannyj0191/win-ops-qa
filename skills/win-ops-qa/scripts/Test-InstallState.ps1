<#
.SYNOPSIS
    装机匠 · 安装状态证据采集脚本（冒烟测试用，只读，Windows PowerShell 5.1 兼容）

.DESCRIPTION
    采集冒烟测试所需证据：进程存活与路径、子进程、可执行文件版本信息与 SHA256、
    端口监听归属、卸载注册表项匹配、自启项匹配。只输出证据，不做通过/失败判定。

.PARAMETER Name
    进程名（不含 .exe），可多个，例如：-Name langbot

.PARAMETER ExePath
    可执行文件完整路径，用于核对版本信息、大小、SHA256。

.PARAMETER Ports
    要检查的端口，可多个，例如：-Ports 5301,5401

.PARAMETER Match
    卸载注册表项 / 自启项的关键词；默认取第一个进程名或 exe 文件名（不含扩展名）。

.PARAMETER OutFile
    可选：把证据 Markdown 同时写入文件。

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File Test-InstallState.ps1 -Name langbot -ExePath "D:\LangBot\langbot-desktop.exe" -Ports 5301
#>
[CmdletBinding()]
param(
    [string[]]$Name = @(),
    [string]$ExePath = '',
    [string[]]$Ports = @(),
    [string]$Match = '',
    [string]$OutFile = ''
)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'
$now = Get-Date

# 兼容 powershell -File 调用：多值参数会作为单个字符串传入，这里统一按逗号/分号/空白拆分
$Name = @($Name | ForEach-Object { $_ -split '[,;\s]+' } | Where-Object { $_ })
$portList = @()
foreach ($pt in $Ports) {
    foreach ($one in ($pt -split '[,;\s]+')) {
        if ($one -match '^\d+$') { $portList += [int]$one }
    }
}
$Ports = $portList

$out = New-Object System.Collections.Generic.List[string]
function Add-Line([string]$t = '') { [void]$out.Add($t) }
function Esc([object]$v) {
    if ($null -eq $v) { return '' }
    $s = [string]$v
    $s = $s.Replace('|', '\|').Replace("`r`n", ' ').Replace("`n", ' ').Replace("`r", ' ')
    return $s.Trim()
}

if (-not $Match) {
    if ($Name.Count -gt 0 -and $Name[0]) { $Match = $Name[0] }
    elseif ($ExePath) { $Match = [System.IO.Path]::GetFileNameWithoutExtension($ExePath) }
}

Add-Line '# 安装状态证据采集'
Add-Line ''
Add-Line ('- 采集时间：' + $now.ToString('yyyy-MM-dd HH:mm:ss'))
Add-Line ('- 进程名参数：' + (Esc ($Name -join ', ')))
Add-Line ('- 可执行文件参数：' + (Esc $ExePath))
Add-Line ('- 端口参数：' + (Esc ($Ports -join ', ')))
Add-Line ('- 匹配关键词：' + (Esc $Match))
Add-Line ''
Add-Line '> 本脚本只读采集证据，不启动/结束任何进程，不修改任何配置；通过/失败判定由调用方完成。'
Add-Line ''

# ============ 1. 进程状态 ============
Add-Line '## 1. 进程状态'
Add-Line ''
$procs = @()
foreach ($n in $Name) {
    if (-not $n) { continue }
    $hit = @(Get-Process -Name $n -ErrorAction SilentlyContinue)
    if ($hit.Count -gt 0) { $procs += $hit }
}
$procs = @($procs | Sort-Object Id -Unique)
if ($procs.Count -gt 0) {
    Add-Line '| 进程 | PID | 启动时间 | 内存 (MB) | 路径 |'
    Add-Line '|---|---|---|---|---|'
    foreach ($p in $procs) {
        $st = ''
        try { $st = $p.StartTime.ToString('yyyy-MM-dd HH:mm:ss') } catch { }
        $mb = [math]::Round($p.WorkingSet64 / 1MB, 1)
        Add-Line ('| ' + (Esc $p.ProcessName) + ' | ' + $p.Id + ' | ' + $st + ' | ' + $mb + ' | ' + (Esc $p.Path) + ' |')
    }
    Add-Line ''
    $pids = @($procs | ForEach-Object { $_.Id })
    $allProcs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    $children = @()
    foreach ($ap in $allProcs) {
        if ($pids -contains [int]$ap.ParentProcessId) { $children += $ap }
    }
    if ($children.Count -gt 0) {
        Add-Line '子进程：'
        Add-Line ''
        Add-Line '| 子进程 | PID | 父 PID | 命令行 |'
        Add-Line '|---|---|---|---|'
        foreach ($c in $children) {
            Add-Line ('| ' + (Esc $c.Name) + ' | ' + $c.ProcessId + ' | ' + $c.ParentProcessId + ' | ' + (Esc $c.CommandLine) + ' |')
        }
    } else {
        Add-Line '未发现上述进程的子进程。'
    }
} else {
    Add-Line '未找到匹配的进程（进程未运行，或进程名不含 .exe 写错了）。'
}
Add-Line ''

# ============ 2. 可执行文件信息 ============
Add-Line '## 2. 可执行文件信息'
Add-Line ''
if ($ExePath) {
    if (Test-Path -LiteralPath $ExePath) {
        $fi = Get-Item -LiteralPath $ExePath
        $vi = $fi.VersionInfo
        Add-Line '| 项目 | 值 |'
        Add-Line '|---|---|'
        Add-Line ('| 路径 | ' + (Esc $fi.FullName) + ' |')
        Add-Line ('| 大小 (MB) | ' + [math]::Round($fi.Length / 1MB, 2) + ' |')
        Add-Line ('| 修改时间 | ' + $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss') + ' |')
        Add-Line ('| ProductName | ' + (Esc $vi.ProductName) + ' |')
        Add-Line ('| FileDescription | ' + (Esc $vi.FileDescription) + ' |')
        Add-Line ('| FileVersion | ' + (Esc $vi.FileVersion) + ' |')
        Add-Line ('| ProductVersion | ' + (Esc $vi.ProductVersion) + ' |')
        Add-Line ('| CompanyName | ' + (Esc $vi.CompanyName) + ' |')
        try {
            $fh = Get-FileHash -LiteralPath $ExePath -Algorithm SHA256
            Add-Line ('| SHA256 | ' + $fh.Hash + ' |')
        } catch {
            Add-Line '| SHA256 | 计算失败 |'
        }
    } else {
        Add-Line ('文件不存在：' + (Esc $ExePath))
    }
} else {
    Add-Line '未指定 -ExePath，跳过。'
}
Add-Line ''

# ============ 3. 端口监听 ============
Add-Line '## 3. 端口监听'
Add-Line ''
if ($Ports.Count -eq 0) {
    Add-Line '未指定 -Ports，跳过。'
} else {
    $hasNet = $null -ne (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue)
    if (-not $hasNet) {
        Add-Line 'Get-NetTCPConnection 不可用，端口状态无法采集。'
    } else {
        Add-Line '| 端口 | 状态 | 本地地址 | PID | 进程 |'
        Add-Line '|---|---|---|---|---|'
        foreach ($port in $Ports) {
            $hits = @()
            try { $hits = @(Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction Stop) } catch { $hits = @() }
            if ($hits.Count -gt 0) {
                foreach ($h in $hits) {
                    $ownerPid = [int]$h.OwningProcess
                    $pr = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
                    $pn = '未知/已退出'
                    if ($pr) { $pn = $pr.ProcessName }
                    Add-Line ('| ' + $port + ' | 监听中 | ' + (Esc $h.LocalAddress) + ' | ' + $ownerPid + ' | ' + (Esc $pn) + ' |')
                }
            } else {
                Add-Line ('| ' + $port + ' | 未监听 | - | - | - |')
            }
        }
    }
}
Add-Line ''

# ============ 4. 卸载注册表项匹配 ============
Add-Line ('## 4. 卸载注册表项匹配（关键词：' + (Esc $Match) + '）')
Add-Line ''
$uninstallPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$regHits = @()
if ($Match) {
    foreach ($up in $uninstallPaths) {
        $items = Get-ItemProperty -Path $up -ErrorAction SilentlyContinue
        foreach ($i in $items) {
            if ($i.DisplayName -and ([string]$i.DisplayName -like ('*' + $Match + '*'))) {
                $regHits += [pscustomobject]@{
                    Name            = [string]$i.DisplayName
                    Version         = [string]$i.DisplayVersion
                    InstallLocation = [string]$i.InstallLocation
                    UninstallString = [string]$i.UninstallString
                }
            }
        }
    }
}
if ($regHits.Count -gt 0) {
    Add-Line '| 显示名 | 版本 | 安装目录 | 卸载命令 |'
    Add-Line '|---|---|---|---|'
    foreach ($r in $regHits) {
        Add-Line ('| ' + (Esc $r.Name) + ' | ' + (Esc $r.Version) + ' | ' + (Esc $r.InstallLocation) + ' | ' + (Esc $r.UninstallString) + ' |')
    }
} else {
    Add-Line '未匹配到卸载注册表项（便携版软件通常没有）。'
}
Add-Line ''

# ============ 5. 自启项匹配 ============
Add-Line ('## 5. 自启项匹配（关键词：' + (Esc $Match) + '）')
Add-Line ''
$startupHits = 0
Add-Line '| 位置 | 名称 | 命令 |'
Add-Line '|---|---|---|'
if ($Match) {
    $runKeyPaths = @(
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
    )
    foreach ($rk in $runKeyPaths) {
        $props = Get-ItemProperty -Path $rk -ErrorAction SilentlyContinue
        if ($props) {
            $names = $props.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' }
            foreach ($n in $names) {
                $val = [string]$n.Value
                if (([string]$n.Name -like ('*' + $Match + '*')) -or ($val -like ('*' + $Match + '*'))) {
                    Add-Line ('| ' + $rk + ' | ' + (Esc $n.Name) + ' | ' + (Esc $val) + ' |')
                    $startupHits++
                }
            }
        }
    }
    $startupFolders = @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))
    foreach ($sf in $startupFolders) {
        if ($sf -and (Test-Path -LiteralPath $sf)) {
            $files = Get-ChildItem -LiteralPath $sf -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' }
            foreach ($f in $files) {
                if (($f.Name -like ('*' + $Match + '*')) -or ($f.FullName -like ('*' + $Match + '*'))) {
                    Add-Line ('| 启动文件夹 ' + (Esc $sf) + ' | ' + (Esc $f.Name) + ' | ' + (Esc $f.FullName) + ' |')
                    $startupHits++
                }
            }
        }
    }
}
if ($startupHits -eq 0) {
    Add-Line ''
    Add-Line '未匹配到自启项（Run 键与启动文件夹）。'
}
Add-Line ''

# ============ 写出 ============
$text = ($out.ToArray() -join [Environment]::NewLine)
if ($OutFile) {
    try {
        $dir = Split-Path -Parent $OutFile
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { [void](New-Item -ItemType Directory -Path $dir -Force) }
        $enc = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllLines($OutFile, $out.ToArray(), $enc)
        Write-Output ('证据已写入: ' + $OutFile)
    } catch {
        Write-Output ('写入文件失败: ' + $_.Exception.Message)
    }
}
Write-Output $text
