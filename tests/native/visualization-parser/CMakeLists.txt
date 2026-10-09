cmake_minimum_required(VERSION 3.21)
project(CrossAmpPresetParserDiagnostics LANGUAGES CXX)

if(NOT EXISTS "${PROJECTM_SOURCE}/vendor/hlslparser/src/HLSLParser.cpp")
  message(FATAL_ERROR "Pass the checksum-verified derived projectM source as PROJECTM_SOURCE")
endif()
set(PARSER_SOURCE "${PROJECTM_SOURCE}/vendor/hlslparser/src")
add_executable(visualization_parser_diagnostics
  diagnostics.cpp
  "${PARSER_SOURCE}/CodeWriter.cpp"
  "${PARSER_SOURCE}/GLSLGenerator.cpp"
  "${PARSER_SOURCE}/Engine.cpp"
  "${PARSER_SOURCE}/HLSLParser.cpp"
  "${PARSER_SOURCE}/HLSLTokenizer.cpp"
  "${PARSER_SOURCE}/HLSLTree.cpp")
target_include_directories(visualization_parser_diagnostics PRIVATE "${PARSER_SOURCE}")
target_compile_features(visualization_parser_diagnostics PRIVATE cxx_std_17)

if(WIN32 AND PROJECTM_ROOT AND GLEW_ROOT)
  add_executable(visualization_random_sampler_regression random-samplers.cpp)
  target_compile_features(visualization_random_sampler_regression PRIVATE cxx_std_17)
  target_include_directories(visualization_random_sampler_regression PRIVATE
    "${PROJECTM_ROOT}/include" "${GLEW_ROOT}/include")
  target_link_libraries(visualization_random_sampler_regression PRIVATE
    "${PROJECTM_ROOT}/lib/projectM-4.lib" "${GLEW_ROOT}/lib/glew32.lib" opengl32)
  add_custom_target(random_sampler_runtime ALL
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
      "${PROJECTM_ROOT}/bin/projectM-4.dll"
      "$<TARGET_FILE_DIR:visualization_random_sampler_regression>"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
      "${PROJECTM_ROOT}/bin/glew32.dll"
      "$<TARGET_FILE_DIR:visualization_random_sampler_regression>"
    DEPENDS visualization_random_sampler_regression)
endif()
