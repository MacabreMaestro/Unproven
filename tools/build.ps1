param([ValidateSet('dev','debug','release')][string]$Preset = 'dev')
$ErrorActionPreference = 'Stop'
Set-Location (Join-Path $PSScriptRoot '..')

# Load the MSVC environment if this isn't already a Developer shell
if (-not (Get-Command cl -ErrorAction SilentlyContinue)) {
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    # Launch-VsDevShell calls vswhere.exe by name, so its folder must be on PATH.
    $env:Path = "$(Split-Path $vswhere);$env:Path"
    $vs = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if (-not $vs) { throw 'MSVC not found. Install "Desktop development with C++" in Visual Studio Installer.' }
    & "$vs\Common7\Tools\Launch-VsDevShell.ps1" -Arch amd64 -HostArch amd64 -SkipAutomaticLocation | Out-Null
}

cmake --preset $Preset;            if ($LASTEXITCODE) { exit $LASTEXITCODE }
cmake --build --preset $Preset;    if ($LASTEXITCODE) { exit $LASTEXITCODE }
Write-Host "Built preset '$Preset' -> project\bin\windows" -ForegroundColor Green
