/*
 * ============================================================================
 * Oasis32 GolfPaint — Phase 2 Substepped Ball Physics (`ball_physics.S`)
 * ============================================================================
 * Pure RV32IMAC module with zero BIOS/DOS/video dependencies and zero
 * `.data`/`.bss`. Uses `sprite_fb_repulsion` and `draw_isqrt`.
 *
 * Implements:
 *   - ball_init(a0=state, a1=cx, a2=cy)
 *   - ball_hit(a0=state, a1=target_x, a2=target_y)
 *   - ball_depenetrate(a0=ball_mask, a1=fb, a2=w, a3=h,
 *                      a4=sx, a5=sy, a6=rx, a7=ry) -> (a0=sx, a1=sy, a2=cleared)
 *   - ball_step_frame(a0=state, a1=cfg, a2=fb, a3=w, a4=h)
 *
 * Reference: disks/golfpaint/README.md §5
 * ============================================================================
 */

#include "ball_physics.h"

/* ============================================================================
 * Public: ball_init(a0 = state, a1 = cx, a2 = cy)
 *   Places the ball at integer center (cx, cy) with zero velocity, awake.
 * ============================================================================ */
.section .text.ball_init, "ax", @progbits
.global ball_init
.type   ball_init, @function
ball_init:
    slli    t0, a1, BALL_POS_SHIFT
    slli    t1, a2, BALL_POS_SHIFT
    sw      t0, BALL_OFF_FX(a0)
    sw      t1, BALL_OFF_FY(a0)
    sw      zero, BALL_OFF_VX(a0)
    sw      zero, BALL_OFF_VY(a0)
    sw      zero, BALL_OFF_GROUNDED(a0)
    sw      zero, BALL_OFF_SLEEPING(a0)
    sw      zero, BALL_OFF_SLEEP_CNT(a0)
    sw      zero, BALL_OFF_LAST_NX(a0)
    sw      zero, BALL_OFF_LAST_NY(a0)
    sw      a1, BALL_OFF_ANCHOR_X(a0)
    sw      a2, BALL_OFF_ANCHOR_Y(a0)
    sw      zero, BALL_OFF_STILL_CNT(a0)
    ret
.size ball_init, . - ball_init

/* ============================================================================
 * Internal: ball_clamp_vel(a0 = vx, a1 = vy) -> (a0 = vx, a1 = vy)
 *   Radially clamps (vx, vy) to BALL_V_MAX using `draw_isqrt`.
 * ============================================================================ */
.section .text.ball_clamp_vel, "ax", @progbits
.type   ball_clamp_vel, @function
ball_clamp_vel:
    mul     t0, a0, a0
    mul     t1, a1, a1
    add     t0, t0, t1                  /* v2 = vx^2 + vy^2 */
    li      t1, BALL_V_MAX_SQ
    bleu    t0, t1, .Lbcv_ret           /* fast path: within cap */

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                      /* vx */
    mv      s1, a1                      /* vy */
    mv      a0, t0
    call    draw_isqrt                  /* a0 = mag >= 4097 */
    mv      t2, a0                      /* t2 = mag */

    li      t0, BALL_V_MAX
    mul     t1, s0, t0
    div     a0, t1, t2                  /* vx' = (vx * V_MAX) / mag */
    mul     t1, s1, t0
    div     a1, t1, t2                  /* vy' = (vy * V_MAX) / mag */

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
.Lbcv_ret:
    ret
.size ball_clamp_vel, . - ball_clamp_vel

/* ============================================================================
 * Internal: ball_normalize_q8(a0 = rx, a1 = ry) -> (a0 = nx, a1 = ny)
 *   Converts non-zero repulsion vector (rx, ry) (|rx|,|ry| <= 1024) into a
 *   rounded Q1.8 unit normal (-256..+256).
 * ============================================================================ */
