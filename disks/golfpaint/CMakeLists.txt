oasis32_add_dos_executable(golfpaint
    golfpaint.S
    sprite_fb_repulsion.S
    ball_physics.S
    gfp_format.S
)

target_link_libraries(golfpaint-oasis32-exe PRIVATE
    oasis32_draw
    oasis32_oafs
    oasis32_path
    oasis32_strings
)

oasis32_add_midway_executable(mw_golfpaint
    golfpaint.mw
)
