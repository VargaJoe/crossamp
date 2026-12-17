cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# Define the application target. To change its name, change BINARY_NAME in the
# top-level CMakeLists.txt, not the value here, or `flutter run` will no longer
# work.
#
# Any new source files that you add to the application should be added here.
add_executable(${BINARY_NAME}
  "main.cc"
  "my_application.cc"
  "visualization.cc"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)

# Apply the standard set of build settings. This can be removed for applications
# that need different build settings.
apply_standard_settings(${BINARY_NAME})
target_compile_features(${BINARY_NAME} PRIVATE cxx_std_17)

# Add preprocessor definitions for the application ID.
add_definitions(-DAPPLICATION_ID="${APPLICATION_ID}")

# Add dependency libraries. Add any application-specific dependencies here.
target_link_libraries(${BINARY_NAME} PRIVATE flutter)
target_link_libraries(${BINARY_NAME} PRIVATE PkgConfig::GTK ${CMAKE_DL_LIBS})

target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")

# Keep GLX, GLEW and projectM in the renderer process only.
set(PROJECTM_ROOT "${CMAKE_SOURCE_DIR}/../build/projectm-4.1.8/linux/install")
set(PROJECTM_LIB "${PROJECTM_ROOT}/lib/libprojectM-4.so.4")
if(NOT EXISTS "${PROJECTM_LIB}")
  message(FATAL_ERROR "Missing projectM 4.1.8. Run bash tools/linux/projectm.sh first.")
endif()
get_filename_component(PROJECTM_RUNTIME "${PROJECTM_LIB}" REALPATH)
set(PROJECTM_RUNTIME "${PROJECTM_RUNTIME}" PARENT_SCOPE)
pkg_check_modules(RENDERER REQUIRED IMPORTED_TARGET glew x11 gl)
add_executable(crossamp_visualizer "visualization_renderer.cc")
apply_standard_settings(crossamp_visualizer)
target_compile_features(crossamp_visualizer PRIVATE cxx_std_17)
target_include_directories(crossamp_visualizer PRIVATE "${PROJECTM_ROOT}/include")
target_link_libraries(crossamp_visualizer PRIVATE PkgConfig::RENDERER "${PROJECTM_LIB}")
