cmake_minimum_required(VERSION 3.20)

project(Oasis32 LANGUAGES NONE)

include(host/cmake/oasis32.cmake)
include(host/cmake/o32.cmake)
include(host/cmake/ws.cmake)

add_custom_target(check
    COMMAND ${Python3_EXECUTABLE} "${HOST_ROOT}/tools/run_all_tests.py"
    WORKING_DIRECTORY "${OASIS32_ROOT}"
    COMMENT "Running all host-side tests (tools, midway, Oasis32 Tier-1, itty)"
    USES_TERMINAL
)
