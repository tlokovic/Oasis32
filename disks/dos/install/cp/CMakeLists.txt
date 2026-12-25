oasis32_add_dos_executable(_legacy_cp
    cp.S
)

target_link_libraries(_legacy_cp-oasis32-exe PRIVATE
    _legacy_oasis32_dos_tools
)

oasis32_add_midway_executable(cp
    cp.mw
)
