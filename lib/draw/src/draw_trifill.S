/*
 * ============================================================================
 * Oasis32 2D Drawing Library — Filled Triangle (`draw_trifill.S`)
 * ============================================================================
 * Exact integer top-left fill rule:
 *   - Scanlines y in [y_min, y_max) (top edge included, bottom excluded).
 *   - For each non-horizontal edge (xa, ya) -> (xb, yb) with ya < yb:
 *       x(y) = xa + ceil((xb - xa) * (y - ya) / (yb - ya))
 *   - Draws half-open span [min(xA, xB), max(xA, xB)) via `draw_hline`.
 *
 * Adjacent triangles sharing an edge with identical opposing vertices produce
 * zero gaps and zero overlapping pixels on every scanline.
 * ============================================================================
 */

#include "draw.h"

/* ============================================================================
 * Public: draw_trifill(a0=ctx, a1=x1, a2=y1, a3=x2, a4=y2,
 *                      a5=x3, a6=y3, a7=glyph)
 * ============================================================================ */
.section .text.draw_trifill, "ax", @progbits
.global draw_trifill
.type   draw_trifill, @function
draw_trifill:
    /* Sort 3 vertices by y ascending: (a1,a2) <= (a3,a4) <= (a5,a6) */
    ble     a2, a4, .Ldtf_s1_ok
    mv      t0, a1; mv a1, a3; mv a3, t0
    mv      t0, a2; mv a2, a4; mv a4, t0
.Ldtf_s1_ok:
    ble     a4, a6, .Ldtf_s2_ok
    mv      t0, a3; mv a3, a5; mv a5, t0
    mv      t0, a4; mv a4, a6; mv a6, t0
.Ldtf_s2_ok:
    ble     a2, a4, .Ldtf_s3_ok
    mv      t0, a1; mv a1, a3; mv a3, t0
    mv      t0, a2; mv a2, a4; mv a4, t0
.Ldtf_s3_ok:

    /* Early reject: zero height or completely outside [0, 480) */
    beq     a2, a6, .Ldtf_ret
    li      t0, DRAW_HEIGHT
    bge     a2, t0, .Ldtf_ret
    blez    a6, .Ldtf_ret

    /* Save callee-saved registers (13 regs = 52 B -> 64 B frame) */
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
    mv      s1, a1                      /* x0 */
    mv      s2, a2                      /* y0 */
    mv      s3, a3                      /* x1 */
    mv      s4, a4                      /* y1 */
    mv      s5, a5                      /* x2 */
    mv      s6, a6                      /* y2 */
    mv      s7, a7                      /* glyph */
    sub     s10, s5, s1                 /* dx_long = x2 - x0 */
    sub     s11, s6, s2                 /* dy_long = y2 - y0 (> 0) */

    /* ------------------------------------------------------------------------
     * Upper half: y in [max(y0, 0), min(y1, 480))
     *   Active edges: long (V0->V2) and upper short (V0->V1)
     * ------------------------------------------------------------------------ */
    mv      s8, s2                      /* y_cur = max(y0, 0) */
    bgez    s8, .Ldtf_u0_ok
    li      s8, 0
.Ldtf_u0_ok:
    mv      s9, s4                      /* y_end = min(y1, 480) */
    li      t0, DRAW_HEIGHT
    ble     s9, t0, .Ldtf_u1_ok
    mv      s9, t0
.Ldtf_u1_ok:
    bge     s8, s9, .Ldtf_lower

.Ldtf_upper_loop:
    /* xA = x0 + ceil(dx_long * (y - y0) / dy_long) */
    sub     t0, s8, s2
    mul     t0, s10, t0
    blez    t0, .Ldtf_ua_div
    add     t0, t0, s11
    addi    t0, t0, -1
.Ldtf_ua_div:
    div     t0, t0, s11
    add     a1, s1, t0

    /* xB = x0 + ceil((x1 - x0) * (y - y0) / (y1 - y0)) */
    sub     t1, s3, s1                  /* dx_s */
    sub     t2, s4, s2                  /* dy_s (> 0) */
    sub     t0, s8, s2
    mul     t0, t1, t0
    blez    t0, .Ldtf_ub_div
    add     t0, t0, t2
    addi    t0, t0, -1
.Ldtf_ub_div:
    div     t0, t0, t2
    add     a2, s1, t0

    /* Order [min(xA, xB), max(xA, xB)) */
    ble     a1, a2, .Ldtf_u_ord
    mv      t0, a1; mv a1, a2; mv a2, t0
.Ldtf_u_ord:
    mv      a0, s0
    mv      a3, s8
    mv      a4, s7
    call    draw_hline

    addi    s8, s8, 1
    blt     s8, s9, .Ldtf_upper_loop

    /* ------------------------------------------------------------------------
     * Lower half: y in [max(y1, 0), min(y2, 480))
     *   Active edges: long (V0->V2) and lower short (V1->V2)
     * ------------------------------------------------------------------------ */
.Ldtf_lower:
    mv      s8, s4                      /* y_cur = max(y1, 0) */
    bgez    s8, .Ldtf_l0_ok
    li      s8, 0
.Ldtf_l0_ok:
    mv      s9, s6                      /* y_end = min(y2, 480) */
    li      t0, DRAW_HEIGHT
    ble     s9, t0, .Ldtf_l1_ok
    mv      s9, t0
.Ldtf_l1_ok:
    bge     s8, s9, .Ldtf_done

.Ldtf_lower_loop:
    /* xA = x0 + ceil(dx_long * (y - y0) / dy_long) */
    sub     t0, s8, s2
    mul     t0, s10, t0
    blez    t0, .Ldtf_la_div
    add     t0, t0, s11
    addi    t0, t0, -1
.Ldtf_la_div:
    div     t0, t0, s11
    add     a1, s1, t0

    /* xB = x1 + ceil((x2 - x1) * (y - y1) / (y2 - y1)) */
    sub     t1, s5, s3                  /* dx_s */
    sub     t2, s6, s4                  /* dy_s (> 0) */
    sub     t0, s8, s4
    mul     t0, t1, t0
    blez    t0, .Ldtf_lb_div
    add     t0, t0, t2
    addi    t0, t0, -1
.Ldtf_lb_div:
    div     t0, t0, t2
    add     a2, s3, t0

    /* Order [min(xA, xB), max(xA, xB)) */
    ble     a1, a2, .Ldtf_l_ord
    mv      t0, a1; mv a1, a2; mv a2, t0
.Ldtf_l_ord:
    mv      a0, s0
    mv      a3, s8
    mv      a4, s7
    call    draw_hline

    addi    s8, s8, 1
    blt     s8, s9, .Ldtf_lower_loop

.Ldtf_done:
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
.Ldtf_ret:
    ret
.size draw_trifill, . - draw_trifill
