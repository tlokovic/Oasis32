/*
 * ============================================================================
 * Oasis32 Disk Demo — GolfPaint (golfpaint)
 * ============================================================================
 * Interactive 1bpp terrain painter + substepped 2D ball physics sandbox,
 * adapted from `disks/paint_demo/paint_demo.S` using strictly the public
 * Oasis32 BIOS/DOS ABIs (`include/abi/`), `oasis32_draw`, and `oasis32_strings`:
 *   - 8 even-sized symmetric circular 16x16 brush/probe patterns (2x2..16x16)
 *     centered at (7.5, 7.5), matching the `15*N - 2*sum` repulsion invariant.
 *   - All Pencil/Eraser drawing modifies a 38,400-byte `.bss` backing store;
 *     `sprite_fb_repulsion` and `ball_physics` query the backing store so the
 *     transient vector overlay never interferes with collision sensing.
 *   - Per frame: step ball physics (`ball_step_frame`), update Sprite 1, query
 *     cursor `sprite_fb_repulsion`, and compute normalized 48 px vector
 *     endpoints before VSYNC; after `BIOS_VIDEO_WAIT_VSYNC`, blit the backing
 *     store to `VIDEO_FRAMEBUF_BASE`, draw the width-1 white vector line via
 *     `lib/draw`, and update the non-destructive dual HUD.
 *
 * Reference: disks/golfpaint/README.md
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"
#ifdef GOLFPAINT_DOS_EXE
#include "dos_abi.h"
#endif
#include "draw.h"
#include "strings.h"
#include "ball_physics.h"

#define BRUSH_COUNT             8
#define BRUSH_DEFAULT           5           /* 12x12 circle (matches Phase 2 ball) */
#define BRUSH_HOTSPOT           8           /* sx = cur_x - 8, sy = cur_y - 8 */

#define VEC_LENGTH              48          /* Normalized repulsion vector length (px) */

/* Configurable Piezo Audio Bip Parameters */
#define BIP_DURATION_MS         20          /* Bip length in milliseconds */
#define BIP_DURATION_US         (BIP_DURATION_MS * 1000)
#define BIP_HIT_FREQ_MIN        300         /* Hz for softest 'H' hit */
#define BIP_HIT_FREQ_MAX        1100        /* Hz for full-power (V_MAX) 'H' hit */
#define BIP_BOUNCE_FREQ_MIN     220         /* Hz for softest bounce (> V_BOUNCE_MIN) */
#define BIP_BOUNCE_FREQ_MAX     880         /* Hz for hardest bounce (V_MAX) */

#define TOOL_PENCIL             0
#define TOOL_ERASER             1

/* Configurable HUD & Help Screen positions (80x60 text grid) */
#define TITLE_COL               31          /* Centered "Oasis32 GolfPaint" (17 chars) */
#define TITLE_ROW               2

#define LABEL_COL               2           /* Active tool ("Pencil" / "Eraser") */
#define LABEL_ROW               58

#define STROKES_COL             34          /* Centered "Strokes: N" on row 58 */
#define STROKES_ROW             58

#define HUD_COL                 17          /* Centered probe/ball HUD (45 chars) */
#define HUD_ROW                 56          /* Two lines above Strokes when shown */

#define HELP_HINT_COL           68          /* Bottom-right "F1 for help" */
#define HELP_HINT_ROW           58

#define HELP_TEXT_COL           2           /* Multiline help screen origin */
#define HELP_TEXT_ROW           2

#define VIDEO_CTRL_NORMAL       VIDEO_CTRL_LATCH_OAM_BIT
#define VIDEO_CTRL_HELP_ONLY    (VIDEO_CTRL_LATCH_OAM_BIT | VIDEO_CTRL_DISABLE_BITMAP_BIT | VIDEO_CTRL_DISABLE_SPRITES_BEHIND_BIT | VIDEO_CTRL_DISABLE_SPRITES_FRONT_BIT)

/* Assemble-time 16-pixel ASCII-art brush row encoder (char 0 -> bit 0 LSB):
 *   '#' = set bit (1)
 *   '.' = clear bit (0) */
.macro brush_row str
    .set _b_val, 0
    .set _b_bit, 1
    .irpc _c, "\str"
        .ifc "\_c", "#"
            .set _b_val, _b_val | _b_bit
        .endif
        .set _b_bit, _b_bit << 1
    .endr
    .hword _b_val
.endm

/* ============================================================================
 * Disk Entry Point (_start)
 * ============================================================================
 * Main-loop callee-saved register assignments:
 *   s0 = cur_x       (0..639)
 *   s1 = cur_y       (0..479)
 *   s2 = brush_idx   (0..BRUSH_COUNT-1)
 *   s3 = tool_mode   (TOOL_PENCIL=0, TOOL_ERASER=1)
 *   s4 = left_down   (0=released, 1=held)
 *   s5 = last_draw_x (previous stroke endpoint X while left_down)
 *   s6 = last_draw_y (previous stroke endpoint Y while left_down)
 *   s7 = count       (last frame's overlap pixel count)
 *   s8 = rx          (last frame's repulsion X)
 *   s9 = ry          (last frame's repulsion Y)
 *   s10 = vec_x2     (normalized vector endpoint X)
 *   s11 = vec_y2     (normalized vector endpoint Y; has_vec tracked via flag)
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type _start, @function

_start:
#ifdef GOLFPAINT_DOS_EXE
    /* Preserve caller registers (returning DOS executable) and disable DOS UI */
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

    li      a0, 0
    li      a7, DOS_SET_GUI_ENABLED
    ecall
#endif

    /* 0. Zero `.bss` (`[__bss_start, __bss_end)` — includes `backing_fb`) */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    /* Invalidate HUD cache so first frame always renders telemetry */
    la      t0, hud_last_cnt
    li      t1, -1
    sw      t1, 0(t0)

    /* 1. Initialize backing store with 2 px border and clear live framebuffer */
    call    clear_backing_with_border

    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
.Lclear_fb:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lclear_fb

    /* 2. Disable all 16 hardware sprite OAM slots */
    li      t0, VIDEO_SPRITE_OAM_BASE
    li      t1, VIDEO_SPRITE_OAM_BASE + VIDEO_SPRITE_OAM_SIZE
