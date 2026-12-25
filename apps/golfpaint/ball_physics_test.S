/*
 * ============================================================================
 * Phase 2 Ball Physics — Tier 1 RAM Unit Tests (`ball_physics_test.S`)
 * ============================================================================
 * Pure RAM-only unit tests (zero SD I/O) linked into `disks/test_suite`.
 * Uses a canary-guarded 64x64 (512-byte, stride=8) synthetic framebuffer and
 * guarded `ball_state` struct in `.bss`. Every public routine is invoked via
 * `TEST_CALL` (enforcing ILP32 `sp` and `s0`-`s11` preservation).
 * ============================================================================
 */

#include "ball_physics.h"
#include "test_harness.h"

#define BP_TEST_W               64
#define BP_TEST_H               64
#define BP_TEST_STRIDE          8
#define BP_TEST_FB_SIZE         512

.macro bp_brush_row str
    .set _bp_val, 0
    .set _bp_bit, 1
    .irpc _c, "\str"
        .ifc "\_c", "#"
            .set _bp_val, _bp_val | _bp_bit
        .endif
        .set _bp_bit, _bp_bit << 1
    .endr
    .hword _bp_val
.endm

.section .text

/* Helper: clear 64x64 test framebuffer */
bp_test_clear_fb:
    la      a0, bp_test_fb
    li      a1, BP_TEST_FB_SIZE
    tail    test_memzero

/* Helper: set pixel (a0=x, a1=y) in 64x64 test framebuffer (stride=8) */
bp_test_set_pixel:
    li      t0, BP_TEST_W
    bgeu    a0, t0, 1f
    li      t0, BP_TEST_H
    bgeu    a1, t0, 1f
    slli    t0, a1, 3                   /* y * 8 */
    srli    t1, a0, 3                   /* x >> 3 */
    add     t0, t0, t1
    la      t2, bp_test_fb
    add     t2, t2, t0
    andi    t1, a0, 7
    li      t3, 1
    sll     t3, t3, t1
    lbu     t4, 0(t2)
    or      t4, t4, t3
    sb      t4, 0(t2)
1:
    ret

/* Helper: draw full horizontal row at y = a0 */
bp_test_draw_floor:
    slli    t0, a0, 3                   /* y * 8 */
    la      t1, bp_test_fb
    add     t1, t1, t0
    li      t2, -1
    sw      t2, 0(t1)
    sw      t2, 4(t1)
    ret

/* ============================================================================
 * Public Test Entry: test_ball_physics_unit()
 * ============================================================================ */
.global test_ball_physics_unit
.type   test_ball_physics_unit, @function
test_ball_physics_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    /* Initialize canaries */
    la      a0, bp_test_fb
    li      a1, BP_TEST_FB_SIZE
    call    test_canary_init
    la      a0, bp_test_state
    li      a1, BALL_STATE_SIZE
    call    test_canary_init

    /* ------------------------------------------------------------------------
     * 1. ball_init & ball_hit (proportional + radial V_MAX clamp)
     * ------------------------------------------------------------------------ */
    la      a0, bp_test_state
    li      a1, 32
    li      a2, 20
    TEST_CALL ball_init

    la      t0, bp_test_state
    lw      t1, BALL_OFF_FX(t0)
    TEST_ASSERT_EQ_IMM t1, (32 << BALL_POS_SHIFT), str_bp_fail_init_fx
    lw      t1, BALL_OFF_FY(t0)
    TEST_ASSERT_EQ_IMM t1, (20 << BALL_POS_SHIFT), str_bp_fail_init_fy
    lw      t1, BALL_OFF_VX(t0)
    TEST_ASSERT_EQ_IMM t1, 0, str_bp_fail_init_vx

    /* Small hit: target (42, 20) -> dx = 10 -> vx = 160, vy = 0 */
    la      a0, bp_test_state
    li      a1, 42
    li      a2, 20
    TEST_CALL ball_hit

    la      t0, bp_test_state
    lw      t1, BALL_OFF_VX(t0)
    TEST_ASSERT_EQ_IMM t1, 160, str_bp_fail_hit_vx
    lw      t1, BALL_OFF_VY(t0)
    TEST_ASSERT_EQ_IMM t1, 0, str_bp_fail_hit_vy

    /* Huge diagonal hit -> radially clamped to <= V_MAX_SQ */
    la      a0, bp_test_state
    li      a1, 500
    li      a2, 500
    TEST_CALL ball_hit

    la      t0, bp_test_state
    lw      t1, BALL_OFF_VX(t0)
    lw      t2, BALL_OFF_VY(t0)
    mul     t3, t1, t1
    mul     t4, t2, t2
    add     t3, t3, t4
    li      t4, BALL_V_MAX_SQ
    bleu    t3, t4, 1f
    la      a0, str_bp_fail_hit_clamp
    mv      a1, t3
    mv      a2, t4
    j       test_fail
