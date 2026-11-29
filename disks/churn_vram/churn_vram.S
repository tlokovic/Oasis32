/*
 * ============================================================================
 * Oasis32 Stage-2 Disk — Video RAM Fuzz / Stress Test (churn_vram)
 * ============================================================================
 * Standalone bootable .oa32 payload that continuously floods every byte of
 * Public Video RAM (VIDEO_RAM_BASE..VIDEO_RAM_END: FRAMEBUF, FONT_RAM,
 * TEXT_BUF, TEXT_ATTR, VIDEO_CTRL, SPRITE_OAM, and SPRITE_PAT) with
 * pseudorandom 32-bit words from Marsaglia's xorshift32 PRNG, empirically
 * stress-testing Core 1 Video Coprocessor resilience to arbitrary/malformed
 * VRAM contents.
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"

.section .text.entry, "ax"
.global _start

_start:
    /* Seed xorshift32 non-zero from the 1 MHz monotonic timer */
    li      a7, BIOS_TIME_US
    ecall
    ori     s0, a0, 1                       /* s0 = non-zero xorshift32 state */

    li      s1, VIDEO_RAM_BASE
    li      s2, VIDEO_RAM_BASE + VIDEO_RAM_SIZE

.Lpass:
    mv      t0, s1
.Lfill_word:
    /* Marsaglia xorshift32: x ^= x << 13; x ^= x >> 17 (unsigned); x ^= x << 5 */
    slli    t1, s0, 13
    xor     s0, s0, t1
    srli    t1, s0, 17
    xor     s0, s0, t1
    slli    t1, s0, 5
    xor     s0, s0, t1

    sw      s0, 0(t0)
    addi    t0, t0, 4
    bltu    t0, s2, .Lfill_word
    j       .Lpass
