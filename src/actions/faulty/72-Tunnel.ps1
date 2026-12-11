function Invoke-NetFixTunnel {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '反向隧道 (serveo / localhost.run)'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'sshdPort' -Default 2222))
    $relayOverride = [string](Get-NetFixSetting -Context $Context -Name 'Relay' -Default '')

    $os = Resolve-NetFixOpenSsh
    if (-not $os.SshFound) {
        Write-NetFixLog -Context $Context -Level Error -Message '找不到 ssh.exe，无法建立隧道。'
        Write-NetFixLog -Context $Context -Level Info -Message '先运行 setup-ssh（会自动补装 OpenSSH Client），或手动启用 OpenSSH 客户端可选功能。'
        return
    }

    Write-NetFixLog -Context $Context -Level Step -Message '检查 sshd'
    $listen = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
    if (-not $listen) {
        if ($Context.DryRun) {
            Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 启动 sshd'
        } else {
            Start-NetFixSshd -Context $Context -Port $port | Out-Null
            $listen = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
        }
    }
    if (-not $listen) {
        Write-NetFixLog -Context $Context -Level Error -Message ('本地 ' + $port + ' 未监听；先运行 setup-ssh / ssh-service。')
        return
    }
    Write-NetFixLog -Context $Context -Level Ok -Message ('本地 sshd 已在 ' + $port + ' 监听')

    Write-NetFixLog -Context $Context -Level Step -Message '互联网'
    if (-not (Test-NetFixInternet)) {
        Write-NetFixLog -Context $Context -Level Error -Message 'TCP 443/53 均不可达，隧道无法建立。'
        return
    }
    Write-NetFixLog -Context $Context -Level Ok -Message '互联网可用'

    # Only stop our own previous tunnel, never unrelated ssh sessions.
    $pidFile = Join-Path $Context.OutputRoot 'tunnel.pid'
    if (Test-Path -LiteralPath $pidFile) {
        $oldPid = 0
        try { $oldPid = [int](Get-Content -LiteralPath $pidFile -Raw) } catch { }
        if ($oldPid -gt 0) {
            $p = Get-Process -Id $oldPid -ErrorAction SilentlyContinue
            if ($p -and $p.ProcessName -eq 'ssh') {
                Write-NetFixLog -Context $Context -Level Info -Message ('结束上次的隧道 PID=' + $oldPid)
                if (-not $Context.DryRun) { Stop-Process -Id $oldPid -Force -ErrorAction SilentlyContinue }
            }
        }
        Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
    }

    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 启动 ssh -R 隧道'
        return
    }

    $relays = @()
    if ($relayOverride) {
        $relays += $relayOverride
    } else {
        $cfgRelays = @()
        if ($Context.Config -and $Context.Config.relays) { $cfgRelays = @($Context.Config.relays) }
        if ($cfgRelays.Count -eq 0) { $cfgRelays = @('serveo.net','localhost.run') }
        $relays = $cfgRelays
    }

    $proc = $null
    $publicHost = ''
    $publicPort = ''
    $usedRelay = ''

    foreach ($relay in $relays) {
        $hostName = [string]$relay
        $relayPort = 22
        $remoteSpec = '0:127.0.0.1:' + $port
        if ($hostName -match '^([^:]+):(\d+)$') { $hostName = $matches[1]; $relayPort = [int]$matches[2] }
        if ($hostName -match 'localhost\.run') { $remoteSpec = '80:127.0.0.1:' + $port }

        Write-NetFixLog -Context $Context -Level Step -Message ('尝试中转 ' + $relay)
        $logOut = Join-Path $Context.RunDir ('tunnel_' + ($hostName -replace '[^A-Za-z0-9]','_') + '_out.txt')
        $logErr = Join-Path $Context.RunDir ('tunnel_' + ($hostName -replace '[^A-Za-z0-9]','_') + '_err.txt')
        Remove-Item -LiteralPath $logOut, $logErr -Force -ErrorAction SilentlyContinue

        $sshArgs = @(
            '-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=NUL',
            '-o','ServerAliveInterval=30','-o','ServerAliveCountMax=3',
            '-o','ConnectTimeout=20','-o','ExitOnForwardFailure=yes',
            '-p', [string]$relayPort,
            '-R', $remoteSpec,
            $hostName
        )
        Write-NetFixLog -Context $Context -Level Detail -Message ('  > ' + $os.Ssh + ' ' + ($sshArgs -join ' '))
        try {
            $p = Start-Process -FilePath $os.Ssh -ArgumentList $sshArgs `
                 -RedirectStandardOutput $logOut -RedirectStandardError $logErr `
                 -PassThru -WindowStyle Hidden -ErrorAction Stop
        } catch {
            Write-NetFixLog -Context $Context -Level Warn -Message ('  启动失败: ' + $_.Exception.Message)
            continue
        }

        $found = $false
        for ($i = 0; $i -lt 12; $i++) {
            Start-Sleep -Seconds 2
            if ($p.HasExited) { break }
            $all = ''
            try { $all += (Get-Content -LiteralPath $logOut -Raw -ErrorAction SilentlyContinue) } catch { }
            try { $all += "`n" + (Get-Content -LiteralPath $logErr -Raw -ErrorAction SilentlyContinue) } catch { }
            if ($all -match 'Allocated port\s+(\d+)') { $publicPort = $matches[1]; $found = $true }
            if ($all -match 'tcp://([A-Za-z0-9\.\-]+):(\d+)') { $publicHost = $matches[1]; $publicPort = $matches[2]; $found = $true }
            if ($all -match '(?:from|listening at)\s+([A-Za-z0-9\.\-]+):(\d+)') { $publicHost = $matches[1]; if (-not $publicPort) { $publicPort = $matches[2] }; $found = $true }
            if ($found) { break }
        }

        if ($found -and -not $p.HasExited) {
            $proc = $p
            $usedRelay = $relay
            if (-not $publicHost) {
                if ($relay -match 'serveo') { $publicHost = 'serveousercontent.com' }
                elseif ($relay -match 'localhost\.run') { $publicHost = 'localhost.run' }
            }
            break
        }

        Write-NetFixLog -Context $Context -Level Warn -Message '  失败，输出:'
        try {
            foreach ($line in ((Get-Content -LiteralPath $logOut, $logErr -ErrorAction SilentlyContinue | Select-Object -First 20))) {
                Write-NetFixLog -Context $Context -Level Detail -Message ('    ' + $line)
            }
        } catch { }
        if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
        Start-Sleep -Seconds 2
    }

    if (-not $proc) {
        Write-NetFixLog -Context $Context -Level Error -Message '所有中转都失败了。'
        Write-NetFixLog -Context $Context -Level Info -Message '可换用 bth-link 或 direct-server（同网段直连）。'
        return
    }

    try { [System.IO.File]::WriteAllText($pidFile, [string]$proc.Id) } catch { }

    Write-NetFixLog -Context $Context -Level Step -Message ('隧道已建立 (' + $usedRelay + ')')
    Write-NetFixLog -Context $Context -Level Ok -Message ('  公网主机: ' + $publicHost)
    Write-NetFixLog -Context $Context -Level Ok -Message ('  公网端口: ' + $publicPort)
    Write-NetFixLog -Context $Context -Level Info -Message ('  协助机: ssh -p ' + $publicPort + ' -i <私钥> ' + (Get-NetFixSetting -Context $Context -Name 'User' -Default $Context.Config.remoteUser) + '@' + $publicHost)
    Write-NetFixLog -Context $Context -Level Warn -Message '这是第三方中转，流量经过对方服务器；只用于临时救援。'

    try {
        if (Test-NetFixInteractive) {
            Write-Host ''
            Read-Host '按回车关闭隧道' | Out-Null
        } elseif (-not $proc.HasExited) {
            Wait-Process -Id $proc.Id
        }
    } finally {
        if ($proc -and -not $proc.HasExited) { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue }
        Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
        Write-NetFixLog -Context $Context -Level Info -Message '隧道已关闭。'
    }
}
