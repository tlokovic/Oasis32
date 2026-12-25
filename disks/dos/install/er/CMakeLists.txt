oasis32_add_dos_executable(_legacy_er
    er.S
    er_parse.S
)

target_link_libraries(_legacy_er-oasis32-exe PRIVATE
    _legacy_oasis32_oafs
    _legacy_oasis32_strings
)

oasis32_add_midway_executable(er
    er.mw
)
