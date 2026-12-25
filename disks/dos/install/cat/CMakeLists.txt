oasis32_add_dos_executable(_legacy_cat
    cat.S
)

target_link_libraries(_legacy_cat-oasis32-exe PRIVATE
    _legacy_oasis32_dos_tools
)

oasis32_add_midway_executable(cat
    cat.mw
)
