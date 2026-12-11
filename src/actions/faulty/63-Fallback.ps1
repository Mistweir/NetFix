function Invoke-NetFixFallback {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '兜底：重启网卡 + 重新枚举 + sshd'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'sshdPort' -Default 2222))
    $linkNet = [string](Get-NetFixSetting -Context $Context -Name 'LinkNet' -Default (Get-NetFixSetting -Context $Context -Name 'linkNet' -Default '192.168.137'))
    $octet = [int](Get-NetFixSetting -Context $Context -Name 'Octet' -Default (Get-NetFixSetting -Context $Context -Name 'linkOctet' -Default 2))
    $noIpChange = [bool](Get-NetFixSetting -Context $Context -Name 'NoIPChange' -Default $false)
    $forceStatic = [bool](Get-NetFixSetting -Context $Context -Name 'ForceStatic' -Default $false)

    Write-NetFixLog -Context $Context -Level Step -Message '全部网卡'
    foreach ($a in (Get-NetFixAdapters -IncludeHidden | Where-Object { $_.InterfaceDescription -notmatch 'Loopback|Kernel Debug' })) {
        Write-NetFixLog -Context $Context -Level Info -Message ('  [' + $a.Status + '] ' + $a.Name + '  ' + $a.MediaConnectionState + '  ' + $a.InterfaceDescription)
        foreach ($ip in (Get-NetFixIPv4 -Adapter $a)) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('      IPv4 ' + $ip.IPAddress + '/' + $ip.PrefixLength + '  Origin=' + $ip.PrefixOrigin)
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '重启有线网卡'
    $eth = @(Get-NetFixEthernetAdapters | Where-Object { $_.Status -notin @('Not Present','Unknown') })
    foreach ($a in $eth) {
        if ($Context.DryRun) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 重启 ' + $a.Name)
        } else {
            Write-NetFixLog -Context $Context -Level Info -Message ('  重启 ' + $a.Name)
            Restart-NetFixAdapter -Context $Context -Adapter $a -WaitSeconds 4 | Out-Null
            $after = Get-NetAdapter -Name $a.Name -ErrorAction SilentlyContinue
            if ($after) {
                Write-NetFixLog -Context $Context -Level $(if ($after.MediaConnectionState -eq 'Connected') { 'Ok' } else { 'Warn' }) -Message ('    Status=' + $after.Status + '  Media=' + $after.MediaConnectionState)
            }
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message 'PnP 重新扫描'
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] pnputil /scan-devices'
    } else {
        pnputil.exe /scan-devices 2>&1 | ForEach-Object { Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + $_) }
    }

    $live = @($eth | Where-Object { $_.MediaConnectionState -eq 'Connected' -or $_.Status -eq 'Up' }) | Select-Object -First 1
    if (-not $live) { $live = $eth | Select-Object -First 1 }
    if ($live -and -not $noIpChange) {
        $usable = Get-NetFixUsableIPv4 -Adapter $live
        if ($usable.Count -eq 0 -or $forceStatic) {
            $ip = $linkNet + '.' + $octet
            Write-NetFixLog -Context $Context -Level Info -Message ('设置静态 IP ' + $ip + '/24 @ ' + $live.Name)
            if ($Context.DryRun) {
                Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] Set-NetFixStaticIp'
            } else {
                try { Set-NetFixStaticIp -Context $Context -Adapter $live -IPAddress $ip -PrefixLength 24 -Force:$forceStatic | Out-Null }
                catch { Write-NetFixLog -Context $Context -Level Warn -Message ('设置失败: ' + $_.Exception.Message) }
            }
        } else {
            Write-NetFixLog -Context $Context -Level Ok -Message ('已有地址: ' + (($usable | ForEach-Object { $_.IPAddress }) -join ', '))
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '启动 sshd'
    $os = Resolve-NetFixOpenSsh
    if (-not $os.SshdFound) {
        Write-NetFixLog -Context $Context -Level Warn -Message '未找到 OpenSSH Server；运行 setup-ssh 安装后再回来。'
    } elseif ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 启动 sshd 服务'
    } else {
        $started = Start-NetFixSshd -Context $Context -Port $port
        if (-not $started) {
            Write-NetFixLog -Context $Context -Level Info -Message '服务启动失败；请运行 ssh-task（计划任务 + SYSTEM）。'
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '防火墙'
    $scopes = @(Get-NetFixLocalScopes)
    if ($scopes.Count -eq 0) { $scopes = @(Get-NetFixLinkScope -Context $Context) }
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 放行 TCP ' + $port + ' 和 ICMP (scope=' + ($scopes -join ',') + ')')
    } else {
        New-NetFixFirewallRule -Context $Context -Name 'NetFix-SSH' -Port $port -Scope $scopes | Out-Null
        New-NetFixFirewallRule -Context $Context -Name 'NetFix-ICMP' -Icmp -Scope $scopes | Out-Null
    }

    Write-NetFixLog -Context $Context -Level Step -Message '有问题的 NET 设备（硬件 ID）'
    foreach ($d in (Get-NetFixProblemNetDevices)) {
        Write-NetFixLog -Context $Context -Level Warn -Message ('  [' + $d.Status + '] ' + $d.FriendlyName + '  ' + $d.Problem)
        Write-NetFixLog -Context $Context -Level Detail -Message ('      ' + $d.InstanceId)
        if ($d.HardwareID) {
            foreach ($h in $d.HardwareID) { Write-NetFixLog -Context $Context -Level Detail -Message ('      HWID ' + $h) }
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '最终状态'
    $listen = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
    Write-NetFixLog -Context $Context -Level $(if ($listen) { 'Ok' } else { 'Warn' }) -Message ('SSH 端口 ' + $port + ' 监听: ' + [bool]$listen)
    $ready = Test-NetFixSshReady -Port $port
    Write-NetFixLog -Context $Context -Level $(if ($ready.Ready) { 'Ok' } else { 'Warn' }) -Message ('SSH banner: ' + $(if ($ready.Ready) { $ready.Banner } else { '(无)' }))
    Show-NetFixAddresses -Context $Context
}
