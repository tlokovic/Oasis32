oasis32_add_dos_executable(page
    page.S
    page_layout.S
)

target_link_libraries(page-oasis32-exe PRIVATE
    oasis32_dos_util
)
