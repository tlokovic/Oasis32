oasis32_add_dos_executable(_legacy_mkdir
    mkdir.S
)

target_link_libraries(_legacy_mkdir-oasis32-exe PRIVATE
    _legacy_oasis32_dos_tools
)

oasis32_add_midway_executable(mkdir
    mkdir.mw
)
