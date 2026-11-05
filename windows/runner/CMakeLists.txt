cmake_minimum_required(VERSION 3.14)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME} WIN32
  "flutter_window.cpp"
  "system_controls_host.cpp"
  "visualization_host.cpp"
  "main.cpp"
  "utils.cpp"
  "win32_window.cpp"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
  "Runner.rc"
  "runner.exe.manifest"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})

# Add preprocessor definitions for the build version.
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION=\"${FLUTTER_VERSION}\"")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MAJOR=${FLUTTER_VERSION_MAJOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_MINOR=${FLUTTER_VERSION_MINOR}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_PATCH=${FLUTTER_VERSION_PATCH}")
target_compile_definitions(${BINARY_NAME} PRIVATE "FLUTTER_VERSION_BUILD=${FLUTTER_VERSION_BUILD}")

# Disable Windows macros that collide with C++ standard library functions.
target_compile_definitions(${BINARY_NAME} PRIVATE "NOMINMAX")

# Add dependency libraries and include directories. Add any application-specific
# dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app)
target_link_libraries(${BINARY_NAME} PRIVATE "dwmapi.lib" "psapi.lib" "shell32.lib")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Separate GPU/preset process.
set(PROJECTM_ROOT "${CMAKE_SOURCE_DIR}/../build/projectm-4.1.8/install")
if(NOT EXISTS "${PROJECTM_ROOT}/bin/projectM-4.dll")
  message(FATAL_ERROR "Missing projectM 4.1.8 runtime. Run tests/setup-visualization-backend.ps1")
endif()
file(READ "${PROJECTM_ROOT}/build-receipt.json" projectm_receipt)
string(JSON projectm_revision GET "${projectm_receipt}" revision)
string(JSON projectm_source_hash GET "${projectm_receipt}" source_sha256)
string(JSON projectm_expected_hash GET "${projectm_receipt}" library_sha256)
file(SHA256 "${PROJECTM_ROOT}/bin/projectM-4.dll" projectm_actual_hash)
if(NOT projectm_revision STREQUAL "4967dc003e5206d7df3ff447287f7609c47d2343+crossamp-strict-shaders-v4-no-pvr-v1"
    OR NOT projectm_source_hash STREQUAL "bcf7d643a760b24bd47245cb6e282d88ae88873e2213e7793206fe2a230f3c28"
    OR NOT projectm_actual_hash STREQUAL projectm_expected_hash)
  message(FATAL_ERROR "Windows projectM receipt differs from the qualified no-PVR backend.")
endif()
add_executable(crossamp_visualizer WIN32 "visualization_renderer.cpp" "runner.exe.manifest")
target_compile_features(crossamp_visualizer PRIVATE cxx_std_17)
target_compile_options(crossamp_visualizer PRIVATE /W4 /WX /utf-8 /EHsc)
target_compile_definitions(crossamp_visualizer PRIVATE NOMINMAX)
target_include_directories(crossamp_visualizer PRIVATE "${PROJECTM_ROOT}/include" "${CMAKE_SOURCE_DIR}/../build/projectm-4.1.8/glew-install/include")
target_link_libraries(crossamp_visualizer PRIVATE "${PROJECTM_ROOT}/lib/projectM-4.lib" "${CMAKE_SOURCE_DIR}/../build/projectm-4.1.8/glew-install/lib/glew32.lib" opengl32)
target_compile_options(${BINARY_NAME} PRIVATE /utf-8)
add_dependencies(${BINARY_NAME} crossamp_visualizer)
