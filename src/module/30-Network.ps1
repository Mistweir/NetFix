# Adapter discovery, TCP probes, NET class registry helpers, firewall helpers.
$script:NetClassGuid = '4d36e972-e325-11ce-bfc1-08002be10318'
$script:NetClassKey  = 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
$script:NetClassReg  = 'HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'
$script:VirtualAdapterPattern = 'VMnet|VirtualBox|vEthernet|Hyper-V|WAN Miniport|Kernel Debug|Loopback|Teredo|IP-HTTPS|6to4|isatap|Pseudo-Interface'

function Get-NetFixAdapters {
    param([switch]$IncludeHidden)
    try {
        if ($IncludeHidden) { return @(Get-NetAdapter -IncludeHidden -ErrorAction Stop) }
        return @(Get-NetAdapter -ErrorAction Stop)
    } catch {
        return @()
    }
}

function Get-NetFixEthernetAdapters {
    # Wired / USB tethering only. Wi-Fi (MediaTek Wi-Fi, MT792x), Bluetooth,
    # VPN, Hyper-V/VMware/VirtualBox virtual adapters are explicitly excluded.
    $exclude = 'Wi-Fi|Wireless|WLAN|802\.11|MT79[0-9]|Bluetooth|蓝牙|VMnet|VirtualBox|vEthernet|Hyper-V|TAP|VPN|Loopback|Kernel Debug|WAN Miniport'
    $include = 'Ethernet|GbE|RTL81|Realtek PCIe|I21[0-9]|I22[0-9]|USB.*LAN|USB.*GbE|RNDIS|Remote NDIS|NDIS.*Sharing|Atheros|Broadcom|以太网'
    return @(Get-NetFixAdapters | Where-Object {
        $desc = [string]$_.InterfaceDescription
        if ($desc -match $exclude -or $_.Name -match 'WLAN|Wi-Fi|蓝牙|Bluetooth') { return $false }
        if ($_.PhysicalMediaType -match '802\.3|Ethernet') { return $true }
        return ($desc -match $include -or $_.Name -match '以太网|Ethernet')
    })
}

function Get-NetFixBluetoothAdapters {
    return @(Get-NetFixAdapters | Where-Object {
        $_.InterfaceDescription -match 'Bluetooth|PAN|个人区域' -or $_.Name -match 'Bluetooth|蓝牙'
    })
}

function Get-NetFixIPv4 {
    param($Adapter)
    if (-not $Adapter) { return @() }
    return @(Get-NetIPAddress -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.IPAddress -notlike '127.*' })
}

function Get-NetFixUsableIPv4 {
    param($Adapter)
    return @(Get-NetFixIPv4 -Adapter $Adapter | Where-Object {
        $_.IPAddress -notlike '169.254.*' -and $_.IPAddress -notlike '0.*'
    })
}

function Get-NetFixPrimaryIPv4 {
    $candidates = @()
    foreach ($a in (Get-NetFixAdapters | Where-Object { $_.Status -eq 'Up' })) {
        if ($a.InterfaceDescription -match $script:VirtualAdapterPattern) { continue }
        if ($a.Name -match 'VMnet|vEthernet|WAN Miniport|Loopback|Teredo|IP-HTTPS|6to4|isatap') { continue }
        foreach ($ip in (Get-NetFixIPv4 -Adapter $a)) {
            if ($ip.IPAddress -notlike '169.254.*' -and $ip.IPAddress -notlike '127.*') {
                $candidates += [pscustomobject]@{ Adapter = $a.Name; IP = $ip.IPAddress; Prefix = $ip.PrefixLength; Description = $a.InterfaceDescription }
            }
        }
    }
    return @($candidates)
}

function Get-NetFixDefaultGateway {
    try {
        $cfg = Get-NetIPConfiguration -ErrorAction SilentlyContinue | Where-Object { $_.IPv4DefaultGateway }
        if ($cfg) { return @($cfg | ForEach-Object { $_.IPv4DefaultGateway.NextHop }) }
    } catch { }
    return @()
}

