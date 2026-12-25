oasis32_add_dos_executable(_legacy_golfpaint
    golfpaint.S
    sprite_fb_repulsion.S
    ball_physics.S
    gfp_format.S
)

target_link_libraries(_legacy_golfpaint-oasis32-exe PRIVATE
    _legacy_oasis32_draw
    _legacy_oasis32_oafs
    _legacy_oasis32_path
    _legacy_oasis32_strings
)

oasis32_add_midway_executable(golfpaint
    golfpaint.mw
)
