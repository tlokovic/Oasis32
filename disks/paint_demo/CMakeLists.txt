oasis32_add_disk_executable(paint_demo
    paint_demo.S
)

oasis32_add_dos_executable(paint
    paint_demo.S
)
target_compile_definitions(paint-oasis32-exe PRIVATE PAINT_DOS_EXE)

oasis32_add_midway_boot(mw_paint_demo
    paint_demo.mw
)

oasis32_add_midway_executable(mw_paint
    paint.mw
)
