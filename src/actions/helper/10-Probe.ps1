function Invoke-NetFixProbe {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '协助机：链路探测'
    $target = [string](Get-NetFixSetting -Context $Context -Name 'Target' -Default '')
    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'sshdPort' -Default 2222))

    Write-NetFixLog -Context $Context -Level Step -Message '本机网卡与地址'
    foreach ($a in (Get-NetFixAdapters -IncludeHidden | Where-Object {
        $_.InterfaceDescription -notmatch $script:VirtualAdapterPattern -and
        $_.Name -notmatch 'VMnet|vEthernet|WAN Miniport|Loopback|Teredo|IP-HTTPS|6to4|isatap'
    })) {
        Write-NetFixLog -Context $Context -Level Info -Message ('  [' + $a.Status + '] ' + $a.Name + '  ' + $a.MediaConnectionState + '  ' + $a.InterfaceDescription)
        foreach ($ip in (Get-NetFixIPv4 -Adapter $a)) {
            $cidr = Get-NetFixCidrFromAddress -IPAddress $ip.IPAddress -PrefixLength $ip.PrefixLength
            Write-NetFixLog -Context $Context -Level Detail -Message ('      ' + $ip.IPAddress + '/' + $ip.PrefixLength + '  网段=' + $cidr)
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '蓝牙 PAN'
    $pan = @(Get-NetFixBluetoothAdapters)
    if ($pan.Count -eq 0) {
        Write-NetFixLog -Context $Context -Level Warn -Message '  本机没有蓝牙 PAN 接口。'
        Write-NetFixLog -Context $Context -Level Info -Message '  如果走蓝牙通道：让这台电脑也通过同一部手机/故障机的蓝牙网络共享拿到地址。'
    } else {
        foreach ($a in $pan) {
            Write-NetFixLog -Context $Context -Level Info -Message ('  ' + $a.Name + '  ' + $a.MediaConnectionState)
            foreach ($ip in (Get-NetFixIPv4 -Adapter $a)) {
                Write-NetFixLog -Context $Context -Level Detail -Message ('      ' + $ip.IPAddress + '/' + $ip.PrefixLength)
            }
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '互联网 / DNS'
    $online = Test-NetFixInternet
    Write-NetFixLog -Context $Context -Level $(if ($online) { 'Ok' } else { 'Warn' }) -Message ('  TCP 互联网: ' + $online)
    Write-NetFixLog -Context $Context -Level $(if (Test-NetFixDns) { 'Ok' } else { 'Warn' }) -Message ('  DNS: ' + (Test-NetFixDns))

    Write-NetFixLog -Context $Context -Level Step -Message 'OpenSSH 客户端'
    $os = Resolve-NetFixOpenSsh
    Write-NetFixLog -Context $Context -Level $(if ($os.SshFound) { 'Ok' } else { 'Warn' }) -Message ('  ssh.exe: ' + $(if ($os.SshFound) { $os.Ssh } else { '未找到' }))
    if (-not $os.SshFound) {
        Write-NetFixLog -Context $Context -Level Info -Message '  安装客户端（管理员）: Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0'
    }
    $key = Join-Path (Get-NetFixRoot) 'ssh\id_ed25519'
    Write-NetFixLog -Context $Context -Level $(if (Test-Path -LiteralPath $key) { 'Ok' } else { 'Warn' }) -Message ('  私钥: ' + $key + '  存在=' + (Test-Path -LiteralPath $key))

    if ($target) {
        Write-NetFixLog -Context $Context -Level Step -Message ('目标 ' + $target)
        $tcp = Test-NetFixTcp -HostName $target -Port $port -TimeoutMs 3000
        Write-NetFixLog -Context $Context -Level $(if ($tcp.Ok) { 'Ok' } else { 'Warn' }) -Message ('  TCP ' + $port + ': ' + $(if ($tcp.Ok) { '通 (' + $tcp.ElapsedMs + 'ms)' } else { $tcp.Error }))
        $banner = Get-NetFixTcpBanner -HostName $target -Port $port -TimeoutMs 3000
        Write-NetFixLog -Context $Context -Level $(if ($banner) { 'Ok' } else { 'Warn' }) -Message ('  banner: ' + $(if ($banner) { $banner } else { '(无)' }))
        if ($tcp.Ok) {
            Write-NetFixLog -Context $Context -Level Info -Message ('  下一步: netfix.ps1 -Action connect -Target ' + $target + ' -Port ' + $port)
        }
    } else {
        Write-NetFixLog -Context $Context -Level Info -Message '未指定 -Target；拿到故障机地址后运行 connect。'
    }
}
