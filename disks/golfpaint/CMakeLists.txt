oasis32_add_disk_executable(golfpaint_boot
    golfpaint.S
    sprite_fb_repulsion.S
    ball_physics.S
)

target_link_libraries(golfpaint_boot-oasis32-boot PRIVATE
    oasis32_draw
    oasis32_strings
)

oasis32_add_dos_executable(golfpaint
    golfpaint.S
    sprite_fb_repulsion.S
    ball_physics.S
)

target_compile_definitions(golfpaint-oasis32-exe PRIVATE GOLFPAINT_DOS_EXE)
target_link_libraries(golfpaint-oasis32-exe PRIVATE
    oasis32_draw
    oasis32_strings
)
