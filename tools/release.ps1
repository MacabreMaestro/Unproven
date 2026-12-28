# Publishes this version of the game for the Proving Grounds launcher: tools/release.ps1 -NotesFile notes.md
#
# Every release has Windows, Linux and macOS. Windows is exported here (tools/export.ps1); Linux and
# macOS come from the "Release builds" workflow of GitHub Actions, run on the same commit: this
# starts it and waits for it (about 30 minutes), unless -CiRun names a run that already built it.
# So everything must be committed and pushed first.
#
# The release goes on the public Proving Grounds repository ("unproven-v<version>", the version in
# project/project.godot), where launchers find it within 30 minutes. Uses tools/publish.py of the
# Proving Grounds checkout beside this one (-ProvingGrounds to give another), Python 3 and the
# GitHub CLI (gh), signed in.
#
#   -Notes / -NotesFile   what is new, in Markdown (shown in the launcher)
#   -CiRun <id>           take Linux and macOS from this "Release builds" run: of this commit, or of
#                         an earlier one with the same game (the same project/, src/, extern/,
#                         CMakeLists.txt, .gitmodules and release workflow)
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
$repo = 'MacabreMaestro/Unproven'
$root = Resolve-Path (Join-Path $PSScriptRoot '..')
if (-not $ProvingGrounds) { $ProvingGrounds = Join-Path $root '..\Proving-Grounds' }
$publish = Join-Path $ProvingGrounds 'tools\publish.py'
if (-not (Test-Path $publish)) { throw "tools\publish.py not found in $ProvingGrounds. Give -ProvingGrounds." }
if (-not $Notes -and -not $NotesFile) { throw 'Say what is new: -Notes "..." or -NotesFile notes.md.' }
if ($NotesFile -and -not (Test-Path $NotesFile)) { throw "$NotesFile not found." }

$version = (Select-String -Path (Join-Path $root 'project\project.godot') -Pattern '^config/version="(.+)"').Matches[0].Groups[1].Value
$dirty = git -C $root status --porcelain
if ($dirty -and -not $DryRun) { throw 'There are changes not committed. Commit and push them first, so the release is a known version.' }
git -C $root fetch -q origin main
$head = (git -C $root rev-parse HEAD).Trim()
if ($head -ne (git -C $root rev-parse origin/main).Trim()) {
    throw 'This commit is not the one pushed to main. Push it first: GitHub builds Linux and macOS from what is pushed.'
}
Write-Host "Unproven $version ($($head.Substring(0, 7)))" -ForegroundColor Cyan

# Linux and macOS: start the build on GitHub first, so it runs while Windows is exported here.
if (-not $CiRun) {
    $asked = (Get-Date).ToUniversalTime().AddSeconds(-10)
    gh workflow run release.yml --repo $repo --ref main
    if ($LASTEXITCODE) { throw 'The "Release builds" workflow could not be started.' }
    for ($i = 0; $i -lt 30 -and -not $CiRun; $i++) {
        Start-Sleep -Seconds 4
        $runs = gh run list --repo $repo --workflow release.yml --event workflow_dispatch -L 10 --json databaseId,headSha,createdAt | ConvertFrom-Json
        foreach ($run in $runs) {
            if ($run.headSha -eq $head -and ([datetime]$run.createdAt).ToUniversalTime() -ge $asked) { $CiRun = "$($run.databaseId)"; break }
        }
    }
    if (-not $CiRun) { throw 'The "Release builds" run that was started could not be found.' }
    Write-Host "Linux and macOS are building on GitHub: https://github.com/$repo/actions/runs/$CiRun"
}

if (-not $SkipExport) {
    & "$PSScriptRoot\export.ps1"
    if ($LASTEXITCODE) { exit $LASTEXITCODE }
}
if (-not (Test-Path "$root\build\export\windows\unproven.exe")) { throw 'build\export\windows\unproven.exe is missing.' }

$start = Get-Date
while ($true) {
    $run = gh run view $CiRun --repo $repo --json status,conclusion,headSha | ConvertFrom-Json
    if ($LASTEXITCODE) { throw "Run $CiRun could not be read." }
    if ($run.headSha -ne $head) {
        git -C $root diff --quiet $run.headSha $head -- project src extern CMakeLists.txt .gitmodules .github/workflows/release.yml
        if ($LASTEXITCODE) { throw "Run $CiRun built another version of the game ($($run.headSha.Substring(0, 7))), not this one." }
    }
    if ($run.status -eq 'completed') { break }
    if (((Get-Date) - $start).TotalMinutes -gt 120) { throw "Run $CiRun has not finished after two hours." }
    Write-Host ("  waiting for the Linux and macOS builds ({0:N0} min, {1})" -f ((Get-Date) - $start).TotalMinutes, $run.status)
    Start-Sleep -Seconds 60
}
if ($run.conclusion -ne 'success') { throw "Run $CiRun ended in '$($run.conclusion)': see https://github.com/$repo/actions/runs/$CiRun" }

$ci = Join-Path $root 'build\ci'
if (Test-Path $ci) { Remove-Item -Recurse -Force $ci }
foreach ($system in 'linux', 'macos') {
    gh run download $CiRun --repo $repo -n "unproven-$system" -D "$ci\$system"
    if ($LASTEXITCODE) { throw "The $system build of run $CiRun couldn't be downloaded." }
}
if (-not (Test-Path "$ci\linux\unproven.x86_64")) { throw 'The Linux build has no unproven.x86_64.' }
if (-not (Test-Path "$ci\macos\unproven.zip")) { throw 'The macOS build has no unproven.zip.' }

$arguments = @($publish, 'unproven', $version,
    '--folder', "windows=$root\build\export\windows",
    '--folder', "linux=$ci\linux",
    '--zip', "macos=$ci\macos\unproven.zip")
if ($NotesFile) { $arguments += @('--notes-file', $NotesFile) } else { $arguments += @('--notes', $Notes) }
if ($DryRun) { $arguments += '--dry-run' }
python @arguments
if ($LASTEXITCODE) { exit $LASTEXITCODE }
