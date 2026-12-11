function Invoke-NetFixShellServer {
    param($Context, $Options)

    Write-NetFixHeader -Context $Context -Title '命令通道服务端 (可选公网隧道)'
    if (-not $Context.DryRun -and -not (Assert-NetFixAdmin -Context $Context)) { return }

    $port = [int](Get-NetFixSetting -Context $Context -Name 'Port' -Default (Get-NetFixSetting -Context $Context -Name 'shellPort' -Default 4444))
    $token = [string](Get-NetFixSetting -Context $Context -Name 'Token' -Default '')
    if (-not $token) { $token = New-NetFixRandomToken }
    $relay = [string](Get-NetFixSetting -Context $Context -Name 'Relay' -Default '')

    Show-NetFixAddresses -Context $Context

    if ($Context.DryRun) {
        Write-NetFixLog -Context $Context -Level Detail -Message ('[DryRun] 启动监听' + $(if ($relay) { ' + 隧道 ' + $relay } else { '（仅局域网）' }))
        return
    }

    if (-not (Confirm-NetFix -Context $Context -Prompt '这会允许持有令牌的远端执行本机命令。确认启动? 输入 Y')) {
        Write-NetFixLog -Context $Context -Level Warn -Message '已取消。'
        return
    }

    $scopes = @(Get-NetFixLocalScopes)
    if ($scopes.Count -eq 0) { $scopes = @(Get-NetFixLinkScope -Context $Context) }
    Write-NetFixLog -Context $Context -Level Detail -Message ('防火墙允许网段: ' + ($scopes -join ', '))
    New-NetFixFirewallRule -Context $Context -Name 'NetFix-Shell' -Port $port -Scope $scopes | Out-Null

    $tunnelProc = $null
    $publicHost = ''
    $publicPort = ''
    if ($relay) {
        $os = Resolve-NetFixOpenSsh
        if (-not $os.SshFound) {
            Write-NetFixLog -Context $Context -Level Warn -Message '找不到 ssh.exe，跳过隧道，只开局域网监听。'
        } elseif (-not (Test-NetFixInternet)) {
            Write-NetFixLog -Context $Context -Level Warn -Message '无互联网，跳过隧道，只开局域网监听。'
        } else {
            $hostName = $relay
            $relayPort = 22
            if ($hostName -match '^([^:]+):(\d+)$') { $hostName = $matches[1]; $relayPort = [int]$matches[2] }
            $logOut = Join-Path $Context.RunDir 'shell_tunnel_out.txt'
            $logErr = Join-Path $Context.RunDir 'shell_tunnel_err.txt'
            $sshArgs = @(
                '-o','StrictHostKeyChecking=no','-o','UserKnownHostsFile=NUL',
                '-o','ServerAliveInterval=30','-o','ServerAliveCountMax=3',
                '-o','ConnectTimeout=20','-o','ExitOnForwardFailure=yes',
                '-p', [string]$relayPort, '-R', ('0:127.0.0.1:' + $port), $hostName
            )
            try {
                $tunnelProc = Start-Process -FilePath $os.Ssh -ArgumentList $sshArgs `
                    -RedirectStandardOutput $logOut -RedirectStandardError $logErr `
                    -PassThru -WindowStyle Hidden -ErrorAction Stop
                for ($i = 0; $i -lt 12; $i++) {
                    Start-Sleep -Seconds 2
                    if ($tunnelProc.HasExited) { break }
                    $all = ''
                    try { $all += (Get-Content -LiteralPath $logOut -Raw -ErrorAction SilentlyContinue) } catch { }
                    try { $all += "`n" + (Get-Content -LiteralPath $logErr -Raw -ErrorAction SilentlyContinue) } catch { }
                    if ($all -match 'Allocated port\s+(\d+)') { $publicPort = $matches[1] }
                    if ($all -match 'tcp://([A-Za-z0-9\.\-]+):(\d+)') { $publicHost = $matches[1]; $publicPort = $matches[2] }
                    if ($publicPort) { break }
                }
            } catch {
                Write-NetFixLog -Context $Context -Level Warn -Message ('隧道启动失败: ' + $_.Exception.Message)
            }
        }
    }

    try {
        Write-NetFixSecret ''
        Write-NetFixSecret '  ================= 命令通道令牌（只显示一次） ================='
        Write-NetFixSecret ('  本地端口: ' + $port)
        if ($publicPort) {
            Write-NetFixSecret ('  公网地址: ' + $(if ($publicHost) { $publicHost } else { $relay }) + ':' + $publicPort)
        }
        Write-NetFixSecret ('  令牌    : ' + $token)
        Write-NetFixSecret '  协助机命令示例:'
        Write-NetFixSecret ('    netfix.ps1 -Action shell-client -HostName <地址> -Port ' + $(if ($publicPort) { $publicPort } else { $port }) + ' -Token ' + $token + ' -Command "hostname"')
        Write-NetFixSecret '  =============================================================='
        Write-NetFixSecret ''
        Write-NetFixLog -Context $Context -Level Warn -Message '保持本窗口打开；关闭即停止监听和隧道。'

        Start-NetFixShellListener -Context $Context -Port $port -Token $token
    } finally {
        if ($tunnelProc -and -not $tunnelProc.HasExited) {
            Stop-Process -Id $tunnelProc.Id -Force -ErrorAction SilentlyContinue
            Write-NetFixLog -Context $Context -Level Info -Message '隧道已关闭。'
        }
    }
}
