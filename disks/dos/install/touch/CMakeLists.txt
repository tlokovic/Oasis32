oasis32_add_dos_executable(_legacy_touch
    touch.S
)

target_link_libraries(_legacy_touch-oasis32-exe PRIVATE
    _legacy_oasis32_dos_tools
)

oasis32_add_midway_executable(touch
    touch.mw
)
