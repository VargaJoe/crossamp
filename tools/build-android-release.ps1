param(
    [string]$KeyDirectory = (Join-Path $env:LOCALAPPDATA 'CrossAmp/signing'),
    [ValidateRange(1, 2100000000)][int]$BuildNumber = 3
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = Split-Path -Parent $PSScriptRoot
$key = Join-Path $KeyDirectory 'release.p12'
$credential = Join-Path $KeyDirectory 'release-password.clixml'
if (-not (Test-Path -LiteralPath $key) -or -not (Test-Path -LiteralPath $credential)) {
    throw 'Production key/password unavailable. Run tools/new-android-release-key.ps1 once. No debug fallback.'
}
$signer = Import-Clixml -LiteralPath $credential
if ($signer -isnot [Management.Automation.PSCredential]) { throw 'Invalid private signing credential.' }
$env:CROSSAMP_RELEASE_KEYSTORE = [IO.Path]::GetFullPath($key)
$env:CROSSAMP_RELEASE_KEY_ALIAS = $signer.UserName
$env:CROSSAMP_RELEASE_STORE_PASSWORD = $signer.GetNetworkCredential().Password
$env:CROSSAMP_RELEASE_KEY_PASSWORD = $env:CROSSAMP_RELEASE_STORE_PASSWORD
Push-Location $repo
try {
    # Flutter 3.32 --no-pub can retain a dev-only integration_test registrant.
    # Regenerate release configuration with the supported upstream workaround;
    # pub get keeps the existing lock, and any changed lock aborts this build.
    # https://github.com/flutter/flutter/issues/169336
    flutter build apk --release --config-only --target-platform android-arm64 --build-number $BuildNumber
    if ($LASTEXITCODE -ne 0) { throw 'Production Android configuration generation failed.' }
    if (git diff --name-only -- pubspec.lock native/Cargo.lock) { throw 'Dependency lock changed; review it before a release build.' }
    $registrant = Join-Path $repo 'android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java'
    if ((Get-Content -LiteralPath $registrant -Raw) -match 'IntegrationTestPlugin') {
        throw 'Dev-only integration_test registration remains in the production configuration.'
    }
    flutter build apk --release --no-pub --target-platform android-arm64 --build-number $BuildNumber
    if ($LASTEXITCODE -ne 0) { throw 'Production ARM64 APK build failed.' }
    $certificate = Join-Path $repo 'build/release-readiness/android-release-cert.der'
    New-Item -ItemType Directory -Force (Split-Path -Parent $certificate) | Out-Null
    keytool -exportcert -keystore $key -alias $signer.UserName -storepass:env CROSSAMP_RELEASE_STORE_PASSWORD -file $certificate
    if ($LASTEXITCODE -ne 0) { throw 'Public production certificate export failed.' }
} finally {
    Pop-Location
    foreach ($name in @('CROSSAMP_RELEASE_KEYSTORE', 'CROSSAMP_RELEASE_KEY_ALIAS', 'CROSSAMP_RELEASE_STORE_PASSWORD', 'CROSSAMP_RELEASE_KEY_PASSWORD')) {
        Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
    }
    $signer = $null
}
