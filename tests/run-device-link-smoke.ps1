param([string]$FixtureEncoder = 'ffmpeg', [string]$Output)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$run = if ($Output) { [IO.Path]::GetFullPath($Output) } else { Join-Path $repo ('build/device-link-smoke/' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
if (Test-Path -LiteralPath $run) { throw 'Choose a fresh evidence directory.' }
New-Item -ItemType Directory -Path "$run/fixtures", "$run/profile" -Force | Out-Null
[IO.File]::WriteAllText("$run/profile/system-controls.json", '{"hotkeys":false}')
$player = $null
Push-Location $repo
try {
  & $FixtureEncoder -hide_banner -loglevel error -f lavfi -i 'sine=frequency=440:sample_rate=44100:duration=20' -ac 2 -c:a pcm_s16le -metadata 'title=Device fixture' "$run/fixtures/tone.wav"
  if ($LASTEXITCODE -ne 0) { throw 'Fixture generation failed.' }
  flutter build windows --release --no-pub -t tool/device_link_smoke.dart --dart-define=CROSSAMP_TEST=true "--dart-define=CROSSAMP_TEST_SUPPORT=$run/profile" "--dart-define=CROSSAMP_LIBRARY_FIXTURE=$run/fixtures" "--dart-define=CROSSAMP_SMOKE_OUTPUT=$run/report.json"
  if ($LASTEXITCODE -ne 0) { throw 'Device link AOT build failed.' }
  $player = Start-Process -FilePath 'build/windows/x64/runner/Release/cross_amp.exe' -PassThru -WindowStyle Hidden -RedirectStandardOutput "$run/player.log" -RedirectStandardError "$run/player.err"
  if (-not $player.WaitForExit(180000)) { $player.Kill(); throw 'Device link proof timed out.' }
  if (-not (Test-Path -LiteralPath "$run/report.json")) { throw 'No device proof report.' }
  $report = Get-Content -LiteralPath "$run/report.json" -Raw | ConvertFrom-Json
  if (-not $report.passed) { throw "Device proof failed: $($report.error)" }
  Write-Output "Device link Windows AOT proof passed: $run/report.json"
} finally {
  if ($player -and -not $player.HasExited) { $player.Kill() }
  flutter build windows --release --no-pub
  $restoreResult = $LASTEXITCODE
  Pop-Location
  if ($restoreResult -ne 0) { throw 'Normal Windows application restoration failed.' }
}
