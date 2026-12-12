cmake_minimum_required(VERSION 3.18)
project(nyx_qjs LANGUAGES C)

include(CheckCCompilerFlag)
find_package(Threads REQUIRED)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)

set(QJS_DIR "${CMAKE_CURRENT_SOURCE_DIR}/third_party/quickjs-ng")

add_library(qjs STATIC
    "${QJS_DIR}/dtoa.c"
    "${QJS_DIR}/libregexp.c"
    "${QJS_DIR}/libunicode.c"
    "${QJS_DIR}/quickjs.c"
)

target_include_directories(qjs PUBLIC
    "${QJS_DIR}"
)

target_compile_definitions(qjs PRIVATE
    QUICKJS_NG_BUILD
    _GNU_SOURCE
)

if(WIN32)
    target_compile_definitions(qjs PRIVATE
        WIN32_LEAN_AND_MEAN
        _WIN32_WINNT=0x0601
    )
    if(CMAKE_C_COMPILER_ID STREQUAL "Clang" AND NOT MSVC)
        target_compile_definitions(qjs PRIVATE
            _CRT_SECURE_NO_WARNINGS
            _CRT_NONSTDC_NO_DEPRECATE
        )
    endif()
else()
    target_link_libraries(qjs PUBLIC m)
endif()

check_c_compiler_flag(-funsigned-char QJS_HAS_FUNSIGNED_CHAR)
if(QJS_HAS_FUNSIGNED_CHAR)
    target_compile_options(qjs PRIVATE -funsigned-char)
endif()

if(MSVC)
    check_c_compiler_flag(/experimental:c11atomics QJS_HAS_MSVC_C11_ATOMICS)
    if(QJS_HAS_MSVC_C11_ATOMICS)
        target_compile_options(qjs PRIVATE /experimental:c11atomics)
    endif()
endif()

target_link_libraries(qjs PUBLIC
    ${CMAKE_DL_LIBS}
    Threads::Threads
)

add_library(nyx_qjs SHARED
    nyx_qjs_bridge.c
)

target_include_directories(nyx_qjs PUBLIC
    ${CMAKE_CURRENT_SOURCE_DIR}
)

target_link_libraries(nyx_qjs PRIVATE qjs)

if(ANDROID)
    target_link_options(nyx_qjs PRIVATE "-Wl,-z,max-page-size=16384")
endif()