1:
    li      t4, 2000
    bgt     t1, t4, 2f
    la      a0, str_bp_fail_hit_dir
    mv      a1, t1
    mv      a2, t4
    j       test_fail
2:

    /* ------------------------------------------------------------------------
     * 2. ball_depenetrate: floor overlap, zero vector, submerged fallback
     * ------------------------------------------------------------------------ */
    call    bp_test_clear_fb
    li      a0, 48
    call    bp_test_draw_floor

    /* Brush 4 bottom row is py=12; sy=37 puts bottom at y=49 (2 px into floor) */
    la      a0, bp_mask_ball
    la      a1, bp_test_fb
    li      a2, BP_TEST_W
    li      a3, BP_TEST_H
    li      a4, 24
    li      a5, 37
    TEST_CALL sprite_fb_repulsion
    TEST_ASSERT_NEZ a0, str_bp_fail_depen_pre

    mv      a6, a1                      /* rx */
    mv      a7, a2                      /* ry */
    la      a0, bp_mask_ball
    la      a1, bp_test_fb
    li      a2, BP_TEST_W
    li      a3, BP_TEST_H
    li      a4, 24
    li      a5, 37
    TEST_CALL ball_depenetrate
    TEST_ASSERT_EQ_IMM a2, 1, str_bp_fail_depen_clr
    TEST_ASSERT_EQ_IMM a0, 24, str_bp_fail_depen_sx
    TEST_ASSERT_EQ_IMM a1, 35, str_bp_fail_depen_sy

    /* Zero push vector -> cleared == 0 */
    la      a0, bp_mask_ball
    la      a1, bp_test_fb
    li      a2, BP_TEST_W
    li      a3, BP_TEST_H
    li      a4, 24
    li      a5, 37
    li      a6, 0
    li      a7, 0
    TEST_CALL ball_depenetrate
    TEST_ASSERT_EQ_IMM a2, 0, str_bp_fail_depen_zero

    /* ------------------------------------------------------------------------
     * 3. Free-fall bounce and guaranteed sleep on flat floor (y = 56)
     * ------------------------------------------------------------------------ */
    call    bp_test_clear_fb
    li      a0, 56
    call    bp_test_draw_floor

    la      a0, bp_test_state
    li      a1, 32
    li      a2, 20
    TEST_CALL ball_init

    li      s0, 0                       /* frame counter */
    li      s1, 0                       /* saw_bounce flag */
.Lbp_t_fall_loop:
    la      a0, bp_test_state
    la      a1, bp_test_cfg
    la      a2, bp_test_fb
    li      a3, BP_TEST_W
    li      a4, BP_TEST_H
    TEST_CALL ball_step_frame

    la      t0, bp_test_state
    lw      t1, BALL_OFF_VY(t0)
    bgez    t1, 1f
    li      s1, 1                       /* vy < 0 -> bounced upward! */
1:
    lw      t2, BALL_OFF_SLEEPING(t0)
    bnez    t2, .Lbp_t_fall_settled

    addi    s0, s0, 1
    li      t3, 300
    blt     s0, t3, .Lbp_t_fall_loop

    la      a0, str_bp_fail_no_sleep
    mv      a1, s0
    li      a2, 1
    j       test_fail

