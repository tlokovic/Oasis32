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
#include "dos_abi.h"
#include "draw.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"
#include "ball_physics.h"
#include "gfp_format.h"

#define BRUSH_COUNT             8
#define BRUSH_DEFAULT           5           /* 12x12 circle (matches Phase 2 ball) */
#define BRUSH_HOTSPOT           8           /* sx = cur_x - 8, sy = cur_y - 8 */

#define PAT_CROSSHAIR           8           /* 16x16 crosshair cursor */
#define PAT_TEE                 9           /* 16x16 Tee sign (post + rect) */
#define PAT_PIN                 10          /* 16x16 Pin flag (post + triangle) */
#define SPRITE_PAT_TOTAL        11          /* 8 brushes + crosshair + tee + pin */
#define PAT_BALL                11          /* 16x16 ball (separate px & mask) */

/* GolfPaint Ball Physics Tuning (passed to ball_step_frame via golf_ball_cfg) */
#define GOLF_BALL_RESTITUTION_Q8    BALL_RESTITUTION_Q8     /* e ~= 0.4 */
#define GOLF_BALL_V_BOUNCE_MIN      BALL_V_BOUNCE_MIN       /* 0.75 px/frame */
#define GOLF_BALL_IMPACT_TANG_Q8    BALL_IMPACT_TANG_Q8     /* ~= 0.90 */
#define GOLF_BALL_ROLL_DRAG_Q8      BALL_ROLL_DRAG_Q8       /* ~= 0.969 */

#define CLOUD_GLYPH_0           0xF2
#define CLOUD_GLYPH_1           0xF3
#define CLOUD_GLYPH_2           0xF4
#define CLOUD_GLYPH_3           0xF5
#define CLOUD_GLYPH_COUNT       4

/* Cloud triangle simulation parameters (PLAY mode only, Q24.8 fixed point) */
#define CLOUD_COUNT             4
#define CLOUD_FP_SHIFT          BALL_VEL_SHIFT              /* Q24.8: 256 = 1 px */
#define CLOUD_FP_ONE            (1 << CLOUD_FP_SHIFT)       /* 256 */
#define CLOUD_FP_HALF           (1 << (CLOUD_FP_SHIFT - 1)) /* 128 */

#define CLOUD_SPAWN_MIN_X       (-100)
#define CLOUD_SPAWN_MAX_X       640
#define CLOUD_RESPAWN_MIN_X     (-640)
#define CLOUD_RESPAWN_MAX_X     (-1)
#define CLOUD_SPAWN_MIN_Y       0
#define CLOUD_SPAWN_MAX_Y       480
#define CLOUD_WIDTH_MIN         50
#define CLOUD_WIDTH_MAX         200
#define CLOUD_HEIGHT_MIN        50
#define CLOUD_HEIGHT_MAX        200
#define CLOUD_VX_MIN            1
#define CLOUD_VX_MAX            4
#define CLOUD_VY_MIN            (-3)
#define CLOUD_VY_MAX            3

/* Fixed-point (Q24.8) velocity bounds — override directly for sub-pixel tuning */
#define CLOUD_VX_MIN_FP         (CLOUD_VX_MIN * CLOUD_FP_ONE)
#define CLOUD_VX_MAX_FP         (CLOUD_VX_MAX * CLOUD_FP_ONE)
#define CLOUD_VY_MIN_FP         (CLOUD_VY_MIN * CLOUD_FP_ONE)
#define CLOUD_VY_MAX_FP         (CLOUD_VY_MAX * CLOUD_FP_ONE)

#define CLOUD_V_OFF_X           0           /* int32_t: Q24.8 vertex X */
#define CLOUD_V_OFF_Y           4           /* int32_t: Q24.8 vertex Y */
#define CLOUD_V_OFF_VX          8           /* int32_t: Q24.8 velocity X */
#define CLOUD_V_OFF_VY          12          /* int32_t: Q24.8 velocity Y */
#define CLOUD_V_SIZE            16
#define CLOUD_STRIDE            (3 * CLOUD_V_SIZE) /* 48 bytes per triangle */

#define TEE_BALL_SPAWN_DY       18          /* Ball spawns 18 px above tee_y */
#define STATUS_TIMEOUT_FRAMES   90          /* Auto-clear "Saved" after 1.5 s */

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

#define MODE_PLAY               0
#define MODE_EDIT               1
#define MODE_TEST               2

#define STATUS_ROW              59
#define STATUS_COL              2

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

/* Assemble-time 8-pixel ASCII-art glyph row encoder (char 0 -> bit 0 LSB):
 *   '#' = set bit (1)
 *   '.' = clear bit (0) */
.macro font_row str
    .set _f_val, 0
    .set _f_bit, 1
    .irpc _c, "\str"
        .ifc "\_c", "#"
            .set _f_val, _f_val | _f_bit
        .endif
        .set _f_bit, _f_bit << 1
    .endr
    .byte _f_val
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
    /* Preserve caller registers (returning DOS executable) */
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

    mv      s0, a0                          /* s0 = argc */
    mv      s1, a1                          /* s1 = argv */

    /* 0. Zero `.bss` (`[__bss_start, __bss_end)` — includes `backing_fb`) */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    /* 0b. Require `<file.gfp>` CLI argument (argc == 2) */
    li      t0, 2
    bne     s0, t0, .Lerr_usage
    lw      s2, 4(s1)                       /* s2 = argv[1] */

    /* Get DOS CWD and resolve path */
    la      a0, cwd_buf
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Lerr_no_disk

    la      a0, cwd_buf
    mv      a1, s2
    la      a2, abs_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lerr_bad_path

    /* Open user OasisFS volume */
    la      a0, disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lerr_open_vol

    /* Walk to parent directory and isolate final filename */
    la      a0, disk_ctx
    la      a1, parent_dir_ctx
    call    oafs_file_open_root
    bltz    a0, .Lerr_io

    la      s3, abs_path_buf
.Lwalk_parent:
    mv      a0, s3
    la      a1, target_name_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    bltz    a0, .Lerr_bad_path
    beqz    a1, .Lerr_is_dir
    mv      s3, a0
    beqz    s3, .Lwalk_at_target

    la      a0, parent_dir_ctx
    la      a1, tmp_file_ctx
    la      a2, target_name_buf
    call    oafs_dir_open
    bltz    a0, .Lerr_parent
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lerr_parent

    /* Copy tmp_file_ctx -> parent_dir_ctx (16 bytes) */
    la      t0, tmp_file_ctx
    la      t1, parent_dir_ctx
    lw      t2, 0(t0)
    sw      t2, 0(t1)
    lw      t2, 4(t0)
    sw      t2, 4(t1)
    lw      t2, 8(t0)
    sw      t2, 8(t1)
    lw      t2, 12(t0)
    sw      t2, 12(t1)
    j       .Lwalk_parent

.Lwalk_at_target:
    /* Enforce ".gfp" extension (at least 1 char before ".gfp") */
    la      a0, target_name_buf
    call    str_len
    li      t0, 5
    bltu    a0, t0, .Lerr_bad_ext
    la      t1, target_name_buf
    add     a0, t1, a0
    addi    a0, a0, -4
    la      a1, str_gfp_ext
    call    str_eq
    beqz    a0, .Lerr_bad_ext

    /* Probe target file: load if it exists (start PLAY), else blank (start EDIT) */
    la      a0, parent_dir_ctx
    la      a1, tmp_file_ctx
    la      a2, target_name_buf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Linit_new_course
    bltz    a0, .Lerr_io

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lerr_is_dir

    la      a0, tmp_file_ctx
    call    oafs_file_stat
    bltz    a0, .Lerr_io
    li      t0, GFP_STD_FILE_SIZE
    bne     a1, t0, .Lerr_bad_gfp

    /* Read 40-byte header and validate via gfp_hdr_decode */
    la      a0, tmp_file_ctx
    la      a1, gfp_hdr_buf
    li      a2, GFP_HEADER_SIZE
    call    oafs_file_read
    li      t0, GFP_HEADER_SIZE
    bne     a0, t0, .Lerr_io

    la      a0, gfp_hdr_buf
    li      a1, GFP_STD_FILE_SIZE
    la      a2, course_meta
    call    gfp_hdr_decode
    li      t0, GFP_STD_PAYLOAD_SIZE
    bne     a0, t0, .Lerr_bad_gfp

    la      t0, course_meta
    lw      t1, GFP_META_OFF_WIDTH(t0)
    li      t2, GFP_STD_WIDTH
    bne     t1, t2, .Lerr_bad_gfp
    lw      t1, GFP_META_OFF_HEIGHT(t0)
    li      t2, GFP_STD_HEIGHT
    bne     t1, t2, .Lerr_bad_gfp

    /* Read 38,400-byte 1bpp bitmap directly into backing_fb */
    la      a0, tmp_file_ctx
    la      a1, backing_fb
    li      a2, GFP_STD_PAYLOAD_SIZE
    call    oafs_file_read
    li      t0, GFP_STD_PAYLOAD_SIZE
    bne     a0, t0, .Lerr_io

    la      t0, course_file_exists
    li      t1, 1
    sw      t1, 0(t0)
    la      t0, game_mode
    li      t1, MODE_PLAY
    sw      t1, 0(t0)
    j       .Lenter_ui

