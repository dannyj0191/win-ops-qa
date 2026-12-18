<#
.SYNOPSIS
  只读网络连通性诊断：对比系统解析与 DoH 解析，识别 0.0.0.0 / 0.0.0.1 类 DNS 污染，并检查 hosts 配置、TCP 443、HTTPS 响应。

.DESCRIPTION
  纯只读：不修改 hosts、不修改 DNS 设置、不修改任何系统配置；仅在指定 -OutFile 时写出 Markdown 报告。
  适用场景：浏览器报 ERR_ADDRESS_UNREACHABLE / ERR_NAME_NOT_RESOLVED、OAuth 回调打不开、接口连不上，
  需要快速区分「DNS 污染 / 域名不存在 / 端口或防火墙 / TLS」时使用。

.PARAMETER Targets
  主机名或 URL 列表，例如 codebuddy.ai, https://www.workbuddy.cn/ 。
  通过 -File 调用时多值可能被合并成一个字符串，脚本会自动按逗号拆分。

.PARAMETER DohServer
  DoH 解析服务地址，默认阿里 DoH（https://dns.alidns.com/resolve）。

.PARAMETER TimeoutMs
  TCP / HTTPS 探测超时（毫秒），默认 5000。

.PARAMETER OutFile
  可选：把 Markdown 报告同时写入该文件（UTF-8）。

.EXAMPLE
  powershell -NoProfile -ExecutionPolicy Bypass -File Test-NetDiag.ps1 -Targets codebuddy.ai,www.codebuddy.ai,github.com
#>
param(
    [Parameter(Mandatory = $true)][string[]]$Targets,
    [string]$DohServer = 'https://dns.alidns.com/resolve',
    [int]$TimeoutMs = 5000,
    [string]$OutFile
)

$ErrorActionPreference = 'Continue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }

function Test-SinkholeIp {
    param([string]$Ip)
    if (-not $Ip) { return $false }
    if ($Ip -in @('0.0.0.0', '0.0.0.1', '127.0.0.1', '::', '::1', '255.255.255.255')) { return $true }
    if ($Ip -like '0.*') { return $true }
    return $false
}

function Get-HostsMatch {
    param([string]$TargetHost)
    $result = @()
    $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if (Test-Path -LiteralPath $hostsPath) {
        try {
            $lines = Get-Content -LiteralPath $hostsPath -ErrorAction Stop
            foreach ($line in $lines) {
                $trim = $line.Trim()
                if ($trim -eq '' -or $trim.StartsWith('#')) { continue }
                $parts = $trim -split '\s+'
                if ($parts.Length -ge 2) {
                    $names = $parts[1..($parts.Length - 1)]
                    if ($names -contains $TargetHost) { $result += $trim }
                }
            }
        } catch { }
    }
    return $result
}

function Resolve-System {
    param([string]$TargetHost)
    $ips = @()
    $err = ''
    try {
        $addrs = [System.Net.Dns]::GetHostAddresses($TargetHost)
        foreach ($a in $addrs) {
            if ($a.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork) { $ips += $a.IPAddressToString }
        }
    } catch { $err = $_.Exception.Message }
    return @{ Ips = $ips; Error = $err }
}

function Resolve-Doh {
    param([string]$TargetHost)
    $ips = @()
    $err = ''
    try {
        $uri = '{0}?name={1}&type=A' -f $DohServer.TrimEnd('/'), [uri]::EscapeDataString($TargetHost)
        $resp = Invoke-RestMethod -Uri $uri -TimeoutSec 10 -UseBasicParsing -ErrorAction Stop
        if ($resp -and $resp.Answer) {
            foreach ($ans in $resp.Answer) {
                if ($ans.type -eq 1 -and $ans.data) { $ips += [string]$ans.data }
            }
        }
    } catch { $err = $_.Exception.Message }
    return @{ Ips = $ips; Error = $err }
}

function Test-TcpPort {
    param([string]$Ip, [int]$Port, [int]$Timeout)
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $ar = $client.BeginConnect($Ip, $Port, $null, $null)
        $ok = $ar.AsyncWaitHandle.WaitOne($Timeout, $false)
        if ($ok) { $client.EndConnect($ar); return $true }
        return $false
    } catch {
        return $false
    } finally {
        if ($client) { try { $client.Close() } catch { } }
    }
}

