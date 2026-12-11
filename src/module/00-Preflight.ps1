# Core: paths, run folders, elevation, confirmations, random values.
function Get-NetFixRoot {
    if ($script:NetFixRoot) { return $script:NetFixRoot }
    return (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
}

function Get-NetFixTimestamp {
    return (Get-Date -Format 'yyyyMMdd_HHmmss')
}

function Test-NetFixAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $p = New-Object Security.Principal.WindowsPrincipal -ArgumentList $id
    return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-NetFixInteractive {
    if ($env:NETFIX_NO_PAUSE -eq '1') { return $false }
    return [Environment]::UserInteractive
}

function Resolve-NetFixOutputRoot {
    param($Config)

    $relative = 'out'
    if ($null -ne $Config -and $Config.outputDir) { $relative = [string]$Config.outputDir }

    $candidates = New-Object System.Collections.Generic.List[string]
    if ([System.IO.Path]::IsPathRooted($relative)) {
        $candidates.Add($relative)
    } else {
        $candidates.Add((Join-Path (Get-NetFixRoot) $relative))
    }
    $candidates.Add((Join-Path $env:ProgramData 'NetFix\out'))
    $candidates.Add((Join-Path $env:TEMP 'NetFix\out'))

    foreach ($c in $candidates) {
        try {
            if (-not (Test-Path -LiteralPath $c)) {
                New-Item -ItemType Directory -Path $c -Force -ErrorAction Stop | Out-Null
            }
            $probe = Join-Path $c ('.write_probe_' + [guid]::NewGuid().ToString('N'))
            [System.IO.File]::WriteAllText($probe, 'ok')
            Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
            return (Resolve-Path -LiteralPath $c).Path
        } catch { }
    }
    throw 'NetFix: no writable output directory (tried project out, ProgramData, TEMP).'
}

function Start-NetFixRun {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory=$true)][string]$ActionId,
        [string]$Role = 'faulty',
        [hashtable]$Options = @{},
        [string]$LauncherPath = ''
    )

    $configPath = ''
    if ($Options -and $Options.ContainsKey('Config')) { $configPath = [string]$Options['Config'] }
    $config = Import-NetFixConfig -Path $configPath
    $outputRoot = Resolve-NetFixOutputRoot -Config $config

    $runId = (Get-NetFixTimestamp) + '-' + [guid]::NewGuid().ToString('N').Substring(0, 4)
    $runDir = Join-Path (Join-Path $outputRoot 'runs') $runId
    New-Item -ItemType Directory -Path $runDir -Force | Out-Null

    $ctx = [pscustomobject]@{
        RunId          = $runId
        ActionId       = $ActionId
        Role           = $Role
        OutputRoot     = $outputRoot
        RunDir         = $runDir
        LogPath        = (Join-Path $runDir 'log.txt')
        TranscriptPath = (Join-Path $runDir 'transcript.txt')
        JournalPath    = (Join-Path $outputRoot 'journal.jsonl')
        Config         = $config
        Options        = $Options
        DryRun         = [bool]($Options -and $Options.ContainsKey('DryRun') -and $Options['DryRun'])
        Yes            = [bool]($Options -and $Options.ContainsKey('Yes') -and $Options['Yes'])
        Elevated       = (Test-NetFixAdmin)
        LauncherPath   = $LauncherPath
        Machine        = $env:COMPUTERNAME
        User           = $env:USERNAME
        Started        = (Get-Date)
    }

    $safeOptions = @{}
    if ($Options) {
        foreach ($k in $Options.Keys) {
            if ($k -eq 'Token') { $safeOptions[$k] = '***' }
            else { $safeOptions[$k] = $Options[$k] }
        }
    }
    $meta = [ordered]@{
        runId      = $ctx.RunId
        action     = $ActionId
        role       = $Role
        machine    = $ctx.Machine
        user       = $ctx.User
        elevated   = $ctx.Elevated
        dryRun     = $ctx.DryRun
        powershell = $PSVersionTable.PSVersion.ToString()
        started    = $ctx.Started.ToString('o')
        options    = $safeOptions
    }
    try {
        [System.IO.File]::WriteAllText(
            (Join-Path $runDir 'run.json'),
            (($meta | ConvertTo-Json -Depth 8) + "`r`n"),
            (New-Object System.Text.UTF8Encoding($false)))
    } catch { }

    try { Start-Transcript -Path $ctx.TranscriptPath -Force -ErrorAction Stop | Out-Null } catch { }

    return $ctx
}

