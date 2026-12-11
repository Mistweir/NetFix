function Invoke-NetFixReinstallNic {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '强制重装 Code 56 网卡'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    if ([Environment]::OSVersion.Version.Build -lt 18362) {
        Write-NetFixLog -Context $Context -Level Warn -Message 'pnputil /remove-device 需要 Windows 10 1903 (build 18362) 或更高版本。'
        Write-NetFixLog -Context $Context -Level Info -Message '请改用 netclass -Stage rebuild / drivers。'
        return
    }

    $devices = @(Get-NetFixCode56Devices)
    if ($devices.Count -eq 0) {
        Write-NetFixLog -Context $Context -Level Ok -Message '没有 Code 56 设备，不需要重装。'
        Write-NetFixLog -Context $Context -Level Info -Message '当前 NET 设备：'
        foreach ($d in (Get-NetFixPnPNetDevices)) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('  [' + $d.Status + '] ' + $d.FriendlyName + '  ' + $d.Problem)
        }
        return
    }

    Write-NetFixLog -Context $Context -Level Step -Message '将卸载以下 Code 56 设备，让 PnP 重新发现'
    foreach ($d in $devices) {
        Write-NetFixLog -Context $Context -Level Warn -Message ('  ' + $d.FriendlyName)
        Write-NetFixLog -Context $Context -Level Detail -Message ('      ' + $d.InstanceId)
    }

    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Warn -Message '[DryRun] 不会卸载任何设备。'
        Write-NetFixLog -Context $Context -Level Detail -Message '将执行: pnputil /remove-device <InstanceId> 然后 /scan-devices'
        return
    }

    if (-not (Confirm-NetFix -Context $Context -Prompt '确认卸载这些设备? 不会影响其他网卡。输入 Y 继续')) {
        Write-NetFixLog -Context $Context -Level Warn -Message '已取消。'
        return
    }

    $backupDir = Join-Path $Context.RunDir 'backup'
    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
    $backup = Join-Path $backupDir ('NetClass.' + (Get-NetFixTimestamp) + '.reg')
    reg.exe export $script:NetClassReg "$backup" /y 2>&1 | Out-Null
    if (Test-Path -LiteralPath $backup) {
        Add-NetFixJournal -Context $Context -Type 'registry-import' -Name $script:NetClassReg -Data @{ file = $backup; key = $script:NetClassReg } -Note 'NET class registry backup before NIC reinstall'
        Write-NetFixLog -Context $Context -Level Ok -Message ('注册表备份: ' + $backup)
    } else {
        Write-NetFixLog -Context $Context -Level Warn -Message '注册表备份失败，继续（设备卸载本身可由 PnP 恢复）。'
    }

    foreach ($d in $devices) {
        Write-NetFixLog -Context $Context -Level Info -Message ('卸载: ' + $d.FriendlyName)
        $r = pnputil.exe /remove-device "$($d.InstanceId)" 2>&1 | Out-String
        Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + ($r.Trim() -replace "`r?`n", ' | '))
    }

    Start-Sleep -Seconds 3
    Write-NetFixLog -Context $Context -Level Step -Message '重新扫描硬件'
    pnputil.exe /scan-devices 2>&1 | ForEach-Object { Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + $_) }
    Write-NetFixLog -Context $Context -Level Info -Message '等待 20 秒让 PnP 完成安装...'
    Start-Sleep -Seconds 20

    Write-NetFixLog -Context $Context -Level Step -Message '复查'
    $after = @(Get-NetFixCode56Devices)
    Write-NetFixLog -Context $Context -Level $(if ($after.Count -eq 0) { 'Ok' } else { 'Warn' }) -Message ('剩余 Code 56 设备: ' + $after.Count)
    foreach ($a in (Get-NetFixAdapters -IncludeHidden | Where-Object { $_.InterfaceDescription -notmatch 'Loopback|Kernel Debug' })) {
        Write-NetFixLog -Context $Context -Level Info -Message ('  [' + $a.Status + '] ' + $a.Name + '  ' + $a.MediaConnectionState + '  ' + $a.InterfaceDescription)
    }
    Write-NetFixLog -Context $Context -Level Info -Message '如果仍有 Code 56，重启后再运行 netclass -Stage rebuild/scan。'
}