.Lclear_oam:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lclear_oam

    /* 3. Enable all display layers with VBLANK-latched OAM */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_NORMAL
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    /* 4. Load 8 even-sized circular brush patterns into SPRITE_PAT[0..7] */
    call    init_brush_patterns

    /* 5. Clear text overlay and hide blinking hardware cursor */
    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    /* 6. Flush stale input events and query initial screen-space position */
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall
    li      a7, BIOS_MOUSE_STATE
    ecall

    mv      s0, a1                          /* cur_x */
    mv      s1, a2                          /* cur_y */
    li      s2, BRUSH_DEFAULT               /* 12x12 circle */
    li      s3, TOOL_PENCIL                 /* default to Pencil */
    li      s4, 0                           /* left button not yet pressed */
    mv      s5, s0
    mv      s6, s1

    mv      a0, s3
    call    draw_normal_overlay

    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    call    update_cursor_sprite

    /* 7. Spawn physics ball at screen center (320, 240) */
    la      a0, ball_state
    li      a1, VIDEO_WIDTH / 2
    li      a2, VIDEO_HEIGHT / 2
    call    ball_init
    call    update_ball_sprite

/* ============================================================================
 * Main 60 Hz Interactive Probe Loop
 * ============================================================================ */
main_loop:
    /* 1. Drain all queued keyboard events (ESC = reboot, F1 = help, BS = clear) */
.Lpoll_kbd:
    li      a7, BIOS_KEYBOARD_TRY_READ
    ecall
    bltz    a0, .Lpoll_pos

    /* Process only fresh key presses (ignore releases and typematic repeats) */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, .Lpoll_kbd
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    bnez    t0, .Lpoll_kbd

    andi    t1, a0, KEY_EVENT_CODE_MASK     /* keycode */
    li      t2, KEY_ESC
    bne     t1, t2, .Lkbd_check_clear
#ifdef GOLFPAINT_DOS_EXE
    j       .Lgolfpaint_exit
#else
    li      a7, BIOS_SYS_REBOOT
    ecall
#endif

.Lkbd_check_clear:
    li      t2, KEY_BACKSPACE
    bne     t1, t2, .Lkbd_check_help
    call    clear_backing_with_border
    la      t0, has_last_draw
    sw      zero, 0(t0)
    j       .Lpoll_kbd

.Lkbd_check_help:
    li      t2, KEY_F1
    bne     t1, t2, .Lkbd_check_drop

    /* Show help screen, then refresh mouse position with stroke inactive */
    call    bip_stop
    mv      a0, s3
    call    show_help_screen
    li      a7, BIOS_MOUSE_STATE
    ecall
    mv      s0, a1
    mv      s1, a2
    li      s4, 0
    la      t0, hud_last_cnt
    li      t1, -1
    sw      t1, 0(t0)                       /* force HUD redraw */
    j       .Lframe_compute

.Lkbd_check_drop:
    li      t2, KEY_D
    bne     t1, t2, .Lkbd_check_hit
    la      a0, ball_state
    mv      a1, s0
    mv      a2, s1
    call    ball_init
    la      t0, strokes_count
    sw      zero, 0(t0)
    call    draw_strokes_label
    j       .Lpoll_kbd

.Lkbd_check_hit:
    li      t2, KEY_H
    bne     t1, t2, .Lkbd_check_probe
    la      a0, ball_state
    mv      a1, s0
    mv      a2, s1
    call    ball_hit                        /* a0 = hit_speed (0..BALL_V_MAX) */
    beqz    a0, .Lhit_skip_bip
    /* freq = BIP_HIT_FREQ_MIN + speed * (MAX - MIN) / BALL_V_MAX */
    li      t0, (BIP_HIT_FREQ_MAX - BIP_HIT_FREQ_MIN)
    mul     a0, a0, t0
    li      t0, BALL_V_MAX
    divu    a0, a0, t0
    addi    a0, a0, BIP_HIT_FREQ_MIN
    call    bip_start
.Lhit_skip_bip:
    la      t0, strokes_count
    lw      t1, 0(t0)
    addi    t1, t1, 1
    sw      t1, 0(t0)
    call    draw_strokes_label
    j       .Lpoll_kbd

.Lkbd_check_probe:
    li      t2, KEY_P
    bne     t1, t2, .Lpoll_kbd
    la      t0, show_probe_hud
    lw      t1, 0(t0)
    xori    t1, t1, 1
    sw      t1, 0(t0)
    bnez    t1, .Lprobe_show
    call    clear_hud_telemetry
    j       .Lpoll_kbd
.Lprobe_show:
    la      t0, hud_last_cnt
    li      t1, -1
    sw      t1, 0(t0)                       /* force immediate HUD redraw */
    j       .Lpoll_kbd

    /* 2. Drain all queued mouse position & scroll-wheel events */
.Lpoll_pos:
    li      a7, BIOS_MOUSE_POS_TRY_READ
    ecall
    bltz    a0, .Lpoll_btn

    /* a1 = x, a2 = y, a3 = dx, a4 = dy, a5 = signed dwheel */
    mv      s0, a1
    mv      s1, a2

    /* Wheel up (dwheel > 0) increases brush size; wheel down (< 0) decreases */
    beqz    a5, .Lpos_check_draw
    add     s2, s2, a5
    bgez    s2, 1f
    li      s2, 0
1:
    li      t0, BRUSH_COUNT - 1
    ble     s2, t0, .Lpos_check_draw
    mv      s2, t0

.Lpos_check_draw:
    beqz    s4, .Lpoll_pos
    mv      a0, s5
    mv      a1, s6
    mv      a2, s0
    mv      a3, s1
    mv      a4, s2
    mv      a5, s3
    call    draw_brush_line
    mv      s5, s0
    mv      s6, s1
    j       .Lpoll_pos

    /* 3. Drain all queued mouse button transition events */
.Lpoll_btn:
    li      a7, BIOS_MOUSE_BUTTON_TRY_READ
    ecall
    bltz    a0, .Lframe_compute

    /* a0 = btn_event, a1 = x, a2 = y */
    mv      s0, a1
    mv      s1, a2
    andi    t0, a0, MOUSE_EVENT_BTN_MASK
    li      t1, MOUSE_EVENT_DOWN_BIT
    and     t1, a0, t1

    /* Right button press toggles Pencil <-> Eraser */
    andi    t2, t0, MOUSE_BTN_RIGHT
    beqz    t2, .Lcheck_left_btn
    beqz    t1, .Lpoll_btn
    xori    s3, s3, 1
    mv      a0, s3
    call    draw_tool_label
    j       .Lpoll_btn

