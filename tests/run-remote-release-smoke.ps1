param([string]$FixtureUrl = 'http://127.0.0.1:18765')
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
try {
    $output = Join-Path $repo 'build/remote-release-smoke.json'
    $support = Join-Path $repo 'build/remote-release-state'
    flutter build windows --release --no-pub -t tool/remote_smoke.dart --dart-define=CROSSAMP_TEST=true "--dart-define=CROSSAMP_TEST_SUPPORT=$support" "--dart-define=CROSSAMP_SMOKE_OUTPUT=$output" "--dart-define=CROSSAMP_FIXTURE_URL=$FixtureUrl"
    if ($LASTEXITCODE -ne 0) { throw 'Remote Release build failed' }
    if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output }
    # This dedicated smoke state is disposable; begin with reproducible panel
    # preferences so the test genuinely exercises late EQ engine creation.
    $preferences = Join-Path $support 'player.json'
    if (Test-Path -LiteralPath $preferences) { Remove-Item -LiteralPath $preferences }
    $process = Start-Process -FilePath 'build/windows/x64/runner/Release/cross_amp.exe' -PassThru -WindowStyle Hidden
    if (-not $process.WaitForExit(90000)) { $process.Kill(); throw 'Remote Release smoke timed out' }
    if (-not (Test-Path -LiteralPath $output)) { throw 'Remote Release smoke produced no report' }
    $report = Get-Content -LiteralPath $output -Raw | ConvertFrom-Json
    if (-not $report.passed) { throw "Remote Release smoke failed: $($report.error)" }
    Write-Output "Remote Windows AOT/device smoke passed. Stalled Stop: $($report.stalledStopMs) ms."
} finally {
    flutter build windows --release --no-pub
    $result = $LASTEXITCODE
    Pop-Location
    if ($result -ne 0) { throw 'Normal Release build restoration failed' }
}
