oasis32_add_dos_executable(_legacy_font
    font.S
)

target_link_libraries(_legacy_font-oasis32-exe PRIVATE
    _legacy_oasis32_font
    _legacy_oasis32_oafs
    _legacy_oasis32_path
    _legacy_oasis32_strings
)

oasis32_add_midway_executable(font
    font.mw
)
