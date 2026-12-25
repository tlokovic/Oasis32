oasis32_add_dos_executable(_legacy_ul
    ul.S
)

target_link_libraries(_legacy_ul-oasis32-exe PRIVATE
    _legacy_oasis32_oafs
    _legacy_oasis32_oaxf
    _legacy_oasis32_path
    _legacy_oasis32_strings
)

oasis32_add_midway_executable(ul
    ul.mw
)
