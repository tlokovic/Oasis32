oasis32_add_disk_executable(collision_test
    collision_test.S
    sprite_fb_repulsion.S
)

target_link_libraries(collision_test-oasis32-boot PRIVATE
    oasis32_draw
    oasis32_strings
)
