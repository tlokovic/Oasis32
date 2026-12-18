/*
 * ============================================================================
 * Oasis32 PRNG Library — SplitMix32 Seeder (`rand_seed.S`)
 * ============================================================================
 * Pure leaf function (zero stack, zero `.data`/`.bss`).
 * Initializes 16-byte `rand_state` (`uint32_t s[4]`) via four bijective
 * SplitMix32 (Weyl + MurmurHash3 fmix32) steps.
 * ============================================================================
 */

#include "rand.h"

/* ============================================================================
 * Public: rand_seed(a0 = state, a1 = seed32)
 * ============================================================================ */
.section .text.rand_seed, "ax", @progbits
.global rand_seed
.type   rand_seed, @function
rand_seed:
    li      t0, 0x9E3779B9              /* golden-ratio Weyl increment */
    li      t1, 0x85EBCA6B              /* MurmurHash3 fmix32 mul 1 */
    li      t2, 0xC2B2AE35              /* MurmurHash3 fmix32 mul 2 */
    addi    t3, a0, RAND_STATE_SIZE

.Lrs_loop:
    add     a1, a1, t0                  /* seed += 0x9E3779B9 */
    srli    t4, a1, 16
    xor     t4, a1, t4
    mul     t4, t4, t1                  /* z = (seed ^ (seed >> 16)) * 0x85EBCA6B */
    srli    t5, t4, 13
    xor     t4, t4, t5
    mul     t4, t4, t2                  /* z = (z ^ (z >> 13)) * 0xC2B2AE35 */
    srli    t5, t4, 16
    xor     t4, t4, t5                  /* out = z ^ (z >> 16) */
    sw      t4, 0(a0)
    addi    a0, a0, 4
    bltu    a0, t3, .Lrs_loop
    ret
.size rand_seed, . - rand_seed