.section .text.ball_normalize_q8, "ax", @progbits
.type   ball_normalize_q8, @function
ball_normalize_q8:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                      /* rx */
    mv      s1, a1                      /* ry */
    mul     t0, s0, s0
    mul     t1, s1, s1
    add     a0, t0, t1                  /* mag2 = rx^2 + ry^2 >= 1 */
    call    draw_isqrt                  /* a0 = mag >= 1 */
    mv      t2, a0                      /* t2 = mag */
    srli    t3, t2, 1                   /* t3 = mag >> 1 (rounding bias) */

    /* nx = round((rx << 8) / mag) */
    slli    t0, s0, 8
    bltz    t0, 1f
    add     t0, t0, t3
    j       2f
1:
    sub     t0, t0, t3
2:
    div     a0, t0, t2

    /* ny = round((ry << 8) / mag) */
    slli    t0, s1, 8
    bltz    t0, 3f
    add     t0, t0, t3
    j       4f
3:
    sub     t0, t0, t3
4:
    div     a1, t0, t2

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ball_normalize_q8, . - ball_normalize_q8

/* ============================================================================
 * Public: ball_hit(a0 = state, a1 = target_x, a2 = target_y) -> a0 = speed
 *   Imparts velocity v = (target - ball_center) * BALL_HIT_SCALE, radially
 *   clamped to BALL_V_MAX, wakes the ball, and returns resulting speed
 *   `isqrt(vx^2 + vy^2)` in `a0` (0..BALL_V_MAX).
 * ============================================================================ */
.section .text.ball_hit, "ax", @progbits
.global ball_hit
.type   ball_hit, @function
ball_hit:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    mv      s0, a0                      /* state */
    lw      t0, BALL_OFF_FX(s0)
    lw      t1, BALL_OFF_FY(s0)
    addi    t0, t0, BALL_POS_HALF
    srai    t0, t0, BALL_POS_SHIFT      /* cx */
    addi    t1, t1, BALL_POS_HALF
    srai    t1, t1, BALL_POS_SHIFT      /* cy */

    sub     a0, a1, t0                  /* dx = target_x - cx */
    sub     a1, a2, t1                  /* dy = target_y - cy */
    slli    a0, a0, 4                   /* * BALL_HIT_SCALE (16) */
    slli    a1, a1, 4
    call    ball_clamp_vel

    sw      a0, BALL_OFF_VX(s0)
    sw      a1, BALL_OFF_VY(s0)
    sw      zero, BALL_OFF_SLEEPING(s0)
    sw      zero, BALL_OFF_SLEEP_CNT(s0)
    sw      zero, BALL_OFF_STILL_CNT(s0)

    /* Return resulting hit speed = draw_isqrt(vx^2 + vy^2) */
    mul     t0, a0, a0
    mul     t1, a1, a1
    add     a0, t0, t1
    call    draw_isqrt

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ball_hit, . - ball_hit

/* ============================================================================
 * Public: ball_depenetrate(a0=ball_mask, a1=fb, a2=w, a3=h,
 *                          a4=sx, a5=sy, a6=rx, a7=ry)
 *            -> (a0=new_sx, a1=new_sy, a2=cleared)
 *   Walks (sx, sy) along the fixed initial push ray (rx, ry) via integer
 *   Bresenham stepping until `sprite_fb_repulsion` returns count == 0 or
 *   BALL_MAX_DEPEN_STEPS is reached.
 * ============================================================================ */
.section .text.ball_depenetrate, "ax", @progbits
.global ball_depenetrate
.type   ball_depenetrate, @function
ball_depenetrate:
    or      t0, a6, a7
    bnez    t0, .Lbd_start
    mv      a0, a4
    mv      a1, a5
    li      a2, 0
    ret

.Lbd_start:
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

    mv      s0, a0                      /* ball_mask */
    mv      s1, a1                      /* fb */
    mv      s2, a2                      /* w */
    mv      s3, a3                      /* h */
    mv      s4, a4                      /* sx */
    mv      s5, a5                      /* sy */

    /* dx = |rx|, step_x = (rx >= 0) ? 1 : -1 */
    mv      s6, a6
    li      s8, 1
    bgez    s6, 1f
    neg     s6, s6
    li      s8, -1
