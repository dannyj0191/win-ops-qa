<#
.SYNOPSIS
    装机匠 · 只读环境巡检采集脚本（Windows PowerShell 5.1 兼容）

.DESCRIPTION
    只读采集：系统与硬件、磁盘、包管理器与运行时、已装软件（注册表 Uninstall 三处）、
    开机自启项、监听端口、内存 Top 10 进程、安全组件与系统状态，生成 Markdown 报告。
    本脚本不写注册表、不改配置、不装软件、不删文件，仅写出报告文件本身。

.PARAMETER OutFile
    报告输出路径（Markdown）。默认：当前目录 win-inspect-<yyyyMMdd-HHmm>.md

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File Inspect-WinOps.ps1 -OutFile "C:\ws\win-inspect-20260101-0930.md"
#>
[CmdletBinding()]
param(
    [string]$OutFile = ''
)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference = 'SilentlyContinue'

$now = Get-Date
if ([string]::IsNullOrWhiteSpace($OutFile)) {
    $OutFile = Join-Path (Get-Location).Path ('win-inspect-' + $now.ToString('yyyyMMdd-HHmm') + '.md')
}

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
function ToGB([double]$b) { return [math]::Round($b / 1GB, 1) }

# ============ 报告头 ============
Add-Line '# Windows 环境巡检报告（只读）'
Add-Line ''
Add-Line ('- 采集时间：' + $now.ToString('yyyy-MM-dd HH:mm:ss'))
Add-Line ('- 计算机名：' + $env:COMPUTERNAME)
Add-Line ('- 当前用户：' + $env:USERNAME)
$isAdmin = $false
try {
    $idn = [Security.Principal.WindowsIdentity]::GetCurrent()
    $prn = New-Object Security.Principal.WindowsPrincipal($idn)
    $isAdmin = $prn.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
} catch { }
if ($isAdmin) { Add-Line '- 管理员权限：是' } else { Add-Line '- 管理员权限：否' }
$execPolicy = '未知'
try { $execPolicy = [string](Get-ExecutionPolicy) } catch { }
Add-Line ('- PowerShell：' + $PSVersionTable.PSVersion.ToString() + ' / 执行策略：' + $execPolicy)
Add-Line ''
Add-Line '> 本报告由 Inspect-WinOps.ps1 生成：**纯只读采集，未修改任何系统状态**。'
Add-Line ''

# ============ 1. 系统与硬件 ============
Add-Line '## 1. 系统与硬件'
Add-Line ''
$os = Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue
if ($os) {
    $uptime = ''
    try { $uptime = ('{0:N1} 小时' -f ($now - $os.LastBootUpTime).TotalHours) } catch { }
    Add-Line '| 项目 | 值 |'
    Add-Line '|---|---|'
    Add-Line ('| 操作系统 | ' + (Esc $os.Caption) + ' |')
    Add-Line ('| 版本 / Build | ' + (Esc $os.Version) + ' / ' + (Esc $os.BuildNumber) + ' |')
    Add-Line ('| 架构 | ' + (Esc $os.OSArchitecture) + ' |')
    Add-Line ('| 上次启动 | ' + (Esc $os.LastBootUpTime) + '（已运行 ' + $uptime + '） |')
    Add-Line ('| 物理内存 | 总计 ' + (ToGB ($os.TotalVisibleMemorySize * 1KB)) + ' GB / 可用 ' + (ToGB ($os.FreePhysicalMemory * 1KB)) + ' GB |')
    $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue
    if ($cs) { Add-Line ('| 设备型号 | ' + (Esc ($cs.Manufacturer + ' ' + $cs.Model)) + ' |') }
    $cpu = Get-CimInstance Win32_Processor -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cpu) { Add-Line ('| 处理器 | ' + (Esc $cpu.Name) + '（' + $cpu.NumberOfCores + ' 核 / ' + $cpu.NumberOfLogicalProcessors + ' 线程） |') }
    $memFreePct = 0
    if ($os.TotalVisibleMemorySize -gt 0) { $memFreePct = [math]::Round(100 * $os.FreePhysicalMemory / $os.TotalVisibleMemorySize, 1) }
    if ($memFreePct -lt 10) { Add-Issue ('可用内存偏低：仅剩 ' + $memFreePct + '%') }
} else {
    Add-Line '系统信息采集失败（Win32_OperatingSystem 不可用）。'
    Add-Issue '系统信息采集失败（Win32_OperatingSystem 不可用）'
}
Add-Line ''

