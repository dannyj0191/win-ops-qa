<#
.SYNOPSIS
  虚拟化与容器运行环境诊断（只读）：判断 WSL2 / Hyper-V / Docker Desktop 路线是否可用，以及 VirtualBox 与虚拟机状态。

.DESCRIPTION
  当需要运行 Linux 容器、Docker Desktop 或 Linux 虚拟机，但不确定这台 Windows 是否支持时使用。
  纯只读：不启用/禁用 Windows 功能、不改服务、不启动/停止虚拟机；仅读取状态并输出 Markdown 报告。
  典型场景：精简/改造过的 Windows 镜像里 Get-WindowsOptionalFeature 报 Feature unknown、wsl.exe 不存在，
  此时 Docker Desktop 路线不可行，应改走 VirtualBox + Linux VM 路线（见 playbook 第 19 节）。

.PARAMETER VmName
  可选：指定 VirtualBox 虚拟机名，在报告里给出该虚拟机的状态与启停提示。

.PARAMETER OutFile
  可选：把 Markdown 报告写入该文件（UTF-8）。

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Test-Virtualization.ps1
.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Test-Virtualization.ps1 -VmName bytebot -OutFile "C:\ws\virt-20261221.md"
#>
param(
    [string]$VmName = '',
    [string]$OutFile
)

$ErrorActionPreference = 'Continue'

# ---------- 1. 系统与硬件 ----------
$os = $null; $cs = $null; $cpu = $null
try { $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch { }
try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop } catch { }
try { $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1 } catch { }

$osCaption = if ($os) { $os.Caption } else { '未读取到' }
$osBuild = if ($os) { [string]$os.BuildNumber } else { '未读取到' }
$osArch = if ($os) { $os.OSArchitecture } else { '未读取到' }
$psVer = $PSVersionTable.PSVersion.ToString()

$ramTotalGB = $null; $ramFreeGB = $null
if ($cs) { $ramTotalGB = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1) }
if ($os) { $ramFreeGB = [math]::Round($os.FreePhysicalMemory / 1MB, 2) }

$cpuName = if ($cpu) { $cpu.Name } else { '未读取到' }
$cpuVirtFw = if ($cpu) { $cpu.VirtualizationFirmwareEnabled } else { $null }
$cpuSlat = if ($cpu) { $cpu.SecondLevelAddressTranslationExtensions } else { $null }
$cpuVmm = if ($cpu) { $cpu.VMMonitorModeExtensions } else { $null }

function Format-Bool {
    param($v)
    if ($null -eq $v) { return '未知' }
    if ($v -eq $true) { return '是' }
    if ($v -eq $false) { return '否' }
    return [string]$v
}

# ---------- 2. Windows 虚拟化功能 ----------
$featureDefs = @(
    @{ Id = 'Microsoft-Windows-Subsystem-Linux'; Label = 'WSL（Linux 子系统）' },
    @{ Id = 'VirtualMachinePlatform'; Label = '虚拟机平台（WSL2 必需）' },
    @{ Id = 'Microsoft-Hyper-V-All'; Label = 'Hyper-V 全套' },
    @{ Id = 'HypervisorPlatform'; Label = 'Windows Hypervisor Platform' },
    @{ Id = 'Containers'; Label = 'Containers（Windows 容器）' }
)

$cimFeatures = @{}
try {
    $cimAll = Get-CimInstance Win32_OptionalFeature -ErrorAction Stop
    foreach ($cf in $cimAll) { $cimFeatures[[string]$cf.Name] = [int]$cf.InstallState }
} catch { }