1:
    /* dy = |ry|, step_y = (ry >= 0) ? 1 : -1 */
    mv      s7, a7
    li      s9, 1
    bgez    s7, 2f
    neg     s7, s7
    li      s9, -1
2:
    sub     s10, s6, s7                 /* err = dx - dy */
    li      s11, BALL_MAX_DEPEN_STEPS

.Lbd_loop:
    slli    t0, s10, 1                  /* e2 = 2 * err */
    neg     t1, s7                      /* -dy */
    ble     t0, t1, 3f                  /* if (e2 > -dy) */
    sub     s10, s10, s7                /*   err -= dy */
    add     s4, s4, s8                  /*   sx += step_x */
3:
    bge     t0, s6, 4f                  /* if (e2 < dx) */
    add     s10, s10, s6                /*   err += dx */
    add     s5, s5, s9                  /*   sy += step_y */
4:
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    mv      a4, s4
    mv      a5, s5
    call    sprite_fb_repulsion
    beqz    a0, .Lbd_cleared

    addi    s11, s11, -1
    bnez    s11, .Lbd_loop

    /* Exhausted step cap without clearing */
    mv      a0, s4
    mv      a1, s5
    li      a2, 0
    j       .Lbd_ret

.Lbd_cleared:
    mv      a0, s4
    mv      a1, s5
    li      a2, 1

.Lbd_ret:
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
    ret
.size ball_depenetrate, . - ball_depenetrate

/* ============================================================================
 * Public: ball_step_frame(a0 = state, a1 = masks, a2 = fb, a3 = w, a4 = h)
 *   Advances ball physics by one 60 Hz frame (`BALL_N_SUB` substeps):
 *     - Wake-on-erase check if sleeping
 *     - Gravity + clamped velocity + position integration
 *     - Hard collision (BALL_BRUSH) -> Bresenham depenetration -> bounce/cancel
 *     - Grounded check (GROUND_BRUSH) -> smoothed normal (FEELER_BRUSH) ->
 *       inward normal velocity cancellation
 *     - Per-frame rolling drag and static-friction-cone sleep hysteresis
 * ============================================================================ */
.section .text.ball_step_frame, "ax", @progbits
.global ball_step_frame
.type   ball_step_frame, @function
ball_step_frame:
    addi    sp, sp, -96
    sw      ra, 92(sp)
    sw      s0, 88(sp)
    sw      s1, 84(sp)
    sw      s2, 80(sp)
    sw      s3, 76(sp)
    sw      s4, 72(sp)
    sw      s5, 68(sp)
    sw      s6, 64(sp)
    sw      s7, 60(sp)
    sw      s8, 56(sp)
    sw      s9, 52(sp)
    sw      s10, 48(sp)
    sw      s11, 44(sp)
    /* Local slots:
     *   0(sp)  = prev_fx
     *   4(sp)  = prev_fy
     *   8(sp)  = old_sx
     *   12(sp) = old_sy
     *   16(sp) = saved_rx (pen_rx or grx)
     *   20(sp) = saved_ry (pen_ry or gry)
     *   24(sp) = sub_rem
     *   28(sp) = grounded
     *   32(sp) = max_impact (0 if no bounce > BALL_V_BOUNCE_MIN)
     */

    mv      s0, a0                      /* state */
    mv      s1, a1                      /* cfg */
    mv      s2, a2                      /* fb */
    mv      s3, a3                      /* w */
    mv      s4, a4                      /* h */
    sw      zero, 32(sp)                /* max_impact = 0 */

    lw      s5, BALL_OFF_FX(s0)         /* fx */
    lw      s6, BALL_OFF_FY(s0)         /* fy */
    lw      s7, BALL_OFF_VX(s0)         /* vx */
    lw      s8, BALL_OFF_VY(s0)         /* vy */

    /* Compute current integer sprite top-left (s9, s10) */
    addi    t0, s5, BALL_POS_HALF
    srai    t0, t0, BALL_POS_SHIFT
    addi    s9, t0, -BALL_HOTSPOT       /* sx */
    addi    t0, s6, BALL_POS_HALF
    srai    t0, t0, BALL_POS_SHIFT
    addi    s10, t0, -BALL_HOTSPOT      /* sy */

    /* 1. If sleeping, check wake-on-erase via GROUND_BRUSH */
    lw      t0, BALL_OFF_SLEEPING(s0)
    beqz    t0, .Lbsf_run_substeps

    lw      a0, BALL_CFG_OFF_MASK_GROUND(s1)
    mv      a1, s2
    mv      a2, s3
    mv      a3, s4
    mv      a4, s9
    mv      a5, s10
    call    sprite_fb_repulsion
    bnez    a0, .Lbsf_ret               /* still supported -> stay asleep */

    /* Floor erased under sleeping ball -> wake up */
    sw      zero, BALL_OFF_SLEEPING(s0)
    sw      zero, BALL_OFF_SLEEP_CNT(s0)
    sw      zero, BALL_OFF_STILL_CNT(s0)
    sw      zero, BALL_OFF_GROUNDED(s0)

