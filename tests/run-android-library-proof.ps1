param(
    [int]$EmulatorPort = 5584,
    [string]$Avd = 'Pixel_4',
    [string]$FixtureEncoder = 'ffmpeg',
    [string]$Output
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$sdk = if ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
$adb = Join-Path $sdk 'platform-tools/adb.exe'
$emulator = Join-Path $sdk 'emulator/emulator.exe'
$serial = "emulator-$EmulatorPort"
$run = if ($Output) { [IO.Path]::GetFullPath($Output) } else { Join-Path $repo ("build/android-library-proof/" + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
if ($EmulatorPort -lt 5554 -or $EmulatorPort -gt 5682 -or $EmulatorPort % 2 -ne 0) { throw 'Choose an even Android emulator port from 5554 to 5682.' }
if (Test-Path -LiteralPath $run) { throw 'Choose a new evidence directory.' }
if ((& $adb devices | Out-String) -match [regex]::Escape($serial)) { throw "$serial already exists; choose another port. Existing devices are never reused." }
foreach ($port in @($EmulatorPort, ($EmulatorPort + 1))) {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $port)
    try { $listener.Start() } finally { $listener.Stop() }
}
New-Item -ItemType Directory -Path $run -Force | Out-Null
$ownedEmulator = $null
$oldAndroidHome = $env:ANDROID_HOME
$backend = Join-Path $repo 'android/app/src/main/kotlin/app/crossamp/player/AndroidLibraryAccess.kt'
$compiledHash = (Get-FileHash -LiteralPath $backend -Algorithm SHA256).Hash.ToLowerInvariant()
$phase = 'fixtures'

function ConvertTo-NativeArguments([string[]]$Values) {
    ($Values | ForEach-Object {
        '"' + ([regex]::Replace([regex]::Replace($_, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1')) + '"'
    }) -join ' '
}

function Install-ProofApk([string]$Path) {
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        & $adb -s $serial install -r -t $Path 2>&1 | Tee-Object -Append "$run/install.log"
        if ($LASTEXITCODE -eq 0) { return }
        if ($ownedEmulator.HasExited) { throw 'Owned emulator exited during proof install.' }
        if ($attempt -lt 3) { Start-Sleep -Seconds 2 }
    }
    throw "Proof APK install failed: $Path"
}

try {
    $env:ANDROID_HOME = $sdk
    $assets = Join-Path $run 'assets'
    & python "$repo/tests/android-library-proof/generate_fixture.py" --output $assets --ffmpeg $FixtureEncoder 2>&1 | Tee-Object "$run/fixtures.log"
    if ($LASTEXITCODE -ne 0) { throw 'Synthetic audio fixture generation failed.' }
    $emulatorArguments = @('-avd', $Avd, '-read-only', '-no-snapshot', '-no-snapshot-save', '-no-window', '-no-audio', '-port', "$EmulatorPort")
    $ownedEmulator = Start-Process -FilePath $emulator -ArgumentList (ConvertTo-NativeArguments $emulatorArguments) -PassThru -WindowStyle Hidden -RedirectStandardOutput "$run/emulator.log" -RedirectStandardError "$run/emulator.err"
    $phase = 'build'
    & "$repo/android/gradlew.bat" -p "$repo/tests/android-library-proof" --no-daemon "-PfixtureAssets=$assets" assembleDebug assembleDebugAndroidTest 2>&1 | Tee-Object "$run/gradle.log"
    if ($LASTEXITCODE -ne 0) { throw 'Isolated library proof APK build failed.' }
    $deadline = [DateTime]::UtcNow.AddSeconds(180)
    $phase = 'boot'
    do {
        if ($ownedEmulator.HasExited) { throw 'Owned emulator exited during startup.' }
        $booted = (& $adb -s $serial shell getprop sys.boot_completed 2>$null | Out-String).Trim()
        if ($booted -eq '1') { break }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($booted -ne '1') { throw 'Owned emulator did not boot.' }
    # Boot completion may precede a stable package-manager binder after a cold
    # boot. Wait for the actual service before streaming either proof package.
    $deadline = [DateTime]::UtcNow.AddSeconds(45)
    do {
        if ($ownedEmulator.HasExited) { throw 'Owned emulator exited before package manager readiness.' }
        $packageReady = (& $adb -s $serial shell cmd package path android 2>$null | Out-String).Trim()
        if ($packageReady -match '^package:') { break }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($packageReady -notmatch '^package:') { throw 'Owned emulator package manager did not become ready.' }
    & $adb -s $serial shell getprop ro.build.fingerprint | Set-Content "$run/device.txt"
    & $adb -s $serial logcat -c
    $phase = 'install'
    Install-ProofApk "$repo/tests/android-library-proof/build/outputs/apk/debug/android-library-proof-debug.apk"
    Install-ProofApk "$repo/tests/android-library-proof/build/outputs/apk/androidTest/debug/android-library-proof-debug-androidTest.apk"
    $began = [DateTime]::UtcNow
    $phase = 'instrumentation'
    & $adb -s $serial shell am instrument -w -r -e class app.crossamp.libraryproof.LibraryProofTest app.crossamp.libraryproof.test/app.crossamp.libraryproof.ProofRunner 2>&1 | Tee-Object "$run/instrumentation.log" | Where-Object { $_ -match 'test=|stack=|OK \(|FAILURES|Tests run:|INSTRUMENTATION_CODE|INSTRUMENTATION_FAILED|Process crashed' }
    $firstExit = $LASTEXITCODE
    $firstLog = Get-Content "$run/instrumentation.log" -Raw
    $firstPassed = $firstExit -eq 0 -and $firstLog -match 'OK \(17 tests\)' -and $firstLog -notmatch 'FAILURES!!!|INSTRUMENTATION_FAILED|Process crashed'
    $restartPassed = $false
    if ($firstPassed) {
        # Explicit process death: persisted SAF permission, registry and durable
        # queue bytes must survive a separate instrumentation process.
        & $adb -s $serial shell am force-stop app.crossamp.libraryproof
        if ($LASTEXITCODE -ne 0) { throw 'Could not stop the proof target for the restart check.' }
        & $adb -s $serial shell am instrument -w -r -e class app.crossamp.libraryproof.LibraryRestartProofTest app.crossamp.libraryproof.test/app.crossamp.libraryproof.ProofRunner 2>&1 | Tee-Object "$run/restart.log" | Where-Object { $_ -match 'test=|stack=|OK \(|FAILURES|Tests run:|INSTRUMENTATION_CODE|INSTRUMENTATION_FAILED|Process crashed' }
        $restartExit = $LASTEXITCODE
        $restartLog = Get-Content "$run/restart.log" -Raw
        $restartPassed = $restartExit -eq 0 -and $restartLog -match 'OK \(1 test\)' -and $restartLog -notmatch 'FAILURES!!!|INSTRUMENTATION_FAILED|Process crashed'
    }
    & $adb -s $serial logcat -d -v threadtime | Set-Content "$run/logcat.txt"
    $finalHash = (Get-FileHash -LiteralPath $backend -Algorithm SHA256).Hash.ToLowerInvariant()
    $sourceHashes = @{}
    Get-ChildItem -LiteralPath "$repo/tests/android-library-proof/src" -Recurse -File | ForEach-Object {
        $sourceHashes[[IO.Path]::GetRelativePath($repo, $_.FullName)] = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    foreach ($file in @('build.gradle.kts', 'settings.gradle.kts', 'gradle.properties', 'generate_fixture.py')) {
        $sourceHashes["tests/android-library-proof/$file"] = (Get-FileHash -LiteralPath "$repo/tests/android-library-proof/$file" -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $sourceHashes['tests/run-android-library-proof.ps1'] = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $fixtureHashes = @{}
    Get-ChildItem -LiteralPath $assets -File | ForEach-Object {
        $fixtureHashes[$_.Name] = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $passed = $firstPassed -and $restartPassed -and $compiledHash -eq $finalHash
    @{ passed=$passed; tests=18; mainTestsPassed=$firstPassed; restartPassed=$restartPassed;
       durationSeconds=([DateTime]::UtcNow-$began).TotalSeconds; serial=$serial; avd=$Avd;
       backendSha256=$finalHash; compiledBackendSha256=$compiledHash; harnessSha256=$sourceHashes; fixtureSha256=$fixtureHashes;
       scope='Exact production AndroidLibraryAccess.kt on owned emulator with external-UID DocumentsProvider, real persisted read/write grants, verified provider commit/rollback and durable explicit recovery after process restart. Flutter MethodChannel transport stubbed; no full-app UI/physical phone claim.';
       evidence=@('instrumentation.log','restart.log','logcat.txt','gradle.log','device.txt','fixtures.log') } |
        ConvertTo-Json -Depth 6 | Set-Content "$run/result.json"
    if (-not $passed) { throw "Android library proof failed; see $run" }
    Write-Output "Android SAF library proof passed: 18 tests including picker MIME coverage, write grants, rollback/recovery and process restart. Evidence: $run"
} catch {
    if (-not (Test-Path -LiteralPath "$run/result.json")) {
        @{ passed=$false; phase=$phase; error=$_.Exception.Message; serial=$serial; avd=$Avd; compiledBackendSha256=$compiledHash } |
            ConvertTo-Json -Depth 4 | Set-Content "$run/result.json"
    }
    throw
} finally {
    if ($ownedEmulator -and -not $ownedEmulator.HasExited) {
        if (-not (Test-Path -LiteralPath "$run/logcat.txt")) {
            & $adb -s $serial logcat -d -v threadtime 2>&1 | Set-Content "$run/logcat.txt"
        }
        & $adb -s $serial emu kill 2>$null | Out-Null
        if (-not $ownedEmulator.WaitForExit(10000)) { Stop-Process -Id $ownedEmulator.Id }
    }
    $env:ANDROID_HOME = $oldAndroidHome
}