$featureRows = @()
$featureQueryFailures = 0
foreach ($f in $featureDefs) {
    $stateText = ''
    try {
        $of = Get-WindowsOptionalFeature -Online -FeatureName $f.Id -ErrorAction Stop
        $st = ''
        if ($of -and $of.State) { $st = [string]$of.State }
        if ($st -eq 'Enabled') { $stateText = '已启用' }
        elseif ($st -eq 'Disabled') { $stateText = '未启用（可用）' }
        elseif ($st -eq 'DisabledWithPayloadRemoved') { $stateText = '未启用（载荷已移除）' }
        elseif ($st -ne '') { $stateText = $st }
    } catch { }
    if (-not $stateText) {
        $featureQueryFailures++
        if ($cimFeatures.ContainsKey($f.Id)) {
            switch ($cimFeatures[$f.Id]) {
                1 { $stateText = '已启用（CIM）' }
                2 { $stateText = '未启用（CIM）' }
                3 { $stateText = '不存在（CIM）' }
                4 { $stateText = '未知（CIM）' }
                default { $stateText = '状态未知（CIM）' }
            }
        } else {
            $stateText = '不可用（查询失败）'
        }
    }
    $featureRows += New-Object psobject -Property @{ Label = $f.Label; Id = $f.Id; State = $stateText }
}

function Get-FeatureState {
    param([string]$Id)
    $row = $featureRows | Where-Object { $_.Id -eq $Id } | Select-Object -First 1
    if ($row) { return $row.State }
    return '不可用（查询失败）'
}

# ---------- 3. 组件与服务 ----------
$wslPath = Join-Path $env:SystemRoot 'System32\wsl.exe'
$wslExists = Test-Path -LiteralPath $wslPath
$wslCmd = Get-Command wsl.exe -ErrorAction SilentlyContinue
if (-not $wslExists -and $wslCmd) { $wslExists = $true }

$dockerCmd = Get-Command docker.exe -ErrorAction SilentlyContinue
$dockerText = '未在 PATH 找到'
if ($dockerCmd) {
    $dockerText = $dockerCmd.Source
    try {
        $dv = & $dockerCmd.Source --version 2>$null | Select-Object -First 1
        if ($dv) { $dockerText = $dockerText + '（' + $dv + '）' }
    } catch { }
}

$svcDefs = @(
    @{ Name = 'vmcompute'; Label = 'Hyper-V 主机计算服务（WSL2 依赖）' },
    @{ Name = 'LxssManager'; Label = 'WSL 服务（旧版）' },
    @{ Name = 'com.docker.service'; Label = 'Docker Desktop 服务' },
    @{ Name = 'VBoxSup'; Label = 'VirtualBox 支持驱动（7.x）' },
    @{ Name = 'VBoxDrv'; Label = 'VirtualBox 驱动（旧版）' }
)
$svcRows = @()
foreach ($s in $svcDefs) {
    $svc = $null
    try { $svc = Get-Service -Name $s.Name -ErrorAction Stop } catch { }
    if ($svc) {
        $svcRows += New-Object psobject -Property @{ Label = $s.Label; Name = $s.Name; Value = ([string]$svc.Status + ' / ' + [string]$svc.StartType) }
    } else {
        $svcRows += New-Object psobject -Property @{ Label = $s.Label; Name = $s.Name; Value = '未安装/不存在' }
    }
}

# ---------- 4. VirtualBox 与虚拟机 ----------
$vboxCandidates = @()
if ($env:VBOX_MSI_INSTALL_PATH) { $vboxCandidates += (Join-Path $env:VBOX_MSI_INSTALL_PATH 'VBoxManage.exe') }
$vboxCmd = Get-Command VBoxManage.exe -ErrorAction SilentlyContinue
if ($vboxCmd) { $vboxCandidates += $vboxCmd.Source }
$vboxCandidates += 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe'

$vbox = $null
foreach ($c in $vboxCandidates) {
    if ($c -and (Test-Path -LiteralPath $c)) { $vbox = $c; break }
}

