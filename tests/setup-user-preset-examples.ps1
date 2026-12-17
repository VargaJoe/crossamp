param()

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$root = Join-Path $repo 'build/user-preset-research'
$manifest = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'community-preset-examples.json') -Raw | ConvertFrom-Json

function Get-VerifiedFile($Item, [string]$Destination) {
    if (-not (Test-Path -LiteralPath $Destination)) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Destination) | Out-Null
        $temporary = "$Destination.download"
        Invoke-WebRequest -Uri $Item.source_url -OutFile $temporary
        $hash = (Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($hash -ne $Item.sha256) { throw "SHA256 mismatch: $($Item.repository_path)" }
        Move-Item -LiteralPath $temporary -Destination $Destination
    }
    $hash = (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -ne $Item.sha256) {
        throw "Existing research file changed; preserved without overwrite: $Destination"
    }
}

# This downloads seven bounded, pinned files into ignored build/ only. The
# upstream collection license does not establish each author's redistribution
# rights; these are local test inputs and never application assets.
foreach ($candidate in $manifest.candidates) {
    $directory = Join-Path $root "imports/$($candidate.id)"
    $filename = ($candidate.repository_path -split '/')[-1]
    $file = Join-Path $directory $filename
    Get-VerifiedFile $candidate $file
    $candidate | Add-Member -NotePropertyName local_path -NotePropertyValue $file
    $candidate | Add-Member -NotePropertyName import_directory -NotePropertyValue $directory
    foreach ($dependency in $candidate.dependencies) {
        $texture = Join-Path $directory ('textures/' + ($dependency.repository_path -split '/')[-1])
        Get-VerifiedFile $dependency $texture
        $dependency | Add-Member -NotePropertyName local_path -NotePropertyValue $texture
    }
}
$manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath (Join-Path $root 'candidates.json') -Encoding utf8
Write-Host "Verified $($manifest.candidates.Count) external presets and their textures under $root"
