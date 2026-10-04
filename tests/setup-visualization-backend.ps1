param(
    [string]$Python,
    [ValidateRange(1, 32)][int]$Jobs = 4,
    [switch]$CheckOnly
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
if (-not $Python) {
    $command = Get-Command python.exe -ErrorAction SilentlyContinue
    if (-not $command) { throw 'Python 3.12+ is required. Pass -Python <python.exe>.' }
    $Python = $command.Source
}
$arguments = @((Join-Path $PSScriptRoot 'setup_visualization_backend.py'), '--jobs', $Jobs)
if ($CheckOnly) { $arguments += '--check-only' }
& $Python @arguments
if ($LASTEXITCODE -ne 0) { throw "projectM backend setup failed (exit $LASTEXITCODE). See build/projectm-4.1.7/setup.log." }
Write-Output "projectM backend ready: $(Join-Path $repo 'build/projectm-4.1.7/install')"
