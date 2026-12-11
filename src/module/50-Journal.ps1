# Change journal + reverse rollback. Replaces the old hard-coded
# "2026-11-21 10:15:38 backup" logic in Restore-All.ps1.
function Add-NetFixJournal {
    param(
        $Context,
        [Parameter(Mandatory=$true)][string]$Type,
        [string]$Name = '',
        $Data = @{},
        [string]$Note = ''
    )
    if (-not $Context) { return }

    $entry = [ordered]@{
        time   = (Get-Date).ToString('o')
        runId  = $Context.RunId
        action = $Context.ActionId
        type   = $Type
        name   = $Name
        data   = $Data
        note   = $Note
    }
    $json = ($entry | ConvertTo-Json -Compress -Depth 10) + "`r`n"

    $targets = New-Object System.Collections.Generic.List[string]
    foreach ($candidate in @($Context.JournalPath, (Join-Path $Context.RunDir 'journal.jsonl'))) {
        if (-not $candidate) { continue }
        $full = [System.IO.Path]::GetFullPath([string]$candidate)
        if (-not $targets.Contains($full)) { $targets.Add($full) }
    }
    foreach ($t in $targets) {
        try { [System.IO.File]::AppendAllText($t, $json, (New-Object System.Text.UTF8Encoding($false))) } catch { }
    }
}

function Get-NetFixJournal {
    param($Context, [string]$Path = '')
    if (-not $Path) {
        if ($Context -and $Context.JournalPath) { $Path = $Context.JournalPath }
        else { $Path = Join-Path (Resolve-NetFixOutputRoot -Config $Context.Config) 'journal.jsonl' }
    }
    if (-not (Test-Path -LiteralPath $Path)) { return @() }
    $entries = @()
    foreach ($line in (Get-Content -LiteralPath $Path -Encoding UTF8 -ErrorAction SilentlyContinue)) {
        if ([string]::IsNullOrWhiteSpace($line)) { continue }
        try { $entries += ($line | ConvertFrom-Json) } catch { }
    }
    return @($entries)
}

function Resolve-NetFixAdapterByIdentity {
    param($Data)
    if (-not $Data) { return $null }
    $adapters = Get-NetFixAdapters -IncludeHidden
    if ($Data.ifGuid) {
        $a = $adapters | Where-Object { $_.InterfaceGuid -eq $Data.ifGuid } | Select-Object -First 1
        if ($a) { return $a }
    }
    if ($Data.adapter) {
        $a = $adapters | Where-Object { $_.Name -eq $Data.adapter } | Select-Object -First 1
        if ($a) { return $a }
    }
    if ($Data.ifIndex) {
        $a = $adapters | Where-Object { $_.ifIndex -eq [int]$Data.ifIndex } | Select-Object -First 1
        if ($a) { return $a }
    }
    return $null
}

function Remove-NetFixLegacyFirewallRules {
    param($Context)
    $rules = @(Get-NetFirewallRule -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'NetFix-*' })
    foreach ($r in $rules) {
        if ($Context.DryRun) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 删除防火墙规则 ' + $r.DisplayName)
        } else {
            try { Remove-NetFirewallRule -DisplayName $r.DisplayName -ErrorAction SilentlyContinue } catch { }
        }
    }
    return $rules.Count
}

