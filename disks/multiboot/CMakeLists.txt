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
    COMMENT "Converting internal/bios/assets/boot_menu_background.bmp for MultiBoot"
    VERBATIM
)

set_source_files_properties(bg_bitmap.S PROPERTIES
    OBJECT_DEPENDS "${_boot_menu_bg_bin}"
    COMPILE_OPTIONS "-Wa,-I${CMAKE_CURRENT_BINARY_DIR}"
)

oasis32_add_disk_executable(multiboot
    multiboot.S
    trampoline.S
    bg_bitmap.S
)