.Lbsf_run_substeps:
    li      t0, BALL_N_SUB
    sw      t0, 24(sp)                  /* sub_rem = 8 */
    sw      zero, 28(sp)                /* grounded = 0 */

.Lbsf_sub_loop:
    /* Save substep start position in case depenetration fails */
    sw      s5, 0(sp)                   /* prev_fx */
    sw      s6, 4(sp)                   /* prev_fy */

    /* Gravity + velocity clamp */
    addi    s8, s8, BALL_G_SUB
    mv      a0, s7
    mv      a1, s8
    call    ball_clamp_vel
    mv      s7, a0
    mv      s8, a1

    /* Integrate position (Q21.11 += Q24.8, exact for N_SUB=8) */
    add     s5, s5, s7
    add     s6, s6, s8

    /* Derive integer sprite top-left (s9, s10) */
    addi    t0, s5, BALL_POS_HALF
    srai    t0, t0, BALL_POS_SHIFT
    addi    s9, t0, -BALL_HOTSPOT
    addi    t0, s6, BALL_POS_HALF
    srai    t0, t0, BALL_POS_SHIFT
    addi    s10, t0, -BALL_HOTSPOT

    /* 2. Hard contact check (BALL_BRUSH) */
    lw      a0, BALL_CFG_OFF_MASK_BALL(s1)
    mv      a1, s2
    mv      a2, s3
    mv      a3, s4
    mv      a4, s9
    mv      a5, s10
    call    sprite_fb_repulsion
    beqz    a0, .Lbsf_ground_check

    /* Collision! Save old (sx, sy) and penetration (rx, ry), then depenetrate */
    sw      s9, 8(sp)
    sw      s10, 12(sp)
    sw      a1, 16(sp)                  /* pen_rx */
    sw      a2, 20(sp)                  /* pen_ry */

    lw      a0, BALL_CFG_OFF_MASK_BALL(s1)
    mv      a6, a1                      /* rx */
    mv      a7, a2                      /* ry */
    mv      a1, s2
    mv      a2, s3
    mv      a3, s4
    mv      a4, s9
    mv      a5, s10
    call    ball_depenetrate            /* a0=new_sx, a1=new_sy, a2=cleared */
    bnez    a2, .Lbsf_depen_ok

    /* Surrounded or step cap exceeded -> revert to prev clear pos & zero vel */
    lw      s5, 0(sp)
    lw      s6, 4(sp)
    li      s7, 0
    li      s8, 0
    addi    t0, s5, BALL_POS_HALF
    srai    t0, t0, BALL_POS_SHIFT
    addi    s9, t0, -BALL_HOTSPOT
    addi    t0, s6, BALL_POS_HALF
    srai    t0, t0, BALL_POS_SHIFT
    addi    s10, t0, -BALL_HOTSPOT
    j       .Lbsf_ground_check

