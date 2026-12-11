# NetFix config loading. No secrets belong in these files.
function Get-NetFixBuiltinConfig {
    [pscustomobject]@{
        linkNet                 = '192.168.137'
        linkOctet               = 2
        sshdPort                = 2222
        shellPort               = 4444
        remoteUser              = 'netfix'
        outputDir               = 'out'
        firewallScopeToLinkNet  = $true
        sshConnectTimeout       = 8
        relays                  = @('serveo.net', 'localhost.run')
        vendorOpenSshZip        = 'vendor\OpenSSH-Win64.zip'
        relaxSshPermissions     = $false
    }
}

function Merge-NetFixConfigObject {
    param($Base, $Overlay)
    if ($null -eq $Overlay) { return $Base }
    foreach ($p in $Overlay.PSObject.Properties) {
        $Base | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value -Force
    }
    return $Base
}

function Import-NetFixConfig {
    [CmdletBinding()]
    param([string]$Path = '')

    $cfg = Get-NetFixBuiltinConfig
    $root = Get-NetFixRoot

    $defaultPath = Join-Path $root 'config\netfix.default.json'
    if (Test-Path -LiteralPath $defaultPath) {
        try {
            $default = Get-Content -LiteralPath $defaultPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $cfg = Merge-NetFixConfigObject -Base $cfg -Overlay $default
        } catch {
            Write-Warning ("NetFix: cannot parse {0}: {1}" -f $defaultPath, $_.Exception.Message)
        }
    }

    $localPath = Join-Path $root 'config\netfix.local.json'
    if (Test-Path -LiteralPath $localPath) {
        try {
            $local = Get-Content -LiteralPath $localPath -Raw -Encoding UTF8 | ConvertFrom-Json
            $cfg = Merge-NetFixConfigObject -Base $cfg -Overlay $local
        } catch {
            Write-Warning ("NetFix: cannot parse {0}: {1}" -f $localPath, $_.Exception.Message)
        }
    }

    if ($Path) {
        $full = [System.IO.Path]::GetFullPath($Path)
        if (-not (Test-Path -LiteralPath $full)) { throw "Config file not found: $full" }
        $explicit = Get-Content -LiteralPath $full -Raw -Encoding UTF8 | ConvertFrom-Json
        $cfg = Merge-NetFixConfigObject -Base $cfg -Overlay $explicit
        $cfg | Add-Member -NotePropertyName configPath -NotePropertyValue $full -Force
    }

    # Normalize and validate the values we depend on.
    $cfg.sshdPort = [int]$cfg.sshdPort
    $cfg.shellPort = [int]$cfg.shellPort
    $cfg.linkOctet = [int]$cfg.linkOctet
    if ($cfg.linkNet -notmatch '^\d{1,3}(\.\d{1,3}){2}$') {
        throw "config.linkNet is invalid: $($cfg.linkNet)"
    }
    if ($cfg.remoteUser -notmatch '^[A-Za-z0-9._-]{1,20}$') {
        throw "config.remoteUser is invalid: $($cfg.remoteUser)"
    }
    return $cfg
}

function Get-NetFixSetting {
    param($Context, [string]$Name, $Default = $null)
    if ($null -ne $Context -and $Context.Options -and $Context.Options.ContainsKey($Name) -and $null -ne $Context.Options[$Name]) {
        return $Context.Options[$Name]
    }
    if ($null -ne $Context -and $Context.Config) {
        $p = $Context.Config.PSObject.Properties[$Name]
        if ($null -ne $p -and $null -ne $p.Value) { return $p.Value }
    }
    return $Default
}
