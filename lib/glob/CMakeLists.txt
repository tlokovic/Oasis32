# Oasis32 Multi-Segment `*` Wildcard Globbing Library (`oasis32_glob`)
add_library(oasis32_glob STATIC
    src/glob_match.S
    src/glob_walk.S
)

target_include_directories(oasis32_glob PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_compile_options(oasis32_glob PRIVATE ${OASIS32_ASM_FLAGS})

target_link_libraries(oasis32_glob PUBLIC
    oasis32_oafs
    oasis32_path
    oasis32_strings
)
