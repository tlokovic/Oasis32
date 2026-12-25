# =============================================================================
# Oasis32 Shared Test Harness Library (`_legacy_oasis32_test_harness`)
# =============================================================================
# Reusable bare-metal RISC-V test harness for unit and hardware integration
# tests. Output, status LEDs, and failure termination are decoupled via a
# compile/link-time sink library (`_legacy_oasis32_test_sink_bios`, or a future
# `oasis32_test_sink_dos`).
# =============================================================================

add_library(_legacy_oasis32_test_harness STATIC
    src/test_harness.S
    src/test_abi_call.S
    src/test_canary.S
)

target_include_directories(_legacy_oasis32_test_harness
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_link_libraries(_legacy_oasis32_test_harness PUBLIC oasis32_abi)

target_compile_options(_legacy_oasis32_test_harness PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)

# -----------------------------------------------------------------------------
# BIOS Sink (`_legacy_oasis32_test_sink_bios`)
#   Dual 80x60 text + serial output, hardware status LEDs, halt on fail.
# -----------------------------------------------------------------------------
add_library(_legacy_oasis32_test_sink_bios STATIC
    src/test_sink_bios.S
)

target_include_directories(_legacy_oasis32_test_sink_bios
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_link_libraries(_legacy_oasis32_test_sink_bios PUBLIC oasis32_abi)

target_compile_options(_legacy_oasis32_test_sink_bios PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
