param([ValidateRange(1, 32)][int]$Jobs = 4)
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$source = Join-Path $repo 'build/projectm-4.1.8/libprojectM-4.1.8-crossamp-strict-shaders-v4-final'
$output = Join-Path $repo 'build/projectm-4.1.8/parser-diagnostics-build'
if (-not (Test-Path -LiteralPath $source)) { throw 'Run setup-visualization-backend.ps1 first.' }
& cmake -S (Join-Path $PSScriptRoot 'native/visualization-parser') -B $output -G 'Visual Studio 17 2022' -A x64 "-DPROJECTM_SOURCE=$source" "-DPROJECTM_ROOT=$(Join-Path $repo 'build/projectm-4.1.8/install')" "-DGLEW_ROOT=$(Join-Path $repo 'build/projectm-4.1.8/glew-install')"
if ($LASTEXITCODE -ne 0) { throw 'Parser diagnostic configure failed.' }
& cmake --build $output --config Release --parallel $Jobs
if ($LASTEXITCODE -ne 0) { throw 'Parser diagnostic build failed.' }
& (Join-Path $output 'Release/visualization_parser_diagnostics.exe')
if ($LASTEXITCODE -ne 0) { throw 'Parser diagnostic regression failed.' }
& (Join-Path $output 'Release/visualization_random_sampler_regression.exe') (Join-Path $repo 'build/projectm-4.1.8/random-sampler-fixture')
if ($LASTEXITCODE -ne 0) { throw 'Random sampler WGL regression failed.' }
