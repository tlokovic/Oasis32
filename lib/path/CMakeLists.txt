# =============================================================================
# Oasis32 Path Library (`oasis32_path`)
# =============================================================================
# Reusable bare-metal RISC-V static library implementing POSIX-style path
# validation, normalization, resolution, and component iteration
# (docs/Paths.md §8). Pure string logic with zero disk/OAFS dependency.
# =============================================================================

add_library(oasis32_path STATIC
    src/path.S
)

target_include_directories(oasis32_path
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(oasis32_path PUBLIC oasis32_abi)

target_compile_options(oasis32_path PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
