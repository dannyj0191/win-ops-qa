<#
.SYNOPSIS
  安装前环境前置检查（只读）：系统版本/架构、运行时与依赖、待重启、Windows Installer 服务、磁盘与临时目录、长路径、可选的需求版本核对。

.DESCRIPTION
  在安装应用程序前做基线核对，提前发现"环境错误 / 依赖缺失 / 版本不符"三类高发问题；
  也可在安装失败后单独运行，作为错误码定位的环境证据。
  默认纯只读：不安装、不修改注册表/环境变量/服务；仅在 -OutFile 指定时写出 Markdown 报告；
  仅当显式加 -TestWritable 时，会往 TEMP 目录写一个临时文件再立即删除（用于验证 TEMP 可写）。

.PARAMETER TargetDir
  计划安装到的目录（用于检查所在盘剩余空间与目录长度），可选。

.PARAMETER Requires
  需求列表（逗号分隔），格式 `<组件>:<约束>`，约束可为 any 或 >=6.0 / >3.10 / <=2.0 / =1.2.3。
  支持的组件名：dotnet、dotnetfx、vcpp、python、node、java、webview2、powershell、git、uv。
  例：-Requires "dotnet:>=6.0,vcpp:>=2015,webview2:any"

.PARAMETER OutFile
  可选：把 Markdown 报告写入该文件（UTF-8）。

.PARAMETER TestWritable
  可选：写一个临时文件到 $env:TEMP 并立即删除，验证临时目录可写（MSI 报 1603/2503 常见原因）。

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Test-InstallPrereq.ps1 -TargetDir "D:\App" -Requires "dotnet:>=6.0,vcpp:>=2015,python:>=3.10"
#>
param(
    [string]$TargetDir = '',
    [string[]]$Requires = @(),
    [string]$OutFile,
    [switch]$TestWritable
)

$ErrorActionPreference = 'Continue'

# ---------- 工具函数 ----------
function Get-RegValue {
    param([string]$Path, [string]$Name)
    try { return (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name } catch { return $null }
}

function Test-RegKey {
    param([string]$Path)
    try { return (Test-Path -LiteralPath $Path) } catch { return $false }
}

function ConvertTo-Ver {
    param([string]$Text)
    if (-not $Text) { return $null }
    $m = [regex]::Match($Text, '\d+(\.\d+)*')
    if (-not $m.Success) { return $null }
    $out = @()
    foreach ($p in $m.Value.Split('.')) { $out += [int]$p }
    return ,$out
}

function Compare-Ver {
    param($A, $B)
    $n = [Math]::Max($A.Count, $B.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $x = 0; $y = 0
        if ($i -lt $A.Count) { $x = $A[$i] }
        if ($i -lt $B.Count) { $y = $B[$i] }
        if ($x -lt $y) { return -1 }
        if ($x -gt $y) { return 1 }
    }
    return 0
}

function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments)
    try {
        $out = & $Exe @Arguments 2>&1 | Out-String
        return $out.Trim()
    } catch { return '' }
}

# ---------- 1. 系统与架构 ----------
$os = $null; $osCaption = '未知'; $osVersion = ''; $osBuild = ''; $osArch = ''
try {
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $osCaption = $os.Caption; $osVersion = $os.Version; $osBuild = $os.BuildNumber; $osArch = $os.OSArchitecture
} catch { }
$procArch = $env:PROCESSOR_ARCHITECTURE
$psVer = $PSVersionTable.PSVersion.ToString()

# ---------- 2. 长路径与关键路径长度 ----------
$longPaths = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' 'LongPathsEnabled'
$userLen = 0; if ($env:USERPROFILE) { $userLen = $env:USERPROFILE.Length }
$targetLen = 0; if ($TargetDir) { $targetLen = $TargetDir.Length }

