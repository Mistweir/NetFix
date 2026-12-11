# Token-authenticated shell transport used by DirectServer / ShellServer.
# The old tools executed any command from any host on 0.0.0.0 with no auth.
function Get-NetFixHmac {
    param([string]$Token, [string]$Text)
    $key = [System.Text.Encoding]::UTF8.GetBytes([string]$Token)
    $hmac = [System.Security.Cryptography.HMACSHA256]::Create()
    try {
        $hmac.Key = $key
        $mac = $hmac.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text))
        return (($mac | ForEach-Object { $_.ToString('x2') }) -join '')
    } finally {
        $hmac.Dispose()
    }
}

function Test-NetFixHmac {
    param([string]$Token, [string]$Text, [string]$Mac)
    $expect = Get-NetFixHmac -Token $Token -Text $Text
    if (-not $Mac -or $Mac.Length -ne $expect.Length) { return $false }
    $diff = 0
    for ($i = 0; $i -lt $expect.Length; $i++) {
        $diff = $diff -bor ([int][char]$expect[$i] -bxor [int][char]$Mac[$i])
    }
    return ($diff -eq 0)
}

function ConvertTo-NetFixFrame {
    param([string]$Command, [string]$Token)
    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($Command))
    $mac = Get-NetFixHmac -Token $Token -Text $b64
    return ($b64 + '.' + $mac + "`n")
}

function ConvertFrom-NetFixFrame {
    param([string]$Line, [string]$Token)
    if ([string]::IsNullOrWhiteSpace($Line)) { return $null }
    $idx = $Line.LastIndexOf('.')
    if ($idx -le 0) { return $null }
    $b64 = $Line.Substring(0, $idx)
    $mac = $Line.Substring($idx + 1)
    if (-not (Test-NetFixHmac -Token $Token -Text $b64 -Mac $mac)) { return $null }
    try {
        return [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($b64))
    } catch {
        return $null
    }
}

function Read-NetFixAsciiLine {
    param($Stream, [int]$MaxBytes = 1048576)
    $sb = New-Object System.Text.StringBuilder
    $one = New-Object byte[] 1
    $count = 0
    while ($true) {
        $n = $Stream.Read($one, 0, 1)
        if ($n -le 0) { break }
        $count++
        if ($count -gt $MaxBytes) { return $null }
        $c = $one[0]
        if ($c -eq 10) { break }
        if ($c -eq 13) { continue }
        [void]$sb.Append([char]$c)
    }
    return $sb.ToString()
}

function Write-NetFixAsciiLine {
    param($Stream, [string]$Text)
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($Text + "`n")
    $Stream.Write($bytes, 0, $bytes.Length)
    $Stream.Flush()
}

function Start-NetFixShellListener {
    param(
        $Context,
        [int]$Port = 4444,
        [string]$BindAddress = '0.0.0.0',
        [string]$Token = '',
        [int]$MaxOutputBytes = 2097152
    )

    if (-not $Token) {
        $Token = New-NetFixRandomToken
    }

    $busy = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue
    if ($busy) {
        Write-NetFixLog -Context $Context -Level Error -Message ('端口 ' + $Port + ' 已被 PID=' + (($busy | ForEach-Object { $_.OwningProcess }) -join ',') + ' 占用，不自动结束它。')
        return
    }

    $ip = [System.Net.IPAddress]::Any
    if ($BindAddress -and $BindAddress -notin @('0.0.0.0','*','Any')) {
        try { $ip = [System.Net.IPAddress]::Parse($BindAddress) } catch { $ip = [System.Net.IPAddress]::Any }
    }

    $listener = New-Object System.Net.Sockets.TcpListener -ArgumentList $ip, $Port
    $listener.Start()
    Write-NetFixLog -Context $Context -Level Ok -Message ('已在 ' + $BindAddress + ':' + $Port + ' 监听')
    Write-NetFixLog -Context $Context -Level Info -Message '命令通道已启用 HMAC 令牌校验；没有令牌的人无法执行命令。'

    try {
        while ($true) {
            $client = $null
            try {
                $client = $listener.AcceptTcpClient()
                $client.ReceiveTimeout = 15000
                $client.SendTimeout = 15000
                $stream = $client.GetStream()
                $stream.ReadTimeout = 15000
                $stream.WriteTimeout = 15000

                $line = Read-NetFixAsciiLine -Stream $stream
                $cmd = ConvertFrom-NetFixFrame -Line $line -Token $Token
                if ($null -eq $cmd) {
                    Write-NetFixLog -Context $Context -Level Warn -Message ('拒绝来自 ' + $client.Client.RemoteEndPoint + ' 的请求：令牌无效')
                    Write-NetFixAsciiLine -Stream $stream -Text ([Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes('ERR: authentication failed')))
                } else {
                    Write-NetFixLog -Context $Context -Level Info -Message ('[CMD] ' + $cmd)
                    $result = ''
                    try {
                        $result = (Invoke-Expression $cmd 2>&1 | Out-String)
                    } catch {
                        $result = 'EXCEPTION: ' + $_.Exception.Message
                    }
                    if ($null -eq $result) { $result = '' }
                    if ($result.Length -gt $MaxOutputBytes) {
                        $result = $result.Substring(0, $MaxOutputBytes) + "`r`n[truncated by NetFix]"
                    }
                    $b64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($result))
                    Write-NetFixAsciiLine -Stream $stream -Text $b64
                    $preview = ($result.Trim() -replace "`r?`n", ' | ')
                    if ($preview.Length -gt 120) { $preview = $preview.Substring(0, 120) + '...' }
                    Write-NetFixLog -Context $Context -Level Detail -Message ('[OUT] ' + $preview)
                }
            } catch {
                Write-NetFixLog -Context $Context -Level Warn -Message ('连接处理失败: ' + $_.Exception.Message)
            } finally {
                if ($client) { try { $client.Close() } catch { } }
            }
        }
    } finally {
        try { $listener.Stop() } catch { }
        Write-NetFixLog -Context $Context -Level Info -Message '命令通道已停止。'
    }
}

function Send-NetFixRemoteCommand {
    param(
        [string]$HostName,
        [int]$Port,
        [string]$Token,
        [string]$Command,
        [int]$TimeoutSec = 120,
        [int]$ConnectTimeoutSec = 10
    )

    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($HostName, $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne([TimeSpan]::FromSeconds($ConnectTimeoutSec), $false)) {
            return '[CONNECT TIMEOUT]'
        }
        $client.EndConnect($iar)
        $client.ReceiveTimeout = $TimeoutSec * 1000
        $client.SendTimeout = 15000
        $stream = $client.GetStream()
        $stream.ReadTimeout = $TimeoutSec * 1000
        $stream.WriteTimeout = 15000

        $frame = ConvertTo-NetFixFrame -Command $Command -Token $Token
        $bytes = [System.Text.Encoding]::ASCII.GetBytes($frame)
        $stream.Write($bytes, 0, $bytes.Length)
        $stream.Flush()

        $line = Read-NetFixAsciiLine -Stream $stream -MaxBytes 8388608
        if ([string]::IsNullOrWhiteSpace($line)) { return '[NO RESPONSE]' }
        try {
            return [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($line))
        } catch {
            return ('[DECODE FAILED] raw=' + $line)
        }
    } catch {
        return ('[FAILED] ' + $_.Exception.Message)
    } finally {
        try { $client.Close() } catch { }
    }
}
