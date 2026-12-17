/*
 * ============================================================================
 * Oasis32 2D Drawing Library — Filled Rectangle (`draw_rectfill.S`)
 * ============================================================================
 * Fills [x, x+w) x [y, y+h) with screen-aligned 8x8 glyph pattern via
 * `draw_hline`. Zero `.data`/`.bss`.
 * ============================================================================
 */

#include "draw.h"

/* ============================================================================
 * Public: draw_rectfill(a0 = ctx, a1 = x, a2 = y, a3 = w, a4 = h, a5 = glyph)
 * ============================================================================ */
.section .text.draw_rectfill, "ax", @progbits
.global draw_rectfill
.type   draw_rectfill, @function
draw_rectfill:
    blez    a3, .Ldrf_ret               /* w <= 0 */
    blez    a4, .Ldrf_ret               /* h <= 0 */

    /* Compute half-open bounds [x0, x1) x [y0, y1) and pre-clip */
    add     a3, a1, a3                  /* x1 = x + w */
    add     a4, a2, a4                  /* y1 = y + h */

    bgez    a1, .Ldrf_x0_ok
    li      a1, 0
.Ldrf_x0_ok:
    li      t0, DRAW_WIDTH
    ble     a3, t0, .Ldrf_x1_ok
    mv      a3, t0
.Ldrf_x1_ok:
    bge     a1, a3, .Ldrf_ret

    bgez    a2, .Ldrf_y0_ok
    li      a2, 0
.Ldrf_y0_ok:
    li      t0, DRAW_HEIGHT
    ble     a4, t0, .Ldrf_y1_ok
    mv      a4, t0
.Ldrf_y1_ok:
    bge     a2, a4, .Ldrf_ret

    /* Save callee-saved state across draw_hline calls */
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)

    mv      s0, a0                      /* ctx */
    mv      s1, a1                      /* x0 */
    mv      s2, a3                      /* x1 */
    mv      s3, a2                      /* y_cur */
    mv      s4, a4                      /* y1 */
    mv      s5, a5                      /* glyph */

.Ldrf_loop:
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    mv      a4, s5
    call    draw_hline

    addi    s3, s3, 1
    blt     s3, s4, .Ldrf_loop

    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
.Ldrf_ret:
    ret
.size draw_rectfill, . - draw_rectfill
