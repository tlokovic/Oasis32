oasis32_add_dos_executable(mv
    mv.S
)

target_link_libraries(mv-oasis32-exe PRIVATE
    oasis32_dos_tools
)

oasis32_add_midway_executable(mw_mv
    mv.mw
)