# ---------- 3. 待重启状态 ----------
$pendingReasons = @()
if (Test-RegKey 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $pendingReasons += 'CBS RebootPending' }
if (Test-RegKey 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $pendingReasons += 'WindowsUpdate RebootRequired' }
try {
    $pfr = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'PendingFileRenameOperations'
    if ($pfr -and @($pfr).Count -gt 0) { $pendingReasons += 'PendingFileRenameOperations' }
} catch { }
$pendingText = if ($pendingReasons.Count -gt 0) { '是（' + ($pendingReasons -join ' / ') + '）' } else { '否' }

# ---------- 4. Windows Installer 服务 ----------
$msiText = '未检测到'
$msiStartMode = ''
try {
    $svc = Get-Service -Name msiserver -ErrorAction Stop
    try { $msiStartMode = (Get-CimInstance Win32_Service -Filter "Name='msiserver'" -ErrorAction Stop).StartMode } catch { }
    if ($svc.Status -eq 'Stopped' -and $msiStartMode -eq 'Manual') {
        $msiText = 'Stopped（启动类型：Manual，按需启动，正常）'
    } else {
        $msiText = '{0}（启动类型：{1}）' -f $svc.Status, $msiStartMode
    }
} catch { }

# ---------- 5. 磁盘与临时目录 ----------
$sysDrive = $env:SystemDrive
if (-not $sysDrive) { $sysDrive = 'C:' }
function Get-DriveFreeGB {
    param([string]$DriveLetter)
    try {
        $d = Get-CimInstance Win32_LogicalDisk -Filter ("DeviceID='" + $DriveLetter.TrimEnd('\') + "'") -ErrorAction Stop
        if ($d -and $d.Size -gt 0) {
            return @{ FreeGB = [math]::Round($d.FreeSpace / 1GB, 1); TotalGB = [math]::Round($d.Size / 1GB, 1); Pct = [math]::Round($d.FreeSpace / $d.Size * 100, 1) }
        }
    } catch { }
    return $null
}
$sysDisk = Get-DriveFreeGB $sysDrive
$targetDrive = $sysDrive
if ($TargetDir) {
    try { $targetDrive = [System.IO.Path]::GetPathRoot($TargetDir) } catch { }
}
$targetDisk = $null
if ($targetDrive) { $targetDisk = Get-DriveFreeGB $targetDrive }

$tempPath = $env:TEMP
$tempDisk = $null
if ($tempPath) {
    try { $tempDisk = Get-DriveFreeGB ([System.IO.Path]::GetPathRoot($tempPath)) } catch { }
}
$tempWritableText = '未测试（默认只读；加 -TestWritable 可测）'
$tempWritableBad = $false
if ($TestWritable -and $tempPath) {
    try {
        $probe = Join-Path $tempPath ('winops_probe_' + [guid]::NewGuid().ToString('N') + '.tmp')
        [System.IO.File]::WriteAllText($probe, 'probe')
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        $tempWritableText = '可写'
    } catch {
        $tempWritableText = '不可写（' + $_.Exception.Message + '）'
        $tempWritableBad = $true
    }
}

# ---------- 6. 运行时与依赖检测 ----------
$detected = @{}
$runtimeRows = @()

# 6.1 .NET Framework 4.x
$nfVer = ''; $nfRelease = $null
$nfRelease = Get-RegValue 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' 'Release'
if ($nfRelease) {
    $r = [int]$nfRelease
    if ($r -ge 533320) { $nfVer = '4.8.1' }
    elseif ($r -ge 528040) { $nfVer = '4.8' }
    elseif ($r -ge 461808) { $nfVer = '4.7.2' }
    elseif ($r -ge 461308) { $nfVer = '4.7.1' }
    elseif ($r -ge 460798) { $nfVer = '4.7' }
    elseif ($r -ge 394802) { $nfVer = '4.6.2' }
    elseif ($r -ge 394254) { $nfVer = '4.6.1' }
    elseif ($r -ge 393295) { $nfVer = '4.6' }
    else { $nfVer = '4.x (Release ' + $r + ')' }
    $nfVer = '{0}（Release {1}）' -f $nfVer, $nfRelease
    $detected['dotnetfx'] = @{ Ver = (ConvertTo-Ver ($nfVer.Split('（')[0])); Text = $nfVer }
} else {
    $detected['dotnetfx'] = @{ Ver = $null; Text = '未检测到 .NET Framework 4.x' }
}
$runtimeRows += [pscustomobject]@{ Name = '.NET Framework'; Value = $detected['dotnetfx'].Text }

# 6.2 .NET (Core / 5+)
$dotnetExe = ''
$dnCmd = Get-Command dotnet -ErrorAction SilentlyContinue
if ($dnCmd) { $dotnetExe = $dnCmd.Source }
elseif (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'dotnet\dotnet.exe')) { $dotnetExe = Join-Path $env:ProgramFiles 'dotnet\dotnet.exe' }
$dnText = '未检测到'; $dnVer = $null
if ($dotnetExe) {
    $dnOut = Invoke-Native -Exe $dotnetExe -Arguments @('--list-runtimes')
    $vers = @()
    foreach ($line in ($dnOut -split "`r?`n")) {
        $m = [regex]::Match($line, '^Microsoft\.(NETCore|WindowsDesktop|AspNetCore)\.App\s+(\d+\.\d+\.\d+)')
        if ($m.Success) { $vers += $m.Groups[2].Value }
    }
    if ($vers.Count -gt 0) {
        $uniq = $vers | Select-Object -Unique
        $sorted = $uniq | Sort-Object { $v = ConvertTo-Ver $_; [int]($v[0] * 100000 + $v[1] * 100 + $v[2]) } -Descending
        $dnVer = $sorted[0]
        $dnText = ('已安装：' + ($uniq -join ', '))
        $detected['dotnet'] = @{ Ver = (ConvertTo-Ver $dnVer); Text = $dnText }
    } else {
        $dnText = 'dotnet.exe 存在但未列出运行时'
        $detected['dotnet'] = @{ Ver = $null; Text = $dnText }
    }
} else {
    $detected['dotnet'] = @{ Ver = $null; Text = '未检测到（无 dotnet.exe）' }
}
$runtimeRows += [pscustomobject]@{ Name = '.NET 运行时（5+）'; Value = $dnText }

# 6.3 VC++ Redistributable
$vcNames = @()
foreach ($k in @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*')) {
    try {
        Get-ItemProperty -Path $k -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match 'Visual C\+\+.*Redistributable' } | ForEach-Object { $vcNames += [string]$_.DisplayName }
    } catch { }
}
$vcYears = @()
foreach ($n in $vcNames) {
    $ym = [regex]::Matches($n, '20\d\d')
    foreach ($y in $ym) { $vcYears += [int]$y.Value }
}
if ($vcYears.Count -gt 0) {
    $vcMax = ($vcYears | Measure-Object -Maximum).Maximum
    $vcUniq = $vcNames | Select-Object -Unique
    $vcText = '最高 ' + $vcMax + '；已装：' + ($vcUniq -join '；')
    $detected['vcpp'] = @{ Ver = (ConvertTo-Ver ([string]$vcMax)); Text = $vcText }
} else {
    $vcText = '未检测到 VC++ 可再发行组件'
    $detected['vcpp'] = @{ Ver = $null; Text = $vcText }
}
$runtimeRows += [pscustomobject]@{ Name = 'VC++ Redistributable'; Value = $vcText }

