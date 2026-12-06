oasis32_add_disk_executable(paint_demo
    paint_demo.S
)

oasis32_add_dos_executable(paint
    paint_demo.S
)
target_compile_definitions(paint_oa32_exe PRIVATE PAINT_OAEX)
