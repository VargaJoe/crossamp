param(
    [switch]$SkipPubGet
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$repoRoot = Split-Path -Parent $scriptDir

Write-Host "== CrossAmp test runner ==" -ForegroundColor Cyan
Write-Host "Repo root: $repoRoot"

Push-Location $repoRoot
try {
    $cargoBin = Join-Path $env:USERPROFILE '.cargo\bin'
    if ((Test-Path $cargoBin) -and ($env:Path -notlike "*$cargoBin*")) {
        $env:Path = "$env:Path;$cargoBin"
        Write-Host "Added cargo bin to PATH for this session: $cargoBin" -ForegroundColor DarkGray
    }

    $flutterCmd = Get-Command flutter -ErrorAction SilentlyContinue
    if (-not $flutterCmd) {
        throw 'Flutter CLI is not available on PATH. Install Flutter and restart terminal.'
    }

    $cargoCmd = Get-Command cargo -ErrorAction SilentlyContinue
    if (-not $cargoCmd) {
        throw 'Cargo CLI is not available on PATH. Install Rust (rustup) and restart terminal.'
    }

    if (-not $SkipPubGet) {
        Write-Host "`n[1/3] flutter pub get" -ForegroundColor Yellow
        flutter pub get
        if ($LASTEXITCODE -ne 0) { throw "flutter pub get failed ($LASTEXITCODE)" }
    }

    Write-Host "`n[2/3] flutter test" -ForegroundColor Yellow
    flutter analyze --no-pub
    if ($LASTEXITCODE -ne 0) { throw "flutter analyze failed ($LASTEXITCODE)" }
    flutter test --no-pub
    if ($LASTEXITCODE -ne 0) { throw "flutter test failed ($LASTEXITCODE)" }

    Write-Host "`n[3/3] cargo test (native workspace)" -ForegroundColor Yellow
    Push-Location (Join-Path $repoRoot 'native')
    try {
        cargo test --workspace --locked
        if ($LASTEXITCODE -ne 0) { throw "cargo test failed ($LASTEXITCODE)" }
    }
    finally {
        Pop-Location
    }

    Write-Host "`nAll tests passed." -ForegroundColor Green
}
catch {
    Write-Host "`nTest run failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}
finally {
    Pop-Location
}
