/*
 * ============================================================================
 * Oasis32 Pseudorandom Number Generator Library (`oasis32_rand`)
 * ============================================================================
 * Pure #define header usable from both RISC-V `.S` assembly and `.ld.S` scripts.
 *
 * Pure RV32IMAC user-space static library implementing canonical Blackman &
 * Vigna `xoshiro128++` seeded via bijective `SplitMix32`. Zero BIOS/DOS
 * dependencies and zero `.data`/`.bss`.
 *
 * Callers allocate a 4-byte-aligned 16-byte `rand_state` buffer (`uint32_t s[4]`,
 * little-endian):
 *   +0x00  s[0]
 *   +0x04  s[1]
 *   +0x08  s[2]
 *   +0x0C  s[3]
 *
 * Calling Convention (RISC-V ILP32):
 *   - rand_seed(a0 = state, a1 = seed32)
 *   - rand_next_u32(a0 = state) -> a0 = next uint32_t
 *   - rand_range(a0 = state, a1 = lo, a2 = hi) -> a0 = signed int32 in [lo, hi)
 *
 * Reference: docs/helpfiles/rand-api.txt
 * ============================================================================
 */

#ifndef OASIS32_LIB_RAND_H
#define OASIS32_LIB_RAND_H

/* ----------------------------------------------------------------------------
 * State Structure Layout (`rand_state`, 16 bytes, 4-byte aligned)
 * ---------------------------------------------------------------------------- */
#define RAND_STATE_OFF_S0           0
#define RAND_STATE_OFF_S1           4
#define RAND_STATE_OFF_S2           8
#define RAND_STATE_OFF_S3           12
#define RAND_STATE_SIZE             16

#endif /* OASIS32_LIB_RAND_H */
