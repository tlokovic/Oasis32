cmake_minimum_required(VERSION 3.13)

# =============================================================================
# Oasis32 Flash-resident BIOS (XIP Flash-Resident)
# =============================================================================
# Built via oasis32_add_bios_executable (cmake/oasis32.cmake):
#   - Zero linked Pico SDK, C runtime, or third-party libraries
#   - Preprocesses internal/bios/ld/bios.ld.S with DEPFILE header tracking
#   - Emits oasis32_bios.elf, .dis, .bin, and flashable .uf2

if (NOT Python3_EXECUTABLE)
    find_package(Python3 COMPONENTS Interpreter REQUIRED)
endif()

set(_boot_menu_bg_bmp "${CMAKE_SOURCE_DIR}/internal/bios/assets/boot_menu_background.bmp")
set(_boot_menu_bg_bin "${CMAKE_CURRENT_BINARY_DIR}/boot_menu_background.bin")
set(_bmp_to_fb_script "${CMAKE_SOURCE_DIR}/cmake/bmp_to_fb.py")

add_custom_command(
    OUTPUT "${_boot_menu_bg_bin}"
    COMMAND ${Python3_EXECUTABLE} "${_bmp_to_fb_script}" "${_boot_menu_bg_bmp}" "${_boot_menu_bg_bin}"
    MAIN_DEPENDENCY "${_boot_menu_bg_bmp}"
    DEPENDS "${_bmp_to_fb_script}"
    COMMENT "Converting internal/bios/assets/boot_menu_background.bmp to 640x480 1bpp framebuffer"
    VERBATIM
)

set_source_files_properties(src/boot_menu_background.S PROPERTIES
    OBJECT_DEPENDS "${_boot_menu_bg_bin}"
    COMPILE_OPTIONS "-Wa,-I${CMAKE_CURRENT_BINARY_DIR}"
)

set(_bios_gas_sources
    src/boot.S
    src/clocks.S
    src/sys.S
    src/timer.S
    src/leds.S
    src/piezo.S
    src/uart0.S
    src/input.S
    src/sd.S
    src/sd_csd.S
    src/font.S
    src/video.S
    src/text.S
    src/abi_dispatch.S
    src/startup_tune.S
    src/boot_menu_background.S
    src/oaxf_rx.S
    src/bootloader.S
    src/main.S
)

oasis32_add_bios_executable(oasis32_bios ${_bios_gas_sources})

# Temporary non-relaxed reference build (-march=rv32ima_zifencei_zicsr -Wl,--no-relax)
# for Midway Core bit-identical BIOS verification (Validation Interregnum).
oasis32_add_bios_executable(oasis32_bios_norelax NO_RELAX ${_bios_gas_sources})

# Coexisting Midway Core BIOS build (`bios_mw.bin` + `bios_mw.uf2`)
oasis32_add_midway_bios(bios_mw src/bios_mw.mw
    INCLUDE_DIRS "${CMAKE_CURRENT_BINARY_DIR}"
    DEPENDS "${_boot_menu_bg_bin}"
)