.Lbp_t_fall_settled:
    TEST_ASSERT_EQ_IMM s1, 1, str_bp_fail_no_bounce
    la      t0, bp_test_state
    lw      t1, BALL_OFF_GROUNDED(t0)
    TEST_ASSERT_EQ_IMM t1, 1, str_bp_fail_sleep_gnd
    lw      t1, BALL_OFF_VX(t0)
    TEST_ASSERT_EQ_IMM t1, 0, str_bp_fail_sleep_vx
    lw      t1, BALL_OFF_VY(t0)
    TEST_ASSERT_EQ_IMM t1, 0, str_bp_fail_sleep_vy
    /* Resting center Y should be 51 (sy=43, bottom row 43+12=55 on floor 56) */
    lw      t1, BALL_OFF_FY(t0)
    addi    t1, t1, BALL_POS_HALF
    srai    t1, t1, BALL_POS_SHIFT
    TEST_ASSERT_EQ_IMM t1, 51, str_bp_fail_sleep_cy

    /* ------------------------------------------------------------------------
     * 4. Wake-on-erase: clear floor under sleeping ball -> wakes and falls
     * ------------------------------------------------------------------------ */
    call    bp_test_clear_fb
    la      a0, bp_test_state
    la      a1, bp_test_cfg
    la      a2, bp_test_fb
    li      a3, BP_TEST_W
    li      a4, BP_TEST_H
    TEST_CALL ball_step_frame

    la      t0, bp_test_state
    lw      t1, BALL_OFF_SLEEPING(t0)
    TEST_ASSERT_EQ_IMM t1, 0, str_bp_fail_wake_slp
    lw      t1, BALL_OFF_VY(t0)
    bgtz    t1, 3f
    la      a0, str_bp_fail_wake_vy
    mv      a1, t1
    li      a2, 1
    j       test_fail
3:

    /* ------------------------------------------------------------------------
     * 5. Anti-tunneling at V_MAX against a 1 px vertical wall at x = 40
     * ------------------------------------------------------------------------ */
    call    bp_test_clear_fb
    li      s0, 0
.Lbp_t_wall:
    li      a0, 40
    mv      a1, s0
    call    bp_test_set_pixel
    addi    s0, s0, 1
    li      t0, BP_TEST_H
    blt     s0, t0, .Lbp_t_wall

    la      a0, bp_test_state
    li      a1, 20
    li      a2, 30
    TEST_CALL ball_init
    la      a0, bp_test_state
    li      a1, 600
    li      a2, 30
    TEST_CALL ball_hit

    /* 2 frames is enough to hit x=40 (15 px away at 16 px/frame) and bounce
     * back without yet reaching the left OOB edge (x=0). */
    li      s0, 2
.Lbp_t_tunnel_loop:
    la      a0, bp_test_state
    la      a1, bp_test_cfg
    la      a2, bp_test_fb
    li      a3, BP_TEST_W
    li      a4, BP_TEST_H
    TEST_CALL ball_step_frame
    addi    s0, s0, -1
    bnez    s0, .Lbp_t_tunnel_loop

    la      t0, bp_test_state
    lw      t1, BALL_OFF_FX(t0)
    addi    t1, t1, BALL_POS_HALF
    srai    t1, t1, BALL_POS_SHIFT      /* cx */
    li      t2, 40
    blt     t1, t2, 4f
    la      a0, str_bp_fail_tunnel_cx
    mv      a1, t1
    mv      a2, t2
    j       test_fail
4:
    lw      t1, BALL_OFF_VX(t0)
    bltz    t1, 5f
    la      a0, str_bp_fail_tunnel_vx
    mv      a1, t1
    li      a2, -1
    j       test_fail
5:

    /* ------------------------------------------------------------------------
     * 6. 45-degree ramp rolling (moves down-right, does not sleep on ramp)
     * ------------------------------------------------------------------------ */
    call    bp_test_clear_fb
    li      s0, 0
.Lbp_t_ramp:
    addi    a0, s0, 8
    addi    a1, s0, 16
    call    bp_test_set_pixel
    addi    a0, s0, 8
    addi    a1, s0, 17
    call    bp_test_set_pixel
    addi    s0, s0, 1
    li      t0, 44
    blt     s0, t0, .Lbp_t_ramp

    la      a0, bp_test_state
    li      a1, 16
    li      a2, 16
    TEST_CALL ball_init

    li      s0, 30
