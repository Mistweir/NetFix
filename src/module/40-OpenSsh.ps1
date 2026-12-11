# OpenSSH discovery/install/config. The old toolkit only looked in
# %ProgramFiles%\OpenSSH; Windows 11 usually has it in System32\OpenSSH.
function Resolve-NetFixOpenSsh {
    $sshdCandidates = New-Object System.Collections.Generic.List[string]
    if ($env:ProgramFiles) { $sshdCandidates.Add((Join-Path $env:ProgramFiles 'OpenSSH\sshd.exe')) }
    if (${env:ProgramFiles(x86)}) { $sshdCandidates.Add((Join-Path ${env:ProgramFiles(x86)} 'OpenSSH\sshd.exe')) }
    $sshdCandidates.Add((Join-Path $env:SystemRoot 'System32\OpenSSH\sshd.exe'))

    try {
        $c = Get-Command sshd.exe -ErrorAction SilentlyContinue
        if ($c -and $c.Source) { $sshdCandidates.Add($c.Source) }
    } catch { }

    try {
        $svc = Get-CimInstance Win32_Service -Filter "Name='sshd'" -ErrorAction SilentlyContinue
        if ($svc -and $svc.PathName) {
            $path = $svc.PathName.Trim()
            if ($path.StartsWith('"')) {
                $end = $path.IndexOf('"', 1)
                if ($end -gt 1) { $path = $path.Substring(1, $end - 1) }
            } else {
                $idx = $path.IndexOf(' ')
                if ($idx -gt 0 -and $path -match '\.exe') { $path = $path.Substring(0, $path.ToLower().IndexOf('.exe') + 4) }
            }
            if ($path) { $sshdCandidates.Add($path) }
        }
    } catch { }

    $sshd = $null
    foreach ($c in $sshdCandidates) {
        if ($c -and (Test-Path -LiteralPath $c)) { $sshd = $c; break }
    }

    $ssh = $null
    $keygen = $null
    if ($sshd) {
        $dir = Split-Path -Parent $sshd
        $a = Join-Path $dir 'ssh.exe'
        $b = Join-Path $dir 'ssh-keygen.exe'
        if (Test-Path -LiteralPath $a) { $ssh = $a }
        if (Test-Path -LiteralPath $b) { $keygen = $b }
    }
    if (-not $ssh) {
        $c = Get-Command ssh.exe -ErrorAction SilentlyContinue
        if ($c -and $c.Source) { $ssh = $c.Source }
        elseif (Test-Path (Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe')) { $ssh = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh.exe' }
    }
    if (-not $keygen) {
        $c = Get-Command ssh-keygen.exe -ErrorAction SilentlyContinue
        if ($c -and $c.Source) { $keygen = $c.Source }
        elseif (Test-Path (Join-Path $env:SystemRoot 'System32\OpenSSH\ssh-keygen.exe')) { $keygen = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh-keygen.exe' }
    }

    $installDir = ''
    if ($sshd) { $installDir = Split-Path -Parent $sshd }
    elseif (Test-Path (Join-Path $env:SystemRoot 'System32\OpenSSH')) { $installDir = Join-Path $env:SystemRoot 'System32\OpenSSH' }

    return [pscustomobject]@{
        Sshd            = $sshd
        Ssh             = $ssh
        Keygen          = $keygen
        InstallDir      = $installDir
        SshdFound       = [bool]$sshd
        SshFound        = [bool]$ssh
        KeygenFound     = [bool]$keygen
        SystemComponent = [bool]($sshd -and ($sshd -like '*\System32\OpenSSH\*'))
    }
}

function Get-NetFixSshdConfigPath {
    return (Join-Path $env:ProgramData 'ssh\sshd_config')
}

# Resolve the real profile folder from ProfileList instead of assuming C:\Users\<name>.
function Get-NetFixUserProfilePath {
    param([string]$User)
    $fallback = Join-Path 'C:\Users' $User
    try {
        $account = New-Object System.Security.Principal.NTAccount -ArgumentList $User
        $sid = $account.Translate([System.Security.Principal.SecurityIdentifier]).Value
        $key = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList\' + $sid
        $p = (Get-ItemProperty -Path $key -Name 'ProfileImagePath' -ErrorAction Stop).ProfileImagePath
        if ($p) {
            $p = [Environment]::ExpandEnvironmentVariables([string]$p)
            return $p
        }
    } catch { }
    return $fallback
}

function Install-NetFixOpenSshClient {
    param($Context)
    $os = Resolve-NetFixOpenSsh
    if ($os.SshFound) { return $os }
    try {
        $cap = Get-WindowsCapability -Online -Name 'OpenSSH.Client*' -ErrorAction Stop | Select-Object -First 1
        if ($cap -and $cap.State -ne 'Installed') {
            Add-WindowsCapability -Online -Name $cap.Name -ErrorAction Stop | Out-Null
            Add-NetFixJournal -Context $Context -Type 'capability' -Name $cap.Name -Data @{ name = $cap.Name } -Note 'OpenSSH client capability installed by NetFix'
            Write-NetFixLog -Context $Context -Level Ok -Message ('已安装 OpenSSH 客户端: ' + $cap.Name)
        }
    } catch {
        Write-NetFixLog -Context $Context -Level Detail -Message ('OpenSSH 客户端不可用: ' + $_.Exception.Message)
    }
    return (Resolve-NetFixOpenSsh)
}

function Install-NetFixOpenSshServer {
    param($Context, $Config)

    $os = Resolve-NetFixOpenSsh
    if ($os.SshdFound) { return (Install-NetFixOpenSshClient -Context $Context) }

    # 1) Offline zip next to the toolkit.
    $zipCandidates = @()
    $configured = $null
    if ($Config -and $Config.vendorOpenSshZip) { $configured = [string]$Config.vendorOpenSshZip }
    if ($configured) {
        if ([System.IO.Path]::IsPathRooted($configured)) { $zipCandidates += $configured }
        else { $zipCandidates += (Join-Path (Get-NetFixRoot) $configured) }
    }
    $zipCandidates += (Join-Path (Get-NetFixRoot) 'vendor\OpenSSH-Win64.zip')
    $zipCandidates += (Join-Path (Get-NetFixRoot) 'bin\OpenSSH-Win64.zip')

    foreach ($zip in $zipCandidates) {
        if (-not (Test-Path -LiteralPath $zip)) { continue }
        Write-NetFixLog -Context $Context -Level Step -Message ('离线安装 OpenSSH: ' + $zip)
        $tmp = Join-Path $env:TEMP ('NetFix_OpenSSH_' + (Get-NetFixTimestamp))
        try {
            Expand-Archive -Path $zip -DestinationPath $tmp -Force -ErrorAction Stop
            $src = Join-Path $tmp 'OpenSSH-Win64'
            if (-not (Test-Path -LiteralPath $src)) { $src = $tmp }
            $dest = Join-Path $env:ProgramFiles 'OpenSSH'
            if (-not (Test-Path -LiteralPath $dest)) { New-Item -ItemType Directory -Path $dest -Force | Out-Null }
            Copy-Item -Path (Join-Path $src '*') -Destination $dest -Recurse -Force -ErrorAction Stop
            $installer = Join-Path $dest 'install-sshd.ps1'
            if (Test-Path -LiteralPath $installer) {
                & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installer 2>&1 | Out-Null
            }
            Add-NetFixJournal -Context $Context -Type 'openssh-install' -Name $dest -Data @{ source = $zip; dir = $dest } -Note 'OpenSSH installed from offline zip'
            $os = Resolve-NetFixOpenSsh
            if ($os.SshdFound) {
                Write-NetFixLog -Context $Context -Level Ok -Message ('OpenSSH 已安装: ' + $os.Sshd)
                return (Install-NetFixOpenSshClient -Context $Context)
            }
        } catch {
            Write-NetFixLog -Context $Context -Level Warn -Message ('离线安装失败: ' + $_.Exception.Message)
        } finally {
            Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # 2) Windows optional feature (needs Windows Update / internet).
    Write-NetFixLog -Context $Context -Level Step -Message '尝试启用 Windows 可选功能 OpenSSH.Server'
    try {
        $cap = Get-WindowsCapability -Online -Name 'OpenSSH.Server*' -ErrorAction Stop | Select-Object -First 1
        if ($cap -and $cap.State -ne 'Installed') {
            $r = Add-WindowsCapability -Online -Name $cap.Name -ErrorAction Stop
            Add-NetFixJournal -Context $Context -Type 'capability' -Name $cap.Name -Data @{ name = $cap.Name } -Note 'Windows optional capability installed by NetFix'
            Write-NetFixLog -Context $Context -Level Ok -Message ('已安装可选功能: ' + $cap.Name)
        }
        $os = Resolve-NetFixOpenSsh
        if ($os.SshdFound) { return (Install-NetFixOpenSshClient -Context $Context) }
    } catch {
        Write-NetFixLog -Context $Context -Level Warn -Message ('启用可选功能失败: ' + $_.Exception.Message)
    }

    Write-NetFixLog -Context $Context -Level Error -Message '找不到 OpenSSH Server。'
    Write-NetFixLog -Context $Context -Level Info -Message '任选一种方式后重试：'
    Write-NetFixLog -Context $Context -Level Info -Message '  1) 把 OpenSSH-Win64.zip 放到 vendor\OpenSSH-Win64.zip（离线可用）'
    Write-NetFixLog -Context $Context -Level Info -Message '  2) 设置 → 系统 → 可选功能 → 添加功能 → OpenSSH 服务器'
    Write-NetFixLog -Context $Context -Level Info -Message '  3) 联网执行: Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0'
    return $null
}

function Write-NetFixSshdConfig {
    param(
        $Context,
        [int]$Port,
        [string]$User = '',
        [switch]$RelaxPermissions,
        [switch]$KeyOnly
    )

    $dir = Join-Path $env:ProgramData 'ssh'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $cfgPath = Get-NetFixSshdConfigPath

    if (Test-Path -LiteralPath $cfgPath) {
        $backupDir = Join-Path $Context.RunDir 'backup'
        if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
        $backup = Join-Path $backupDir ('sshd_config.' + (Get-NetFixTimestamp) + '.bak')
        Copy-Item -LiteralPath $cfgPath -Destination $backup -Force -ErrorAction SilentlyContinue
        Add-NetFixJournal -Context $Context -Type 'file' -Name $cfgPath -Data @{
            target = $cfgPath; backup = $backup; existed = $true
        } -Note 'sshd_config replaced by NetFix'
    } else {
        Add-NetFixJournal -Context $Context -Type 'file' -Name $cfgPath -Data @{
            target = $cfgPath; backup = ''; existed = $false
        } -Note 'sshd_config created by NetFix'
    }

    $strict = if ($RelaxPermissions) { 'no' } else { 'yes' }
    $passwordAuth = if ($KeyOnly) { 'no' } else { 'yes' }
    $allowUsers = if ($User) { 'AllowUsers ' + $User } else { '' }
    $cfg = @"
# NetFix managed sshd_config
Port $Port
ListenAddress 0.0.0.0
HostKey __PROGRAMDATA__/ssh/ssh_host_ed25519_key
HostKey __PROGRAMDATA__/ssh/ssh_host_rsa_key
PubkeyAuthentication yes
PasswordAuthentication $passwordAuth
PermitEmptyPasswords no
PermitRootLogin no
$allowUsers
UseDNS no
PrintMotd no
StrictModes $strict
Subsystem sftp sftp-server.exe
AuthorizedKeysFile .ssh/authorized_keys
"@
    [System.IO.File]::WriteAllText($cfgPath, ($cfg + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
    Write-NetFixLog -Context $Context -Level Ok -Message ('已写入 sshd_config: ' + $cfgPath)

    $os = Resolve-NetFixOpenSsh
    if (-not $os.KeygenFound) {
        Write-NetFixLog -Context $Context -Level Warn -Message '找不到 ssh-keygen.exe，无法生成主机密钥'
    } else {
        foreach ($k in @('ed25519','rsa')) {
            $kp = Join-Path $dir ('ssh_host_' + $k + '_key')
            if (-not (Test-Path -LiteralPath $kp)) {
                & $os.Keygen -t $k -f $kp -N '' -q 2>&1 | Out-Null
                if (Test-Path -LiteralPath $kp) {
                    Write-NetFixLog -Context $Context -Level Ok -Message ('已生成主机密钥: ' + $k)
                } else {
                    Write-NetFixLog -Context $Context -Level Warn -Message ('主机密钥生成失败: ' + $k)
                }
            }
            if (Test-Path -LiteralPath $kp) {
                & icacls.exe $kp /inheritance:r /grant 'SYSTEM:F' /grant 'Administrators:F' 2>&1 | Out-Null
            }
        }
    }

    & icacls.exe $dir /inheritance:r /grant 'SYSTEM:(OI)(CI)F' /grant 'Administrators:(OI)(CI)F' /grant 'Authenticated Users:(OI)(CI)RX' 2>&1 | Out-Null
    if ($os.SshdFound) {
        & icacls.exe $os.Sshd /grant 'SYSTEM:(RX)' /grant 'Authenticated Users:(RX)' 2>&1 | Out-Null
    }

    try {
        $reg = 'HKLM:\SOFTWARE\OpenSSH'
        if (-not (Test-Path $reg)) { New-Item -Path $reg -Force | Out-Null }
        $oldShell = (Get-ItemProperty -Path $reg -Name 'DefaultShell' -ErrorAction SilentlyContinue).DefaultShell
        Add-NetFixJournal -Context $Context -Type 'registry-value' -Name ($reg + '\DefaultShell') -Data @{
            path = $reg; name = 'DefaultShell'; old = $oldShell; existed = [bool]$oldShell
        } -Note 'default shell changed for sshd'
        Set-ItemProperty -Path $reg -Name 'DefaultShell' -Value (Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe') -ErrorAction SilentlyContinue
        Set-ItemProperty -Path $reg -Name 'DefaultShellCommandOption' -Value '-c' -ErrorAction SilentlyContinue
        Write-NetFixLog -Context $Context -Level Detail -Message '默认 shell 已设为 powershell.exe'
    } catch {
        Write-NetFixLog -Context $Context -Level Warn -Message ('设置默认 shell 失败: ' + $_.Exception.Message)
    }

    return $cfgPath
}

function New-NetFixSshKeyPair {
    param($Context)
    $dir = Join-Path (Get-NetFixRoot) 'ssh'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $private = Join-Path $dir 'id_ed25519'
    $public = $private + '.pub'
    if ((Test-Path -LiteralPath $private) -and (Test-Path -LiteralPath $public)) {
        return [pscustomobject]@{ Private = $private; Public = $public; Generated = $false }
    }
    $os = Resolve-NetFixOpenSsh
    if (-not $os.KeygenFound) {
        throw '找不到 ssh-keygen.exe，无法生成密钥。请先安装 OpenSSH 客户端/服务器。'
    }
    if (Test-Path -LiteralPath $private) { Remove-Item -LiteralPath $private -Force -ErrorAction SilentlyContinue }
    if (Test-Path -LiteralPath $public) { Remove-Item -LiteralPath $public -Force -ErrorAction SilentlyContinue }
    & $os.Keygen -t ed25519 -f $private -N '' -q 2>&1 | Out-Null
    if (-not (Test-Path -LiteralPath $private) -or -not (Test-Path -LiteralPath $public)) {
        & $os.Keygen -t rsa -b 3072 -f $private -N '' -q 2>&1 | Out-Null
    }
    if (-not (Test-Path -LiteralPath $public)) { throw '生成 SSH 密钥失败。' }
    try {
        & icacls.exe $private /inheritance:r /grant ($env:USERNAME + ':F') /grant 'SYSTEM:F' /grant 'Administrators:F' 2>&1 | Out-Null
    } catch { }
    Write-NetFixLog -Context $Context -Level Ok -Message ('已生成密钥对: ' + $private)
    return [pscustomobject]@{ Private = $private; Public = $public; Generated = $true }
}

function Install-NetFixAuthorizedKey {
    param($Context, [string]$User, [string]$PublicKeyPath)

    if (-not (Test-Path -LiteralPath $PublicKeyPath)) { throw "公钥不存在: $PublicKeyPath" }
    $pub = (Get-Content -LiteralPath $PublicKeyPath -Raw -Encoding UTF8).Trim()
    if (-not $pub.StartsWith('ssh-')) { throw "公钥格式不正确: $PublicKeyPath" }

    $profilePath = Get-NetFixUserProfilePath -User $User
    if (-not (Test-Path -LiteralPath $profilePath)) {
        New-Item -ItemType Directory -Path $profilePath -Force | Out-Null
    }
    # StrictModes checks ownership: make the rescue user own its profile/.ssh.
    & icacls.exe $profilePath /grant ($User + ':(OI)(CI)F') /setowner $User 2>&1 | Out-Null
    $sshDir = Join-Path $profilePath '.ssh'
    if (-not (Test-Path -LiteralPath $sshDir)) { New-Item -ItemType Directory -Path $sshDir -Force | Out-Null }
    & icacls.exe $sshDir /grant ($User + ':(OI)(CI)F') /setowner $User 2>&1 | Out-Null
    $keyFile = Join-Path $sshDir 'authorized_keys'

    $existing = ''
    if (Test-Path -LiteralPath $keyFile) { $existing = (Get-Content -LiteralPath $keyFile -Raw -Encoding UTF8) }
    if ($existing -notmatch [regex]::Escape($pub)) {
        $all = ($existing.TrimEnd() + "`r`n" + $pub + "`r`n").TrimStart()
        [System.IO.File]::WriteAllText($keyFile, $all, (New-Object System.Text.UTF8Encoding($false)))
    }

    & icacls.exe $sshDir /inheritance:r /grant ($User + ':(OI)(CI)F') /grant 'SYSTEM:(OI)(CI)F' /grant 'Administrators:(OI)(CI)F' /setowner $User 2>&1 | Out-Null
    & icacls.exe $keyFile /inheritance:r /grant ($User + ':F') /grant 'SYSTEM:F' /grant 'Administrators:F' /setowner $User 2>&1 | Out-Null
    Add-NetFixJournal -Context $Context -Type 'authorized-key' -Name $keyFile -Data @{ path = $keyFile; user = $User } -Note 'NetFix public key installed'
    Write-NetFixLog -Context $Context -Level Ok -Message ('公钥已写入: ' + $keyFile)
    return $keyFile
}

function New-NetFixSshAccount {
    param($Context, [string]$User, [string]$Password, [switch]$ResetPassword)

    $existing = Get-LocalUser -Name $User -ErrorAction SilentlyContinue
    $created = $false
    $profileExisted = Test-Path -LiteralPath (Get-NetFixUserProfilePath -User $User)
    $ours = $existing -and ([string]$existing.Description -like '*NetFix*')

    if (-not $existing) {
        $secure = ConvertTo-SecureString $Password -AsPlainText -Force
        New-LocalUser -Name $User -Password $secure -FullName 'NetFix Remote Support' `
            -Description 'Temporary remote support account created by NetFix' `
            -PasswordNeverExpires -AccountNeverExpires -ErrorAction Stop | Out-Null
        $created = $true
        Write-NetFixLog -Context $Context -Level Ok -Message ('已创建账户: ' + $User)
    } elseif ($ResetPassword) {
        $secure = ConvertTo-SecureString $Password -AsPlainText -Force
        Set-LocalUser -Name $User -Password $secure -ErrorAction Stop
        Write-NetFixLog -Context $Context -Level Ok -Message ('已重置账户密码: ' + $User)
    } else {
        Write-NetFixLog -Context $Context -Level Warn -Message ('账户已存在，保留原密码（如需重置请加 -ResetPassword）: ' + $User)
    }

    $isMember = $false
    $addedToAdmins = $false
    if ($existing -and -not $ours -and -not $ResetPassword) {
        # Do not silently elevate a pre-existing account we do not own.
        Write-NetFixLog -Context $Context -Level Warn -Message ('账户 ' + $User + ' 已存在且不是 NetFix 创建的；不修改管理员组成员关系。')
    } else {
        try {
            $adminGroup = Get-LocalGroup -ErrorAction Stop |
                Where-Object { $_.SID.Value -eq 'S-1-5-32-544' } |
                Select-Object -First 1
            if (-not $adminGroup) { throw '找不到 Administrators 组' }
            $members = @(Get-LocalGroupMember -Group $adminGroup.Name -ErrorAction SilentlyContinue)
            $isMember = [bool]($members | Where-Object { $_.Name -match ('\\' + [regex]::Escape($User) + '$') })
            if (-not $isMember) {
                Add-LocalGroupMember -Group $adminGroup.Name -Member $User -ErrorAction Stop
                $addedToAdmins = $true
                Write-NetFixLog -Context $Context -Level Ok -Message '已加入 Administrators 组'
            }
        } catch {
            Write-NetFixLog -Context $Context -Level Warn -Message ('加入管理员组失败: ' + $_.Exception.Message)
        }
    }

    if ($addedToAdmins) {
        Add-NetFixJournal -Context $Context -Type 'group-membership' -Name $User -Data @{
            user = $User; group = 'Administrators'; added = $true
        } -Note 'NetFix added user to Administrators'
    }
    if ($created -or $ours) {
        Add-NetFixJournal -Context $Context -Type 'local-user' -Name $User -Data @{
            user = $User; created = $created; profileExisted = $profileExisted
        } -Note 'temporary NetFix support account'
    } else {
        Write-NetFixLog -Context $Context -Level Warn -Message ('账户 ' + $User + ' 不是 NetFix 创建的，回滚时不会删除它。')
    }
    return [pscustomobject]@{ Created = $created; Existed = [bool]$existing; ProfileExisted = $profileExisted }
}

function Start-NetFixSshd {
    param($Context, [int]$Port)

    $os = Resolve-NetFixOpenSsh
    if (-not $os.SshdFound) {
        Write-NetFixLog -Context $Context -Level Error -Message 'sshd.exe 不存在，无法启动。'
        return $false
    }
    $existing = @(Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)
    if ($existing.Count -gt 0) {
        $names = @()
        foreach ($l in $existing) {
            $p = Get-Process -Id $l.OwningProcess -ErrorAction SilentlyContinue
            if ($p) { $names += $p.ProcessName }
        }
        if ($names -contains 'sshd') {
            Write-NetFixLog -Context $Context -Level Ok -Message ('端口 ' + $Port + ' 已由 sshd 监听')
            return $true
        }
        Write-NetFixLog -Context $Context -Level Error -Message ('端口 ' + $Port + ' 被其他进程占用: ' + (($names | Select-Object -Unique) -join ', '))
        return $false
    }

    $svc = Get-Service -Name sshd -ErrorAction SilentlyContinue
    if (-not $svc) {
        $installer = Join-Path $os.InstallDir 'install-sshd.ps1'
        if (Test-Path -LiteralPath $installer) {
            Write-NetFixLog -Context $Context -Level Detail -Message '注册 sshd 服务...'
            & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $installer 2>&1 | Out-Null
        } else {
            & sc.exe create sshd binPath= ('"' + $os.Sshd + '"') start= auto DisplayName= 'OpenSSH SSH Server' 2>&1 | Out-Null
            & sc.exe description sshd 'OpenSSH SSH Server' 2>&1 | Out-Null
        }
        $svc = Get-Service -Name sshd -ErrorAction SilentlyContinue
        if ($svc) {
            Add-NetFixJournal -Context $Context -Type 'service' -Name 'sshd' -Data @{
                name = 'sshd'; existed = $false; startType = 'Auto'; status = 'Stopped'
            } -Note 'sshd service registered by NetFix'
        }
    }

    if (-not $svc) {
        Write-NetFixLog -Context $Context -Level Error -Message '无法注册 sshd 服务。'
        return $false
    }

    try {
        $wsvc = Get-CimInstance Win32_Service -Filter "Name='sshd'" -ErrorAction SilentlyContinue
        $oldStart = $wsvc.StartMode
        Add-NetFixJournal -Context $Context -Type 'service' -Name 'sshd' -Data @{
            name = 'sshd'; existed = $true; startType = [string]$oldStart; status = [string]$svc.Status
        } -Note 'sshd service state before NetFix start'
        if ($wsvc -and $wsvc.PathName -and ($wsvc.PathName -notmatch [regex]::Escape($os.Sshd))) {
            Write-NetFixLog -Context $Context -Level Info -Message ('修正服务路径 -> ' + $os.Sshd)
            & sc.exe config sshd binPath= ('"' + $os.Sshd + '"') 2>&1 | Out-Null
        }
        Set-Service -Name sshd -StartupType Automatic -ErrorAction Stop
        Stop-Service -Name sshd -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
        Start-Service -Name sshd -ErrorAction Stop
        for ($i = 0; $i -lt 10; $i++) {
            Start-Sleep -Seconds 1
            if (Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue) { break }
        }
        $ok = [bool](Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue)
        if ($ok) {
            Write-NetFixLog -Context $Context -Level Ok -Message ('sshd 服务已启动，端口 ' + $Port + ' 正在监听')
        } else {
            Write-NetFixLog -Context $Context -Level Warn -Message '服务已启动，但端口没有监听。请运行 ssh-service 动作查看事件日志。'
        }
        return $ok
    } catch {
        Write-NetFixLog -Context $Context -Level Error -Message ('启动 sshd 服务失败: ' + $_.Exception.Message)
        Write-NetFixLog -Context $Context -Level Info -Message '可继续尝试 ssh-task（计划任务 + SYSTEM）动作。'
        return $false
    }
}

function Test-NetFixSshReady {
    param([int]$Port, [int]$TimeoutMs = 2500)
    $banner = Get-NetFixTcpBanner -HostName '127.0.0.1' -Port $Port -TimeoutMs $TimeoutMs
    return [pscustomobject]@{
        Ready  = [bool]($banner -and $banner -match '^SSH-')
        Banner = $banner
    }
}

function Get-NetFixSshLoginTest {
    param($Context, [int]$Port, [string]$User, [string]$KeyPath)

    $os = Resolve-NetFixOpenSsh
    if (-not $os.SshFound) { return $null }
    if (-not $KeyPath -or -not (Test-Path -LiteralPath $KeyPath)) { return $null }

    $sshArgs = @(
        '-i', $KeyPath,
        '-p', [string]$Port,
        '-o', 'BatchMode=yes',
        '-o', 'StrictHostKeyChecking=no',
        '-o', 'UserKnownHostsFile=NUL',
        '-o', 'ConnectTimeout=5',
        ($User + '@127.0.0.1'),
        'echo NETFIX_OK'
    )
    try {
        $out = (& $os.Ssh @sshArgs 2>&1 | Out-String).Trim()
        return [pscustomobject]@{ Ok = [bool]($out -match 'NETFIX_OK'); Output = $out }
    } catch {
        return [pscustomobject]@{ Ok = $false; Output = $_.Exception.Message }
    }
}
