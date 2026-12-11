function Invoke-NetFixDirectServer {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '局域网直连命令通道（带令牌）'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'shellPort' -Default 4444))
    $token = [string](Get-NetFixSetting -Context $Context -Name 'Token' -Default '')
    if (-not $token) { $token = New-NetFixRandomToken }

    Write-NetFixLog -Context $Context -Level Step -Message '本机地址'
    Show-NetFixAddresses -Context $Context

    Write-NetFixLog -Context $Context -Level Step -Message '防火墙'
    $scopes = @(Get-NetFixLocalScopes)
    if ($scopes.Count -eq 0) {
        $scopes = @(Get-NetFixLinkScope -Context $Context)
        Write-NetFixLog -Context $Context -Level Warn -Message ('没有探测到本机可用网段，退回配置网段: ' + ($scopes -join ','))
    } else {
        Write-NetFixLog -Context $Context -Level Detail -Message ('允许的网段: ' + ($scopes -join ', '))
    }
    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 放行 TCP ' + $port + ' (scope=' + ($scopes -join ',') + ')')
        return
    }

    if (-not (Confirm-NetFix -Context $Context -Prompt '这会允许持有令牌的远端执行本机命令。确认启动? 输入 Y')) {
        Write-NetFixLog -Context $Context -Level Warn -Message '已取消。'
        return
    }

    New-NetFixFirewallRule -Context $Context -Name 'NetFix-Shell' -Port $port -Scope $scopes | Out-Null

    Write-NetFixSecret ''
    Write-NetFixSecret '  ================= 命令通道令牌（只显示一次） ================='
    Write-NetFixSecret ('  端口: ' + $port)
    Write-NetFixSecret ('  令牌: ' + $token)
    Write-NetFixSecret '  协助机命令示例:'
    Write-NetFixSecret ('    netfix.ps1 -Action shell-client -HostName <本机IP> -Port ' + $port + ' -Token ' + $token + ' -Command "hostname"')
    Write-NetFixSecret '  =============================================================='
    Write-NetFixSecret ''

    Write-NetFixLog -Context $Context -Level Warn -Message '通道会阻塞在本窗口；关闭窗口即停止监听。'
    Start-NetFixShellListener -Context $Context -Port $port -Token $token
}
