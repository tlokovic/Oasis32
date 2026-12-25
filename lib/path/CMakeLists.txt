# =============================================================================
# Oasis32 Path Library (`_legacy_oasis32_path`)
# =============================================================================
# Reusable bare-metal RISC-V static library implementing POSIX-style path
# validation, normalization, resolution, and component iteration
# (docs/Paths.md §8). Pure string logic with zero disk/OAFS dependency.
# =============================================================================

add_library(_legacy_oasis32_path STATIC
    src/path.S
)

target_include_directories(_legacy_oasis32_path
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(_legacy_oasis32_path PUBLIC oasis32_abi)

target_compile_options(_legacy_oasis32_path PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