.Linit_new_course:
    la      a0, course_meta
    call    gfp_meta_init
    call    clear_backing_with_border
    la      t0, course_file_exists
    sw      zero, 0(t0)
    la      t0, game_mode
    li      t1, MODE_EDIT
    sw      t1, 0(t0)

.Lenter_ui:
    /* Disable DOS split-pane UI */
    li      a0, 0
    li      a7, DOS_SET_GUI_ENABLED
    ecall

    /* Invalidate HUD cache so first frame always renders telemetry */
    la      t0, hud_last_cnt
    li      t1, -1
    sw      t1, 0(t0)

    /* 1. Clear live framebuffer */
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

    /* 4. Load 8 brush + crosshair + tee + pin patterns into SPRITE_PAT[0..10] */
    call    init_brush_patterns

    /* 4b. Load cloud glyph patterns into VIDEO_FONT_RAM[CLOUD_GLYPH_0..3] */
    call    init_cloud_glyphs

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

    /* 7. Enter initial mode (PLAY if loaded existing .gfp, EDIT if new) */
    la      t0, game_mode
    lw      a0, 0(t0)
    call    enter_mode

    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    call    update_cursor_sprite
    call    update_course_sprites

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
    bne     t1, t2, .Lkbd_check_save
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t2, MODE_EDIT
    bne     t0, t2, .Lgolfpaint_exit
    la      t0, course_dirty
    lw      t0, 0(t0)
    beqz    t0, .Lgolfpaint_exit
    call    bip_stop
    call    prompt_save_on_exit             /* a0: 1=exit, 0=cancel */
    bnez    a0, .Lgolfpaint_exit
    j       .Lpoll_kbd

.Lkbd_check_save:
    li      t2, KEY_S
    bne     t1, t2, .Lkbd_check_mode
    call    bip_stop
    call    save_gfp_file
    bnez    a0, .Lsave_failed
    la      t0, course_dirty
    sw      zero, 0(t0)
    la      t0, course_file_exists
    li      t1, 1
    sw      t1, 0(t0)
    call    draw_mode_hud
    la      a0, str_status_saved
    call    show_status_msg
    j       .Lpoll_kbd
.Lsave_failed:
    la      a0, str_status_save_err
    call    show_status_msg
    j       .Lpoll_kbd

.Lkbd_check_mode:
    li      t2, KEY_M
    bne     t1, t2, .Lkbd_check_clear
    la      t0, game_mode
    lw      a0, 0(t0)
    addi    a0, a0, 1
    li      t2, 3
    blt     a0, t2, 1f
    li      a0, MODE_PLAY
1:
    li      s4, 0                           /* cancel any active drag */
    call    enter_mode
    j       .Lpoll_kbd

.Lkbd_check_clear:
    li      t2, KEY_BACKSPACE
    bne     t1, t2, .Lkbd_check_help
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t2, MODE_EDIT
    bne     t0, t2, .Lpoll_kbd
    call    clear_backing_with_border
    call    mark_course_edited
    call    draw_mode_hud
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
    j       .Lframe_compute

.Lkbd_check_drop:
    li      t2, KEY_D
    bne     t1, t2, .Lkbd_check_restart
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t2, MODE_TEST
    bne     t0, t2, .Lpoll_kbd
    la      a0, ball_state
    mv      a1, s0
    mv      a2, s1
    call    ball_init
    j       .Lpoll_kbd

.Lkbd_check_restart:
    li      t2, KEY_R
    bne     t1, t2, .Lkbd_check_tee
    la      t0, game_mode
    lw      a0, 0(t0)
    li      t2, MODE_EDIT
    beq     a0, t2, .Lpoll_kbd
    call    enter_mode
    j       .Lpoll_kbd

.Lkbd_check_tee:
    li      t2, KEY_T
    bne     t1, t2, .Lkbd_check_pin
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t2, MODE_EDIT
    bne     t0, t2, .Lpoll_kbd
    la      t0, course_meta
    sw      s0, GFP_META_OFF_TEE_X(t0)
    sw      s1, GFP_META_OFF_TEE_Y(t0)
    call    mark_course_edited
    j       .Lpoll_kbd

.Lkbd_check_pin:
    li      t2, KEY_P
    bne     t1, t2, .Lkbd_check_par_up
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t2, MODE_EDIT
    bne     t0, t2, .Lpoll_kbd
    la      t0, course_meta
    sw      s0, GFP_META_OFF_PIN_X(t0)
    sw      s1, GFP_META_OFF_PIN_Y(t0)
    call    mark_course_edited
    j       .Lpoll_kbd

.Lkbd_check_par_up:
    li      t2, KEY_EQUAL
    beq     t1, t2, .Lpar_inc
    li      t2, KEY_KP_PLUS
    bne     t1, t2, .Lkbd_check_par_dn
.Lpar_inc:
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t2, MODE_EDIT
    bne     t0, t2, .Lpoll_kbd
    la      t0, course_meta
    lw      t1, GFP_META_OFF_PAR(t0)
    li      t2, 99
    bgeu    t1, t2, .Lpoll_kbd
    addi    t1, t1, 1
    sw      t1, GFP_META_OFF_PAR(t0)
    la      t0, course_dirty
    li      t1, 1
    sw      t1, 0(t0)                       /* Par edit marks dirty, keeps Best */
    call    draw_mode_hud
    j       .Lpoll_kbd

.Lkbd_check_par_dn:
    li      t2, KEY_MINUS
    beq     t1, t2, .Lpar_dec
    li      t2, KEY_KP_MINUS
    bne     t1, t2, .Lpoll_kbd
.Lpar_dec:
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t2, MODE_EDIT
    bne     t0, t2, .Lpoll_kbd
    la      t0, course_meta
    lw      t1, GFP_META_OFF_PAR(t0)
    beqz    t1, .Lpoll_kbd
    addi    t1, t1, -1
    sw      t1, GFP_META_OFF_PAR(t0)
    la      t0, course_dirty
    li      t1, 1
    sw      t1, 0(t0)                       /* Par edit marks dirty, keeps Best */
    call    draw_mode_hud
    j       .Lpoll_kbd

    /* 2. Drain all queued mouse position & scroll-wheel events */
.Lpoll_pos:
    li      a7, BIOS_MOUSE_POS_TRY_READ
    ecall
    bltz    a0, .Lpoll_btn

    /* a1 = x, a2 = y, a3 = dx, a4 = dy, a5 = signed dwheel */
    mv      s0, a1
    mv      s1, a2

    /* Wheel changes brush size in EDIT mode only */
    beqz    a5, .Lpos_check_draw
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t1, MODE_EDIT
    bne     t0, t1, .Lpos_check_draw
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
    call    mark_course_edited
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

    /* In EDIT mode: left paints, right erases.
     * In PLAY/TEST: left-click hits ball ONLY when sleeping (aim line shown). */
    la      t2, game_mode
    lw      t2, 0(t2)
    li      t3, MODE_EDIT
    beq     t2, t3, .Lbtn_edit

    /* PLAY/TEST: check left button down */
    andi    t2, t0, MOUSE_BTN_LEFT
    beqz    t2, .Lpoll_btn
    beqz    t1, .Lpoll_btn
    call    can_aim_hit
    beqz    a0, .Lpoll_btn

    la      a0, ball_state
    mv      a1, s0
    mv      a2, s1
    call    ball_hit                        /* a0 = hit_speed (0..BALL_V_MAX) */
    beqz    a0, .Lplay_hit_no_bip
    li      t0, (BIP_HIT_FREQ_MAX - BIP_HIT_FREQ_MIN)
    mul     a0, a0, t0
    li      t0, BALL_V_MAX
    divu    a0, a0, t0
    addi    a0, a0, BIP_HIT_FREQ_MIN
    call    bip_start
.Lplay_hit_no_bip:
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t2, MODE_PLAY
    bne     t0, t2, .Lpoll_btn
    la      t0, strokes_count
    lw      t1, 0(t0)
    addi    t1, t1, 1
    sw      t1, 0(t0)
    call    draw_mode_hud
    j       .Lpoll_btn

.Lbtn_edit:
    andi    t2, t0, MOUSE_BTN_LEFT
    beqz    t2, .Lcheck_right_btn
    beqz    t1, .Ledit_left_up
    li      s3, TOOL_PENCIL
    j       .Ledit_stroke_down

.Ledit_left_up:
    li      t2, TOOL_PENCIL
    bne     s3, t2, .Lpoll_btn
    li      s4, 0
    j       .Lpoll_btn

.Lcheck_right_btn:
    andi    t2, t0, MOUSE_BTN_RIGHT
    beqz    t2, .Lpoll_btn
    beqz    t1, .Ledit_right_up
    li      s3, TOOL_ERASER
    j       .Ledit_stroke_down

.Ledit_right_up:
    li      t2, TOOL_ERASER
    bne     s3, t2, .Lpoll_btn
    li      s4, 0
    j       .Lpoll_btn

