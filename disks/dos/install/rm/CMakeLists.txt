oasis32_add_dos_executable(_legacy_rm
    rm.S
)

target_link_libraries(_legacy_rm-oasis32-exe PRIVATE
    _legacy_oasis32_dos_tools
)

oasis32_add_midway_executable(rm
    rm.mw
)
