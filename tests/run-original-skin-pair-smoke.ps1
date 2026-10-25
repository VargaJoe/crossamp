param([string[]]$SkinPaths = @('.\sample\base-2.91.wsz', '.\sample\Bento_Classified.wsz'))
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
try {
    if ($SkinPaths.Count -lt 2) { throw 'Select at least two original WSZ files' }
    $skins = @($SkinPaths | ForEach-Object { (Resolve-Path -LiteralPath $_).Path })
    $before = @($skins | ForEach-Object { (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash })
    $runId = [Guid]::NewGuid().ToString('N')
    $relativeRoot = "build/android-phone-proof/windows-pair/$runId"
    $root = Join-Path $repo $relativeRoot
    $support = Join-Path $root 'state'
    $inputs = Join-Path $root 'inputs.json'
    $result = Join-Path $root 'result.json'
    New-Item -ItemType Directory -Force -Path $root | Out-Null
    @{
        skins = $skins
        output = $root
        fixture = Join-Path $repo 'native/audio_engine/tests/fixtures/tone.wav'
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $inputs -Encoding utf8NoBOM
    $exe = Join-Path $repo 'build/windows/x64/runner/Release/cross_amp.exe'
    $running = @(Get-Process -Name cross_amp -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -eq $exe })
    if ($running.Count) { throw 'Close the canonical Release app before this smoke build' }
    try {
        flutter build windows --release --no-pub -t tool/original_skin_pair_smoke.dart `
            '--dart-define=CROSSAMP_TEST=true' `
            "--dart-define=CROSSAMP_TEST_SUPPORT=$support" `
            "--dart-define=CROSSAMP_SKIN_PAIR_INPUTS=$inputs"
        if ($LASTEXITCODE -ne 0) { throw 'Original skin pair smoke build failed' }
        $process = Start-Process -FilePath $exe -PassThru -WindowStyle Hidden
        if (-not $process.WaitForExit(60000)) {
            # This is only the process created by this isolated runner.
            $process.Kill()
            $process.WaitForExit()
            throw 'Original skin pair smoke did not exit within 60 seconds'
        }
        if ($process.ExitCode -ne 0) { throw "Original skin pair process exited with code $($process.ExitCode)" }
        if (-not (Test-Path -LiteralPath $result)) { throw 'No skin pair report' }
        $report = Get-Content -LiteralPath $result -Raw | ConvertFrom-Json
        if (-not $report.passed) { throw "Original skin pair smoke failed: $($report.error)" }
        for ($i = 0; $i -lt $skins.Count; $i++) {
            $after = (Get-FileHash -LiteralPath $skins[$i] -Algorithm SHA256).Hash
            if ($before[$i] -ne $after) { throw 'Original skin bytes changed' }
        }
        Write-Output "Original skin pair passed: $($report.skins.Count) real main/EQ/playlist captures; native EQ gain/reset. Evidence: $relativeRoot"
    } finally {
        # The ordinary user's support directory was never opened by the test.
        flutter build windows --release --no-pub
        if ($LASTEXITCODE -ne 0) { throw 'Normal Release restoration failed' }
    }
} finally {
    Pop-Location
}
