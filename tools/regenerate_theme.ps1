# Regenerates project/assets/ui/generated_theme.tres from UiPalette + UiThemeBuilder
# so the Godot editor previews the in-game UI styling. Run after changing either script.
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
. "$PSScriptRoot\find_godot.ps1"
exit (Invoke-Godot "--headless --path `"$root\project`" --script res://scripts/ui/tools/regenerate_theme.gd")
