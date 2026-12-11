cmake_minimum_required(VERSION 3.18)
project(nyx_qjs LANGUAGES C)

set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_C_EXTENSIONS ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_C_VISIBILITY_PRESET hidden)

# Build quickjs-ng as a static library without CLI, examples, or libc modules.
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(QJS_ENABLE_INSTALL OFF CACHE BOOL "" FORCE)
set(QJS_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(QJS_BUILD_LIBC OFF CACHE BOOL "" FORCE)

add_subdirectory(third_party/quickjs-ng EXCLUDE_FROM_ALL)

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
