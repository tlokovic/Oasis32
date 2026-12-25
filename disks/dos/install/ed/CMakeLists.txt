oasis32_add_dos_executable(_legacy_ed
    ed.S
    ed_view.S
    ed_ui.S
    ed_state.S
)

target_link_libraries(_legacy_ed-oasis32-exe PRIVATE
    _legacy_oasis32_textbuf
    _legacy_oasis32_oafs
    _legacy_oasis32_path
    _legacy_oasis32_strings
)

oasis32_add_midway_executable(ed
    ed.mw
    INCLUDE_DIRS "${CMAKE_CURRENT_SOURCE_DIR}"
)