function Test-NetFixTcp {
    param([string]$HostName, [int]$Port, [int]$TimeoutMs = 3000)
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) {
            return [pscustomobject]@{ Ok = $false; Error = 'timeout'; ElapsedMs = $sw.ElapsedMilliseconds }
        }
        $client.EndConnect($iar)
        return [pscustomobject]@{ Ok = $true; Error = ''; ElapsedMs = $sw.ElapsedMilliseconds }
    } catch {
        return [pscustomobject]@{ Ok = $false; Error = $_.Exception.Message; ElapsedMs = $sw.ElapsedMilliseconds }
    } finally {
        try { $client.Close() } catch { }
        $sw.Stop()
    }
}

function Get-NetFixTcpBanner {
    param([string]$HostName, [int]$Port, [int]$TimeoutMs = 3000)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) { return $null }
        $client.EndConnect($iar)
        $client.ReceiveTimeout = $TimeoutMs
        $stream = $client.GetStream()
        $buf = New-Object byte[] 256
        $n = $stream.Read($buf, 0, $buf.Length)
        if ($n -le 0) { return $null }
        return ([System.Text.Encoding]::ASCII.GetString($buf, 0, $n)).Trim()
    } catch {
        return $null
    } finally {
        try { $client.Close() } catch { }
    }
}

function Test-NetFixInternet {
    param([int]$TimeoutMs = 2500)
    $targets = @(
        @{ Host = '1.1.1.1'; Port = 443 },
        @{ Host = '223.5.5.5'; Port = 53 },
        @{ Host = '8.8.8.8'; Port = 53 }
    )
    foreach ($t in $targets) {
        if ((Test-NetFixTcp -HostName $t.Host -Port $t.Port -TimeoutMs $TimeoutMs).Ok) { return $true }
    }
    return $false
}

function Test-NetFixDns {
    try {
        $r = Resolve-DnsName 'www.msftconnecttest.com' -ErrorAction Stop -QuickTimeout
        return [bool]$r
    } catch {
        try {
            $r = [System.Net.Dns]::GetHostAddresses('www.microsoft.com')
            return [bool]$r
        } catch { return $false }
    }
}

function Get-NetFixPnPNetDevices {
    return @(Get-PnpDevice -Class Net -ErrorAction SilentlyContinue | Sort-Object Status, FriendlyName)
}

function Get-NetFixCode56Devices {
    return @(Get-PnpDevice -Class Net -ErrorAction SilentlyContinue |
        Where-Object { $_.Problem -eq 'CM_PROB_NEED_CLASS_CONFIG' })
}

function Get-NetFixProblemNetDevices {
    return @(Get-PnpDevice -Class Net -ErrorAction SilentlyContinue |
        Where-Object { $_.Problem -eq 'CM_PROB_NEED_CLASS_CONFIG' -or $_.Status -eq 'Error' })
}

function Get-NetFixNetClassRows {
    $key = $script:NetClassKey
    $subs = @(Get-ChildItem $key -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -match '^\d{4}$' })
    $rows = @()
    foreach ($s in $subs) {
        $p = Get-ItemProperty $s.PSPath -ErrorAction SilentlyContinue
        $rows += [pscustomobject]@{
            SubKey     = $s.PSChildName
            Path       = $s.PSPath
            DriverDesc = $p.DriverDesc
            DevID      = $p.DeviceInstanceID
            InfPath    = $p.InfPath
            InfSection = $p.InfSection
            Driver     = $p.Driver
            NetCfg     = $p.NetCfgInstanceId
            HasDevID   = -not [string]::IsNullOrWhiteSpace([string]$p.DeviceInstanceID)
        }
    }
    return @($rows)
}

function Get-NetFixBadNetClassRows {
    param([switch]$IncludeBluetooth)
    $nicPattern = 'Ethernet|GbE|Realtek|Intel|MediaTek|MT79|Wi-Fi|Wireless|WLAN|802\.11|USB.*LAN|Killer|Atheros|Broadcom|RTL|I21[0-9]|I22[0-9]|以太网|无线'
    if ($IncludeBluetooth) { $nicPattern += '|Bluetooth|PAN|蓝牙' }
    return @(Get-NetFixNetClassRows | Where-Object {
        (-not $_.HasDevID) -and $_.DriverDesc -and ($_.DriverDesc -match $nicPattern)
    })
}

