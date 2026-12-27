# =============================================================================
# Oasis32 Shared CMake Helpers
# =============================================================================
# Anchors `OASIS32_ROOT` and loads the Midway Plus/Core (`.mw`) build helpers.
# =============================================================================

include_guard(GLOBAL)

get_filename_component(OASIS32_ROOT "${CMAKE_CURRENT_LIST_DIR}/.." ABSOLUTE)

# Midway Core/Plus (.mw) target helpers
include("${CMAKE_CURRENT_LIST_DIR}/midway.cmake")