$vboxVersion = ''
$vms = @()
$runningVms = @()
if ($vbox) {
    try { $vboxVersion = (& $vbox --version 2>$null | Select-Object -First 1) } catch { }
    try {
        $rawVms = & $vbox list vms 2>$null
        foreach ($line in @($rawVms)) {
            if ([string]$line -match '^"([^"]+)"\s+\{') {
                $name = $Matches[1]
                $state = '未知'; $mem = ''; $cpus = ''
                try {
                    $info = & $vbox showvminfo $name --machinereadable 2>$null
                    foreach ($il in @($info)) {
                        $t = [string]$il
                        if ($t -match '^VMState="?([^"]*)"?$') { $state = $Matches[1] }
                        elseif ($t -match '^memory="?(\d+)"?$') { $mem = $Matches[1] }
                        elseif ($t -match '^cpus="?(\d+)"?$') { $cpus = $Matches[1] }
                    }
                } catch { }
                $vms += New-Object psobject -Property @{ Name = $name; State = $state; Memory = $mem; Cpus = $cpus }
            }
        }
    } catch { }
    try {
        $rawRun = & $vbox list runningvms 2>$null
        foreach ($line in @($rawRun)) {
            if ([string]$line -match '^"([^"]+)"\s+\{') { $runningVms += $Matches[1] }
        }
    } catch { }
}

# ---------- 5. 判定 ----------
$advice = New-Object System.Collections.ArrayList

$vmpState = Get-FeatureState 'VirtualMachinePlatform'
$hvState = Get-FeatureState 'Microsoft-Hyper-V-All'
$wslState = Get-FeatureState 'Microsoft-Windows-Subsystem-Linux'

$vmpOn = ($vmpState -like '已启用*')
$hvOn = ($hvState -like '已启用*')
$brokenCount = 0
$absentCount = 0
foreach ($r in $featureRows) {
    if ($r.State -like '*不可用*' -or $r.State -like '*查询失败*') { $brokenCount++ }
    if ($r.State -like '*不存在*') { $absentCount++ }
}

if ($cpuVirtFw -eq $false) {
    [void]$advice.Add('- **硬件虚拟化未启用**：CPU 的 VirtualizationFirmwareEnabled=否，需进 BIOS/UEFI 开启 VT-x/AMD-V 后才能跑任何虚拟机。')
}

$wslRoute = ''
if (($vmpOn -or $hvOn) -and $wslExists) {
    $wslRoute = '可用'
    [void]$advice.Add('- **WSL2 / Docker Desktop 路线：可用**（VirtualMachinePlatform 或 Hyper-V 已启用，wsl.exe 存在）。可直接安装 Docker Desktop / WSL2。')
} elseif ($brokenCount -gt 0 -or $absentCount -ge 2 -or -not $wslExists) {
    $wslRoute = '不可用'
    [void]$advice.Add('- **WSL2 / Hyper-V 路线：不可用**（功能查询失败/功能缺失或 wsl.exe 不存在，疑似精简或改造过的 Windows 镜像）→ **推荐 VirtualBox + Linux VM 路线**（见 playbook 第 19 节：cloud-init 建 VM + Docker Compose + NAT 仅 127.0.0.1 转发）。')
} else {
    $wslRoute = '未启用'
    [void]$advice.Add('- **WSL2 / Docker Desktop 路线：相关功能未启用**。可经确认后用 `dism /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart`（管理员 + 重启）启用；不想改系统功能就走 VirtualBox + Linux VM 路线。')
}

