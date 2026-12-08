oasis32_add_dos_executable(ls
    ls.S
)

target_link_libraries(ls-oasis32-exe PRIVATE
    oasis32_dos_tools
)
