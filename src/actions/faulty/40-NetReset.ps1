function Invoke-NetFixNetReset {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '深度重置网络 (netcfg -d)'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    Write-NetFixLog -Context $Context -Level Warn -Message '执行后所有网卡会从设备管理器消失，这是正常的；必须重启让 Windows 重新安装。'
    Write-NetFixLog -Context $Context -Level Warn -Message '请确认 U 盘/本工具箱在重启后仍可用。'
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Warn -Message '[DryRun] 只备份和显示，不修改系统。'
    } elseif (-not (Confirm-NetFix -Context $Context -Prompt '确认执行 netcfg -d? 输入 YES' -Strict)) {
        Write-NetFixLog -Context $Context -Level Warn -Message '已取消。'
        return
    }

    $backupDir = Join-Path $Context.RunDir 'backup'
    if (-not (Test-Path -LiteralPath $backupDir)) { New-Item -ItemType Directory -Path $backupDir -Force | Out-Null }
    $stamp = Get-NetFixTimestamp
    $targets = @(
        @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Control\Class\{4d36e972-e325-11ce-bfc1-08002be10318}'; File = (Join-Path $backupDir ('Class_' + $stamp + '.reg')) },
        @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Control\Network'; File = (Join-Path $backupDir ('Network_' + $stamp + '.reg')) },
        @{ Key = 'HKLM\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters'; File = (Join-Path $backupDir ('Tcpip_' + $stamp + '.reg')) }
    )

    Write-NetFixLog -Context $Context -Level Step -Message '备份注册表'
    foreach ($t in $targets) {
        if ($Context.DryRun) {
            Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] reg export ' + $t.Key)
            continue
        }
        $r = reg.exe export $t.Key "$($t.File)" /y 2>&1 | Out-String
        if (Test-Path -LiteralPath $t.File) {
            Write-NetFixLog -Context $Context -Level Ok -Message ('  ' + $t.File + '  (' + (Get-Item $t.File).Length + ' 字节)')
            Add-NetFixJournal -Context $Context -Type 'registry-import' -Name $t.Key -Data @{ file = $t.File; key = $t.Key } -Note 'NetFix net reset backup'
        } else {
            Write-NetFixLog -Context $Context -Level Error -Message ('  备份失败: ' + $t.Key + '  ' + $r.Trim())
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '清理空壳 NET 类项'
    $removed = 0
    foreach ($r in (Get-NetFixNetClassRows)) {
        if ([string]::IsNullOrWhiteSpace($r.DriverDesc)) {
            if ($Context.DryRun) {
                Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 删除空壳项 ' + $r.SubKey)
            } else {
                try {
                    Remove-Item -LiteralPath $r.Path -Recurse -Force -ErrorAction Stop
                    $removed++
                    Write-NetFixLog -Context $Context -Level Detail -Message ('  已删除 ' + $r.SubKey)
                } catch {
                    Write-NetFixLog -Context $Context -Level Warn -Message ('  删除失败 ' + $r.SubKey + ': ' + $_.Exception.Message)
                }
            }
        }
    }
    Write-NetFixLog -Context $Context -Level Info -Message ('空壳项处理数量: ' + $removed)

    Write-NetFixLog -Context $Context -Level Step -Message '执行 netcfg -d'
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message '[DryRun] netcfg -d'
    } else {
        $netcfg = Get-Command netcfg.exe -ErrorAction SilentlyContinue
        if (-not $netcfg) {
            Write-NetFixLog -Context $Context -Level Error -Message '找不到 netcfg.exe，无法执行。'
            return
        }
        Write-NetFixLog -Context $Context -Level Info -Message '可能需要 1~3 分钟...'
        $out = netcfg.exe -d 2>&1 | Out-String
        Write-NetFixLog -Context $Context -Level Detail -Message $out.Trim()
        Write-NetFixLog -Context $Context -Level $(if ($LASTEXITCODE -eq 0) { 'Ok' } else { 'Warn' }) -Message ('netcfg 退出码: ' + $LASTEXITCODE)
    }

    Write-NetFixLog -Context $Context -Level Step -Message '下一步'
    Write-NetFixLog -Context $Context -Level Info -Message '立刻重启: shutdown /r /t 10'
    Write-NetFixLog -Context $Context -Level Info -Message '重启后运行 diagnose 或 netclass -Stage scan 检查。'
    Write-NetFixLog -Context $Context -Level Info -Message '蓝牙 PAN 不受 netcfg -d 影响，可作为重启后的备用通道。'
}
