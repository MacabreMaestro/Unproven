param([ValidateSet('dev','debug')][string]$Preset = 'dev')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')

& "$PSScriptRoot\build.ps1" -Preset $Preset;  if ($LASTEXITCODE) { exit $LASTEXITCODE }

Write-Host '== C++ unit tests (no Godot) ==' -ForegroundColor Cyan
Set-Location $root
ctest --preset $Preset;  if ($LASTEXITCODE) { exit $LASTEXITCODE }

if (-not $env:GODOT4_CONSOLE) { throw 'Set the GODOT4_CONSOLE environment variable to Godot''s *_console.exe (see README).' }
Write-Host '== Godot headless benchmark smoke test (1000 cubes) ==' -ForegroundColor Cyan
# Let the editor scan the project so imports and the global class_name cache are current
# (a script pull can add new class_name scripts that a plain game run won't see).
# Not `--import`: Godot 4.6.1 crashes on exit in that mode when a GDExtension class is registered.
& $env:GODOT4_CONSOLE --headless --path "$root\project" --editor --quit-after 300 | Out-Null
# --default-settings: ignore (and never overwrite) your own user://settings.cfg.
& $env:GODOT4_CONSOLE --headless --path "$root\project" 'res://scenes/benchmark/performance_benchmark.tscn' -- --smoke-test --default-settings
if ($LASTEXITCODE) { exit $LASTEXITCODE }

Write-Host '== Godot headless UI self test (focus order, Tab/Enter, confirm buttons) ==' -ForegroundColor Cyan
& $env:GODOT4_CONSOLE --headless --path "$root\project" 'res://scenes/tests/ui_self_test.tscn' -- --default-settings
if ($LASTEXITCODE) { exit $LASTEXITCODE }

Write-Host '== Godot headless world smoke test (walk, build, storm, save/load, pause) ==' -ForegroundColor Cyan
& $env:GODOT4_CONSOLE --headless --path "$root\project" 'res://scenes/world/world.tscn' -- --smoke-test --default-settings
exit $LASTEXITCODE
