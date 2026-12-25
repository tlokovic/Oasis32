oasis32_add_dos_executable(_legacy_mv
    mv.S
)

target_link_libraries(_legacy_mv-oasis32-exe PRIVATE
    _legacy_oasis32_dos_tools
)

oasis32_add_midway_executable(mv
    mv.mw
)