# 6.4 Python（排除 WindowsApps 0 字节占位）
$pyText = '未检测到'; $pyVer = $null
$pyCmd = Get-Command python -ErrorAction SilentlyContinue
$pyReal = $false
if ($pyCmd -and ($pyCmd.Source -notlike '*\WindowsApps\*')) {
    $pyOut = Invoke-Native -Exe $pyCmd.Source -Arguments @('--version')
    $m = [regex]::Match($pyOut, 'Python\s+(\d+\.\d+(\.\d+)?)')
    if ($m.Success) { $pyReal = $true; $pyVer = $m.Groups[1].Value; $pyText = '{0}（{1}）' -f $m.Groups[1].Value, $pyCmd.Source }
}
if (-not $pyReal) {
    $pyLauncher = Get-Command py -ErrorAction SilentlyContinue
    if ($pyLauncher) {
        $pyOut = Invoke-Native -Exe $pyLauncher.Source -Arguments @('-3', '--version')
        $m = [regex]::Match($pyOut, 'Python\s+(\d+\.\d+(\.\d+)?)')
        if ($m.Success) { $pyReal = $true; $pyVer = $m.Groups[1].Value; $pyText = '{0}（py 启动器）' -f $m.Groups[1].Value }
    }
}
if (-not $pyReal) {
    if ($pyCmd -and ($pyCmd.Source -like '*\WindowsApps\*')) {
        $pyText = '仅有 Store 占位（WindowsApps，0 字节），非真实 Python'
    }
}
$detected['python'] = @{ Ver = (ConvertTo-Ver $pyVer); Text = $pyText }
$runtimeRows += [pscustomobject]@{ Name = 'Python'; Value = $pyText }

