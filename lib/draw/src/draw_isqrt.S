/*
 * ============================================================================
 * Oasis32 2D Drawing Library — Unsigned 32-Bit Integer Square Root (`draw_isqrt.S`)
 * ============================================================================
 * Pure leaf function (zero stack, zero `.data`/`.bss`).
 * ============================================================================
 */

/* ============================================================================
 * Public: draw_isqrt(a0 = n) -> a0 = floor(sqrt((uint32_t)n))
 *   Restoring bit-by-bit algorithm over all 16 pairs of bits (exact for all
 *   uint32_t in [0, 0xFFFFFFFF], returning 0..65535).
 * ============================================================================ */
.section .text.draw_isqrt, "ax", @progbits
.global draw_isqrt
.type   draw_isqrt, @function
draw_isqrt:
    mv      t0, a0                      /* n (remainder) */
    li      a0, 0                       /* res */
    li      t1, 0x40000000              /* bit = 1 << 30 */

.Ldis_loop:
    add     t2, a0, t1                  /* t = res + bit */
    srli    a0, a0, 1                   /* res >>= 1 */
    bltu    t0, t2, .Ldis_skip
    sub     t0, t0, t2                  /* n -= t */
    add     a0, a0, t1                  /* res += bit */
.Ldis_skip:
    srli    t1, t1, 2                   /* bit >>= 2 */
    bnez    t1, .Ldis_loop
    ret
.size draw_isqrt, . - draw_isqrt
