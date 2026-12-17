param(
    [ValidateRange(1, 2100000000)][int]$BuildNumber,
    [string]$KeyDirectory = (Join-Path $env:LOCALAPPDATA 'CrossAmp/signing')
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
try {
    if ((Get-Content -LiteralPath 'pubspec.yaml' -Raw) -notmatch '(?m)^version: [^+\s]+\+([1-9]\d*)\s*$') {
        throw 'Missing release version code in pubspec.yaml.'
    }
    $code = [int]$Matches[1]
    if ($PSBoundParameters.ContainsKey('BuildNumber') -and $BuildNumber -ne $code) {
        throw 'The Android release code must match pubspec.yaml.'
    }
    python -c "import sys; sys.path.insert(0, 'tools'); import package_release as r; r.require_new_release(r.version())"
    if ($LASTEXITCODE -ne 0) { throw 'Use a new version before building CrossAmp release artifacts.' }
    $dirty = git status --porcelain -- lib native android windows rust_builder assets pubspec.yaml pubspec.lock tools LICENSE NOTICE.md
    if ($LASTEXITCODE -ne 0 -or $dirty) { throw 'Commit reviewed build inputs before running the frozen release build.' }
    flutter pub get --offline
    if ($LASTEXITCODE -ne 0) { throw 'Locked offline Flutter dependency resolution failed.' }
    if (git diff --name-only -- pubspec.lock native/Cargo.lock) { throw 'Dependency lock changed; review it before a release build.' }
    python tools/release_inventory.py --output build/release-readiness/audit
    if ($LASTEXITCODE -ne 0) { throw 'Licence evidence generation failed.' }
    python tools/prepare-release-notices.py
    if ($LASTEXITCODE -ne 0) { throw 'Offline notices preparation failed.' }
    & tests/setup-android-visualization-backend.ps1 -CheckOnly
    flutter build windows --release --no-pub -t lib/main.dart
    if ($LASTEXITCODE -ne 0) { throw 'Ordinary Windows Release build failed.' }
    & tools/build-android-release.ps1 -BuildNumber $code -KeyDirectory $KeyDirectory
    python tools/package_release.py --record-build
    if ($LASTEXITCODE -ne 0) { throw 'Frozen build receipt failed.' }
    python tools/release_inventory.py --output build/release-readiness/audit
    if ($LASTEXITCODE -ne 0) { throw 'Final artifact inventory failed.' }
    Write-Output 'Ordinary builds complete. Run tools/package_release.py, then tools/verify-release.py. Device/installation gates are separate.'
} finally { Pop-Location }
