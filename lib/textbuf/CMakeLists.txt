# =============================================================================
# Oasis32 Undo-Managed Text Edit Buffer Library (`_legacy_oasis32_textbuf`)
# =============================================================================
# Layer 1 (`gapbuf.S`): pure in-RAM logical-byte-offset backing store.
# Layer 2a (`opring.S`): symmetric-bookend split-ring opcode deque.
# Layer 2b (`textbuf.S`): undo-managed public `tbuf_*` API glue.
# Zero global state, zero malloc, zero BIOS/OS dependencies.
# =============================================================================

add_library(_legacy_oasis32_textbuf STATIC
    src/gapbuf.S
    src/opring.S
    src/textbuf.S
)

target_include_directories(_legacy_oasis32_textbuf
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(_legacy_oasis32_textbuf PUBLIC oasis32_abi)

target_compile_options(_legacy_oasis32_textbuf PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
