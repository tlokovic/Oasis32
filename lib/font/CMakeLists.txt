# =============================================================================
# Oasis32 Custom Font Format Library (`oasis32_font`)
# =============================================================================
# Reusable bare-metal RISC-V static library for `.font` v1 header writing and
# buffer validation. Zero global state and zero disk dependencies.
# =============================================================================

add_library(oasis32_font STATIC
    src/font_format.S
)

target_include_directories(oasis32_font
    PUBLIC  "${CMAKE_CURRENT_SOURCE_DIR}/include"
    PRIVATE "${CMAKE_CURRENT_SOURCE_DIR}/src"
)

target_link_libraries(oasis32_font PUBLIC oasis32_abi)

target_compile_options(oasis32_font PRIVATE
    -march=rv32imac_zifencei
    -mabi=ilp32
    -g
)
