oasis32_add_dos_executable(font
    font.S
)

target_link_libraries(font-oasis32-exe PRIVATE
    oasis32_font
    oasis32_oafs
    oasis32_path
    oasis32_strings
)

oasis32_add_midway_executable(mw_font
    font.mw
)