# Parse pnputil /enum-drivers instead of relying on the old hard-coded
# oem28/oem52/oem61 names, which only existed on one machine.
function Get-NetFixNetInfs {
    $text = ''
    try { $text = (pnputil.exe /enum-drivers 2>&1 | Out-String) } catch { return @() }
    if (-not $text) { return @() }

    $blocks = [regex]::Split($text, '(?:\r?\n){2,}')
    $result = @()
    foreach ($block in $blocks) {
        if ($block -notmatch '(?im)\b(oem\d+\.inf)\b') { continue }
        $inf = $matches[1]
        $isNet = ($block -match '4d36e972-e325-11ce-bfc1-08002be10318') -or
                 ($block -match '(?im)^\s*(Class Name|类名称)\s*[:：]\s*(Net|Network|网络适配器)')
        if (-not $isNet) { continue }
        $provider = ''
        if ($block -match '(?im)^\s*(Provider Name|提供程序名称)\s*[:：]\s*(.+)$') { $provider = $matches[2].Trim() }
        $version = ''
        if ($block -match '(?im)^\s*(Driver Version|驱动程序版本)\s*[:：]\s*(.+)$') { $version = $matches[2].Trim() }
        $result += [pscustomobject]@{
            Inf      = $inf
            FullPath = (Join-Path $env:SystemRoot ('INF\' + $inf))
            Provider = $provider
            Version  = $version
        }
    }
    return @($result)
}

function Get-NetFixLinkScope {
    param($Context)
    if ($null -eq $Context) { return '' }
    if (-not (Get-NetFixSetting -Context $Context -Name 'firewallScopeToLinkNet' -Default $true)) { return '' }
    $net = [string](Get-NetFixSetting -Context $Context -Name 'linkNet' -Default '192.168.137')
    if ($net -match '/') { return $net }
    return ($net + '.0/24')
}

function Remove-NetFixFirewallRuleByName {
    param([string]$Name)
    try {
        Get-NetFirewallRule -DisplayName $Name -ErrorAction SilentlyContinue | Remove-NetFirewallRule -ErrorAction SilentlyContinue
    } catch { }
}

function Remove-NetFixFirewallRules {
    try {
        Get-NetFirewallRule -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like 'NetFix-*' } |
            Remove-NetFirewallRule -ErrorAction SilentlyContinue
    } catch { }
}

function New-NetFixFirewallRule {
    param(
        $Context,
        [string]$Name,
        [int]$Port = 0,
        [string]$Protocol = 'TCP',
        [switch]$Icmp,
        [string[]]$Scope = @()
    )

    Remove-NetFixFirewallRuleByName -Name $Name
    $params = @{
        DisplayName = $Name
        Direction   = 'Inbound'
        Action      = 'Allow'
        Profile     = 'Any'
        ErrorAction = 'Stop'
    }
    if ($Scope) { $params['RemoteAddress'] = $Scope }
    if ($Icmp) {
        $params['Protocol'] = 'ICMPv4'
        $params['IcmpType'] = 8
    } else {
        $params['Protocol'] = $Protocol
        $params['LocalPort'] = $Port
    }
    try {
        New-NetFirewallRule @params | Out-Null
        Add-NetFixJournal -Context $Context -Type 'firewall' -Name $Name -Data @{
            name = $Name; port = $Port; protocol = $Protocol; scope = $Scope; icmp = [bool]$Icmp
        } -Note 'inbound allow rule'
        return $true
    } catch {
        Write-NetFixLog -Context $Context -Level Warn -Message ('防火墙规则创建失败 ' + $Name + ': ' + $_.Exception.Message)
        return $false
    }
}

function Set-NetFixStaticIp {
    param($Context, $Adapter, [string]$IPAddress, [int]$PrefixLength = 24, [switch]$Force)

    if (-not $Adapter) { throw 'Set-NetFixStaticIp: adapter is required' }
    $existing = @(Get-NetFixIPv4 -Adapter $Adapter)
    $usable = @($existing | Where-Object { $_.IPAddress -notlike '169.254.*' })
    if ($usable.Count -gt 0 -and -not $Force) {
        return $false
    }

    $ifGuid = $Adapter.InterfaceGuid
    foreach ($ip in $existing) {
        Add-NetFixJournal -Context $Context -Type 'static-ip-old' -Name ($Adapter.Name + '|' + $ip.IPAddress) -Data @{
            adapter = $Adapter.Name; ifGuid = $ifGuid; ifIndex = $Adapter.ifIndex
            ip = $ip.IPAddress; prefix = $ip.PrefixLength; origin = [string]$ip.PrefixOrigin
        } -Note 'pre-existing IPv4 removed before setting NetFix static address'
        try { Remove-NetIPAddress -InterfaceIndex $Adapter.ifIndex -IPAddress $ip.IPAddress -Confirm:$false -ErrorAction SilentlyContinue } catch { }
    }
    try {
        Get-NetRoute -InterfaceIndex $Adapter.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.DestinationPrefix -eq '0.0.0.0/0' } |
            Remove-NetRoute -Confirm:$false -ErrorAction SilentlyContinue
    } catch { }

    Add-NetFixJournal -Context $Context -Type 'static-ip' -Name ($Adapter.Name + '|' + $IPAddress) -Data @{
        adapter = $Adapter.Name; ifGuid = $ifGuid; ifIndex = $Adapter.ifIndex
        ip = $IPAddress; prefix = $PrefixLength
    } -Note 'NetFix static IPv4'
    New-NetIPAddress -InterfaceIndex $Adapter.ifIndex -IPAddress $IPAddress -PrefixLength $PrefixLength -ErrorAction Stop | Out-Null
    return $true
}

