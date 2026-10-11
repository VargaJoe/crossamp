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
    Set-Content -LiteralPath (Join-Path $install 'owner-sentinel.txt') -Value 'Preserve unrelated files'
    $env:APPDATA = Join-Path $run 'roaming'
    $env:LOCALAPPDATA = Join-Path $run 'local'
    $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
    foreach ($name in @('CROSSAMP_TEST_SUPPORT','CROSSAMP_SMOKE_OUTPUT','CROSSAMP_STATE_DIR','CROSSAMP_CA_FILE')) { Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue }
    $support = Join-Path $env:APPDATA 'CrossAmp/CrossAmp'
    New-Item -ItemType Directory -Force -Path $support | Out-Null
    # State is test-owned; no real playlists/media are copied into this run.
    $state = Join-Path $support 'player.json'
    '{"playlist":[],"volume":0.42,"eqVisible":true,"playlistVisible":true}' | Set-Content -LiteralPath $state -Encoding UTF8
    foreach ($round in 1,2) {
        if ($round -eq 2) {
            $upgrade = Start-Process -FilePath $installer -ArgumentList @('/S',"/D=$install") -Wait -PassThru -WindowStyle Hidden
            if ($upgrade.ExitCode -ne 0) { throw 'Same-version reinstall failed.' }
            if (-not (Test-Path -LiteralPath $state)) { throw 'Reinstall lost saved app data.' }
        }
        $app = Start-Process -FilePath (Join-Path $install 'cross_amp.exe') -WorkingDirectory $install -PassThru -WindowStyle Hidden
        Start-Sleep -Seconds 5
        $app.Refresh()
        if ($app.HasExited) { throw 'Ordinary packaged app exited during startup.' }
        if (-not $app.CloseMainWindow()) { throw 'Ordinary app did not accept cooperative close.' }
        if (-not $app.WaitForExit(10000) -or $app.ExitCode -ne 0) { throw 'Ordinary app failed to close cleanly.' }
        $app = $null
        if (-not (Test-Path -LiteralPath $state)) { throw 'Saved state missing after startup/close.' }
    }
    $removal = Start-Process -FilePath (Join-Path $install 'Uninstall.exe') -ArgumentList '/S' -Wait -PassThru -WindowStyle Hidden
    if ($removal.ExitCode -ne 0) { throw 'Uninstaller failed.' }
    Start-Sleep -Seconds 2
    if (Test-Path -LiteralPath (Join-Path $install 'cross_amp.exe')) { throw 'Uninstaller retained shipped executable.' }
    if (-not (Test-Path -LiteralPath $state) -or -not (Test-Path -LiteralPath (Join-Path $install 'owner-sentinel.txt'))) { throw 'Uninstaller removed saved data or unrelated file.' }
    if ((Test-Path $registration) -or (Test-Path $uninstallRegistration) -or (Test-Path -LiteralPath (Join-Path $shortcut 'CrossAmp.lnk'))) { throw 'Uninstall registration/shortcut cleanup failed.' }
    @{ result='passed'; install='per-user'; startup='ordinary main.dart, system PATH only'; reinstall='same version'; savedData='retained'; unrelatedFile='retained'; cleanMachine='unrun'; crossVersionUpgrade='unrun'; autoplay='manual verification pending' } |
        ConvertTo-Json | Set-Content -LiteralPath (Join-Path $repo 'build/release-readiness/windows-install-test.json') -Encoding UTF8
    Write-Output 'Per-user install, normal startup/close, same-version reinstall and uninstall/data preservation passed; clean machine remains unrun.'
} finally {
    if ($null -ne $app -and -not $app.HasExited) { [void]$app.CloseMainWindow(); [void]$app.WaitForExit(5000) }
    foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name,$saved[$name],'Process') }
}
