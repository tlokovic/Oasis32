# =============================================================================
# Oasis32 `.pack` v1 Archive Format Library (`oasis32_pack`)
# =============================================================================
# Reusable bare-metal RISC-V static library for `.pack` v1 archive header and
# entry codec, CRC-32, and relative path validation. Zero global state and zero
# BIOS/DOS/disk dependencies.
# =============================================================================

add_library(oasis32_pack STATIC
    src/pack_format.S
)

target_include_directories(oasis32_pack
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(oasis32_pack PUBLIC oasis32_abi)

target_compile_options(oasis32_pack PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
