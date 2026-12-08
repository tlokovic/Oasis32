# =============================================================================
# Oasis32 Unified Two-Tier Test Suite (`disks/test_suite`)
# =============================================================================
# Links co-located subsystem `*_test.S` files (never linked into production
# targets) against `oasis32_test_harness` and `oasis32_test_sink_bios`.
# =============================================================================

oasis32_add_disk_executable(test_suite
    main.S
    # Tier 1 — Pure RAM-only unit tests
    "${CMAKE_SOURCE_DIR}/lib/strings/src/strings_test.S"
    "${CMAKE_SOURCE_DIR}/lib/path/src/path_test.S"
    "${CMAKE_SOURCE_DIR}/lib/font/src/font_test.S"
    # Tier 2 — Destructive SD/hardware integration tests (safety-gated)
    "${CMAKE_SOURCE_DIR}/lib/oafs/src/oafs_sd_test.S"
)

target_link_libraries(test_suite-oasis32-boot PRIVATE
    oasis32_test_harness
    oasis32_test_sink_bios
    oasis32_strings
    oasis32_path
    oasis32_font
    oasis32_oafs
)
