oasis32_add_dos_executable(_legacy_page
    page.S
    page_layout.S
)

target_link_libraries(_legacy_page-oasis32-exe PRIVATE
    _legacy_oasis32_dos_util
)
