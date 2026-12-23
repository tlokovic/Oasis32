oasis32_add_dos_executable(cp
    cp.S
)

target_link_libraries(cp-oasis32-exe PRIVATE
    oasis32_dos_tools
)

oasis32_add_midway_executable(mw_cp
    cp.mw
)