.Lbsf_depen_ok:
    /* Shift (fx, fy) by integer displacement (preserving sub-pixel fractions) */
    lw      t0, 8(sp)                   /* old_sx */
    lw      t1, 12(sp)                  /* old_sy */
    sub     t0, a0, t0                  /* dsx */
    sub     t1, a1, t1                  /* dsy */
    slli    t0, t0, BALL_POS_SHIFT
    slli    t1, t1, BALL_POS_SHIFT
    add     s5, s5, t0
    add     s6, s6, t1
    mv      s9, a0                      /* sx = new_sx */
    mv      s10, a1                     /* sy = new_sy */

    /* Query FEELER_BRUSH at cleared position for smoothed surface normal */
    lw      a0, BALL_CFG_OFF_MASK_FEELER(s1)
    mv      a1, s2
    mv      a2, s3
    mv      a3, s4
    mv      a4, s9
    mv      a5, s10
    call    sprite_fb_repulsion
    beqz    a0, .Lbsf_use_pen_norm
    or      t0, a1, a2
    beqz    t0, .Lbsf_use_pen_norm
    mv      a0, a1
    mv      a1, a2
    j       .Lbsf_norm_bounce

.Lbsf_use_pen_norm:
    lw      a0, 16(sp)                  /* pen_rx */
    lw      a1, 20(sp)                  /* pen_ry */

.Lbsf_norm_bounce:
    call    ball_normalize_q8           /* a0=nx, a1=ny (Q1.8) */
    sw      a0, BALL_OFF_LAST_NX(s0)
    sw      a1, BALL_OFF_LAST_NY(s0)

    /* Compute inward normal velocity v_n = (vx*nx + vy*ny) >> 8 */
    mul     t0, s7, a0
    mul     t1, s8, a1
    add     t0, t0, t1
    srai    t0, t0, 8                   /* v_n */
    bgez    t0, .Lbsf_ground_check      /* moving away -> no impulse */

    /* Decompose v into normal (vnx, vny) and tangential (vtx, vty) */
    mul     t1, t0, a0
    srai    t1, t1, 8                   /* vnx */
    mul     t2, t0, a1
    srai    t2, t2, 8                   /* vny */
    sub     t3, s7, t1                  /* vtx */
    sub     t4, s8, t2                  /* vty */

    /* Check restitution threshold: if (-v_n) > cfg->v_bounce_min -> bounce */
    neg     t5, t0                      /* -v_n > 0 */
    lw      t6, BALL_CFG_OFF_V_BOUNCE_MIN(s1)
    ble     t5, t6, .Lbsf_cancel_only

    /* Record peak bounce impact speed for caller (e.g. audio bip) */
    lw      s11, 32(sp)
    ble     t5, s11, 1f
    sw      t5, 32(sp)
1:
    /* Reflect normal component and damp tangential component */
    lw      t6, BALL_CFG_OFF_RESTITUTION_Q8(s1)
    mul     t5, t5, t6
    srai    t5, t5, 8                   /* v_n_ref = (-v_n * e) >> 8 */

    lw      t6, BALL_CFG_OFF_IMPACT_TANG_Q8(s1)
    li      s11, 256
    mul     t3, t3, t6
    div     t3, t3, s11                 /* vtx' = vtx * IMPACT_TANG / 256 */
    mul     t4, t4, t6
    div     t4, t4, s11                 /* vty' = vty * IMPACT_TANG / 256 */

    mul     t1, t5, a0
    srai    t1, t1, 8                   /* v_n_ref * nx */
    mul     t2, t5, a1
    srai    t2, t2, 8                   /* v_n_ref * ny */
    add     s7, t3, t1
    add     s8, t4, t2
    j       .Lbsf_ground_check

