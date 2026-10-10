param(
    [string]$Adb = 'adb',
    [string]$Apk = 'build/app/outputs/flutter-apk/app-release.apk',
    [string]$InputManifest,
    [switch]$Install,
    [switch]$Capture
)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$output = Join-Path $repo 'build/android-phone-proof'
New-Item -ItemType Directory -Force -Path $output | Out-Null

function Read-Adb([string[]]$Arguments) {
    $value = & $Adb @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "ADB command failed: $($Arguments[0])" }
    return ($value -join "`n").Trim()
}
# Device identifiers are used locally to reject ambiguity; never emitted/stored.
$devices = (Read-Adb @('devices')) -split "`n" | Where-Object { $_ -match '\s+device$' }
if (@($devices).Count -ne 1) { throw 'Exactly one authorized USB/ADB device is required. No install or data removal performed.' }
$report = [ordered]@{
    capturedUtc = [DateTime]::UtcNow.ToString('o')
    model = Read-Adb @('shell', 'getprop', 'ro.product.model')
    android = Read-Adb @('shell', 'getprop', 'ro.build.version.release')
    api = Read-Adb @('shell', 'getprop', 'ro.build.version.sdk')
    abi = Read-Adb @('shell', 'getprop', 'ro.product.cpu.abilist')
    pageBytes = Read-Adb @('shell', 'getconf', 'PAGESIZE')
    screenPixels = Read-Adb @('shell', 'wm', 'size')
    density = Read-Adb @('shell', 'wm', 'density')
    gpu = ((Read-Adb @('shell', 'dumpsys', 'SurfaceFlinger')) -split "`n" | Where-Object { $_ -match 'GLES:|GL_RENDERER|GL_VERSION' }) -join "`n"
    installed = $false
    deviceAcceptance = 'unverified'
    inputs = @()
}
$apkPath = Join-Path $repo $Apk
if (Test-Path -LiteralPath $apkPath -PathType Leaf) {
    $report.apkBytes = (Get-Item -LiteralPath $apkPath).Length
    $report.apkSha256 = (Get-FileHash -LiteralPath $apkPath -Algorithm SHA256).Hash.ToLowerInvariant()
}
if ($Install) {
    if (-not (Test-Path -LiteralPath $apkPath -PathType Leaf)) { throw 'Build the ARM64 APK first.' }
    # Upgrade preserves existing app data. A signature mismatch must be resolved
    # by the owner; this script never uninstalls or clears the application.
    $installResult = Read-Adb @('install', '-r', $apkPath)
    if ($installResult -notmatch 'Success') { throw 'APK upgrade was not confirmed.' }
    $report.installed = $true
}
if ($InputManifest) {
    foreach ($input in (Get-Content -LiteralPath $InputManifest -Raw | ConvertFrom-Json)) {
        if (-not $input.label -or -not $input.path -or -not $input.sha256) { throw 'Each local input needs label, path and expected sha256.' }
        $hash = (Get-FileHash -LiteralPath $input.path -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($hash -ne $input.sha256.ToLowerInvariant()) { throw "Input hash mismatch: $($input.label)" }
        $report.inputs += [ordered]@{ label = $input.label; sha256 = $hash }
    }
}
if ($Capture) {
    $temporary = '/data/local/tmp/crossamp-proof.png'
    Read-Adb @('shell', 'screencap', '-p', $temporary) | Out-Null
    Read-Adb @('pull', $temporary, (Join-Path $output 'screen.png')) | Out-Null
    $report.memory = (Read-Adb @('shell', 'dumpsys', 'meminfo', 'com.example.cross_amp')) -split "`n" |
        Where-Object { $_ -match 'TOTAL PSS:|TOTAL RSS:|TOTAL SWAP|Native Heap|Dalvik Heap|Graphics' }
    $report.cpu = (Read-Adb @('shell', 'dumpsys', 'cpuinfo')) -split "`n" |
        Where-Object { $_ -match '/com.example.cross_amp:' }
    $report.frameStats = (Read-Adb @('shell', 'dumpsys', 'gfxinfo', 'com.example.cross_amp')) -split "`n" |
        Where-Object { $_ -match 'Total frames rendered:|Janky frames:|percentile:|Missed Vsync:' }
}
$report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $output 'device.json') -Encoding utf8
Write-Output 'Local device receipt saved under build/android-phone-proof. Installation/capture does not establish listening, touch, PCM or preset acceptance.'
