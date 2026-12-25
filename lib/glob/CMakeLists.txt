# Oasis32 Multi-Segment `*` Wildcard Globbing Library (`_legacy_oasis32_glob`)
add_library(_legacy_oasis32_glob STATIC
    src/glob_match.S
    src/glob_walk.S
)

target_include_directories(_legacy_oasis32_glob PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_compile_options(_legacy_oasis32_glob PRIVATE ${OASIS32_ASM_FLAGS})

target_link_libraries(_legacy_oasis32_glob PUBLIC
    _legacy_oasis32_oafs
    _legacy_oasis32_path
    _legacy_oasis32_strings
)
