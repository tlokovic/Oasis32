/*
 * ============================================================================
 * Oasis32 2D Drawing Library — Pixel Primitives (`draw_pixel.S`)
 * ============================================================================
 * Pure leaf functions (zero stack, zero `.data`/`.bss`), per-function
 * `.text.<fn>` sections for `--gc-sections`.
 * ============================================================================
 */

#include "draw.h"

/* ============================================================================
 * Public: draw_pixel(a0 = ctx, a1 = x, a2 = y, a3 = on)
 *   Sets pixel (x, y) to 1 if `on != 0`, else 0. Clips silently outside
 *   [0..639] x [0..479]. Pure leaf.
 * ============================================================================ */
.section .text.draw_pixel, "ax", @progbits
.global draw_pixel
.type   draw_pixel, @function
draw_pixel:
    li      t0, DRAW_WIDTH
    bgeu    a1, t0, .Ldp_ret            /* x < 0 or x >= 640 */
    li      t0, DRAW_HEIGHT
    bgeu    a2, t0, .Ldp_ret            /* y < 0 or y >= 480 */

    lw      t0, DRAW_CTX_OFF_FB(a0)
    li      t1, DRAW_STRIDE_BYTES
    mul     t1, a2, t1                  /* y * 80 */
    srli    t2, a1, 3                   /* x >> 3 */
    add     t1, t1, t2
    add     t0, t0, t1                  /* byte_addr = fb + y*80 + (x>>3) */

    andi    t1, a1, 7                   /* bit_idx = x & 7 */
    li      t2, 1
    sll     t2, t2, t1                  /* bit_mask = 1 << (x & 7) */

    lbu     t3, 0(t0)
    beqz    a3, .Ldp_clear
    or      t3, t3, t2
    sb      t3, 0(t0)
    ret

.Ldp_clear:
    not     t2, t2
    and     t3, t3, t2
    sb      t3, 0(t0)
.Ldp_ret:
    ret
.size draw_pixel, . - draw_pixel

/* ============================================================================
 * Public: draw_get_pixel(a0 = ctx, a1 = x, a2 = y) -> a0 = 0 or 1
 *   Returns pixel value at (x, y), or 0 if out of bounds. Pure leaf.
 * ============================================================================ */
.section .text.draw_get_pixel, "ax", @progbits
.global draw_get_pixel
.type   draw_get_pixel, @function
draw_get_pixel:
    li      t0, DRAW_WIDTH
    bgeu    a1, t0, .Ldgp_zero
    li      t0, DRAW_HEIGHT
    bgeu    a2, t0, .Ldgp_zero

    lw      t0, DRAW_CTX_OFF_FB(a0)
    li      t1, DRAW_STRIDE_BYTES
    mul     t1, a2, t1
    srli    t2, a1, 3
    add     t1, t1, t2
    add     t0, t0, t1

    lbu     t3, 0(t0)
    andi    t1, a1, 7
    srl     a0, t3, t1
    andi    a0, a0, 1
    ret

.Ldgp_zero:
    li      a0, 0
    ret
.size draw_get_pixel, . - draw_get_pixel