if ($vbox) {
    if ($vms.Count -eq 0) {
        [void]$advice.Add(('- **VirtualBox：已安装** {0}（{1}），当前没有虚拟机。' -f $vboxVersion, $vbox))
    } else {
        $vmBrief = @()
        foreach ($v in $vms) { $vmBrief += ('{0}={1}' -f $v.Name, $v.State) }
        [void]$advice.Add(('- **VirtualBox：已安装** {0}（{1}），虚拟机 {2} 台：{3}。' -f $vboxVersion, $vbox, $vms.Count, ($vmBrief -join '、')))
    }
    if ($VmName) {
        $target = $vms | Where-Object { $_.Name -eq $VmName } | Select-Object -First 1
        if ($target) {
            [void]$advice.Add(('- 指定虚拟机 `{0}`：状态 {1}，内存 {2} MB，vCPU {3}。启动：`"{4}" startvm {0} --type headless`；关机：`"{4}" controlvm {0} acpipowerbutton`；状态：`"{4}" showvminfo {0} --machinereadable | findstr VMState`。' -f $target.Name, $target.State, $target.Memory, $target.Cpus, $vbox))
        } else {
            [void]$advice.Add(('- 指定虚拟机 `{0}` 未在 VirtualBox 注册列表中（共 {1} 台）。' -f $VmName, $vms.Count))
        }
    }
} else {
    [void]$advice.Add('- **VirtualBox：未安装**。需要 VM 路线时用官方安装包静默安装到**默认 C 盘路径**（`C:\Program Files\Oracle\VirtualBox`）；实测 `INSTALLDIR` 指到 D 盘会 1603（日志 `VERR_INVALID_NAME`）。虚拟化平台属系统级组件，按安装位置策略作例外并写进台账。')
}

if ($ramTotalGB -ne $null -and $ramTotalGB -gt 0) {
    $suggest = [math]::Floor($ramTotalGB * 0.3)
    if ($suggest -lt 2) { $suggest = 2 }
    if ($suggest -gt 8) { $suggest = 8 }
    $runSum = 0
    foreach ($v in $vms) {
        if ($v.State -eq 'running' -and $v.Memory -match '^\d+$') { $runSum += [int]$v.Memory }
    }
    $line = '- **内存规划**：宿主 {0} GB（当前空闲 {1} GB），建议给 VM 分配 ≤ {2} GB（约宿主 30%）。' -f $ramTotalGB, $ramFreeGB, $suggest
    if ($runSum -gt 0) {
        $line += ('当前运行中 VM 合计 {0} MB（{1} GB）。' -f $runSum, [math]::Round($runSum / 1024, 1))
        if ($runSum -gt ($ramTotalGB * 1024 * 0.35)) {
            $line += '已超过宿主内存 35%，建议调小 VM 内存（先 `controlvm <vm> acpipowerbutton` 关机，再 `modifyvm <vm> --memory <MB>`）。'
        }
    }
    [void]$advice.Add($line)
}

[void]$advice.Add('- 安全提醒：VM 的 NAT 端口转发一律只绑 `127.0.0.1`（`--natpf1 "名称,tcp,127.0.0.1,宿主端口,,客机端口"`），不要绑 0.0.0.0。')

