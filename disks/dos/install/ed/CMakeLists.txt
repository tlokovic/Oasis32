oasis32_add_dos_executable(ed
    ed.S
    ed_view.S
    ed_ui.S
    ed_state.S
)

target_link_libraries(ed-oasis32-exe PRIVATE
    oasis32_textbuf
    oasis32_oafs
    oasis32_path
    oasis32_strings
)

oasis32_add_midway_executable(mw_ed
    ed.mw
    INCLUDE_DIRS "${CMAKE_CURRENT_SOURCE_DIR}"
)
