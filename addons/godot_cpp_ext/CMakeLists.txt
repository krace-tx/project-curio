# ==============================================================================
# GodotCppExt 多目标解耦与动态拓扑发现构建脚本
# 1. 自动向上回溯定位 project.godot 工作区根，消除相对层级硬编码隐患；
# 2. 任意深度扫描 src/**/native/ 并按 core / bridge / tests 三路自动分流；
# 3. 物理隔离零引擎依赖静态库 curio_native_core、桥接动态库 godot_cpp_ext 与独立单测程序 curio_native_tests；
# 4. 统一锁定全生成器产物输出目录至 artifacts，杜绝多配置生成器路径漂移。
# ==============================================================================
cmake_minimum_required(VERSION 3.22)
project(godot_cpp_ext LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_CXX_VISIBILITY_PRESET hidden)
set(CMAKE_VISIBILITY_INLINES_HIDDEN ON)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

option(GODOT_CPP_EXT_BUILD_BRIDGE "Build godot-cpp GDExtension shared bridge library" ON)
option(GODOT_CPP_EXT_BUILD_STANDALONE_TESTS "Build standalone pure C++ unit test executable" OFF)
option(GODOT_CPP_EXT_INCLUDE_TESTS "Include src/test/**/native sources in non-release builds" ON)
option(GODOT_CPP_EXT_EMBED_DOCS "Embed C++ doc-comment XML into editor and debug bridge binaries" ON)

set(WORKSPACE_ROOT "" CACHE PATH "Explicit Godot workspace root directory containing project.godot")
set(GODOT_CPP_DIR "${CMAKE_CURRENT_SOURCE_DIR}/toolchain/godot-cpp" CACHE PATH "Path to godot-cpp source tree")
set(GODOT_CPP_EXT_ARTIFACT_DIR "${CMAKE_BINARY_DIR}/artifacts" CACHE PATH "Deterministic output directory for built binaries")
set(GODOT_CPP_EXT_OUTPUT_STEM "" CACHE STRING "Explicit shared library output stem override")

