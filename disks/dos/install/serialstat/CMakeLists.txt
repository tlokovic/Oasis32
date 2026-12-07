oasis32_add_dos_executable(serialstat
    serialstat.S
)

target_link_libraries(serialstat-oasis32-exe PRIVATE
    oasis32_strings
)
