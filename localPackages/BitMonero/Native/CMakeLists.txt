cmake_minimum_required(VERSION 3.24)
project(BitMoneroNative LANGUAGES C CXX)

set(MONERO_SOURCE "" CACHE PATH "Path to the pinned Monero source tree")
if(NOT EXISTS "${MONERO_SOURCE}/src/wallet/api/wallet2_api.h")
    message(FATAL_ERROR "MONERO_SOURCE must point to the pinned Monero source tree")
endif()

set(CMAKE_POSITION_INDEPENDENT_CODE ON)
# Link Monero's static targets into one framework with a small exported C API.
set(STATIC ON CACHE BOOL "" FORCE)
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(BUILD_DOCUMENTATION OFF CACHE BOOL "" FORCE)
set(BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(USE_DEVICE_TREZOR OFF CACHE BOOL "" FORCE)
set(CMAKE_DISABLE_FIND_PACKAGE_HIDAPI ON)
set(USE_READLINE OFF CACHE BOOL "" FORCE)
set(STACK_TRACE OFF CACHE BOOL "" FORCE)
set(ARCH default CACHE STRING "" FORCE)

if(CMAKE_SYSTEM_NAME STREQUAL "iOS")
    set(IOS ON)
    set(CMAKE_FIND_LIBRARY_SUFFIXES .a)
    set(GSSAPI_LIBRARY "" CACHE FILEPATH "ZeroMQ is built without GSSAPI" FORCE)
endif()

add_subdirectory("${MONERO_SOURCE}" monero EXCLUDE_FROM_ALL)

if(IOS)
    # Apple builds expose sys_icache_invalidate in libSystem on both iOS SDKs.
    foreach(target IN ITEMS obj_cncrypto randomx)
        target_compile_options(${target} PRIVATE
            -include "${CMAKE_CURRENT_SOURCE_DIR}/AppleInstructionCache.h")
    endforeach()
endif()

add_library(BitMoneroNative SHARED Bridge.cpp include/BitMoneroNative.h)
target_compile_features(BitMoneroNative PRIVATE cxx_std_17)
target_include_directories(BitMoneroNative
    PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${MONERO_SOURCE}/src")
target_link_libraries(BitMoneroNative PRIVATE wallet_api)
if(IOS)
    find_library(EXPAT_LIBRARY NAMES expat REQUIRED)
    find_library(ICONV_LIBRARY NAMES iconv REQUIRED)
    target_link_libraries(BitMoneroNative PRIVATE "${EXPAT_LIBRARY}" "${ICONV_LIBRARY}")
endif()
target_link_options(BitMoneroNative PRIVATE
    "LINKER:-exported_symbols_list,${CMAKE_CURRENT_SOURCE_DIR}/exports.txt")
set_target_properties(BitMoneroNative PROPERTIES
    FRAMEWORK TRUE
    FRAMEWORK_VERSION A
    MACOSX_FRAMEWORK_IDENTIFIER chat.bitchat.BitMoneroNative
    BUILD_WITH_INSTALL_RPATH TRUE
    INSTALL_NAME_DIR "@rpath"
    PUBLIC_HEADER "${CMAKE_CURRENT_SOURCE_DIR}/include/BitMoneroNative.h")

add_custom_command(TARGET BitMoneroNative POST_BUILD
    COMMAND "${CMAKE_COMMAND}" -E make_directory "$<TARGET_FILE_DIR:BitMoneroNative>/Modules"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different
        "${CMAKE_CURRENT_SOURCE_DIR}/module.modulemap"
        "$<TARGET_FILE_DIR:BitMoneroNative>/Modules/module.modulemap"
    VERBATIM)

if(CMAKE_SYSTEM_NAME STREQUAL "Darwin")
    add_custom_command(TARGET BitMoneroNative POST_BUILD
        COMMAND "${CMAKE_COMMAND}" -E create_symlink Versions/Current/Modules
            "$<TARGET_BUNDLE_DIR:BitMoneroNative>/Modules"
        VERBATIM)
    enable_testing()
    add_executable(bitmonero_smoke_test SmokeTest.c)
    target_link_libraries(bitmonero_smoke_test PRIVATE BitMoneroNative)
    add_test(NAME bitmonero_native_smoke COMMAND bitmonero_smoke_test)
endif()
