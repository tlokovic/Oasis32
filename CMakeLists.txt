cmake_minimum_required(VERSION 3.20)

project(Oasis32 LANGUAGES NONE)

# Oasis32 Midway Plus/Core build helpers
include(cmake/oasis32.cmake)

add_subdirectory(bios)
add_subdirectory(midway/oasis32)
add_subdirectory(dos)
add_subdirectory(boot_images)
add_subdirectory(apps)
add_subdirectory(itty/oasis32)

if (NOT Python3_EXECUTABLE)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
endif()

set(_oasis32_src_opack "${CMAKE_BINARY_DIR}/oasis32_src.opack")
file(GLOB_RECURSE _OASIS32_SRC_FILES CONFIGURE_DEPENDS
    "${CMAKE_CURRENT_SOURCE_DIR}/apps/*"
    "${CMAKE_CURRENT_SOURCE_DIR}/bios/*"
    "${CMAKE_CURRENT_SOURCE_DIR}/boot_images/*"
    "${CMAKE_CURRENT_SOURCE_DIR}/dos/*"
    "${CMAKE_CURRENT_SOURCE_DIR}/itty/oasis32/*"
    "${CMAKE_CURRENT_SOURCE_DIR}/lib/*"
    "${CMAKE_CURRENT_SOURCE_DIR}/midway/oasis32/*"
)
add_custom_command(
    OUTPUT "${_oasis32_src_opack}"
    COMMAND ${Python3_EXECUTABLE} "${CMAKE_CURRENT_SOURCE_DIR}/tools/pack_oasis32_src.py"
        "${_oasis32_src_opack}"
    DEPENDS
        "${CMAKE_CURRENT_SOURCE_DIR}/tools/pack_oasis32_src.py"
        "${CMAKE_CURRENT_SOURCE_DIR}/tools/pack_core.py"
        "${CMAKE_CURRENT_SOURCE_DIR}/ROOT"
        ${_OASIS32_SRC_FILES}
    COMMENT "Packing hardware-friendly Oasis32 source archive (oasis32_src.opack)"
    VERBATIM
)
add_custom_target(oasis32_src-opack ALL
    DEPENDS "${_oasis32_src_opack}"
)

add_custom_target(check
    COMMAND ${Python3_EXECUTABLE} "${CMAKE_CURRENT_SOURCE_DIR}/tools/run_all_tests.py"
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    COMMENT "Running all host-side tests (tools, midway, Oasis32 Tier-1, itty)"
    USES_TERMINAL
)
