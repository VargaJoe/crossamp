param([switch]$SkipBuild)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$process = $null
Push-Location $repo
try {
    $output = Join-Path $repo 'build/recovery-validation/radio-mix-release.json'
    $support = Join-Path $repo 'build/radio-mix-smoke-state'
    New-Item -ItemType Directory -Force (Split-Path $output) | Out-Null
    if (-not $SkipBuild) {
        flutter build windows --release --no-pub -t tool/release_smoke.dart "--dart-define=CROSSAMP_TEST_SUPPORT=$support" "--dart-define=CROSSAMP_SMOKE_OUTPUT=$output" --dart-define=CROSSAMP_RADIO_MIX_SMOKE=true
        if ($LASTEXITCODE -ne 0) { throw 'Radio mix smoke build failed' }
    }
    if (Test-Path -LiteralPath $output) { Remove-Item -LiteralPath $output }
    if (Test-Path -LiteralPath "$output.phase") { Remove-Item -LiteralPath "$output.phase" }
    if (Test-Path -LiteralPath "$output.phase.ack") { Remove-Item -LiteralPath "$output.phase.ack" }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $closingTick = $null
    $process = Start-Process -FilePath 'build/windows/x64/runner/Release/cross_amp.exe' -PassThru -WindowStyle Hidden
    $samples = [System.Collections.Generic.List[object]]::new()
    $lastPhase = ''; $phaseStart = 0; $cpuStart = 0; $peakPrivate = 0
    while (-not $process.HasExited -and $clock.ElapsedMilliseconds -lt 240000) {
        $process.Refresh()
        if ($process.HasExited) { break }
        if (Test-Path -LiteralPath "$output.phase") {
            $phase = Get-Content -LiteralPath "$output.phase" -Raw
            if ($phase -and $phase -ne $lastPhase) {
                $cpu = $process.TotalProcessorTime.TotalMilliseconds
                $now = $clock.ElapsedMilliseconds
                if ($lastPhase -match '^(original|crossfade|beatSync)[12]$') {
                    $samples.Add([pscustomobject]@{phase=$lastPhase; wallMs=$now-$phaseStart; cpuMs=$cpu-$cpuStart; oneCorePercent=100*($cpu-$cpuStart)/($now-$phaseStart); peakPrivateBytes=$peakPrivate})
                }
                $lastPhase=$phase; $phaseStart=$now; $cpuStart=$cpu; $peakPrivate=0
                # A unique existence marker avoids Windows read/write sharing
                # conflicts while the app polls for acknowledgment.
                [System.IO.File]::WriteAllText("$output.phase.ack.$phase", '')
            }
            $peakPrivate = [Math]::Max($peakPrivate, $process.PrivateMemorySize64)
        }
        if ($null -eq $closingTick -and (Test-Path -LiteralPath $output)) { $closingTick = $clock.ElapsedMilliseconds }
        Start-Sleep -Milliseconds 10
        $process.Refresh()
    }
    if (-not $process.HasExited) { $process.Kill(); throw 'Radio mix smoke timed out' }
    if (-not (Test-Path -LiteralPath $output)) { throw 'No radio mix report' }
    $report = Get-Content -LiteralPath $output -Raw | ConvertFrom-Json
    if (-not $report.passed -or -not $report.radioMixPassed -or -not $report.overlapTransportPassed -or -not $report.transitionPersistencePassed -or -not $report.beatFallbackPassed -or -not $report.autoTimingPassed) { throw "Radio mix failed: $($report.error)" }
    $closingMs = if ($null -eq $closingTick) { 0 } else { $clock.ElapsedMilliseconds - $closingTick }
    if ($closingMs -gt 3000) { throw "Slow shutdown: $closingMs ms" }
    if ($samples.Count -ne 6) { throw "Incomplete transition CPU measurements: $($samples.Count)" }
    @{samples=$samples; logicalProcessors=[Environment]::ProcessorCount; closingMs=$closingMs; scope='Two sequential runs per mode, spectrum on, output muted; process CPU/private bytes, not DSP-only cost.'} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$output.cpu.json" -Encoding utf8
    Write-Output "Radio mix Windows Release passed: three modes, overlap, source clocks, pause/seek/stop, persistence, EQ/spectrum; shutdown $closingMs ms"
} finally {
    # A failed assertion or report read may leave this test instance running.
    # Release its executable before restoring the ordinary application build.
    if ($null -ne $process -and -not $process.HasExited) {
        $process.Kill()
        $process.WaitForExit(5000) | Out-Null
    }
    flutter build windows --release --no-pub
    $restoreExit = $LASTEXITCODE
    Pop-Location
    if ($restoreExit -ne 0) { throw 'Normal Release restoration failed' }
}
