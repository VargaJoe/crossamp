param([string]$Distribution)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
# Use the exact audited static distribution, including its licence and source link.
if (-not $Distribution) {
    $package = Join-Path $env:LOCALAPPDATA 'Microsoft/WinGet/Packages/Gyan.FFmpeg.Essentials_Microsoft.Winget.Source_8wekyb3d8bbwe/ffmpeg-7.1.1-essentials_build'
    if (Test-Path -LiteralPath $package) { $Distribution = $package }
}
if (-not $Distribution) {
    throw 'Pass -Distribution <extracted ffmpeg-7.1.1-essentials_build>. Download: https://github.com/GyanD/codexffmpeg/releases/tag/7.1.1'
}
$binary = Join-Path $Distribution 'bin/ffmpeg.exe'
$expected = 'B90225987BDD042CCA09A1EFB5E34E9848F2D1DBF5FBCD388753A44145522997'
if ((Get-FileHash -LiteralPath $binary -Algorithm SHA256).Hash -ne $expected) {
    throw 'FFmpeg differs from the audited 7.1.1 build. Requalify codecs/protocols before changing the pin.'
}
foreach ($notice in @('LICENSE','README.txt')) {
    if (-not (Test-Path -LiteralPath (Join-Path $Distribution $notice))) { throw "Missing FFmpeg $notice" }
}
$destination = Join-Path $repo 'vendor/ffmpeg'
New-Item -ItemType Directory -Force -Path $destination | Out-Null
Copy-Item -LiteralPath $binary -Destination (Join-Path $destination 'ffmpeg.exe')
Copy-Item -LiteralPath (Join-Path $Distribution 'LICENSE') -Destination (Join-Path $destination 'LICENSE.txt')
Copy-Item -LiteralPath (Join-Path $Distribution 'README.txt') -Destination (Join-Path $destination 'README.txt')
Write-Output "Audited FFmpeg ready: $destination"