.Lcheck_left_btn:
    andi    t2, t0, MOUSE_BTN_LEFT
    beqz    t2, .Lpoll_btn
    beqz    t1, .Lleft_up

    /* Left button pressed: Shift-click continues a straight line from last
     * draw/erase point; normal click starts a fresh stroke at click point. */
    li      s4, 1
    la      t0, has_last_draw
    lw      t1, 0(t0)
    beqz    t1, .Lleft_fresh_stamp

    la      a0, kbd_state_buf
    li      a7, BIOS_KEYBOARD_STATE
    ecall                                   /* a1 = KEY_MOD_* bitmask */
    andi    t2, a1, KEY_MOD_LSHIFT
    beqz    t2, .Lleft_fresh_stamp

    /* Shift-click: draw/erase brush along line (last_draw -> cur) */
    mv      a0, s5
    mv      a1, s6
    mv      a2, s0
    mv      a3, s1
    mv      a4, s2
    mv      a5, s3
    call    draw_brush_line
    mv      s5, s0
    mv      s6, s1
    j       .Lpoll_btn

.Lleft_fresh_stamp:
    la      t0, has_last_draw
    li      t1, 1
    sw      t1, 0(t0)
    mv      s5, s0
    mv      s6, s1
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    call    stamp_brush
    j       .Lpoll_btn

.Lleft_up:
    li      s4, 0
    j       .Lpoll_btn

    /* 4. Pre-VSYNC compute: step ball physics + cursor repulsion probe */
.Lframe_compute:
    call    bip_poll

    la      a0, ball_state
    la      a1, ball_masks_tbl
    la      a2, backing_fb
    li      a3, VIDEO_WIDTH
    li      a4, VIDEO_HEIGHT
    call    ball_step_frame                 /* a0 = max bounce impact (or 0) */
    beqz    a0, .Lball_no_bip
    /* Map impact in [BALL_V_BOUNCE_MIN .. BALL_V_MAX] -> [MIN .. MAX] Hz */
    addi    a0, a0, -BALL_V_BOUNCE_MIN
    li      t0, (BALL_V_MAX - BALL_V_BOUNCE_MIN)
    bleu    a0, t0, 1f
    mv      a0, t0
1:
    li      t1, (BIP_BOUNCE_FREQ_MAX - BIP_BOUNCE_FREQ_MIN)
    mul     a0, a0, t1
    divu    a0, a0, t0
    addi    a0, a0, BIP_BOUNCE_FREQ_MIN
    call    bip_start
.Lball_no_bip:
    call    update_ball_sprite

    /* active_mask = brush_bitmaps + (brush_idx << 5) */
    slli    t0, s2, 5
    la      a0, brush_bitmaps
    add     a0, a0, t0
    la      a1, backing_fb
    li      a2, VIDEO_WIDTH
    li      a3, VIDEO_HEIGHT
    addi    a4, s0, -BRUSH_HOTSPOT          /* sx = cur_x - 8 */
    addi    a5, s1, -BRUSH_HOTSPOT          /* sy = cur_y - 8 */
    call    sprite_fb_repulsion

    mv      s7, a0                          /* count */
    mv      s8, a1                          /* rx */
    mv      s9, a2                          /* ry */

    /* Compute normalized 48-px vector endpoint if count > 0 and (rx|ry) != 0 */
    li      t0, 0                           /* has_vec = 0 */
    beqz    s7, .Lvec_store_flag
    or      t1, s8, s9
    beqz    t1, .Lvec_store_flag

    mul     t1, s8, s8
    mul     t2, s9, s9
    add     a0, t1, t2                      /* rx^2 + ry^2 <= 2,097,152 */
    call    draw_isqrt                      /* a0 = mag >= 1 */
    srli    t2, a0, 1                       /* half_mag = mag >> 1 */

    /* dx = round(rx * VEC_LENGTH / mag) */
    li      t3, VEC_LENGTH
    mul     t1, s8, t3
    bltz    t1, 1f
    add     t1, t1, t2
    j       2f
1:
    sub     t1, t1, t2
2:
    div     t1, t1, a0
    add     s10, s0, t1                     /* vec_x2 = cur_x + dx */

    /* dy = round(ry * VEC_LENGTH / mag) */
    mul     t1, s9, t3
    bltz    t1, 3f
    add     t1, t1, t2
    j       4f
3:
    sub     t1, t1, t2
4:
    div     t1, t1, a0
    add     s11, s1, t1                     /* vec_y2 = cur_y + dy */
    li      t0, 1                           /* has_vec = 1 */

.Lvec_store_flag:
    la      t1, frame_has_vec
    sw      t0, 0(t1)

    /* Determine whether to draw transient Shift straight-line guide:
     * active only when not drawing/erasing, a prior draw point exists, and
     * Left Shift is currently held. */
    li      t0, 0
    bnez    s4, .Lguide_store_flag
    la      t1, has_last_draw
    lw      t1, 0(t1)
    beqz    t1, .Lguide_store_flag
    la      a0, kbd_state_buf
    li      a7, BIOS_KEYBOARD_STATE
    ecall                                   /* a1 = KEY_MOD_* */
    andi    t0, a1, KEY_MOD_LSHIFT
.Lguide_store_flag:
    la      t1, frame_has_guide
    sw      t0, 0(t1)

    /* Update VBLANK-latched Sprite 0 cursor before VSYNC */
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    call    update_cursor_sprite

    /* 5. Pace to 60 Hz VSYNC */
    li      a7, BIOS_VIDEO_WAIT_VSYNC
    ecall

    /* 6. Present: fast 4x-unrolled blit of backing_fb -> VIDEO_FRAMEBUF_BASE */
    la      t0, backing_fb
    li      t1, VIDEO_FRAMEBUF_BASE
    li      t2, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
.Lblit_loop:
    lw      t3, 0(t0)
    lw      t4, 4(t0)
    lw      t5, 8(t0)
    lw      t6, 12(t0)
    sw      t3, 0(t1)
    sw      t4, 4(t1)
    sw      t5, 8(t1)
    sw      t6, 12(t1)
    addi    t0, t0, 16
    addi    t1, t1, 16
    bltu    t1, t2, .Lblit_loop

    /* 7. Draw transient repulsion vector line on live framebuffer */
    la      t0, frame_has_vec
    lw      t0, 0(t0)
    beqz    t0, .Lskip_vec_draw
    la      a0, ctx_live_fb
    mv      a1, s0                          /* x1 = cur_x */
    mv      a2, s1                          /* y1 = cur_y */
    mv      a3, s10                         /* x2 = vec_x2 */
    mv      a4, s11                         /* y2 = vec_y2 */
    li      a5, 1                           /* width = 1 */
    li      a6, DRAW_GLYPH_WHITE
    call    draw_line

