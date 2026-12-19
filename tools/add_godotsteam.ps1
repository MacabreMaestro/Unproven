# Puts a GodotSteam GDExtension release into the project: tools/add_godotsteam.ps1 -From <unpacked zip>
#   https://codeberg.org/godotsteam/godotsteam/releases  (the "gde" releases)
#
# Only the 64-bit desktop libraries are kept. On Windows, Valve's steam_api64.dll gets a name of its
# own (unp_steam64.dll), and GodotSteam's libraries are told to use that: the Steam edition of Godot
# has an older steam_api64.dll next to its exe, which Windows would otherwise load instead, and
# GodotSteam then fails with "The specified procedure could not be found". Nothing else is changed.
param([Parameter(Mandatory)][string]$From)
$ErrorActionPreference = 'Stop'
$source = Join-Path $From 'addons/godotsteam'
$target = Join-Path $PSScriptRoot '../project/addons/godotsteam'
$oldName = 'steam_api64.dll'
$newName = 'unp_steam64.dll'   # must be exactly as long

if (Test-Path $target) { Remove-Item -Recurse -Force $target }
New-Item -ItemType Directory -Force $target | Out-Null
foreach ($folder in 'win64', 'linux64', 'osx') { Copy-Item -Recurse (Join-Path $source $folder) $target }
Copy-Item (Join-Path $source 'license.md') $target
Rename-Item (Join-Path $target "win64/$oldName") $newName

$latin = [Text.Encoding]::GetEncoding(28591)   # one character per byte
foreach ($file in Get-ChildItem (Join-Path $target 'win64') -Filter 'libgodotsteam*.dll') {
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $at = $latin.GetString($bytes).IndexOf("$oldName`0", [StringComparison]::Ordinal)
    if ($at -lt 0) { throw "$($file.Name) doesn't use $oldName any more" }
    $latin.GetBytes($newName).CopyTo($bytes, $at)
    if ($latin.GetString($bytes).IndexOf("$oldName`0", [StringComparison]::Ordinal) -ge 0) { throw "$($file.Name) names $oldName twice" }
    [IO.File]::WriteAllBytes($file.FullName, $bytes)
}
$lines = Get-Content (Join-Path $source 'godotsteam.gdextension') | Where-Object { $_ -notmatch 'android|arm64|x86_32' }
$text = ($lines -join "`n").Replace($oldName, $newName).TrimEnd() + "`n"
[IO.File]::WriteAllText((Join-Path (Resolve-Path $target) 'godotsteam.gdextension'), $text)
Write-Host 'GodotSteam is in project/addons/godotsteam.'
