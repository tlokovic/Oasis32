oasis32_add_dos_executable(touch
    touch.S
)

target_link_libraries(touch-oasis32-exe PRIVATE
    oasis32_dos_tools
)