.Lbsf_cancel_only:
    mv      s7, t3
    mv      s8, t4

    /* 3. Grounded check (GROUND_BRUSH, 1 px halo) */
.Lbsf_ground_check:
    lw      a0, BALL_CFG_OFF_MASK_GROUND(s1)
    mv      a1, s2
    mv      a2, s3
    mv      a3, s4
    mv      a4, s9
    mv      a5, s10
    call    sprite_fb_repulsion
    bnez    a0, .Lbsf_is_grounded

    sw      zero, 28(sp)                /* grounded = 0 */
    j       .Lbsf_sub_next

.Lbsf_is_grounded:
    li      t0, 1
    sw      t0, 28(sp)                  /* grounded = 1 */
    sw      a1, 16(sp)                  /* grx */
    sw      a2, 20(sp)                  /* gry */

    /* Query FEELER_BRUSH for smoothed slope/valley normal */
    lw      a0, BALL_CFG_OFF_MASK_FEELER(s1)
    mv      a1, s2
    mv      a2, s3
    mv      a3, s4
    mv      a4, s9
    mv      a5, s10
    call    sprite_fb_repulsion
    beqz    a0, .Lbsf_use_ground_norm
    or      t0, a1, a2
    beqz    t0, .Lbsf_use_ground_norm
    mv      a0, a1
    mv      a1, a2
    j       .Lbsf_norm_ground

.Lbsf_use_ground_norm:
    lw      a0, 16(sp)                  /* grx */
    lw      a1, 20(sp)                  /* gry */
    or      t0, a0, a1
    beqz    t0, .Lbsf_sub_next          /* symmetric pinch -> skip cancel */

.Lbsf_norm_ground:
    call    ball_normalize_q8           /* a0=nx, a1=ny */
    sw      a0, BALL_OFF_LAST_NX(s0)
    sw      a1, BALL_OFF_LAST_NY(s0)

    /* Cancel inward normal velocity only when below bounce threshold;
     * faster impacts must reach BALL_BRUSH on the next substep to bounce. */
    mul     t0, s7, a0
    mul     t1, s8, a1
    add     t0, t0, t1
    srai    t0, t0, 8                   /* v_n */
    bgez    t0, .Lbsf_sub_next
    neg     t3, t0                      /* -v_n > 0 */
    lw      t4, BALL_CFG_OFF_V_BOUNCE_MIN(s1)
    ble     t3, t4, 1f
    sw      zero, 28(sp)                /* fast approach -> not grounded yet */
    j       .Lbsf_sub_next
1:
    mul     t1, t0, a0
    srai    t1, t1, 8
    mul     t2, t0, a1
    srai    t2, t2, 8
    sub     s7, s7, t1
    sub     s8, s8, t2

.Lbsf_sub_next:
    lw      t0, 24(sp)
    addi    t0, t0, -1
    sw      t0, 24(sp)
    bnez    t0, .Lbsf_sub_loop

    /* 4. Per-frame rolling drag & dual sleep hysteresis */
    lw      t5, 28(sp)                  /* t5 = grounded (kept across 4a/4b) */
    sw      t5, BALL_OFF_GROUNDED(s0)
    beqz    t5, .Lbsf_skip_drag

    /* Rolling drag once per frame when grounded (truncates cleanly toward 0) */
    lw      t1, BALL_CFG_OFF_ROLL_DRAG_Q8(s1)
    li      t2, 256
    mul     s7, s7, t1
    div     s7, s7, t2
    mul     s8, s8, t1
    div     s8, s8, t2

.Lbsf_skip_drag:
    /* Compute v2 = vx^2 + vy^2 (kept in t0 for both sleep checks) */
    mul     t1, s7, s7
    mul     t2, s8, s8
    add     t0, t1, t2

    /* 4a. Fast flat-floor / gentle-slope sleep (static friction cone) */
    beqz    t5, .Lbsf_reset_cone_sleep
    li      t2, BALL_V_STOP_SQ
    bgeu    t0, t2, .Lbsf_reset_cone_sleep

    lw      t1, BALL_OFF_LAST_NX(s0)
    lw      t2, BALL_OFF_LAST_NY(s0)
    bgez    t2, .Lbsf_reset_cone_sleep  /* not supported from below */
    bgez    t1, 1f
    neg     t1, t1                      /* |nx| */
