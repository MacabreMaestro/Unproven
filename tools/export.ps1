# Builds the game for Windows into build/export/windows: tools/export.ps1
# Needs the export templates of your Godot version (Editor → Manage Export Templates).
# Linux and macOS need their own compilers: .github/workflows/release.yml builds all three.
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
& "$PSScriptRoot\build.ps1" -Preset release;  if ($LASTEXITCODE) { exit $LASTEXITCODE }
. "$PSScriptRoot\find_godot.ps1"
$out = Join-Path $root 'build\export\windows'
New-Item -ItemType Directory -Force $out | Out-Null
$code = Invoke-Godot "--headless --path `"$root\project`" --export-release Windows `"$out\unproven.exe`""
if ($code -or -not (Test-Path "$out\unproven.exe")) { throw 'The export failed.' }
Write-Host "The game is in $out" -ForegroundColor Green
