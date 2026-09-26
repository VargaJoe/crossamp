param([int]$Runs = 3)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
try {
    $output = Join-Path $repo 'build/recovery-validation/release-smoke.json'
    $support = Join-Path $repo 'build/release-smoke-state'
    New-Item -ItemType Directory -Force (Split-Path $output) | Out-Null
    flutter build windows --release --no-pub -t tool/release_smoke.dart "--dart-define=CROSSAMP_TEST_SUPPORT=$support" "--dart-define=CROSSAMP_SMOKE_OUTPUT=$output"
    if ($LASTEXITCODE -ne 0) { throw 'Release smoke build failed' }
    for ($run = 1; $run -le $Runs; $run++) {
        if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output }
        $clock = [System.Diagnostics.Stopwatch]::StartNew()
        $closingTick = $null
        $process = Start-Process -FilePath 'build/windows/x64/runner/Release/cross_amp.exe' -PassThru -WindowStyle Hidden
        while (-not $process.HasExited -and $clock.ElapsedMilliseconds -lt 15000) {
            if ($null -eq $closingTick -and (Test-Path -LiteralPath $output)) {
                $closingTick = $clock.ElapsedMilliseconds
            }
            Start-Sleep -Milliseconds 10
            $process.Refresh()
        }
        $exitTick = $clock.ElapsedMilliseconds
        if (-not $process.HasExited) {
            $process.Kill()
            throw 'Release smoke process failed to close within 15 seconds'
        }
        if (-not (Test-Path -LiteralPath $output)) { throw 'No Release smoke report' }
        $report = Get-Content -LiteralPath $output -Raw | ConvertFrom-Json
        $saved = Get-Content -LiteralPath (Join-Path $support 'player.json') -Raw | ConvertFrom-Json
        if (-not $saved.eqVisible -or -not $saved.playlistVisible) { throw 'Panel preferences were not saved before exit' }
        if (-not $report.passed) { throw "Release smoke failed: $($report.error)" }
        # Both timestamps must use the same monotonic host clock. Dart's wall
        # clock and PowerShell UTC can have a fixed offset on Windows.
        $elapsed = if ($null -eq $closingTick) { 10 } else { $exitTick - $closingTick }
        if ($elapsed -gt 3000) { throw "Slow shutdown: $elapsed ms" }
        Write-Output "Release run $run passed: panels, 348 px playlist, metadata, EQ preset, 1000-file import $($report.libraryImportMs) ms; shutdown $([Math]::Round($elapsed)) ms"
    }
} finally {
    # Never leave the test entry point in the distributable Release directory.
    flutter build windows --release --no-pub
    $restoreExit = $LASTEXITCODE
    Pop-Location
    if ($restoreExit -ne 0) { throw 'Normal Release build restoration failed' }
}