1:
    neg     t2, t2                      /* -ny > 0 */
    slli    t1, t1, 8                   /* |nx| * 256 */
    li      t3, BALL_MU_S_Q8
    mul     t2, t2, t3                  /* MU_S_Q8 * (-ny) */
    bge     t1, t2, .Lbsf_reset_cone_sleep

    lw      t1, BALL_OFF_SLEEP_CNT(s0)
    addi    t1, t1, 1
    sw      t1, BALL_OFF_SLEEP_CNT(s0)
    li      t2, BALL_SLEEP_FRAMES
    bge     t1, t2, .Lbsf_enter_sleep
    j       .Lbsf_check_still_sleep

.Lbsf_reset_cone_sleep:
    sw      zero, BALL_OFF_SLEEP_CNT(s0)

    /* 4b. Displacement-windowed sleep (handles wedged / micro-hopping crevices).
     *     Runs every frame so 1-px micro-hop `grounded==0` flickers do not
     *     reset `still_cnt`, but only enters sleep when `grounded != 0`. */
.Lbsf_check_still_sleep:
    addi    t1, s5, BALL_POS_HALF
    srai    t1, t1, BALL_POS_SHIFT      /* cx */
    addi    t2, s6, BALL_POS_HALF
    srai    t2, t2, BALL_POS_SHIFT      /* cy */

    li      t3, BALL_V_STILL_SQ
    bgeu    t0, t3, .Lbsf_reset_still

    lw      t3, BALL_OFF_ANCHOR_X(s0)
    sub     t3, t1, t3
    bgez    t3, 2f
    neg     t3, t3
2:
    li      t4, BALL_STILL_RADIUS
    bgt     t3, t4, .Lbsf_reset_still

    lw      t3, BALL_OFF_ANCHOR_Y(s0)
    sub     t3, t2, t3
    bgez    t3, 3f
    neg     t3, t3
3:
    bgt     t3, t4, .Lbsf_reset_still

    lw      t3, BALL_OFF_STILL_CNT(s0)
    addi    t3, t3, 1
    sw      t3, BALL_OFF_STILL_CNT(s0)
    li      t4, BALL_STILL_FRAMES
    blt     t3, t4, .Lbsf_store_state
    beqz    t5, .Lbsf_store_state       /* wait for grounded frame to sleep */

.Lbsf_enter_sleep:
    li      s7, 0
    li      s8, 0
    li      t1, 1
    sw      t1, BALL_OFF_SLEEPING(s0)
    j       .Lbsf_store_state

.Lbsf_reset_still:
    sw      t1, BALL_OFF_ANCHOR_X(s0)
    sw      t2, BALL_OFF_ANCHOR_Y(s0)
    sw      zero, BALL_OFF_STILL_CNT(s0)

.Lbsf_store_state:
    sw      s5, BALL_OFF_FX(s0)
    sw      s6, BALL_OFF_FY(s0)
    sw      s7, BALL_OFF_VX(s0)
    sw      s8, BALL_OFF_VY(s0)

.Lbsf_ret:
    lw      a0, 32(sp)                  /* return max_impact */
    lw      s11, 44(sp)
    lw      s10, 48(sp)
    lw      s9, 52(sp)
    lw      s8, 56(sp)
    lw      s7, 60(sp)
    lw      s6, 64(sp)
    lw      s5, 68(sp)
    lw      s4, 72(sp)
    lw      s3, 76(sp)
    lw      s2, 80(sp)
    lw      s1, 84(sp)
    lw      s0, 88(sp)
    lw      ra, 92(sp)
    addi    sp, sp, 96
    ret
.size ball_step_frame, . - ball_step_frame
