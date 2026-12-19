/*
 * ============================================================================
 * Oasis32 2D Drawing Library — Line Drawing (`draw_line.S`)
 * ============================================================================
 * Draws a line segment from (x1, y1) to (x2, y2) with screen-aligned 8x8
 * glyph pattern:
 *   - width <= 0: no-op
 *   - width == 1: inclusive integer Bresenham line with per-pixel glyph pattern
 *   - width > 1:  butt-capped perpendicular quad via `draw_isqrt` + 2x
 *                 `draw_trifill`; zero-length (x1==x2 && y1==y2) falls back to
 *                 a centered `width x width` `draw_rectfill`.
 * ============================================================================
 */

#include "draw.h"

/* ============================================================================
 * Public: draw_line(a0=ctx, a1=x1, a2=y1, a3=x2, a4=y2, a5=width, a6=glyph)
 * ============================================================================ */
.section .text.draw_line, "ax", @progbits
.global draw_line
.type   draw_line, @function
draw_line:
    blez    a5, .Ldl_ret                /* width <= 0 */
    li      t0, 1
    beq     a5, t0, .Ldl_thin

    /* ------------------------------------------------------------------------
     * Wide line (width > 1)
     * ------------------------------------------------------------------------ */
    sub     t0, a3, a1                  /* dx = x2 - x1 */
    sub     t1, a4, a2                  /* dy = y2 - y1 */
    or      t2, t0, t1
    bnez    t2, .Ldl_wide_quad

    /* Zero-length wide line: centered width x width rectfill */
    srai    t2, a5, 1
    sub     a1, a1, t2                  /* x = x1 - (width >> 1) */
    sub     a2, a2, t2                  /* y = y1 - (width >> 1) */
    mv      a3, a5                      /* w = width */
    mv      a4, a5                      /* h = width */
    mv      a5, a6                      /* glyph */
    tail    draw_rectfill

.Ldl_wide_quad:
    addi    sp, sp, -64
    sw      ra, 60(sp)
    sw      s0, 56(sp)
    sw      s1, 52(sp)
    sw      s2, 48(sp)
    sw      s3, 44(sp)
    sw      s4, 40(sp)
    sw      s5, 36(sp)
    sw      s6, 32(sp)
    sw      s7, 28(sp)
    sw      s8, 24(sp)
    sw      s9, 20(sp)
    sw      s10, 16(sp)
    sw      s11, 12(sp)

    mv      s0, a0                      /* ctx */
    mv      s1, a1                      /* x1 */
    mv      s2, a2                      /* y1 */
    mv      s3, a3                      /* x2 */
    mv      s4, a4                      /* y2 */
    mv      s5, a5                      /* width */
    mv      s6, a6                      /* glyph */
    mv      s7, t0                      /* dx */
    mv      s8, t1                      /* dy */

    /* len = draw_isqrt(dx*dx + dy*dy) (>= 1 since dx|dy != 0) */
    mul     t0, s7, s7
    mul     t1, s8, s8
    add     a0, t0, t1
    call    draw_isqrt                  /* a0 = len */
    srli    t2, a0, 1                   /* half_len = len >> 1 */

    /* px = round(-dy * width / len) */
    neg     t0, s8
    mul     t0, t0, s5
    bltz    t0, .Ldl_px_neg
    add     t0, t0, t2
    j       .Ldl_px_div
.Ldl_px_neg:
    sub     t0, t0, t2
.Ldl_px_div:
    div     t0, t0, a0                  /* t0 = px */

    /* py = round(dx * width / len) */
    mul     t1, s7, s5
    bltz    t1, .Ldl_py_neg
    add     t1, t1, t2
    j       .Ldl_py_div
.Ldl_py_neg:
    sub     t1, t1, t2
.Ldl_py_div:
    div     t1, t1, a0                  /* t1 = py */

    /* Split full perpendicular span: h0 = floor(p/2), h1 = p - h0 */
    srai    t2, t0, 1                   /* hx0 */
    sub     t3, t0, t2                  /* hx1 */
    srai    t4, t1, 1                   /* hy0 */
    sub     t5, t1, t4                  /* hy1 */

    /* Quad corners:
     *   P0 = (x1 - hx0, y1 - hy0) -> (s7, s8)
     *   P1 = (x1 + hx1, y1 + hy1) -> (a3, a4)
     *   P2 = (x2 + hx1, y2 + hy1) -> (s9, s10)
     *   P3 = (x2 - hx0, y2 - hy0) -> (s11, s5)
     */
    sub     s7, s1, t2                  /* P0.x */
    sub     s8, s2, t4                  /* P0.y */
    add     a3, s1, t3                  /* P1.x */
    add     a4, s2, t5                  /* P1.y */
    add     s9, s3, t3                  /* P2.x */
    add     s10, s4, t5                 /* P2.y */
    sub     s11, s3, t2                 /* P3.x */
    sub     s5, s4, t4                  /* P3.y */

    /* Triangle 1: (P0, P1, P2) */
    mv      a0, s0
    mv      a1, s7
    mv      a2, s8
    mv      a5, s9
    mv      a6, s10
    mv      a7, s6
    call    draw_trifill

    /* Triangle 2: (P0, P2, P3) — shares diagonal (P0, P2) exactly */
    mv      a0, s0
    mv      a1, s7
    mv      a2, s8
    mv      a3, s9
    mv      a4, s10
    mv      a5, s11
    mv      a6, s5
    mv      a7, s6
    call    draw_trifill

    lw      s11, 12(sp)
    lw      s10, 16(sp)
    lw      s9, 20(sp)
    lw      s8, 24(sp)
    lw      s7, 28(sp)
    lw      s6, 32(sp)
    lw      s5, 36(sp)
    lw      s4, 40(sp)
    lw      s3, 44(sp)
    lw      s2, 48(sp)
    lw      s1, 52(sp)
    lw      s0, 56(sp)
    lw      ra, 60(sp)
    addi    sp, sp, 64
    ret

    /* ------------------------------------------------------------------------
     * Thin line (width == 1): inclusive patterned integer Bresenham (leaf)
     * ------------------------------------------------------------------------ */
