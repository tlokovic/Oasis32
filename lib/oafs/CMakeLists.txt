# =============================================================================
# Oasis32 OasisFS Filesystem Library (`_legacy_oasis32_oafs`)
# =============================================================================
# Reusable bare-metal RISC-V static library implementing the OasisFS v1 API
# (docs/Filesystem.md §9) on top of the Oasis32 BIOS SD ABI (`BIOS_SD_*`).
# =============================================================================

set(_oafs_sources
    src/oafs_log.S
    src/oafs_internal.S
    src/oafs_disk.S
    src/oafs_file.S
    src/oafs_dir.S
)

# Default production library: logging stripped (-DOAFS_DISABLE_LOGGING)
add_library(_legacy_oasis32_oafs STATIC ${_oafs_sources})

target_include_directories(_legacy_oasis32_oafs
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(_legacy_oasis32_oafs PUBLIC oasis32_abi)

target_compile_definitions(_legacy_oasis32_oafs PRIVATE OAFS_DISABLE_LOGGING)

target_compile_options(_legacy_oasis32_oafs PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)

# Diagnostic variant: serial logging compiled in (used by disks/test_suite)
add_library(_legacy_oasis32_oafs_log STATIC ${_oafs_sources})

target_include_directories(_legacy_oasis32_oafs_log
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(_legacy_oasis32_oafs_log PUBLIC oasis32_abi)

target_compile_options(_legacy_oasis32_oafs_log PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
