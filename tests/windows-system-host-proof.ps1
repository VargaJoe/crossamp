$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$output = Join-Path $repo 'build/windows-system-host-proof'
New-Item -ItemType Directory -Path $output -Force | Out-Null
$native = (Join-Path $repo 'windows/runner/system_controls_host.cpp').Replace('\', '/')
$proof = (Join-Path $PSScriptRoot 'windows-system-host-proof.cpp').Replace('\', '/')
$include = (Join-Path $repo 'windows/runner').Replace('\', '/')
@"
cmake_minimum_required(VERSION 3.14)
project(crossamp_system_host_proof LANGUAGES CXX)
add_executable(system_host_proof "$native" "$proof")
target_include_directories(system_host_proof PRIVATE "$include")
target_compile_features(system_host_proof PRIVATE cxx_std_17)
target_compile_options(system_host_proof PRIVATE /W4 /WX /utf-8 /EHsc)
target_compile_definitions(system_host_proof PRIVATE UNICODE _UNICODE NOMINMAX)
target_link_libraries(system_host_proof PRIVATE user32 shell32)
"@ | Set-Content -LiteralPath (Join-Path $output 'CMakeLists.txt') -Encoding utf8
& cmake -S $output -B (Join-Path $output 'compiled') -G 'Visual Studio 17 2022' -A x64
if ($LASTEXITCODE -ne 0) { throw 'System host proof configure failed.' }
& cmake --build (Join-Path $output 'compiled') --config Release
if ($LASTEXITCODE -ne 0) { throw 'System host proof build failed.' }
& (Join-Path $output 'compiled/Release/system_host_proof.exe')
if ($LASTEXITCODE -ne 0) { throw 'System host Windows proof failed.' }
