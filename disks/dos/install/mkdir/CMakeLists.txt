oasis32_add_dos_executable(mkdir
    mkdir.S
)

target_link_libraries(mkdir-oasis32-exe PRIVATE
    oasis32_dos_tools
)

oasis32_add_midway_executable(mw_mkdir
    mkdir.mw
)