# 6.5 Node.js
$nodeText = '未检测到'; $nodeVer = $null
$nodeCmd = Get-Command node -ErrorAction SilentlyContinue
if (-not $nodeCmd) {
    $p = Join-Path $env:ProgramFiles 'nodejs\node.exe'
    if (Test-Path -LiteralPath $p) { $nodeCmd = Get-Item -LiteralPath $p }
}
if ($nodeCmd) {
    $nodeOut = Invoke-Native -Exe $nodeCmd.Source -Arguments @('--version')
    $m = [regex]::Match($nodeOut, 'v?(\d+\.\d+\.\d+)')
    if ($m.Success) { $nodeVer = $m.Groups[1].Value; $nodeText = '{0}（{1}）' -f $nodeVer, $nodeCmd.Source }
    else { $nodeText = 'node.exe 存在但版本读取失败' }
}
$detected['node'] = @{ Ver = (ConvertTo-Ver $nodeVer); Text = $nodeText }
$runtimeRows += [pscustomobject]@{ Name = 'Node.js'; Value = $nodeText }

# 6.6 Java
$javaText = '未检测到'; $javaVer = $null
$javaCmd = Get-Command java -ErrorAction SilentlyContinue
if (-not $javaCmd -and $env:JAVA_HOME) {
    $p = Join-Path $env:JAVA_HOME 'bin\java.exe'
    if (Test-Path -LiteralPath $p) { $javaCmd = Get-Item -LiteralPath $p }
}
if ($javaCmd) {
    $javaOut = Invoke-Native -Exe $javaCmd.Source -Arguments @('-version')
    $m = [regex]::Match($javaOut, 'version\s+"([^"]+)"')
    if ($m.Success) {
        $raw = $m.Groups[1].Value
        if ($raw -like '1.8.*') { $javaVer = '8' } elseif ($raw -like '1.7.*') { $javaVer = '7' } else { $javaVer = $raw }
        $javaText = '{0}（{1}）' -f $raw, $javaCmd.Source
    } else { $javaText = 'java.exe 存在但版本读取失败' }
}
$detected['java'] = @{ Ver = (ConvertTo-Ver $javaVer); Text = $javaText }
$runtimeRows += [pscustomobject]@{ Name = 'Java'; Value = $javaText }

# 6.7 WebView2 Runtime
$wvText = '未检测到'; $wvVer = $null
foreach ($k in @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
        'HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}',
        'HKCU:\Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}')) {
    $pv = Get-RegValue $k 'pv'
    if ($pv) { $wvVer = [string]$pv; break }
}
if ($wvVer) { $wvText = $wvVer }
$detected['webview2'] = @{ Ver = (ConvertTo-Ver $wvVer); Text = $wvText }
$runtimeRows += [pscustomobject]@{ Name = 'WebView2 Runtime'; Value = $wvText }

# 6.8 PowerShell
$detected['powershell'] = @{ Ver = (ConvertTo-Ver $psVer); Text = $psVer }
$runtimeRows += [pscustomobject]@{ Name = 'PowerShell'; Value = $psVer }