.Lskip_vec_draw:
    /* 7b. Draw transient 1-px Shift guide line (last_draw -> cur) if active */
    la      t0, frame_has_guide
    lw      t0, 0(t0)
    beqz    t0, .Lskip_guide_draw
    la      a0, ctx_live_fb
    mv      a1, s5                          /* x1 = last_draw_x */
    mv      a2, s6                          /* y1 = last_draw_y */
    mv      a3, s0                          /* x2 = cur_x */
    mv      a4, s1                          /* y2 = cur_y */
    li      a5, 1                           /* width = 1 */
    li      a6, DRAW_GLYPH_WHITE
    call    draw_line

.Lskip_guide_draw:
    /* 8. Update non-destructive HUD telemetry and poll audio bip timer */
    mv      a0, s7
    mv      a1, s8
    mv      a2, s9
    call    draw_hud_telemetry
    call    bip_poll
    j       main_loop

#ifdef GOLFPAINT_DOS_EXE
.Lgolfpaint_exit:
    call    bip_stop
    /* Clear bitmap framebuffer and disable all sprites before returning to DOS */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b

    li      t0, VIDEO_SPRITE_OAM_BASE
    li      t1, VIDEO_SPRITE_OAM_BASE + VIDEO_SPRITE_OAM_SIZE
2:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 2b

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall

    lw      s11, 12(sp)
    lw      s10, 16(sp)
    lw      s9,  20(sp)
    lw      s8,  24(sp)
    lw      s7,  28(sp)
    lw      s6,  32(sp)
    lw      s5,  36(sp)
    lw      s4,  40(sp)
    lw      s3,  44(sp)
    lw      s2,  48(sp)
    lw      s1,  52(sp)
    lw      s0,  56(sp)
    lw      ra,  60(sp)
    addi    sp, sp, 64
    li      a0, 0
    ret
#endif
.size _start, . - _start

/* ============================================================================
 * Non-Blocking Piezo Audio Bip State Machine
 *   - bip_start(a0 = freq_hz): starts tone and records `BIOS_TIME_US` start
 *   - bip_poll(): silences tone once `(now_us - start_us) >= BIP_DURATION_US`
 *   - bip_stop(): immediately silences tone if active
 * ============================================================================ */
.section .text
.type bip_start, @function
bip_start:
    li      a7, BIOS_AUDIO_TONE
    ecall
    li      a7, BIOS_TIME_US
    ecall
    la      t0, bip_start_us
    sw      a0, 0(t0)
    la      t0, bip_active
    li      t1, 1
    sw      t1, 0(t0)
    ret
.size bip_start, . - bip_start

.type bip_stop, @function
bip_stop:
    la      t0, bip_active
    lw      t1, 0(t0)
    beqz    t1, 1f
    sw      zero, 0(t0)
    li      a0, AUDIO_FREQ_OFF
    li      a7, BIOS_AUDIO_TONE
    ecall
1:
    ret
.size bip_stop, . - bip_stop

.type bip_poll, @function
bip_poll:
    la      t0, bip_active
    lw      t1, 0(t0)
    beqz    t1, 1f
    li      a7, BIOS_TIME_US
    ecall                                   /* a0 = now_us_lo */
    la      t0, bip_start_us
    lw      t1, 0(t0)
    sub     t0, a0, t1                      /* wrap-safe elapsed_us */
    li      t1, BIP_DURATION_US
    bltu    t0, t1, 1f
    tail    bip_stop
1:
    ret
.size bip_poll, . - bip_poll

/* ============================================================================
 * clear_backing_with_border()
 *   Zeroes `backing_fb` (640x480, 38,400 B) and draws a solid 2-pixel white
 *   border along all four screen edges (rows 0..1, 478..479; cols 0..1,
 *   638..639). Leaf function.
 * ============================================================================ */
.type clear_backing_with_border, @function
clear_backing_with_border:
    /* Clear entire backing store */
    la      t0, backing_fb
    li      t1, VIDEO_FRAMEBUF_SIZE
    add     t1, t0, t1
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b

    /* Top 2 rows (y = 0..1 -> 160 bytes = 40 words) */
    la      t0, backing_fb
    addi    t1, t0, (2 * DRAW_STRIDE_BYTES)
    li      t2, -1
2:
    sw      t2, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 2b

    /* Middle rows (y = 2..477): left 2 px (0x03) and right 2 px (0xC0) */
    la      t1, backing_fb
    li      t3, ((VIDEO_HEIGHT - 2) * DRAW_STRIDE_BYTES)
    add     t1, t1, t3
    li      t3, 0x03
    li      t4, 0xC0
3:
    sb      t3, 0(t0)
    sb      t4, (DRAW_STRIDE_BYTES - 1)(t0)
    addi    t0, t0, DRAW_STRIDE_BYTES
    bltu    t0, t1, 3b

    /* Bottom 2 rows (y = 478..479 -> 160 bytes = 40 words) */
    la      t1, backing_fb
    li      t3, VIDEO_FRAMEBUF_SIZE
    add     t1, t1, t3
4:
    sw      t2, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 4b
    ret
.size clear_backing_with_border, . - clear_backing_with_border

/* ============================================================================
 * init_brush_patterns()
 *   Copies BRUSH_COUNT 32-byte brush bitmaps from .rodata into both the pixel
 *   plane (+0x00) and mask plane (+0x20) of VIDEO_SPRITE_PAT_BASE[0..7].
 * ============================================================================ */
.section .text
.type init_brush_patterns, @function
init_brush_patterns:
    la      t0, brush_bitmaps               /* src pointer (32 B per brush) */
    li      t1, VIDEO_SPRITE_PAT_BASE       /* dst pattern base */
    li      t2, BRUSH_COUNT
.Lpat_loop:
    li      t3, 8                           /* 8 words = 32 bytes per plane */
