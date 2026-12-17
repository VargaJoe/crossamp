param([switch]$SkipBuild)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
try {
    $output = Join-Path $repo 'build/recovery-validation/visualizer-release.json'
    $support = Join-Path $repo 'build/visualizer-smoke-state'
    New-Item -ItemType Directory -Force (Split-Path $output) | Out-Null
    if (-not $SkipBuild) {
        flutter build windows --release --no-pub -t tool/release_smoke.dart "--dart-define=CROSSAMP_TEST_SUPPORT=$support" "--dart-define=CROSSAMP_SMOKE_OUTPUT=$output" --dart-define=CROSSAMP_VISUALIZER_SMOKE=true "--dart-define=CROSSAMP_SKIN_DIR=$repo/sample"
        if ($LASTEXITCODE -ne 0) { throw 'Visualizer smoke build failed' }
    }
    foreach ($file in @($output, "$output.phase")) {
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file }
    }
    $clock = [System.Diagnostics.Stopwatch]::StartNew()
    $process = Start-Process -FilePath 'build/windows/x64/runner/Release/cross_amp.exe' -PassThru -WindowStyle Hidden
    $samples = [System.Collections.Generic.List[object]]::new()
    $lastPhase = ''; $phaseStart = 0; $cpuStart = 0; $closingTick = $null
    while (-not $process.HasExited -and $clock.ElapsedMilliseconds -lt 90000) {
        $process.Refresh()
        if (Test-Path -LiteralPath "$output.phase") {
            $phase = Get-Content -LiteralPath "$output.phase" -Raw
            if ($phase -and $phase -ne $lastPhase) {
                $cpu = $process.TotalProcessorTime.TotalMilliseconds
                $now = $clock.ElapsedMilliseconds
                if ($lastPhase -match '^(on|off)[12]$') {
                    $samples.Add([pscustomobject]@{phase=$lastPhase; wallMs=$now-$phaseStart; cpuMs=$cpu-$cpuStart; oneCorePercent=100*($cpu-$cpuStart)/($now-$phaseStart)})
                }
                $lastPhase=$phase; $phaseStart=$now; $cpuStart=$cpu
            }
        }
        if ($null -eq $closingTick -and (Test-Path -LiteralPath $output)) { $closingTick=$clock.ElapsedMilliseconds }
        Start-Sleep -Milliseconds 10
    }
    $exitTick = $clock.ElapsedMilliseconds
    if (-not $process.HasExited) { $process.Kill(); throw 'Visualizer smoke timed out' }
    if (-not (Test-Path -LiteralPath $output)) { throw 'No visualizer report' }
    $report = Get-Content -LiteralPath $output -Raw | ConvertFrom-Json
    if (-not $report.passed -or -not $report.visualizerPassed) { throw "Visualizer failed: $($report.error)" }
    if ($samples.Count -ne 4) { throw 'CPU phase samples incomplete' }
    $on = ($samples | Where-Object phase -like 'on*' | Measure-Object oneCorePercent -Average).Average
    $off = ($samples | Where-Object phase -like 'off*' | Measure-Object oneCorePercent -Average).Average
    $logical = [Environment]::ProcessorCount
    $delta = [Math]::Max(0.0, [double]($on-$off))
    $cpuReport = @{samples=$samples; logicalProcessors=$logical; oneCoreDeltaPercent=$delta; machineDeltaPercent=$delta/$logical; cpu=(Get-CimInstance Win32_Processor | Select-Object -ExpandProperty Name); closingMs=if ($null -eq $closingTick) {0} else {$exitTick-$closingTick}}
    $cpuReport | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath "$output.cpu.json" -Encoding utf8
    if ($cpuReport.machineDeltaPercent -gt 3) { throw "CPU delta exceeds 3 percent: $($cpuReport.machineDeltaPercent)" }
    if ($cpuReport.closingMs -gt 3000) { throw 'Slow shutdown' }
    Write-Output "Visualizer Release passed; offset=$($report.firstFrameVsAudioTimelineMs) ms; CPU delta=$($cpuReport.machineDeltaPercent)% machine / $delta% one core; skins=$($report.skins.Count)"
} finally {
    flutter build windows --release --no-pub
    $restoreExit=$LASTEXITCODE
    Pop-Location
    if ($restoreExit -ne 0) { throw 'Normal Release restoration failed' }
}
