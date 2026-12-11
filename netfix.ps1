#requires -Version 5.1
<#
    NetFix v2 entry point.
    Double-click NetFix.cmd for the menu, or run:
      netfix.ps1 -Action diagnose
      netfix.ps1 -Action setup-ssh -Port 2222
      netfix.ps1 -Action rollback -Yes
#>
[CmdletBinding()]
param(
    [string]$Action,
    [switch]$Menu,
    [switch]$List,
    [switch]$Help,
    [ValidateSet('faulty','helper','all')][string]$Role = 'all',
    [int]$Port = 0,
    [string]$User = '',
    [string]$Target = '',
    [string]$LinkNet = '',
    [int]$Octet = 0,
    [string]$Stage = '',
    [string]$BackupFile = '',
    [switch]$KeepSSH,
    [string]$Token = '',
    [switch]$DryRun,
    [switch]$Yes,
    [switch]$NoPause,
    [switch]$NoIPChange,
    [switch]$SkipSSH,
    [string]$PubKeyPath = '',
    [string]$Config = '',
    [string]$HostName = '',
    [string[]]$Command = @(),
    [string]$CommandFile = '',
    [string]$Relay = '',
    [string]$KeyPath = '',
    [switch]$RelaxPermissions,
    [switch]$KeyOnly,
    [switch]$AllowSmbFallback,
    [switch]$ForceStatic,
    [switch]$ResetPassword,
    [switch]$SkipSFC,
    [switch]$SkipDISM,
    [switch]$SkipDriver,
    [switch]$Legacy
)

$ErrorActionPreference = 'Stop'
$script:ExitCode = 0

Import-Module (Join-Path $PSScriptRoot 'src\NetFix.psd1') -Force -DisableNameChecking

$manifestPath = Join-Path $PSScriptRoot 'src\actions\actions.psd1'
$manifest = Import-PowerShellDataFile -LiteralPath $manifestPath
$allActions = @($manifest.Actions)

function Get-RiskTag {
    param([string]$Risk)
    switch ($Risk) {
        'read'        { return '[只读]' }
        'repair'      { return '[修复]' }
        'destructive' { return '[破坏性]' }
        'transport'   { return '[通道]' }
        default       { return '[?]' }
    }
}

function Get-RoleTag {
    param([string]$R)
    if ($R -eq 'helper') { return '协助机' }
    return '故障机'
}

function Show-NetFixActionList {
    param($Actions)
    Write-Host ''
    Write-Host 'NetFix 动作列表' -ForegroundColor Cyan
    Write-Host '----------------------------------------------------------------' -ForegroundColor DarkGray
    foreach ($g in ($Actions | Group-Object Scenario)) {
        Write-Host ('  ' + $g.Name) -ForegroundColor Yellow
        foreach ($a in $g.Group) {
            Write-Host ('    ' + $a.Id.PadRight(18) + (Get-RiskTag $a.Risk).PadRight(8) + '[' + (Get-RoleTag $a.Role) + ']  ' + $a.Title)
        }
    }
    Write-Host '----------------------------------------------------------------' -ForegroundColor DarkGray
    Write-Host '用法: netfix.ps1 -Action <id> [-DryRun] [-Yes] [参数...]' -ForegroundColor DarkGray
}

function Show-NetFixMenu {
    param($Actions)

    $list = @($Actions)
    Write-Host ''
    Write-Host '################################################################' -ForegroundColor Cyan
    Write-Host '  NetFix v2 - Windows 网络急救工具' -ForegroundColor Cyan
    Write-Host '  先选动作，再按提示操作。破坏性动作会二次确认。' -ForegroundColor DarkGray
    Write-Host '################################################################' -ForegroundColor Cyan

    $n = 0
    foreach ($g in ($list | Group-Object Scenario)) {
        Write-Host ''
        Write-Host ('  ' + $g.Name) -ForegroundColor Yellow
        foreach ($a in $g.Group) {
            $n++
            Write-Host ('   {0,2}) {1} {2}  {3}' -f $n, (Get-RiskTag $a.Risk), $a.Id.PadRight(16), $a.Title)
        }
    }
    Write-Host ''
    Write-Host '   q) 退出' -ForegroundColor DarkGray

    $sel = Read-Host '输入编号或动作 id'
    if (-not $sel -or $sel -eq 'q') { return $null }
    if ($sel -match '^\d+$') {
        $idx = [int]$sel
        if ($idx -ge 1 -and $idx -le $list.Count) { return $list[$idx - 1] }
        Write-Host '编号无效。' -ForegroundColor Red
        return $null
    }
    $a = $list | Where-Object { $_.Id -eq $sel } | Select-Object -First 1
    if (-not $a) { Write-Host '动作 id 无效。' -ForegroundColor Red }
    return $a
}