.Lword_loop:
    lw      t4, 0(t0)
    sw      t4, SPRITE_PAT_PIXEL_OFF(t1)
    sw      t4, SPRITE_PAT_MASK_OFF(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t3, t3, -1
    bnez    t3, .Lword_loop

    addi    t1, t1, 32                      /* skip past mask plane to next pat */
    addi    t2, t2, -1
    bnez    t2, .Lpat_loop
    ret
.size init_brush_patterns, . - init_brush_patterns

/* ============================================================================
 * fmt_i32_pad(a0 = val, a1 = dst, a2 = min_width) -> a0 = next_dst
 *   Formats signed 32-bit `val` in decimal at `dst`, right-padded with spaces
 *   to at least `min_width` characters. Does not NUL-terminate.
 * ============================================================================ */
.type fmt_i32_pad, @function
fmt_i32_pad:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    mv      s0, a1                          /* dst_start */
    mv      s1, a1                          /* cur_dst */
    mv      s2, a2                          /* min_width */

    bgez    a0, .Lfmt_pos
    li      t0, '-'
    sb      t0, 0(s1)
    addi    s1, s1, 1
    neg     a0, a0

.Lfmt_pos:
    mv      a1, s1
    li      a2, 12                          /* plenty for <=10 digits + NUL */
    call    str_u32_to_dec                  /* a0 = digit_len */
    add     s1, s1, a0

    /* Pad with trailing spaces until (s1 - s0) >= min_width */
    add     t0, s0, s2                      /* pad_end */
    li      t1, ' '
.Lfmt_pad:
    bgeu    s1, t0, .Lfmt_done
    sb      t1, 0(s1)
    addi    s1, s1, 1
    j       .Lfmt_pad

.Lfmt_done:
    mv      a0, s1
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size fmt_i32_pad, . - fmt_i32_pad

/* ============================================================================
 * clear_hud_telemetry()
 *   Erases the 45-char probe/ball HUD line at (HUD_COL, HUD_ROW).
 * ============================================================================ */
.type clear_hud_telemetry, @function
clear_hud_telemetry:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      a0, HUD_COL
    li      a1, HUD_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    la      a0, str_hud_blank
    li      a7, BIOS_TEXT_PUTS
    ecall

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size clear_hud_telemetry, . - clear_hud_telemetry

/* ============================================================================
 * draw_strokes_label()
 *   Writes "Strokes: <N>   " centered at (STROKES_COL, STROKES_ROW).
 * ============================================================================ */
.type draw_strokes_label, @function
draw_strokes_label:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    /* 0(sp)..31(sp) = line buffer */

    mv      t0, sp
    li      t1, 'S'
    sb      t1, 0(t0)
    li      t1, 't'
    sb      t1, 1(t0)
    li      t1, 'r'
    sb      t1, 2(t0)
    li      t1, 'o'
    sb      t1, 3(t0)
    li      t1, 'k'
    sb      t1, 4(t0)
    li      t1, 'e'
    sb      t1, 5(t0)
    li      t1, 's'
    sb      t1, 6(t0)
    li      t1, ':'
    sb      t1, 7(t0)
    li      t1, ' '
    sb      t1, 8(t0)

    la      t2, strokes_count
    lw      a0, 0(t2)
    addi    a1, t0, 9
    li      a2, 5                           /* pad so old digits are cleared */
    call    fmt_i32_pad
    sb      zero, 0(a0)

    li      a0, STROKES_COL
    li      a1, STROKES_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    mv      a0, sp
    li      a7, BIOS_TEXT_PUTS
    ecall

    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size draw_strokes_label, . - draw_strokes_label

/* ============================================================================
 * draw_hud_telemetry(a0 = count, a1 = rx, a2 = ry)
 *   When `show_probe_hud != 0`, redraws compact dual telemetry at
 *   (HUD_COL, HUD_ROW) only when any displayed value changed:
 *     "N:xxx rx:xxxxx ry:xxxxx | vx:xxxxx vy:xxxxx S"
 * ============================================================================ */
.type draw_hud_telemetry, @function
draw_hud_telemetry:
    la      t0, show_probe_hud
    lw      t0, 0(t0)
    beqz    t0, .Lhud_ret

    la      t2, ball_state
    lw      t3, BALL_OFF_VX(t2)
    lw      t4, BALL_OFF_VY(t2)
    lw      t5, BALL_OFF_SLEEPING(t2)
    li      t6, 'S'
    bnez    t5, .Lhud_state_ok
    lw      t5, BALL_OFF_GROUNDED(t2)
    li      t6, 'G'
    bnez    t5, .Lhud_state_ok
    li      t6, 'A'

.Lhud_state_ok:
    la      t0, hud_last_cnt
    lw      t1, 0(t0)
    bne     a0, t1, .Lhud_redraw
    lw      t1, 4(t0)
    bne     a1, t1, .Lhud_redraw
    lw      t1, 8(t0)
    bne     a2, t1, .Lhud_redraw
    lw      t1, 12(t0)
    bne     t3, t1, .Lhud_redraw
    lw      t1, 16(t0)
    bne     t4, t1, .Lhud_redraw
    lw      t1, 20(t0)
    bne     t6, t1, .Lhud_redraw
.Lhud_ret:
    ret

.Lhud_redraw:
    sw      a0, 0(t0)
    sw      a1, 4(t0)
    sw      a2, 8(t0)
    sw      t3, 12(t0)
    sw      t4, 16(t0)
    sw      t6, 20(t0)

    addi    sp, sp, -96
    sw      ra, 92(sp)
    sw      s0, 88(sp)
    sw      s1, 84(sp)
    sw      s2, 80(sp)
    sw      s3, 76(sp)
    sw      s4, 72(sp)
    sw      s5, 68(sp)
    /* 0(sp)..63(sp) = 64-byte line buffer */

    mv      s0, a0                          /* count */
    mv      s1, a1                          /* rx */
    mv      s2, a2                          /* ry */
    mv      s3, t3                          /* vx */
    mv      s4, t4                          /* vy */
    mv      s5, t6                          /* state char ('S'/'G'/'A') */

    /* "N:" */
    mv      t0, sp
    li      t1, 'N'
    sb      t1, 0(t0)
    li      t1, ':'
    sb      t1, 1(t0)
    addi    a1, t0, 2
    mv      a0, s0
    li      a2, 4
    call    fmt_i32_pad

    /* "rx:" */
    li      t1, 'r'
    sb      t1, 0(a0)
    li      t1, 'x'
    sb      t1, 1(a0)
    li      t1, ':'
    sb      t1, 2(a0)
    addi    a1, a0, 3
    mv      a0, s1
    li      a2, 6
    call    fmt_i32_pad

    /* "ry:" */
    li      t1, 'r'
    sb      t1, 0(a0)
    li      t1, 'y'
    sb      t1, 1(a0)
    li      t1, ':'
    sb      t1, 2(a0)
    addi    a1, a0, 3
    mv      a0, s2
    li      a2, 6
    call    fmt_i32_pad

    /* "| vx:" */
    li      t1, '|'
    sb      t1, 0(a0)
    li      t1, ' '
    sb      t1, 1(a0)
    li      t1, 'v'
    sb      t1, 2(a0)
    li      t1, 'x'
    sb      t1, 3(a0)
    li      t1, ':'
    sb      t1, 4(a0)
    addi    a1, a0, 5
    mv      a0, s3
    li      a2, 6
    call    fmt_i32_pad

    /* "vy:" */
    li      t1, 'v'
    sb      t1, 0(a0)
    li      t1, 'y'
    sb      t1, 1(a0)
    li      t1, ':'
    sb      t1, 2(a0)
    addi    a1, a0, 3
    mv      a0, s4
    li      a2, 6
    call    fmt_i32_pad

    /* state char + NUL */
    sb      s5, 0(a0)
    sb      zero, 1(a0)

    li      a0, HUD_COL
    li      a1, HUD_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    mv      a0, sp
    li      a7, BIOS_TEXT_PUTS
    ecall

    lw      s5, 68(sp)
    lw      s4, 72(sp)
    lw      s3, 76(sp)
    lw      s2, 80(sp)
    lw      s1, 84(sp)
    lw      s0, 88(sp)
    lw      ra, 92(sp)
    addi    sp, sp, 96
    ret
.size draw_hud_telemetry, . - draw_hud_telemetry

/* ============================================================================
 * draw_tool_label(a0 = tool_mode)
 *   Writes "Pencil" (mode 0) or "Eraser" (mode 1) at (LABEL_COL, LABEL_ROW).
 * ============================================================================ */
.type draw_tool_label, @function
draw_tool_label:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    li      a0, LABEL_COL
    li      a1, LABEL_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    la      a0, str_pencil
    beqz    s0, 1f
    la      a0, str_eraser
1:
    li      a7, BIOS_TEXT_PUTS
    ecall

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size draw_tool_label, . - draw_tool_label

/* ============================================================================
 * draw_normal_overlay(a0 = tool_mode)
 *   Draws the title, active tool label, and bottom-right help hint.
 * ============================================================================ */
.type draw_normal_overlay, @function
draw_normal_overlay:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    li      a0, TITLE_COL
    li      a1, TITLE_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_title
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, HELP_HINT_COL
    li      a1, HELP_HINT_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_help_hint
    li      a7, BIOS_TEXT_PUTS
    ecall

    mv      a0, s0
    call    draw_tool_label
    call    draw_strokes_label

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size draw_normal_overlay, . - draw_normal_overlay

/* ============================================================================
 * draw_multiline_at(a0 = start_col, a1 = start_row, a2 = cstr_ptr)
 *   Prints a NUL-terminated multiline string starting at (start_col, start_row)
 *   with every '\n' advancing to (start_col, cur_row + 1).
 * ============================================================================ */
.type draw_multiline_at, @function
draw_multiline_at:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                          /* start_col */
    mv      s1, a1                          /* cur_row */
    mv      s2, a2                          /* src ptr */

    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

.Lml_loop:
    lbu     a0, 0(s2)
    beqz    a0, .Lml_done
    addi    s2, s2, 1

    li      t0, '\n'
    bne     a0, t0, .Lml_putc
    addi    s1, s1, 1
    mv      a0, s0
    mv      a1, s1
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    j       .Lml_loop

.Lml_putc:
    li      a7, BIOS_TEXT_PUTC
    ecall
    j       .Lml_loop

.Lml_done:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size draw_multiline_at, . - draw_multiline_at

/* ============================================================================
 * show_help_screen(a0 = tool_mode)
 *   Disables bitmap and sprite layers, clears text, renders str_help_screen at
 *   (HELP_TEXT_COL, HELP_TEXT_ROW), waits for ESC, and restores the demo view.
 * ============================================================================ */
.type show_help_screen, @function
show_help_screen:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0                          /* preserve tool_mode */

    /* Disable bitmap and sprite layers (keep text layer enabled) */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_HELP_ONLY
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      a0, HELP_TEXT_COL
    li      a1, HELP_TEXT_ROW
    la      a2, str_help_screen
    call    draw_multiline_at

    /* Block until ESC is pressed */
.Lhelp_wait:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, .Lhelp_wait
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    bnez    t0, .Lhelp_wait
    andi    t1, a0, KEY_EVENT_CODE_MASK
    li      t2, KEY_ESC
    bne     t1, t2, .Lhelp_wait

    /* Restore text overlay and re-enable bitmap + sprites */
    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_NORMAL
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    mv      a0, s0
    call    draw_normal_overlay

    /* Discard any mouse/keyboard events queued while viewing help */
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size show_help_screen, . - show_help_screen

/* ============================================================================
 * update_cursor_sprite(a0 = cur_x, a1 = cur_y, a2 = brush_idx)
 *   Positions Hardware Sprite 0 at (cur_x - 8, cur_y - 8) using the current
 *   brush pattern in XOR blend mode (visible over both black and white).
 * ============================================================================ */
.type update_cursor_sprite, @function
update_cursor_sprite:
    addi    t0, a0, -BRUSH_HOTSPOT          /* signed spr_x = cur_x - 8 */
    addi    t1, a1, -BRUSH_HOTSPOT          /* signed spr_y = cur_y - 8 */
    slli    t0, t0, 16
    srli    t0, t0, 16                      /* zero-extend low 16 bits */
    slli    t1, t1, 16
    or      t0, t0, t1                      /* packed [spr_y:16 | spr_x:16] */

    li      t2, VIDEO_SPRITE_OAM_BASE
    sw      t0, SPRITE_OAM_OFF_X(t2)        /* atomic (x, y) update */
    sb      a2, SPRITE_OAM_OFF_PAT(t2)
    li      t3, SPRITE_FLAG_ENABLE | SPRITE_BLEND_XOR
    sb      t3, SPRITE_OAM_OFF_FLAGS(t2)
    ret
.size update_cursor_sprite, . - update_cursor_sprite

/* ============================================================================
 * update_ball_sprite()
 *   Positions Hardware Sprite 1 at the rounded integer ball position using
 *   BALL_BRUSH_IDX in XOR blend mode.
 * ============================================================================ */
.type update_ball_sprite, @function
update_ball_sprite:
    la      t2, ball_state
    lw      t0, BALL_OFF_FX(t2)
    lw      t1, BALL_OFF_FY(t2)
    addi    t0, t0, BALL_POS_HALF
    srai    t0, t0, BALL_POS_SHIFT
    addi    t0, t0, -BALL_HOTSPOT           /* spr_x = cx - 8 */
    addi    t1, t1, BALL_POS_HALF
    srai    t1, t1, BALL_POS_SHIFT
    addi    t1, t1, -BALL_HOTSPOT           /* spr_y = cy - 8 */
    slli    t0, t0, 16
    srli    t0, t0, 16
    slli    t1, t1, 16
    or      t0, t0, t1                      /* packed [spr_y:16 | spr_x:16] */

    li      t2, VIDEO_SPRITE_OAM_BASE + SPRITE_OAM_STRIDE
    sw      t0, SPRITE_OAM_OFF_X(t2)
    li      t3, BALL_BRUSH_IDX
    sb      t3, SPRITE_OAM_OFF_PAT(t2)
    li      t3, SPRITE_FLAG_ENABLE | SPRITE_BLEND_XOR
    sb      t3, SPRITE_OAM_OFF_FLAGS(t2)
    ret
.size update_ball_sprite, . - update_ball_sprite

/* ============================================================================
 * stamp_brush(a0 = cx, a1 = cy, a2 = brush_idx, a3 = tool_mode)
 *   Stamps the 16x16 brush pattern at (cx - 8, cy - 8) onto `backing_fb`:
 *     - tool_mode == 0 (Pencil): OR pixels (set white)
 *     - tool_mode == 1 (Eraser): AND-NOT pixels (clear black)
 *   Clips cleanly to [0..639] x [0..479]. Leaf function (no stack usage).
 * ============================================================================ */
.type stamp_brush, @function
stamp_brush:
    addi    a0, a0, -BRUSH_HOTSPOT          /* x0 = cx - 8 (-8..631) */
    addi    a1, a1, -BRUSH_HOTSPOT          /* y0 = cy - 8 (-8..471) */
    slli    a2, a2, 5
    la      t0, brush_bitmaps
    add     a2, a2, t0                      /* pat_ptr = brush_bitmaps[brush] */

    /* Precompute horizontal clipping & byte alignment for all 16 rows:
     *   a4 = rshift    (right-shift to clip left edge when x0 < 0)
     *   a5 = clip_mask (bitmask to clip right edge when x0 + 16 > 640)
     *   a6 = byte_idx  (starting framebuffer byte column 0..79)
     *   a7 = bit_off   (starting bit offset 0..7 within byte_idx) */
    bgez    a0, .Lx_nonneg
    neg     a4, a0                          /* rshift = -x0 (1..8) */
    li      a5, 0xFFFF
    li      a6, 0
    li      a7, 0
    j       .Lrows_start

.Lx_nonneg:
    li      a4, 0
    li      t0, VIDEO_WIDTH - SPRITE_WIDTH  /* 624 */
    ble     a0, t0, .Lx_no_rclip
    li      t1, VIDEO_WIDTH
    sub     t1, t1, a0                      /* keep = 640 - x0 (1..15) */
    li      t2, 1
    sll     t2, t2, t1
    addi    a5, t2, -1                      /* clip_mask = (1 << keep) - 1 */
    j       .Lx_align
.Lx_no_rclip:
    li      a5, 0xFFFF
.Lx_align:
    srli    a6, a0, 3                       /* byte_idx = x0 >> 3 */
    andi    a7, a0, 7                       /* bit_off  = x0 & 7 */

.Lrows_start:
    li      t0, SPRITE_HEIGHT               /* 16 rows */
.Lrow_loop:
    li      t1, VIDEO_HEIGHT
    bgeu    a1, t1, .Lrow_next              /* skip if y < 0 or y >= 480 */

    lhu     t2, 0(a2)                       /* 16-bit brush row (LSB = left) */
    beqz    t2, .Lrow_next

    srl     t2, t2, a4                      /* clip left */
    and     t2, t2, a5                      /* clip right */
    beqz    t2, .Lrow_next
    sll     t2, t2, a7                      /* align to bit_off (up to 23 b) */

    /* dst = backing_fb + y * 80 + byte_idx */
    slli    t3, a1, 6                       /* y * 64 */
    slli    t4, a1, 4                       /* y * 16 */
    add     t3, t3, t4                      /* y * 80 */
    la      t4, backing_fb
    add     t3, t3, t4
    add     t3, t3, a6                      /* + byte_idx */

    bnez    a3, .Lrow_erase

    /* Pencil: OR up to 3 bytes into backing_fb */
    andi    t4, t2, 0xFF
    beqz    t4, 1f
    lbu     t5, 0(t3)
    or      t5, t5, t4
    sb      t5, 0(t3)
1:
    srli    t4, t2, 8
    andi    t4, t4, 0xFF
    beqz    t4, 2f
    lbu     t5, 1(t3)
    or      t5, t5, t4
    sb      t5, 1(t3)
2:
    srli    t4, t2, 16
    andi    t4, t4, 0xFF
    beqz    t4, .Lrow_next
    lbu     t5, 2(t3)
    or      t5, t5, t4
    sb      t5, 2(t3)
    j       .Lrow_next

.Lrow_erase:
    /* Eraser: AND-NOT up to 3 bytes in backing_fb */
    andi    t4, t2, 0xFF
    beqz    t4, 1f
    lbu     t5, 0(t3)
    not     t4, t4
    and     t5, t5, t4
    sb      t5, 0(t3)
1:
    srli    t4, t2, 8
    andi    t4, t4, 0xFF
    beqz    t4, 2f
    lbu     t5, 1(t3)
    not     t4, t4
    and     t5, t5, t4
    sb      t5, 1(t3)
2:
    srli    t4, t2, 16
    andi    t4, t4, 0xFF
    beqz    t4, .Lrow_next
    lbu     t5, 2(t3)
    not     t4, t4
    and     t5, t5, t4
    sb      t5, 2(t3)

.Lrow_next:
    addi    a2, a2, 2
    addi    a1, a1, 1
    addi    t0, t0, -1
    bnez    t0, .Lrow_loop
    ret
.size stamp_brush, . - stamp_brush

/* ============================================================================
 * draw_brush_line(a0=x0, a1=y0, a2=x1, a3=y1, a4=brush_idx, a5=tool_mode)
 *   Stamps the current brush along every pixel from (x0, y0) to (x1, y1)
 *   using Bresenham's line algorithm so fast mouse drags leave solid strokes.
 * ============================================================================ */
.type draw_brush_line, @function
draw_brush_line:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)
    sw      s6, 16(sp)
    sw      s7, 12(sp)
    sw      s8,  8(sp)
    sw      s9,  4(sp)
    sw      s10, 0(sp)

    mv      s0, a0                          /* x */
    mv      s1, a1                          /* y */
    mv      s2, a2                          /* x1 */
    mv      s3, a3                          /* y1 */
    mv      s4, a4                          /* brush_idx */
    mv      s5, a5                          /* tool_mode */

    /* dx = abs(x1 - x0), sx = (x0 < x1) ? 1 : -1 */
    sub     s6, s2, s0
    li      s8, 1
    bgez    s6, 1f
    neg     s6, s6
    li      s8, -1