# ============ 2. 磁盘 ============
Add-Line '## 2. 磁盘'
Add-Line ''
$disks = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue
if ($disks) {
    Add-Line '| 盘符 | 卷标 | 总容量 (GB) | 可用 (GB) | 可用占比 | 判定 |'
    Add-Line '|---|---|---|---|---|---|'
    foreach ($d in $disks) {
        $totalGB = ToGB ([double]$d.Size)
        $freeGB = ToGB ([double]$d.FreeSpace)
        $pct = 0
        if ($d.Size -gt 0) { $pct = [math]::Round(100 * $d.FreeSpace / $d.Size, 1) }
        $flag = '正常'
        if ($pct -lt 15 -or $d.FreeSpace -lt 10GB) { $flag = '偏低' }
        if ($pct -lt 5) { $flag = '严重不足' }
        Add-Line ('| ' + $d.DeviceID + ' | ' + (Esc $d.VolumeName) + ' | ' + $totalGB + ' | ' + $freeGB + ' | ' + $pct + '% | ' + $flag + ' |')
        if ($flag -ne '正常') { Add-Issue ('磁盘 ' + $d.DeviceID + ' 空间' + $flag + '：可用 ' + $freeGB + ' GB（' + $pct + '%）') }
    }
} else {
    Add-Line '磁盘信息采集失败（Win32_LogicalDisk 不可用）。'
    Add-Issue '磁盘信息采集失败（Win32_LogicalDisk 不可用）'
}
Add-Line ''

# ============ 3. 包管理器与运行时 ============
Add-Line '## 3. 包管理器与运行时'
Add-Line ''
Add-Line '> 只查命令路径与文件大小，不执行命令，避免触发 Store 占位程序。'
Add-Line ''
Add-Line '| 命令 | 状态 | 路径 | 文件大小 (KB) | 备注 |'
Add-Line '|---|---|---|---|---|'
$toolNames = @('winget', 'scoop', 'choco', 'docker', 'git', 'uv', 'node', 'npm', 'python', 'python3', 'py', 'dotnet', 'java', 'curl', 'tar')
$pmFound = 0
foreach ($t in $toolNames) {
    $cmd = Get-Command $t -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) {
        $p = $cmd.Source
        if (-not $p) { $p = $cmd.Definition }
        $sizeKB = ''
        $lenBytes = $null
        $note = ''
        try {
            if ($p -and (Test-Path -LiteralPath $p)) {
                $lenBytes = (Get-Item -LiteralPath $p).Length
                $sizeKB = [math]::Round($lenBytes / 1KB, 0)
            }
        } catch { }
        if ($p -like '*\WindowsApps\*') {
            if ($null -ne $lenBytes -and $lenBytes -eq 0) {
                $note = 'Store 占位程序（0 字节），非真实安装'
                Add-Issue ($t + ' 指向 WindowsApps 占位程序（0 字节），不是真实安装')
            } else {
                $note = 'WindowsApps 应用执行别名'
            }
        } elseif ($cmd.CommandType -eq 'Alias') {
            $note = 'PowerShell 别名'
        }
        Add-Line ('| ' + $t + ' | 存在 | ' + (Esc $p) + ' | ' + $sizeKB + ' | ' + $note + ' |')
        if ($t -eq 'winget' -or $t -eq 'scoop' -or $t -eq 'choco') { $pmFound++ }
    } else {
        Add-Line ('| ' + $t + ' | 缺失 | - | - | - |')
    }
}
if ($pmFound -eq 0) { Add-Issue '未检测到任何包管理器（winget / scoop / choco），安装需走无包管理器降级路线' }
Add-Line ''

