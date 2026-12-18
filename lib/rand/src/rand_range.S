/*
 * ============================================================================
 * Oasis32 PRNG Library — Unbiased Bounded Range (`rand_range.S`)
 * ============================================================================
 * Returns a uniformly distributed signed int32 in half-open [lo, hi) using
 * unsigned rejection sampling (zero modulo bias). Zero `.data`/`.bss`.
 * ============================================================================
 */

#include "rand.h"

/* ============================================================================
 * Public: rand_range(a0 = state, a1 = lo, a2 = hi) -> a0 = int32 in [lo, hi)
 *   If hi <= lo (signed), returns lo immediately without advancing state.
 * ============================================================================ */
.section .text.rand_range, "ax", @progbits
.global rand_range
.type   rand_range, @function
rand_range:
    bgt     a2, a1, .Lrr_valid
    mv      a0, a1
    ret

.Lrr_valid:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                      /* state */
    mv      s1, a1                      /* lo */
    sub     s2, a2, a1                  /* span = (uint32_t)hi - (uint32_t)lo (>= 1) */
    neg     t0, s2
    remu    s3, t0, s2                  /* threshold = (2^32 - span) % span */

.Lrr_retry:
    mv      a0, s0
    call    rand_next_u32
    bltu    a0, s3, .Lrr_retry

    remu    a0, a0, s2
    add     a0, s1, a0                  /* lo + (r % span) */

    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size rand_range, . - rand_range
