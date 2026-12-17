# Oasis32 Pseudorandom Number Generator Library (`oasis32_rng`)
add_library(oasis32_rng STATIC
    src/rng_seed.S
    src/rng_next.S
    src/rng_range.S
)

target_include_directories(oasis32_rng PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_compile_options(oasis32_rng PRIVATE ${OASIS32_ASM_FLAGS})
