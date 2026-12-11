function Invoke-NetFixNetClass {
    param($Context, $Options)

    $stage = [string](Get-NetFixSetting -Context $Context -Name 'Stage' -Default 'analyze')
    if ($stage -notin @('analyze','scan','rebuild','drivers','all')) { $stage = 'analyze' }

    Write-NetFixHeader -Context $Context -Title ('NET 类配置 / Code 56 (' + $stage + ')')
    if ($stage -ne 'analyze' -and -not $Context.DryRun) {
        if (-not (Assert-NetFixAdmin -Context $Context)) { return }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '当前 Code 56 设备'
    $code56 = @(Get-NetFixCode56Devices)
    if ($code56.Count -eq 0) {
        Write-NetFixLog -Context $Context -Level Ok -Message '没有 Code 56 (CM_PROB_NEED_CLASS_CONFIG) 设备。'
    } else {
        foreach ($d in $code56) {
            Write-NetFixLog -Context $Context -Level Warn -Message ('  ' + $d.FriendlyName + '  [' + $d.Problem + ']')
            Write-NetFixLog -Context $Context -Level Detail -Message ('      ' + $d.InstanceId)
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message 'NET 类配置子键'
    $rows = @(Get-NetFixNetClassRows)
    foreach ($r in $rows) {
        $level = if (-not $r.HasDevID) { 'Warn' } else { 'Detail' }
        Write-NetFixLog -Context $Context -Level $level -Message ('  ' + $r.SubKey + '  ' + $r.DriverDesc + '  DevID=' + $(if ($r.HasDevID) { $r.DevID } else { '(空)' }))
    }
    $bad = @(Get-NetFixBadNetClassRows)
    if ($bad.Count -gt 0) {
        Write-NetFixLog -Context $Context -Level Warn -Message ('发现 ' + $bad.Count + ' 个“描述匹配网卡但 DevID 为空”的损坏项。')
    } else {
        Write-NetFixLog -Context $Context -Level Ok -Message '没有发现“描述匹配网卡但 DevID 为空”的项。'
    }

    if ($stage -eq 'analyze') {
        Write-NetFixLog -Context $Context -Level Info -Message '下一步：'
        Write-NetFixLog -Context $Context -Level Info -Message '  netfix.ps1 -Action netclass -Stage scan      # 只重新扫描'
        Write-NetFixLog -Context $Context -Level Info -Message '  netfix.ps1 -Action netclass -Stage rebuild   # 删除坏类项并让 PnP 重建'
        Write-NetFixLog -Context $Context -Level Info -Message '  netfix.ps1 -Action netclass -Stage drivers   # 用 DriverStore 的网卡 INF 重装'
        return
    }

    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Warn -Message '[DryRun] 以下操作不会执行。'
    }

    if ($stage -in @('scan','rebuild','all')) {
        Write-NetFixLog -Context $Context -Level Step -Message 'pnputil /scan-devices'
        if ($Context.DryRun) {
            Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] pnputil /scan-devices'
        } else {
            pnputil.exe /scan-devices 2>&1 | ForEach-Object { Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + $_) }
            Start-Sleep -Seconds 8
        }
    }

    if ($stage -in @('rebuild','all')) {
        Write-NetFixLog -Context $Context -Level Step -Message '重建 NET 类配置'
        if ($bad.Count -eq 0) {
            Write-NetFixLog -Context $Context -Level Ok -Message '没有需要删除的坏类项，跳过。'
        } else {
            foreach ($b in $bad) {
                Write-NetFixLog -Context $Context -Level Detail -Message ('  将删除: ' + $b.SubKey + '  ' + $b.DriverDesc)
            }
            if (-not $Context.DryRun) {
                if (-not (Confirm-NetFix -Context $Context -Prompt ('删除以上 ' + $bad.Count + ' 个类项? PnP 会用 DriverStore 重建。输入 Y 继续'))) {
                    Write-NetFixLog -Context $Context -Level Warn -Message '已跳过 rebuild。'
                } else {
                    $backupDir = Join-Path $Context.RunDir 'backup'
                    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
                    $backup = Join-Path $backupDir ('NetClass.' + (Get-NetFixTimestamp) + '.reg')
                    $exp = reg.exe export $script:NetClassReg "$backup" /y 2>&1 | Out-String
                    Write-NetFixLog -Context $Context -Level Detail -Message ('注册表备份: ' + $exp.Trim())
                    if (Test-Path -LiteralPath $backup) {
                        Add-NetFixJournal -Context $Context -Type 'registry-import' -Name $script:NetClassReg -Data @{ file = $backup; key = $script:NetClassReg } -Note 'NET class registry backup before rebuild'
                        foreach ($b in $bad) {
                            try {
                                Remove-Item -LiteralPath $b.Path -Recurse -Force -ErrorAction Stop
                                Write-NetFixLog -Context $Context -Level Ok -Message ('  已删除 ' + $b.SubKey + '  ' + $b.DriverDesc)
                            } catch {
                                Write-NetFixLog -Context $Context -Level Warn -Message ('  删除失败 ' + $b.SubKey + ': ' + $_.Exception.Message)
                            }
                        }
                        pnputil.exe /scan-devices 2>&1 | ForEach-Object { Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + $_) }
                        Write-NetFixLog -Context $Context -Level Info -Message '等待 30 秒让 PnP 重建类项...'
                        Start-Sleep -Seconds 30
                    } else {
                        Write-NetFixLog -Context $Context -Level Error -Message '注册表备份失败，未执行删除。'
                    }
                }
            } else {
                Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] 备份注册表并删除上述类项'
            }
        }
    }

    $badAfter = @(Get-NetFixBadNetClassRows)
    $code56After = @(Get-NetFixCode56Devices)
    $needDrivers = ($stage -eq 'drivers') -or (($stage -eq 'all') -and (($badAfter.Count -gt 0) -or ($code56After.Count -gt 0)))

    if ($needDrivers) {
        Write-NetFixLog -Context $Context -Level Step -Message '从 DriverStore 重装网卡驱动'
        $infs = @(Get-NetFixNetInfs)
        if ($infs.Count -eq 0) {
            Write-NetFixLog -Context $Context -Level Warn -Message 'pnputil 中没有发现 NET 类驱动包。请把厂商 INF 放到本机后手动安装。'
        } else {
            foreach ($i in $infs) {
                Write-NetFixLog -Context $Context -Level Detail -Message ('  发现: ' + $i.Inf + '  ' + $i.Provider + '  ' + $i.Version)
            }
            if ($Context.DryRun) {
                Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] pnputil /add-driver <INF> /install'
            } elseif (Confirm-NetFix -Context $Context -Prompt ('用以上 ' + $infs.Count + ' 个 INF 重装驱动? 输入 Y 继续')) {
                foreach ($i in $infs) {
                    if (-not (Test-Path -LiteralPath $i.FullPath)) {
                        Write-NetFixLog -Context $Context -Level Detail -Message ('  跳过不存在的 INF: ' + $i.FullPath)
                        continue
                    }
                    Write-NetFixLog -Context $Context -Level Info -Message ('  安装 ' + $i.Inf)
                    $r = pnputil.exe /add-driver "$($i.FullPath)" /install 2>&1 | Out-String
                    Write-NetFixLog -Context $Context -Level Detail -Message ('    ' + ($r.Trim() -replace "`r?`n", ' | '))
                }
                pnputil.exe /scan-devices 2>&1 | ForEach-Object { Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + $_) }
                Start-Sleep -Seconds 15
            }
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '结果'
    $badFinal = @(Get-NetFixBadNetClassRows)
    $code56Final = @(Get-NetFixCode56Devices)
    Write-NetFixLog -Context $Context -Level $(if ($badFinal.Count -eq 0) { 'Ok' } else { 'Warn' }) -Message ('损坏类项: ' + $badFinal.Count)
    Write-NetFixLog -Context $Context -Level $(if ($code56Final.Count -eq 0) { 'Ok' } else { 'Warn' }) -Message ('Code 56 设备: ' + $code56Final.Count)
    foreach ($a in (Get-NetFixAdapters -IncludeHidden | Where-Object { $_.InterfaceDescription -notmatch 'Loopback|Kernel Debug' })) {
        Write-NetFixLog -Context $Context -Level Info -Message ('  [' + $a.Status + '] ' + $a.Name + '  ' + $a.MediaConnectionState + '  ' + $a.InterfaceDescription)
    }
    Write-NetFixLog -Context $Context -Level Info -Message '如果 PnP 仍未重建，重启一次后再运行 netclass -Stage scan。'
}
