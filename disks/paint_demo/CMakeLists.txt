oasis32_add_disk_executable(_legacy_paint
    paint_demo.S
)

oasis32_add_dos_executable(_legacy_paint
    paint_demo.S
)
target_compile_definitions(_legacy_paint-oasis32-exe PRIVATE PAINT_DOS_EXE)

oasis32_add_midway_boot(paint
    paint_demo.mw
)

oasis32_add_midway_executable(paint
    paint.mw
)
