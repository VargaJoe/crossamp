param(
    [string]$Python,
    [string]$AndroidSdk,
    [ValidateRange(1, 32)][int]$Jobs = 4,
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
if (-not $Python) {
    $command = Get-Command python.exe -ErrorAction SilentlyContinue
    if (-not $command) { throw 'Python 3.12+ is required. Pass -Python <python.exe>.' }
    $Python = $command.Source
}
$arguments = @((Join-Path $PSScriptRoot 'setup_android_visualization_backend.py'), '--jobs', $Jobs)
if ($AndroidSdk) { $arguments += @('--sdk', $AndroidSdk) }
if ($CheckOnly) { $arguments += '--check-only' }
& $Python @arguments
if ($LASTEXITCODE -ne 0) {
    throw "Android projectM backend setup failed (exit $LASTEXITCODE). See build/android-projectm-4.1.8/setup.log."
}
