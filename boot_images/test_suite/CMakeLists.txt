# =============================================================================
# Oasis32 Unified Three-Tier Test Suite (`boot_images/test_suite`)
# =============================================================================
# Builds `test_suite.obt` (Tier 1/2/3 hardware boot image), `unit_tests.oex`
# (Tier 1 DOS executable for host `rv32_sim.py` and on-device DOS runs), and
# the `host_tests` convenience target.
# =============================================================================

oasis32_add_midway_boot(test_suite
    test_suite.mw
)
oasis32_add_midway_executable(unit_tests
    unit_tests.mw
)

add_custom_target(host_tests
    COMMAND ${Python3_EXECUTABLE} "${CMAKE_SOURCE_DIR}/tools/run_mw_tests.py"
        --midway-dir "${MIDWAY_DIR}"
    COMMENT "Running Oasis32 Midway Tier-1 unit tests on host (rv32_sim: size + basic)"
    USES_TERMINAL
    VERBATIM
)