function Restart-NetFixAdapter {
    param($Context, $Adapter, [int]$WaitSeconds = 5)
    if (-not $Adapter) { return $false }
    try {
        Disable-NetAdapter -Name $Adapter.Name -Confirm:$false -ErrorAction Stop
        Start-Sleep -Seconds 2
        Enable-NetAdapter -Name $Adapter.Name -Confirm:$false -ErrorAction Stop
        Start-Sleep -Seconds $WaitSeconds
        return $true
    } catch {
        Write-NetFixLog -Context $Context -Level Warn -Message ('重启网卡失败 ' + $Adapter.Name + ': ' + $_.Exception.Message)
        return $false
    }
}

function Get-NetFixCidrFromAddress {
    param([string]$IPAddress, [int]$PrefixLength)
    try {
        $ip = [System.Net.IPAddress]::Parse($IPAddress)
        $b = $ip.GetAddressBytes()
        if ($b.Length -ne 4) { return '' }
        $prefix = [Math]::Max(0, [Math]::Min(32, $PrefixLength))
        $net = New-Object byte[] 4
        for ($i = 0; $i -lt 4; $i++) {
            $bits = [Math]::Min(8, [Math]::Max(0, $prefix - ($i * 8)))
            $mask = (0xFF -shl (8 - $bits)) -band 0xFF
            $net[$i] = [byte]([int]$b[$i] -band $mask)
        }
        return ('{0}.{1}.{2}.{3}/{4}' -f $net[0], $net[1], $net[2], $net[3], $prefix)
    } catch {
        return ''
    }
}

function Get-NetFixLocalScopes {
    $scopes = New-Object System.Collections.Generic.List[string]
    foreach ($a in (Get-NetFixAdapters | Where-Object {
        $_.Status -eq 'Up' -and
        $_.InterfaceDescription -notmatch $script:VirtualAdapterPattern -and
        $_.Name -notmatch 'VMnet|vEthernet|WAN Miniport|Loopback|Teredo|IP-HTTPS|6to4|isatap'
    })) {
        foreach ($ip in (Get-NetFixUsableIPv4 -Adapter $a)) {
            $cidr = Get-NetFixCidrFromAddress -IPAddress $ip.IPAddress -PrefixLength $ip.PrefixLength
            if ($cidr -and -not $scopes.Contains($cidr)) { $scopes.Add($cidr) }
        }
    }
    return @($scopes)
}

function Get-NetFixAdapterSnapshot {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add(('{0,-22} {1,-12} {2,-24} {3}' -f 'Name','Status','MediaState','Description'))
    foreach ($a in (Get-NetFixAdapters -IncludeHidden | Where-Object { $_.InterfaceDescription -notmatch 'Loopback|Kernel Debug' })) {
        $lines.Add(('{0,-22} {1,-12} {2,-24} {3}' -f $a.Name, $a.Status, $a.MediaConnectionState, $a.InterfaceDescription))
        foreach ($ip in (Get-NetFixIPv4 -Adapter $a)) {
            $lines.Add(('    IPv4 {0}/{1}  Origin={2}' -f $ip.IPAddress, $ip.PrefixLength, $ip.PrefixOrigin))
        }
    }
    return @($lines)
}
