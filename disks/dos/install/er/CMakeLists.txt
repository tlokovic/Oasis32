oasis32_add_dos_executable(er
    er.S
    er_parse.S
)

target_link_libraries(er-oasis32-exe PRIVATE
    oasis32_oafs
    oasis32_strings
)

oasis32_add_midway_executable(mw_er
    er.mw
)
