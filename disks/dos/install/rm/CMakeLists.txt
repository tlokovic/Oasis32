oasis32_add_dos_executable(rm
    rm.S
)

target_link_libraries(rm-oasis32-exe PRIVATE
    oasis32_dos_tools
)
