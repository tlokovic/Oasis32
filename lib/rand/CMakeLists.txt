# Oasis32 Pseudorandom Number Generator Library (`oasis32_rand`)
add_library(oasis32_rand STATIC
    src/rand_seed.S
    src/rand_next.S
    src/rand_range.S
)

target_include_directories(oasis32_rand PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_compile_options(oasis32_rand PRIVATE ${OASIS32_ASM_FLAGS})

oasis32_add_midway_executable(rand_test_mw
    rand_test.mw
    DEPENDS rand.mw
)
