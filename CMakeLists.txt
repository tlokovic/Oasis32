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

add_custom_target(check
    COMMAND ${Python3_EXECUTABLE} "${CMAKE_CURRENT_SOURCE_DIR}/tools/run_all_tests.py"
    WORKING_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}"
    COMMENT "Running all host-side tests (tools, midway, Oasis32 Tier-1, itty)"
    USES_TERMINAL
)
