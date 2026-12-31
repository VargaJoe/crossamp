param(
    [int]$EmulatorPort = 5586,
    [string]$Avd = 'Pixel_4',
    [string]$Flutter = (Get-Command flutter -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source,
    [string]$AndroidSdk,
    [string]$Output,
    [string]$PreparedRun,
    [switch]$PrepareOnly
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$sdk = if ($AndroidSdk) { [IO.Path]::GetFullPath($AndroidSdk) } elseif ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
$adb = Join-Path $sdk 'platform-tools/adb.exe'
$emulator = Join-Path $sdk 'emulator/emulator.exe'
$serial = "emulator-$EmulatorPort"
$package = 'app.crossamp.devicelinkproof'
$run = if ($PreparedRun) { [IO.Path]::GetFullPath($PreparedRun) } elseif ($Output) { [IO.Path]::GetFullPath($Output) } else { Join-Path $repo ('build/android-device-proof/' + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
$buildRoot = [IO.Path]::GetFullPath((Join-Path $repo 'build')) + [IO.Path]::DirectorySeparatorChar
if (-not $run.StartsWith($buildRoot, [StringComparison]::OrdinalIgnoreCase)) { throw 'Evidence and generated application must stay inside this repository build directory.' }
if ($EmulatorPort -lt 5554 -or $EmulatorPort -gt 5682 -or $EmulatorPort % 2 -ne 0) { throw 'Choose an even Android emulator port from 5554 to 5682.' }
foreach ($path in @($Flutter, $adb, $emulator)) { if (-not (Test-Path -LiteralPath $path)) { throw "Required tool is missing: $path" } }
$app = Join-Path $run 'app'
$ownedEmulator = $null
$oldAndroidHome = $env:ANDROID_HOME
$phase = 'prepare'

function ConvertTo-NativeArguments([string[]]$Values) {
    ($Values | ForEach-Object { '"' + ([regex]::Replace([regex]::Replace($_, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1')) + '"' }) -join ' '
}

function Get-SourceMap {
    $sources = @{}
    foreach ($file in @('device_link.dart', 'device_link_trust.dart', 'device_trust_store.dart', 'device_link_player.dart', 'device_catalog.dart', 'device_stream.dart', 'device_remote.dart', 'device_music.dart', 'media_library.dart', 'collection_models.dart', 'feature_rpc.dart', 'player_controller.dart', 'window_layout.dart', 'collection_history.dart', 'karaoke/source_timeline.dart', 'karaoke/practice.dart')) {
        $sources["lib/services/$file"] = "lib/services/$file"
    }
    foreach ($file in Get-ChildItem -LiteralPath "$repo/lib/src/rust" -File -Recurse -Filter '*.dart') {
        $relative = [IO.Path]::GetRelativePath($repo, $file.FullName).Replace('\', '/')
        $sources[$relative] = $relative
    }
    $sources['tool/device_link_fixture.dart'] = 'lib/device_link_fixture.dart'
    $sources['tests/android-device-proof/main.dart'] = 'lib/main.dart'
    $trust = 'android/app/src/main/kotlin/app/crossamp/player/DeviceTrust.kt'
    $sources[$trust] = $trust
    return $sources
}

function Get-SourceHashes($Sources) {
    $hashes = @{}
    foreach ($source in $Sources.Keys) { $hashes[$source] = (Get-FileHash -LiteralPath (Join-Path $repo $source) -Algorithm SHA256).Hash.ToLowerInvariant() }
    return $hashes
}

function Assert-Sources($Sources, $Expected) {
    $current = Get-SourceHashes $Sources
    foreach ($source in $Sources.Keys) {
        if ($current[$source] -ne $Expected[$source]) { throw "Production/harness source changed after preparation: $source" }
        $copied = (Get-FileHash -LiteralPath (Join-Path $app $Sources[$source]) -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($copied -ne $Expected[$source]) { throw "Copied source does not match exact production source: $source" }
    }
}

try {
    $env:ANDROID_HOME = $sdk
    $sources = Get-SourceMap
    if ($PreparedRun) {
        $prepared = Get-Content -LiteralPath "$run/prepared.json" -Raw | ConvertFrom-Json -AsHashtable
        $hashes = $prepared.sourceSha256
        Assert-Sources $sources $hashes
    } else {
        if (Test-Path -LiteralPath $run) { throw 'Choose a fresh evidence directory.' }
        New-Item -ItemType Directory -Path $run -Force | Out-Null
        & $Flutter create --platforms android --empty --no-pub --project-name cross_amp --org app.crossamp $app 2>&1 | Tee-Object "$run/create.log"
        if ($LASTEXITCODE -ne 0) { throw 'Isolated Flutter application generation failed.' }
        $hashes = Get-SourceHashes $sources
        foreach ($source in $sources.Keys) {
            $destination = Join-Path $app $sources[$source]
            New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
            Copy-Item -LiteralPath (Join-Path $repo $source) -Destination $destination
        }
        @'
name: cross_amp
description: Isolated Android runtime proof with exact CrossAmp Dart sources.
publish_to: none
version: 1.0.0+1
environment:
  sdk: '>=3.4.0 <4.0.0'
dependencies:
  flutter:
    sdk: flutter
  flutter_rust_bridge: '2.12.0'
  path: ^1.9.1
  crypto: ^3.0.8
  cryptography: ^2.9.0
flutter:
  uses-material-design: true
'@ | Set-Content -LiteralPath "$app/pubspec.yaml"
        # This harness intentionally has no native Rust plugin or decoder. The
        # generated bridge Dart files are present because PlayerController uses
        # their types; its native implementation is never constructed/invoked.
        "analyzer:`n  exclude:`n    - lib/src/rust/**`n" | Set-Content -LiteralPath "$app/analysis_options.yaml"
        @'
org.gradle.jvmargs=-Xmx2G -XX:MaxMetaspaceSize=1G -XX:ReservedCodeCacheSize=256m
org.gradle.workers.max=2
android.useAndroidX=true
android.enableJetifier=true
'@ | Set-Content -LiteralPath "$app/android/gradle.properties"
        $gradle = Get-Content -LiteralPath "$app/android/app/build.gradle.kts" -Raw
        $gradle = [regex]::Replace($gradle, 'applicationId\s*=\s*"[^"]+"', "applicationId = `"$package`"")
        Set-Content -LiteralPath "$app/android/app/build.gradle.kts" -Value $gradle
        @'
package app.crossamp.cross_amp

import app.crossamp.player.DeviceTrust
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val store = DeviceTrust(this)
        MethodChannel(engine.dartExecutor.binaryMessenger, "crossamp/android")
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "readTrust" -> result.success(store.read())
                        "writeTrust" -> { store.write(call.arguments as String?); result.success(null) }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) { result.error("storage", "Cannot access device store", null) }
            }
    }
}
'@ | Set-Content -LiteralPath "$app/android/app/src/main/kotlin/app/crossamp/cross_amp/MainActivity.kt"
        $manifest = Get-Content -LiteralPath "$app/android/app/src/main/AndroidManifest.xml" -Raw
        $manifest = $manifest.Replace('<application', '<uses-permission android:name="android.permission.INTERNET"/><application android:usesCleartextTraffic="true"')
        $manifest = $manifest.Replace('android:name=".MainActivity"', 'android:name="app.crossamp.cross_amp.MainActivity"')
        Set-Content -LiteralPath "$app/android/app/src/main/AndroidManifest.xml" -Value $manifest
        Push-Location $app
        try {
            & $Flutter pub get 2>&1 | Tee-Object "$run/pub.log"
            if ($LASTEXITCODE -ne 0) { throw 'Isolated proof dependency resolution failed.' }
            & $Flutter analyze --no-pub 2>&1 | Tee-Object "$run/analyze.log"
            if ($LASTEXITCODE -ne 0) { throw 'Isolated proof analysis failed.' }
        } finally { Pop-Location }
        Assert-Sources $sources $hashes
        @{ prepared=$true; sourceSha256=$hashes; runnerSha256=(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant(); package=$package; app=$app } |
            ConvertTo-Json -Depth 6 | Set-Content -LiteralPath "$run/prepared.json"
    }
    if ($PrepareOnly) { Write-Output "Prepared exact-source Android device proof; no Gradle build or emulator started. Evidence: $run"; return }
    $phase = 'build'
    Push-Location $app
    try {
        & $Flutter build apk --debug --target-platform android-x64 --no-pub 2>&1 | Tee-Object "$run/build.log"
        if ($LASTEXITCODE -ne 0) { throw 'Isolated x64 Android proof build failed.' }
    } finally { Pop-Location }
    Assert-Sources $sources $hashes
    if ((& $adb devices | Out-String) -match [regex]::Escape($serial)) { throw "$serial already exists; existing emulators are never reused." }
    foreach ($port in @($EmulatorPort, ($EmulatorPort + 1))) {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $port)
        try { $listener.Start() } finally { $listener.Stop() }
    }
    $phase = 'boot'
    $emuArgs = @('-avd', $Avd, '-read-only', '-no-snapshot', '-no-snapshot-save', '-no-window', '-no-audio', '-no-boot-anim', '-port', "$EmulatorPort")
    $ownedEmulator = Start-Process -FilePath $emulator -ArgumentList (ConvertTo-NativeArguments $emuArgs) -PassThru -WindowStyle Hidden -RedirectStandardOutput "$run/emulator.log" -RedirectStandardError "$run/emulator.err"
    $deadline = [DateTime]::UtcNow.AddSeconds(360)
    do {
        if ($ownedEmulator.HasExited) { throw 'Owned proof emulator exited during startup.' }
        $boot = (& $adb -s $serial shell getprop sys.boot_completed 2>$null | Out-String).Trim()
        $ready = (& $adb -s $serial shell cmd package path android 2>$null | Out-String).Trim()
        if ($boot -eq '1' -and $ready -match '^package:') { break }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($boot -ne '1' -or $ready -notmatch '^package:') { throw 'Owned proof emulator did not become ready.' }
    & $adb -s $serial shell getprop ro.build.fingerprint | Set-Content "$run/device.txt"
    & $adb -s $serial logcat -c
    $phase = 'install'
    & $adb -s $serial install -r -t "$app/build/app/outputs/flutter-apk/app-debug.apk" 2>&1 | Tee-Object "$run/install.log"
    if ($LASTEXITCODE -ne 0) { throw 'Isolated proof APK install failed.' }
    $phase = 'proof'
    & $adb -s $serial shell am start -W -n "$package/app.crossamp.cross_amp.MainActivity" 2>&1 | Tee-Object "$run/launch.log"
    if ($LASTEXITCODE -ne 0) { throw 'Isolated proof Activity did not launch.' }
    $deadline = [DateTime]::UtcNow.AddSeconds(240)
    $proof = $null
    do {
        # Flutter's Android embedder sets Directory.systemTemp to code_cache on
        # this SDK; retain the cache fallback for other supported embeddings.
        $result = (& $adb -s $serial shell run-as $package cat code_cache/device-link-proof.json 2>$null | Out-String).Trim()
        if ($LASTEXITCODE -ne 0) {
            $result = (& $adb -s $serial shell run-as $package cat cache/device-link-proof.json 2>$null | Out-String).Trim()
        }
        if ($LASTEXITCODE -eq 0 -and $result.StartsWith('{')) {
            $proof = $result | ConvertFrom-Json -AsHashtable
            $result | Set-Content -LiteralPath "$run/android-result.json"
            break
        }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    & $adb -s $serial logcat -d -v threadtime | Set-Content "$run/logcat.txt"
    Assert-Sources $sources $hashes
    $passed = $proof -and $proof.passed -eq $true -and $proof.tests -eq 8 -and $proof.platform -eq 'android'
    @{ passed=[bool]$passed; tests=if ($proof) { $proof.tests } else { 0 }; android=$proof; serial=$serial; avd=$Avd;
       sourceSha256=$hashes; runnerSha256=(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash.ToLowerInvariant();
       apkSha256=(Get-FileHash -LiteralPath "$app/build/app/outputs/flutter-apk/app-debug.apk" -Algorithm SHA256).Hash.ToLowerInvariant();
       evidence=@('android-result.json','build.log','analyze.log','device.txt','logcat.txt','prepared.json') } |
        ConvertTo-Json -Depth 8 | Set-Content -LiteralPath "$run/result.json"
    if (-not $passed) { throw "Android device-link runtime proof failed; inspect $run/result.json" }
    Write-Output "Android device-link runtime proof passed: 8 checks. Evidence: $run"
} catch {
    if ((Test-Path -LiteralPath $run) -and -not (Test-Path -LiteralPath "$run/result.json")) {
        @{ passed=$false; phase=$phase; error=$_.Exception.Message; serial=$serial; avd=$Avd } |
            ConvertTo-Json -Depth 4 | Set-Content -LiteralPath "$run/result.json"
    }
    throw
} finally {
    if ($ownedEmulator -and -not $ownedEmulator.HasExited) {
        if (-not (Test-Path -LiteralPath "$run/logcat.txt")) { & $adb -s $serial logcat -d -v threadtime 2>&1 | Set-Content "$run/logcat.txt" }
        & $adb -s $serial emu kill 2>$null | Out-Null
        if (-not $ownedEmulator.WaitForExit(10000)) { Stop-Process -Id $ownedEmulator.Id }
    }
    $env:ANDROID_HOME = $oldAndroidHome
}
