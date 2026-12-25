# =============================================================================
# Oasis32 Serial Transfer Protocol Library (`_legacy_oasis32_oaxf`)
# =============================================================================
# Reusable bare-metal RISC-V static library implementing the OAXF v1 client API
# (docs/SerialTransfer.md §8) on top of the Oasis32 BIOS serial/timer ABI.
# =============================================================================

add_library(_legacy_oasis32_oaxf STATIC
    src/oaxf_internal.S
    src/oaxf_recv.S
    src/oaxf_send.S
)

target_include_directories(_legacy_oasis32_oaxf
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(_legacy_oasis32_oaxf PUBLIC oasis32_abi)

target_compile_options(_legacy_oasis32_oaxf PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