.Ledit_stroke_down:
    /* Shift-click continues a straight line from last draw/erase point using
     * current tool (paint for left, erase for right); normal click stamps. */
    li      s4, 1
    la      t0, has_last_draw
    lw      t1, 0(t0)
    beqz    t1, .Ledit_fresh_stamp

    la      a0, kbd_state_buf
    li      a7, BIOS_KEYBOARD_STATE
    ecall                                   /* a1 = KEY_MOD_* bitmask */
    andi    t2, a1, KEY_MOD_LSHIFT
    beqz    t2, .Ledit_fresh_stamp

    mv      a0, s5
    mv      a1, s6
    mv      a2, s0
    mv      a3, s1
    mv      a4, s2
    mv      a5, s3
    call    draw_brush_line
    call    mark_course_edited
    mv      s5, s0
    mv      s6, s1
    j       .Lpoll_btn

.Ledit_fresh_stamp:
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
    call    mark_course_edited
    j       .Lpoll_btn

    /* 4. Pre-VSYNC compute: step clouds (PLAY), ball physics (PLAY/TEST) & guide */
.Lframe_compute:
    call    bip_poll

    /* Step drifting clouds in PLAY mode */
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t1, MODE_PLAY
    bne     t0, t1, 1f
    call    clouds_step
1:

    /* Only run ball physics in PLAY (when playable & not yet won) or TEST */
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t1, MODE_EDIT
    beq     t0, t1, .Lskip_physics
    li      t1, MODE_PLAY
    bne     t0, t1, .Lrun_physics
    call    is_course_playable
    beqz    a0, .Lskip_physics
    la      t0, play_won
    lw      t0, 0(t0)
    bnez    t0, .Lplay_already_won

.Lrun_physics:
    la      a0, ball_state
    la      a1, golf_ball_cfg
    la      a2, backing_fb
    li      a3, VIDEO_WIDTH
    li      a4, VIDEO_HEIGHT
    call    ball_step_frame                 /* a0 = max bounce impact (or 0) */
    beqz    a0, .Lball_no_bip
    /* Map impact in [GOLF_BALL_V_BOUNCE_MIN .. BALL_V_MAX] -> [MIN .. MAX] Hz */
    addi    a0, a0, -GOLF_BALL_V_BOUNCE_MIN
    li      t0, (BALL_V_MAX - GOLF_BALL_V_BOUNCE_MIN)
    bleu    a0, t0, 1f
    mv      a0, t0
1:
    li      t1, (BIP_BOUNCE_FREQ_MAX - BIP_BOUNCE_FREQ_MIN)
    mul     a0, a0, t1
    divu    a0, a0, t0
    addi    a0, a0, BIP_BOUNCE_FREQ_MIN
    call    bip_start
.Lball_no_bip:
    /* In PLAY mode, check Pin contact */
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t1, MODE_PLAY
    bne     t0, t1, .Lplay_already_won
    call    check_pin_goal

.Lplay_already_won:
    call    update_ball_sprite
    j       .Lcheck_shift_guide

.Lskip_physics:
    /* Disable Sprite 1 (ball) in EDIT or unplayable PLAY */
    li      t0, VIDEO_SPRITE_OAM_BASE + SPRITE_OAM_STRIDE
    sw      zero, 0(t0)
    sw      zero, 4(t0)

.Lcheck_shift_guide:
    /* In EDIT mode: query held keys once to (a) determine whether to draw
     * transient Shift straight-line guide, and (b) drag Tee/Pin while T/P held. */
    li      t0, 0
    la      t1, game_mode
    lw      t1, 0(t1)
    li      t2, MODE_EDIT
    bne     t1, t2, .Lguide_store_flag

    la      a0, kbd_state_buf
    li      a7, BIOS_KEYBOARD_STATE
    ecall                                   /* a0 = count (0..6), a1 = KEY_MOD_* */

    li      t0, 0                           /* default frame_has_guide = 0 */
    bnez    s4, .Ledit_store_guide
    la      t1, has_last_draw
    lw      t1, 0(t1)
    beqz    t1, .Ledit_store_guide
    andi    t0, a1, KEY_MOD_LSHIFT
.Ledit_store_guide:
    la      t1, frame_has_guide
    sw      t0, 0(t1)

    /* Scan held keycodes for KEY_T (drag Tee) and KEY_P (drag Pin) */
    blez    a0, .Ledit_keys_done
    la      t1, kbd_state_buf
    add     t2, t1, a0
    li      t0, 0                           /* moved flag */
.Ledit_tp_loop:
    lbu     t3, 0(t1)
    li      t4, KEY_T
    bne     t3, t4, .Ledit_tp_chk_p
    la      t4, course_meta
    lw      t5, GFP_META_OFF_TEE_X(t4)
    lw      t6, GFP_META_OFF_TEE_Y(t4)
    bne     t5, s0, .Ledit_tp_set_t
    beq     t6, s1, .Ledit_tp_next
.Ledit_tp_set_t:
    sw      s0, GFP_META_OFF_TEE_X(t4)
    sw      s1, GFP_META_OFF_TEE_Y(t4)
    li      t0, 1
    j       .Ledit_tp_next
.Ledit_tp_chk_p:
    li      t4, KEY_P
    bne     t3, t4, .Ledit_tp_next
    la      t4, course_meta
    lw      t5, GFP_META_OFF_PIN_X(t4)
    lw      t6, GFP_META_OFF_PIN_Y(t4)
    bne     t5, s0, .Ledit_tp_set_p
    beq     t6, s1, .Ledit_tp_next
.Ledit_tp_set_p:
    sw      s0, GFP_META_OFF_PIN_X(t4)
    sw      s1, GFP_META_OFF_PIN_Y(t4)
    li      t0, 1
.Ledit_tp_next:
    addi    t1, t1, 1
    bltu    t1, t2, .Ledit_tp_loop
    beqz    t0, .Ledit_keys_done
    call    mark_course_edited
    j       .Ledit_keys_done

.Lguide_store_flag:
    la      t1, frame_has_guide
    sw      t0, 0(t1)
.Ledit_keys_done:

    /* Update VBLANK-latched Sprites 0, 2, 3 before VSYNC */
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    call    update_cursor_sprite
    call    update_course_sprites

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

    /* 6b. Draw drifting clouds (PLAY mode only, DRAW_BLEND_OR over live FB) */
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t1, MODE_PLAY
    bne     t0, t1, 1f
    call    clouds_draw
1:

    /* 7. Draw transient 1-px dotted Shift guide (EDIT) or aim line (PLAY/TEST) */
    la      t0, frame_has_guide
    lw      t0, 0(t0)
    beqz    t0, .Lcheck_aim_draw
    la      a0, ctx_live_fb
    mv      a1, s5                          /* x1 = last_draw_x */
    mv      a2, s6                          /* y1 = last_draw_y */
    mv      a3, s0                          /* x2 = cur_x */
    mv      a4, s1                          /* y2 = cur_y */
    li      a5, 1                           /* width = 1 */
    li      a6, DRAW_GLYPH_DITHER50
    call    draw_line
    j       .Lskip_guide_draw

.Lcheck_aim_draw:
    call    can_aim_hit
    beqz    a0, .Lskip_guide_draw
    la      t0, ball_state
    lw      a1, BALL_OFF_FX(t0)
    lw      a2, BALL_OFF_FY(t0)
    addi    a1, a1, BALL_POS_HALF
    srai    a1, a1, BALL_POS_SHIFT          /* ball center X */
    addi    a2, a2, BALL_POS_HALF
    srai    a2, a2, BALL_POS_SHIFT          /* ball center Y */
    la      a0, ctx_live_fb
    mv      a3, s0                          /* cursor X */
    mv      a4, s1                          /* cursor Y */
    li      a5, 1                           /* width = 1 */
    li      a6, DRAW_GLYPH_WHITE            /* solid XOR aim line */
    call    draw_line

.Lskip_guide_draw:
    /* 8. Auto-clear transient status message & poll audio bip timer */
    la      t0, status_timer_frames
    lw      t1, 0(t0)
    beqz    t1, .Lno_status_tick
    addi    t1, t1, -1
    sw      t1, 0(t0)
    bnez    t1, .Lno_status_tick
    call    clear_status_row
.Lno_status_tick:
    call    bip_poll

    /* If a new Best save was deferred until the victory tune finishes, save now */
    la      t0, pending_best_save
    lw      t1, 0(t0)
    beqz    t1, .Lno_deferred_save
    la      t2, bip_active
    lw      t2, 0(t2)
    bnez    t2, .Lno_deferred_save
    sw      zero, 0(t0)
    call    save_gfp_file
.Lno_deferred_save:
    j       main_loop

.Lgolfpaint_exit:
    call    bip_stop
    la      t0, pending_best_save
    lw      t1, 0(t0)
    beqz    t1, .Lexit_no_save
    sw      zero, 0(t0)
    call    save_gfp_file
.Lexit_no_save:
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

    li      a0, 0
    j       .Lreturn_dos

