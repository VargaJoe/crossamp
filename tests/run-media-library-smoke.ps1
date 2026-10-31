param([string]$FixtureEncoder = 'ffmpeg', [string]$Output)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$run = if ($Output) { [IO.Path]::GetFullPath($Output) } else { Join-Path $repo ('build/media-library-smoke/' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
if (Test-Path -LiteralPath $run) { throw 'Choose a fresh evidence directory.' }
New-Item -ItemType Directory -Path "$run/fixtures" -Force | Out-Null
$player = $null
Push-Location $repo
try {
    & $FixtureEncoder -hide_banner -loglevel error -f lavfi -i 'sine=frequency=440:sample_rate=44100:duration=12' -ac 2 -c:a libmp3lame -metadata 'title=Library fixture' -metadata 'artist=CrossAmp fixture' -metadata 'album=Fixture album' -metadata 'genre=Test' -metadata 'date=2026' "$run/fixtures/tone.mp3"
    if ($LASTEXITCODE -ne 0) { throw 'Fixture generation failed.' }
    [IO.File]::WriteAllBytes("$run/fixtures/cover.png", [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a3ioAAAAASUVORK5CYII='))
    flutter build windows --release --no-pub -t tool/media_library_smoke.dart --dart-define=CROSSAMP_TEST=true "--dart-define=CROSSAMP_TEST_SUPPORT=$run/profile" "--dart-define=CROSSAMP_LIBRARY_FIXTURE=$run/fixtures" "--dart-define=CROSSAMP_SMOKE_OUTPUT=$run/report.json"
    if ($LASTEXITCODE -ne 0) { throw 'Media library AOT build failed.' }
    $player = Start-Process -FilePath 'build/windows/x64/runner/Release/cross_amp.exe' -PassThru -WindowStyle Hidden -RedirectStandardOutput "$run/player.log" -RedirectStandardError "$run/player.err"
    if (-not $player.WaitForExit(120000)) { $player.Kill(); throw 'Media library smoke timed out.' }
    if (-not (Test-Path -LiteralPath "$run/report.json")) { throw 'Media library smoke produced no report.' }
    $report = Get-Content -LiteralPath "$run/report.json" -Raw | ConvertFrom-Json
    if (-not $report.passed) { throw "Media library smoke failed: $($report.error)" }
    Write-Output "Media library AOT/backend/watch/route smoke passed: $run/report.json"
} finally {
    if ($player -and -not $player.HasExited) { $player.Kill() }
    flutter build windows --release --no-pub
    $restoreResult = $LASTEXITCODE
    Pop-Location
    if ($restoreResult -ne 0) { throw 'Normal Windows application restoration failed.' }
}
