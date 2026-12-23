oasis32_add_dos_executable(help
    help.S
)

target_link_libraries(help-oasis32-exe PRIVATE
    oasis32_oafs
    oasis32_strings
)

oasis32_add_midway_executable(mw_help
    help.mw
)
