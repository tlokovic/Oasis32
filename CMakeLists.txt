cmake_minimum_required(VERSION 3.20)

# Default to Oasis32's bare-metal RISC-V toolchain unless overridden on CLI/kit.
if (NOT DEFINED CMAKE_TOOLCHAIN_FILE)
    set(CMAKE_TOOLCHAIN_FILE "${CMAKE_CURRENT_SOURCE_DIR}/cmake/riscv32_toolchain.cmake")
endif()

project(Oasis32 LANGUAGES C ASM)

# Oasis32 shared ABI target & bare-metal build helpers
include(cmake/oasis32.cmake)

add_subdirectory(bios)
add_subdirectory(lib)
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
