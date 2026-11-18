# Android/NDK build for the Llamafu native module.
#
# This file is driven by packages/llamafu/android/build.gradle, which pins CMake
# 3.22.1. The llama.cpp checkout is a single repository-root directory
# (`<repo>/llama.cpp`) shared with the desktop CMake build and CI.
cmake_minimum_required(VERSION 3.22.1)

project(llamafu LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# Single dependency contract: the exact revision cloned by
# .github/workflows/build-apk.yml. There is no git submodule and no automatic
# network access during configure. The hash lives in <repo>/llama.cpp.pin so CI
# and both CMake builds cannot drift.
set(LLAMAFU_LLAMA_CPP_PIN_FILE
    "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../llama.cpp.pin")
if(EXISTS "${LLAMAFU_LLAMA_CPP_PIN_FILE}")
    file(STRINGS "${LLAMAFU_LLAMA_CPP_PIN_FILE}" LLAMAFU_LLAMA_CPP_COMMIT LIMIT_COUNT 1)
    string(STRIP "${LLAMAFU_LLAMA_CPP_COMMIT}" LLAMAFU_LLAMA_CPP_COMMIT)
endif()
if(NOT LLAMAFU_LLAMA_CPP_COMMIT MATCHES "^[0-9a-f]+$")
    message(FATAL_ERROR
        "Invalid llama.cpp pin in ${LLAMAFU_LLAMA_CPP_PIN_FILE}. "
        "Expected a lowercase hexadecimal commit hash.")
endif()
string(LENGTH "${LLAMAFU_LLAMA_CPP_COMMIT}" LLAMAFU_LLAMA_CPP_COMMIT_LENGTH)
if(NOT LLAMAFU_LLAMA_CPP_COMMIT_LENGTH EQUAL 40)
    message(FATAL_ERROR
        "Invalid llama.cpp pin in ${LLAMAFU_LLAMA_CPP_PIN_FILE}. "
        "Expected exactly 40 hexadecimal characters, got "
        "${LLAMAFU_LLAMA_CPP_COMMIT_LENGTH}.")
endif()

# Set the path to the llama.cpp directory
if(NOT DEFINED LLAMA_CPP_DIR)
    if(DEFINED ENV{LLAMA_CPP_DIR})
        set(LLAMA_CPP_DIR $ENV{LLAMA_CPP_DIR})
    else()
        # Match the Gradle default: a llama.cpp checkout at the repository root.
        set(LLAMA_CPP_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../../../llama.cpp")
    endif()
endif()
get_filename_component(LLAMA_CPP_DIR "${LLAMA_CPP_DIR}" ABSOLUTE)

# Verify that llama.cpp directory exists. The checkout is intentionally not a
# submodule, so the error must describe the real setup step.
if(NOT EXISTS "${LLAMA_CPP_DIR}/CMakeLists.txt")
    message(FATAL_ERROR
        "llama.cpp not found at ${LLAMA_CPP_DIR}.\n"
        "Clone the pinned revision to the repository root before building:\n"
        "  git clone --depth 1 https://github.com/ggml-org/llama.cpp llama.cpp\n"
        "  cd llama.cpp && git fetch --depth 1 origin ${LLAMAFU_LLAMA_CPP_COMMIT} "
        "&& git checkout FETCH_HEAD && cd ..\n"
        "Then set LLAMA_CPP_DIR (or -DLLAMA_CPP_DIR=<path>) if it lives elsewhere.")
endif()

# Fail early with one actionable message instead of a late compiler error when
# the checkout is older/newer than the pinned tree.
foreach(required_source
        "tools/mtmd/mtmd.cpp"
        "tools/mtmd/models/qwen3vl.cpp")
    if(NOT EXISTS "${LLAMA_CPP_DIR}/${required_source}")
        message(FATAL_ERROR
            "llama.cpp at ${LLAMA_CPP_DIR} is missing ${required_source}.\n"
            "The build expects the pinned revision ${LLAMAFU_LLAMA_CPP_COMMIT}.")
    endif()
endforeach()

# Add the llama.cpp include directories
include_directories(
    ${LLAMA_CPP_DIR}
    ${LLAMA_CPP_DIR}/include
    ${LLAMA_CPP_DIR}/common
    ${LLAMA_CPP_DIR}/ggml/include
    ${LLAMA_CPP_DIR}/tools/mtmd
    ${LLAMA_CPP_DIR}/vendor
)

# Build llama.cpp as part of our build process
set(GGML_STATIC ON CACHE BOOL "" FORCE)
set(GGML_SHARED OFF CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(LLAMA_STATIC ON CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(GGML_LLAMAFILE OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_COMMON OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(LLAMA_CURL OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)

# Add llama.cpp subdirectory
add_subdirectory(${LLAMA_CPP_DIR} llama.cpp EXCLUDE_FROM_ALL)

# Create the llamafu library
add_library(
    llamafu
    SHARED
    llamafu.cpp
)

target_compile_features(llamafu PRIVATE cxx_std_17)
set_target_properties(llamafu PROPERTIES POSITION_INDEPENDENT_CODE ON)

# For Android, we need to link android and log libraries
# For Linux host, we skip these
if (ANDROID)
    target_link_libraries(
        llamafu
        llama
        ggml
        android
        log
    )
else()
    target_link_libraries(
        llamafu
        llama
        ggml
    )
endif()

# Multimodal support source files from llama.cpp/tools/mtmd
target_sources(llamafu PRIVATE
    ${LLAMA_CPP_DIR}/tools/mtmd/clip.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/mtmd.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/mtmd-audio.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/mtmd-helper.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/cogvlm.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/conformer.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/glm4v.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/internvl.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/kimivl.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/llama4.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/llava.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/minicpmv.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/pixtral.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/qwen2vl.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/qwen3vl.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/siglip.cpp
    ${LLAMA_CPP_DIR}/tools/mtmd/models/whisper-enc.cpp
)

# Host-only smoke test. Android ships the shared library; building a host-style
# executable for the device is not part of the APK and would add NDK link time
# without exercising anything.
if(NOT ANDROID)
    add_executable(
        test_llamafu
        test_llamafu.cpp
    )

    target_link_libraries(
        test_llamafu
        llamafu
        llama
        ggml
    )
endif()