# ---------- 6. 输出 ----------
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('# 虚拟化与容器运行环境诊断（只读）')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('- 生成时间：' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
[void]$sb.AppendLine('- 说明：纯只读检查，未启用/禁用任何 Windows 功能、未改动服务、未启动/停止虚拟机')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 1. 系统与硬件')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| 项目 | 现状 |')
[void]$sb.AppendLine('|---|---|')
[void]$sb.AppendLine(('| 操作系统 | {0}（Build {1}，{2}） |' -f $osCaption, $osBuild, $osArch))
[void]$sb.AppendLine(('| PowerShell | {0} |' -f $psVer))
[void]$sb.AppendLine(('| 物理内存 | 共 {0} GB，当前空闲 {1} GB |' -f $(if ($ramTotalGB -ne $null) { $ramTotalGB } else { '未知' }), $(if ($ramFreeGB -ne $null) { $ramFreeGB } else { '未知' })))
[void]$sb.AppendLine(('| CPU | {0} |' -f ($cpuName -replace '\|', '/')))
[void]$sb.AppendLine(('| CPU 虚拟化固件启用 | {0} |' -f (Format-Bool $cpuVirtFw)))
[void]$sb.AppendLine(('| SLAT（二级地址转换） | {0} |' -f (Format-Bool $cpuSlat)))
[void]$sb.AppendLine(('| VMMonitorModeExtensions | {0} |' -f (Format-Bool $cpuVmm)))
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 2. Windows 虚拟化功能')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| 功能 | 功能名 | 状态 |')
[void]$sb.AppendLine('|---|---|---|')
foreach ($r in $featureRows) {
    [void]$sb.AppendLine(('| {0} | `{1}` | {2} |' -f $r.Label, $r.Id, $r.State))
}
[void]$sb.AppendLine('')
if ($featureQueryFailures -gt 0) {
    [void]$sb.AppendLine(('- 注：`Get-WindowsOptionalFeature` 查询失败 {0} 次，已回退到 CIM（Win32_OptionalFeature）或标记为不可用；精简镜像常见。' -f $featureQueryFailures))
    [void]$sb.AppendLine('')
}
[void]$sb.AppendLine('## 3. 组件与服务')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| 项目 | 现状 |')
[void]$sb.AppendLine('|---|---|')
[void]$sb.AppendLine(('| wsl.exe | {0} |' -f $(if ($wslExists) { '存在（' + $wslPath + '）' } else { '不存在' })))
[void]$sb.AppendLine(('| docker.exe | {0} |' -f ($dockerText -replace '\|', '/')))
foreach ($r in $svcRows) {
    [void]$sb.AppendLine(('| 服务 {0}（`{1}`） | {2} |' -f $r.Label, $r.Name, $r.Value))
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 4. VirtualBox 与虚拟机')
[void]$sb.AppendLine('')
if ($vbox) {
    [void]$sb.AppendLine(('| 项目 | 现状 |'))
    [void]$sb.AppendLine('|---|---|')
    [void]$sb.AppendLine(('| VBoxManage.exe | `{0}` |' -f $vbox))
    [void]$sb.AppendLine(('| 版本 | {0} |' -f $(if ($vboxVersion) { $vboxVersion } else { '未读取到' })))
    [void]$sb.AppendLine(('| 已注册虚拟机 | {0} 台 |' -f $vms.Count))
    [void]$sb.AppendLine(('| 运行中虚拟机 | {0} 台{1} |' -f $runningVms.Count, $(if ($runningVms.Count -gt 0) { '（' + ($runningVms -join '、') + '）' } else { '' })))
    [void]$sb.AppendLine('')
    if ($vms.Count -gt 0) {
        [void]$sb.AppendLine('| 虚拟机 | 状态 | 内存(MB) | vCPU |')
        [void]$sb.AppendLine('|---|---|---|---|')
        foreach ($v in $vms) {
            [void]$sb.AppendLine(('| {0} | {1} | {2} | {3} |' -f $v.Name, $v.State, $(if ($v.Memory) { $v.Memory } else { '-' }), $(if ($v.Cpus) { $v.Cpus } else { '-' })))
        }
    }
} else {
    [void]$sb.AppendLine('- 未找到 `VBoxManage.exe`（已查 PATH、`VBOX_MSI_INSTALL_PATH`、`C:\Program Files\Oracle\VirtualBox`）：VirtualBox 未安装。')
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 5. 结论与建议')
[void]$sb.AppendLine('')
foreach ($a in $advice) { [void]$sb.AppendLine($a) }
if ($psVer -like '5.1*') {
    [void]$sb.AppendLine('- 提示：PowerShell 为 5.1，写命令时不支持 `&&` / `||` / 三元运算符')
}
$md = $sb.ToString()

Write-Output $md
if ($OutFile) {
    try {
        $dir = Split-Path -Parent $OutFile
        if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [System.IO.File]::WriteAllText($OutFile, $md, (New-Object System.Text.UTF8Encoding($false)))
        Write-Output ('报告已写入：' + $OutFile)
    } catch {
        Write-Output ('写文件失败：' + $_.Exception.Message)
    }
}
