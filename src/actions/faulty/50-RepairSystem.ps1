function Invoke-NetFixRepairSystem {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '系统组件与驱动修复 (sfc / DISM / 驱动)'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $skipSfc = [bool](Get-NetFixSetting -Context $Context -Name 'SkipSFC' -Default $false)
    $skipDism = [bool](Get-NetFixSetting -Context $Context -Name 'SkipDISM' -Default $false)
    $skipDriver = [bool](Get-NetFixSetting -Context $Context -Name 'SkipDriver' -Default $false)

    Write-NetFixLog -Context $Context -Level Step -Message '检查关键网络组件'
    foreach ($d in @('NetCfgx.dll','netcfgx.dll','netshell.dll','netsh.exe','nsi.dll','netio.sys','ndis.sys','wlanapi.dll','wlanmsm.dll')) {
        if ($d -like '*.sys') {
            $p = Join-Path $env:SystemRoot ('System32\drivers\' + $d)
        } else {
            $p = Join-Path $env:SystemRoot ('System32\' + $d)
        }
        if (Test-Path -LiteralPath $p) {
            $f = Get-Item -LiteralPath $p
            Write-NetFixLog -Context $Context -Level Ok -Message ('  OK    ' + $d.PadRight(18) + ' v' + $f.VersionInfo.FileVersion)
        } else {
            Write-NetFixLog -Context $Context -Level Warn -Message ('  缺失  ' + $d)
        }
    }
    foreach ($d in @('NetCfgx.dll','netshell.dll','nsi.dll')) {
        $p = Join-Path $env:SystemRoot ('System32\' + $d)
        if (Test-Path -LiteralPath $p) {
            $sig = Get-AuthenticodeSignature -LiteralPath $p -ErrorAction SilentlyContinue
            Write-NetFixLog -Context $Context -Level $(if ($sig.Status -eq 'Valid') { 'Ok' } else { 'Warn' }) -Message ('  签名 ' + $d.PadRight(16) + ' ' + $sig.Status)
        }
    }

    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Warn -Message '[DryRun] 跳过 sfc / DISM / 驱动重装。'
        return
    }

    if (-not $skipSfc) {
        Write-NetFixLog -Context $Context -Level Step -Message 'sfc /scannow (10~25 分钟)'
        if ($Context.Yes -or (Confirm-NetFix -Context $Context -Prompt '运行 sfc /scannow? 输入 Y 继续')) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $out = sfc.exe /scannow 2>&1 | Out-String
            $sw.Stop()
            Write-NetFixLog -Context $Context -Level Detail -Message $out.Trim()
            Write-NetFixLog -Context $Context -Level Info -Message ('耗时: ' + [int]$sw.Elapsed.TotalMinutes + ' 分钟')
            if ($out -match '未找到任何完整性冲突|did not find any integrity violations') {
                Write-NetFixLog -Context $Context -Level Ok -Message 'sfc: 未发现系统文件损坏。'
            } elseif ($out -match '已成功修复|successfully repaired') {
                Write-NetFixLog -Context $Context -Level Ok -Message 'sfc: 已修复系统文件，重启后再检查网卡。'
            } elseif ($out -match '无法修复|unable to fix') {
                Write-NetFixLog -Context $Context -Level Warn -Message 'sfc: 发现损坏但无法修复，建议 DISM 或就地升级修复安装。'
            }
        } else {
            Write-NetFixLog -Context $Context -Level Warn -Message '跳过 sfc。'
        }
    }

    if (-not $skipDism) {
        Write-NetFixLog -Context $Context -Level Step -Message 'DISM /RestoreHealth'
        if (-not (Test-NetFixInternet)) {
            Write-NetFixLog -Context $Context -Level Warn -Message '无互联网，DISM 无法从 Windows Update 取源，跳过。'
        } elseif ($Context.Yes -or (Confirm-NetFix -Context $Context -Prompt '运行 DISM (10~30 分钟)? 输入 Y 继续')) {
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $out = dism.exe /Online /Cleanup-Image /RestoreHealth 2>&1 | Out-String
            $sw.Stop()
            Write-NetFixLog -Context $Context -Level Detail -Message $out.Trim()
            Write-NetFixLog -Context $Context -Level Info -Message ('耗时: ' + [int]$sw.Elapsed.TotalMinutes + ' 分钟')
        } else {
            Write-NetFixLog -Context $Context -Level Warn -Message '跳过 DISM。'
        }
    }

    if (-not $skipDriver) {
        Write-NetFixLog -Context $Context -Level Step -Message '导出并重装 NET 驱动包'
        $infs = @(Get-NetFixNetInfs)
        if ($infs.Count -eq 0) {
            Write-NetFixLog -Context $Context -Level Warn -Message 'DriverStore 中没有发现 NET 类 INF，跳过。'
        } else {
            $drvDir = Join-Path $Context.RunDir 'drivers'
            if (-not (Test-Path -LiteralPath $drvDir)) { New-Item -ItemType Directory -Path $drvDir -Force | Out-Null }
            $usable = @()
            foreach ($i in $infs) {
                $r = pnputil.exe /export-driver $i.Inf "$drvDir" 2>&1 | Out-String
                Write-NetFixLog -Context $Context -Level Detail -Message ('  export ' + $i.Inf + ': ' + ($r.Trim() -replace "`r?`n", ' | '))
                $exported = @(Get-ChildItem -Path $drvDir -Recurse -Filter '*.inf' -ErrorAction SilentlyContinue)
                if ($exported.Count -gt 0) { $usable += $exported }
            }
            $usable = @($usable | Select-Object -Unique FullName)
            if ($usable.Count -eq 0) {
                Write-NetFixLog -Context $Context -Level Warn -Message '没有成功导出 INF，跳过重装。'
            } else {
                Write-NetFixLog -Context $Context -Level Info -Message ('将重装 ' + $usable.Count + ' 个 INF')
                if ($Context.Yes -or (Confirm-NetFix -Context $Context -Prompt '重装这些驱动? 输入 Y 继续')) {
                    foreach ($f in $usable) {
                        $r = pnputil.exe /add-driver "$($f.FullName)" /install 2>&1 | Out-String
                        Write-NetFixLog -Context $Context -Level Detail -Message ('  ' + $f.Name + ': ' + ($r.Trim() -replace "`r?`n", ' | '))
                    }
                    pnputil.exe /scan-devices 2>&1 | Out-Null
                    Start-Sleep -Seconds 10
                }
            }
        }
    }

    Write-NetFixLog -Context $Context -Level Step -Message '结果'
    $code56 = @(Get-NetFixCode56Devices)
    Write-NetFixLog -Context $Context -Level $(if ($code56.Count -eq 0) { 'Ok' } else { 'Warn' }) -Message ('Code 56 设备: ' + $code56.Count)
    $ups = @(Get-NetFixAdapters -IncludeHidden | Where-Object { $_.Status -eq 'Up' -and $_.InterfaceDescription -notmatch 'Loopback' })
    if ($ups.Count -gt 0) {
        foreach ($n in $ups) {
            foreach ($ip in (Get-NetFixIPv4 -Adapter $n)) {
                Write-NetFixLog -Context $Context -Level Ok -Message ('  UP: ' + $n.Name + ' -> ' + $ip.IPAddress)
            }
        }
    } else {
        Write-NetFixLog -Context $Context -Level Warn -Message '仍无 Up 网卡。'
    }
    Write-NetFixLog -Context $Context -Level Info -Message '若 sfc/DISM 未解决问题，最后方案是 Windows 就地升级修复安装（保留文件和程序）。'
}
