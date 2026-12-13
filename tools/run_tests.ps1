param([ValidateSet('dev','debug')][string]$Preset = 'dev')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')

& "$PSScriptRoot\build.ps1" -Preset $Preset;  if ($LASTEXITCODE) { exit $LASTEXITCODE }

Write-Host '== C++ unit tests (no Godot) ==' -ForegroundColor Cyan
Set-Location $root
ctest --preset $Preset;  if ($LASTEXITCODE) { exit $LASTEXITCODE }

if (-not $env:GODOT4_CONSOLE) { throw 'Set the GODOT4_CONSOLE environment variable to Godot''s *_console.exe (see README).' }
Write-Host '== Godot headless smoke test ==' -ForegroundColor Cyan
# First run on a fresh clone: let the editor import assets / build its caches.
# (Not `--import`: Godot 4.6.1 crashes on exit in that mode when a GDExtension class is registered.)
if (-not (Test-Path "$root\project\.godot")) {
    & $env:GODOT4_CONSOLE --headless --path "$root\project" --editor --quit-after 300 | Out-Null
}
& $env:GODOT4_CONSOLE --headless --path "$root\project" 'res://scenes/tests/physics_smoke_test.tscn' -- --smoke-test
exit $LASTEXITCODE
