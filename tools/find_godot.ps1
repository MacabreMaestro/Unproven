# Dot-source this: gives Invoke-Godot, which runs Godot 4.8 (or newer) and returns its exit code.
# Uses $env:GODOT4_CONSOLE if that is 4.8+, otherwise the Steam install.
$GodotMinimum = [version]'4.8'

function Get-GodotPath {
    $steam = "${env:ProgramFiles(x86)}\Steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
    foreach ($path in @($env:GODOT4_CONSOLE, $steam)) {
        if (-not $path -or -not (Test-Path $path)) { continue }
        $version = (Get-GodotOutput $path '--version') -join ''
        if ($version -match '^\s*(\d+\.\d+)' -and [version]$Matches[1] -ge $GodotMinimum) { return $path }
    }
    throw "Godot $GodotMinimum or newer not found. Install it from Steam, or set GODOT4_CONSOLE to its .exe."
}

# The Steam build is a windowed program: PowerShell only waits for it and sees its output this way.
function Get-GodotOutput([string]$Path, [string]$Arguments) {
    $out = New-TemporaryFile; $err = New-TemporaryFile
    $process = Start-Process -FilePath $Path -ArgumentList $Arguments -NoNewWindow -Wait -PassThru `
        -RedirectStandardOutput $out -RedirectStandardError $err
    $script:GodotExitCode = $process.ExitCode
    Get-Content $out, $err
    Remove-Item $out, $err -ErrorAction SilentlyContinue
}

function Invoke-Godot([string]$Arguments) {
    if (-not $script:GodotPath) { $script:GodotPath = Get-GodotPath }
    Get-GodotOutput $script:GodotPath $Arguments | Write-Host
    return $script:GodotExitCode
}
