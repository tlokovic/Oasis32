oasis32_add_dos_executable(ul
    ul.S
)

target_link_libraries(ul-oasis32-exe PRIVATE
    oasis32_oafs
    oasis32_oaxf
    oasis32_path
    oasis32_strings
)

oasis32_add_midway_executable(mw_ul
    ul.mw
)