function Invoke-NetFixRollback {
    param($Context, [switch]$KeepSSH, [switch]$Legacy, [string]$BackupFile = '')

    Write-NetFixHeader -Context $Context -Title '按变更日志回滚'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $entries = @(Get-NetFixJournal -Context $Context)
    $legacyFiles = @()
    if ($Legacy -or $BackupFile) {
        if ($BackupFile) {
            if (Test-Path -LiteralPath $BackupFile) { $legacyFiles += (Resolve-Path -LiteralPath $BackupFile).Path }
        } else {
            $parent = Split-Path -Parent (Get-NetFixRoot)
            $patterns = @(
                (Join-Path (Get-NetFixRoot) 'NetClass_backup_*.reg'),
                (Join-Path $parent 'NetClass_backup_*.reg'),
                (Join-Path $parent 'NetFix更新\NetClass_backup_*.reg'),
                (Join-Path $env:USERPROFILE 'Desktop\NetClass_backup_*.reg'),
                (Join-Path $env:USERPROFILE 'Desktop\NetFix更新\NetClass_backup_*.reg')
            )
            foreach ($p in $patterns) {
                $legacyFiles += @(Get-ChildItem -Path $p -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1 -ExpandProperty FullName)
            }
            $legacyFiles = @($legacyFiles | Select-Object -Unique)
        }
    }

    if ($entries.Count -eq 0 -and $legacyFiles.Count -eq 0) {
        Write-NetFixLog -Context $Context -Level Warn -Message '没有找到变更日志，也没有找到旧版 NetClass_backup_*.reg。'
        Write-NetFixLog -Context $Context -Level Info -Message '如果这是旧版工具留下的改动，请加 -Legacy，或用 -BackupFile 指定备份。'
        return
    }

    Write-NetFixLog -Context $Context -Level Step -Message '将要撤销的变更'
    $i = 0
    foreach ($e in $entries) {
        $i++
        Write-NetFixLog -Context $Context -Level Detail -Message ('{0,3}. [{1}] {2}  {3}' -f $i, $e.type, $e.name, $e.note)
    }
    foreach ($f in $legacyFiles) {
        $i++
        Write-NetFixLog -Context $Context -Level Detail -Message ('{0,3}. [legacy-reg] {1}' -f $i, $f)
    }
    if ($KeepSSH) {
        Write-NetFixLog -Context $Context -Level Detail -Message '    -KeepSSH：保留 sshd 服务和计划任务'
    }

    if (-not (Confirm-NetFix -Context $Context -Prompt ('确认回滚以上 ' + $i + ' 项? 输入 YES') -Strict)) {
        Write-NetFixLog -Context $Context -Level Warn -Message '已取消回滚。'
        return
    }

    $ok = 0
    $failed = 0

    # Newest first.
    for ($n = $entries.Count - 1; $n -ge 0; $n--) {
        $e = $entries[$n]
        $d = $e.data
        try {
            switch ([string]$e.type) {
                'registry-import' {
                    if ($d.file -and (Test-Path -LiteralPath $d.file)) {
                        if ($Context.DryRun) {
                            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] reg import ' + $d.file)
                        } else {
                            $r = reg.exe import "$($d.file)" 2>&1 | Out-String
                            Write-NetFixLog -Context $Context -Level Ok -Message ('  reg import: ' + ($r.Trim() -replace "`r?`n", ' | '))
                        }
                        $ok++
                    } else {
                        Write-NetFixLog -Context $Context -Level Warn -Message ('注册表备份不存在: ' + $d.file)
                        $failed++
                    }
                }
                'firewall' {
                    if ($e.name -like 'NetFix-*') {
                        if ($Context.DryRun) { Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 删除防火墙规则 ' + $e.name) }
                        else { Remove-NetFixFirewallRuleByName -Name $e.name }
                        $ok++
                    }
                }
                'scheduled-task' {
                    if ($e.name -eq 'NetFixSSH' -and -not $KeepSSH) {
                        if ($Context.DryRun) { Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 删除计划任务 NetFixSSH' }
                        else { Unregister-ScheduledTask -TaskName 'NetFixSSH' -Confirm:$false -ErrorAction SilentlyContinue }
                        $ok++
                    }
                }
                'group-membership' {
                    if ($KeepSSH) {
                        Write-NetFixLog -Context $Context -Level Detail -Message ('保留账户组关系 (-KeepSSH): ' + $d.user)
                        break
                    }
                    if ($Context.DryRun) {
                        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 从 ' + $d.group + ' 移除 ' + $d.user)
                    } else {
                        $u = Get-LocalUser -Name $d.user -ErrorAction SilentlyContinue
                        $g = Get-LocalGroup -ErrorAction SilentlyContinue | Where-Object { $_.SID.Value -eq 'S-1-5-32-544' } | Select-Object -First 1
                        if ($u -and $g) {
                            Remove-LocalGroupMember -Group $g.Name -Member $u.Name -ErrorAction SilentlyContinue
                        }
                    }
                    $ok++
                }
                'local-user' {
                    if ($KeepSSH) {
                        Write-NetFixLog -Context $Context -Level Detail -Message ('保留远程账户 (-KeepSSH): ' + $e.name)
                        break
                    }
                    $allowed = @('dshfix','netfix')
                    if ($Context.Config -and $Context.Config.remoteUser) { $allowed += [string]$Context.Config.remoteUser }
                    if (($allowed -contains $e.name) -or [bool]$d.created) {
                        if ($Context.DryRun) { Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 删除本地用户 ' + $e.name) }
                        else {
                            $u = Get-LocalUser -Name $e.name -ErrorAction SilentlyContinue
                            if ($u) { Remove-LocalUser -Name $e.name -ErrorAction Stop }
                        }
                        $ok++
                    }
                }
                'registry-value' {
                    if ($Context.DryRun) {
                        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 恢复注册表值 ' + $d.path + '\' + $d.name)
                    } else {
                        if ($d.existed) {
                            if (-not (Test-Path $d.path)) { New-Item -Path $d.path -Force | Out-Null }
                            Set-ItemProperty -Path $d.path -Name $d.name -Value $d.old -ErrorAction SilentlyContinue
                        } else {
                            Remove-ItemProperty -Path $d.path -Name $d.name -ErrorAction SilentlyContinue
                        }
                    }
                    $ok++
                }
                'file' {
                    $target = [string]$d.target
                    $allowedRoots = @((Join-Path $env:ProgramData 'ssh'), (Join-Path (Get-NetFixRoot) 'ssh'))
                    $inScope = $false
                    foreach ($r in $allowedRoots) {
                        if ($target -and $target.StartsWith($r, [System.StringComparison]::OrdinalIgnoreCase)) { $inScope = $true }
                    }
                    if ($inScope) {
                        if ($Context.DryRun) {
                            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 恢复文件 ' + $target)
                        } elseif ($d.existed -and $d.backup -and (Test-Path -LiteralPath $d.backup)) {
                            Copy-Item -LiteralPath $d.backup -Destination $target -Force -ErrorAction SilentlyContinue
                        } elseif (-not $d.existed -and (Test-Path -LiteralPath $target)) {
                            Remove-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
                        }
                        $ok++
                    }
                }
                'static-ip' {
                    $a = Resolve-NetFixAdapterByIdentity -Data $d
                    if ($a) {
                        if ($Context.DryRun) { Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 移除静态 IP ' + $d.ip + ' @ ' + $a.Name) }
                        else {
                            Remove-NetIPAddress -InterfaceIndex $a.ifIndex -IPAddress $d.ip -Confirm:$false -ErrorAction SilentlyContinue
                            Set-NetIPInterface -InterfaceIndex $a.ifIndex -Dhcp Enabled -ErrorAction SilentlyContinue
                        }
                        $ok++
                    }
                }
                'static-ip-old' {
                    $a = Resolve-NetFixAdapterByIdentity -Data $d
                    if ($a) {
                        if ($Context.DryRun) { Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 恢复原 IP ' + $d.ip + ' @ ' + $a.Name) }
                        else {
                            $exists = Get-NetIPAddress -InterfaceIndex $a.ifIndex -IPAddress $d.ip -ErrorAction SilentlyContinue
                            if (-not $exists) {
                                New-NetIPAddress -InterfaceIndex $a.ifIndex -IPAddress $d.ip -PrefixLength ([int]$d.prefix) -ErrorAction SilentlyContinue | Out-Null
                            }
                        }
                        $ok++
                    }
                }
                'service' {
                    if ($e.name -eq 'sshd' -and -not $KeepSSH) {
                        if ($Context.DryRun) {
                            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 恢复服务 sshd: existed=' + $d.existed + ' start=' + $d.startType + ' status=' + $d.status)
                        } elseif ([bool]$d.existed) {
                            $map = @{ 'Auto' = 'Automatic'; 'Automatic' = 'Automatic'; 'Manual' = 'Manual'; 'Disabled' = 'Disabled' }
                            $st = $map[[string]$d.startType]
                            if (-not $st) { $st = 'Manual' }
                            Set-Service -Name sshd -StartupType $st -ErrorAction SilentlyContinue
                            if ([string]$d.status -eq 'Stopped') { Stop-Service -Name sshd -Force -ErrorAction SilentlyContinue }
                        } else {
                            Stop-Service -Name sshd -Force -ErrorAction SilentlyContinue
                            & sc.exe delete sshd 2>&1 | Out-Null
                        }
                        $ok++
                    }
                }
                'capability' {
                    if ($Context.DryRun) {
                        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 移除可选功能 ' + $e.name)
                    } else {
                        Remove-WindowsCapability -Online -Name $e.name -ErrorAction SilentlyContinue | Out-Null
                    }
                    $ok++
                }
                'openssh-install' {
                    Write-NetFixLog -Context $Context -Level Warn -Message ('OpenSSH 文件保留在 ' + $d.dir + '（不会自动删除程序目录）。')
                    $ok++
                }
                'authorized-key' {
                    Write-NetFixLog -Context $Context -Level Detail -Message ('公钥文件保留（账户删除时一并失效）: ' + $e.name)
                    $ok++
                }
                'token-policy' {
                    if ($Context.DryRun) {
                        Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 恢复 LocalAccountTokenFilterPolicy'
                    } elseif ([bool]$d.existed) {
                        Set-ItemProperty -Path $d.path -Name $d.name -Value $d.old -Type DWord -ErrorAction SilentlyContinue
                    } else {
                        Remove-ItemProperty -Path $d.path -Name $d.name -ErrorAction SilentlyContinue
                    }
                    $ok++
                }
                default {
                    Write-NetFixLog -Context $Context -Level Detail -Message ('跳过未知类型: ' + $e.type)
                }
            }
        } catch {
            $failed++
            Write-NetFixLog -Context $Context -Level Warn -Message ('回滚失败 [' + $e.type + ' ' + $e.name + ']: ' + $_.Exception.Message)
        }
    }

    # Legacy old-tool cleanup (only on explicit -Legacy / -BackupFile).
    foreach ($f in $legacyFiles) {
        if ($Context.DryRun) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 导入注册表备份 ' + $f)
        } else {
            $r = reg.exe import "$f" 2>&1 | Out-String
            Write-NetFixLog -Context $Context -Level $(if ($LASTEXITCODE -eq 0) { 'Ok' } else { 'Warn' }) -Message ('reg import: ' + $r.Trim())
        }
    }

    if ($Legacy) {
        Write-NetFixLog -Context $Context -Level Step -Message '旧版清理（dshfix / 192.168.137.x / NetFix 规则）'
        foreach ($name in @('dshfix')) {
            $u = Get-LocalUser -Name $name -ErrorAction SilentlyContinue
            if ($u) {
                if ($Context.DryRun) {
                    Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 删除旧账户 ' + $name)
                } else {
                    try { Remove-LocalUser -Name $name -ErrorAction Stop; $ok++ } catch { $failed++ }
                }
            }
        }
        $count = Remove-NetFixLegacyFirewallRules -Context $Context
        if ($count -gt 0) { $ok += $count }

        foreach ($a in (Get-NetFixAdapters -IncludeHidden | Where-Object { $_.InterfaceDescription -notmatch 'Loopback|Kernel Debug' })) {
            foreach ($ip in (Get-NetFixIPv4 -Adapter $a | Where-Object { $_.IPAddress -like '192.168.137.*' })) {
                if ($Context.DryRun) {
                    Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 移除旧静态 IP ' + $ip.IPAddress + ' @ ' + $a.Name)
                } else {
                    Remove-NetIPAddress -InterfaceIndex $a.ifIndex -IPAddress $ip.IPAddress -Confirm:$false -ErrorAction SilentlyContinue
                    Set-NetIPInterface -InterfaceIndex $a.ifIndex -Dhcp Enabled -ErrorAction SilentlyContinue
                }
                $ok++
            }
        }

        if (-not $KeepSSH) {
            if ($Context.DryRun) {
                Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 停止并禁用 sshd / 删除 NetFixSSH'
            } else {
                Stop-Service -Name sshd -Force -ErrorAction SilentlyContinue
                Set-Service -Name sshd -StartupType Disabled -ErrorAction SilentlyContinue
                Unregister-ScheduledTask -TaskName 'NetFixSSH' -Confirm:$false -ErrorAction SilentlyContinue
            }
            $ok++
        }

        $lp = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
        $old = (Get-ItemProperty -Path $lp -Name 'LocalAccountTokenFilterPolicy' -ErrorAction SilentlyContinue).LocalAccountTokenFilterPolicy
        if ($null -ne $old) {
            if ($Context.DryRun) {
                Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 移除 LocalAccountTokenFilterPolicy（旧版遗留）'
            } else {
                Remove-ItemProperty -Path $lp -Name 'LocalAccountTokenFilterPolicy' -ErrorAction SilentlyContinue
            }
            $ok++
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '回滚结果'
    Write-NetFixLog -Context $Context -Level Ok -Message ('已处理: ' + $ok + '    失败: ' + $failed)
    Write-NetFixLog -Context $Context -Level Info -Message '如有注册表恢复，请重启一次让 NET 类配置生效。'
}
