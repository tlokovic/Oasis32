/*
 * ============================================================================
 * Sprite-vs-Framebuffer Repulsion — Tier 1 RAM Unit Tests
 * ============================================================================
 * Pure RAM-only unit tests (zero SD I/O) linked into `disks/test_suite`.
 * Uses a canary-guarded 32x32 (128-byte, stride=4) synthetic framebuffer in
 * `.bss` and invokes `sprite_fb_repulsion` via `TEST_CALL` (enforcing ILP32
 * `sp` and `s0`-`s11` preservation).
 * ============================================================================
 */

#include "test_harness.h"

#define SFR_TEST_W              32
#define SFR_TEST_H              32
#define SFR_TEST_STRIDE         4
#define SFR_TEST_FB_SIZE        128

.section .text

/* ============================================================================
 * Helper: sfr_test_clear_fb()
 *   Zeroes `sfr_test_fb` (128 bytes).
 * ============================================================================ */
sfr_test_clear_fb:
    la      a0, sfr_test_fb
    li      a1, SFR_TEST_FB_SIZE
    tail    test_memzero

/* ============================================================================
 * Helper: sfr_test_set_pixel(a0 = x, a1 = y)
 *   Sets pixel (x, y) in `sfr_test_fb` (LSB-left, 32x32, stride=4).
 * ============================================================================ */
sfr_test_set_pixel:
    slli    t0, a1, 2                   /* y * 4 */
    srli    t1, a0, 3                   /* x >> 3 */
    add     t0, t0, t1
    la      t2, sfr_test_fb
    add     t2, t2, t0
    andi    t1, a0, 7
    li      t3, 1
    sll     t3, t3, t1
    lbu     t4, 0(t2)
    or      t4, t4, t3
    sb      t4, 0(t2)
    ret

/* ============================================================================
 * Public Test Entry: test_sprite_fb_repulsion_unit()
 * ============================================================================ */
.global test_sprite_fb_repulsion_unit
.type   test_sprite_fb_repulsion_unit, @function
test_sprite_fb_repulsion_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    /* Initialize buffer canaries */
    la      a0, sfr_test_fb
    li      a1, SFR_TEST_FB_SIZE
    call    test_canary_init

    /* ------------------------------------------------------------------------
     * 1. Empty buffer (in-bounds) & empty mask (even when OOB) -> (0, 0, 0)
     * ------------------------------------------------------------------------ */
    call    sfr_test_clear_fb

    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 8
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 0, str_fail_empty_cnt
    TEST_ASSERT_EQ_IMM a1, 0, str_fail_empty_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_empty_ry

    la      a0, mask_empty_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, -10
    li      a5, -10
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 0, str_fail_empty_mask_cnt
    TEST_ASSERT_EQ_IMM a1, 0, str_fail_empty_mask_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_empty_mask_ry

    /* ------------------------------------------------------------------------
     * 2. Single-pixel overlap at all 4 corners across all bit_off in 0..7
     *    sx = 8 + bit_off (8..15), sy = 8
     * ------------------------------------------------------------------------ */
    li      s0, 0                       /* bit_off = 0..7 */
