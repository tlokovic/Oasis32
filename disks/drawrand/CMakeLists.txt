oasis32_add_disk_executable(drawrand
    drawrand.S
)

target_link_libraries(drawrand-oasis32-boot PRIVATE
    oasis32_draw
    oasis32_rand
)

oasis32_add_midway_boot(mw_drawrand
    drawrand.mw
)