function Complete-NetFixRun {
    param($Context, [string]$Result = 'finished')
    if (-not $Context) { return }
    try {
        $summary = ('[{0}] action={1} result={2} elapsed={3:n1}s' -f
            (Get-Date -Format 'o'), $Context.ActionId, $Result, ((Get-Date) - $Context.Started).TotalSeconds)
        [System.IO.File]::AppendAllText($Context.LogPath, $summary + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
    try { Stop-Transcript -ErrorAction SilentlyContinue | Out-Null } catch { }
    Write-Host ''
    Write-Host ('本次运行目录: ' + $Context.RunDir) -ForegroundColor DarkGray
}

function ConvertTo-NetFixQuotedArgument {
    param([string]$Value)
    return ('"' + ($Value -replace '"', '\"') + '"')
}

function Get-NetFixElevationArguments {
    param($Context, [string]$ActionId = '')
    if (-not $ActionId -and $Context) { $ActionId = $Context.ActionId }

    $parts = New-Object System.Collections.Generic.List[string]
    $parts.Add('-NoProfile')
    $parts.Add('-ExecutionPolicy')
    $parts.Add('Bypass')
    $parts.Add('-File')
    $parts.Add((ConvertTo-NetFixQuotedArgument $Context.LauncherPath))
    $parts.Add('-Action')
    $parts.Add((ConvertTo-NetFixQuotedArgument $ActionId))

    if ($Context.Options) {
        foreach ($k in $Context.Options.Keys) {
            if ($k -eq 'Config' -and -not $Context.Options[$k]) { continue }
            $v = $Context.Options[$k]
            if ($v -is [bool]) {
                if ($v) { $parts.Add('-' + $k) }
            } elseif ($v -is [System.Array]) {
                foreach ($x in $v) {
                    $parts.Add('-' + $k)
                    $parts.Add((ConvertTo-NetFixQuotedArgument ([string]$x)))
                }
            } elseif ($null -ne $v) {
                $parts.Add('-' + $k)
                $parts.Add((ConvertTo-NetFixQuotedArgument ([string]$v)))
            }
        }
    }

    # The elevated child must not pause; the parent console will pause once.
    $parts.Add('-NoPause')
    return ($parts -join ' ')
}

# Relaunch netfix.ps1 elevated with every option preserved. This fixes the old
# bug where -DryRun / -KeepSSH / -BackupFile were silently dropped on elevation.
function Assert-NetFixAdmin {
    param($Context, [string]$ActionId = '')

    if (Test-NetFixAdmin) { return $true }

    if (-not $Context -or -not $Context.LauncherPath) {
        Write-NetFixLog -Context $Context -Level Error -Message '需要管理员权限，但找不到启动脚本 netfix.ps1。请右键以管理员身份运行。'
        return $false
    }
    if (-not $ActionId) { $ActionId = $Context.ActionId }

    Write-NetFixLog -Context $Context -Level Warn -Message '需要管理员权限，正在请求提权（所有参数会一并保留）...'

    $argString = Get-NetFixElevationArguments -Context $Context -ActionId $ActionId
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argString -Wait -ErrorAction Stop | Out-Null
        return $false
    } catch {
        Write-NetFixLog -Context $Context -Level Error -Message ('提权失败: ' + $_.Exception.Message)
        Write-NetFixLog -Context $Context -Level Warn -Message '请右键 NetFix.cmd → 以管理员身份运行，或手动执行本动作。'
        return $false
    }
}

function Confirm-NetFix {
    param($Context, [string]$Prompt, [switch]$Strict)
    if ($Context -and $Context.Yes) { return $true }
    $answer = Read-Host $Prompt
    if ($Strict) { return ($answer -ceq 'YES') }
    return ($answer -match '^(?i:y|yes)$')
}

function New-NetFixRandomPassword {
    param([int]$Length = 20)
    $chars = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#%+=?'
    $bytes = New-Object byte[] $Length
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $sb = New-Object System.Text.StringBuilder
    foreach ($b in $bytes) {
        [void]$sb.Append($chars[$b % $chars.Length])
    }
    return $sb.ToString()
}

function New-NetFixRandomToken {
    param([int]$Bytes = 24)
    $buf = New-Object byte[] $Bytes
    $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
    try { $rng.GetBytes($buf) } finally { $rng.Dispose() }
    return (($buf | ForEach-Object { $_.ToString('x2') }) -join '')
}

function Write-NetFixHeader {
    param($Context, [string]$Title)
    Write-Host ''
    Write-Host '################################################################' -ForegroundColor Cyan
    Write-Host ('  NetFix v2 - ' + $Title) -ForegroundColor Cyan
    Write-Host ('  ' + (Get-Date) + '   机器: ' + $env:COMPUTERNAME + '   管理员: ' + (Test-NetFixAdmin)) -ForegroundColor DarkGray
    if ($Context -and $Context.DryRun) {
        Write-Host '  [DryRun] 只显示将要执行的操作，不修改系统' -ForegroundColor Yellow
    }
    Write-Host '################################################################' -ForegroundColor Cyan
}
