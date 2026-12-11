function Invoke-NetFixBthLink {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '蓝牙 PAN 通道'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'sshdPort' -Default 2222))

    Write-NetFixLog -Context $Context -Level Step -Message '蓝牙设备'
    $bt = @(Get-PnpDevice -Class Bluetooth -ErrorAction SilentlyContinue)
    if ($bt.Count -eq 0) {
        Write-NetFixLog -Context $Context -Level Warn -Message '没有蓝牙设备。'
    } else {
        foreach ($d in $bt) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('  [' + $d.Status + '] ' + $d.FriendlyName)
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '蓝牙 PAN 网络接口'
    $pan = @(Get-NetFixBluetoothAdapters)
    if ($pan.Count -eq 0) {
        Write-NetFixLog -Context $Context -Level Warn -Message '没有蓝牙 PAN 网络接口。'
        Write-NetFixLog -Context $Context -Level Info -Message '先完成配对并开启蓝牙网络共享：'
        Write-NetFixLog -Context $Context -Level Info -Message '  设置 -> 蓝牙和其他设备 -> 添加设备 -> 蓝牙'
        Write-NetFixLog -Context $Context -Level Info -Message '  配对后在手机端开启“蓝牙网络共享 / Bluetooth tethering”'
        Write-NetFixLog -Context $Context -Level Info -Message '  电脑端出现“蓝牙网络连接”并拿到 IP 后，重新运行本动作。'
        return
    }

    $usable = @()
    foreach ($a in $pan) {
        Write-NetFixLog -Context $Context -Level Info -Message ('  [' + $a.Status + '] ' + $a.Name + '  ' + $a.MediaConnectionState + '  ' + $a.InterfaceDescription)
        foreach ($ip in (Get-NetFixUsableIPv4 -Adapter $a)) {
            Write-NetFixLog -Context $Context -Level Ok -Message ('      IPv4 ' + $ip.IPAddress + '/' + $ip.PrefixLength)
            $usable += [pscustomobject]@{ Adapter = $a; IP = $ip }
        }
    }

    if ($usable.Count -eq 0) {
        Write-NetFixLog -Context $Context -Level Warn -Message '蓝牙接口还没有有效地址（不是 169.254.x.x）。'
        Write-NetFixLog -Context $Context -Level Info -Message '继续启动 sshd；等配对/共享完成拿到地址后，不用再跑脚本也能连。'
    }

    Write-NetFixLog -Context $Context -Level Step -Message '启动 sshd'
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 启动 sshd 服务'
    } else {
        $started = Start-NetFixSshd -Context $Context -Port $port
        if (-not $started) {
            Write-NetFixLog -Context $Context -Level Info -Message '服务启动失败；可运行 ssh-task（计划任务 + SYSTEM）。'
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '防火墙'
    $scope = ''
    if ($usable.Count -gt 0) {
        $scope = Get-NetFixCidrFromAddress -IPAddress $usable[0].IP.IPAddress -PrefixLength $usable[0].IP.PrefixLength
    }
    if ($scope) { Write-NetFixLog -Context $Context -Level Detail -Message ('只允许蓝牙网段: ' + $scope) }
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 放行 TCP ' + $port + ' 和 ICMP (scope=' + $scope + ')')
    } else {
        New-NetFixFirewallRule -Context $Context -Name 'NetFix-SSH' -Port $port -Scope $scope | Out-Null
        New-NetFixFirewallRule -Context $Context -Name 'NetFix-ICMP' -Icmp -Scope $scope | Out-Null
    }

    Show-NetFixAddresses -Context $Context
    $listen = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
    Write-NetFixLog -Context $Context -Level $(if ($listen) { 'Ok' } else { 'Warn' }) -Message ('SSH 端口 ' + $port + ' 监听: ' + [bool]$listen)
    if ($usable.Count -gt 0) {
        Write-NetFixLog -Context $Context -Level Info -Message ('协助机目标: ' + $usable[0].IP.IPAddress + '  端口 ' + $port)
        Write-NetFixLog -Context $Context -Level Info -Message ('协助机命令: netfix.ps1 -Action connect -Target ' + $usable[0].IP.IPAddress + ' -Port ' + $port)
    }
    Write-NetFixLog -Context $Context -Level Info -Message '如果还没建立远程账户，先运行 setup-ssh。'
}