1:
    /* dy = -abs(y1 - y0), sy = (y0 < y1) ? 1 : -1 */
    sub     s7, s3, s1
    li      s9, 1
    bgez    s7, 2f
    neg     s7, s7
    li      s9, -1
2:
    neg     s7, s7                          /* s7 = -abs(y1 - y0) <= 0 */
    add     s10, s6, s7                     /* err = dx + dy */

.Lline_loop:
    mv      a0, s0
    mv      a1, s1
    mv      a2, s4
    mv      a3, s5
    call    stamp_brush

    bne     s0, s2, .Lline_step
    beq     s1, s3, .Lline_done

.Lline_step:
    slli    t0, s10, 1                      /* e2 = 2 * err */
    blt     t0, s7, 3f                      /* if (e2 >= dy) */
    add     s10, s10, s7                    /*   err += dy */
    add     s0, s0, s8                      /*   x += sx */
3:
    bgt     t0, s6, .Lline_loop             /* if (e2 <= dx) */
    add     s10, s10, s6                    /*   err += dx */
    add     s1, s1, s9                      /*   y += sy */
    j       .Lline_loop

.Lline_done:
    lw      s10, 0(sp)
    lw      s9,  4(sp)
    lw      s8,  8(sp)
    lw      s7, 12(sp)
    lw      s6, 16(sp)
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size draw_brush_line, . - draw_brush_line