/* Pre-UI CLI / file-load error exits (print to DOS console, return 1) */
.Lerr_usage:
    la      a0, str_usage
    j       .Lerr_print
.Lerr_no_disk:
    la      a0, str_err_no_disk
    j       .Lerr_print
.Lerr_bad_path:
    la      a0, str_err_bad_path
    j       .Lerr_print
.Lerr_open_vol:
    la      a0, str_err_open_vol
    j       .Lerr_print
.Lerr_parent:
    la      a0, str_err_parent
    j       .Lerr_print
.Lerr_is_dir:
    la      a0, str_err_is_dir
    j       .Lerr_print
.Lerr_bad_ext:
    la      a0, str_err_bad_ext
    j       .Lerr_print
.Lerr_bad_gfp:
    la      a0, str_err_bad_gfp
    j       .Lerr_print
.Lerr_io:
    la      a0, str_err_io
.Lerr_print:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1

.Lreturn_dos:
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
    ret
.size _start, . - _start

/* ============================================================================
 * Course Persistence & Dirty-Prompt Helpers
 * ============================================================================ */
.type mark_course_edited, @function
mark_course_edited:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    la      t0, course_meta
    lw      t2, GFP_META_OFF_BEST(t0)       /* non-zero if Best just cleared */
    sw      zero, GFP_META_OFF_BEST(t0)
    la      t0, course_dirty
    lw      t1, 0(t0)
    li      t3, 1
    sw      t3, 0(t0)
    beqz    t1, 1f                          /* dirty transitioned 0 -> 1 */
    beqz    t2, 2f                          /* Best was already 0 */
1:
    call    draw_mode_hud
2:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size mark_course_edited, . - mark_course_edited

/* save_gfp_file() -> a0 (ERR_OK or < 0)
 *   Silences audio, prints centered " SAVING " banner, writes 40-byte .gfp
 *   header + 38,400-byte backing_fb to SD, and restores the mode HUD. */
.type save_gfp_file, @function
save_gfp_file:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    call    bip_stop
    la      t0, pending_best_save
    sw      zero, 0(t0)

    /* Display centered reverse-video " SAVING " indicator */
    li      a0, 36
    li      a1, 28
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    li      a0, TEXT_ATTR_REVERSE
    li      a7, BIOS_TEXT_SET_ATTR
    ecall
    la      a0, str_saving_banner
    li      a7, BIOS_TEXT_PUTS
    ecall
    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    la      a0, course_meta
    la      a1, gfp_hdr_buf
    call    gfp_hdr_encode
    bltz    a0, .Lsgf_finish

    la      a0, parent_dir_ctx
    la      a1, tmp_file_ctx
    la      a2, target_name_buf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lsgf_create
    bltz    a0, .Lsgf_finish

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lsgf_inv

    la      a0, tmp_file_ctx
    call    oafs_file_truncate
    bltz    a0, .Lsgf_finish
    j       .Lsgf_write

.Lsgf_create:
    la      a0, parent_dir_ctx
    la      a1, tmp_file_ctx
    la      a2, target_name_buf
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    bltz    a0, .Lsgf_finish

.Lsgf_write:
    la      a0, tmp_file_ctx
    la      a1, gfp_hdr_buf
    li      a2, GFP_HEADER_SIZE
    call    oafs_file_write
    li      t0, GFP_HEADER_SIZE
    bne     a0, t0, .Lsgf_io

    la      a0, tmp_file_ctx
    la      a1, backing_fb
    li      a2, GFP_STD_PAYLOAD_SIZE
    call    oafs_file_write
    li      t0, GFP_STD_PAYLOAD_SIZE
    bne     a0, t0, .Lsgf_io

    li      a0, ERR_OK
    j       .Lsgf_finish
.Lsgf_inv:
    li      a0, ERR_INVALID_ARG
    j       .Lsgf_finish
.Lsgf_io:
    li      a0, ERR_IO
.Lsgf_finish:
    mv      s0, a0                          /* preserve return code */
    call    draw_mode_hud                   /* clear " SAVING " banner */
    mv      a0, s0
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size save_gfp_file, . - save_gfp_file

/* clear_status_row() — clears row 59 (TEXT_BUF and TEXT_ATTR) */
.type clear_status_row, @function
clear_status_row:
    li      t0, STATUS_ROW * VIDEO_TEXT_COLS
    li      t1, VIDEO_TEXT_BUF_BASE
    add     t1, t1, t0
    li      t2, VIDEO_TEXT_ATTR_BASE
    add     t2, t2, t0
    li      t3, VIDEO_TEXT_COLS
1:
    beqz    t3, 2f
    sb      zero, 0(t1)
    sb      zero, 0(t2)
    addi    t1, t1, 1
    addi    t2, t2, 1
    addi    t3, t3, -1
    j       1b
2:
    ret
.size clear_status_row, . - clear_status_row

/* show_status_msg(a0 = cstr) — prints a timed status message on row 59 */
.type show_status_msg, @function
show_status_msg:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    call    clear_status_row
    li      a0, STATUS_COL
    li      a1, STATUS_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    mv      a0, s0
    li      a7, BIOS_TEXT_PUTS
    ecall

    la      t0, status_timer_frames
    li      t1, STATUS_TIMEOUT_FRAMES
    sw      t1, 0(t0)

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size show_status_msg, . - show_status_msg

/* prompt_save_on_exit() -> a0 (1 = quit to DOS, 0 = cancel) */
.type prompt_save_on_exit, @function
prompt_save_on_exit:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    call    clear_status_row
    li      a0, STATUS_COL
    li      a1, STATUS_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    li      a0, TEXT_ATTR_REVERSE
    li      a7, BIOS_TEXT_SET_ATTR
    ecall
    la      a0, str_prompt_save
    li      a7, BIOS_TEXT_PUTS
    ecall
    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

.Lpse_wait:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, .Lpse_wait
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    bnez    t0, .Lpse_wait
    andi    t1, a0, KEY_EVENT_CODE_MASK

    li      t2, KEY_Y
    bne     t1, t2, .Lpse_check_n
    call    save_gfp_file
    bnez    a0, .Lpse_save_err
    la      t0, course_dirty
    sw      zero, 0(t0)
    la      t0, course_file_exists
    li      t1, 1
    sw      t1, 0(t0)
    li      a0, 1
    j       .Lpse_done

.Lpse_save_err:
    la      a0, str_status_save_err
    call    show_status_msg
    li      a0, 0
    j       .Lpse_done

.Lpse_check_n:
    li      t2, KEY_N
    bne     t1, t2, .Lpse_check_esc
    li      a0, 1
    j       .Lpse_done

.Lpse_check_esc:
    li      t2, KEY_ESC
    bne     t1, t2, .Lpse_wait
    call    clear_status_row
    li      a0, 0

.Lpse_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size prompt_save_on_exit, . - prompt_save_on_exit

/* ============================================================================
 * Non-Blocking Piezo Audio Bip & Multi-Note Sequencer
 *   - bip_start(a0 = freq_hz): plays a single BIP_DURATION_US tone
 *   - tune_start(a0 = note_tbl): starts { uint16_t freq, uint16_t dur_ms }[]
 *   - bip_poll(): advances note / silences tone via wrap-safe BIOS_TIME_US
 *   - bip_stop(): immediately silences tone and clears sequencer
 * ============================================================================ */
.section .text
.type bip_start, @function
bip_start:
    la      t0, tune_ptr
    sw      zero, 0(t0)
    la      t0, bip_dur_us
    li      t1, BIP_DURATION_US
    sw      t1, 0(t0)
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

.type tune_start, @function
tune_start:
    la      t0, tune_ptr
    sw      a0, 0(t0)
    lhu     t1, 2(a0)                       /* dur_ms */
    beqz    t1, bip_stop
    li      t2, 1000
    mul     t1, t1, t2                      /* dur_us */
    la      t0, bip_dur_us
    sw      t1, 0(t0)
    lhu     a0, 0(a0)                       /* freq_hz */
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
.size tune_start, . - tune_start

.type bip_stop, @function
bip_stop:
    la      t0, tune_ptr
    sw      zero, 0(t0)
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
    la      t2, bip_dur_us
    lw      t1, 0(t2)
    bltu    t0, t1, 1f

    /* Note/bip elapsed: advance tune if active, else stop */
    la      t0, tune_ptr
    lw      t1, 0(t0)
    beqz    t1, .Lbp_stop
    addi    a0, t1, 4
    tail    tune_start
.Lbp_stop:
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
    la      t0, brush_bitmaps               /* src pointer (32 B per pattern) */
    li      t1, VIDEO_SPRITE_PAT_BASE       /* dst pattern base */
    li      t2, SPRITE_PAT_TOTAL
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

    /* Load PAT_BALL with distinct pixel (outline) and mask (solid) planes */
    la      t0, ball_sprite_px
    la      t4, ball_sprite_mask
    li      t1, VIDEO_SPRITE_PAT_BASE + (PAT_BALL * SPRITE_PAT_STRIDE)
    li      t3, 8                           /* 8 words = 32 bytes per plane */
