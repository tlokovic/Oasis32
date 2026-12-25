oasis32_add_dos_executable(_legacy_serialstat
    serialstat.S
)

target_link_libraries(_legacy_serialstat-oasis32-exe PRIVATE
    _legacy_oasis32_strings
)

oasis32_add_midway_executable(serialstat
    serialstat.mw
)