# ============ 4. 已装软件 ============
Add-Line '## 4. 已装软件（注册表 Uninstall）'
Add-Line ''
$uninstallPaths = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$apps = @()
foreach ($up in $uninstallPaths) {
    $items = Get-ItemProperty -Path $up -ErrorAction SilentlyContinue
    foreach ($i in $items) {
        if ($i.DisplayName) {
            $apps += [pscustomobject]@{
                Name      = [string]$i.DisplayName
                Version   = [string]$i.DisplayVersion
                Publisher = [string]$i.Publisher
                Date      = [string]$i.InstallDate
            }
        }
    }
}
$apps = @($apps | Sort-Object Name, Version -Unique)
Add-Line ('共采集到 **' + $apps.Count + '** 条已装软件记录。')
Add-Line ''
if ($apps.Count -gt 0) {
    Add-Line '| 名称 | 版本 | 发布者 | 安装日期 |'
    Add-Line '|---|---|---|---|'
    foreach ($a in $apps) {
        Add-Line ('| ' + (Esc $a.Name) + ' | ' + (Esc $a.Version) + ' | ' + (Esc $a.Publisher) + ' | ' + (Esc $a.Date) + ' |')
    }
}
Add-Line ''

# ============ 5. 开机自启项 ============
Add-Line '## 5. 开机自启项'
Add-Line ''
Add-Line '| 位置 | 名称 | 命令 |'
Add-Line '|---|---|---|'
$startupCount = 0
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
            Add-Line ('| ' + $rk + ' | ' + (Esc $n.Name) + ' | ' + (Esc $n.Value) + ' |')
            $startupCount++
        }
    }
}
$startupFolders = @([Environment]::GetFolderPath('Startup'), [Environment]::GetFolderPath('CommonStartup'))
foreach ($sf in $startupFolders) {
    if ($sf -and (Test-Path -LiteralPath $sf)) {
        $files = Get-ChildItem -LiteralPath $sf -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' }
        foreach ($f in $files) {
            Add-Line ('| 启动文件夹 ' + (Esc $sf) + ' | ' + (Esc $f.Name) + ' | ' + (Esc $f.FullName) + ' |')
            $startupCount++
        }
    }
}
if ($startupCount -eq 0) {
    Add-Line ''
    Add-Line '未采集到自启项。'
}
Add-Line ''

# ============ 6. 监听端口 ============
Add-Line '## 6. 监听端口（TCP Listen）'
Add-Line ''
$hasNet = $null -ne (Get-Command Get-NetTCPConnection -ErrorAction SilentlyContinue)
if ($hasNet) {
    $conns = @()
    try { $conns = @(Get-NetTCPConnection -State Listen -ErrorAction Stop) } catch { $conns = @() }
    if ($conns.Count -gt 0) {
        $procCache = @{}
        Add-Line '| 本地地址 | 端口 | PID | 进程 |'
        Add-Line '|---|---|---|---|'
        foreach ($c in ($conns | Sort-Object LocalPort)) {
            $ownerPid = [int]$c.OwningProcess
            if (-not $procCache.ContainsKey($ownerPid)) {
                $pr = Get-Process -Id $ownerPid -ErrorAction SilentlyContinue
                if ($pr) { $procCache[$ownerPid] = $pr.ProcessName } else { $procCache[$ownerPid] = '未知/已退出' }
            }
            Add-Line ('| ' + (Esc $c.LocalAddress) + ' | ' + $c.LocalPort + ' | ' + $ownerPid + ' | ' + (Esc $procCache[$ownerPid]) + ' |')
        }
    } else {
        Add-Line '未采集到监听端口（或查询失败）。'
        Add-Issue '未采集到任何监听端口（Get-NetTCPConnection 返回空）'
    }
} else {
    Add-Line '端口采集失败（Get-NetTCPConnection 不可用）。'
    Add-Issue '端口采集失败（Get-NetTCPConnection 不可用）'
}
Add-Line ''

