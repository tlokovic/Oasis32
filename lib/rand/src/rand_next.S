/*
 * ============================================================================
 * Oasis32 PRNG Library — xoshiro128++ Core (`rand_next.S`)
 * ============================================================================
 * Pure leaf function (zero stack, zero `.data`/`.bss`).
 * Canonical Blackman & Vigna xoshiro128++ (period 2^128 - 1).
 * ============================================================================
 */

#include "rand.h"

/* ============================================================================
 * Public: rand_next_u32(a0 = state) -> a0 = next uint32_t
 * ============================================================================ */
.section .text.rand_next_u32, "ax", @progbits
.global rand_next_u32
.type   rand_next_u32, @function
rand_next_u32:
    lw      t0, RAND_STATE_OFF_S0(a0)
    lw      t1, RAND_STATE_OFF_S1(a0)
    lw      t2, RAND_STATE_OFF_S2(a0)
    lw      t3, RAND_STATE_OFF_S3(a0)

    /* result = rotl(s[0] + s[3], 7) + s[0] */
    add     t4, t0, t3
    slli    t5, t4, 7
    srli    t6, t4, 25
    or      t4, t5, t6
    add     t4, t4, t0

    /* Advance state */
    slli    t5, t1, 9                   /* t = s[1] << 9 */
    xor     t2, t2, t0                  /* s[2] ^= s[0] */
    xor     t3, t3, t1                  /* s[3] ^= s[1] */
    xor     t1, t1, t2                  /* s[1] ^= s[2] */
    xor     t0, t0, t3                  /* s[0] ^= s[3] */
    xor     t2, t2, t5                  /* s[2] ^= t */

    /* s[3] = rotl(s[3], 11) */
    slli    t5, t3, 11
    srli    t6, t3, 21
    or      t3, t5, t6

    sw      t0, RAND_STATE_OFF_S0(a0)
    sw      t1, RAND_STATE_OFF_S1(a0)
    sw      t2, RAND_STATE_OFF_S2(a0)
    sw      t3, RAND_STATE_OFF_S3(a0)

    mv      a0, t4
    ret
.size rand_next_u32, . - rand_next_u32