/* ============================================================================
 * Read-Only Data: Draw Context, Strings & 8 Even-Sized Circular 16x16 Brushes
 * ============================================================================ */
.section .rodata

.balign 4
ctx_live_fb:
    .word   VIDEO_FRAMEBUF_BASE
    .word   VIDEO_FONT_RAM_BASE

ball_masks_tbl:
    .word   brush_bitmaps + (BALL_BRUSH_IDX * 32)
    .word   brush_bitmaps + (BALL_GROUND_BRUSH_IDX * 32)
    .word   brush_bitmaps + (BALL_FEELER_BRUSH_IDX * 32)

str_title:
    .asciz  "Oasis32 GolfPaint"
str_help_hint:
    .asciz  "F1 for help"
str_pencil:
    .asciz  "Pencil"
str_eraser:
    .asciz  "Eraser"
str_hud_blank:
    .asciz  "                                             "

str_help_screen:
    .ascii  "Oasis32 GolfPaint\n"
    .ascii  "\n\n"
    .ascii  "Move mouse: Probe repulsion vector (48 px line)\n\n"
    .ascii  "Left click/drag: Draw or erase terrain into backing store\n\n"
    .ascii  "LShift + Left click: Straight line from last draw/erase point\n\n"
    .ascii  "Right click: Toggle tool (Pencil/Eraser)\n\n"
    .ascii  "Scroll up/down: Change probe/brush size (2x2..16x16)\n\n"
    .ascii  "D: Drop ball at mouse cursor (resets Strokes to 0)\n\n"
    .ascii  "H: Hit ball toward mouse cursor (+1 Stroke)\n\n"
    .ascii  "P: Toggle physics/probe telemetry HUD\n\n"
    .ascii  "Backspace: Clear drawing\n\n"
    .ascii  "F1: This help screen\n\n"
