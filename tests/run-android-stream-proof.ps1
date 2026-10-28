param(
    [int]$Port = 18795,
    [int]$EmulatorPort = 5580,
    [string]$Avd = 'Pixel_4',
    [string]$FixtureEncoder = 'C:/Users/varga/AppData/Local/Microsoft/WinGet/Links/ffmpeg.exe',
    [string]$JniLibs,
    [switch]$JniProof,
    [string]$Output
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$sdk = if ($env:ANDROID_SDK_ROOT) { $env:ANDROID_SDK_ROOT } else { Join-Path $env:LOCALAPPDATA 'Android/Sdk' }
$adb = Join-Path $sdk 'platform-tools/adb.exe'
$emulator = Join-Path $sdk 'emulator/emulator.exe'
$serial = "emulator-$EmulatorPort"
$run = if ($Output) { [IO.Path]::GetFullPath($Output) } else { Join-Path $repo ("build/android-stream-proof/" + (Get-Date -Format 'yyyyMMdd-HHmmss')) }
if (Test-Path -LiteralPath $run) { throw 'Choose a new evidence directory.' }
New-Item -ItemType Directory -Path $run -Force | Out-Null
$server = $null
$ownedEmulator = $null
$oldSdk = $env:ANDROID_HOME
$testClass = if ($JniProof) { 'app.crossamp.streamproof.NativeDecoderProofTest' } else { 'app.crossamp.streamproof.DecoderProofTest' }
$expectedTests = if ($JniProof) { 3 } else { 13 }
if ($JniProof -and -not $JniLibs) { throw '-JniProof requires -JniLibs pointing to a directory containing x86_64/librust_lib_cross_amp.so built with the Rust Android proof feature.' }
if ($JniLibs) { $JniLibs = (Resolve-Path -LiteralPath $JniLibs).Path }
$nativeLibraryHash = if ($JniLibs) {
    (Get-FileHash -LiteralPath (Join-Path $JniLibs 'x86_64/librust_lib_cross_amp.so') -Algorithm SHA256).Hash.ToLowerInvariant()
} else { $null }

function ConvertTo-NativeArguments([string[]]$Values) {
    ($Values | ForEach-Object {
        '"' + ([regex]::Replace([regex]::Replace($_, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1')) + '"'
    }) -join ' '
}

try {
    $env:ANDROID_HOME = $sdk
    # Refuse to reuse a user's device or bind an already occupied fixture port.
    if ((& $adb devices | Out-String) -match [regex]::Escape($serial)) { throw "$serial already exists; choose another emulator port." }
    foreach ($p in @($Port, ($Port + 1), ($Port + 2))) {
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $p)
        try { $listener.Start() } finally { $listener.Stop() }
    }
    $openssl = Join-Path $env:ProgramFiles 'Git/mingw64/bin/openssl.exe'
    if (-not (Test-Path -LiteralPath $openssl)) { $openssl = (Get-Command openssl).Source }
    [IO.File]::WriteAllText("$run/leaf.ext", "basicConstraints=critical,CA:FALSE`nkeyUsage=critical,digitalSignature,keyEncipherment`nextendedKeyUsage=serverAuth`nsubjectAltName=IP:10.0.2.2,IP:127.0.0.1,DNS:localhost`n")
    foreach ($name in @('trusted', 'untrusted')) {
        & $openssl req -x509 -newkey rsa:2048 -nodes -keyout "$run/$name-ca.key" -out "$run/$name-ca.pem" -days 2 -subj "/CN=CrossAmp Android $name fixture CA" -addext 'basicConstraints=critical,CA:TRUE' 2> "$run/$name-cert.log"
        if ($LASTEXITCODE -ne 0) { throw 'TLS fixture CA generation failed' }
        & $openssl req -newkey rsa:2048 -nodes -keyout "$run/$name.key" -out "$run/$name.csr" -subj '/CN=localhost' 2>> "$run/$name-cert.log"
        if ($LASTEXITCODE -ne 0) { throw 'TLS fixture CSR generation failed' }
        & $openssl x509 -req -in "$run/$name.csr" -CA "$run/$name-ca.pem" -CAkey "$run/$name-ca.key" -CAcreateserial -out "$run/$name.pem" -days 2 -extfile "$run/leaf.ext" 2>> "$run/$name-cert.log"
        if ($LASTEXITCODE -ne 0) { throw 'TLS fixture leaf signing failed' }
    }
    $resources = Join-Path $run 'res'
    New-Item -ItemType Directory -Path "$resources/raw" -Force | Out-Null
    Copy-Item -LiteralPath "$run/trusted-ca.pem" -Destination "$resources/raw/fixture_ca.pem"
    $args = @("$repo/tests/android-stream-proof/fixture_server.py", '--root', $run, '--port', "$Port", '--ffmpeg', $FixtureEncoder)
    $server = Start-Process -FilePath (Get-Command python).Source -ArgumentList (ConvertTo-NativeArguments $args) -PassThru -WindowStyle Hidden -RedirectStandardOutput "$run/server.log" -RedirectStandardError "$run/server.err"
    $deadline = [DateTime]::UtcNow.AddSeconds(30)
    while ([DateTime]::UtcNow -lt $deadline -and -not $server.HasExited) {
        if ((Test-Path "$run/server.log") -and (Get-Content "$run/server.log" -Raw) -match '"ready": true') { break }
        Start-Sleep -Milliseconds 100
    }
    if ($server.HasExited -or -not ((Get-Content "$run/server.log" -Raw) -match '"ready": true')) { throw 'Fixture server did not start.' }
    $emuArgs = @('-avd', $Avd, '-read-only', '-no-snapshot', '-no-snapshot-save', '-no-window', '-no-audio', '-port', "$EmulatorPort")
    $ownedEmulator = Start-Process -FilePath $emulator -ArgumentList (ConvertTo-NativeArguments $emuArgs) -PassThru -WindowStyle Hidden -RedirectStandardOutput "$run/emulator.log" -RedirectStandardError "$run/emulator.err"
    $compiledSourceHashes = @{}
    foreach ($file in @('AndroidRemoteDecoder.kt', 'PcmNormalizer.kt', 'NativeAudio.kt')) {
        $compiledSourceHashes[$file] = (Get-FileHash "$repo/android/app/src/main/kotlin/app/crossamp/player/$file").Hash.ToLowerInvariant()
    }
    $gradleArguments = @('-p', "$repo/tests/android-stream-proof", '--no-daemon', "-PfixtureResources=$resources")
    if ($JniLibs) { $gradleArguments += "-PproofJniLibs=$JniLibs" }
    $gradleArguments += @('assembleDebug', 'assembleDebugAndroidTest')
    & "$repo/android/gradlew.bat" @gradleArguments 2>&1 | Tee-Object -FilePath "$run/gradle.log"
    if ($LASTEXITCODE -ne 0) { throw 'Isolated Android proof APK build failed.' }
    $deadline = [DateTime]::UtcNow.AddSeconds(120)
    do {
        if ($ownedEmulator.HasExited) { throw 'Owned emulator exited during startup.' }
        $booted = (& $adb -s $serial shell getprop sys.boot_completed 2>$null | Out-String).Trim()
        if ($booted -eq '1') { break }
        Start-Sleep -Milliseconds 500
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($booted -ne '1') { throw 'Owned emulator did not boot.' }
    & $adb -s $serial shell getprop ro.build.fingerprint | Set-Content "$run/device.txt"
    & $adb -s $serial logcat -c
    & $adb -s $serial install -r "$repo/tests/android-stream-proof/build/outputs/apk/debug/android-stream-proof-debug.apk" 2>&1 | Tee-Object "$run/install.log"
    if ($LASTEXITCODE -ne 0) { throw 'Proof APK install failed.' }
    & $adb -s $serial install -r "$repo/tests/android-stream-proof/build/outputs/apk/androidTest/debug/android-stream-proof-debug-androidTest.apk" 2>&1 | Tee-Object -Append "$run/install.log"
    if ($LASTEXITCODE -ne 0) { throw 'Instrumentation APK install failed.' }
    $began = [DateTime]::UtcNow
    & $adb -s $serial shell am instrument -w -r -e class $testClass -e proofPort $Port app.crossamp.streamproof.test/app.crossamp.streamproof.ProofRunner 2>&1 | Tee-Object "$run/instrumentation.log"
    $instrumentExit = $LASTEXITCODE
    & $adb -s $serial logcat -d -v threadtime | Set-Content "$run/logcat.txt"
    $outputText = Get-Content "$run/instrumentation.log" -Raw
    $passed = $instrumentExit -eq 0 -and $outputText -match "OK \($expectedTests tests\)" -and $outputText -notmatch 'FAILURES!!!|INSTRUMENTATION_FAILED|Process crashed'
    $sourceHashes = @{}
    foreach ($file in @('AndroidRemoteDecoder.kt', 'PcmNormalizer.kt', 'NativeAudio.kt')) {
        $sourceHashes[$file] = (Get-FileHash "$repo/android/app/src/main/kotlin/app/crossamp/player/$file").Hash.ToLowerInvariant()
        if ($sourceHashes[$file] -ne $compiledSourceHashes[$file]) { $passed = $false }
    }
    $scope = if ($JniProof) { 'Actual emulator Rust open_decoder -> JNI -> Media3/MediaCodec -> Rust PCM; no Flutter/output device/physical phone claim' } else { 'Actual emulator Media3/MediaCodec decoder adapter; no Flutter/JNI/output device or physical phone claim' }
    if ($JniLibs -and (Get-FileHash -LiteralPath (Join-Path $JniLibs 'x86_64/librust_lib_cross_amp.so') -Algorithm SHA256).Hash.ToLowerInvariant() -ne $nativeLibraryHash) { $passed = $false }
    @{ passed=$passed; tests=$expectedTests; testClass=$testClass; durationSeconds=([DateTime]::UtcNow-$began).TotalSeconds;
       serial=$serial; avd=$Avd; sourceSha256=$sourceHashes; nativeLibrarySha256=$nativeLibraryHash;
       scope=$scope;
       evidence=@('instrumentation.log','logcat.txt','gradle.log','device.txt') } |
        ConvertTo-Json -Depth 6 | Set-Content "$run/result.json"
    if (-not $passed) { throw "Android proof failed; see $run/instrumentation.log" }
    Write-Output "Android decoder proof passed: $expectedTests tests. Evidence: $run"
} finally {
    if ($ownedEmulator -and -not $ownedEmulator.HasExited) {
        & $adb -s $serial emu kill 2>$null | Out-Null
        if (-not $ownedEmulator.WaitForExit(10000)) { Stop-Process -Id $ownedEmulator.Id }
    }
    if ($server -and -not $server.HasExited) { Stop-Process -Id $server.Id }
    $env:ANDROID_HOME = $oldSdk
}