# ============ 7. 内存 Top 10 进程 ============
Add-Line '## 7. 内存占用 Top 10 进程'
Add-Line ''
Add-Line '| 进程 | PID | 内存 (MB) | 路径 |'
Add-Line '|---|---|---|---|'
$topProcs = Get-Process -ErrorAction SilentlyContinue | Sort-Object WorkingSet64 -Descending | Select-Object -First 10
foreach ($tp in $topProcs) {
    $mb = [math]::Round($tp.WorkingSet64 / 1MB, 1)
    Add-Line ('| ' + (Esc $tp.ProcessName) + ' | ' + $tp.Id + ' | ' + $mb + ' | ' + (Esc $tp.Path) + ' |')
}
Add-Line ''

# ============ 8. 安全组件与系统状态 ============
Add-Line '## 8. 安全组件与系统状态'
Add-Line ''
Add-Line '| 项目 | 状态 | 说明 |'
Add-Line '|---|---|---|'
$mp = $null
try { $mp = Get-MpComputerStatus -ErrorAction Stop } catch { $mp = $null }
if ($mp) {
    $rtp = '关闭'
    if ($mp.RealTimeProtectionEnabled) { $rtp = '开启' }
    Add-Line ('| 实时保护 | ' + $rtp + ' | AntivirusEnabled=' + $mp.AntivirusEnabled + ' |')
    Add-Line ('| 防病毒签名 | ' + (Esc $mp.AntivirusSignatureLastUpdated) + ' | 版本 ' + (Esc $mp.AntivirusSignatureVersion) + ' |')
    if (-not $mp.RealTimeProtectionEnabled) { Add-Issue 'Microsoft Defender 实时保护未开启' }
} else {
    Add-Line '| 实时保护 | 不可用 | Get-MpComputerStatus 调用失败（Defender 可能被移除或被第三方安全软件接管） |'
    Add-Issue 'Defender 状态不可用（Get-MpComputerStatus 失败），需人工确认安全软件状态'
}
$fw = $null
try { $fw = @(Get-NetFirewallProfile -ErrorAction Stop) } catch { $fw = $null }
if ($fw -and $fw.Count -gt 0) {
    foreach ($fp in $fw) {
        $fst = '开启'
        if (-not $fp.Enabled) { $fst = '关闭' }
        Add-Line ('| 防火墙（' + (Esc $fp.Name) + '） | ' + $fst + ' | DefaultInboundAction=' + $fp.DefaultInboundAction + ' |')
        if (-not $fp.Enabled) { Add-Issue ('防火墙配置 ' + $fp.Name + ' 处于关闭状态') }
    }
} else {
    Add-Line '| 防火墙 | 不可用 | Get-NetFirewallProfile 调用失败 |'
    Add-Issue '防火墙状态不可用（Get-NetFirewallProfile 失败）'
}
$uacOk = $false
try {
    $uacVal = (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' -Name EnableLUA -ErrorAction Stop).EnableLUA
    $uacTxt = '关闭'
    if ($uacVal -eq 1) { $uacTxt = '开启'; $uacOk = $true }
    Add-Line ('| UAC | ' + $uacTxt + ' | EnableLUA=' + $uacVal + ' |')
    if (-not $uacOk) { Add-Issue 'UAC 处于关闭状态' }
} catch {
    Add-Line '| UAC | 不可用 | 读取 EnableLUA 失败 |'
}
$lpVal = $null
try {
    $lpVal = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' -Name LongPathsEnabled -ErrorAction Stop).LongPathsEnabled
} catch { $lpVal = $null }
if ($null -eq $lpVal) {
    Add-Line '| 长路径支持（LongPathsEnabled） | 不可用 | 读取注册表失败，按未开启处理 |'
    Add-Issue '无法读取长路径开关（LongPathsEnabled），MAX_PATH 260 限制可能生效'
} elseif ([int]$lpVal -eq 1) {
    Add-Line '| 长路径支持（LongPathsEnabled） | 开启 | 1；注意部分旧工具/脚本仍按 260 字符截断 |'
} else {
    Add-Line ('| 长路径支持（LongPathsEnabled） | 关闭 | ' + $lpVal + '，MAX_PATH 260 限制生效 |')
    Add-Issue '未启用长路径支持（LongPathsEnabled=0），完整路径超过 260 字符的安装（venv/site-packages/node_modules 等）可能失败，建议装到短路径或经确认后开启长路径'
}
$userLen = 0
$localLen = 0
$tempLen = 0
if ($env:USERPROFILE) { $userLen = ([string]$env:USERPROFILE).Length }
if ($env:LOCALAPPDATA) { $localLen = ([string]$env:LOCALAPPDATA).Length }
if ($env:TEMP) { $tempLen = ([string]$env:TEMP).Length }
Add-Line ('| 关键路径长度 | 用户目录 ' + $userLen + ' / LOCALAPPDATA ' + $localLen + ' / TEMP ' + $tempLen + ' 字符 | 用户目录：' + (Esc $env:USERPROFILE) + ' |')
if ($userLen -ge 45) { Add-Issue ('用户目录路径较长（' + $userLen + ' 字符），安装目录建议选短路径（如 D:\App），避免完整路径超过 260 字符') }
$pathLen = 0
if ($env:PATH) { $pathLen = ([string]$env:PATH).Length }
Add-Line ('| PATH 环境变量长度 | ' + $pathLen + ' 字符 | 系统+用户合并；超过 2047 部分旧工具可能截断 |')
if ($pathLen -ge 2047) { Add-Issue ('PATH 环境变量过长（' + $pathLen + ' 字符），部分旧工具/脚本可能截断 PATH，建议清理无效条目') }
$pending = $false
$prKeys = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending',
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
)
foreach ($pk in $prKeys) { if (Test-Path -LiteralPath $pk) { $pending = $true } }
if ($pending) {
    Add-Line '| 待重启 | 是 | 检测到 CBS\RebootPending 或 WU\RebootRequired |'
    Add-Issue '系统存在待重启标记，部分变更可能尚未完全生效'
} else {
    Add-Line '| 待重启 | 否 | 未检测到待重启标记 |'
}
try {
    $wu = Get-Service -Name wuauserv -ErrorAction Stop
    Add-Line ('| Windows Update 服务 | ' + $wu.Status + ' / 启动类型 ' + $wu.StartType + ' | 只读查询 |')
} catch {
    Add-Line '| Windows Update 服务 | 不可用 | 查询失败 |'
}
Add-Line ''

