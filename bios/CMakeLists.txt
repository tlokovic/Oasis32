# =============================================================================
# Oasis32 Flash-Resident BIOS (Midway Plus/Core)
# =============================================================================
# Emits `bios.bin` and flashable `bios.uf2` via `oasis32_add_midway_bios`.
# (`private/boot_menu_background.bin` is checked in; regenerate with
# `cmake/bmp_to_fb.py` when editing `private/boot_menu_background.bmp`.)

oasis32_add_midway_bios(bios private/bios_main.mw)

# Legacy gas/ld BIOS (`_legacy_bios`)
add_subdirectory(legacy)
