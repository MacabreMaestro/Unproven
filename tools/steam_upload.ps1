# Sends the built game to your app on Steam, to a branch only people with its password see:
#   tools/steam_upload.ps1 -AppId 1234560 -User your_steam_login -SteamCmd C:\steamcmd\steamcmd.exe
# What has to be set up first is in docs/steam.md. steamcmd asks for the password itself (and
# for Steam Guard); it isn't seen or kept here.
#
# Takes whatever is in build/export/{windows,linux,macos}; macOS as the unpacked .app.
# The depots are AppId + 1 (Windows), + 2 (Linux) and + 3 (macOS), as Steam suggests them.
param(
    [Parameter(Mandatory)][int]$AppId,
    [Parameter(Mandatory)][string]$User,
    [Parameter(Mandatory)][string]$SteamCmd,
    [string]$Branch = 'private',
    [switch]$Preview    # only checks, uploads nothing
)
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
$project = Get-Content (Join-Path $root 'project/project.godot') -Raw
if ($AppId -eq 480) { throw "480 is Valve's test game. Use the id of your own app." }
if ($project -notmatch "initialization/app_data/app_id=$AppId\b") { throw "project.godot has another app id. Set [steam] initialization/app_data/app_id=$AppId, then build the game again." }
if ($Branch -eq 'default') { throw "Steam doesn't allow setting the default branch from here: do that on the Steamworks site." }
if (-not (Test-Path $SteamCmd)) { throw "steamcmd isn't at $SteamCmd" }
$version = [regex]::Match($project, 'config/version="([^"]+)"').Groups[1].Value

$depots = ''
$number = 0
foreach ($system in 'windows', 'linux', 'macos') {
    $number++
    $content = Join-Path $root "build/export/$system"
    if (-not (Test-Path "$content/*")) { Write-Host "No $system build: left out."; continue }
    $depots += @"
        "$($AppId + $number)"
        {
            "ContentRoot" "$content"
            "FileMapping" { "LocalPath" "*" "DepotPath" "." "Recursive" "1" }
            "FileExclusion" "*.pdb"
        }

"@
}
if (-not $depots) { throw 'Nothing is built yet: run tools/export.ps1 or download the release builds from GitHub.' }
$out = Join-Path $root 'build/steam'
New-Item -ItemType Directory -Force $out | Out-Null
$script = Join-Path $out 'app_build.vdf'
$text = @"
"AppBuild"
{
    "AppID" "$AppId"
    "Desc" "Unproven $version"
    "Preview" "$(if ($Preview) { 1 } else { 0 })"
    "SetLive" "$Branch"
    "BuildOutput" "$out"
    "Depots"
    {
$depots    }
}
"@
[IO.File]::WriteAllText($script, $text.Replace('\', '\\'))
& $SteamCmd +login $User +run_app_build $script +quit
exit $LASTEXITCODE
