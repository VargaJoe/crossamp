param([string]$FixtureEncoder = 'ffmpeg', [string]$Output)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$run = if ($Output) { [IO.Path]::GetFullPath($Output) } else { Join-Path $repo ('build/system-controls-smoke/' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
if (Test-Path -LiteralPath $run) { throw 'Choose a fresh evidence directory.' }
New-Item -ItemType Directory -Path "$run/fixtures", "$run/profile" -Force | Out-Null
[IO.File]::WriteAllText("$run/profile/system-controls.json", '{"hotkeys":false}')
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class CrossAmpSystemSmoke {
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr wparam, IntPtr lparam);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
}
'@
$player = $null
Push-Location $repo
try {
  & $FixtureEncoder -hide_banner -loglevel error -f lavfi -i 'sine=frequency=440:sample_rate=44100:duration=20' -ac 2 -c:a pcm_s16le -metadata 'title=System fixture' "$run/fixtures/tone.wav"
  if ($LASTEXITCODE -ne 0) { throw 'Fixture generation failed.' }
  flutter build windows --release --no-pub -t tool/system_controls_smoke.dart --dart-define=CROSSAMP_TEST=true "--dart-define=CROSSAMP_TEST_SUPPORT=$run/profile" "--dart-define=CROSSAMP_LIBRARY_FIXTURE=$run/fixtures" "--dart-define=CROSSAMP_SMOKE_OUTPUT=$run/report.json"
  if ($LASTEXITCODE -ne 0) { throw 'System controls AOT build failed.' }
  $player = Start-Process -FilePath 'build/windows/x64/runner/Release/cross_amp.exe' -PassThru -WindowStyle Hidden -RedirectStandardOutput "$run/player.log" -RedirectStandardError "$run/player.err"
  $deadline = [DateTime]::UtcNow.AddSeconds(120)
  $lastStage = ''; $window = [IntPtr]::Zero
  while (-not $player.HasExited -and [DateTime]::UtcNow -lt $deadline) {
    $player.Refresh()
    if ($player.MainWindowHandle -ne [IntPtr]::Zero) { $window = $player.MainWindowHandle }
    if (Test-Path -LiteralPath "$run/request.json") {
      $stage = (Get-Content -LiteralPath "$run/request.json" -Raw | ConvertFrom-Json).stage
      if ($stage -ne $lastStage -and $window -ne [IntPtr]::Zero) {
        $lastStage = $stage
        switch ($stage) {
          nativePause { if (-not [CrossAmpSystemSmoke]::PostMessage($window, 0x0312, [IntPtr]0x0CA4, [IntPtr]::Zero)) { throw 'Native Pause dispatch failed.' } }
          nativeNext { if (-not [CrossAmpSystemSmoke]::PostMessage($window, 0x0312, [IntPtr]0x0CA5, [IntPtr]::Zero)) { throw 'Native Next dispatch failed.' } }
          trayOpen {
            if ([CrossAmpSystemSmoke]::IsWindowVisible($window)) { throw 'Native player was not hidden to tray.' }
            if (-not [CrossAmpSystemSmoke]::PostMessage($window, 0x8034, [IntPtr]::Zero, [IntPtr]0x10400)) { throw 'Tray Open dispatch failed.' }
          }
        }
      }
    }
    Start-Sleep -Milliseconds 50
  }
  if (-not $player.HasExited) { $player.Kill(); throw 'System smoke timed out.' }
  if (-not (Test-Path -LiteralPath "$run/report.json")) { throw 'No system smoke report.' }
  $report = Get-Content -LiteralPath "$run/report.json" -Raw | ConvertFrom-Json
  if (-not $report.passed) { throw "System smoke failed: $($report.error)" }
  Write-Output "System controls Windows AOT proof passed: $run/report.json"
} finally {
  if ($player -and -not $player.HasExited) { $player.Kill() }
  flutter build windows --release --no-pub
  $restoreResult = $LASTEXITCODE
  Pop-Location
  if ($restoreResult -ne 0) { throw 'Normal Windows application restoration failed.' }
}
