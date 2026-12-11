function Invoke-NetFixRollbackAction {
    param($Context, $Options)

    $keep = [bool](Get-NetFixSetting -Context $Context -Name 'KeepSSH' -Default $false)
    $legacy = [bool](Get-NetFixSetting -Context $Context -Name 'Legacy' -Default $false)
    $backup = [string](Get-NetFixSetting -Context $Context -Name 'BackupFile' -Default '')

    Invoke-NetFixRollback -Context $Context -KeepSSH:$keep -Legacy:$legacy -BackupFile $backup
}
