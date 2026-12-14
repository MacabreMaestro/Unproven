# Regenerates project/assets/ui/generated_theme.tres from UiPalette + UiThemeBuilder
# so the Godot editor previews the in-game UI styling. Run after changing either script.
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$godot = if ($env:GODOT4_CONSOLE) { $env:GODOT4_CONSOLE } else { throw 'Set GODOT4_CONSOLE (see README).' }
& $godot --headless --path "$root\project" --script 'res://scripts/ui/tools/regenerate_theme.gd'
exit $LASTEXITCODE