#ifdef GOLFPAINT_DOS_EXE
    .ascii  "ESC: Quit\n\n"
#else
    .ascii  "ESC: Reboot\n\n"
#endif
    .ascii  "\n\n"
    .asciz  "(ESC to leave this help screen)"

/* 8 even-sized symmetric circles centered at (7.5, 7.5): 2x2 .. 16x16 */
.balign 4
brush_bitmaps:
    /* Brush 0: 2x2 circle centered at (7.5, 7.5) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row ".......##......."
    brush_row ".......##......."
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 1: 4x4 circle centered at (7.5, 7.5) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row ".......##......."
    brush_row "......####......"
    brush_row "......####......"
    brush_row ".......##......."
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 2: 6x6 circle centered at (7.5, 7.5) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "......####......"
    brush_row ".....######....."
    brush_row ".....######....."
    brush_row ".....######....."
    brush_row ".....######....."
    brush_row "......####......"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 3: 8x8 circle centered at (7.5, 7.5) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "......####......"
    brush_row ".....######....."
    brush_row "....########...."
    brush_row "....########...."
    brush_row "....########...."
    brush_row "....########...."
    brush_row ".....######....."
    brush_row "......####......"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 4: 10x10 circle centered at (7.5, 7.5) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "......####......"
    brush_row "....########...."
    brush_row "....########...."
    brush_row "...##########..."
    brush_row "...##########..."
    brush_row "...##########..."
    brush_row "...##########..."
    brush_row "....########...."
    brush_row "....########...."
    brush_row "......####......"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 5 (default): 12x12 circle centered at (7.5, 7.5) */
    brush_row "................"
    brush_row "................"
    brush_row "......####......"
    brush_row "....########...."
    brush_row "...##########..."
    brush_row "...##########..."
    brush_row "..############.."
    brush_row "..############.."
    brush_row "..############.."
    brush_row "..############.."
    brush_row "...##########..."
    brush_row "...##########..."
    brush_row "....########...."
    brush_row "......####......"
    brush_row "................"
    brush_row "................"

    /* Brush 6: 14x14 circle centered at (7.5, 7.5) */
    brush_row "................"
    brush_row ".....######....."
    brush_row "....########...."
    brush_row "...##########..."
    brush_row "..############.."
    brush_row ".##############."
    brush_row ".##############."
    brush_row ".##############."
    brush_row ".##############."
    brush_row ".##############."
    brush_row ".##############."
    brush_row "..############.."
    brush_row "...##########..."
    brush_row "....########...."
    brush_row ".....######....."
    brush_row "................"

    /* Brush 7: 16x16 circle centered at (7.5, 7.5) */
    brush_row ".....######....."
    brush_row "...##########..."
    brush_row "..############.."
    brush_row ".##############."
    brush_row ".##############."
    brush_row "################"
    brush_row "################"
    brush_row "################"
    brush_row "################"
    brush_row "################"
    brush_row "################"
    brush_row ".##############."
    brush_row ".##############."
    brush_row "..############.."
    brush_row "...##########..."
    brush_row ".....######....."

/* ============================================================================
 * Uninitialized Data (.bss): Backing-Store Framebuffer & Small State
 * ============================================================================ */
.section .bss
.balign 4
hud_last_cnt:
    .space  4
hud_last_rx:
    .space  4
hud_last_ry:
    .space  4
hud_last_vx:
    .space  4
hud_last_vy:
    .space  4
hud_last_state:
    .space  4
frame_has_vec:
    .space  4
frame_has_guide:
    .space  4
has_last_draw:
    .space  4
strokes_count:
    .space  4
show_probe_hud:
    .space  4
bip_active:
    .space  4
bip_start_us:
    .space  4
.balign 4
kbd_state_buf:
    .space  KEY_STATE_BUF_SIZE
.balign 4
ball_state:
    .space  BALL_STATE_SIZE
.balign 4
backing_fb:
    .space  VIDEO_FRAMEBUF_SIZE
