# Console + file logging. Every run has its own folder under out\runs.
function Write-NetFixLog {
    [CmdletBinding()]
    param(
        $Context,
        [ValidateSet('Info','Step','Ok','Warn','Error','Detail')][string]$Level = 'Info',
        [string]$Message = ''
    )

    $colors = @{
        Info   = 'Gray'
        Step   = 'Cyan'
        Ok     = 'Green'
        Warn   = 'Yellow'
        Error  = 'Red'
        Detail = 'DarkGray'
    }
    $color = $colors[$Level]

    if ($Level -eq 'Step') {
        Write-Host ''
        Write-Host ('== ' + $Message + ' ==') -ForegroundColor $color
    } elseif ($Level -eq 'Error') {
        Write-Host $Message -ForegroundColor $color
    } else {
        Write-Host $Message -ForegroundColor $color
    }

    if ($null -ne $Context -and $Context.LogPath) {
        $line = ('[{0}] [{1}] {2}' -f (Get-Date -Format 'HH:mm:ss'), $Level, $Message)
        try {
            [System.IO.File]::AppendAllText($Context.LogPath, $line + "`r`n", (New-Object System.Text.UTF8Encoding($false)))
        } catch { }
    }
}

# Secrets (passwords, tokens) are printed to the console but deliberately not
# written into the run log/transcript, which is meant to be copied around.
function Write-NetFixSecret {
    param([string]$Text)
    try { [Console]::WriteLine($Text) }
    catch { Write-Host $Text }
}

function Save-NetFixReport {
    param($Context, [string]$Name, [string[]]$Lines)
    if (-not $Context) { return $null }
    $dir = Join-Path $Context.RunDir 'reports'
    try {
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $safe = ($Name -replace '[^A-Za-z0-9._-]', '_')
        $path = Join-Path $dir ($safe + '.txt')
        [System.IO.File]::WriteAllText($path, (($Lines -join "`r`n") + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
        return $path
    } catch {
        Write-NetFixLog -Context $Context -Level Warn -Message ("报告写入失败: " + $_.Exception.Message)
        return $null
    }
}