.Lsfr_t_corner_loop:
    addi    s1, s0, 8                   /* sx = 8 + bit_off */

    /* Corner (0, 0) -> (1, +15, +15) */
    call    sfr_test_clear_fb
    mv      a0, s1
    li      a1, 8
    call    sfr_test_set_pixel
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    mv      a4, s1
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 1, str_fail_c00_cnt
    TEST_ASSERT_EQ_IMM a1, 15, str_fail_c00_rx
    TEST_ASSERT_EQ_IMM a2, 15, str_fail_c00_ry

    /* Corner (15, 0) -> (1, -15, +15) */
    call    sfr_test_clear_fb
    addi    a0, s1, 15
    li      a1, 8
    call    sfr_test_set_pixel
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    mv      a4, s1
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 1, str_fail_c10_cnt
    TEST_ASSERT_EQ_IMM a1, -15, str_fail_c10_rx
    TEST_ASSERT_EQ_IMM a2, 15, str_fail_c10_ry

    /* Corner (0, 15) -> (1, +15, -15) */
    call    sfr_test_clear_fb
    mv      a0, s1
    li      a1, 23
    call    sfr_test_set_pixel
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    mv      a4, s1
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 1, str_fail_c01_cnt
    TEST_ASSERT_EQ_IMM a1, 15, str_fail_c01_rx
    TEST_ASSERT_EQ_IMM a2, -15, str_fail_c01_ry

    /* Corner (15, 15) -> (1, -15, -15) */
    call    sfr_test_clear_fb
    addi    a0, s1, 15
    li      a1, 23
    call    sfr_test_set_pixel
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    mv      a4, s1
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 1, str_fail_c11_cnt
    TEST_ASSERT_EQ_IMM a1, -15, str_fail_c11_rx
    TEST_ASSERT_EQ_IMM a2, -15, str_fail_c11_ry

    addi    s0, s0, 1
    li      t0, 8
    blt     s0, t0, .Lsfr_t_corner_loop

    /* ------------------------------------------------------------------------
     * 3. Symmetric horizontal floor (y = 23) -> rx == 0, ry == -240
     * ------------------------------------------------------------------------ */
    call    sfr_test_clear_fb
    la      t0, sfr_test_fb
    addi    t0, t0, (23 * SFR_TEST_STRIDE)
    li      t1, -1
    sw      t1, 0(t0)                   /* full 32-px row at y = 23 */

    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 8
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 16, str_fail_floor_cnt
    TEST_ASSERT_EQ_IMM a1, 0, str_fail_floor_rx
    TEST_ASSERT_EQ_IMM a2, -240, str_fail_floor_ry

    /* ------------------------------------------------------------------------
     * 4. Symmetric vertical walls (left x=8, right x=23) -> ry == 0, rx = +-240
     * ------------------------------------------------------------------------ */
    call    sfr_test_clear_fb
    li      s0, 8
.Lsfr_t_lwall:
    li      a0, 8
    mv      a1, s0
    call    sfr_test_set_pixel
    addi    s0, s0, 1
    li      t0, 24
    blt     s0, t0, .Lsfr_t_lwall

    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 8
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 16, str_fail_lwall_cnt
    TEST_ASSERT_EQ_IMM a1, 240, str_fail_lwall_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_lwall_ry

    call    sfr_test_clear_fb
    li      s0, 8
.Lsfr_t_rwall:
    li      a0, 23
    mv      a1, s0
    call    sfr_test_set_pixel
    addi    s0, s0, 1
    li      t0, 24
    blt     s0, t0, .Lsfr_t_rwall

    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 8
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 16, str_fail_rwall_cnt
    TEST_ASSERT_EQ_IMM a1, -240, str_fail_rwall_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_rwall_ry

    /* ------------------------------------------------------------------------
     * 5. 45-degree diagonal slope in lower-right quadrant:
     *    local (px, py) = (8+i, 15-i) for i = 0..7 -> count=8, rx=-64, ry=-64
     * ------------------------------------------------------------------------ */
    call    sfr_test_clear_fb
    li      s0, 0