.Lbp_t_ramp_loop:
    la      a0, bp_test_state
    la      a1, bp_test_cfg
    la      a2, bp_test_fb
    li      a3, BP_TEST_W
    li      a4, BP_TEST_H
    TEST_CALL ball_step_frame
    addi    s0, s0, -1
    bnez    s0, .Lbp_t_ramp_loop

    la      t0, bp_test_state
    lw      t1, BALL_OFF_FX(t0)
    addi    t1, t1, BALL_POS_HALF
    srai    t1, t1, BALL_POS_SHIFT      /* cx */
    li      t2, 24
    bgt     t1, t2, 6f
    la      a0, str_bp_fail_ramp_cx
    mv      a1, t1
    mv      a2, t2
    j       test_fail
6:
    lw      t1, BALL_OFF_SLEEPING(t0)
    TEST_ASSERT_EQ_IMM t1, 0, str_bp_fail_ramp_slp

    /* ------------------------------------------------------------------------
     * 7. Asymmetric V-crevice: drops in and reliably sleeps via 3x3 anchor
     *    Left wall (2:1 steep):  x = 32 - (y_off >> 1) for y = 20..52
     *    Right wall (1:1 slope): x = 32 + y_off        for y = 20..52
     * ------------------------------------------------------------------------ */
    call    bp_test_clear_fb
    li      s0, 0                       /* y_off = 0..32 (bottom at y=52) */
.Lbp_t_vcrev:
    li      t0, 52
    sub     s1, t0, s0                  /* y = 52 - y_off */
    srli    t1, s0, 1
    li      t2, 32
    sub     a0, t2, t1                  /* left wall x */
    mv      a1, s1
    call    bp_test_set_pixel
    addi    a0, a0, -1                  /* 2 px thick */
    mv      a1, s1
    call    bp_test_set_pixel

    li      t2, 32
    add     a0, t2, s0                  /* right wall x */
    mv      a1, s1
    call    bp_test_set_pixel
    addi    a0, a0, 1                   /* 2 px thick */
    mv      a1, s1
    call    bp_test_set_pixel

    addi    s0, s0, 1
    li      t0, 33
    blt     s0, t0, .Lbp_t_vcrev

    la      a0, bp_test_state
    li      a1, 34
    li      a2, 16
    TEST_CALL ball_init

    li      s0, 0
.Lbp_t_vcrev_loop:
    la      a0, bp_test_state
    la      a1, bp_test_cfg
    la      a2, bp_test_fb
    li      a3, BP_TEST_W
    li      a4, BP_TEST_H
    TEST_CALL ball_step_frame

    la      t0, bp_test_state
    lw      t1, BALL_OFF_SLEEPING(t0)
    bnez    t1, .Lbp_t_vcrev_ok

    addi    s0, s0, 1
    li      t2, 300
    blt     s0, t2, .Lbp_t_vcrev_loop

    la      a0, str_bp_fail_vcrev_slp
    mv      a1, s0
    li      a2, 1
    j       test_fail

.Lbp_t_vcrev_ok:
    /* Verify buffer canaries untouched */
    la      a0, bp_test_fb
    li      a1, BP_TEST_FB_SIZE
    la      a2, str_bp_fail_canary_fb
    call    test_canary_check

    la      a0, bp_test_state
    li      a1, BALL_STATE_SIZE
    la      a2, str_bp_fail_canary_st
    call    test_canary_check

    la      a0, str_pass_bp
    call    test_pass

    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_ball_physics_unit, . - test_ball_physics_unit

/* ============================================================================
 * Test Sensor Masks (Brush 4 = 10x10, Brush 5 = 12x12, Brush 7 = 16x16)
 * ============================================================================ */
.section .rodata
.balign 4
bp_test_cfg:
    .word   bp_mask_ball
    .word   bp_mask_ground
    .word   bp_mask_feeler
    .word   BALL_RESTITUTION_Q8
    .word   BALL_V_BOUNCE_MIN
    .word   BALL_IMPACT_TANG_Q8
    .word   BALL_ROLL_DRAG_Q8