.Lball_pat_loop:
    lw      t5, 0(t0)
    sw      t5, SPRITE_PAT_PIXEL_OFF(t1)
    lw      t5, 0(t4)
    sw      t5, SPRITE_PAT_MASK_OFF(t1)
    addi    t0, t0, 4
    addi    t4, t4, 4
    addi    t1, t1, 4
    addi    t3, t3, -1
    bnez    t3, .Lball_pat_loop
    ret
.size init_brush_patterns, . - init_brush_patterns

/* ============================================================================
 * init_cloud_glyphs()
 *   Copies cloud_pat_0..3 (4 x 8 B = 32 B) from .rodata into active font RAM
 *   at glyphs CLOUD_GLYPH_0..CLOUD_GLYPH_3 (0xF2..0xF5).
 * ============================================================================ */
.type init_cloud_glyphs, @function
init_cloud_glyphs:
    la      t0, cloud_pat_0
    li      t1, VIDEO_FONT_RAM_BASE + (CLOUD_GLYPH_0 * VIDEO_FONT_GLYPH_HEIGHT)
    li      t2, (CLOUD_GLYPH_COUNT * VIDEO_FONT_GLYPH_HEIGHT) / 4
1:
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t2, t2, -1
    bnez    t2, 1b
    ret
.size init_cloud_glyphs, . - init_cloud_glyphs

/* ============================================================================
 * PRNG & Cloud Triangle Simulation (PLAY mode only)
 *   - rng_next() -> a0 (uint32_t xorshift32)
 *   - rng_range(a0=lo, a1=hi) -> a0 (int32_t in [lo, hi] inclusive)
 *   - cloud_spawn(a0=cloud_ptr, a1=is_respawn)
 *   - clouds_init(), clouds_step(), clouds_draw()
 * ============================================================================ */
.type rng_next, @function
rng_next:
    la      t0, rng_state
    lw      a0, 0(t0)
    bnez    a0, 1f
    li      a0, 0x6D2B79F5
1:
    slli    t1, a0, 13
    xor     a0, a0, t1
    srli    t1, a0, 17
    xor     a0, a0, t1
    slli    t1, a0, 5
    xor     a0, a0, t1
    sw      a0, 0(t0)
    ret
.size rng_next, . - rng_next

.type rng_range, @function
rng_range:
    bge     a0, a1, .Lrr_ret_lo
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                          /* lo */
    sub     s1, a1, a0                      /* hi - lo */
    addi    s1, s1, 1                       /* span = hi - lo + 1 */
    call    rng_next                        /* a0 = rand32 */
    remu    a0, a0, s1
    add     a0, a0, s0                      /* lo + (rand32 % span) */

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
.Lrr_ret_lo:
    ret
.size rng_range, . - rng_range

/* cloud_spawn(a0 = cloud_ptr, a1 = is_respawn) */
.type cloud_spawn, @function
cloud_spawn:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)

    mv      s0, a0                          /* cloud_ptr */

    /* Vertex 0 X: initial spawn vs off-left respawn */
    bnez    a1, .Lcs_respawn_x
    li      a0, CLOUD_SPAWN_MIN_X * CLOUD_FP_ONE
    li      a1, CLOUD_SPAWN_MAX_X * CLOUD_FP_ONE
    j       .Lcs_pick_v0x
.Lcs_respawn_x:
    li      a0, CLOUD_RESPAWN_MIN_X * CLOUD_FP_ONE
    li      a1, CLOUD_RESPAWN_MAX_X * CLOUD_FP_ONE
.Lcs_pick_v0x:
    call    rng_range
    mv      s1, a0                          /* s1 = v0x (Q24.8) */
    sw      s1, CLOUD_V_OFF_X(s0)

    /* Vertex 0 Y */
    li      a0, CLOUD_SPAWN_MIN_Y * CLOUD_FP_ONE
    li      a1, CLOUD_SPAWN_MAX_Y * CLOUD_FP_ONE
    call    rng_range
    mv      s2, a0                          /* s2 = v0y (Q24.8) */
    sw      s2, CLOUD_V_OFF_Y(s0)

    /* Vertices 1 and 2: each chooses independent width/height relative to v0 */
    addi    s3, s0, CLOUD_V_SIZE            /* &cloud->v[1] */
    li      s4, 2
.Lcs_v_loop:
    li      a0, CLOUD_WIDTH_MIN * CLOUD_FP_ONE
    li      a1, CLOUD_WIDTH_MAX * CLOUD_FP_ONE
    call    rng_range
    sub     a0, s1, a0                      /* v0x - width */
    mv      a1, s1                          /* v0x */
    call    rng_range
    sw      a0, CLOUD_V_OFF_X(s3)

    li      a0, CLOUD_HEIGHT_MIN * CLOUD_FP_ONE
    li      a1, CLOUD_HEIGHT_MAX * CLOUD_FP_ONE
    call    rng_range
    srli    s5, a0, 1                       /* height / 2 */
    sub     a0, s2, s5                      /* v0y - height/2 */
    add     a1, s2, s5                      /* v0y + height/2 */
    call    rng_range
    sw      a0, CLOUD_V_OFF_Y(s3)

    addi    s3, s3, CLOUD_V_SIZE
    addi    s4, s4, -1
    bnez    s4, .Lcs_v_loop

    /* Independent fixed-point velocities for all 3 vertices */
    mv      s3, s0
    li      s4, 3
.Lcs_vel_loop:
    li      a0, CLOUD_VX_MIN_FP
    li      a1, CLOUD_VX_MAX_FP
    call    rng_range
    sw      a0, CLOUD_V_OFF_VX(s3)

    li      a0, CLOUD_VY_MIN_FP
    li      a1, CLOUD_VY_MAX_FP
    call    rng_range
    sw      a0, CLOUD_V_OFF_VY(s3)

    addi    s3, s3, CLOUD_V_SIZE
    addi    s4, s4, -1
    bnez    s4, .Lcs_vel_loop

    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size cloud_spawn, . - cloud_spawn

/* clouds_init() — seeds PRNG and spawns all CLOUD_COUNT clouds */
.type clouds_init, @function
clouds_init:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    li      a7, BIOS_TIME_US
    ecall
    la      t0, rng_state
    lw      t1, 0(t0)
    xor     t1, t1, a0
    bnez    t1, 1f
    li      t1, 0x6D2B79F5
1:
    sw      t1, 0(t0)

    la      s0, clouds_state
    li      s1, CLOUD_COUNT
.Lci_loop:
    mv      a0, s0
    li      a1, 0                           /* initial spawn */
    call    cloud_spawn
    addi    s0, s0, CLOUD_STRIDE
    addi    s1, s1, -1
    bnez    s1, .Lci_loop

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size clouds_init, . - clouds_init

/* clouds_step() — advances all vertices and respawns clouds fully right of 640 */
.type clouds_step, @function
clouds_step:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    la      s0, clouds_state
    li      s1, CLOUD_COUNT
.Lcst_loop:
    /* Advance all 3 vertices and check if all 3 X >= 640 (in Q24.8) */
    li      t6, VIDEO_WIDTH * CLOUD_FP_ONE

    lw      t0, (0 * CLOUD_V_SIZE + CLOUD_V_OFF_X)(s0)
    lw      t1, (0 * CLOUD_V_SIZE + CLOUD_V_OFF_VX)(s0)
    add     t0, t0, t1
    sw      t0, (0 * CLOUD_V_SIZE + CLOUD_V_OFF_X)(s0)
    lw      t2, (0 * CLOUD_V_SIZE + CLOUD_V_OFF_Y)(s0)
    lw      t3, (0 * CLOUD_V_SIZE + CLOUD_V_OFF_VY)(s0)
    add     t2, t2, t3
    sw      t2, (0 * CLOUD_V_SIZE + CLOUD_V_OFF_Y)(s0)

    lw      t1, (1 * CLOUD_V_SIZE + CLOUD_V_OFF_X)(s0)
    lw      t2, (1 * CLOUD_V_SIZE + CLOUD_V_OFF_VX)(s0)
    add     t1, t1, t2
    sw      t1, (1 * CLOUD_V_SIZE + CLOUD_V_OFF_X)(s0)
    lw      t2, (1 * CLOUD_V_SIZE + CLOUD_V_OFF_Y)(s0)
    lw      t3, (1 * CLOUD_V_SIZE + CLOUD_V_OFF_VY)(s0)
    add     t2, t2, t3
    sw      t2, (1 * CLOUD_V_SIZE + CLOUD_V_OFF_Y)(s0)

    lw      t2, (2 * CLOUD_V_SIZE + CLOUD_V_OFF_X)(s0)
    lw      t3, (2 * CLOUD_V_SIZE + CLOUD_V_OFF_VX)(s0)
    add     t2, t2, t3
    sw      t2, (2 * CLOUD_V_SIZE + CLOUD_V_OFF_X)(s0)
    lw      t3, (2 * CLOUD_V_SIZE + CLOUD_V_OFF_Y)(s0)
    lw      t4, (2 * CLOUD_V_SIZE + CLOUD_V_OFF_VY)(s0)
    add     t3, t3, t4
    sw      t3, (2 * CLOUD_V_SIZE + CLOUD_V_OFF_Y)(s0)

    blt     t0, t6, .Lcst_next
    blt     t1, t6, .Lcst_next
    blt     t2, t6, .Lcst_next

    mv      a0, s0
    li      a1, 1                           /* respawn */
    call    cloud_spawn

