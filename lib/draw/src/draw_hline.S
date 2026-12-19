/*
 * ============================================================================
 * Oasis32 2D Drawing Library — Horizontal Span Filler (`draw_hline.S`)
 * ============================================================================
 * Pure leaf function (zero stack, zero `.data`/`.bss`).
 * Fills half-open [x0, x1) on scanline `y` with screen-aligned 8x8 glyph
 * pattern, blasting 32-bit aligned interior words (`pat * 0x01010101`).
 * Requires 4-byte-aligned `fb_base`.
 * ============================================================================
 */

#include "draw.h"

/* ============================================================================
 * Public: draw_hline(a0 = ctx, a1 = x0, a2 = x1, a3 = y, a4 = glyph)
 * ============================================================================ */
.section .text.draw_hline, "ax", @progbits
.global draw_hline
.type   draw_hline, @function
draw_hline:
    /* Clip y to [0, 480) */
    li      t0, DRAW_HEIGHT
    bgeu    a3, t0, .Ldh_ret

    /* Clamp x0 = max(x0, 0), x1 = min(x1, 640) */
    bgez    a1, .Ldh_x0_ok
    li      a1, 0
.Ldh_x0_ok:
    li      t0, DRAW_WIDTH
    ble     a2, t0, .Ldh_x1_ok
    mv      a2, t0
.Ldh_x1_ok:
    bge     a1, a2, .Ldh_ret            /* empty or reversed span */

    /* Look up 8-bit scanline pattern: font[(glyph & 0xFF) * 8 + (y & 7)] */
    lw      t0, DRAW_CTX_OFF_FONT(a0)
    andi    t1, a4, 0xFF
    slli    t1, t1, 3
    andi    t2, a3, 7
    add     t1, t1, t2
    add     t0, t0, t1
    lbu     t1, 0(t0)                   /* pat8 */
    li      t2, 0x01010101
    mul     t1, t1, t2                  /* t1 = pat32 */

    /* Compute row_base = fb_base + y * 80 (4-byte aligned) */
    lw      t0, DRAW_CTX_OFF_FB(a0)
    li      t2, DRAW_STRIDE_BYTES
    mul     t2, a3, t2
    add     t0, t0, t2                  /* t0 = row_base */

    /* First and last word indices: w0 = x0 >> 5, w1 = (x1 - 1) >> 5 */
    srli    t2, a1, 5                   /* w0 */
    addi    t3, a2, -1
    srli    t3, t3, 5                   /* w1 */

    /* first_mask = 0xFFFFFFFF << (x0 & 31) */
    li      t6, -1
    sll     t4, t6, a1                  /* t4 = first_mask */

    /* last_mask = 0xFFFFFFFF >> ((-x1) & 31) */
    neg     t5, a2
    srl     t5, t6, t5                  /* t5 = last_mask */

    /* Word addresses: addr = row_base + (w0 << 2), end = row_base + (w1 << 2) */
    slli    t2, t2, 2
    add     t2, t0, t2                  /* t2 = first word addr */
    slli    t3, t3, 2
    add     t3, t0, t3                  /* t3 = last word addr */

    /* Dispatch once per scanline on ctx->blend (unknown falls back to OPAQUE) */
    lw      t0, DRAW_CTX_OFF_BLEND(a0)
    li      t6, DRAW_BLEND_OR
    beq     t0, t6, .Ldh_or
    li      t6, DRAW_BLEND_XOR
    beq     t0, t6, .Ldh_xor

    /* ------------------------------------------------------------------------
     * DRAW_BLEND_OPAQUE: dst = (dst & ~mask) | (pat32 & mask)
     * ------------------------------------------------------------------------ */
    beq     t2, t3, .Ldh_single_word

    /* Multi-word span: masked first word */
    lw      t6, 0(t2)
    xor     t0, t6, t1
    and     t0, t0, t4
    xor     t6, t6, t0
    sw      t6, 0(t2)

    /* Interior full 32-bit words */
    addi    t2, t2, 4
    bgeu    t2, t3, .Ldh_last_word
.Ldh_interior:
    sw      t1, 0(t2)
    addi    t2, t2, 4
    bltu    t2, t3, .Ldh_interior

.Ldh_last_word:
    /* Masked last word */
    lw      t6, 0(t3)
    xor     t0, t6, t1
    and     t0, t0, t5
    xor     t6, t6, t0
    sw      t6, 0(t3)
    ret

.Ldh_single_word:
    /* Single-word span: mask = first_mask & last_mask */
    and     t4, t4, t5
    lw      t6, 0(t2)
    xor     t0, t6, t1
    and     t0, t0, t4
    xor     t6, t6, t0
    sw      t6, 0(t2)
    ret

    /* ------------------------------------------------------------------------
     * DRAW_BLEND_OR: dst |= (pat32 & mask)
     * ------------------------------------------------------------------------ */
.Ldh_or:
    beqz    t1, .Ldh_ret
    beq     t2, t3, .Ldh_or_single

    and     t0, t1, t4
    lw      t6, 0(t2)
    or      t6, t6, t0
    sw      t6, 0(t2)

    addi    t2, t2, 4
    bgeu    t2, t3, .Ldh_or_last
.Ldh_or_interior:
    lw      t6, 0(t2)
    or      t6, t6, t1
    sw      t6, 0(t2)
    addi    t2, t2, 4
    bltu    t2, t3, .Ldh_or_interior

.Ldh_or_last:
    and     t0, t1, t5
    lw      t6, 0(t3)
    or      t6, t6, t0
    sw      t6, 0(t3)
    ret

.Ldh_or_single:
    and     t4, t4, t5
    and     t0, t1, t4
    lw      t6, 0(t2)
    or      t6, t6, t0
    sw      t6, 0(t2)
    ret

    /* ------------------------------------------------------------------------
     * DRAW_BLEND_XOR: dst ^= (pat32 & mask)
     * ------------------------------------------------------------------------ */
.Ldh_xor:
    beqz    t1, .Ldh_ret
    beq     t2, t3, .Ldh_xor_single

    and     t0, t1, t4
    lw      t6, 0(t2)
    xor     t6, t6, t0
    sw      t6, 0(t2)

    addi    t2, t2, 4
    bgeu    t2, t3, .Ldh_xor_last
.Ldh_xor_interior:
    lw      t6, 0(t2)
    xor     t6, t6, t1
    sw      t6, 0(t2)
    addi    t2, t2, 4
    bltu    t2, t3, .Ldh_xor_interior

.Ldh_xor_last:
    and     t0, t1, t5
    lw      t6, 0(t3)
    xor     t6, t6, t0
    sw      t6, 0(t3)
    ret

.Ldh_xor_single:
    and     t4, t4, t5
    and     t0, t1, t4
    lw      t6, 0(t2)
    xor     t6, t6, t0
    sw      t6, 0(t2)

.Ldh_ret:
    ret
.size draw_hline, . - draw_hline
