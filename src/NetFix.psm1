# NetFix v2 module loader (PowerShell 5.1 compatible)
$script:NetFixRoot = Split-Path -Parent $PSScriptRoot

$files = @(
    'module\10-Config.ps1',
    'module\20-Logging.ps1',
    'module\00-Preflight.ps1',
    'module\30-Network.ps1',
    'module\40-OpenSsh.ps1',
    'module\50-Journal.ps1',
    'module\60-ShellProtocol.ps1',
    'actions\faulty\10-Diagnose.ps1',
    'actions\faulty\20-NetClass.ps1',
    'actions\faulty\30-ReinstallNic.ps1',
    'actions\faulty\40-NetReset.ps1',
    'actions\faulty\50-RepairSystem.ps1',
    'actions\faulty\60-SetupSsh.ps1',
    'actions\faulty\61-FixSshService.ps1',
    'actions\faulty\62-SshTask.ps1',
    'actions\faulty\63-Fallback.ps1',
    'actions\faulty\70-BthLink.ps1',
    'actions\faulty\71-DirectServer.ps1',
    'actions\faulty\72-Tunnel.ps1',
    'actions\faulty\73-ShellServer.ps1',
    'actions\faulty\99-Rollback.ps1',
    'actions\helper\10-Probe.ps1',
    'actions\helper\20-Connect.ps1',
    'actions\helper\30-ShellClient.ps1'
)

foreach ($f in $files) {
    $p = Join-Path $PSScriptRoot $f
    if (-not (Test-Path -LiteralPath $p)) {
        throw "NetFix module file missing: $p"
    }
    . $p
}

Export-ModuleMember -Function *
