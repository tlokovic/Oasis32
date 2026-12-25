# =============================================================================
# Oasis32 Unified Three-Tier Test Suite (`disks/test_suite`)
# =============================================================================
# Links co-located subsystem `*_test.S` files (never linked into production
# targets) against `oasis32_test_harness` and `oasis32_test_sink_bios`.
# =============================================================================

set(TIER3_DOS_SCRIPTS
    "${CMAKE_SOURCE_DIR}/dos/tools/tests/01_basic.script"
    "${CMAKE_SOURCE_DIR}/dos/tools/tests/02_cp_mv.script"
    "${CMAKE_SOURCE_DIR}/dos/tools/tests/03_errors.script"
    "${CMAKE_SOURCE_DIR}/dos/tools/tests/04_recursive_multi.script"
    "${CMAKE_SOURCE_DIR}/dos/tools/tests/05_glob.script"
    "${CMAKE_SOURCE_DIR}/dos/tools/tests/06_cat.script"
)

set_source_files_properties("${CMAKE_SOURCE_DIR}/dos/legacy_lib/src/dos_tools_test.S" PROPERTIES
    COMPILE_OPTIONS "-Wa,-I${CMAKE_SOURCE_DIR}/dos/tools"
    OBJECT_DEPENDS  "${TIER3_DOS_SCRIPTS}"
)

oasis32_add_disk_executable(_legacy_test_suite
    main.S
    # Tier 1 — Pure RAM-only unit tests
    "${CMAKE_SOURCE_DIR}/lib/strings/src/strings_test.S"
    "${CMAKE_SOURCE_DIR}/lib/draw/src/draw_test.S"
    "${CMAKE_SOURCE_DIR}/lib/rand/src/rand_test.S"
    "${CMAKE_SOURCE_DIR}/lib/path/src/path_test.S"
    "${CMAKE_SOURCE_DIR}/lib/font/src/font_test.S"
    "${CMAKE_SOURCE_DIR}/lib/pack/src/pack_test.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_lib/src/dos_util_test.S"
    "${CMAKE_SOURCE_DIR}/lib/glob/src/glob_test.S"
    "${CMAKE_SOURCE_DIR}/lib/oafs/src/oafs_unit_test.S"
    "${CMAKE_SOURCE_DIR}/legacy_internal/bios/src/sd_csd.S"
    "${CMAKE_SOURCE_DIR}/legacy_internal/bios/src/sd_csd_test.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/page/page_layout.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/page/page_layout_test.S"
    "${CMAKE_SOURCE_DIR}/lib/textbuf/src/gapbuf_test.S"
    "${CMAKE_SOURCE_DIR}/lib/textbuf/src/opring_test.S"
    "${CMAKE_SOURCE_DIR}/lib/textbuf/src/tbuf_test.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/ed/ed_view.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/ed/ed_view_test.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/ed/ed_ui.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/ed/ed_ui_test.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/ed/ed_state.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/ed/ed_state_test.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/er/er_parse.S"
    "${CMAKE_SOURCE_DIR}/dos/legacy_tools/er/er_parse_test.S"
    "${CMAKE_SOURCE_DIR}/apps/golfpaint/sprite_fb_repulsion.S"
    "${CMAKE_SOURCE_DIR}/apps/golfpaint/sprite_fb_repulsion_test.S"
    "${CMAKE_SOURCE_DIR}/apps/golfpaint/ball_physics.S"
    "${CMAKE_SOURCE_DIR}/apps/golfpaint/ball_physics_test.S"
    "${CMAKE_SOURCE_DIR}/apps/golfpaint/gfp_format.S"
    "${CMAKE_SOURCE_DIR}/apps/golfpaint/gfp_format_test.S"
    # Tier 2 — Destructive SD/hardware integration tests (safety-gated)
    "${CMAKE_SOURCE_DIR}/lib/oafs/src/oafs_sd_test.S"
    "${CMAKE_SOURCE_DIR}/lib/glob/src/glob_sd_test.S"
    # Tier 3 — Script-driven DOS file tool integration tests (safety-gated)
    "${CMAKE_SOURCE_DIR}/dos/legacy_lib/src/dos_tools_test.S"
)

target_link_libraries(_legacy_test_suite-oasis32-boot PRIVATE
    _legacy_oasis32_test_harness
    _legacy_oasis32_test_sink_bios
    _legacy_oasis32_strings
    _legacy_oasis32_draw
    _legacy_oasis32_rand
    _legacy_oasis32_path
    _legacy_oasis32_font
    _legacy_oasis32_pack
    _legacy_oasis32_oafs_log
    _legacy_oasis32_glob
    _legacy_oasis32_dos_tools
    _legacy_oasis32_textbuf
)

# -----------------------------------------------------------------------------
# Midway Test Suite (`test_suite-oasis32-boot`) & Host Runner (`host_tests`)
# -----------------------------------------------------------------------------
oasis32_add_midway_boot(test_suite
    mw_test_suite.mw
    INCLUDE_DIRS
        "${CMAKE_SOURCE_DIR}/bios/private"
        "${CMAKE_SOURCE_DIR}/dos/private"
        "${CMAKE_SOURCE_DIR}/dos/tools"
        "${CMAKE_SOURCE_DIR}/dos/tools/er"
        "${CMAKE_SOURCE_DIR}/dos/tools/ed"
        "${CMAKE_SOURCE_DIR}/apps/golfpaint"
)

if (OASIS32_HAS_MIDWAY)
    add_custom_target(host_tests
        COMMAND ${Python3_EXECUTABLE} "${CMAKE_SOURCE_DIR}/tools/run_mw_tests.py"
            --midway-dir "${MIDWAY_DIR}"
        COMMENT "Running Oasis32 Midway Tier-1 unit tests on host (rv32_sim: size + basic)"
        USES_TERMINAL
        VERBATIM
    )
endif()
