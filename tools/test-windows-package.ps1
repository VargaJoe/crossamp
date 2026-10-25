# Installs/uninstalls only this run's package under the ignored build directory.
# Refuses an existing user installation rather than taking over its registration.
param([string]$Manifest = 'build/release-readiness/release-manifest.json')
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$repo = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$release = Get-Content -LiteralPath (Join-Path $repo $Manifest) -Raw | ConvertFrom-Json
$installerEntry = $release.artifacts | Where-Object kind -eq 'installer'
$installer = Join-Path $repo $installerEntry.path
if ((Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash.ToLowerInvariant() -ne $installerEntry.sha256) { throw 'Installer hash mismatch.' }
$registration = 'HKCU:\Software\CrossAmp'
$uninstallRegistration = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\CrossAmp'
$shortcut = Join-Path ([Environment]::GetFolderPath('StartMenu')) 'Programs/CrossAmp'
if ((Test-Path $registration) -or (Test-Path $uninstallRegistration) -or (Test-Path -LiteralPath $shortcut)) { throw 'Existing CrossAmp installation detected. Test in a separate clean Windows user.' }
$run = Join-Path $repo ('build/release-readiness/install-tests/' + [Guid]::NewGuid().ToString('N'))
$install = [IO.Path]::GetFullPath((Join-Path $run 'app'))
if (-not $install.StartsWith((Join-Path $repo 'build') + [IO.Path]::DirectorySeparatorChar, [StringComparison]::OrdinalIgnoreCase)) { throw 'Unsafe test install path.' }
$saved = @{}
foreach ($name in @('APPDATA','LOCALAPPDATA','PATH','CROSSAMP_TEST_SUPPORT','CROSSAMP_SMOKE_OUTPUT','CROSSAMP_STATE_DIR','CROSSAMP_CA_FILE')) { $saved[$name] = [Environment]::GetEnvironmentVariable($name,'Process') }
$app = $null
try {
    New-Item -ItemType Directory -Path $run | Out-Null
    $setup = Start-Process -FilePath $installer -ArgumentList @('/S',"/D=$install") -Wait -PassThru -WindowStyle Hidden
    if ($setup.ExitCode -ne 0 -or -not (Test-Path -LiteralPath (Join-Path $install 'cross_amp.exe'))) { throw 'Installer failed.' }
    if (-not (Test-Path -LiteralPath (Join-Path $shortcut 'CrossAmp.lnk'))) { throw 'Start menu shortcut missing.' }
    $registeredUninstall = (Get-ItemProperty -LiteralPath $uninstallRegistration).UninstallString
    if ($registeredUninstall -ne ('"' + (Join-Path $install 'Uninstall.exe') + '"')) {
        throw 'Registered uninstall command does not match the quoted installed path.'
    }
    Set-Content -LiteralPath (Join-Path $install 'owner-sentinel.txt') -Value 'Preserve unrelated files'
    $env:APPDATA = Join-Path $run 'roaming'
    $env:LOCALAPPDATA = Join-Path $run 'local'
    $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
    foreach ($name in @('CROSSAMP_TEST_SUPPORT','CROSSAMP_SMOKE_OUTPUT','CROSSAMP_STATE_DIR','CROSSAMP_CA_FILE')) { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue }
    # SHGetKnownFolderPath ignores environment APPDATA; the explicit ordinary
    # production profile is the isolation contract, not those env overrides.
    $support = Join-Path $run 'profile'
    New-Item -ItemType Directory -Force -Path $support | Out-Null
    # State is test-owned; no real playlists/media are copied into this run.
    $state = Join-Path $support 'player.json'
    $media = Join-Path $support 'managed-tone.wav'
    Copy-Item -LiteralPath (Join-Path $repo 'native/audio_engine/tests/fixtures/tone.wav') -Destination $media
    $mediaHash = (Get-FileHash -LiteralPath $media -Algorithm SHA256).Hash
    @{ tracks=@(@{path=$media;queueId='package-trial-tone';source=@{kind='localFile';locator=$media};title='Package trial tone';artist='CrossAmp test';album='';durationMs=1000;metadataProbed=$true});currentIndex=0;volume=0.42;eqVisible=$true;playlistVisible=$true;eqEnabled=$true;preamp=1.5;bands=@(1,0,0,0,0,0,0,0,0,0) } |
        ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $state -Encoding UTF8
    function Assert-TestState {
        $restored = Get-Content -LiteralPath $state -Raw | ConvertFrom-Json
        if (-not $restored.PSObject.Properties['eqPresets'] -or
            -not $restored.PSObject.Properties['scale']) {
            throw 'Ordinary app did not save the explicitly selected test profile.'
        }
        if (@($restored.tracks).Count -ne 1 -or $restored.tracks[0].queueId -ne 'package-trial-tone' -or
            $restored.tracks[0].source.kind -ne 'localFile' -or
            $restored.tracks[0].source.locator -ne $media -or $restored.currentIndex -ne 0 -or
            [Math]::Abs($restored.volume - 0.42) -gt 0.0001 -or -not $restored.eqEnabled -or
            $restored.preamp -ne 1.5 -or $restored.bands[0] -ne 1 -or
            -not $restored.eqVisible -or -not $restored.playlistVisible -or
            (Get-FileHash -LiteralPath $media -Algorithm SHA256).Hash -ne $mediaHash) {
            throw 'Packaged startup/reinstall/uninstall did not preserve the test queue, EQ, preferences and managed media.'
        }
    }
    foreach ($round in 1,2) {
        if ($round -eq 2) {
            $upgrade = Start-Process -FilePath $installer -ArgumentList @('/S',"/D=$install") -Wait -PassThru -WindowStyle Hidden
            if ($upgrade.ExitCode -ne 0) { throw 'Same-version reinstall failed.' }
            if (-not (Test-Path -LiteralPath $state)) { throw 'Reinstall lost saved app data.' }
        }
        $app = Start-Process -FilePath (Join-Path $install 'cross_amp.exe') -ArgumentList ('"--data-dir=' + $support + '"') -WorkingDirectory $install -PassThru -WindowStyle Hidden
        Start-Sleep -Seconds 5
        $app.Refresh()
        if ($app.HasExited) { throw 'Ordinary packaged app exited during startup.' }
        if (-not $app.CloseMainWindow()) { throw 'Ordinary app did not accept cooperative close.' }
        if (-not $app.WaitForExit(10000) -or $app.ExitCode -ne 0) { throw 'Ordinary app failed to close cleanly.' }
        $app = $null
        Assert-TestState
    }
    $removal = Start-Process -FilePath (Join-Path $install 'Uninstall.exe') -ArgumentList '/S' -Wait -PassThru -WindowStyle Hidden
    if ($removal.ExitCode -ne 0) { throw 'Uninstaller failed.' }
    Start-Sleep -Seconds 2
    if (Test-Path -LiteralPath (Join-Path $install 'cross_amp.exe')) { throw 'Uninstaller retained shipped executable.' }
    if (-not (Test-Path -LiteralPath $state) -or -not (Test-Path -LiteralPath (Join-Path $install 'owner-sentinel.txt'))) { throw 'Uninstaller removed saved data or unrelated file.' }
    Assert-TestState
    if ((Test-Path $registration) -or (Test-Path $uninstallRegistration) -or (Test-Path -LiteralPath (Join-Path $shortcut 'CrossAmp.lnk'))) { throw 'Uninstall registration/shortcut cleanup failed.' }
    @{ result='passed'; install='per-user'; startup='ordinary main.dart, system PATH only'; reinstall='same version'; savedData='queue, EQ, volume, panels and managed WAV hash retained'; unrelatedFile='retained'; cleanMachine='unrun'; crossVersionUpgrade='unrun'; autoplay='manual verification pending' } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $repo 'build/release-readiness/windows-install-test.json') -Encoding UTF8
    Write-Output 'Per-user install, normal startup/close, same-version reinstall and uninstall/data preservation passed; clean machine remains unrun.'
} finally {
    if ($null -ne $app -and -not $app.HasExited) { [void]$app.CloseMainWindow(); [void]$app.WaitForExit(5000) }
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name,$saved[$name],'Process') }
}
