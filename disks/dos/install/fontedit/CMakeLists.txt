oasis32_add_dos_executable(_legacy_fontedit
    fontedit.S
)

set_source_files_properties(fontedit.S PROPERTIES
    OBJECT_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/sample_text.txt"
    COMPILE_OPTIONS "-Wa,-I${CMAKE_CURRENT_SOURCE_DIR}"
)

target_link_libraries(_legacy_fontedit-oasis32-exe PRIVATE
    _legacy_oasis32_font
    _legacy_oasis32_oafs
    _legacy_oasis32_path
    _legacy_oasis32_strings
)

oasis32_add_midway_executable(fontedit
    fontedit.mw
    DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/sample_text.txt"
)