function Test-HttpsStatus {
    param([string]$TargetHost, [int]$Timeout)
    $code = ''
    $err = ''
    try {
        $req = [System.Net.HttpWebRequest]::Create(('https://{0}/' -f $TargetHost))
        $req.Method = 'GET'
        $req.Timeout = $Timeout
        $req.ReadWriteTimeout = $Timeout
        $req.AllowAutoRedirect = $false
        $req.UserAgent = 'win-ops-qa-nediag/1.0'
        try {
            $resp = $req.GetResponse()
            $code = [string][int]$resp.StatusCode
            $resp.Close()
        } catch [System.Net.WebException] {
            if ($_.Exception.Response) {
                try { $code = [string][int]$_.Exception.Response.StatusCode } catch { $code = '?' }
            } else {
                $err = [string]$_.Exception.Status
            }
        }
    } catch { $err = $_.Exception.Message }
    return @{ Code = $code; Error = $err }
}

# 拆分被 -File 合并的多值参数
$targetList = @()
foreach ($t in $Targets) {
    foreach ($piece in ($t -split ',')) {
        $p = $piece.Trim()
        if ($p) { $targetList += $p }
    }
}

$rows = @()
$suggestions = @()
$okCount = 0
$issueCount = 0

foreach ($raw in $targetList) {
    $targetHost = $raw
    if ($raw -match '^[a-zA-Z][a-zA-Z0-9+.-]*://') {
        try { $targetHost = ([uri]$raw).Host } catch { }
    } else {
        $targetHost = ($raw -split '/')[0]
    }
    if (-not $targetHost) { continue }

    $sys = Resolve-System -TargetHost $targetHost
    $doh = Resolve-Doh -TargetHost $targetHost
    $hostsHits = @(Get-HostsMatch -TargetHost $targetHost)

    $sysText = if ($sys.Ips.Count -gt 0) { $sys.Ips -join ', ' } elseif ($sys.Error) { '解析失败' } else { '无 A 记录' }
    $dohText = if ($doh.Ips.Count -gt 0) { $doh.Ips -join ', ' } elseif ($doh.Error) { 'DoH 不可达' } else { '无 A 记录' }
    $hostsText = if ($hostsHits.Count -gt 0) { '已配置' } else { '无' }

    $sysReal = @($sys.Ips | Where-Object { -not (Test-SinkholeIp $_) })
    $sysSink = @($sys.Ips | Where-Object { Test-SinkholeIp $_ })
    $dohReal = @($doh.Ips | Where-Object { -not (Test-SinkholeIp $_) })
    $hostsSink = @()
    foreach ($hit in $hostsHits) {
        $first = ($hit -split '\s+')[0]
        if (Test-SinkholeIp $first) { $hostsSink += $first }
    }
    $sinkAll = @($sysSink + $hostsSink | Select-Object -Unique)

    $verdict = ''
    $advice = ''
    $isOk = $false

    if ($sysReal.Count -eq 0 -and $sinkAll.Count -gt 0) {
        # 系统解析只给出 0.0.0.0 / 0.0.0.1 / 127.0.0.1 这类地址（或 hosts 把它们指到了这类地址）
        $sinkList = $sinkAll -join ', '
        $pick = @($dohReal | Select-Object -First 2)
        if ($dohReal.Count -gt 0) {
            $verdict = 'DNS 污染/被拦截（解析指向 ' + $sinkList + '）'
            if ($hostsHits.Count -gt 0) {
                $advice = 'hosts 中已有该域名条目（' + ($hostsHits -join ' ; ') + '）且指向被屏蔽地址：删除该行或改为 `' + ($pick -join ' ') + ' ' + $targetHost + '`，再 `ipconfig /flushdns`，用 `Resolve-DnsName ' + $targetHost + '` 或 `curl.exe --noproxy "*" -I https://' + $targetHost + '/` 验证。'
            } else {
                $advice = '建议（需确认后执行，需管理员）：备份 hosts → 追加 `' + ($pick -join ' ') + ' ' + $targetHost + '` → `ipconfig /flushdns` → 用 `Resolve-DnsName ' + $targetHost + '` 或 `curl.exe --noproxy "*" -I https://' + $targetHost + '/` 验证。注意 nslookup 不读 hosts；Edge/Chrome 若开了安全 DNS(DoH) 会绕过 hosts。'
            }
        } else {
            $verdict = 'DNS 异常（解析指向 ' + $sinkList + '，DoH 也无有效 A 记录）'
            $advice = '域名可能不存在或已下线；先用 DoH 复核域名拼写，再检查是否产品侧配置了旧域名。'
        }
    } elseif ($sys.Ips.Count -eq 0) {
        $verdict = '系统解析失败'
        if ($hostsHits.Count -gt 0) {
            $advice = 'hosts 中已有该域名条目（' + ($hostsHits -join ' ; ') + '）但系统解析失败：检查 hosts 行格式（IP 与主机名用空格分隔、无多余字符）；DoH 若有结果可按上面建议修正。'
        } else {
            $advice = '检查 DNS 服务器设置（Get-DnsClientServerAddress）与网络连接；再用 DoH 结果判断域名本身是否存在。'
        }
    } else {
        # 系统解析出了真实 IP，继续测端口与 HTTPS
        $probeIp = $sysReal[0]
        $tcpOk = Test-TcpPort -Ip $probeIp -Port 443 -Timeout $TimeoutMs
        $https = Test-HttpsStatus -TargetHost $targetHost -Timeout $TimeoutMs
        $tcpText = if ($tcpOk) { '通' } else { '不通' }
        $httpsText = if ($https.Code) { 'HTTP ' + $https.Code } elseif ($https.Error) { '失败(' + $https.Error + ')' } else { '无响应' }
        if ($tcpOk) {
            $verdict = '正常（' + $httpsText + '）'
            $isOk = $true
        } else {
            $verdict = '解析正常但 TCP 443 不通'
            $advice = '检查代理/防火墙/安全软件是否拦截；确认出口网络能否访问该 IP。'
        }
        $rows += [pscustomobject]@{
            Host = $targetHost; Sys = $sysText; Doh = $dohText; Hosts = $hostsText; Tcp = $tcpText; Https = $httpsText; Verdict = $verdict
        }
        if ($isOk) { $okCount++ } else { $issueCount++; $suggestions += ('- **' + $targetHost + '**：' + $advice) }
        continue
    }

    $rows += [pscustomobject]@{
        Host = $targetHost; Sys = $sysText; Doh = $dohText; Hosts = $hostsText; Tcp = '-'; Https = '-'; Verdict = $verdict
    }
    $issueCount++
    if ($advice) { $suggestions += ('- **' + $targetHost + '**：' + $advice) }
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('# 网络连通性诊断报告（只读）')
[void]$sb.AppendLine('')
[void]$sb.AppendLine('- 生成时间：' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
[void]$sb.AppendLine('- 探测目标数：' + $rows.Count + '（正常 ' + $okCount + ' / 异常 ' + $issueCount + '）')
[void]$sb.AppendLine('- 说明：纯只读诊断，未修改 hosts / DNS / 任何系统配置；DoH 源：' + $DohServer)
[void]$sb.AppendLine('')
[void]$sb.AppendLine('| 主机 | 系统解析 | DoH 解析 | hosts 配置 | TCP 443 | HTTPS | 判定 |')
[void]$sb.AppendLine('|---|---|---|---|---|---|---|')
foreach ($r in $rows) {
    [void]$sb.AppendLine(('| {0} | {1} | {2} | {3} | {4} | {5} | {6} |' -f $r.Host, $r.Sys, $r.Doh, $r.Hosts, $r.Tcp, $r.Https, $r.Verdict))
}
[void]$sb.AppendLine('')
[void]$sb.AppendLine('## 结论与建议')
[void]$sb.AppendLine('')
if ($suggestions.Count -eq 0) {
    [void]$sb.AppendLine('- 全部目标解析与连通性正常。')
} else {
    foreach ($s in $suggestions) { [void]$sb.AppendLine($s) }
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
