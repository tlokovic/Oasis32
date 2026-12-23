oasis32_add_dos_executable(fontedit
    fontedit.S
)

set_source_files_properties(fontedit.S PROPERTIES
    OBJECT_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/sample_text.txt"
    COMPILE_OPTIONS "-Wa,-I${CMAKE_CURRENT_SOURCE_DIR}"
)

target_link_libraries(fontedit-oasis32-exe PRIVATE
    oasis32_font
    oasis32_oafs
    oasis32_path
    oasis32_strings
)

oasis32_add_midway_executable(mw_fontedit
    fontedit.mw
    DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/sample_text.txt"
)
