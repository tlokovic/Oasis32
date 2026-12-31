# =============================================================================
# Oasis32 Shared CMake Helpers (`host/cmake/oasis32.cmake`)
# =============================================================================
# Anchors `OASIS32_ROOT`, `O32_ROOT`, `WS_ROOT`, `HOST_ROOT` and loads the
# Midway Plus/Core (`.mw`) and Itty `.imod` build helpers.
# =============================================================================

include_guard(GLOBAL)

get_filename_component(OASIS32_ROOT "${CMAKE_CURRENT_LIST_DIR}/../.." ABSOLUTE)
set(O32_ROOT  "${OASIS32_ROOT}/o32")
set(WS_ROOT   "${OASIS32_ROOT}/ws")
set(HOST_ROOT "${OASIS32_ROOT}/host")

include("${CMAKE_CURRENT_LIST_DIR}/midway.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/imod.cmake")
