/*
 * ============================================================================
 * Oasis32 Random Drawing Demo (`disks/drawrand`, boot image)
 * ============================================================================
 * Exercises `oasis32_draw` and `oasis32_rand` by continuously drawing random
 * pixels, lines, filled rectangles, and filled triangles with screen-aligned
 * CP437 glyph patterns and off-screen clipping.
 *
 * Controls:
 *   - ESC : reboot system (`BIOS_SYS_REBOOT`)
 *   - v   : toggle VSYNC wait on/off (default: on)
 *   - s   : toggle slow/fast speed (default: fast)
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"
#include "draw.h"
#include "rand.h"

/* Tunable delay (microseconds) between shapes when slow mode is enabled */
#define DRAWRAND_SLOW_DELAY_US      250000

/* Coordinate ranges (half-open [lo, hi)) */
#define SHAPE_X_MIN                 (-100)
#define SHAPE_X_MAX                 740
#define SHAPE_Y_MIN                 (-100)
#define SHAPE_Y_MAX                 580

#define PIXEL_X_MIN                 (-10)
#define PIXEL_X_MAX                 650
#define PIXEL_Y_MIN                 (-10)
#define PIXEL_Y_MAX                 490

#define LINE_W_MIN                  1
#define LINE_W_MAX                  20

#define NUM_PATTERNS                7

/* ============================================================================
 * Entry Point
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    j       drawrand_main
.size _start, . - _start

/* ============================================================================
 * Main Program
 * ============================================================================ */
.section .text

drawrand_main:
    /* 1. Zero `.bss` */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    /* 2. Clear 640x480 framebuffer & 80x60 text overlay, hide cursor */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
.Lfb_clr:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lfb_clr

    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    /* 3. Print centered header (row 1) and footer (row 58) */
    li      a0, 30                      /* (80 - 19) / 2 */
    li      a1, 1
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_title
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, 13                      /* (80 - 53) / 2 */
    li      a1, 58
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_footer
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* 4. Initialize draw_ctx and seed PRNG from monotonic microsecond clock */
    la      s0, g_draw_ctx
    li      t0, VIDEO_FRAMEBUF_BASE
    sw      t0, DRAW_CTX_OFF_FB(s0)
    li      t0, VIDEO_FONT_RAM_BASE
    sw      t0, DRAW_CTX_OFF_FONT(s0)

    la      s1, g_rng_state
    li      a7, BIOS_TIME_US
    ecall                               /* a0 = us_lo */
    mv      a1, a0
    mv      a0, s1
    call    rand_seed

    /* Flush any stale keypresses before entering main loop */
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

    /* Default modes: s2 = vsync_on (1), s3 = slow_mode (0) */
    li      s2, 1
    li      s3, 0

    /* ------------------------------------------------------------------------
     * Main Render Loop
     *   s0 = &g_draw_ctx, s1 = &g_rng_state
     *   s2 = vsync_on (0|1), s3 = slow_mode (0|1)
     * ------------------------------------------------------------------------ */
.Lmain_loop:
    call    poll_keys

    /* Optional slow-mode delay (responsive to ESC / v / s during wait) */
    beqz    s3, .Lcheck_vsync
    li      a7, BIOS_TIME_US
    ecall
    mv      s4, a0                      /* start_us */
.Lslow_wait:
    call    poll_keys
    beqz    s3, .Lcheck_vsync           /* user toggled back to fast */
    li      a7, BIOS_TIME_US
    ecall
    sub     t0, a0, s4                  /* elapsed_us (wrap-safe mod 2^32) */
    li      t1, DRAWRAND_SLOW_DELAY_US
    bltu    t0, t1, .Lslow_wait

.Lcheck_vsync:
    beqz    s2, .Ldraw_shape
    li      a7, BIOS_VIDEO_WAIT_VSYNC
    ecall

.Ldraw_shape:
    /* Pick shape type in [0, 4): 0=pixel, 1=line, 2=rect, 3=tri */
    mv      a0, s1
    li      a1, 0
    li      a2, 4
    call    rand_range
    beqz    a0, .Ldo_pixel
    li      t0, 1
    beq     a0, t0, .Ldo_line
    li      t0, 2
    beq     a0, t0, .Ldo_rect
    j       .Ldo_tri

    /* ---- Case 0: Random Pixel in [-10, 650) x [-10, 490) ---- */
.Ldo_pixel:
    mv      a0, s1; li a1, PIXEL_X_MIN; li a2, PIXEL_X_MAX
    call    rand_range
    mv      s4, a0                      /* x */
    mv      a0, s1; li a1, PIXEL_Y_MIN; li a2, PIXEL_Y_MAX
    call    rand_range
    mv      s5, a0                      /* y */
    mv      a0, s1; li a1, 0; li a2, 2
    call    rand_range
    mv      a3, a0                      /* on (0|1) */
    mv      a0, s0
    mv      a1, s4
    mv      a2, s5
    call    draw_pixel
    j       .Lmain_loop

    /* ---- Case 1: Random Line, width in [1, 8), random pattern ---- */
.Ldo_line:
    call    pick_shape_xy
    mv      s4, a0                      /* x1 */
    mv      s5, a1                      /* y1 */
    call    pick_shape_xy
    mv      s6, a0                      /* x2 */
    mv      s7, a1                      /* y2 */
    mv      a0, s1; li a1, LINE_W_MIN; li a2, LINE_W_MAX
    call    rand_range
    mv      s8, a0                      /* width */
    call    pick_pattern
    mv      a6, a0                      /* glyph */
    mv      a0, s0
    mv      a1, s4
    mv      a2, s5
    mv      a3, s6
    mv      a4, s7
    mv      a5, s8
    call    draw_line
    j       .Lmain_loop

    /* ---- Case 2: Random Filled Rect with extents in [-100, 740) x [-100, 580) ---- */
