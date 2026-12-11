function Invoke-NetFixSetupSsh {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '建立远程访问 (OpenSSH)'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'sshdPort' -Default 2222))
    $user = [string](Get-NetFixSetting -Context $Context -Name 'User' -Default (Get-NetFixSetting -Context $Context -Name 'remoteUser' -Default 'netfix'))
    $linkNet = [string](Get-NetFixSetting -Context $Context -Name 'LinkNet' -Default (Get-NetFixSetting -Context $Context -Name 'linkNet' -Default '192.168.137'))
    $octet = [int](Get-NetFixSetting -Context $Context -Name 'Octet' -Default (Get-NetFixSetting -Context $Context -Name 'linkOctet' -Default 2))
    $noIpChange = [bool](Get-NetFixSetting -Context $Context -Name 'NoIPChange' -Default $false)
    $skipSsh = [bool](Get-NetFixSetting -Context $Context -Name 'SkipSSH' -Default $false)
    $relax = [bool](Get-NetFixSetting -Context $Context -Name 'RelaxPermissions' -Default $false)
    $keyOnly = [bool](Get-NetFixSetting -Context $Context -Name 'KeyOnly' -Default $false)
    $forceStatic = [bool](Get-NetFixSetting -Context $Context -Name 'ForceStatic' -Default $false)
    $resetPassword = [bool](Get-NetFixSetting -Context $Context -Name 'ResetPassword' -Default $false)
    $smbFallback = [bool](Get-NetFixSetting -Context $Context -Name 'AllowSmbFallback' -Default $false)
    $pubKeyPath = [string](Get-NetFixSetting -Context $Context -Name 'PubKeyPath' -Default '')

    Write-NetFixLog -Context $Context -Level Info -Message ('端口: ' + $port + '   账户: ' + $user + '   直连网段: ' + $linkNet + '.0/24')

    # ------------------------------------------------------------ 1. IP
    $eth = @(Get-NetFixEthernetAdapters | Where-Object { $_.MediaConnectionState -eq 'Connected' -or $_.Status -eq 'Up' })
    if ($eth.Count -eq 0) {
        $eth = @(Get-NetFixEthernetAdapters | Where-Object { $_.Status -notin @('Not Present','Unknown') })
    }
    if ($eth.Count -eq 0) { $eth = @(Get-NetFixEthernetAdapters) }
    $target = $eth | Select-Object -First 1
    if ($target) {
        Write-NetFixLog -Context $Context -Level Step -Message ('有线网卡: ' + $target.Name + '  ' + $target.MediaConnectionState)
        $usable = Get-NetFixUsableIPv4 -Adapter $target
        if ($noIpChange) {
            Write-NetFixLog -Context $Context -Level Info -Message '(-NoIPChange) 不修改 IP。'
        } elseif ($usable.Count -gt 0 -and -not $forceStatic) {
            Write-NetFixLog -Context $Context -Level Ok -Message ('已有可用地址 ' + ($usable | ForEach-Object { $_.IPAddress }) + '，不改 IP。')
        } else {
            $ip = $linkNet + '.' + $octet
            Write-NetFixLog -Context $Context -Level Info -Message ('设置为点对点静态 IP: ' + $ip + '/24')
            if ($Context.DryRun) {
                Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] New-NetIPAddress -InterfaceIndex ' + $target.ifIndex + ' -IPAddress ' + $ip)
            } else {
                try {
                    $setResult = Set-NetFixStaticIp -Context $Context -Adapter $target -IPAddress $ip -PrefixLength 24 -Force:$forceStatic
                    if ($setResult) {
                        Write-NetFixLog -Context $Context -Level Ok -Message ('已设置: ' + $ip + '/24')
                    } else {
                        Write-NetFixLog -Context $Context -Level Info -Message '已有可用地址，未修改。'
                    }
                } catch {
                    Write-NetFixLog -Context $Context -Level Warn -Message ('设置静态 IP 失败: ' + $_.Exception.Message)
                }
            }
        }
    } else {
        Write-NetFixLog -Context $Context -Level Warn -Message '没有找到有线网卡；如果使用蓝牙 PAN / USB 共享，请确认已连接并拿到地址。'
    }

    # ------------------------------------------------------------ 2. 公钥
    $key = $null

    if ($skipSsh) {
        Write-NetFixLog -Context $Context -Level Step -Message '已跳过 SSH 安装/配置 (-SkipSSH)'
        Show-NetFixAddresses -Context $Context
        return
    }

    # ------------------------------------------------------------ 3. OpenSSH
    if ($Context.DryRun) {
        $os = Resolve-NetFixOpenSsh
        if (-not $os.SshdFound) {
            Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 将查找并安装 OpenSSH Server（vendor zip 或 Windows 可选功能）'
        } else {
            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 将使用: ' + $os.Sshd)
        }
    } else {
        $os = Install-NetFixOpenSshServer -Context $Context -Config $Context.Config
        if (-not $os -or -not $os.SshdFound) {
            Write-NetFixLog -Context $Context -Level Error -Message 'OpenSSH Server 不可用，无法继续。'
            return
        }
        Write-NetFixLog -Context $Context -Level Ok -Message ('sshd: ' + $os.Sshd)
    }

    # Now that OpenSSH (and ssh-keygen) is available, prepare the client key.
    if ($Context.DryRun) {
        if ($pubKeyPath) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 将安装指定公钥: ' + $pubKeyPath)
        } else {
            Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 将生成并安装 SSH 密钥'
        }
    } else {
        if ($pubKeyPath -and -not (Test-Path -LiteralPath $pubKeyPath)) {
            Write-NetFixLog -Context $Context -Level Warn -Message ('指定的公钥不存在: ' + $pubKeyPath + '，改为生成本机密钥。')
            $pubKeyPath = ''
        }
        if ($pubKeyPath) {
            Write-NetFixLog -Context $Context -Level Info -Message ('使用指定公钥: ' + $pubKeyPath)
        } else {
            try {
                $key = New-NetFixSshKeyPair -Context $Context
                $pubKeyPath = $key.Public
            } catch {
                Write-NetFixLog -Context $Context -Level Warn -Message ('生成密钥失败: ' + $_.Exception.Message)
            }
        }
        if ($keyOnly -and -not ($pubKeyPath -and (Test-Path -LiteralPath $pubKeyPath))) {
            Write-NetFixLog -Context $Context -Level Warn -Message '-KeyOnly 已指定但没有可用公钥；自动恢复密码登录，避免把自己锁在外面。'
            $keyOnly = $false
        }
    }

    # ------------------------------------------------------------ 4. 账户预检
    # Evaluate/confirm the account BEFORE changing sshd_config, so cancelling
    # does not leave a half-configured SSH server behind.
    Write-NetFixLog -Context $Context -Level Step -Message '远程账户预检'
    $existing = Get-LocalUser -Name $user -ErrorAction SilentlyContinue
    $ours = $existing -and ([string]$existing.Description -like '*NetFix*')
    $password = New-NetFixRandomPassword
    $shouldReset = (-not $existing) -or $ours -or $resetPassword
    if ($existing -and -not $shouldReset) {
        Write-NetFixLog -Context $Context -Level Warn -Message ('账户 ' + $user + ' 已存在且不是 NetFix 创建的；不修改其密码，使用公钥登录。')
        $password = ''
    }
    if (-not $Context.DryRun -and -not $existing -and -not $Context.Yes) {
        if (-not (Confirm-NetFix -Context $Context -Prompt ('将创建本地管理员账户 ' + $user + ' 并允许远程登录。确认? 输入 Y'))) {
            Write-NetFixLog -Context $Context -Level Warn -Message '已取消（未修改 sshd_config，也未创建账户）。'
            return
        }
    }

    # ------------------------------------------------------------ 5. 配置
    Write-NetFixLog -Context $Context -Level Step -Message '写入 sshd_config'
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 写入 sshd_config（端口 ' + $port + '）并生成主机密钥')
    } else {
        $cfgPath = Write-NetFixSshdConfig -Context $Context -Port $port -User $user -RelaxPermissions:$relax -KeyOnly:$keyOnly
        Write-NetFixLog -Context $Context -Level Ok -Message ('配置: ' + $cfgPath)
    }

    # ------------------------------------------------------------ 6. 账户
    Write-NetFixLog -Context $Context -Level Step -Message '创建/确认远程账户'
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 创建/更新账户 ' + $user + ' 并加入 Administrators')
    } else {
        $acct = New-NetFixSshAccount -Context $Context -User $user -Password $password -ResetPassword:$shouldReset
        if ($password) {
            Write-NetFixSecret ''
            Write-NetFixSecret ('  ===== 远程账户凭据（只显示一次，请立即记录）=====')
            Write-NetFixSecret ('  用户名: ' + $user)
            Write-NetFixSecret ('  密码  : ' + $password)
            Write-NetFixSecret ('  ================================================')
        }
    }

    # ------------------------------------------------------------ 7. 公钥写入
    if ($pubKeyPath -and (Test-Path -LiteralPath $pubKeyPath)) {
        Write-NetFixLog -Context $Context -Level Step -Message '安装公钥'
        if ($Context.DryRun) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 写入 authorized_keys: ' + $pubKeyPath)
        } else {
            try {
                Install-NetFixAuthorizedKey -Context $Context -User $user -PublicKeyPath $pubKeyPath | Out-Null
            } catch {
                Write-NetFixLog -Context $Context -Level Warn -Message ('公钥安装失败: ' + $_.Exception.Message)
            }
        }
    }

    # ------------------------------------------------------------ 8. 防火墙
    Write-NetFixLog -Context $Context -Level Step -Message '配置防火墙'
    $scopes = @()
    if ($target) {
        $usableNow = @(Get-NetFixUsableIPv4 -Adapter $target)
        if ($usableNow.Count -gt 0 -and -not $forceStatic) {
            $scopes = @(Get-NetFixCidrFromAddress -IPAddress $usableNow[0].IPAddress -PrefixLength $usableNow[0].PrefixLength)
        } else {
            $scopes = @(Get-NetFixLinkScope -Context $Context)
        }
    } else {
        $scopes = @(Get-NetFixLocalScopes)
        if ($scopes.Count -eq 0) { $scopes = @(Get-NetFixLinkScope -Context $Context) }
    }
    $scopes = @($scopes | Where-Object { $_ } | Select-Object -Unique)
    if ($scopes.Count -gt 0) { Write-NetFixLog -Context $Context -Level Detail -Message ('入站范围限制: ' + ($scopes -join ', ')) }
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 放行 TCP ' + $port + ' 和 ICMP (scope=' + ($scopes -join ',') + ')')
    } else {
        New-NetFixFirewallRule -Context $Context -Name 'NetFix-SSH' -Port $port -Scope $scopes | Out-Null
        New-NetFixFirewallRule -Context $Context -Name 'NetFix-ICMP' -Icmp -Scope $scopes | Out-Null
    }

    if ($smbFallback) {
        Write-NetFixLog -Context $Context -Level Warn -Message '启用 SMB 备用通道（LocalAccountTokenFilterPolicy=1），会增加本地账户远程权限。'
        $lp = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
        if (-not $Context.DryRun) {
            $old = (Get-ItemProperty -Path $lp -Name 'LocalAccountTokenFilterPolicy' -ErrorAction SilentlyContinue).LocalAccountTokenFilterPolicy
            Add-NetFixJournal -Context $Context -Type 'token-policy' -Name 'LocalAccountTokenFilterPolicy' -Data @{
                path = $lp; name = 'LocalAccountTokenFilterPolicy'; old = $old; existed = ($null -ne $old)
            } -Note 'SMB fallback enabled'
            Set-ItemProperty -Path $lp -Name 'LocalAccountTokenFilterPolicy' -Value 1 -Type DWord -Force -ErrorAction SilentlyContinue
            New-NetFixFirewallRule -Context $Context -Name 'NetFix-SMB-445' -Port 445 -Scope $scopes | Out-Null
            New-NetFixFirewallRule -Context $Context -Name 'NetFix-SMB-135' -Port 135 -Scope $scopes | Out-Null
        }
    }

    # ------------------------------------------------------------ 9. 启动
    Write-NetFixLog -Context $Context -Level Step -Message '启动 sshd'
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 启动 sshd 服务并自检'
    } else {
        $started = Start-NetFixSshd -Context $Context -Port $port
        $ready = Test-NetFixSshReady -Port $port
        if ($ready.Ready) {
            Write-NetFixLog -Context $Context -Level Ok -Message ('SSH banner: ' + $ready.Banner)
        } else {
            Write-NetFixLog -Context $Context -Level Warn -Message 'SSH 端口没有返回 banner。'
        }
        if ($key -and $key.Private) {
            $login = Get-NetFixSshLoginTest -Context $Context -Port $port -User $user -KeyPath $key.Private
            if ($null -ne $login) {
                Write-NetFixLog -Context $Context -Level $(if ($login.Ok) { 'Ok' } else { 'Warn' }) -Message ('本机公钥登录自测: ' + $(if ($login.Ok) { '成功' } else { '失败 -> ' + $login.Output }))
            }
        }
        if (-not $started) {
            Write-NetFixLog -Context $Context -Level Info -Message '如果服务启动失败，继续运行 ssh-service 或 ssh-task。'
        }
    }

    # ------------------------------------------------------------ 10. 汇总
    Show-NetFixAddresses -Context $Context
    Write-NetFixLog -Context $Context -Level Step -Message '连接信息'
    Write-NetFixLog -Context $Context -Level Info -Message ('  SSH 端口: ' + $port)
    Write-NetFixLog -Context $Context -Level Info -Message ('  用户名  : ' + $user)
    if ($key) {
        Write-NetFixLog -Context $Context -Level Info -Message ('  私钥    : ' + $key.Private)
        Write-NetFixLog -Context $Context -Level Warn -Message '  把私钥文件拷到协助机（或整个工具包），协助机运行 connect 动作即可。'
    }
    $primary = Get-NetFixPrimaryIPv4 | Select-Object -First 1
    if ($primary) {
        Write-NetFixLog -Context $Context -Level Info -Message ('  协助机命令: netfix.ps1 -Action connect -Target ' + $primary.IP + ' -Port ' + $port + ' -User ' + $user)
    }
}

function Show-NetFixAddresses {
    param($Context)
    Write-NetFixLog -Context $Context -Level Step -Message '本机可用地址'
    $any = $false
    foreach ($a in (Get-NetFixAdapters -IncludeHidden | Where-Object {
        $_.Status -eq 'Up' -and
        $_.InterfaceDescription -notmatch $script:VirtualAdapterPattern -and
        $_.Name -notmatch 'VMnet|vEthernet|WAN Miniport|Loopback|Teredo|IP-HTTPS|6to4|isatap'
    })) {
        foreach ($ip in (Get-NetFixIPv4 -Adapter $a)) {
            if ($ip.IPAddress -like '127.*' -or $ip.IPAddress -like '169.254.*') { continue }
            Write-NetFixLog -Context $Context -Level Ok -Message ('  ' + $a.Name.PadRight(22) + $ip.IPAddress + '/' + $ip.PrefixLength)
            $any = $true
        }
    }
    if (-not $any) {
        Write-NetFixLog -Context $Context -Level Warn -Message '  没有可用 IPv4 地址。'
    }
}