.Lcst_next:
    addi    s0, s0, CLOUD_STRIDE
    addi    s1, s1, -1
    bnez    s1, .Lcst_loop

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size clouds_step, . - clouds_step

/* clouds_draw() — renders clouds 0..3 with CLOUD_GLYPH_0..3 via DRAW_BLEND_OR */
.type clouds_draw, @function
clouds_draw:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    la      s0, clouds_state
    li      s1, CLOUD_GLYPH_0
    li      s2, CLOUD_GLYPH_0 + CLOUD_COUNT
.Lcd_loop:
    la      a0, ctx_live_fb_or
    lw      a1, (0 * CLOUD_V_SIZE + CLOUD_V_OFF_X)(s0)
    addi    a1, a1, CLOUD_FP_HALF
    srai    a1, a1, CLOUD_FP_SHIFT
    lw      a2, (0 * CLOUD_V_SIZE + CLOUD_V_OFF_Y)(s0)
    addi    a2, a2, CLOUD_FP_HALF
    srai    a2, a2, CLOUD_FP_SHIFT
    lw      a3, (1 * CLOUD_V_SIZE + CLOUD_V_OFF_X)(s0)
    addi    a3, a3, CLOUD_FP_HALF
    srai    a3, a3, CLOUD_FP_SHIFT
    lw      a4, (1 * CLOUD_V_SIZE + CLOUD_V_OFF_Y)(s0)
    addi    a4, a4, CLOUD_FP_HALF
    srai    a4, a4, CLOUD_FP_SHIFT
    lw      a5, (2 * CLOUD_V_SIZE + CLOUD_V_OFF_X)(s0)
    addi    a5, a5, CLOUD_FP_HALF
    srai    a5, a5, CLOUD_FP_SHIFT
    lw      a6, (2 * CLOUD_V_SIZE + CLOUD_V_OFF_Y)(s0)
    addi    a6, a6, CLOUD_FP_HALF
    srai    a6, a6, CLOUD_FP_SHIFT
    mv      a7, s1
    call    draw_trifill

    addi    s0, s0, CLOUD_STRIDE
    addi    s1, s1, 1
    bltu    s1, s2, .Lcd_loop

    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size clouds_draw, . - clouds_draw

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
 * Mode & Course Helpers: is_course_playable, enter_mode, fmt_opt_u32, draw_mode_hud
 * ============================================================================ */
.type is_course_playable, @function
is_course_playable:
    la      t0, course_meta
    lw      t1, GFP_META_OFF_TEE_X(t0)
    bltz    t1, 1f
    lw      t1, GFP_META_OFF_TEE_Y(t0)
    bltz    t1, 1f
    lw      t1, GFP_META_OFF_PIN_X(t0)
    bltz    t1, 1f
    lw      t1, GFP_META_OFF_PIN_Y(t0)
    bltz    t1, 1f
    li      a0, 1
    ret
1:
    li      a0, 0
    ret
.size is_course_playable, . - is_course_playable

/* can_aim_hit() -> a0 (1 in TEST always; 1 in PLAY iff playable, !won, sleeping) */
.type can_aim_hit, @function
can_aim_hit:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    la      t0, game_mode
    lw      t0, 0(t0)
    li      t1, MODE_EDIT
    beq     t0, t1, .Lcah_no
    li      t1, MODE_TEST
    beq     t0, t1, .Lcah_yes
    call    is_course_playable
    beqz    a0, .Lcah_no
    la      t0, play_won
    lw      t0, 0(t0)
    bnez    t0, .Lcah_no
    la      t0, ball_state
    lw      a0, BALL_OFF_SLEEPING(t0)
    j       .Lcah_ret
.Lcah_yes:
    li      a0, 1
    j       .Lcah_ret
.Lcah_no:
    li      a0, 0
.Lcah_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size can_aim_hit, . - can_aim_hit

/* check_pin_goal() — tests ball center against Pin bounding box in PLAY mode.
 *   On contact: freezes ball, updates Best (persisting iff file_exists && !dirty),
 *   redraws HUD with "`r` to restart", and plays victory tune. */
.type check_pin_goal, @function
check_pin_goal:
    la      t0, ball_state
    lw      t1, BALL_OFF_FX(t0)
    lw      t2, BALL_OFF_FY(t0)
    addi    t1, t1, BALL_POS_HALF
    srai    t1, t1, BALL_POS_SHIFT          /* bx */
    addi    t2, t2, BALL_POS_HALF
    srai    t2, t2, BALL_POS_SHIFT          /* by */

    la      t3, course_meta
    lw      t4, GFP_META_OFF_PIN_X(t3)
    lw      t5, GFP_META_OFF_PIN_Y(t3)

    /* |bx - pin_x| <= 8 */
    sub     t6, t1, t4
    bgez    t6, 1f
    neg     t6, t6
1:
    li      t1, 8
    bgt     t6, t1, .Lcpg_ret

    /* pin_y - 16 <= by <= pin_y + 4 */
    addi    t1, t5, -16
    blt     t2, t1, .Lcpg_ret
    addi    t1, t5, 4
    bgt     t2, t1, .Lcpg_ret

    /* Pin contacted! */
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, play_won
    li      t1, 1
    sw      t1, 0(t0)

    la      t0, ball_state
    sw      zero, BALL_OFF_VX(t0)
    sw      zero, BALL_OFF_VY(t0)
    li      t1, 1
    sw      t1, BALL_OFF_SLEEPING(t0)

    /* Update Best if strokes > 0 && (best == 0 || strokes < best) */
    la      t0, strokes_count
    lw      t1, 0(t0)
    beqz    t1, .Lcpg_hud_tune
    la      t2, course_meta
    lw      t3, GFP_META_OFF_BEST(t2)
    beqz    t3, .Lcpg_new_best
    bgeu    t1, t3, .Lcpg_hud_tune

.Lcpg_new_best:
    sw      t1, GFP_META_OFF_BEST(t2)
    /* Defer disk save until victory tune completes iff file_exists && !dirty */
    la      t0, course_file_exists
    lw      t0, 0(t0)
    beqz    t0, .Lcpg_hud_tune
    la      t0, course_dirty
    lw      t0, 0(t0)
    bnez    t0, .Lcpg_hud_tune
    la      t0, pending_best_save
    li      t1, 1
    sw      t1, 0(t0)

.Lcpg_hud_tune:
    call    draw_mode_hud
    la      a0, victory_tune
    call    tune_start

    lw      ra, 12(sp)
    addi    sp, sp, 16
.Lcpg_ret:
    ret
.size check_pin_goal, . - check_pin_goal

/* enter_mode(a0 = new_mode) */
.type enter_mode, @function
enter_mode:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    call    bip_stop
    /* Flush any deferred Best save before switching/restarting */
    la      t0, pending_best_save
    lw      t1, 0(t0)
    beqz    t1, 1f
    sw      zero, 0(t0)
    call    save_gfp_file
1:
    la      t0, game_mode
    sw      s0, 0(t0)

    /* Reset per-mode ball, edit-guide & win state */
    la      t0, strokes_count
    sw      zero, 0(t0)
    la      t0, play_won
    sw      zero, 0(t0)
    la      t0, status_timer_frames
    sw      zero, 0(t0)
    la      t0, has_last_draw
    sw      zero, 0(t0)
    la      t0, frame_has_guide
    sw      zero, 0(t0)

    li      t1, MODE_PLAY
    beq     s0, t1, .Lem_play
    li      t1, MODE_TEST
    beq     s0, t1, .Lem_test
    j       .Lem_hud

.Lem_play:
    call    clouds_init
    call    is_course_playable
    beqz    a0, .Lem_hud
    la      t0, course_meta
    lw      a1, GFP_META_OFF_TEE_X(t0)
    lw      a2, GFP_META_OFF_TEE_Y(t0)
    addi    a2, a2, -TEE_BALL_SPAWN_DY
    bgez    a2, 1f
    li      a2, 8
1:
    la      a0, ball_state
    call    ball_init
    j       .Lem_hud

.Lem_test:
    la      t0, course_meta
    lw      a1, GFP_META_OFF_TEE_X(t0)
    lw      a2, GFP_META_OFF_TEE_Y(t0)
    bltz    a1, .Lem_test_center
    bltz    a2, .Lem_test_center
    addi    a2, a2, -TEE_BALL_SPAWN_DY
    bgez    a2, 2f
    li      a2, 8
2:
    la      a0, ball_state
    call    ball_init
    j       .Lem_hud

.Lem_test_center:
    la      a0, ball_state
    li      a1, VIDEO_WIDTH / 2
    li      a2, VIDEO_HEIGHT / 2
    call    ball_init

.Lem_hud:
    call    draw_mode_hud
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size enter_mode, . - enter_mode

