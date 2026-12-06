oasis32_add_dos_executable(font
    font.S
)

target_link_libraries(font_oa32_exe PRIVATE
    oasis32_font
    oasis32_oafs
    oasis32_path
    oasis32_strings
)
