oasis32_add_dos_executable(_legacy_help
    help.S
)

target_link_libraries(_legacy_help-oasis32-exe PRIVATE
    _legacy_oasis32_oafs
    _legacy_oasis32_strings
)

oasis32_add_midway_executable(help
    help.mw
)
