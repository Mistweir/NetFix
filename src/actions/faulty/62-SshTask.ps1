function Invoke-NetFixSshTask {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '计划任务运行 sshd (SYSTEM)'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $os = Resolve-NetFixOpenSsh
    if (-not $os.SshdFound) {
        Write-NetFixLog -Context $Context -Level Error -Message '找不到 sshd.exe。先运行 setup-ssh。'
        return
    }
    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'sshdPort' -Default 2222))
    $user = [string](Get-NetFixSetting -Context $Context -Name 'User' -Default (Get-NetFixSetting -Context $Context -Name 'remoteUser' -Default 'netfix'))
    $cfgPath = Get-NetFixSshdConfigPath
    if (-not (Test-Path -LiteralPath $cfgPath)) {
        Write-NetFixLog -Context $Context -Level Warn -Message 'sshd_config 不存在，先生成一份。'
        if (-not $Context.DryRun) { $cfgPath = Write-NetFixSshdConfig -Context $Context -Port $port -User $user }
    }

    Write-NetFixLog -Context $Context -Level Info -Message ('sshd: ' + $os.Sshd)
    Write-NetFixLog -Context $Context -Level Info -Message ('任务: NetFixSSH  ->  "' + $os.Sshd + '" -D -f "' + $cfgPath + '"')

    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 停止 sshd 服务、创建并启动计划任务 NetFixSSH'
        return
    }

    Write-NetFixLog -Context $Context -Level Step -Message '清理旧服务/进程/任务'
    try {
        $svc = Get-Service sshd -ErrorAction SilentlyContinue
        if ($svc) {
            Add-NetFixJournal -Context $Context -Type 'service' -Name 'sshd' -Data @{ name = 'sshd'; existed = $true; startType = [string]((Get-CimInstance Win32_Service -Filter "Name='sshd'").StartMode); status = [string]$svc.Status } -Note 'sshd service stopped for task mode'
            Stop-Service -Name sshd -Force -ErrorAction SilentlyContinue
        }
    } catch { }
    foreach ($p in (Get-Process sshd -ErrorAction SilentlyContinue)) {
        Write-NetFixLog -Context $Context -Level Detail -Message ('  终止 sshd PID=' + $p.Id)
        Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
    }
    & schtasks.exe /delete /tn 'NetFixSSH' /f 2>&1 | Out-Null
    Start-Sleep -Seconds 2

    $busy = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
    if ($busy) {
        Write-NetFixLog -Context $Context -Level Warn -Message ('端口 ' + $port + ' 仍被 PID=' + (($busy | ForEach-Object { $_.OwningProcess }) -join ',') + ' 占用，不自动结束。')
    }

    Write-NetFixLog -Context $Context -Level Step -Message '创建计划任务'
    $tr = '"' + $os.Sshd + '" -D -f "' + $cfgPath + '"'
    & schtasks.exe /create /tn 'NetFixSSH' /tr $tr /sc onstart /ru SYSTEM /rl HIGHEST /f 2>&1 | Out-Null
    if ($LASTEXITCODE -ne 0) {
        Write-NetFixLog -Context $Context -Level Info -Message 'schtasks 失败，改用 Register-ScheduledTask...'
        try {
            $act = New-ScheduledTaskAction -Execute $os.Sshd -Argument ('-D -f "' + $cfgPath + '"') -WorkingDirectory $os.InstallDir
            $trg = New-ScheduledTaskTrigger -AtStartup
            $prc = New-ScheduledTaskPrincipal -UserId 'NT AUTHORITY\SYSTEM' -LogonType ServiceAccount -RunLevel Highest
            $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 3 -RestartInterval ([TimeSpan]::FromMinutes(1))
            Register-ScheduledTask -TaskName 'NetFixSSH' -Action $act -Trigger $trg -Principal $prc -Settings $set -Force -ErrorAction Stop | Out-Null
        } catch {
            Write-NetFixLog -Context $Context -Level Error -Message ('计划任务创建失败: ' + $_.Exception.Message)
            return
        }
    }
    Add-NetFixJournal -Context $Context -Type 'scheduled-task' -Name 'NetFixSSH' -Data @{ name = 'NetFixSSH' } -Note 'sshd task created by NetFix'

    Write-NetFixLog -Context $Context -Level Step -Message '启动任务'
    & schtasks.exe /run /tn 'NetFixSSH' 2>&1 | Out-Null
    for ($i = 0; $i -lt 10; $i++) {
        Start-Sleep -Seconds 2
        if (Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue) { break }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '验证'
    $listen = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
    Write-NetFixLog -Context $Context -Level $(if ($listen) { 'Ok' } else { 'Warn' }) -Message ('端口 ' + $port + ' 监听: ' + [bool]$listen)
    foreach ($p in (Get-Process sshd -ErrorAction SilentlyContinue)) {
        $owner = '?'
        try {
            $ci = Get-CimInstance Win32_Process -Filter ("ProcessId=$($p.Id)") -ErrorAction SilentlyContinue
            if ($ci) { $o = $ci.GetOwner(); if ($o) { $owner = $o.Domain + '\' + $o.User } }
        } catch { }
        Write-NetFixLog -Context $Context -Level Info -Message ('  sshd PID=' + $p.Id + '  账户=' + $owner)
    }
    $ready = Test-NetFixSshReady -Port $port
    Write-NetFixLog -Context $Context -Level $(if ($ready.Ready) { 'Ok' } else { 'Warn' }) -Message ('SSH banner: ' + $(if ($ready.Ready) { $ready.Banner } else { '(无)' }))

    $key = Join-Path (Get-NetFixRoot) 'ssh\id_ed25519'
    if ((Test-Path -LiteralPath $key) -and $ready.Ready) {
        $login = Get-NetFixSshLoginTest -Context $Context -Port $port -User $user -KeyPath $key
        if ($null -ne $login) {
            Write-NetFixLog -Context $Context -Level $(if ($login.Ok) { 'Ok' } else { 'Warn' }) -Message ('本机公钥登录: ' + $(if ($login.Ok) { '成功' } else { $login.Output }))
        }
    }
    if (-not $listen) {
        $q = (& schtasks.exe /query /tn 'NetFixSSH' /fo LIST /v 2>&1 | Out-String)
        foreach ($line in (($q -split "`r?`n") | Where-Object { $_ -match '结果|Result|状态|Status|要运行的任务|Task To Run|作为用户|Run As User' })) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + $line.Trim())
        }
    }
}
