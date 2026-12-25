# Oasis32 Pseudorandom Number Generator Library (`_legacy_oasis32_rand`)
add_library(_legacy_oasis32_rand STATIC
    src/rand_seed.S
    src/rand_next.S
    src/rand_range.S
)

target_include_directories(_legacy_oasis32_rand PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_compile_options(_legacy_oasis32_rand PRIVATE ${OASIS32_ASM_FLAGS})