# 从起始目录逐级向上探测包含 project.godot 的工作区根目录。
function(_discover_workspace_root OUT_VAR)
    if(NOT "${WORKSPACE_ROOT}" STREQUAL "" AND EXISTS "${WORKSPACE_ROOT}")
        get_filename_component(_resolved "${WORKSPACE_ROOT}" ABSOLUTE)
        set(${OUT_VAR} "${_resolved}" PARENT_SCOPE)
        return()
    endif()
    get_filename_component(_cur "${CMAKE_CURRENT_SOURCE_DIR}" ABSOLUTE)
    while(TRUE)
        if(EXISTS "${_cur}/project.godot")
            set(${OUT_VAR} "${_cur}" PARENT_SCOPE)
            return()
        endif()
        get_filename_component(_parent "${_cur}" DIRECTORY)
        if("${_parent}" STREQUAL "${_cur}")
            break()
        endif()
        set(_cur "${_parent}")
    endwhile()
    get_filename_component(_fallback "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
    set(${OUT_VAR} "${_fallback}" PARENT_SCOPE)
endfunction()

# 检查源码路径是否位于包含 .gdignore 的隔离目录树内。
function(_is_gdignored_path FILE_PATH ROOT_DIR OUT_IGNORED)
    get_filename_component(_dir "${FILE_PATH}" DIRECTORY)
    while(NOT "${_dir}" STREQUAL "${ROOT_DIR}" AND NOT "${_dir}" STREQUAL "")
        if(EXISTS "${_dir}/.gdignore")
            set(${OUT_IGNORED} TRUE PARENT_SCOPE)
            return()
        endif()
        get_filename_component(_next "${_dir}" DIRECTORY)
        if("${_next}" STREQUAL "${_dir}")
            break()
        endif()
        set(_dir "${_next}")
    endwhile()
    set(${OUT_IGNORED} FALSE PARENT_SCOPE)
endfunction()

# 为指定目标注入统一的编译警告、无异常与确定性浮点优化标志。
function(_apply_strict_cpp_flags TARGET_NAME)
    if(MSVC)
        target_compile_options(${TARGET_NAME} PRIVATE /O2 /W4 /EHs-c- /utf-8)
    else()
        target_compile_options(${TARGET_NAME} PRIVATE
            -O3
            -Wall
            -Wextra
            -fno-exceptions
            -fno-math-errno
            -ffp-contract=off
        )
    endif()
endfunction()

# 锁定单配置与多配置生成器的全部产物输出目录至同一确定性路径。
function(_lock_artifact_directory TARGET_NAME OUT_DIR)
    set_target_properties(${TARGET_NAME} PROPERTIES
        ARCHIVE_OUTPUT_DIRECTORY "${OUT_DIR}"
        LIBRARY_OUTPUT_DIRECTORY "${OUT_DIR}"
        RUNTIME_OUTPUT_DIRECTORY "${OUT_DIR}"
    )
    foreach(_cfg IN ITEMS DEBUG RELEASE RELWITHDEBINFO MINSIZEREL)
        set_target_properties(${TARGET_NAME} PROPERTIES
            ARCHIVE_OUTPUT_DIRECTORY_${_cfg} "${OUT_DIR}"
            LIBRARY_OUTPUT_DIRECTORY_${_cfg} "${OUT_DIR}"
            RUNTIME_OUTPUT_DIRECTORY_${_cfg} "${OUT_DIR}"
        )
    endforeach()
endfunction()

_discover_workspace_root(RESOLVED_WORKSPACE_ROOT)
set(SRC_ROOT "${RESOLVED_WORKSPACE_ROOT}/src")

# 任意深度扫描 src 下全部 C++ 源文件与头文件，按 /native/ 子树自动归类
set(NATIVE_CORE_SOURCES "${CMAKE_CURRENT_SOURCE_DIR}/cpp/core/ext_core.cpp")
set(NATIVE_CORE_INCLUDE_DIRS "${CMAKE_CURRENT_SOURCE_DIR}/cpp/core")
set(NATIVE_BRIDGE_SOURCES "")
set(NATIVE_BRIDGE_INCLUDE_DIRS "${CMAKE_CURRENT_SOURCE_DIR}/cpp")
set(NATIVE_TEST_SOURCES "${CMAKE_CURRENT_SOURCE_DIR}/cpp/tests/test_main.cpp")

if(EXISTS "${SRC_ROOT}")
    file(GLOB_RECURSE _CANDIDATE_FILES CONFIGURE_DEPENDS
        "${SRC_ROOT}/*.cpp"
        "${SRC_ROOT}/*.h"
        "${SRC_ROOT}/*.hpp"
    )
    foreach(_fp IN LISTS _CANDIDATE_FILES)
        if(NOT "${_fp}" MATCHES "/native/")
            continue()
        endif()
        _is_gdignored_path("${_fp}" "${SRC_ROOT}" _ignored)
        if(_ignored)
            continue()
        endif()
        set(_is_test_tree FALSE)
        if("${_fp}" MATCHES "^${SRC_ROOT}/test/")
            set(_is_test_tree TRUE)
        endif()

        get_filename_component(_fdir "${_fp}" DIRECTORY)
        if("${_fp}" MATCHES "\\.(h|hpp)$")
            if("${_fp}" MATCHES "/native/(core|kernel)/")
                list(APPEND NATIVE_CORE_INCLUDE_DIRS "${_fdir}")
            elseif(NOT "${_fp}" MATCHES "/native/tests/")
                list(APPEND NATIVE_BRIDGE_INCLUDE_DIRS "${_fdir}")
            endif()
            continue()
        endif()

        if("${_fp}" MATCHES "/native/tests/")
            list(APPEND NATIVE_TEST_SOURCES "${_fp}")
        elseif("${_fp}" MATCHES "/native/(core|kernel)/")
            if(GODOT_CPP_EXT_INCLUDE_TESTS OR NOT _is_test_tree)
                list(APPEND NATIVE_CORE_SOURCES "${_fp}")
                list(APPEND NATIVE_CORE_INCLUDE_DIRS "${_fdir}")
            endif()
        else()
            if(GODOT_CPP_EXT_INCLUDE_TESTS OR NOT _is_test_tree)
                list(APPEND NATIVE_BRIDGE_SOURCES "${_fp}")
                list(APPEND NATIVE_BRIDGE_INCLUDE_DIRS "${_fdir}")
            endif()
        endif()
    endforeach()
endif()

list(REMOVE_DUPLICATES NATIVE_CORE_INCLUDE_DIRS)
list(REMOVE_DUPLICATES NATIVE_BRIDGE_INCLUDE_DIRS)

# Target 1: 零 Godot 头文件依赖的纯 C++20 核心静态库
add_library(curio_native_core STATIC ${NATIVE_CORE_SOURCES})
target_include_directories(curio_native_core PUBLIC ${NATIVE_CORE_INCLUDE_DIRS})
_apply_strict_cpp_flags(curio_native_core)
_lock_artifact_directory(curio_native_core "${GODOT_CPP_EXT_ARTIFACT_DIR}")

# Target 2: 脱离引擎秒级运行的纯 C++20 独立单元测试程序
if(GODOT_CPP_EXT_BUILD_STANDALONE_TESTS)
    enable_testing()
    add_executable(curio_native_tests ${NATIVE_TEST_SOURCES})
    target_include_directories(curio_native_tests PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/cpp/tests")
    target_link_libraries(curio_native_tests PRIVATE curio_native_core)
    _apply_strict_cpp_flags(curio_native_tests)
    _lock_artifact_directory(curio_native_tests "${GODOT_CPP_EXT_ARTIFACT_DIR}")
    add_test(NAME curio_native_tests COMMAND curio_native_tests)
endif()

# Target 3: 基于 godot-cpp 的 GDExtension 薄桥接动态库
if(GODOT_CPP_EXT_BUILD_BRIDGE)
    set(GODOTCPP_API_VERSION "4.7" CACHE STRING "Godot API version for godot-cpp")
    set(GODOTCPP_DISABLE_EXCEPTIONS ON CACHE BOOL "Disable C++ exceptions")
    set(GODOTCPP_SYMBOL_VISIBILITY "hidden" CACHE STRING "Hide internal symbols")
    set(GODOTCPP_SYSTEM_HEADERS ON CACHE BOOL "Treat godot-cpp headers as system headers")
    set(GODOTCPP_ENABLE_TESTING OFF CACHE BOOL "Disable godot-cpp internal tests")

    if(NOT EXISTS "${GODOT_CPP_DIR}/CMakeLists.txt")
        message(FATAL_ERROR "godot-cpp CMakeLists.txt not found at GODOT_CPP_DIR='${GODOT_CPP_DIR}'")
    endif()
    add_subdirectory("${GODOT_CPP_DIR}" "${CMAKE_BINARY_DIR}/godot-cpp-build")

    file(GLOB EXT_BASE_BRIDGE_SOURCES CONFIGURE_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/cpp/*.cpp")
    set(ALL_BRIDGE_SOURCES ${EXT_BASE_BRIDGE_SOURCES} ${NATIVE_BRIDGE_SOURCES})

    add_library(godot_cpp_ext SHARED ${ALL_BRIDGE_SOURCES})
    target_include_directories(godot_cpp_ext
        PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/cpp"
        PRIVATE ${NATIVE_BRIDGE_INCLUDE_DIRS}
    )
    target_link_libraries(godot_cpp_ext PRIVATE curio_native_core godot::cpp)
    _apply_strict_cpp_flags(godot_cpp_ext)
    _lock_artifact_directory(godot_cpp_ext "${GODOT_CPP_EXT_ARTIFACT_DIR}")

    if(ANDROID)
        # 强制 16KB 内存页对齐，满足新世代 Android 商店二进制规范
        target_link_options(godot_cpp_ext PRIVATE "-Wl,-z,max-page-size=16384")
    endif()

    if(GODOT_CPP_EXT_EMBED_DOCS)
        find_package(Python3 COMPONENTS Interpreter REQUIRED)
        set(EXT_DOC_GEN_CPP "${CMAKE_CURRENT_BINARY_DIR}/gen/ext_doc_data.cpp")
        set(EXT_DOC_XML_DIR "${CMAKE_CURRENT_BINARY_DIR}/gen/doc_classes")
        add_custom_command(
            OUTPUT "${EXT_DOC_GEN_CPP}"
            COMMAND "${Python3_EXECUTABLE}"
                "${CMAKE_CURRENT_SOURCE_DIR}/toolchain/doc_emitter.py"
                --output "${EXT_DOC_GEN_CPP}"
                --xml-dir "${EXT_DOC_XML_DIR}"
                ${ALL_BRIDGE_SOURCES}
            DEPENDS
                "${CMAKE_CURRENT_SOURCE_DIR}/toolchain/doc_emitter.py"
                "${CMAKE_CURRENT_SOURCE_DIR}/toolchain/doc_parser.py"
                ${ALL_BRIDGE_SOURCES}
            COMMENT "Generating GDExtension embedded XML documentation"
            VERBATIM
        )
        target_sources(godot_cpp_ext PRIVATE "${EXT_DOC_GEN_CPP}")
    endif()

    if(NOT "${GODOT_CPP_EXT_OUTPUT_STEM}" STREQUAL "")
        set_target_properties(godot_cpp_ext PROPERTIES
            PREFIX ""
            OUTPUT_NAME "${GODOT_CPP_EXT_OUTPUT_STEM}"
        )
    elseif(ANDROID)
        set_target_properties(godot_cpp_ext PROPERTIES
            PREFIX "lib"
            OUTPUT_NAME "godot_cpp_ext.android.${ANDROID_ABI}"
            SUFFIX ".so"
        )
    elseif(APPLE)
        set_target_properties(godot_cpp_ext PROPERTIES
            PREFIX "lib"
            OUTPUT_NAME "godot_cpp_ext.macos.universal"
            SUFFIX ".dylib"
        )
    elseif(WIN32)
        set_target_properties(godot_cpp_ext PROPERTIES
            PREFIX "lib"
            OUTPUT_NAME "godot_cpp_ext.windows.x86_64"
            SUFFIX ".dll"
        )
    else()
        set(_linux_arch "${CMAKE_SYSTEM_PROCESSOR}")
        if("${_linux_arch}" MATCHES "^(aarch64|arm64)$")
            set(_linux_arch "arm64")
        else()
            set(_linux_arch "x86_64")
        endif()
        set_target_properties(godot_cpp_ext PROPERTIES
            PREFIX "lib"
            OUTPUT_NAME "godot_cpp_ext.linux.${_linux_arch}"
            SUFFIX ".so"
        )
    endif()
endif()
