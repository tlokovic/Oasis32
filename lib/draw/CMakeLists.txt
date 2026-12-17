# Oasis32 2D Framebuffer Drawing Library (`oasis32_draw`)
add_library(oasis32_draw STATIC
    src/draw_pixel.S
    src/draw_hline.S
    src/draw_rectfill.S
    src/draw_trifill.S
    src/draw_isqrt.S
    src/draw_line.S
)

target_include_directories(oasis32_draw PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/include"
)

target_compile_options(oasis32_draw PRIVATE ${OASIS32_ASM_FLAGS})
