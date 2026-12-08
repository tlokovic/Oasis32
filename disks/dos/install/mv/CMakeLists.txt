oasis32_add_dos_executable(mv
    mv.S
)

target_link_libraries(mv-oasis32-exe PRIVATE
    oasis32_dos_tools
)
