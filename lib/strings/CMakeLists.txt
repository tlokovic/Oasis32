# =============================================================================
# Oasis32 String & Command-Line Tokenization Library (`_legacy_oasis32_strings`)
# =============================================================================
# Reusable bare-metal RISC-V static library implementing common string helpers,
# ASCII case conversion, decimal formatting, and quoted/escaped command-line
# tokenization. Zero global state and zero disk dependencies.
# =============================================================================

add_library(_legacy_oasis32_strings STATIC
    src/strings.S
)

target_include_directories(_legacy_oasis32_strings
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(_legacy_oasis32_strings PUBLIC oasis32_abi)

target_compile_options(_legacy_oasis32_strings PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