# ============ 9. 异常清单 ============
Add-Line '## 9. 异常清单'
Add-Line ''
if ($issues.Count -eq 0) {
    Add-Line '未发现需要关注的异常项。'
} else {
    $idx = 0
    foreach ($it in $issues) {
        $idx++
        Add-Line ('' + $idx + '. ' + $it)
    }
}
Add-Line ''

# ============ 10. 结论 ============
Add-Line '## 10. 结论'
Add-Line ''
Add-Line '- 以上为纯只读采集结果，未修改任何系统状态。'
Add-Line '- 异常项仅作提示，处置需用户确认后按「变更确认单」执行。'

# ============ 写出报告 ============
try {
    $dir = Split-Path -Parent $OutFile
    if ($dir -and -not (Test-Path -LiteralPath $dir)) {
        [void](New-Item -ItemType Directory -Path $dir -Force)
    }
    $enc = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllLines($OutFile, $out.ToArray(), $enc)
    Write-Output ('报告已生成: ' + $OutFile)
    Write-Output ('已装软件记录数: ' + $apps.Count + ' | 自启项: ' + $startupCount + ' | 异常项: ' + $issues.Count)
    if ($issues.Count -gt 0) {
        Write-Output '异常摘要:'
        foreach ($it in $issues) { Write-Output (' - ' + $it) }
    }
} catch {
    Write-Output ('写入报告失败: ' + $_.Exception.Message)
    exit 1
}
