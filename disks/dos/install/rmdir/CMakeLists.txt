oasis32_add_dos_executable(rmdir
    rmdir.S
)

target_link_libraries(rmdir-oasis32-exe PRIVATE
    oasis32_dos_tools
)

oasis32_add_midway_executable(mw_rmdir
    rmdir.mw
)
