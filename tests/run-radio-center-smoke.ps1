param(
    [int]$Port = 18835,
    [string]$FixtureEncoder = 'C:/Users/varga/AppData/Local/Microsoft/WinGet/Links/ffmpeg.exe',
    [string]$Output
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$run = if ($Output) { [IO.Path]::GetFullPath($Output) } else {
    Join-Path $repo ('build/radio-center-smoke/' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
}
if (Test-Path -LiteralPath $run) { throw 'Choose a new evidence directory.' }
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $Port)
try { $listener.Start() } finally { $listener.Stop() }
New-Item -ItemType Directory -Path $run -Force | Out-Null
$server = $null
$player = $null
Push-Location $repo
try {
    $serverArgs = @('tests/remote_fixture_server.py', '--ffmpeg', $FixtureEncoder,
        '--port', "$Port", '--root', "$run/fixtures")
    $quoted = ($serverArgs | ForEach-Object {
        '"' + ([regex]::Replace([regex]::Replace($_, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1')) + '"'
    }) -join ' '
    $server = Start-Process -FilePath (Get-Command python).Source -ArgumentList $quoted -PassThru -WindowStyle Hidden -RedirectStandardOutput "$run/server.log" -RedirectStandardError "$run/server.err"
    $deadline = [DateTime]::UtcNow.AddSeconds(20)
    while ([DateTime]::UtcNow -lt $deadline -and -not $server.HasExited) {
        if ((Test-Path "$run/server.log") -and (Get-Content "$run/server.log" -Raw) -match '"ready": true') { break }
        Start-Sleep -Milliseconds 100
    }
    if ($server.HasExited -or -not ((Get-Content "$run/server.log" -Raw) -match '"ready": true')) { throw 'Radio fixture did not start.' }
    flutter build windows --release --no-pub -t tool/radio_center_smoke.dart --dart-define=CROSSAMP_TEST=true "--dart-define=CROSSAMP_TEST_SUPPORT=$run/profile" "--dart-define=CROSSAMP_SMOKE_OUTPUT=$run/report.json" "--dart-define=CROSSAMP_FIXTURE_URL=http://127.0.0.1:$Port"
    if ($LASTEXITCODE -ne 0) { throw 'Radio AOT build failed.' }
    $player = Start-Process -FilePath 'build/windows/x64/runner/Release/cross_amp.exe' -PassThru -WindowStyle Hidden
    if (-not $player.WaitForExit(120000)) { $player.Kill(); throw 'Radio smoke timed out.' }
    if (-not (Test-Path "$run/report.json")) { throw 'Radio smoke produced no report.' }
    $report = Get-Content "$run/report.json" -Raw | ConvertFrom-Json
    if (-not $report.passed) { throw "Radio smoke failed: $($report.error)" }
    Write-Output "Radio AOT/decoder/route smoke passed. Evidence: $run/report.json"
} finally {
    if ($player -and -not $player.HasExited) { $player.Kill() }
    if ($server -and -not $server.HasExited) { $server.Kill() }
    flutter build windows --release --no-pub
    $restoreResult = $LASTEXITCODE
    Pop-Location
    if ($restoreResult -ne 0) { throw 'Normal Windows application restoration failed.' }
}
