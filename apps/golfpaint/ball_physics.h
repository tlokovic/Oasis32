/*
 * ============================================================================
 * Oasis32 GolfPaint — Phase 2 Ball Physics Header (`ball_physics.h`)
 * ============================================================================
 * Pure #define header usable from RISC-V `.S` assembly.
 *
 * Fixed-point conventions:
 *   - Position (fx, fy): Q21.11 signed (2048 = 1 px), representing ball center.
 *     Integer center cx = (fx + 1024) >> 11; sprite top-left sx = cx - 8.
 *   - Velocity (vx, vy): Q24.8 signed (256 = 1 px/frame = 60 px/s).
 *     With BALL_N_SUB = 8 substeps/frame, each substep advances `fx += vx`
 *     with zero shift and zero low-speed truncation (8 * 256 = 2048).
 *   - Unit normal (nx, ny): Q1.8 signed (-256..+256, 256 = 1.0).
 *
 * Public functions (in `ball_physics.S`, RV32IMAC, zero BIOS/video deps):
 *   - ball_init(a0=state, a1=cx, a2=cy)
 *   - ball_hit(a0=state, a1=target_x, a2=target_y) -> a0=hit_speed (0..BALL_V_MAX)
 *   - ball_depenetrate(a0=ball_mask, a1=fb, a2=w, a3=h,
 *                      a4=sx, a5=sy, a6=rx, a7=ry)
 *       -> a0=new_sx, a1=new_sy, a2=cleared (1=clear, 0=stuck/cap)
 *   - ball_step_frame(a0=state, a1=cfg, a2=fb, a3=w, a4=h)
 *       -> a0=max_bounce_impact (0 if no bounce, else -v_n > cfg->v_bounce_min)
 *
 * Reference: disks/golfpaint/README.md §5
 * ============================================================================
 */

#ifndef OASIS32_BALL_PHYSICS_H
#define OASIS32_BALL_PHYSICS_H

/* ----------------------------------------------------------------------------
 * Ball State Struct (`ball_state`, 36 bytes, 4-byte aligned)
 * ---------------------------------------------------------------------------- */
#define BALL_OFF_FX             0       /* int32_t: Q21.11 center X */
#define BALL_OFF_FY             4       /* int32_t: Q21.11 center Y */
#define BALL_OFF_VX             8       /* int32_t: Q24.8 velocity X */
#define BALL_OFF_VY             12      /* int32_t: Q24.8 velocity Y */
#define BALL_OFF_GROUNDED       16      /* int32_t: 0=air, 1=grounded */
#define BALL_OFF_SLEEPING       20      /* int32_t: 0=awake, 1=sleeping */
#define BALL_OFF_SLEEP_CNT      24      /* int32_t: consecutive settle frames */
#define BALL_OFF_LAST_NX        28      /* int32_t: Q1.8 surface normal X */
#define BALL_OFF_LAST_NY        32      /* int32_t: Q1.8 surface normal Y */
#define BALL_OFF_ANCHOR_X       36      /* int32_t: integer px sleep anchor X */
#define BALL_OFF_ANCHOR_Y       40      /* int32_t: integer px sleep anchor Y */
#define BALL_OFF_STILL_CNT      44      /* int32_t: frames inside 3x3 anchor box */
#define BALL_STATE_SIZE         48

/* ----------------------------------------------------------------------------
 * Physics Configuration Struct (`ball_cfg`, 28 bytes, 4-byte aligned)
 *   Passed in `a1` to `ball_step_frame`. Lets callers supply custom 16x16
 *   collision masks and tune bounce/drag parameters without breaking unit tests.
 * ---------------------------------------------------------------------------- */
#define BALL_CFG_OFF_MASK_BALL      0   /* const uint16_t*: hard contact mask */
#define BALL_CFG_OFF_MASK_GROUND    4   /* const uint16_t*: 1-px grounded mask */
#define BALL_CFG_OFF_MASK_FEELER    8   /* const uint16_t*: smoothed normal mask */
#define BALL_CFG_OFF_RESTITUTION_Q8 12  /* int32_t: Q0.8 bounce restitution */
#define BALL_CFG_OFF_V_BOUNCE_MIN   16  /* int32_t: Q24.8 min bounce speed */
#define BALL_CFG_OFF_IMPACT_TANG_Q8 20  /* int32_t: Q0.8 tangential retention */
#define BALL_CFG_OFF_ROLL_DRAG_Q8   24  /* int32_t: Q0.8 per-frame rolling drag */
#define BALL_CFG_SIZE               28

/* 16x16 sensor mask hotspot: top-left sx = cx - 8, sy = cy - 8 */
#define BALL_HOTSPOT            8

/* ----------------------------------------------------------------------------
 * Fixed-Point & Substepping Constants
 * ---------------------------------------------------------------------------- */
#define BALL_N_SUB              8       /* substeps per 60 Hz frame */
#define BALL_POS_SHIFT          11      /* Q21.11: 2048 = 1 px */
#define BALL_POS_HALF           1024    /* 0.5 px rounding bias */
#define BALL_VEL_SHIFT          8       /* Q24.8: 256 = 1 px/frame */

/* ----------------------------------------------------------------------------
 * Tunable Physics Parameters
 * ---------------------------------------------------------------------------- */
#define BALL_G_SUB              4       /* 32 Q24.8/frame = 0.125 px/frame^2 (~450 px/s^2) */
#define BALL_V_MAX              4096    /* 16 px/frame = 2 px/substep (960 px/s) */
#define BALL_V_MAX_SQ           16777216 /* 4096 * 4096 */
#define BALL_HIT_SCALE          16      /* v = (target - ball) * 16 (256 px -> V_MAX) */

#define BALL_RESTITUTION_Q8     102     /* e ~= 0.4 bounce restitution */
#define BALL_V_BOUNCE_MIN       192     /* 0.75 px/frame minimum bounce speed */
#define BALL_IMPACT_TANG_Q8     230     /* ~= 0.90 tangential retention on bounce */
#define BALL_ROLL_DRAG_Q8       248     /* ~= 0.969 per-frame rolling drag */

#define BALL_V_STOP             48      /* ~0.19 px/frame sleep velocity threshold */
#define BALL_V_STOP_SQ          2304    /* 48 * 48 */
#define BALL_MU_S_Q8            64      /* 0.25 static friction cone (~14 deg) */
#define BALL_SLEEP_FRAMES       12      /* consecutive frames before sleep */
#define BALL_V_STILL_SQ         16384   /* 128 * 128 (0.5 px/frame) crevice cap */
#define BALL_STILL_RADIUS       1       /* 3x3 pixel anchor box (|dx|,|dy| <= 1) */
#define BALL_STILL_FRAMES       24      /* 0.4 s in 3x3 box -> crevice sleep */
#define BALL_MAX_DEPEN_STEPS    8       /* max Bresenham depenetration steps */

#endif /* OASIS32_BALL_PHYSICS_H */
