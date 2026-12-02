# =============================================================================
# Oasis32 OAFLAT Filesystem Library (`oasis32_oaflat`)
# =============================================================================
# Reusable bare-metal RISC-V static library implementing the OAFLAT v1 API
# (docs/OasisFlatFS.md §10) on top of the Oasis32 BIOS SD ABI (`BIOS_SD_*`).
# =============================================================================

add_library(oasis32_oaflat STATIC
    src/oaflat_disk.S
    src/oaflat_file.S
    src/oaflat_io.S
)

target_include_directories(oasis32_oaflat
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(oasis32_oaflat PUBLIC oasis32_abi)

target_compile_options(oasis32_oaflat PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
