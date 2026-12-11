function Invoke-NetFixShellClient {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '协助机：命令通道客户端'
    $target = [string](Get-NetFixSetting -Context $Context -Name 'HostName' -Default (Get-NetFixSetting -Context $Context -Name 'Target' -Default ''))
    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'shellPort' -Default 4444))
    $token = [string](Get-NetFixSetting -Context $Context -Name 'Token' -Default '')
    $commands = Get-NetFixSetting -Context $Context -Name 'Command' -Default $null
    $commandFile = [string](Get-NetFixSetting -Context $Context -Name 'CommandFile' -Default '')

    if (-not $target) {
        if (Test-NetFixInteractive) { $target = Read-Host '故障机地址/IP' }
        if (-not $target) { Write-NetFixLog -Context $Context -Level Error -Message '缺少 -HostName。'; return }
    }
    if (-not $token) {
        if (Test-NetFixInteractive) { $token = Read-Host '命令通道令牌' }
        if (-not $token) { Write-NetFixLog -Context $Context -Level Error -Message '缺少 -Token。'; return }
    }

    if ($commandFile) {
        if (-not (Test-Path -LiteralPath $commandFile)) {
            Write-NetFixLog -Context $Context -Level Error -Message ('命令文件不存在: ' + $commandFile)
            return
        }
        $commands = @(Get-Content -LiteralPath $commandFile -Encoding UTF8 | Where-Object { $_.Trim() -ne '' })
    }
    if (-not $commands) {
        $default = 'hostname; Get-NetAdapter | Format-Table Name,Status,MediaConnectionState'
        if (Test-NetFixInteractive) {
            $one = Read-Host ('要执行的命令（回车使用默认: ' + $default + '）')
            if ($one) { $commands = @($one) } else { $commands = @($default) }
        } else {
            $commands = @($default)
        }
    }
    if ($commands -isnot [Array]) { $commands = @($commands) }

    $tcp = Test-NetFixTcp -HostName $target -Port $port -TimeoutMs 5000
    if (-not $tcp.Ok) {
        Write-NetFixLog -Context $Context -Level Error -Message ('TCP ' + $port + ' 不通: ' + $tcp.Error)
        return
    }

    Write-NetFixLog -Context $Context -Level Info -Message ('目标 ' + $target + ':' + $port + '   共 ' + $commands.Count + ' 条命令')
    foreach ($c in $commands) {
        Write-NetFixLog -Context $Context -Level Step -Message ('命令: ' + $c)
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $out = Send-NetFixRemoteCommand -HostName $target -Port $port -Token $token -Command $c -TimeoutSec 120
        $sw.Stop()
        Write-NetFixLog -Context $Context -Level Detail -Message ('耗时: ' + [math]::Round($sw.Elapsed.TotalSeconds, 1) + 's')
        Write-NetFixLog -Context $Context -Level Info -Message $out
    }
}