.balign 2
bp_mask_ball:
    bp_brush_row "................"
    bp_brush_row "................"
    bp_brush_row "................"
    bp_brush_row "......####......"
    bp_brush_row "....########...."
    bp_brush_row "....########...."
    bp_brush_row "...##########..."
    bp_brush_row "...##########..."
    bp_brush_row "...##########..."
    bp_brush_row "...##########..."
    bp_brush_row "....########...."
    bp_brush_row "....########...."
    bp_brush_row "......####......"
    bp_brush_row "................"
    bp_brush_row "................"
    bp_brush_row "................"

bp_mask_ground:
    bp_brush_row "................"
    bp_brush_row "................"
    bp_brush_row "......####......"
    bp_brush_row "....########...."
    bp_brush_row "...##########..."
    bp_brush_row "...##########..."
    bp_brush_row "..############.."
    bp_brush_row "..############.."
    bp_brush_row "..############.."
    bp_brush_row "..############.."
    bp_brush_row "...##########..."
    bp_brush_row "...##########..."
    bp_brush_row "....########...."
    bp_brush_row "......####......"
    bp_brush_row "................"
    bp_brush_row "................"

bp_mask_feeler:
    bp_brush_row ".....######....."
    bp_brush_row "...##########..."
    bp_brush_row "..############.."
    bp_brush_row ".##############."
    bp_brush_row ".##############."
    bp_brush_row "################"
    bp_brush_row "################"
    bp_brush_row "################"
    bp_brush_row "################"
    bp_brush_row "################"
    bp_brush_row "################"
    bp_brush_row ".##############."
    bp_brush_row ".##############."
    bp_brush_row "..############.."
    bp_brush_row "...##########..."
    bp_brush_row ".....######....."

str_pass_bp:             .asciz "Tier 1 (golfpaint): ball_physics"
str_bp_fail_init_fx:     .asciz "bp init: fx"
str_bp_fail_init_fy:     .asciz "bp init: fy"
str_bp_fail_init_vx:     .asciz "bp init: vx"
str_bp_fail_hit_vx:      .asciz "bp hit: vx"
str_bp_fail_hit_vy:      .asciz "bp hit: vy"
str_bp_fail_hit_clamp:   .asciz "bp hit: radial clamp"
str_bp_fail_hit_dir:     .asciz "bp hit: dir"
str_bp_fail_depen_pre:   .asciz "bp depen: pre overlap"
str_bp_fail_depen_clr:   .asciz "bp depen: cleared"
str_bp_fail_depen_sx:    .asciz "bp depen: sx"
str_bp_fail_depen_sy:    .asciz "bp depen: sy"
str_bp_fail_depen_zero:  .asciz "bp depen: zero vec"
str_bp_fail_no_sleep:    .asciz "bp fall: did not sleep"
str_bp_fail_no_bounce:   .asciz "bp fall: did not bounce"
str_bp_fail_sleep_gnd:   .asciz "bp sleep: grounded"
str_bp_fail_sleep_vx:    .asciz "bp sleep: vx"
str_bp_fail_sleep_vy:    .asciz "bp sleep: vy"
str_bp_fail_sleep_cy:    .asciz "bp sleep: cy"
str_bp_fail_wake_slp:    .asciz "bp wake: sleeping"
str_bp_fail_wake_vy:     .asciz "bp wake: vy"
str_bp_fail_tunnel_cx:   .asciz "bp tunnel: cx >= wall"
str_bp_fail_tunnel_vx:   .asciz "bp tunnel: vx >= 0"
str_bp_fail_ramp_cx:     .asciz "bp ramp: did not roll"
str_bp_fail_ramp_slp:    .asciz "bp ramp: false sleep"
str_bp_fail_vcrev_slp:   .asciz "bp vcrev: did not sleep"
str_bp_fail_canary_fb:   .asciz "bp canary: fb"
str_bp_fail_canary_st:   .asciz "bp canary: state"

/* ============================================================================
 * Guarded .bss Buffers
 * ============================================================================ */
.section .bss
TEST_GUARDED_BUF bp_test_fb, BP_TEST_FB_SIZE
TEST_GUARDED_BUF bp_test_state, BALL_STATE_SIZE
