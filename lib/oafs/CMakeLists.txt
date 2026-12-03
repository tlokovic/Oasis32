# =============================================================================
# Oasis32 OasisFS Filesystem Library (`oasis32_oafs`)
# =============================================================================
# Reusable bare-metal RISC-V static library implementing the OasisFS v1 API
# (docs/Filesystem.md §9) on top of the Oasis32 BIOS SD ABI (`BIOS_SD_*`).
# =============================================================================

add_library(oasis32_oafs STATIC
    src/oafs_log.S
    src/oafs_internal.S
    src/oafs_disk.S
    src/oafs_file.S
    src/oafs_dir.S
)

target_include_directories(oasis32_oafs
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(oasis32_oafs PUBLIC oasis32_abi)

target_compile_options(oasis32_oafs PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