function Build-NetFixOptions {
    param($Bound)
    $names = @(
        'Port','User','Target','LinkNet','Octet','Stage','BackupFile','KeepSSH','Token',
        'DryRun','Yes','NoIPChange','SkipSSH','PubKeyPath','Config','HostName','Command',
        'CommandFile','Relay','KeyPath','RelaxPermissions','KeyOnly','AllowSmbFallback',
        'ForceStatic','ResetPassword','SkipSFC','SkipDISM','SkipDriver','Legacy'
    )
    $opts = @{}
    foreach ($name in $names) {
        if (-not $Bound.ContainsKey($name)) { continue }
        $v = $Bound[$name]
        if ($v -is [System.Management.Automation.SwitchParameter]) {
            if ($v.IsPresent) { $opts[$name] = $true }
            continue
        }
        if ($v -is [System.Array]) {
            if ($v.Count -gt 0) { $opts[$name] = $v }
            continue
        }
        if ($name -in @('Port','Octet') -and [int]$v -le 0) { continue }
        if ($null -ne $v -and [string]$v -ne '') { $opts[$name] = $v }
    }
    return $opts
}

if ($Help) {
    Show-NetFixActionList -Actions $allActions
    exit 0
}
if ($List) {
    Show-NetFixActionList -Actions $allActions
    exit 0
}

$roleFiltered = @($allActions | Where-Object { $Role -eq 'all' -or $_.Role -eq $Role })

if (-not $Action) {
    if ($Menu -or (Test-NetFixInteractive)) {
        $picked = Show-NetFixMenu -Actions $roleFiltered
        if (-not $picked) { exit 0 }
        $Action = $picked.Id
    } else {
        Show-NetFixActionList -Actions $roleFiltered
        Write-Host ''
        Write-Host '缺少 -Action（非交互模式）。' -ForegroundColor Red
        exit 2
    }
}

$selected = $allActions | Where-Object { $_.Id -eq $Action } | Select-Object -First 1
if (-not $selected) {
    Write-Host ('未知动作: ' + $Action) -ForegroundColor Red
    Show-NetFixActionList -Actions $roleFiltered
    exit 2
}

$options = Build-NetFixOptions -Bound $PSBoundParameters
$ctx = $null
try {
    $ctx = Start-NetFixRun -ActionId $selected.Id -Role $selected.Role -Options $options -LauncherPath $PSCommandPath

    Write-Host ''
    Write-Host ('动作: ' + $selected.Id + '  ' + $selected.Title) -ForegroundColor Cyan
    if ($selected.Risk -eq 'destructive') {
        Write-Host '注意：这是破坏性动作，默认会要求输入 YES。' -ForegroundColor Yellow
    }

    $fn = Get-Command -Name $selected.Function -ErrorAction SilentlyContinue
    if (-not $fn) {
        throw ('动作函数不存在: ' + $selected.Function)
    }
    & $selected.Function -Context $ctx -Options $options
} catch {
    $script:ExitCode = 1
    if ($ctx) {
        Write-NetFixLog -Context $ctx -Level Error -Message ('动作失败: ' + $_.Exception.Message)
        Write-NetFixLog -Context $ctx -Level Detail -Message $_.ScriptStackTrace
    } else {
        Write-Host ('动作失败: ' + $_.Exception.Message) -ForegroundColor Red
    }
} finally {
    if ($ctx) { Complete-NetFixRun -Context $ctx -Result $(if ($script:ExitCode -eq 0) { 'finished' } else { 'error' }) }
}

if ((Test-NetFixInteractive) -and -not $NoPause) {
    Write-Host ''
    Read-Host '按回车关闭' | Out-Null
}
exit $script:ExitCode