# 6.9 Git
$gitText = '未检测到'; $gitVer = $null
$gitCmd = Get-Command git -ErrorAction SilentlyContinue
if ($gitCmd) {
    $gOut = Invoke-Native -Exe $gitCmd.Source -Arguments @('--version')
    $m = [regex]::Match($gOut, '(\d+\.\d+(\.\d+)?)')
    if ($m.Success) { $gitVer = $m.Groups[1].Value; $gitText = '{0}（{1}）' -f $gitVer, $gitCmd.Source }
}
$detected['git'] = @{ Ver = (ConvertTo-Ver $gitVer); Text = $gitText }
$runtimeRows += [pscustomobject]@{ Name = 'Git'; Value = $gitText }

# 6.10 uv
$uvText = '未检测到'; $uvVer = $null
$uvCmd = Get-Command uv -ErrorAction SilentlyContinue
if ($uvCmd) {
    $uOut = Invoke-Native -Exe $uvCmd.Source -Arguments @('--version')
    $m = [regex]::Match($uOut, '(\d+\.\d+(\.\d+)?)')
    if ($m.Success) { $uvVer = $m.Groups[1].Value; $uvText = '{0}（{1}）' -f $uvVer, $uvCmd.Source }
}
$detected['uv'] = @{ Ver = (ConvertTo-Ver $uvVer); Text = $uvText }
$runtimeRows += [pscustomobject]@{ Name = 'uv'; Value = $uvText }

# ---------- 7. 需求核对 ----------
$reqRows = @()
$issues = @()
$reqList = @()
foreach ($r in $Requires) {
    foreach ($piece in ($r -split ',')) {
        $p = $piece.Trim()
        if ($p) { $reqList += $p }
    }
}
foreach ($item in $reqList) {
    $name = ''; $constraint = 'any'
    $idx = $item.IndexOf(':')
    if ($idx -gt 0) { $name = $item.Substring(0, $idx).Trim().ToLower(); $constraint = $item.Substring($idx + 1).Trim() }
    else { $name = $item.Trim().ToLower() }
    if (-not $name) { continue }
    $op = '>='; $needText = ''
    if ($constraint -and $constraint -ne 'any') {
        $m = [regex]::Match($constraint, '^(>=|<=|==|>|<|=)?\s*([0-9][0-9.]*)$')
        if ($m.Success) {
            if ($m.Groups[1].Success -and $m.Groups[1].Value) { $op = $m.Groups[1].Value }
            $needText = $m.Groups[2].Value
        }
    }
    $det = $detected[$name]
    $actual = '未检测到'
    if ($det) { $actual = $det.Text }
    if (-not $det -or -not $det.Ver) {
        $result = '缺失'
        $reqRows += [pscustomobject]@{ Item = $name; Need = $constraint; Actual = $actual; Result = $result }
        $issues += ('**' + $name + '** 缺失（要求 ' + $constraint + '）：' + $actual)
        continue
    }
    if ($constraint -eq 'any' -or -not $needText) {
        $result = '满足'
    } else {
        $needArr = ConvertTo-Ver $needText
        $cmp = Compare-Ver $det.Ver $needArr
        $ok = $false
        switch ($op) {
            '>=' { $ok = ($cmp -ge 0) }
            '>' { $ok = ($cmp -gt 0) }
            '<=' { $ok = ($cmp -le 0) }
            '<' { $ok = ($cmp -lt 0) }
            '=' { $ok = ($cmp -eq 0) }
            '==' { $ok = ($cmp -eq 0) }
        }
        if ($ok) { $result = '满足' } else { $result = '版本不符' }
    }
    $reqRows += [pscustomobject]@{ Item = $name; Need = $constraint; Actual = $actual; Result = $result }
    if ($result -eq '版本不符') {
        $issues += ('**' + $name + '** 版本不符：要求 ' + $op + ' ' + $needText + '，实际 ' + $actual)
    }
}

