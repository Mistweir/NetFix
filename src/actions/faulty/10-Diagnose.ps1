function Invoke-NetFixDiagnose {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '只读诊断'
    $lines = New-Object System.Collections.Generic.List[string]
    function Add-Line {
        param([string]$Text = '', [string]$Level = 'Info')
        $lines.Add($Text)
        Write-NetFixLog -Context $Context -Level $Level -Message $Text
    }

    Add-Line ('NetFix diagnose: ' + (Get-Date)) 'Detail'
    Add-Line ('Machine: ' + $env:COMPUTERNAME + '   User: ' + $env:USERNAME + '   Admin: ' + (Test-NetFixAdmin)) 'Detail'
    Add-Line ('PowerShell: ' + $PSVersionTable.PSVersion.ToString()) 'Detail'

    Add-Line '系统' 'Step'
    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
        $bios = Get-CimInstance Win32_BIOS -ErrorAction SilentlyContinue
        Add-Line ('  ' + $cs.Manufacturer + ' ' + $cs.Model + '   S/N: ' + $bios.SerialNumber)
        Add-Line ('  ' + $os.Caption + '  Build ' + $os.BuildNumber + '.' + $os.Version + '  ' + $os.OSArchitecture)
        Add-Line ('  启动时间: ' + $os.LastBootUpTime + '   运行时长: ' + ((Get-Date) - $os.LastBootUpTime).ToString())
    } catch {
        Add-Line ('  读取失败: ' + $_.Exception.Message) 'Warn'
    }

    Add-Line '网卡与地址' 'Step'
    foreach ($a in (Get-NetFixAdapters -IncludeHidden | Where-Object {
        $_.InterfaceDescription -notmatch $script:VirtualAdapterPattern -and
        $_.Name -notmatch 'VMnet|vEthernet|WAN Miniport|Loopback|Teredo|IP-HTTPS|6to4|isatap'
    })) {
        Add-Line ('  [' + $a.Status + '] ' + $a.Name + '  ' + $a.MediaConnectionState + '  ' + $a.InterfaceDescription)
        foreach ($ip in (Get-NetFixIPv4 -Adapter $a)) {
            Add-Line ('      IPv4 ' + $ip.IPAddress + '/' + $ip.PrefixLength + '  Origin=' + $ip.PrefixOrigin) 'Detail'
        }
    }
    $gw = Get-NetFixDefaultGateway
    Add-Line ('  默认网关: ' + $(if ($gw.Count) { ($gw -join ', ') } else { '(无)' })) 'Detail'
    try {
        $dns = Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
            Where-Object { $_.ServerAddresses } |
            ForEach-Object { $_.InterfaceAlias + '=' + ($_.ServerAddresses -join ',') }
        Add-Line ('  DNS: ' + $(if ($dns) { ($dns -join ' | ') } else { '(无)' })) 'Detail'
    } catch { }

    Add-Line 'NET 类设备（重点看 Problem）' 'Step'
    $netDevs = Get-NetFixPnPNetDevices
    if ($netDevs.Count -eq 0) {
        Add-Line '  未读取到 NET 设备' 'Warn'
    } else {
        foreach ($d in $netDevs) {
            $flag = if ($d.Problem -eq 'CM_PROB_NEED_CLASS_CONFIG') { '  <<< Code 56' } elseif ($d.Status -ne 'OK') { '  <<< ' + $d.Problem } else { '' }
            $level = if ($d.Problem -eq 'CM_PROB_NEED_CLASS_CONFIG' -or $d.Status -eq 'Error') { 'Warn' } else { 'Info' }
            Add-Line ('  [' + $d.Status + '] ' + $d.FriendlyName + '  Problem=' + $d.Problem + $flag) $level
            Add-Line ('      ' + $d.InstanceId) 'Detail'
        }
    }

    Add-Line 'NET 类配置注册表' 'Step'
    $rows = Get-NetFixNetClassRows
    Add-Line ('  子键数量: ' + $rows.Count) 'Detail'
    foreach ($r in $rows) {
        $bad = (-not $r.HasDevID)
        $level = if ($bad) { 'Warn' } else { 'Detail' }
        Add-Line ('  ' + $r.SubKey + '  ' + $r.DriverDesc + '  DevID=' + $(if ($r.HasDevID) { $r.DevID } else { '(空)' })) $level
    }

    Add-Line '关键服务' 'Step'
    foreach ($name in @('Dhcp','Dnscache','NlaSvc','netprofm','WlanSvc','nsi','BFE','mpssvc','LanmanWorkstation','sshd')) {
        $s = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($s) {
            Add-Line ('  ' + $s.Name.PadRight(20) + $s.Status) $(if ($s.Status -eq 'Running' -or $name -eq 'sshd') { 'Info' } else { 'Warn' })
        } else {
            Add-Line ('  ' + $name.PadRight(20) + 'MISSING') 'Warn'
        }
    }

    Add-Line 'OpenSSH' 'Step'
    $ossh = Resolve-NetFixOpenSsh
    Add-Line ('  sshd.exe   : ' + $(if ($ossh.SshdFound) { $ossh.Sshd } else { '未找到' })) $(if ($ossh.SshdFound) { 'Ok' } else { 'Warn' })
    Add-Line ('  ssh.exe    : ' + $(if ($ossh.SshFound) { $ossh.Ssh } else { '未找到' })) $(if ($ossh.SshFound) { 'Ok' } else { 'Warn' })
    Add-Line ('  ssh-keygen : ' + $(if ($ossh.KeygenFound) { $ossh.Keygen } else { '未找到' })) $(if ($ossh.KeygenFound) { 'Ok' } else { 'Warn' })
    Add-Line ('  来源       : ' + $(if ($ossh.SystemComponent) { 'Windows 系统组件 (System32\OpenSSH)' } elseif ($ossh.SshdFound) { '独立安装' } else { '-' })) 'Detail'

    $port = [int](Get-NetFixSetting -Context $Context -Name 'sshdPort' -Default 2222)
    Add-Line 'SSH 监听与连通性' 'Step'
    $listen = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
    Add-Line ('  本地端口 ' + $port + ': ' + $(if ($listen) { '监听中' } else { '未监听' })) $(if ($listen) { 'Ok' } else { 'Warn' })
    $ready = Test-NetFixSshReady -Port $port
    Add-Line ('  SSH banner: ' + $(if ($ready.Ready) { $ready.Banner } else { '(无)' })) $(if ($ready.Ready) { 'Ok' } else { 'Warn' })

    Add-Line '互联网与 DNS' 'Step'
    $online = Test-NetFixInternet
    Add-Line ('  互联网: ' + $(if ($online) { '可用' } else { '不可用（可能需要蓝牙/USB 共享或隧道）' })) $(if ($online) { 'Ok' } else { 'Warn' })
    Add-Line ('  DNS   : ' + $(if (Test-NetFixDns) { '正常' } else { '失败' })) 'Info'

    Add-Line 'Wi-Fi 概况' 'Step'
    try {
        $wl = netsh wlan show interfaces 2>&1 | Out-String
        if ($wl -match 'SSID') {
            ($wl -split "`r?`n") | Where-Object { $_ -match '^\s*(SSID|状态|State|信号|Signal)' } | Select-Object -First 8 | ForEach-Object { Add-Line ('  ' + $_.Trim()) 'Detail' }
        } else {
            Add-Line '  未读取到 Wi-Fi 接口（可能没有无线网卡或驱动未就绪）' 'Detail'
        }
    } catch { }

    Add-Line '下一步建议' 'Step'
    $code56 = @(Get-NetFixCode56Devices)
    if ($code56.Count -gt 0) {
        Add-Line ('  发现 ' + $code56.Count + ' 个 Code 56 设备：先运行 netclass（分析/修复），必要时 reinstall-nic。') 'Warn'
    }
    if (-not $ossh.SshdFound) {
        Add-Line '  未找到 OpenSSH Server：运行 setup-ssh（支持离线 zip / Windows 可选功能）。' 'Warn'
    } elseif (-not $listen) {
        Add-Line '  OpenSSH 已安装但未监听：运行 ssh-service 或 ssh-task。' 'Warn'
    }
    if (-not $online) {
        Add-Line '  无互联网：优先用 bth-link（蓝牙 PAN）或 direct-server（同网段直连）。' 'Warn'
    } else {
        Add-Line '  有互联网：可用 tunnel 暴露 SSH，或直接在同一局域网连接。' 'Info'
    }
    Add-Line '  完整报告已保存；把整个运行目录拷走即可。' 'Info'

    $report = Save-NetFixReport -Context $Context -Name ('diagnose_' + $Context.Machine) -Lines $lines
    if ($report) { Write-NetFixLog -Context $Context -Level Ok -Message ('报告: ' + $report) }
}
