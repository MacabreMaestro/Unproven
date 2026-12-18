param([ValidateSet('dev','debug')][string]$Preset = 'dev')
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')

& "$PSScriptRoot\build.ps1" -Preset $Preset;  if ($LASTEXITCODE) { exit $LASTEXITCODE }

Write-Host '== C++ unit tests (no Godot) ==' -ForegroundColor Cyan
Set-Location $root
ctest --preset $Preset;  if ($LASTEXITCODE) { exit $LASTEXITCODE }

. "$PSScriptRoot\find_godot.ps1"
$project = "--headless --path `"$root\project`""
function Test-Scene([string]$Title, [string]$Scene, [string]$Flags) {
    Write-Host "== $Title ==" -ForegroundColor Cyan
    # --default-settings: ignore (and never overwrite) your own user://settings.cfg.
    $code = Invoke-Godot "$project $Scene -- $Flags --default-settings"
    if ($code) { exit $code }
}

# Let the editor scan the project so imports and the global class_name cache are current
# (a script pull can add new class_name scripts that a plain game run won't see).
# Not `--import`: Godot 4.6.1 crashed on exit in that mode with a GDExtension class registered.
Invoke-Godot "$project --editor --quit-after 300" 6>$null | Out-Null

Test-Scene 'Benchmark smoke test (1000 cubes)' 'res://scenes/benchmark/performance_benchmark.tscn' '--smoke-test'
Test-Scene 'UI self test' 'res://scenes/tests/ui_self_test.tscn' ''
Test-Scene 'World smoke test' 'res://scenes/world/world.tscn' '--smoke-test'
Test-Scene 'Multiplayer self test (three copies of the game)' 'res://scenes/tests/net_self_test.tscn' ''
Write-Host 'All tests passed.' -ForegroundColor Green