# ---------- 8. 汇总建议 ----------
$advice = @()
foreach ($i in $issues) {
    if ($i -like '*dotnet*缺失*' -or $i -like '*dotnet*版本不符*') {
        $advice += '- ' + $i + ' → 安装对应大版本 .NET 运行时（https://dotnet.microsoft.com/download/dotnet ，架构须与程序一致；ASP.NET/桌面程序选 ASP.NET Core Runtime / .NET Desktop Runtime）'
    } elseif ($i -like '*dotnetfx*') {
        $advice += '- ' + $i + ' → 安装 .NET Framework 4.8（Windows 10/11 离线或在线安装包，装完需重启）'
    } elseif ($i -like '*vcpp*') {
        $advice += '- ' + $i + ' → 安装 VC++ 2015-2022 可再发行组件：x64 程序装 vc_redist.x64.exe，x86 程序装 vc_redist.x86.exe（https://aka.ms/vs/17/release/vc_redist.x64.exe ）'
    } elseif ($i -like '*python*') {
        $advice += '- ' + $i + ' → 安装 Python 对应版本（安装时勾选 Add python.exe to PATH）；若只有 WindowsApps 占位，先到「设置 → 应用 → 高级应用设置 → 应用执行别名」关闭 python 别名'
    } elseif ($i -like '*node*') {
        $advice += '- ' + $i + ' → 安装 Node.js 对应 LTS 版本（或 nvm-windows 切换版本）；已装但版本不符时确认 PATH 指向的 node 是哪一个'
    } elseif ($i -like '*java*') {
        $advice += '- ' + $i + ' → 安装对应大版本 JDK/JRE（如 Eclipse Temurin），并核对 JAVA_HOME 与 PATH'
    } elseif ($i -like '*webview2*') {
        $advice += '- ' + $i + ' → 安装 Microsoft Edge WebView2 Runtime（Evergreen Bootstrapper，微软官方下载页）'
    } elseif ($i -like '*git*') {
        $advice += '- ' + $i + ' → 安装 Git for Windows（git-scm.com）；若已有 PortableGit，确认其 bin 目录在 PATH 中（或调用时用完整路径）'
    } elseif ($i -like '*uv*') {
        $advice += '- ' + $i + ' → 安装 uv（官方 install 脚本或 pipx/官方 release 便携包），并确认其 bin 目录在 PATH 中'
    } else {
        $advice += '- ' + $i + ' → 按程序官方文档安装对应依赖后再试'
    }
}

if ($pendingReasons.Count -gt 0) {
    $advice += '- **系统有待重启项**（' + ($pendingReasons -join ' / ') + '）→ 建议先重启再安装；MSI 安装常因待重启文件改名报 1618 / 3010 / 1603'
}
if ($msiText -eq '未检测到') {
    $advice += '- **未检测到 Windows Installer 服务（msiserver）** → MSI 安装会失败（1601/1618/1722），需检查系统服务是否被精简或禁用'
} elseif ($msiStartMode -eq 'Disabled') {
    $advice += '- **Windows Installer 服务（msiserver）被禁用** → MSI 安装会失败；需在 services.msc 改回手动/自动并启动（net start msiserver）'
}
if ($targetDisk -and $targetDisk.FreeGB -lt 5) {
    $advice += '- **目标盘剩余空间偏小**（' + $targetDisk.FreeGB + ' GB）→ 安装前建议 ≥ 安装体积 × 3'
}
if ($targetLen -ge 200) {
    $advice += '- **目标目录路径偏长**（' + $targetLen + ' 字符）→ 超过 200 字符后续升级/依赖嵌套易触发 MAX_PATH 260，建议换短路径（如 D:\App）'
}
if ($targetLen -eq 0 -and $TargetDir) {
    $advice += '- 目标目录为空'
}
if ($longPaths -ne 1 -and $userLen -ge 45) {
    $advice += '- **未开启长路径且用户目录较长**（' + $userLen + ' 字符）→ 安装深层目录时可能触发 MAX_PATH 260'
}
if ($tempWritableBad) {
    $advice += '- **TEMP 目录不可写**（' + $tempPath + '）→ MSI 安装常报 1603 / 2503，需修复该目录权限或改 TEMP 到可写短路径'
}
if ($osArch -and $osArch -notlike '*64*') {
    $advice += '- **系统为 32 位架构** → 只能安装 32 位（x86）程序'
}

