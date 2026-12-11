function Invoke-NetFixFixSshService {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '修复 sshd Windows 服务'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $os = Resolve-NetFixOpenSsh
    if (-not $os.SshdFound) {
        Write-NetFixLog -Context $Context -Level Error -Message '找不到 sshd.exe。先运行 setup-ssh（会自动查找 System32\OpenSSH 或离线 zip）。'
        return
    }
    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'sshdPort' -Default 2222))
    $user = [string](Get-NetFixSetting -Context $Context -Name 'User' -Default (Get-NetFixSetting -Context $Context -Name 'remoteUser' -Default 'netfix'))
    $cfgPath = Get-NetFixSshdConfigPath

    Write-NetFixLog -Context $Context -Level Info -Message ('sshd: ' + $os.Sshd)
    if (-not (Test-Path -LiteralPath $cfgPath)) {
        Write-NetFixLog -Context $Context -Level Warn -Message 'sshd_config 不存在，先生成一份。'
        if ($Context.DryRun) {
            Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 生成 sshd_config'
        } else {
            $cfgPath = Write-NetFixSshdConfig -Context $Context -Port $port -User $user
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '清理用户会话中的 sshd（不动 SYSTEM 服务进程）'
    foreach ($p in (Get-Process sshd -ErrorAction SilentlyContinue)) {
        $owner = ''
        try {
            $ci = Get-CimInstance Win32_Process -Filter ("ProcessId=$($p.Id)") -ErrorAction SilentlyContinue
            if ($ci) { $o = $ci.GetOwner(); if ($o) { $owner = $o.Domain + '\' + $o.User } }
        } catch { }
        if ($owner -match '(?i)SYSTEM') {
            Write-NetFixLog -Context $Context -Level Detail -Message ('  跳过服务进程 PID=' + $p.Id + ' (' + $owner + ')')
            continue
        }
        Write-NetFixLog -Context $Context -Level Info -Message ('  终止用户会话 sshd PID=' + $p.Id + ' 账户=' + $owner)
        if (-not $Context.DryRun) { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '注册/修正 sshd 服务'
    $svc = Get-Service -Name sshd -ErrorAction SilentlyContinue
    if (-not $svc) {
        if ($Context.DryRun) {
            Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 注册 sshd 服务'
        } else {
            $installer = Join-Path $os.InstallDir 'install-sshd.ps1'
            if (Test-Path -LiteralPath $installer) {
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installer 2>&1 | Out-Null
            } else {
                & sc.exe create sshd binPath= ('"' + $os.Sshd + '"') start= auto DisplayName= 'OpenSSH SSH Server' 2>&1 | Out-Null
                & sc.exe description sshd 'OpenSSH SSH Server' 2>&1 | Out-Null
            }
            $svc = Get-Service -Name sshd -ErrorAction SilentlyContinue
            Add-NetFixJournal -Context $Context -Type 'service' -Name 'sshd' -Data @{ name = 'sshd'; existed = $false; startType = 'Auto'; status = 'Stopped' } -Note 'sshd service registered by NetFix'
        }
    }
    if (-not $svc -and -not $Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Error -Message '服务注册失败。'
        return
    }

    if (-not $Context.DryRun) {
        $wsvc = Get-CimInstance Win32_Service -Filter "Name='sshd'" -ErrorAction SilentlyContinue
        $bp = ''
        if ($wsvc -and $wsvc.PathName) { $bp = [string]$wsvc.PathName }
        Write-NetFixLog -Context $Context -Level Detail -Message ('当前 binPath: ' + $bp)
        if ($bp -and ($bp -notmatch [regex]::Escape($os.Sshd))) {
            Write-NetFixLog -Context $Context -Level Info -Message ('修正 binPath -> ' + $os.Sshd)
            & sc.exe config sshd binPath= ('"' + $os.Sshd + '"') 2>&1 | Out-Null
        }

        $privs = @('SeAssignPrimaryTokenPrivilege','SeTcbPrivilege','SeBackupPrivilege','SeRestorePrivilege','SeImpersonatePrivilege')
        Write-NetFixLog -Context $Context -Level Info -Message '授予 sshd 认证所需特权...'
        $privOut = & sc.exe privs sshd $privs 2>&1 | Out-String
        Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + ($privOut.Trim() -replace "`r?`n", ' | '))
        $qpriv = (& sc.exe qprivs sshd 2>&1 | Out-String).Trim()
        Write-NetFixLog -Context $Context -Level Detail -Message (($qpriv -split "`r?`n") -join ' | ')

        try {
            $oldStart = (Get-CimInstance Win32_Service -Filter "Name='sshd'" -ErrorAction SilentlyContinue).StartMode
            Add-NetFixJournal -Context $Context -Type 'service' -Name 'sshd' -Data @{ name = 'sshd'; existed = $true; startType = [string]$oldStart; status = [string]((Get-Service sshd).Status) } -Note 'sshd service state before start'
            Set-Service -Name sshd -StartupType Automatic -ErrorAction SilentlyContinue
        } catch { }

        Write-NetFixLog -Context $Context -Level Step -Message '启动服务'
        try {
            Stop-Service -Name sshd -Force -ErrorAction SilentlyContinue
            Start-Sleep -Seconds 1
            Start-Service -Name sshd -ErrorAction Stop
            Start-Sleep -Seconds 3
            Write-NetFixLog -Context $Context -Level Ok -Message ('服务状态: ' + (Get-Service sshd).Status)
        } catch {
            Write-NetFixLog -Context $Context -Level Error -Message ('Start-Service 失败: ' + $_.Exception.Message)
            $scOut = (& sc.exe start sshd 2>&1 | Out-String).Trim()
            Write-NetFixLog -Context $Context -Level Detail -Message ('sc start: ' + ($scOut -replace "`r?`n", ' | '))
            try {
                Get-WinEvent -LogName Application -MaxEvents 100 -ErrorAction Stop |
                    Where-Object { $_.ProviderName -match 'sshd|OpenSSH' -or $_.Message -match 'sshd' } |
                    Select-Object -First 4 |
                    ForEach-Object {
                        $m = ($_.Message -replace "`r?`n", ' ')
                        Write-NetFixLog -Context $Context -Level Detail -Message ('  事件 ' + $_.Id + ' ' + $_.TimeCreated + ': ' + $m.Substring(0, [Math]::Min(300, $m.Length)))
                    }
            } catch { }

            Write-NetFixLog -Context $Context -Level Info -Message '前台试跑 sshd -d 8 秒，捕获真实错误...'
            $job = Start-Job -ScriptBlock { param($e,$c) & $e -d -f $c 2>&1 } -ArgumentList $os.Sshd, $cfgPath
            Start-Sleep -Seconds 8
            $jo = Receive-Job $job -ErrorAction SilentlyContinue | Out-String
            Stop-Job $job -ErrorAction SilentlyContinue
            Remove-Job $job -Force -ErrorAction SilentlyContinue
            if ($jo.Trim()) {
                foreach ($l in (($jo.Trim() -split "`r?`n") | Select-Object -First 20)) {
                    Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + $l)
                }
            } else {
                Write-NetFixLog -Context $Context -Level Warn -Message '  -d 模式无输出（可能被杀软拦截）。'
            }
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '验证'
    $listen = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
    Write-NetFixLog -Context $Context -Level $(if ($listen) { 'Ok' } else { 'Warn' }) -Message ('端口 ' + $port + ' 监听: ' + [bool]$listen)
    $ready = Test-NetFixSshReady -Port $port
    Write-NetFixLog -Context $Context -Level $(if ($ready.Ready) { 'Ok' } else { 'Warn' }) -Message ('SSH banner: ' + $(if ($ready.Ready) { $ready.Banner } else { '(无)' }))

    $key = Join-Path (Get-NetFixRoot) 'ssh\id_ed25519'
    if ((Test-Path -LiteralPath $key) -and $ready.Ready) {
        $login = Get-NetFixSshLoginTest -Context $Context -Port $port -User $user -KeyPath $key
        if ($null -ne $login) {
            Write-NetFixLog -Context $Context -Level $(if ($login.Ok) { 'Ok' } else { 'Warn' }) -Message ('本机公钥登录: ' + $(if ($login.Ok) { '成功' } else { $login.Output }))
        }
    }

    $svcNow = Get-Service sshd -ErrorAction SilentlyContinue
    if ($svcNow) {
        Write-NetFixLog -Context $Context -Level Info -Message ('服务: ' + $svcNow.Status + '  启动类型: ' + (Get-CimInstance Win32_Service -Filter "Name='sshd'").StartMode)
    }
}
