#requires -Version 5.1
<#
    NetFix self-tests. No Pester dependency; exits non-zero on failure.
    Run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\Invoke-Tests.ps1
#>
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $root 'src\NetFix.psd1') -Force -DisableNameChecking

$script:Pass = 0
$script:Fail = 0

function Test-Case {
    param([string]$Name, [scriptblock]$Body)
    try {
        & $Body
        $script:Pass++
        Write-Host ('PASS  ' + $Name) -ForegroundColor Green
    } catch {
        $script:Fail++
        Write-Host ('FAIL  ' + $Name + ' -> ' + $_.Exception.Message) -ForegroundColor Red
    }
}

function Assert-True {
    param($Condition, [string]$Message = 'assertion failed')
    if (-not $Condition) { throw $Message }
}

function Assert-Equal {
    param($Expected, $Actual, [string]$Message = '')
    if ("$Expected" -ne "$Actual") {
        throw ('expected [' + $Expected + '] actual [' + $Actual + '] ' + $Message)
    }
}

Test-Case 'All PowerShell files parse' {
    $files = Get-ChildItem -Path (Join-Path $root 'src'), (Join-Path $root 'tests'), (Join-Path $root 'tools') -Recurse -Include *.ps1,*.psm1,*.psd1 -ErrorAction SilentlyContinue
    $files += Get-Item (Join-Path $root 'netfix.ps1')
    foreach ($f in $files) {
        $tokens = $null; $errors = $null
        [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
        if ($errors -and $errors.Count) {
            throw ($f.Name + ': line ' + $errors[0].Extent.StartLineNumber + ' ' + $errors[0].Message)
        }
    }
}

Test-Case 'PowerShell files are UTF-8 with BOM (PS 5.1 requirement)' {
    $files = Get-ChildItem -Path (Join-Path $root 'src'), (Join-Path $root 'tests'), (Join-Path $root 'tools') -Recurse -Include *.ps1,*.psm1,*.psd1 -ErrorAction SilentlyContinue
    $files += Get-Item (Join-Path $root 'netfix.ps1')
    foreach ($f in $files) {
        $b = [System.IO.File]::ReadAllBytes($f.FullName)
        if ($b.Length -lt 3 -or $b[0] -ne 0xEF -or $b[1] -ne 0xBB -or $b[2] -ne 0xBF) {
            throw ($f.FullName + ' has no UTF-8 BOM')
        }
    }
}

Test-Case 'Action manifest functions exist' {
    $m = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'src\actions\actions.psd1')
    Assert-True ($m.Actions.Count -ge 15) ('action count=' + $m.Actions.Count)
    foreach ($a in $m.Actions) {
        Assert-True ([bool](Get-Command -Name $a.Function -ErrorAction SilentlyContinue)) ('missing function ' + $a.Function)
    }
}

Test-Case 'Config loads with defaults' {
    $c = Import-NetFixConfig
    Assert-Equal 2222 $c.sshdPort
    Assert-Equal 4444 $c.shellPort
    Assert-Equal '192.168.137' $c.linkNet
    Assert-Equal 'netfix' $c.remoteUser
}

Test-Case 'Option overrides config' {
    $c = Import-NetFixConfig
    $ctx = [pscustomobject]@{ Options = @{ Port = 2299 }; Config = $c }
    Assert-Equal 2299 (Get-NetFixSetting -Context $ctx -Name 'Port' -Default 2222)
    Assert-Equal 2222 (Get-NetFixSetting -Context $ctx -Name 'sshdPort' -Default 2222)
}

Test-Case 'CIDR calculation' {
    Assert-Equal '192.168.137.0/24' (Get-NetFixCidrFromAddress -IPAddress '192.168.137.42' -PrefixLength 24)
    Assert-Equal '10.95.218.0/24' (Get-NetFixCidrFromAddress -IPAddress '10.95.218.143' -PrefixLength 24)
    Assert-Equal '192.168.0.0/16' (Get-NetFixCidrFromAddress -IPAddress '192.168.5.7' -PrefixLength 16)
    Assert-Equal '0.0.0.0/0' (Get-NetFixCidrFromAddress -IPAddress '8.8.8.8' -PrefixLength 0)
}

