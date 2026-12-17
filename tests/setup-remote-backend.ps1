param([string]$Distribution, [string]$SourcePackage)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
# A qualified local source build, never an unrelated FFmpeg download.
$arguments = @((Join-Path $repo 'tools/setup_ffmpeg_backend.py'))
if ($Distribution) { $arguments += @('--build-dir', $Distribution) }
if ($SourcePackage) { $arguments += @('--source-package', $SourcePackage) }
& python @arguments
if ($LASTEXITCODE -ne 0) { throw 'Pinned source-built FFmpeg setup failed. See docs/ffmpeg-source-build.md.' }