.Ldl_thin:
    addi    sp, sp, -32
    sw      s0, 28(sp)
    sw      s1, 24(sp)
    sw      s2, 20(sp)
    sw      s3, 16(sp)
    sw      s4, 12(sp)

    lw      s0, DRAW_CTX_OFF_FB(a0)     /* fb_base */
    lw      s1, DRAW_CTX_OFF_FONT(a0)   /* font_base */
    lw      s4, DRAW_CTX_OFF_BLEND(a0)  /* blend mode (0=OPAQUE, 1=OR, 2=XOR) */
    li      t0, DRAW_BLEND_XOR
    bleu    s4, t0, 1f
    li      s4, DRAW_BLEND_OPAQUE       /* unknown falls back to OPAQUE */
1:
    andi    t0, a6, 0xFF
    slli    t0, t0, 3
    add     s1, s1, t0                  /* font_glyph_base = font + (g&0xFF)*8 */

    /* dx = |x2 - x1|, sx = (x1 < x2) ? 1 : -1 */
    sub     a5, a3, a1
    li      s2, 1
    bgez    a5, .Ldl_dx_ok
    neg     a5, a5
    li      s2, -1
.Ldl_dx_ok:

    /* dy = -|y2 - y1|, sy = (y1 < y2) ? 1 : -1 */
    sub     a6, a4, a2
    li      s3, 1
    bgez    a6, .Ldl_dy_neg
    li      s3, -1
    j       .Ldl_dy_ok
.Ldl_dy_neg:
    neg     a6, a6
.Ldl_dy_ok:
    add     a7, a5, a6                  /* err = dx + dy */

.Ldl_thin_loop:
    /* Clip (x=a1, y=a2) to [0..639] x [0..479] */
    li      t0, DRAW_WIDTH
    bgeu    a1, t0, .Ldl_thin_step
    li      t0, DRAW_HEIGHT
    bgeu    a2, t0, .Ldl_thin_step

    /* Screen-aligned pattern bit at (x, y) */
    andi    t0, a2, 7
    add     t0, s1, t0
    lbu     t0, 0(t0)                   /* pat_byte */
    andi    t1, a1, 7
    li      t2, 1
    sll     t2, t2, t1                  /* bit_mask = 1 << (x & 7) */
    and     t0, t0, t2                  /* pat_bit */

    /* For OR/XOR, pat_bit == 0 is a no-op -> skip mul + load + store */
    beqz    s4, .Ldl_thin_addr
    beqz    t0, .Ldl_thin_step

.Ldl_thin_addr:
    li      t3, DRAW_STRIDE_BYTES
    mul     t3, a2, t3
    srli    t4, a1, 3
    add     t3, t3, t4
    add     t3, s0, t3
    lbu     t4, 0(t3)

    li      t5, DRAW_BLEND_OR
    beq     s4, t5, .Ldl_thin_or
    li      t5, DRAW_BLEND_XOR
    beq     s4, t5, .Ldl_thin_xor

    /* OPAQUE: (dst & ~bit_mask) | pat_bit */
    not     t5, t2
    and     t4, t4, t5
.Ldl_thin_or:
    or      t4, t4, t0
    j       .Ldl_thin_store
.Ldl_thin_xor:
    xor     t4, t4, t0
.Ldl_thin_store:
    sb      t4, 0(t3)

.Ldl_thin_step:
    bne     a1, a3, .Ldl_thin_cont
    beq     a2, a4, .Ldl_thin_done
.Ldl_thin_cont:
    slli    t0, a7, 1                   /* e2 = 2 * err */
    blt     t0, a6, .Ldl_thin_noy
    add     a7, a7, a6                  /* err += dy */
    add     a1, a1, s2                  /* x += sx */
.Ldl_thin_noy:
    bgt     t0, a5, .Ldl_thin_loop
    add     a7, a7, a5                  /* err += dx */
    add     a2, a2, s3                  /* y += sy */
    j       .Ldl_thin_loop

.Ldl_thin_done:
    lw      s4, 12(sp)
    lw      s3, 16(sp)
    lw      s2, 20(sp)
    lw      s1, 24(sp)
    lw      s0, 28(sp)
    addi    sp, sp, 32
.Ldl_ret:
    ret
.size draw_line, . - draw_line
