# Publishes this version of the game for the Proving Grounds launcher: tools/release.ps1 -NotesFile notes.md
#
# Exports the game for Windows (tools/export.ps1) and publishes it as a release on the public Proving
# Grounds repository ("unproven-v<version>", the version in project/project.godot), where the
# launcher finds it within 30 minutes. Uses tools/publish.py of the Proving Grounds checkout beside
# this one (-ProvingGrounds to give another), Python 3 and the GitHub CLI (gh), signed in.
#
#   -Notes / -NotesFile   what is new, in Markdown (shown in the launcher)
#   -CiRun <id>           also the Linux and macOS builds of that "Release builds" run of GitHub Actions
#   -SkipExport           publish build/export/windows as it is
#   -DryRun               make the files, publish nothing
param(
    [string]$Notes = '',
    [string]$NotesFile = '',
    [string]$CiRun = '',
    [string]$ProvingGrounds = '',
    [switch]$SkipExport,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
if (-not $ProvingGrounds) { $ProvingGrounds = Join-Path $root '..\Proving-Grounds' }
$publish = Join-Path $ProvingGrounds 'tools\publish.py'
if (-not (Test-Path $publish)) { throw "tools\publish.py not found in $ProvingGrounds. Give -ProvingGrounds." }
if (-not $Notes -and -not $NotesFile) { throw 'Say what is new: -Notes "..." or -NotesFile notes.md.' }

$version = (Select-String -Path (Join-Path $root 'project\project.godot') -Pattern '^config/version="(.+)"').Matches[0].Groups[1].Value
if (-not $DryRun) {
    $dirty = git -C $root status --porcelain
    if ($dirty) { throw 'There are changes not committed. Commit them first, so the release is a known version.' }
}
Write-Host "Unproven $version" -ForegroundColor Cyan

if (-not $SkipExport) {
    & "$PSScriptRoot\export.ps1"
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
}
$arguments = @($publish, 'unproven', $version, '--folder', "windows=$root\build\export\windows")
if ($CiRun) {
    $ci = Join-Path $root 'build\ci'
    if (Test-Path $ci) { Remove-Item -Recurse -Force $ci }
    gh run download $CiRun --repo MacabreMaestro/Unproven -n unproven-linux -D "$ci\linux"
    if ($LASTEXITCODE) { throw "The Linux build of run $CiRun couldn't be downloaded." }
    gh run download $CiRun --repo MacabreMaestro/Unproven -n unproven-macos -D "$ci\macos"
    if ($LASTEXITCODE) { throw "The macOS build of run $CiRun couldn't be downloaded." }
    $arguments += @('--folder', "linux=$ci\linux", '--zip', "macos=$ci\macos\unproven.zip")
}
if ($NotesFile) { $arguments += @('--notes-file', $NotesFile) } else { $arguments += @('--notes', $Notes) }
if ($DryRun) { $arguments += '--dry-run' }
python @arguments
if ($LASTEXITCODE) { exit $LASTEXITCODE }
