param([switch]$SkipMeasurement, [switch]$SkipBuild)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
try {
    $output = Join-Path $repo 'build/recovery-validation/gapless-release.json'
    $support = Join-Path $repo 'build/gapless-smoke-state'
    New-Item -ItemType Directory -Force (Split-Path $output) | Out-Null
    if (-not $SkipMeasurement) {
        cargo test --release --locked --manifest-path native/Cargo.toml -p rust_lib_cross_amp gapless_boundary_measurement -- --nocapture 2>&1 | Tee-Object -FilePath "$output.measurement.log"
        if ($LASTEXITCODE -ne 0) { throw 'Native gapless measurement failed' }
    }
    if (-not $SkipBuild) {
        flutter build windows --release --no-pub -t tool/release_smoke.dart "--dart-define=CROSSAMP_TEST_SUPPORT=$support" "--dart-define=CROSSAMP_SMOKE_OUTPUT=$output" --dart-define=CROSSAMP_GAPLESS_SMOKE=true
        if ($LASTEXITCODE -ne 0) { throw 'Gapless smoke build failed' }
    }
    if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $closingTick = $null
    $process = Start-Process -FilePath 'build/windows/x64/runner/Release/cross_amp.exe' -PassThru -WindowStyle Hidden
    while (-not $process.HasExited -and $clock.ElapsedMilliseconds -lt 30000) {
        if ($null -eq $closingTick -and (Test-Path -LiteralPath $output)) { $closingTick = $clock.ElapsedMilliseconds }
        Start-Sleep -Milliseconds 10
        $process.Refresh()
    }
    if (-not $process.HasExited) { $process.Kill(); throw 'Gapless smoke timed out' }
    if (-not (Test-Path -LiteralPath $output)) { throw 'No gapless report' }
    $report = Get-Content -LiteralPath $output -Raw | ConvertFrom-Json
    if (-not $report.passed -or -not $report.gaplessPassed -or -not $report.queueNavigationPassed) { throw "Gapless failed: $($report.error)" }
    $closingMs = if ($null -eq $closingTick) { 0 } else { $clock.ElapsedMilliseconds - $closingTick }
    if ($closingMs -gt 3000) { throw "Slow shutdown: $closingMs ms" }
    Write-Output "Gapless Windows Release passed: sequence, UI, shuffle/repeat, reorder/remove, next/previous, pause/seek/stop, EQ/visualizer; shutdown $closingMs ms"
} finally {
    flutter build windows --release --no-pub
    $restoreExit = $LASTEXITCODE
    Pop-Location
    if ($restoreExit -ne 0) { throw 'Normal Release restoration failed' }
}
