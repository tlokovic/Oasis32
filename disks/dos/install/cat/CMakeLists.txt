oasis32_add_dos_executable(cat
    cat.S
)

target_link_libraries(cat-oasis32-exe PRIVATE
    oasis32_dos_tools
)

oasis32_add_midway_executable(mw_cat
    cat.mw
)