/* fmt_opt_u32(a0 = val, a1 = dst) -> a0 = next_dst ("?" if 0, else decimal) */
.type fmt_opt_u32, @function
fmt_opt_u32:
    bnez    a0, .Lfou_num
    li      t0, '?'
    sb      t0, 0(a1)
    addi    a0, a1, 1
    ret
.Lfou_num:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a1
    li      a2, 12
    call    str_u32_to_dec
    add     a0, s0, a0
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size fmt_opt_u32, . - fmt_opt_u32

/* str_append(a0 = dst, a1 = src) -> a0 = next_dst (copies without NUL) */
.type str_append, @function
str_append:
1:
    lbu     t0, 0(a1)
    beqz    t0, 2f
    sb      t0, 0(a0)
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       1b
2:
    ret
.size str_append, . - str_append

/* draw_mode_hud() — clears text overlay and renders HUD for current game_mode */
.type draw_mode_hud, @function
draw_mode_hud:
    addi    sp, sp, -96
    sw      ra, 92(sp)
    sw      s0, 88(sp)
    sw      s1, 84(sp)
    /* 0(sp)..79(sp) = 80-byte line buffer */

    li      a7, BIOS_TEXT_CLEAR
    ecall

    la      t0, game_mode
    lw      s0, 0(t0)

    li      t1, MODE_PLAY
    beq     s0, t1, .Ldmh_play
    li      t1, MODE_EDIT
    beq     s0, t1, .Ldmh_edit

    /* MODE_TEST: title on row 2, F1 hint on row 58 */
    li      a0, 28
    li      a1, TITLE_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_title_test
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, HELP_HINT_COL
    li      a1, HELP_HINT_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_help_hint
    li      a7, BIOS_TEXT_PUTS
    ecall
    j       .Ldmh_done

.Ldmh_play:
    /* PLAY: no title/mode; centered "Par: X  Strokes: Y  Best: Z" on row 58 */
    call    is_course_playable
    bnez    a0, .Ldmh_play_chk_win
    li      a0, 19
    li      a1, 28
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_err_no_tee_pin
    li      a7, BIOS_TEXT_PUTS
    ecall
    j       .Ldmh_play_hud

.Ldmh_play_chk_win:
    la      t0, play_won
    lw      t0, 0(t0)
    beqz    t0, .Ldmh_play_hud
    li      a0, 33
    li      a1, 28
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_r_to_restart
    li      a7, BIOS_TEXT_PUTS
    ecall

.Ldmh_play_hud:
    mv      a0, sp
    la      a1, str_lbl_par
    call    str_append
    mv      s1, a0
    la      t0, course_meta
    lw      a0, GFP_META_OFF_PAR(t0)
    mv      a1, s1
    call    fmt_opt_u32
    la      a1, str_lbl_strokes
    call    str_append
    mv      s1, a0
    la      t0, strokes_count
    lw      a0, 0(t0)
    mv      a1, s1
    li      a2, 12
    call    str_u32_to_dec
    add     a0, s1, a0
    la      a1, str_lbl_best
    call    str_append
    mv      s1, a0
    la      t0, course_meta
    lw      a0, GFP_META_OFF_BEST(t0)
    mv      a1, s1
    call    fmt_opt_u32
    sb      zero, 0(a0)

    /* Center line on row 58: col = (80 - len) / 2 */
    sub     t0, a0, sp
    li      t1, VIDEO_TEXT_COLS
    sub     t0, t1, t0
    srli    a0, t0, 1
    li      a1, STROKES_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    mv      a0, sp
    li      a7, BIOS_TEXT_PUTS
    ecall
    j       .Ldmh_done

.Ldmh_edit:
    /* EDIT: title (+ [Modified] if dirty) on row 2; Par/Best + F1 on row 58 */
    li      a0, 28
    li      a1, TITLE_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_title_edit
    li      a7, BIOS_TEXT_PUTS
    ecall

    la      t0, course_dirty
    lw      t0, 0(t0)
    beqz    t0, 1f
    li      a0, 54
    li      a1, TITLE_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_modified
    li      a7, BIOS_TEXT_PUTS
    ecall
1:
    mv      a0, sp
    la      a1, str_lbl_par
    call    str_append
    mv      s1, a0
    la      t0, course_meta
    lw      a0, GFP_META_OFF_PAR(t0)
    mv      a1, s1
    call    fmt_opt_u32
    la      a1, str_lbl_best
    call    str_append
    mv      s1, a0
    la      t0, course_meta
    lw      a0, GFP_META_OFF_BEST(t0)
    mv      a1, s1
    call    fmt_opt_u32
    sb      zero, 0(a0)

    sub     t0, a0, sp
    li      t1, VIDEO_TEXT_COLS
    sub     t0, t1, t0
    srli    a0, t0, 1
    li      a1, STROKES_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    mv      a0, sp
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, HELP_HINT_COL
    li      a1, HELP_HINT_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_help_hint
    li      a7, BIOS_TEXT_PUTS
    ecall

.Ldmh_done:
    lw      s1, 84(sp)
    lw      s0, 88(sp)
    lw      ra, 92(sp)
    addi    sp, sp, 96
    ret
.size draw_mode_hud, . - draw_mode_hud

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

    call    draw_mode_hud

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

    /* Use brush_idx in EDIT mode, PAT_CROSSHAIR in PLAY/TEST */
    la      t2, game_mode
    lw      t2, 0(t2)
    li      t3, MODE_EDIT
    beq     t2, t3, 1f
    li      a2, PAT_CROSSHAIR
1:
    li      t2, VIDEO_SPRITE_OAM_BASE
    sw      t0, SPRITE_OAM_OFF_X(t2)        /* atomic (x, y) update */
    sb      a2, SPRITE_OAM_OFF_PAT(t2)
    li      t3, SPRITE_FLAG_ENABLE | SPRITE_BLEND_XOR
    sb      t3, SPRITE_OAM_OFF_FLAGS(t2)
    ret
.size update_cursor_sprite, . - update_cursor_sprite

/* ============================================================================
 * update_course_sprites()
 *   Updates Sprite 2 (Tee sign) and Sprite 3 (Pin flag) from `course_meta`.
 *   Bottom of each 16x16 post aligns to (x, y) via (x - 8, y - 15).
 * ============================================================================ */
.type update_course_sprites, @function
update_course_sprites:
    la      t4, course_meta

    /* Sprite 2: Tee */
    li      t2, VIDEO_SPRITE_OAM_BASE + (2 * SPRITE_OAM_STRIDE)
    lw      t0, GFP_META_OFF_TEE_X(t4)
    lw      t1, GFP_META_OFF_TEE_Y(t4)
    bltz    t0, .Lucs_hide_tee
    bltz    t1, .Lucs_hide_tee
    addi    t0, t0, -8
    addi    t1, t1, -15
    slli    t0, t0, 16
    srli    t0, t0, 16
    slli    t1, t1, 16
    or      t0, t0, t1
    sw      t0, SPRITE_OAM_OFF_X(t2)
    li      t3, PAT_TEE
    sb      t3, SPRITE_OAM_OFF_PAT(t2)
    li      t3, SPRITE_FLAG_ENABLE | SPRITE_BLEND_XOR
    sb      t3, SPRITE_OAM_OFF_FLAGS(t2)
    j       .Lucs_pin
.Lucs_hide_tee:
    sw      zero, 0(t2)
    sw      zero, 4(t2)

.Lucs_pin:
    /* Sprite 3: Pin */
    li      t2, VIDEO_SPRITE_OAM_BASE + (3 * SPRITE_OAM_STRIDE)
    lw      t0, GFP_META_OFF_PIN_X(t4)
    lw      t1, GFP_META_OFF_PIN_Y(t4)
    bltz    t0, .Lucs_hide_pin
    bltz    t1, .Lucs_hide_pin
    addi    t0, t0, -8
    addi    t1, t1, -15
    slli    t0, t0, 16
    srli    t0, t0, 16
    slli    t1, t1, 16
    or      t0, t0, t1
    sw      t0, SPRITE_OAM_OFF_X(t2)
    li      t3, PAT_PIN
    sb      t3, SPRITE_OAM_OFF_PAT(t2)
    li      t3, SPRITE_FLAG_ENABLE | SPRITE_BLEND_XOR
    sb      t3, SPRITE_OAM_OFF_FLAGS(t2)
    ret
.Lucs_hide_pin:
    sw      zero, 0(t2)
    sw      zero, 4(t2)
    ret
.size update_course_sprites, . - update_course_sprites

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
    li      t3, PAT_BALL
    sb      t3, SPRITE_OAM_OFF_PAT(t2)
    li      t3, SPRITE_FLAG_ENABLE | SPRITE_BLEND_OPAQUE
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
    .word   DRAW_BLEND_XOR

.balign 4
ctx_live_fb_or:
    .word   VIDEO_FRAMEBUF_BASE
    .word   VIDEO_FONT_RAM_BASE
    .word   DRAW_BLEND_OR

