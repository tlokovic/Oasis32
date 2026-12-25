# =============================================================================
# Oasis32 Flash-Resident BIOS (Midway Plus/Core)
# =============================================================================
# Emits `bios.bin` and flashable `bios.uf2` via `oasis32_add_midway_bios`.

if (NOT Python3_EXECUTABLE)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
endif()

set(_boot_menu_bg_bmp "${CMAKE_CURRENT_SOURCE_DIR}/private/boot_menu_background.bmp")
set(_boot_menu_bg_bin "${CMAKE_CURRENT_BINARY_DIR}/boot_menu_background.bin")
set(_bmp_to_fb_script "${OASIS32_ROOT}/cmake/bmp_to_fb.py")

add_custom_command(
    OUTPUT "${_boot_menu_bg_bin}"
    COMMAND ${Python3_EXECUTABLE} "${_bmp_to_fb_script}" "${_boot_menu_bg_bmp}" "${_boot_menu_bg_bin}"
    MAIN_DEPENDENCY "${_boot_menu_bg_bmp}"
    DEPENDS "${_bmp_to_fb_script}"
    COMMENT "Converting bios/private/boot_menu_background.bmp to 640x480 1bpp framebuffer"
    VERBATIM
)

oasis32_add_midway_bios(bios private/bios_main.mw
    INCLUDE_DIRS "${CMAKE_CURRENT_BINARY_DIR}"
    DEPENDS "${_boot_menu_bg_bin}"
)

# Legacy gas/ld BIOS (`_legacy_bios`)
add_subdirectory(legacy)
