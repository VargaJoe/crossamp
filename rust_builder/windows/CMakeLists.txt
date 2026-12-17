# The Flutter tooling requires that developers have a version of Visual Studio
# installed that includes CMake 3.14 or later. You should not increase this
# version, as doing so will cause the plugin to fail to compile for some
# customers of the plugin.
cmake_minimum_required(VERSION 3.14)

# Project-level configuration.
set(PROJECT_NAME "rust_lib_cross_amp")
project(${PROJECT_NAME} LANGUAGES CXX)

include("../cargokit/cmake/cargokit.cmake")
# Compute the absolute path to the Rust crate to avoid symlink/relative-path
# traversal issues when CARGOKIT_MANIFEST_DIR is evaluated by the Dart build tool.
get_filename_component(RUST_LIB_MANIFEST_DIR "${CMAKE_SOURCE_DIR}/../native/audio_engine" ABSOLUTE)
apply_cargokit(${PROJECT_NAME} "${RUST_LIB_MANIFEST_DIR}" rust_lib_cross_amp "")

# List of absolute paths to libraries that should be bundled with the plugin.
# This list could contain prebuilt libraries, or libraries created by an
# external build triggered from this build file.
set(rust_lib_cross_amp_bundled_libraries
  "${${PROJECT_NAME}_cargokit_lib}"
  PARENT_SCOPE
)