.Ldo_rect:
    call    pick_shape_xy
    mv      s4, a0                      /* x1 */
    mv      s5, a1                      /* y1 */
    call    pick_shape_xy
    mv      s6, a0                      /* x2 */
    mv      s7, a1                      /* y2 */

    /* Normalize [x, x+w) and [y, y+h) so both corners stay in range and w,h >= 1 */
    ble     s4, s6, .Lrect_x_ok
    mv      t0, s4; mv s4, s6; mv s6, t0
.Lrect_x_ok:
    sub     s6, s6, s4
    addi    s6, s6, 1                   /* w = (x2 - x1) + 1 */

    ble     s5, s7, .Lrect_y_ok
    mv      t0, s5; mv s5, s7; mv s7, t0
.Lrect_y_ok:
    sub     s7, s7, s5
    addi    s7, s7, 1                   /* h = (y2 - y1) + 1 */

    call    pick_pattern
    mv      a5, a0                      /* glyph */
    mv      a0, s0
    mv      a1, s4                      /* x */
    mv      a2, s5                      /* y */
    mv      a3, s6                      /* w */
    mv      a4, s7                      /* h */
    call    draw_rectfill
    j       .Lmain_loop

    /* ---- Case 3: Random Filled Triangle ---- */
.Ldo_tri:
    call    pick_shape_xy
    mv      s4, a0                      /* x1 */
    mv      s5, a1                      /* y1 */
    call    pick_shape_xy
    mv      s6, a0                      /* x2 */
    mv      s7, a1                      /* y2 */
    call    pick_shape_xy
    mv      s8, a0                      /* x3 */
    mv      s9, a1                      /* y3 */
    call    pick_pattern
    mv      a7, a0                      /* glyph */
    mv      a0, s0
    mv      a1, s4
    mv      a2, s5
    mv      a3, s6
    mv      a4, s7
    mv      a5, s8
    mv      a6, s9
    call    draw_trifill
    j       .Lmain_loop

/* ============================================================================
 * Helper: pick_shape_xy() -> a0 = x in [-100, 740), a1 = y in [-100, 580)
 *   Uses s1 = &g_rng_state.
 * ============================================================================ */
pick_shape_xy:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s10, 8(sp)

    mv      a0, s1; li a1, SHAPE_X_MIN; li a2, SHAPE_X_MAX
    call    rand_range
    mv      s10, a0

    mv      a0, s1; li a1, SHAPE_Y_MIN; li a2, SHAPE_Y_MAX
    call    rand_range
    mv      a1, a0
    mv      a0, s10

    lw      s10, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Helper: pick_pattern() -> a0 = glyph from {0x00, 0xDB, 0xB0, 0xB1, 0xB2}
 *   Uses s1 = &g_rng_state.
 * ============================================================================ */
pick_pattern:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    mv      a0, s1; li a1, 0; li a2, NUM_PATTERNS
    call    rand_range
    la      t0, pat_table
    add     t0, t0, a0
    lbu     a0, 0(t0)

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Helper: poll_keys()
 *   Drains keyboard FIFO; handles ESC (reboot), 'v' (toggle s2), 's' (toggle s3).
 * ============================================================================ */
poll_keys:
.Lpk_loop:
    li      a7, BIOS_KEYBOARD_TRY_READ
    ecall
    bltz    a0, .Lpk_done               /* ERR_EMPTY */

    /* Only act on fresh key-down events (DOWN=1, REPEAT=0) */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t1, a0, t0
    beqz    t1, .Lpk_loop
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t1, a0, t0
    bnez    t1, .Lpk_loop

    andi    t0, a0, KEY_EVENT_CODE_MASK
    li      t1, KEY_ESC
    beq     t0, t1, .Lpk_reboot
    li      t1, KEY_V
    beq     t0, t1, .Lpk_vsync
    li      t1, KEY_S
    beq     t0, t1, .Lpk_speed
    j       .Lpk_loop

.Lpk_vsync:
    xori    s2, s2, 1
    j       .Lpk_loop

.Lpk_speed:
    xori    s3, s3, 1
    j       .Lpk_loop

.Lpk_reboot:
    li      a7, BIOS_SYS_REBOOT
    ecall
.Lpk_halt:
    j       .Lpk_halt

.Lpk_done:
    ret

/* ============================================================================
 * Read-Only Data & BSS
 * ============================================================================ */
.section .rodata
pat_table:
    .byte   DRAW_GLYPH_BLACK            /* 0x00 */
    .byte   DRAW_GLYPH_WHITE            /* 0xDB */
    .byte   DRAW_GLYPH_DITHER25         /* 0xB0 */
    .byte   DRAW_GLYPH_DITHER50         /* 0xB1 */
    .byte   DRAW_GLYPH_DITHER75         /* 0xB2 */
    .byte   0x01                        /* SMILEY */
    .byte   0x07                        /* BULLET */

str_title:
    .asciz  "Random drawing test"
str_footer:
    .asciz  "ESC to quit, `v` to toggle VSYNC, `s` to toggle speed"

.section .bss
    .balign 4
g_draw_ctx:
    .space  DRAW_CTX_SIZE
    .balign 4
g_rng_state:
    .space  RAND_STATE_SIZE
