param(
    [int]$EmulatorPort = 5582,
    [string]$Avd = 'Pixel_4',
    [string]$SystemImage,
    [string]$Output
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$sdk = if ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
$adb = Join-Path $sdk 'platform-tools/adb.exe'
$emulator = Join-Path $sdk 'emulator/emulator.exe'
$serial = "emulator-$EmulatorPort"
$run = if ($Output) { [IO.Path]::GetFullPath($Output) } else { Join-Path $repo ('build/android-system-proof/' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
if (Test-Path -LiteralPath $run) { throw 'Choose a new evidence directory.' }
New-Item -ItemType Directory -Path $run -Force | Out-Null
$ownedEmulator = $null
$oldSdk = $env:ANDROID_HOME
$oldAvdHome = $env:ANDROID_AVD_HOME
$files = @('CrossAmpMediaService.kt', 'AudioFocusRecovery.kt', 'AndroidSystemControls.kt', 'SleepDeadline.kt', 'SystemPlayback.kt')
function Source-Hashes {
    $hashes = @{}
    foreach ($file in $files) { $hashes[$file] = (Get-FileHash -LiteralPath "$repo/android/app/src/main/kotlin/app/crossamp/player/$file").Hash.ToLowerInvariant() }
    return $hashes
}
function ConvertTo-NativeArguments([string[]]$Values) {
    ($Values | ForEach-Object { '"' + ([regex]::Replace([regex]::Replace($_, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1')) + '"' }) -join ' '
}
try {
    $env:ANDROID_HOME = $sdk
    if ((& $adb devices | Out-String) -match [regex]::Escape($serial)) { throw "$serial already exists; choose another emulator port." }
    $compiledHashes = Source-Hashes
    & "$repo/android/gradlew.bat" -p "$repo/tests/android-system-proof" --no-daemon testDebugUnitTest assembleDebug assembleDebugAndroidTest 2>&1 | Tee-Object -FilePath "$run/gradle.log"
    if ($LASTEXITCODE -ne 0) { throw 'Isolated Android system proof build failed.' }
    if ($SystemImage) {
        # Both metadata and writable AVD data stay inside this fresh evidence run.
        $env:ANDROID_AVD_HOME = Join-Path $run 'avd-home'
        New-Item -ItemType Directory -Path $env:ANDROID_AVD_HOME -Force | Out-Null
        $Avd = 'crossamp-system-proof'
        & "$sdk/cmdline-tools/latest/bin/avdmanager.bat" create avd --name $Avd --package $SystemImage --path "$run/avd" --device pixel_4 2>&1 | Tee-Object "$run/avd-create.log"
        if ($LASTEXITCODE -ne 0) { throw 'Isolated AVD creation failed; the requested system image must already be installed.' }
    }
    $emuArgs = @('-avd', $Avd, '-read-only', '-no-snapshot', '-no-snapshot-save', '-no-window', '-no-audio', '-no-boot-anim', '-port', "$EmulatorPort")
    $ownedEmulator = Start-Process -FilePath $emulator -ArgumentList (ConvertTo-NativeArguments $emuArgs) -PassThru -WindowStyle Hidden -RedirectStandardOutput "$run/emulator.log" -RedirectStandardError "$run/emulator.err"
    $deadline = [DateTime]::UtcNow.AddSeconds(360)
    do {
        if ($ownedEmulator.HasExited) { throw 'Owned emulator exited during startup.' }
        $booted = (& $adb -s $serial shell getprop sys.boot_completed 2>$null | Out-String).Trim()
        if ($booted -eq '1') { break }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($booted -ne '1') {
        & $adb -s $serial logcat -d -v threadtime 2>&1 | Set-Content "$run/boot-logcat.txt"
        throw 'Owned emulator did not boot.'
    }
    foreach ($setting in @('window_animation_scale','transition_animation_scale','animator_duration_scale')) { & $adb -s $serial shell settings put global $setting 0 }
    # Cold Google APIs images finish first-boot jobs after sys.boot_completed.
    # Avoid starting system-UI assertions while those jobs monopolize the guest.
    Start-Sleep -Seconds 20
    & $adb -s $serial shell getprop ro.build.fingerprint | Set-Content "$run/device.txt"
    & $adb -s $serial logcat -c
    foreach ($apk in @('debug/android-system-proof-debug.apk', 'androidTest/debug/android-system-proof-debug-androidTest.apk')) {
        & $adb -s $serial install -r "$repo/tests/android-system-proof/build/outputs/apk/$apk" 2>&1 | Tee-Object -Append "$run/install.log"
        if ($LASTEXITCODE -ne 0) { throw 'Proof APK install failed.' }
    }
    $began = [DateTime]::UtcNow
    & $adb -s $serial shell am instrument -w -r -e class app.crossamp.systemproof.SystemControlsProofTest app.crossamp.systemproof.test/android.test.InstrumentationTestRunner 2>&1 | Tee-Object "$run/instrumentation.log"
    $instrumentExit = $LASTEXITCODE
    & $adb -s $serial logcat -d -v threadtime | Set-Content "$run/logcat.txt"
    $text = Get-Content -LiteralPath "$run/instrumentation.log" -Raw
    $passed = $instrumentExit -eq 0 -and $text -match 'OK \(13 tests\)' -and $text -notmatch 'FAILURES!!!|INSTRUMENTATION_FAILED|Process crashed'
    $hashes = Source-Hashes
    foreach ($file in $files) { if ($hashes[$file] -ne $compiledHashes[$file]) { $passed = $false } }
    $jvmTests = 0
    foreach ($report in Get-ChildItem -LiteralPath "$repo/tests/android-system-proof/build/test-results/testDebugUnitTest" -Filter 'TEST-*.xml') {
        [xml]$xml = Get-Content -LiteralPath $report.FullName
        $jvmTests += [int]$xml.testsuite.tests
        if ([int]$xml.testsuite.failures -ne 0 -or [int]$xml.testsuite.errors -ne 0) { $passed = $false }
    }
    if ($jvmTests -ne 18) { $passed = $false }
    @{ passed=$passed; instrumentationTests=13; jvmTests=$jvmTests; serial=$serial; avd=$Avd;
       durationSeconds=([DateTime]::UtcNow-$began).TotalSeconds; sourceSha256=$hashes;
       scope='Actual Android MediaSession, foreground service, focus, timer, output system UI. Flutter channel and native pause use disclosed stand-ins; no Rust/JNI audio or physical device claim.';
       evidence=@('gradle.log','instrumentation.log','logcat.txt','device.txt') } |
        ConvertTo-Json -Depth 6 | Set-Content "$run/result.json"
    if (-not $passed) { throw "Android system proof failed; see $run/instrumentation.log" }
    Write-Output "Android system proof passed: 18 JVM and 13 emulator tests. Evidence: $run"
} finally {
    if ($ownedEmulator -and -not $ownedEmulator.HasExited) {
        & $adb -s $serial emu kill 2>$null | Out-Null
        if (-not $ownedEmulator.WaitForExit(10000)) { Stop-Process -Id $ownedEmulator.Id }
    }
    $env:ANDROID_HOME = $oldSdk
    $env:ANDROID_AVD_HOME = $oldAvdHome
}
