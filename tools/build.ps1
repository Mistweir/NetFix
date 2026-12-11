#requires -Version 5.1
<#
    Build a portable NetFix package for a USB stick.
    Run: powershell -NoProfile -ExecutionPolicy Bypass -File tools\build.ps1
#>
[CmdletBinding()]
param(
    [string]$OutputDirectory = '',
    [switch]$SkipTests,
    [switch]$IncludeVendor
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$version = (Get-Content -LiteralPath (Join-Path $root 'VERSION') -Raw -Encoding UTF8).Trim()

if (-not $OutputDirectory) {
    $OutputDirectory = Join-Path $root 'dist'
}
$OutputDirectory = [System.IO.Path]::GetFullPath($OutputDirectory)
if (-not (Test-Path -LiteralPath $OutputDirectory)) {
    New-Item -ItemType Directory -Path $OutputDirectory -Force | Out-Null
}

$pkg = Join-Path $OutputDirectory ('NetFix-' + $version)
if (Test-Path -LiteralPath $pkg) {
    if (-not $pkg.StartsWith($OutputDirectory, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to remove non-build directory: $pkg"
    }
    Remove-Item -LiteralPath $pkg -Recurse -Force
}
New-Item -ItemType Directory -Path $pkg -Force | Out-Null

# 1. Parse check
Write-Host '== 1/4 Parse check ==' -ForegroundColor Cyan
$files = Get-ChildItem -Path (Join-Path $root 'src'), (Join-Path $root 'tests'), (Join-Path $root 'tools') -Recurse -Include *.ps1,*.psm1,*.psd1
$files += Get-Item (Join-Path $root 'netfix.ps1')
$bad = 0
foreach ($f in $files) {
    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors)
    if ($errors -and $errors.Count) {
        $bad++
        Write-Host ('  ERROR ' + $f.FullName + ' line ' + $errors[0].Extent.StartLineNumber + ': ' + $errors[0].Message) -ForegroundColor Red
    }
}
if ($bad -gt 0) { throw "$bad parse error(s)" }
Write-Host '  OK' -ForegroundColor Green

# 2. Tests
if (-not $SkipTests) {
    Write-Host '== 2/4 Self-tests ==' -ForegroundColor Cyan
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'tests\Invoke-Tests.ps1')
    if ($LASTEXITCODE -ne 0) { throw 'self-tests failed' }
} else {
    Write-Host '== 2/4 Self-tests skipped ==' -ForegroundColor Yellow
}

# 3. Stage
Write-Host '== 3/4 Stage package ==' -ForegroundColor Cyan
foreach ($item in @(
    'NetFix.cmd','netfix.ps1','README.md','README.en.md','VERSION','CHANGELOG.md',
    'LICENSE','SECURITY.md','CONTRIBUTING.md','PSScriptAnalyzerSettings.psd1',
    '.editorconfig','.gitattributes','.gitignore'
)) {
    $p = Join-Path $root $item
    if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination $pkg -Force }
}
$github = Join-Path $root '.github'
if (Test-Path -LiteralPath $github) {
    Copy-Item -LiteralPath $github -Destination $pkg -Recurse -Force
}
foreach ($dir in @('src','config','docs','tests','tools')) {
    $p = Join-Path $root $dir
    if (Test-Path -LiteralPath $p) { Copy-Item -LiteralPath $p -Destination $pkg -Recurse -Force }
}
foreach ($dir in @('ssh','vendor')) {
    $p = Join-Path $root $dir
    if (-not (Test-Path -LiteralPath $p)) { New-Item -ItemType Directory -Path (Join-Path $pkg $dir) -Force | Out-Null; continue }
    New-Item -ItemType Directory -Path (Join-Path $pkg $dir) -Force | Out-Null
    foreach ($f in @('README.txt')) {
        if (Test-Path -LiteralPath (Join-Path $p $f)) { Copy-Item -LiteralPath (Join-Path $p $f) -Destination (Join-Path $pkg $dir) -Force }
    }
}
if ($IncludeVendor) {
    $vendor = Join-Path $root 'vendor'
    Get-ChildItem -Path $vendor -Filter '*.zip' -ErrorAction SilentlyContinue |
        Copy-Item -Destination (Join-Path $pkg 'vendor') -Force
}
# Never ship generated runs, private keys, or local overrides.
Remove-Item -LiteralPath (Join-Path $pkg 'out') -Recurse -Force -ErrorAction SilentlyContinue
Get-ChildItem -Path (Join-Path $pkg 'ssh') -Filter 'id_*' -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $pkg 'config\netfix.local.json') -Force -ErrorAction SilentlyContinue
Write-Host ('  ' + $pkg) -ForegroundColor Green

# 4. Zip + hash
Write-Host '== 4/4 Package ==' -ForegroundColor Cyan
$zip = Join-Path $OutputDirectory ('NetFix-' + $version + '.zip')
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
Compress-Archive -Path (Join-Path $pkg '*') -DestinationPath $zip -Force
$hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
$sumFile = Join-Path $OutputDirectory 'SHA256SUMS.txt'
[System.IO.File]::WriteAllText($sumFile, ($hash + '  ' + (Split-Path -Leaf $zip) + "`r`n"), (New-Object System.Text.UTF8Encoding($false)))
Write-Host ('  ZIP  : ' + $zip) -ForegroundColor Green
Write-Host ('  SHA256: ' + $hash) -ForegroundColor Green
Write-Host ('  Manifest: ' + $sumFile) -ForegroundColor Green