golf_ball_cfg:
    .word   ball_mask_hard
    .word   ball_mask_ground
    .word   ball_mask_feeler
    .word   GOLF_BALL_RESTITUTION_Q8
    .word   GOLF_BALL_V_BOUNCE_MIN
    .word   GOLF_BALL_IMPACT_TANG_Q8
    .word   GOLF_BALL_ROLL_DRAG_Q8

str_title:
    .asciz  "Oasis32 GolfPaint"
str_title_edit:
    .asciz  "Oasis32 GolfPaint [EDIT]"
str_title_test:
    .asciz  "Oasis32 GolfPaint [TEST]"
str_modified:
    .asciz  "[Modified]"
str_lbl_par:
    .asciz  "Par: "
str_lbl_strokes:
    .asciz  "  Strokes: "
str_lbl_best:
    .asciz  "  Best: "
str_err_no_tee_pin:
    .asciz  "Course needs Tee and Pin (press M to edit)"
str_r_to_restart:
    .asciz  "`r` to restart"
str_help_hint:
    .asciz  "F1 for help"

/* Victory tune: { uint16_t freq_hz, uint16_t dur_ms }, terminated by {0, 0} */
.balign 4
victory_tune:
    .hword  523, 100                        /* C5 */
    .hword  659, 100                        /* E5 */
    .hword  784, 100                        /* G5 */
    .hword  1047, 220                       /* C6 */
    .hword  0, 0
str_pencil:
    .asciz  "Pencil"
str_eraser:
    .asciz  "Eraser"
str_hud_blank:
    .asciz  "                                             "

str_gfp_ext:            .asciz ".gfp"
str_usage:              .asciz "Usage: golfpaint <file.gfp>\n"
str_err_no_disk:        .asciz "golfpaint: no disk mounted\n"
str_err_bad_path:       .asciz "golfpaint: invalid path\n"
str_err_open_vol:       .asciz "golfpaint: failed to open volume\n"
str_err_parent:         .asciz "golfpaint: parent directory not found\n"
str_err_is_dir:         .asciz "golfpaint: path is a directory\n"
str_err_bad_ext:        .asciz "golfpaint: filename must end with .gfp\n"
str_err_bad_gfp:        .asciz "golfpaint: invalid .gfp file\n"
str_err_io:             .asciz "golfpaint: disk I/O error\n"
str_status_saved:       .asciz "Saved"
str_status_save_err:    .asciz "Save error!"
str_saving_banner:      .asciz " SAVING "
str_prompt_save:        .asciz " Unsaved changes! Save? (y/n, Esc=cancel) "

str_help_screen:
    .ascii  "Oasis32 GolfPaint  (Usage: golfpaint <file.gfp>)\n"
    .ascii  "\n"
    .ascii  "Global Keys:\n"
    .ascii  "  M: Cycle mode (PLAY -> EDIT -> TEST)\n"
    .ascii  "  S: Save .gfp course file\n"
    .ascii  "  F1: This help screen\n"
    .ascii  "  ESC: Quit to DOS (prompts to save if dirty in EDIT)\n\n"
    .ascii  "PLAY Mode:\n"
    .ascii  "  Left click (when dotted aim line shown): Hit ball (+1 Stroke)\n"
    .ascii  "  R: Restart from Tee at any time\n\n"
    .ascii  "EDIT Mode:\n"
    .ascii  "  Left click/drag: Paint terrain     Right click/drag: Erase\n"
    .ascii  "  LShift + click: Straight line from last draw/erase point\n"
    .ascii  "  Scroll wheel: Change brush size (2x2..16x16)\n"
    .ascii  "  Hold T / P: Drag Tee / Pin to cursor  + / -: Adjust Par\n"
    .ascii  "  Backspace: Clear course to 2 px border\n\n"
    .ascii  "TEST Mode:\n"
    .ascii  "  Aim & hit anytime (even mid-flight), plus D to drop at cursor\n"
    .ascii  "  (does not track Strokes or update Best)\n\n"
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

    /* Pattern 8 (PAT_CROSSHAIR): 16x16 crosshair centered at (8, 8) */
    brush_row "................"
    brush_row "........#......."
    brush_row "........#......."
    brush_row "........#......."
    brush_row "........#......."
    brush_row "........#......."
    brush_row "................"
    brush_row "................"
    brush_row "..#####...#####."
    brush_row "................"
    brush_row "................"
    brush_row "........#......."
    brush_row "........#......."
    brush_row "........#......."
    brush_row "........#......."
    brush_row "........#......."

    /* Pattern 9 (PAT_TEE): 16x16 Tee sign (vertical post + rectangle on top) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "....########...."
    brush_row "....#......#...."
    brush_row "....#......#...."
    brush_row "....#......#...."
    brush_row "....########...."
    brush_row ".......##......."
    brush_row ".......##......."
    brush_row ".......##......."
    brush_row ".......##......."
    brush_row ".......##......."
    brush_row ".......##......."
    brush_row ".......##......."
    brush_row ".....######....."

    /* Pattern 10 (PAT_PIN): 16x16 Pin flag (vertical post + triangle flag) */
    brush_row ".......#........"
    brush_row ".......##......."
    brush_row ".......####....."
    brush_row ".......######..."
    brush_row ".......########."
    brush_row ".......######..."
    brush_row ".......####....."
    brush_row ".......##......."
    brush_row ".......#........"
    brush_row ".......#........"
    brush_row ".......#........"
    brush_row ".......#........"
    brush_row ".......#........"
    brush_row ".......#........"
    brush_row ".......#........"
    brush_row ".....#####......"

/* ============================================================================
 * Ball Sprite & Physics Sensor Patterns (forked from brush_bitmaps)
 *   - ball_sprite_px / ball_sprite_mask: loaded into PAT_BALL (OPAQUE blend)
 *   - ball_mask_hard / ball_mask_ground / ball_mask_feeler: passed to
 *     ball_step_frame via golf_ball_cfg
 * ============================================================================ */
.balign 4
ball_sprite_px:
    /* 10x10 hollow circle outline centered at (7.5, 7.5) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "......####......"
    brush_row "....########...."
    brush_row "....##....##...."
    brush_row "...##......##..."
    brush_row "...##......##..."
    brush_row "...##......##..."
    brush_row "...##......##..."
    brush_row "....##....##...."
    brush_row "....########...."
    brush_row "......####......"
    brush_row "................"
    brush_row "................"
    brush_row "................"

ball_sprite_mask:
ball_mask_hard:
    /* 10x10 hard contact sensor mask */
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

ball_mask_ground:
    /* 12x12 grounded halo sensor mask */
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

ball_mask_feeler:
    /* 16x16 smoothed normal feeler sensor mask */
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

/* 8x8 cloud glyph patterns copied to VIDEO_FONT_RAM[CLOUD_GLYPH_0..3] */
.balign 4
cloud_pat_0:
    /* CLOUD_GLYPH_0 (0xF2) */
    font_row "#...#..."
    font_row "........"
    font_row "..#...#."
    font_row "........"
    font_row "#...#..."
    font_row "........"
    font_row "..#...#."
    font_row "........"

cloud_pat_1:
    /* CLOUD_GLYPH_1 (0xF3) */
    font_row "..#...#."
    font_row "........"
    font_row "#...#..."
    font_row "........"
    font_row "..#...#."
    font_row "........"
    font_row "#...#..."
    font_row "........"

cloud_pat_2:
    /* CLOUD_GLYPH_2 (0xF4) */
    font_row "........"
    font_row ".#...#.."
    font_row "........"
    font_row "...#...#"
    font_row "........"
    font_row ".#...#.."
    font_row "........"
    font_row "...#...#"

cloud_pat_3:
    /* CLOUD_GLYPH_3 (0xF5) */
    font_row "........"
    font_row "...#...#"
    font_row "........"
    font_row ".#...#.."
    font_row "........"
    font_row "...#...#"
    font_row "........"
    font_row ".#...#.."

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
bip_dur_us:
    .space  4
tune_ptr:
    .space  4
game_mode:
    .space  4
play_won:
    .space  4
pending_best_save:
    .space  4
status_timer_frames:
    .space  4
course_file_exists:
    .space  4
course_dirty:
    .space  4
.balign 4
course_meta:
    .space  GFP_META_SIZE
.balign 4
gfp_hdr_buf:
    .space  GFP_HEADER_SIZE
.balign 4
disk_ctx:
    .space  OAFS_DISK_SIZE
.balign 4
parent_dir_ctx:
    .space  OAFS_FILE_SIZE
.balign 4
tmp_file_ctx:
    .space  OAFS_FILE_SIZE
.balign 4
cwd_buf:
    .space  PATH_BUF_SIZE
abs_path_buf:
    .space  PATH_BUF_SIZE
target_name_buf:
    .space  PATH_COMPONENT_BUF_SIZE
.balign 4
kbd_state_buf:
    .space  KEY_STATE_BUF_SIZE
.balign 4
ball_state:
    .space  BALL_STATE_SIZE
.balign 4
rng_state:
    .space  4
.balign 4
clouds_state:
    .space  (CLOUD_COUNT * CLOUD_STRIDE)
.balign 4
backing_fb:
    .space  VIDEO_FRAMEBUF_SIZE