.Lsfr_t_diag:
    addi    a0, s0, 16                  /* sx=8 + (8+i) */
    li      t0, 23                      /* sy=8 + (15-i) */
    sub     a1, t0, s0
    call    sfr_test_set_pixel
    addi    s0, s0, 1
    li      t0, 8
    blt     s0, t0, .Lsfr_t_diag

    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 8
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 8, str_fail_diag_cnt
    TEST_ASSERT_EQ_IMM a1, -64, str_fail_diag_rx
    TEST_ASSERT_EQ_IMM a2, -64, str_fail_diag_ry

    /* ------------------------------------------------------------------------
     * 6. OOB overhang boundaries (empty buffer):
     *    - Left:   sx = -1           -> (16, +240, 0)
     *    - Half-L: sx = -8           -> (128, +1024, 0) [max |rx|]
     *    - Right:  sx = 16 (w-16)    -> (0, 0, 0)
     *    - Right:  sx = 17 (w-15)    -> (16, -240, 0)
     *    - Top:    sy = -1           -> (16, 0, +240)
     *    - Bottom: sy = 16 (h-16)    -> (0, 0, 0)
     *    - Bottom: sy = 17 (h-15)    -> (16, 0, -240)
     * ------------------------------------------------------------------------ */
    call    sfr_test_clear_fb

    /* Left sx = -1 */
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, -1
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 16, str_fail_oob_l_cnt
    TEST_ASSERT_EQ_IMM a1, 240, str_fail_oob_l_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_oob_l_ry

    /* Half-left sx = -8 -> max magnitude rx = +1024 */
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, -8
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 128, str_fail_oob_hl_cnt
    TEST_ASSERT_EQ_IMM a1, 1024, str_fail_oob_hl_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_oob_hl_ry

    /* Right exact-fit sx = fb_width - 16 = 16 -> miss */
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 16
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 0, str_fail_oob_r0_cnt
    TEST_ASSERT_EQ_IMM a1, 0, str_fail_oob_r0_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_oob_r0_ry

    /* Right overhang sx = fb_width - 15 = 17 -> 1 column OOB */
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 17
    li      a5, 8
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 16, str_fail_oob_r1_cnt
    TEST_ASSERT_EQ_IMM a1, -240, str_fail_oob_r1_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_oob_r1_ry

    /* Top overhang sy = -1 */
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 8
    li      a5, -1
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 16, str_fail_oob_t_cnt
    TEST_ASSERT_EQ_IMM a1, 0, str_fail_oob_t_rx
    TEST_ASSERT_EQ_IMM a2, 240, str_fail_oob_t_ry

    /* Bottom exact-fit sy = fb_height - 16 = 16 -> miss */
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 8
    li      a5, 16
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 0, str_fail_oob_b0_cnt
    TEST_ASSERT_EQ_IMM a1, 0, str_fail_oob_b0_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_oob_b0_ry

    /* Bottom overhang sy = fb_height - 15 = 17 -> 1 row OOB */
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 8
    li      a5, 17
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 16, str_fail_oob_b1_cnt
    TEST_ASSERT_EQ_IMM a1, 0, str_fail_oob_b1_rx
    TEST_ASSERT_EQ_IMM a2, -240, str_fail_oob_b1_ry

    /* ------------------------------------------------------------------------
     * 7. Fully OOB & fully submerged symmetric sprites -> rx == 0, ry == 0
     * ------------------------------------------------------------------------ */
    la      a0, mask_solid_16x16
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, -20
    li      a5, -20
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 256, str_fail_full_oob_cnt
    TEST_ASSERT_EQ_IMM a1, 0, str_fail_full_oob_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_full_oob_ry

    /* Fill entire 32x32 buffer with 0xFF and test symmetric 4x4 mask (area=16) */
    la      t0, sfr_test_fb
    addi    t1, t0, SFR_TEST_FB_SIZE
    li      t2, -1
.Lsfr_t_fill:
    sw      t2, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lsfr_t_fill

    la      a0, mask_sym_4x4
    la      a1, sfr_test_fb
    li      a2, SFR_TEST_W
    li      a3, SFR_TEST_H
    li      a4, 5
    li      a5, 7
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_EQ_IMM a0, 16, str_fail_sub_cnt
    TEST_ASSERT_EQ_IMM a1, 0, str_fail_sub_rx
    TEST_ASSERT_EQ_IMM a2, 0, str_fail_sub_ry

    /* Verify buffer canaries untouched */
    la      a0, sfr_test_fb
    li      a1, SFR_TEST_FB_SIZE
    la      a2, str_fail_canary
    call    test_canary_check

    la      a0, str_pass_sfr
    call    test_pass

    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_sprite_fb_repulsion_unit, . - test_sprite_fb_repulsion_unit

/* ============================================================================
 * Test Masks & Strings
 * ============================================================================ */
.section .rodata
.balign 2
mask_empty_16x16:
    .hword  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0

mask_solid_16x16:
    .hword  0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF
    .hword  0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF

/* Centered 4x4 square at px=6..9, py=6..9 (bits 6..9 = 0x03C0, area = 16) */
mask_sym_4x4:
    .hword  0, 0, 0, 0, 0, 0
    .hword  0x03C0, 0x03C0, 0x03C0, 0x03C0
    .hword  0, 0, 0, 0, 0, 0