Test-Case 'HMAC frame round-trip and tamper rejection' {
    $token = 'unit-test-token'
    $frame = (ConvertTo-NetFixFrame -Command 'echo 测试' -Token $token).Trim()
    Assert-Equal 'echo 测试' (ConvertFrom-NetFixFrame -Line $frame -Token $token)
    Assert-True ($null -eq (ConvertFrom-NetFixFrame -Line $frame -Token 'wrong-token')) 'wrong token was accepted'
    Assert-True ($null -eq (ConvertFrom-NetFixFrame -Line ($frame + 'x') -Token $token)) 'tampered frame was accepted'
}

Test-Case 'Random password/token shape' {
    $p1 = New-NetFixRandomPassword -Length 20
    $p2 = New-NetFixRandomPassword -Length 20
    Assert-Equal 20 $p1.Length
    Assert-True ($p1 -ne $p2) 'passwords repeated'
    $t = New-NetFixRandomToken
    Assert-Equal 48 $t.Length
    Assert-True ($t -match '^[0-9a-f]+$') 'token is not hex'
}

Test-Case 'Journal append/read' {
    $tmp = Join-Path $env:TEMP ('NetFixTests_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        $ctx = [pscustomobject]@{
            RunId = 'test-run'; ActionId = 'test'; RunDir = $tmp
            JournalPath = (Join-Path $tmp 'journal.jsonl')
            LogPath = (Join-Path $tmp 'log.txt')
            OutputRoot = $tmp
            Config = (Import-NetFixConfig)
            Options = @{}
            DryRun = $true; Yes = $true; Machine = 'test'
        }
        Add-NetFixJournal -Context $ctx -Type 'firewall' -Name 'NetFix-Test' -Data @{ name = 'NetFix-Test' } -Note 'unit'
        Add-NetFixJournal -Context $ctx -Type 'registry-import' -Name 'HKLM\Test' -Data @{ file = 'x.reg' } -Note 'unit'
        $entries = @(Get-NetFixJournal -Context $ctx)
        Assert-Equal 2 $entries.Count
        Assert-Equal 'firewall' $entries[0].type
        Assert-Equal 'registry-import' $entries[1].type
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-Case 'Ethernet classifier never returns Wi-Fi/Bluetooth/virtual adapters' {
    $eth = @(Get-NetFixEthernetAdapters)
    foreach ($a in $eth) {
        Assert-True ($a.InterfaceDescription -notmatch 'Wi-Fi|Wireless|WLAN|802\.11|Bluetooth|VMnet|VirtualBox|Hyper-V') ('bad classification: ' + $a.InterfaceDescription)
    }
}

Test-Case 'OpenSSH resolver returns a complete object' {
    $os = Resolve-NetFixOpenSsh
    foreach ($p in @('Sshd','Ssh','Keygen','SshdFound','SshFound','KeygenFound','SystemComponent')) {
        Assert-True ($null -ne $os.PSObject.Properties[$p]) ('missing property ' + $p)
    }
}

Test-Case 'No legacy hard-coded password in source' {
    $hits = Get-ChildItem -Path (Join-Path $root 'src') -Recurse -Include *.ps1,*.psm1 |
        Select-String -Pattern 'Fix@2026#Net' -SimpleMatch
    Assert-True (-not $hits) 'legacy password still present'
}

Test-Case 'Quote helper' {
    Assert-Equal '"a b"' (ConvertTo-NetFixQuotedArgument 'a b')
}

Test-Case 'NET driver enumeration does not throw' {
    $infs = @(Get-NetFixNetInfs)
    Assert-True ($null -ne $infs)
}

Test-Case 'Elevation rebuilds every bound option' {
    $ctx = [pscustomobject]@{
        LauncherPath = 'C:\Program Files\NetFix\netfix.ps1'
        ActionId     = 'netclass'
        Options      = @{
            DryRun     = $true
            Yes        = $true
            KeepSSH    = $true
            Port       = 2299
            Stage      = 'rebuild'
            BackupFile = 'D:\a b\NetClass_backup.reg'
            Config     = 'D:\a b\netfix.local.json'
        }
    }
    $s = Get-NetFixElevationArguments -Context $ctx
    foreach ($expected in @('-DryRun', '-Yes', '-KeepSSH', '-Port "2299"', '-Stage "rebuild"', 'NetClass_backup.reg', 'netfix.local.json', 'netfix.ps1', '-NoPause')) {
        Assert-True ($s -like ('*' + $expected + '*')) ('missing ' + $expected + ' in: ' + $s)
    }
}

Test-Case 'run.json never stores the shell token' {
    $ctx = $null
    try {
        $ctx = Start-NetFixRun -ActionId 'test-token' -Options @{ Token = 'secret-token-value'; DryRun = $true } -LauncherPath 'C:\NetFix\netfix.ps1'
        $raw = Get-Content -LiteralPath (Join-Path $ctx.RunDir 'run.json') -Raw -Encoding UTF8
        Assert-True (-not ($raw -match 'secret-token-value')) 'token leaked into run.json'
        $meta = $raw | ConvertFrom-Json
        Assert-Equal '***' $meta.options.Token
    } finally {
        if ($ctx) {
            Complete-NetFixRun -Context $ctx
            Remove-Item -LiteralPath $ctx.RunDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

Test-Case 'Action manifest schema and unique ids' {
    $m = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'src\actions\actions.psd1')
    $ids = @()
    foreach ($a in $m.Actions) {
        foreach ($field in @('Id','Title','Role','Risk','Admin','Function','Scenario','Synopsis')) {
            Assert-True ($null -ne $a[$field]) ('action missing ' + $field)
        }
        Assert-True ($a.Role -in @('faulty','helper')) ('bad role ' + $a.Role)
        Assert-True ($a.Risk -in @('read','repair','destructive','transport')) ('bad risk ' + $a.Risk)
        Assert-True ($ids -notcontains $a.Id) ('duplicate id ' + $a.Id)
        $ids += $a.Id
    }
}

Test-Case 'All exported functions use approved PowerShell verbs' {
    $approved = @((Get-Verb).Verb)
    $files = Get-ChildItem -Path (Join-Path $root 'src') -Recurse -Filter *.ps1
    foreach ($f in $files) {
        foreach ($line in (Get-Content -LiteralPath $f.FullName -Encoding UTF8)) {
            if ($line -match '^function\s+([A-Za-z0-9_-]+)') {
                $name = $matches[1]
                $verb = $name.Split('-')[0]
                Assert-True ($approved -contains $verb) ('unapproved verb: ' + $name + ' in ' + $f.Name)
            }
        }
    }
}

Test-Case 'User profile resolves from ProfileList' {
    $me = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name.Split('\')[-1]
    $p = Get-NetFixUserProfilePath -User $me
    Assert-True ([bool]$p) 'empty profile path'
    Assert-True (Test-Path -LiteralPath $p) ('profile path does not exist: ' + $p)
}

Test-Case 'DryRun writes no journal entries' {
    $tmp = Join-Path $env:TEMP ('NetFixDryRun_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        $ctx = [pscustomobject]@{
            RunId = 'dry'; ActionId = 'net-reset'; RunDir = $tmp
            JournalPath = (Join-Path $tmp 'journal.jsonl')
            LogPath = (Join-Path $tmp 'log.txt')
            OutputRoot = $tmp
            Config = (Import-NetFixConfig)
            Options = @{}
            DryRun = $true; Yes = $true; Machine = 'test'; Elevated = $false
        }
        Invoke-NetFixNetReset -Context $ctx -Options @{}
        Assert-True (-not (Test-Path -LiteralPath $ctx.JournalPath)) 'DryRun wrote a journal entry'
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-Case 'Rollback DryRun handles every journal type without mutating' {
    $tmp = Join-Path $env:TEMP ('NetFixRollback_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        $run = Join-Path $tmp 'run'
        New-Item -ItemType Directory -Path $run -Force | Out-Null
        $dummy = Join-Path $tmp 'dummy.reg'
        '[HKEY_CURRENT_USER\NetFixTest]' | Set-Content -LiteralPath $dummy -Encoding ASCII
        $ctx = [pscustomobject]@{
            RunId = 'rollback'; ActionId = 'rollback'; RunDir = $run
            JournalPath = (Join-Path $tmp 'journal.jsonl')
            LogPath = (Join-Path $run 'log.txt')
            OutputRoot = $tmp
            Config = (Import-NetFixConfig)
            Options = @{}
            DryRun = $true; Yes = $true; Machine = 'test'; Elevated = $false
        }
        Add-NetFixJournal -Context $ctx -Type 'firewall' -Name 'NetFix-Test' -Data @{ name = 'NetFix-Test' }
        Add-NetFixJournal -Context $ctx -Type 'registry-import' -Name 'HKLM\Test' -Data @{ file = $dummy; key = 'HKLM\Test' }
        Add-NetFixJournal -Context $ctx -Type 'local-user' -Name 'netfix' -Data @{ user = 'netfix'; created = $true }
        Add-NetFixJournal -Context $ctx -Type 'group-membership' -Name 'netfix' -Data @{ user = 'netfix'; group = 'Administrators' }
        Add-NetFixJournal -Context $ctx -Type 'file' -Name 'C:\ProgramData\ssh\sshd_config' -Data @{ target = 'C:\ProgramData\ssh\sshd_config'; backup = ''; existed = $false }
        Add-NetFixJournal -Context $ctx -Type 'service' -Name 'sshd' -Data @{ name = 'sshd'; existed = $true; startType = 'Manual'; status = 'Stopped' }
        Add-NetFixJournal -Context $ctx -Type 'scheduled-task' -Name 'NetFixSSH' -Data @{ name = 'NetFixSSH' }
        Add-NetFixJournal -Context $ctx -Type 'capability' -Name 'OpenSSH.Server~~~~0.0.1.0' -Data @{ name = 'OpenSSH.Server~~~~0.0.1.0' }
        Add-NetFixJournal -Context $ctx -Type 'openssh-install' -Name 'C:\Program Files\OpenSSH' -Data @{ dir = 'C:\Program Files\OpenSSH' }
        Add-NetFixJournal -Context $ctx -Type 'authorized-key' -Name 'C:\Users\test\.ssh\authorized_keys' -Data @{ path = 'x'; user = 'test' }
        Add-NetFixJournal -Context $ctx -Type 'token-policy' -Name 'LocalAccountTokenFilterPolicy' -Data @{ path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'; name = 'LocalAccountTokenFilterPolicy'; old = $null; existed = $false }
        Invoke-NetFixRollback -Context $ctx
        Assert-Equal 11 (@(Get-NetFixJournal -Context $ctx).Count)
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Test-Case 'Version metadata is consistent' {
    $v = (Get-Content -LiteralPath (Join-Path $root 'VERSION') -Raw -Encoding UTF8).Trim()
    $m = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'src\NetFix.psd1')
    Assert-Equal $v $m.ModuleVersion
    Assert-True ($v -match '^\d+\.\d+\.\d+$') ('bad version ' + $v)
}

Test-Case 'Repository metadata files exist' {
    foreach ($rel in @(
        'README.md','README.en.md','LICENSE','SECURITY.md','CONTRIBUTING.md',
        'PSScriptAnalyzerSettings.psd1','.github\workflows\ci.yml','.github\workflows\release.yml',
        '.editorconfig','.gitattributes','docs\architecture.md','docs\runbook.md','docs\transports.md','docs\publishing.md','docs\github-web-upload.md'
    )) {
        Assert-True (Test-Path -LiteralPath (Join-Path $root $rel)) ('missing ' + $rel)
    }
}

Test-Case 'Every action is documented in README' {
    $m = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'src\actions\actions.psd1')
    $readme = Get-Content -LiteralPath (Join-Path $root 'README.md') -Raw -Encoding UTF8
    foreach ($a in $m.Actions) {
        Assert-True ($readme.Contains('`' + $a.Id + '`')) ('README missing action ' + $a.Id)
    }
}

Write-Host ''
Write-Host ('Tests: ' + $script:Pass + ' passed, ' + $script:Fail + ' failed') -ForegroundColor $(if ($script:Fail -eq 0) { 'Green' } else { 'Red' })
if ($script:Fail -gt 0) { exit 1 }
exit 0
