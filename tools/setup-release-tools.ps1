$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$tools = Join-Path $repo 'build/tools'
$archive = Join-Path $tools 'nsis-master.zip'
New-Item -ItemType Directory -Force -Path $tools | Out-Null
if (-not (Test-Path -LiteralPath $archive)) {
    & curl.exe --fail --location --max-time 120 `
        'https://master.dl.sourceforge.net/project/nsis/NSIS%203/3.13/nsis-3.13.zip?viasf=1' --output $archive
    if ($LASTEXITCODE -ne 0) { throw 'Official portable NSIS download failed.' }
}
if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant() -ne
    'ba63dffc4410ee89193e1cb5a41989991bd77c61068da17e3156d136b7b0b3d8') {
    throw 'NSIS archive differs from the audited pin; preserve it for inspection.'
}
Expand-Archive -LiteralPath $archive -DestinationPath $tools -Force
Write-Output 'Pinned portable NSIS 3.13 ready; no system tool installation.'
