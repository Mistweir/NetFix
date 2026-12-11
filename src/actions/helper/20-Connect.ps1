function Invoke-NetFixConnect {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '协助机：连接故障机'
    $target = [string](Get-NetFixSetting -Context $Context -Name 'Target' -Default '')
    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'sshdPort' -Default 2222))
    $user = [string](Get-NetFixSetting -Context $Context -Name 'User' -Default (Get-NetFixSetting -Context $Context -Name 'remoteUser' -Default 'netfix'))
    $keyPath = [string](Get-NetFixSetting -Context $Context -Name 'KeyPath' -Default '')
    $command = Get-NetFixSetting -Context $Context -Name 'Command' -Default $null

    if (-not $target) {
        $candidates = @(Get-NetFixPrimaryIPv4 | Where-Object { $_.IP -notlike '169.254.*' })
        if ($candidates.Count -gt 0) {
            Write-NetFixLog -Context $Context -Level Info -Message '本机所在网段:'
            foreach ($c in $candidates) {
                Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + $c.IP + '/' + $c.Prefix + '  ' + $c.Adapter)
            }
        }
        if (Test-NetFixInteractive) {
            $target = Read-Host '请输入故障机 IP（例如 10.95.218.143）'
        }
        if (-not $target) {
            Write-NetFixLog -Context $Context -Level Error -Message '缺少 -Target。'
            return
        }
    }

    $os = Resolve-NetFixOpenSsh
    if (-not $os.SshFound) {
        Write-NetFixLog -Context $Context -Level Error -Message '找不到 ssh.exe。请先安装 OpenSSH 客户端：'
        Write-NetFixLog -Context $Context -Level Info -Message '  Add-WindowsCapability -Online -Name OpenSSH.Client~~~~0.0.1.0'
        return
    }

    if (-not $keyPath) {
        $candidates = @(
            (Join-Path (Get-NetFixRoot) 'ssh\id_ed25519'),
            (Join-Path (Split-Path -Parent (Get-NetFixRoot)) 'ssh\id_ed25519'),
            (Join-Path $env:USERPROFILE '.ssh\id_ed25519')
        )
        foreach ($k in $candidates) {
            if (Test-Path -LiteralPath $k) { $keyPath = $k; break }
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message ('目标 ' + $target + ':' + $port)
    $tcp = Test-NetFixTcp -HostName $target -Port $port -TimeoutMs 4000
    if (-not $tcp.Ok) {
        Write-NetFixLog -Context $Context -Level Error -Message ('TCP 不通: ' + $tcp.Error)
        Write-NetFixLog -Context $Context -Level Info -Message '检查：同一网段/蓝牙共享、故障机 sshd 是否监听、防火墙。'
        return
    }
    Write-NetFixLog -Context $Context -Level Ok -Message ('TCP 通 (' + $tcp.ElapsedMs + ' ms)')
    $banner = Get-NetFixTcpBanner -HostName $target -Port $port -TimeoutMs 4000
    Write-NetFixLog -Context $Context -Level $(if ($banner -match '^SSH-') { 'Ok' } else { 'Warn' }) -Message ('banner: ' + $(if ($banner) { $banner } else { '(无)' }))

    $sshArgs = @(
        '-p', [string]$port,
        '-o', 'StrictHostKeyChecking=no',
        '-o', 'UserKnownHostsFile=NUL',
        '-o', 'ConnectTimeout=8',
        '-o', 'ServerAliveInterval=15'
    )

    if ($keyPath -and (Test-Path -LiteralPath $keyPath)) {
        try {
            & icacls.exe $keyPath /inheritance:r /grant ($env:USERNAME + ':F') /grant 'SYSTEM:F' /grant 'Administrators:F' 2>&1 | Out-Null
        } catch { }
        $sshArgs += @('-i', $keyPath, '-o', 'BatchMode=yes', '-o', 'IdentitiesOnly=yes')
        Write-NetFixLog -Context $Context -Level Info -Message ('使用私钥: ' + $keyPath)
    } else {
        Write-NetFixLog -Context $Context -Level Warn -Message '没有找到私钥，将使用密码登录。'
        Write-NetFixLog -Context $Context -Level Info -Message '  如果 setup-ssh 时显示了密码，请输入它；或把故障机的 ssh\id_ed25519 拷到本机。'
        $sshArgs += @('-o', 'PreferredAuthentications=password', '-o', 'PubkeyAuthentication=no')
    }

    $sshArgs += @(($user + '@' + $target), 'echo NETFIX_OK')

    Write-NetFixLog -Context $Context -Level Step -Message 'SSH 登录测试'
    Write-NetFixLog -Context $Context -Level Detail -Message ('  > ssh ' + ($sshArgs -join ' '))
    try {
        $out = (& $os.Ssh @sshArgs 2>&1 | Out-String).Trim()
        Write-NetFixLog -Context $Context -Level Detail -Message $out
    } catch {
        Write-NetFixLog -Context $Context -Level Error -Message ('ssh 执行失败: ' + $_.Exception.Message)
        return
    }

    if ($out -match 'NETFIX_OK') {
        Write-NetFixLog -Context $Context -Level Ok -Message '>>> SSH 登录成功'
        Write-NetFixLog -Context $Context -Level Info -Message ('交互式登录: ssh -p ' + $port + $(if ($keyPath) { ' -i "' + $keyPath + '"' } else { '' }) + ' ' + $user + '@' + $target)
        if ($command) {
            $cmdText = if ($command -is [Array]) { ($command -join '; ') } else { [string]$command }
            Write-NetFixLog -Context $Context -Level Step -Message ('远程执行: ' + $cmdText)
            $base = @($sshArgs)
            $base[$base.Count - 1] = $cmdText
            $r = (& $os.Ssh @base 2>&1 | Out-String).Trim()
            Write-NetFixLog -Context $Context -Level Info -Message $r
        }
    } else {
        Write-NetFixLog -Context $Context -Level Warn -Message '登录未成功。'
        if ($out -match 'Permission denied') {
            Write-NetFixLog -Context $Context -Level Info -Message '公钥/密码未被接受：确认 setup-ssh 已写入公钥，或密码正确。'
        } elseif ($out -match 'timed out|Connection refused|No route') {
            Write-NetFixLog -Context $Context -Level Info -Message '网络路径不通：确认本机与故障机在同一网段。'
        }
    }
}
