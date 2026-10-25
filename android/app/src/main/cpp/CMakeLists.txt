cmake_minimum_required(VERSION 3.22)
project(crossamp_visualization LANGUAGES CXX)

if(NOT ANDROID OR NOT ANDROID_ABI STREQUAL "arm64-v8a")
    message(FATAL_ERROR "The qualified Android projectM backend requires arm64-v8a.")
endif()
file(READ "${CMAKE_ANDROID_NDK}/source.properties" ndk_properties)
string(REGEX MATCH "Pkg\\.Revision[ \t]*=[ \t]*([0-9.]+)" ndk_match "${ndk_properties}")
if(NOT CMAKE_MATCH_1 STREQUAL "27.0.12077973")
    message(FATAL_ERROR "The qualified Android renderer requires NDK 27.0.12077973.")
endif()
if(NOT ANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES)
    message(FATAL_ERROR "Pass -DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON for NDK27 16 KiB support.")
endif()

# Build the dependency first with tests/setup-android-visualization-backend.ps1.
# No network fetches or source changes occur during a Flutter/Gradle build.
get_filename_component(CROSSAMP_REPO "${CMAKE_CURRENT_SOURCE_DIR}/../../../../.." ABSOLUTE)
set(CROSSAMP_PROJECTM_ROOT "${CROSSAMP_REPO}/build/android-projectm-4.1.8/arm64-v8a/install"
    CACHE PATH "Locally qualified Android projectM install")
set(PROJECTM_LIBRARY "${CROSSAMP_PROJECTM_ROOT}/lib/libprojectM-4.so")
set(PROJECTM_RECEIPT "${CROSSAMP_PROJECTM_ROOT}/build-receipt.json")
if(NOT EXISTS "${PROJECTM_LIBRARY}" OR NOT EXISTS "${PROJECTM_RECEIPT}")
    message(FATAL_ERROR "Run tests/setup-android-visualization-backend.ps1 before building Android.")
endif()
file(READ "${PROJECTM_RECEIPT}" receipt)
string(JSON revision GET "${receipt}" revision)
string(JSON abi GET "${receipt}" abi)
string(JSON gles GET "${receipt}" gles)
string(JSON ndk GET "${receipt}" ndk)
string(JSON api GET "${receipt}" api)
string(JSON source_hash GET "${receipt}" source_sha256)
string(JSON page_size GET "${receipt}" page_size)
string(JSON relro GET "${receipt}" relro_alignment_verified)
string(JSON expected_hash GET "${receipt}" library_sha256)
file(SHA256 "${PROJECTM_LIBRARY}" actual_hash)
if(NOT revision STREQUAL "4967dc003e5206d7df3ff447287f7609c47d2343+crossamp-strict-shaders-v4-no-pvr-v1"
        OR NOT abi STREQUAL "arm64-v8a" OR NOT gles OR NOT actual_hash STREQUAL expected_hash
        OR NOT ndk STREQUAL "27.0.12077973" OR NOT api EQUAL 29
        OR NOT source_hash STREQUAL "bcf7d643a760b24bd47245cb6e282d88ae88873e2213e7793206fe2a230f3c28"
        OR NOT page_size EQUAL 16384 OR NOT relro)
    message(FATAL_ERROR "Android projectM build receipt differs from the qualified strict GLES backend.")
endif()
string(JSON header_count LENGTH "${receipt}" headers_sha256)
math(EXPR header_last "${header_count} - 1")
foreach(index RANGE 0 ${header_last})
    string(JSON header MEMBER "${receipt}" headers_sha256 ${index})
    string(JSON header_hash GET "${receipt}" headers_sha256 "${header}")
    file(SHA256 "${CROSSAMP_PROJECTM_ROOT}/include/${header}" actual_header_hash)
    if(NOT actual_header_hash STREQUAL header_hash)
        message(FATAL_ERROR "Installed Android projectM header differs: ${header}")
    endif()
endforeach()

add_library(projectM_android SHARED IMPORTED)
set_target_properties(projectM_android PROPERTIES
    IMPORTED_LOCATION "${PROJECTM_LIBRARY}"
    INTERFACE_INCLUDE_DIRECTORIES "${CROSSAMP_PROJECTM_ROOT}/include")
add_library(crossamp_visualization SHARED android_visualization.cpp)
target_compile_features(crossamp_visualization PRIVATE cxx_std_17)
target_compile_options(crossamp_visualization PRIVATE -Wall -Wextra -Werror -fexceptions -frtti)
target_link_options(crossamp_visualization PRIVATE
    "-Wl,-z,max-page-size=16384" "-Wl,-z,common-page-size=16384")
target_link_libraries(crossamp_visualization PRIVATE projectM_android EGL GLESv3 android log dl)
