oasis32_add_disk_executable(_legacy_drawrand
    drawrand.S
)

target_link_libraries(_legacy_drawrand-oasis32-boot PRIVATE
    _legacy_oasis32_draw
    _legacy_oasis32_rand
)

oasis32_add_midway_boot(drawrand
    drawrand.mw
)