# ---------- 9. 输出 ----------
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('# 安装前环境前置检查报告（只读）')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('- 生成时间：' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
[void]$sb.AppendLine('- 目标目录：' + $(if ($TargetDir) { $TargetDir } else { '（未指定）' }))
[void]$sb.AppendLine('- 说明：纯只读检查，未安装/未修改任何系统配置' + $(if ($TestWritable) { '；TEMP 写入测试已启用（写临时文件后立即删除）' } else { '' }))
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 1. 系统与环境')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| 项目 | 现状 |')
[void]$sb.AppendLine('|---|---|')
[void]$sb.AppendLine(('| 操作系统 | {0} |' -f $osCaption))
[void]$sb.AppendLine(('| 系统版本 / 内部版本 | {0} / {1} |' -f $osVersion, $osBuild))
[void]$sb.AppendLine(('| 系统架构 / 进程架构 | {0} / {1} |' -f $osArch, $procArch))
[void]$sb.AppendLine(('| PowerShell | {0} |' -f $psVer))
[void]$sb.AppendLine(('| 长路径开关 LongPathsEnabled | {0} |' -f $(if ($null -eq $longPaths) { '未读取到' } else { $longPaths })))
[void]$sb.AppendLine(('| 用户目录长度 | {0} 字符（{1}） |' -f $userLen, $env:USERPROFILE))
[void]$sb.AppendLine(('| 目标目录长度 | {0} |' -f $(if ($TargetDir) { '' + $targetLen + ' 字符' } else { '未指定' })))
[void]$sb.AppendLine(('| 待重启状态 | {0} |' -f $pendingText))
[void]$sb.AppendLine(('| Windows Installer 服务 | {0} |' -f $msiText))
if ($sysDisk) { [void]$sb.AppendLine(('| 系统盘 {0} | 剩余 {1} GB / 共 {2} GB（{3}%） |' -f $sysDrive, $sysDisk.FreeGB, $sysDisk.TotalGB, $sysDisk.Pct)) }
if ($targetDisk) { [void]$sb.AppendLine(('| 目标盘 {0} | 剩余 {1} GB / 共 {2} GB（{3}%） |' -f $targetDrive, $targetDisk.FreeGB, $targetDisk.TotalGB, $targetDisk.Pct)) }
[void]$sb.AppendLine(('| 临时目录 TEMP | {0}（{1}；可写性：{2}） |' -f $tempPath, $(if ($tempDisk) { '所在盘剩余 ' + $tempDisk.FreeGB + ' GB' } else { '所在盘未识别' }), $tempWritableText))
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 2. 运行时与依赖')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| 组件 | 检测结果 |')
[void]$sb.AppendLine('|---|---|')
foreach ($row in $runtimeRows) {
    [void]$sb.AppendLine(('| {0} | {1} |' -f $row.Name, ($row.Value -replace '\|', '/')))
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 3. 需求核对')
[void]$sb.AppendLine('')
if ($reqRows.Count -eq 0) {
    [void]$sb.AppendLine('- 未提供 -Requires，未做版本需求核对（可用 `-Requires "dotnet:>=6.0,vcpp:>=2015"` 指定）')
} else {
    [void]$sb.AppendLine('| 需求 | 要求 | 实际 | 结果 |')
    [void]$sb.AppendLine('|---|---|---|---|')
    foreach ($r in $reqRows) {
        [void]$sb.AppendLine(('| {0} | {1} | {2} | {3} |' -f $r.Item, $r.Need, ($r.Actual -replace '\|', '/'), $r.Result))
    }
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 4. 结论与建议')
[void]$sb.AppendLine('')
if ($advice.Count -eq 0) {
    [void]$sb.AppendLine('- 未发现环境阻塞项；按变更确认单继续即可。')
} else {
    foreach ($a in $advice) { [void]$sb.AppendLine($a) }
}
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