str_pass_sfr:            .asciz "Tier 1 (collision_test): sprite_fb_repulsion"
str_fail_empty_cnt:      .asciz "sfr empty: count"
str_fail_empty_rx:       .asciz "sfr empty: rx"
str_fail_empty_ry:       .asciz "sfr empty: ry"
str_fail_empty_mask_cnt: .asciz "sfr empty_mask: count"
str_fail_empty_mask_rx:  .asciz "sfr empty_mask: rx"
str_fail_empty_mask_ry:  .asciz "sfr empty_mask: ry"
str_fail_c00_cnt:        .asciz "sfr corner(0,0): count"
str_fail_c00_rx:         .asciz "sfr corner(0,0): rx"
str_fail_c00_ry:         .asciz "sfr corner(0,0): ry"
str_fail_c10_cnt:        .asciz "sfr corner(15,0): count"
str_fail_c10_rx:         .asciz "sfr corner(15,0): rx"
str_fail_c10_ry:         .asciz "sfr corner(15,0): ry"
str_fail_c01_cnt:        .asciz "sfr corner(0,15): count"
str_fail_c01_rx:         .asciz "sfr corner(0,15): rx"
str_fail_c01_ry:         .asciz "sfr corner(0,15): ry"
str_fail_c11_cnt:        .asciz "sfr corner(15,15): count"
str_fail_c11_rx:         .asciz "sfr corner(15,15): rx"
str_fail_c11_ry:         .asciz "sfr corner(15,15): ry"
str_fail_floor_cnt:      .asciz "sfr floor: count"
str_fail_floor_rx:       .asciz "sfr floor: rx"
str_fail_floor_ry:       .asciz "sfr floor: ry"
str_fail_lwall_cnt:      .asciz "sfr lwall: count"
str_fail_lwall_rx:       .asciz "sfr lwall: rx"
str_fail_lwall_ry:       .asciz "sfr lwall: ry"
str_fail_rwall_cnt:      .asciz "sfr rwall: count"
str_fail_rwall_rx:       .asciz "sfr rwall: rx"
str_fail_rwall_ry:       .asciz "sfr rwall: ry"
str_fail_diag_cnt:       .asciz "sfr diag45: count"
str_fail_diag_rx:        .asciz "sfr diag45: rx"
str_fail_diag_ry:        .asciz "sfr diag45: ry"
str_fail_oob_l_cnt:      .asciz "sfr oob_l: count"
str_fail_oob_l_rx:       .asciz "sfr oob_l: rx"
str_fail_oob_l_ry:       .asciz "sfr oob_l: ry"
str_fail_oob_hl_cnt:     .asciz "sfr oob_hl: count"
str_fail_oob_hl_rx:      .asciz "sfr oob_hl: rx"
str_fail_oob_hl_ry:      .asciz "sfr oob_hl: ry"
str_fail_oob_r0_cnt:     .asciz "sfr oob_r0: count"
str_fail_oob_r0_rx:      .asciz "sfr oob_r0: rx"
str_fail_oob_r0_ry:      .asciz "sfr oob_r0: ry"
str_fail_oob_r1_cnt:     .asciz "sfr oob_r1: count"
str_fail_oob_r1_rx:      .asciz "sfr oob_r1: rx"
str_fail_oob_r1_ry:      .asciz "sfr oob_r1: ry"
str_fail_oob_t_cnt:      .asciz "sfr oob_t: count"
str_fail_oob_t_rx:       .asciz "sfr oob_t: rx"
str_fail_oob_t_ry:       .asciz "sfr oob_t: ry"
str_fail_oob_b0_cnt:     .asciz "sfr oob_b0: count"
str_fail_oob_b0_rx:      .asciz "sfr oob_b0: rx"
str_fail_oob_b0_ry:      .asciz "sfr oob_b0: ry"
str_fail_oob_b1_cnt:     .asciz "sfr oob_b1: count"
str_fail_oob_b1_rx:      .asciz "sfr oob_b1: rx"
str_fail_oob_b1_ry:      .asciz "sfr oob_b1: ry"
str_fail_full_oob_cnt:   .asciz "sfr full_oob: count"
str_fail_full_oob_rx:    .asciz "sfr full_oob: rx"
str_fail_full_oob_ry:    .asciz "sfr full_oob: ry"
str_fail_sub_cnt:        .asciz "sfr submerged: count"
str_fail_sub_rx:         .asciz "sfr submerged: rx"
str_fail_sub_ry:         .asciz "sfr submerged: ry"
str_fail_canary:         .asciz "sfr canary"

/* ============================================================================
 * Guarded 32x32 Framebuffer in .bss
 * ============================================================================ */
.section .bss
TEST_GUARDED_BUF sfr_test_fb, SFR_TEST_FB_SIZE
