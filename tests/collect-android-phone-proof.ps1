param(
    [string]$Adb = 'adb',
    [string]$Apk = 'build/app/outputs/flutter-apk/app-release.apk',
    [ValidatePattern('^[A-Za-z][A-Za-z0-9_]*(?:\.[A-Za-z][A-Za-z0-9_]*)+$')]
    [string]$PackageName = 'com.example.cross_amp',
    [string]$OutputDirectory = 'build/android-phone-proof',
    [string]$InputManifest,
    [switch]$Install,
    [switch]$Capture
)
$ErrorActionPreference = 'Stop'
$repo = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) { throw 'OutputDirectory must name a directory inside the repository.' }
$output = [IO.Path]::GetFullPath($(if ([IO.Path]::IsPathRooted($OutputDirectory)) {
    $OutputDirectory
} else { Join-Path $repo $OutputDirectory }))
$repoPrefix = $repo.TrimEnd([IO.Path]::DirectorySeparatorChar, [IO.Path]::AltDirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
if (-not $output.StartsWith($repoPrefix, [StringComparison]::OrdinalIgnoreCase)) {
    throw 'OutputDirectory must stay inside the repository; the repository root itself is not an output directory.'
}
$relativeOutput = $output.Substring($repoPrefix.Length)
if (($relativeOutput -split '[\\/]') | Where-Object { $_.StartsWith('.') -or $_ -match '[. ]$' }) {
    throw 'Hidden repository directories and Windows trailing-dot/space aliases are not proof output locations.'
}
# A lexical child path can still escape through a Windows junction or symlink.
for ($ancestor = $output; $ancestor; $ancestor = Split-Path -Parent $ancestor) {
    $entry = Get-Item -LiteralPath $ancestor -Force -ErrorAction SilentlyContinue
    if ($null -ne $entry) {
        if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or -not $entry.PSIsContainer) {
            throw 'Proof output and its repository ancestors must be regular directories, without symlinks or junctions.'
        }
    }
    if ($ancestor.Equals($repo, [StringComparison]::OrdinalIgnoreCase)) { break }
}
foreach ($filename in @('device.json', 'screen.png')) {
    $target = Join-Path $output $filename
    $entry = Get-Item -LiteralPath $target -Force -ErrorAction SilentlyContinue
    if ($null -ne $entry) {
        if (($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0 -or $entry.PSIsContainer) {
            throw 'Existing proof files must be regular files, without symlinks or junctions.'
        }
    }
}

function Read-Adb([string[]]$Arguments) {
    $value = & $Adb @Arguments 2>&1
    if ($LASTEXITCODE -ne 0) { throw "ADB command failed: $($Arguments[0])" }
    return ($value -join "`n").Trim()
}
function Assert-AppForeground {
    # Inspect only window/activity state. Never save a hierarchy or screenshot
    # when the picker, another app, the lock screen or a system dialog has focus.
    # Some Android 13 builds omit mCurrentFocus from the 'windows' subsection.
    $windows = Read-Adb @('shell', 'dumpsys', 'window')
    $activities = Read-Adb @('shell', 'dumpsys', 'activity', 'activities')
    $packagePattern = [regex]::Escape($PackageName)
    $focused = @($windows -split "`n" | Where-Object { $_ -match '^\s*mCurrentFocus=' })
    $resumed = @($activities -split "`n" | Where-Object { $_ -match '^\s*(?:mResumedActivity|topResumedActivity)\s*[=:]' })
    if ($focused.Count -ne 1 -or $focused[0] -notmatch "\s$packagePattern/[^\s}]+" -or
        $resumed.Count -eq 0 -or @($resumed | Where-Object { $_ -notmatch "\s$packagePattern/[^\s}]+" }).Count -gt 0 -or
        $windows -match '(?:mShowingLockscreen|isStatusBarKeyguard|mDreamingLockscreen|mKeyguardShowing|mKeyguardOccluded)=true') {
        throw 'Capture refused: the selected app must be the focused, resumed app with no lock screen, picker or system dialog. No screen receipt was saved.'
    }
}
# Device identifiers are used locally to reject ambiguity; never emitted/stored.
$devices = (Read-Adb @('devices')) -split "`n" | Where-Object { $_ -match '\s+device$' }
if (@($devices).Count -ne 1) { throw 'Exactly one authorized USB/ADB device is required. No install or data removal performed.' }
New-Item -ItemType Directory -Force -Path $output | Out-Null
$report = [ordered]@{
    capturedUtc = [DateTime]::UtcNow.ToString('o')
    packageName = $PackageName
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
    $temporary = '/data/local/tmp/crossamp-proof-' + [Guid]::NewGuid().ToString('N') + '.png'
    Assert-AppForeground
    try {
        Read-Adb @('shell', 'screencap', '-p', $temporary) | Out-Null
        # If focus changed during capture, discard the device temporary before
        # downloading any pixels to the host receipt directory.
        Assert-AppForeground
        Read-Adb @('pull', $temporary, (Join-Path $output 'screen.png')) | Out-Null
        $report.capture = 'selected-app-foreground'
    } finally {
        Read-Adb @('shell', 'rm', '-f', $temporary) | Out-Null
    }
    $report.memory = (Read-Adb @('shell', 'dumpsys', 'meminfo', $PackageName)) -split "`n" |
        Where-Object { $_ -match 'TOTAL PSS:|TOTAL RSS:|TOTAL SWAP|Native Heap|Dalvik Heap|Graphics' }
    $report.cpu = (Read-Adb @('shell', 'dumpsys', 'cpuinfo')) -split "`n" |
        Where-Object { $_ -match ('/' + [regex]::Escape($PackageName) + ':') }
    $report.frameStats = (Read-Adb @('shell', 'dumpsys', 'gfxinfo', $PackageName)) -split "`n" |
        Where-Object { $_ -match 'Total frames rendered:|Janky frames:|percentile:|Missed Vsync:' }
}
$report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $output 'device.json') -Encoding utf8
Write-Output "Local device receipt saved under $relativeOutput. Installation/capture does not establish listening, touch, PCM or preset acceptance."
