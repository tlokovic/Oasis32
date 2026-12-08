/*
 * ============================================================================
 * Oasis32 DOS Utility — `fontedit` (Interactive 8x8 Font Editor)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/fontedit` (DOS executable).
 *
 * Usage:
 *   fontedit <file>
 *
 * Behavior:
 *   - Validates `<file>` up front (if it already exists) before leaving DOS UI.
 *   - Resets FONT_RAM to the BIOS CP437 default and keeps a RAM copy for the
 *     read-only Reference Glyph pane; if `<file>` exists, loads it live into
 *     FONT_RAM so every pixel edit updates the entire screen immediately.
 *   - 80x60 text-mode UI with char 0x00 / reverse 0x00 borders & pixel cells,
 *     16x16 glyph picker with blinking hardware cursor, 8x8 Edit Glyph grid,
 *     8x8 Reference Glyph grid, 74x23 scrollable sample-text pane (from
 *     `sample_text.txt`), Hardware Sprite 0 mouse pointer, and row-59 hint /
 *     status bar with unsaved-changes "Save? (y/n)" prompt on Esc.
 *
 * Reference: docs/FontFormat.md, docs/DOS.md, docs/ProgrammersReference.md
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"
#include "dos_abi.h"
#include "font_format.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

/* ----------------------------------------------------------------------------
 * 80x60 UI Geometry Constants (matching docs/FutureWork.md mockup)
 * ---------------------------------------------------------------------------- */
#define PICKER_BOX_X            13
#define PICKER_BOX_Y            6
#define PICKER_BOX_W            18
#define PICKER_BOX_H            18
#define PICKER_INT_X            14
#define PICKER_INT_Y            7

#define EDIT_BOX_X              51
#define EDIT_BOX_Y              6
#define EDIT_BOX_W              10
#define EDIT_BOX_H              10
#define EDIT_INT_X              52
#define EDIT_INT_Y              7

#define REF_BOX_X               51
#define REF_BOX_Y               20
#define REF_BOX_W               10
#define REF_BOX_H               10
#define REF_INT_X               52
#define REF_INT_Y               21

#define SAMPLE_BOX_X            2
#define SAMPLE_BOX_Y            33
#define SAMPLE_BOX_W            76
#define SAMPLE_BOX_H            25
#define SAMPLE_INT_X            3
#define SAMPLE_INT_Y            34
#define SAMPLE_INT_W            74
#define SAMPLE_INT_H            23

#define STATUS_ROW              59
#define STATUS_COL_LEFT         2
#define STATUS_COL_RIGHT        77

#define SAMPLE_MAX_LINES        256
#define WHEEL_SCROLL_LINES      3

#define DRAG_NONE               0
#define DRAG_DRAW               1
#define DRAG_ERASE              2
#define DRAG_PICK               3

#define CURSOR_BLINK_FRAMES     20

/* Assemble-time 16-pixel sprite row encoders (char 0 -> bit 0 LSB):
 *   '.' = transparent (mask=0, pixel=0)
 *   '#' = opaque black outline (mask=1, pixel=0)
 *   '@' = opaque white interior (mask=1, pixel=1) */
.macro cursor_pix_row str
    .set _p_val, 0
    .set _p_bit, 1
    .irpc _c, "\str"
        .ifc "\_c", "@"
            .set _p_val, _p_val | _p_bit
        .endif
        .set _p_bit, _p_bit << 1
    .endr
    .hword _p_val
.endm

.macro cursor_msk_row str
    .set _m_val, 0
    .set _m_bit, 1
    .irpc _c, "\str"
        .ifc "\_c", "@"
            .set _m_val, _m_val | _m_bit
        .endif
        .ifc "\_c", "#"
            .set _m_val, _m_val | _m_bit
        .endif
        .set _m_bit, _m_bit << 1
    .endr
    .hword _m_val
.endm

/* ============================================================================
 * Entry Point (`_start`)
 * ============================================================================
 * Main-loop callee-saved register assignments:
 *   s0 = cur_glyph        (0..255)
 *   s1 = dirty            (0 = clean, 1 = unsaved edits)
 *   s2 = prompt_mode      (0 = editing, 1 = "Save? (y/n)" confirmation)
 *   s3 = drag_mode        (0 = none, 1 = draw, 2 = erase)
 *   s4 = scroll_top       (top visible line index in sample_text)
 *   s5 = total_lines      (total parsed lines in sample_text)
 *   s6 = loaded_from_file (0 = new file, 1 = loaded existing .font)
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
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

    mv      s0, a0                              /* s0 = argc */
    mv      s1, a1                              /* s1 = argv */

    /* Zero .bss */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    /* Require exactly 1 argument (argc == 2) */
    li      t0, 2
    bne     s0, t0, .Lerr_usage

    lw      s2, 4(s1)                           /* s2 = argv[1] */

    /* 1. Get DOS CWD and resolve path */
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

    /* 2. Open user OasisFS volume */
    la      a0, disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lerr_open_vol

    /* 3. Walk to parent directory and isolate final filename */
    la      a0, disk_ctx
    la      a1, parent_dir_ctx
    call    oafs_file_open_root
    bltz    a0, .Lerr_io

    la      s3, abs_path_buf                    /* s3 = path cursor */
.Lwalk_parent:
    mv      a0, s3
    la      a1, target_name_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    bltz    a0, .Lerr_bad_path
    beqz    a1, .Lerr_is_dir                    /* "/" itself */
    mv      s3, a0                              /* s3 = remaining cursor */
    beqz    s3, .Lwalk_at_target                /* last component -> target_name_buf */

    /* Intermediate directory component */
    la      a0, parent_dir_ctx
    la      a1, tmp_file_ctx
    la      a2, target_name_buf
    call    oafs_dir_open
    bltz    a0, .Lerr_parent_missing
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lerr_parent_missing

    /* Copy tmp_file_ctx -> parent_dir_ctx (16 bytes = 4 words) */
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
    /* 3b. Enforce ".font" filename extension (at least 1 char before ".font") */
    la      a0, target_name_buf
    call    str_len
    li      t0, 6
    bltu    a0, t0, .Lerr_bad_ext
    la      t1, target_name_buf
    add     a0, t1, a0
    addi    a0, a0, -5
    la      a1, str_font_ext
    call    str_eq
    beqz    a0, .Lerr_bad_ext

    /* 4. Probe target file: if it exists, read and validate before entering UI */
    li      s6, 0                               /* loaded_from_file = 0 */
    la      a0, parent_dir_ctx
    la      a1, tmp_file_ctx
    la      a2, target_name_buf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lenter_ui                  /* new file: create on save */
    bltz    a0, .Lerr_io

    /* Existing entry must not be a directory */
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lerr_is_dir

    /* Stat & require exact FONT_FILE_SIZE */
    la      a0, tmp_file_ctx
    call    oafs_file_stat
    bltz    a0, .Lerr_io
    li      t0, FONT_FILE_SIZE
    bne     a1, t0, .Lerr_invalid_font

    /* Read complete .font file into file_buf */
    la      a0, tmp_file_ctx
    la      a1, file_buf
    li      a2, FONT_FILE_SIZE
    call    oafs_file_read
    li      t0, FONT_FILE_SIZE
    bne     a0, t0, .Lerr_io

    /* Validate header via oasis32_font */
    la      a0, file_buf
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    bnez    a0, .Lerr_invalid_font

    li      s6, 1                               /* loaded_from_file = 1 */

/* ============================================================================
 * Enter Full-Screen Editor UI
 * ============================================================================ */
.Lenter_ui:
    /* Disable DOS split-pane UI */
    li      a0, 0
    li      a7, DOS_SET_GUI_ENABLED
    ecall

    /* Clear 640x480 bitmap framebuffer */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
.Lclear_fb:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lclear_fb

    /* Disable all 16 hardware sprites and enable all display layers */
    call    clear_all_sprites
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_LATCH_OAM_BIT
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    /* Reset to BIOS-standard font and snapshot it into bios_ref_font */
    li      a7, BIOS_VIDEO_RESET_FONT
    ecall

    li      a0, VIDEO_FONT_RAM_BASE
    la      a1, bios_ref_font
    call    copy_font_2k

    /* If an existing .font file was loaded, install it live into FONT_RAM */
    beqz    s6, .Lfont_ready
    la      a0, file_buf + FONT_HEADER_OFF_DATA
    li      a1, VIDEO_FONT_RAM_BASE
    call    copy_font_2k
.Lfont_ready:

    /* Clear text grid and parse embedded sample_text.txt */
    li      a7, BIOS_TEXT_CLEAR
    ecall
    call    parse_sample_text
    mv      s5, a0                              /* s5 = total_lines */

    /* Initialize Hardware Sprite 0 mouse pointer */
    call    init_mouse_sprite

    /* Flush stale input queues */
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall

    /* Initial editor state */
    li      s0, 'A'                             /* cur_glyph = 'A' (0x41) */
    li      s1, 0                               /* dirty = 0 */
    li      s2, 0                               /* prompt_mode = 0 */
    li      s3, DRAG_NONE                       /* drag_mode = none */
    li      s4, 0                               /* scroll_top = 0 */

    /* Draw static chrome, 16x16 picker, 8x8 grids, sample pane, and hint bar */
    call    draw_static_ui
    mv      a0, s0
    call    select_glyph_ui
    mv      a0, s4
    mv      a1, s5
    call    render_sample_pane
    la      a0, str_status_empty
    mv      a1, s1
    call    render_hint_bar

    /* Enable blinking hardware cursor on the active picker cell */
    li      a0, 1
    li      a1, CURSOR_BLINK_FRAMES
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

/* ============================================================================
 * Main 60 Hz Interactive Event Loop
 * ============================================================================ */
.Lmain_loop:
    /* 1. Poll keyboard events */
.Lpoll_kbd:
    li      a7, BIOS_KEYBOARD_TRY_READ
    ecall
    bltz    a0, .Lpoll_mouse_btn

    /* Ignore key releases */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, .Lpoll_kbd

    mv      t3, a0                              /* t3 = full key_event */
    andi    t1, a0, KEY_EVENT_CODE_MASK         /* t1 = keycode */
    li      t2, KEY_EVENT_REPEAT_BIT
    and     t2, a0, t2                          /* t2 = nonzero if repeat */

    bnez    s2, .Lkbd_prompt_mode

    /* --- Normal Editing Mode --- */
    /* Arrow keys (allow typematic repeat) */
    li      t0, KEY_LEFT
    beq     t1, t0, .Lkey_left
    li      t0, KEY_RIGHT
    beq     t1, t0, .Lkey_right
    li      t0, KEY_UP
    beq     t1, t0, .Lkey_up
    li      t0, KEY_DOWN
    beq     t1, t0, .Lkey_down

    /* Ignore typematic repeats for Save / Esc */
    bnez    t2, .Lpoll_kbd

    li      t0, KEY_S
    beq     t1, t0, .Lkey_save
    li      t0, KEY_ESC
    beq     t1, t0, .Lkey_esc
    j       .Lpoll_kbd

.Lkey_left:
    andi    t0, s0, 0x0F
    beqz    t0, .Lpoll_kbd
    addi    s0, s0, -1
    mv      a0, s0
    call    select_glyph_ui
    j       .Lpoll_kbd

.Lkey_right:
    andi    t0, s0, 0x0F
    li      t1, 15
    beq     t0, t1, .Lpoll_kbd
    addi    s0, s0, 1
    mv      a0, s0
    call    select_glyph_ui
    j       .Lpoll_kbd

.Lkey_up:
    srli    t0, s0, 4
    beqz    t0, .Lpoll_kbd
    addi    s0, s0, -16
    mv      a0, s0
    call    select_glyph_ui
    j       .Lpoll_kbd

.Lkey_down:
    srli    t0, s0, 4
    li      t1, 15
    beq     t0, t1, .Lpoll_kbd
    addi    s0, s0, 16
    mv      a0, s0
    call    select_glyph_ui
    j       .Lpoll_kbd

.Lkey_save:
    /* Ignore Ctrl/Alt-modified 's' */
    srli    t0, t3, KEY_EVENT_MOD_SHIFT
    andi    t0, t0, (KEY_MOD_LCTRL | KEY_MOD_RCTRL | KEY_MOD_LALT | KEY_MOD_RALT)
    bnez    t0, .Lpoll_kbd

    call    save_font_file
    bltz    a0, .Lsave_failed
    li      s1, 0                               /* dirty = 0 */
    la      a0, str_status_saved
    mv      a1, s1
    call    render_hint_bar
    j       .Lpoll_kbd

.Lsave_failed:
    la      a0, str_status_save_err
    mv      a1, s1
    call    render_hint_bar
    j       .Lpoll_kbd

.Lkey_esc:
    beqz    s1, .Lexit_ui_ok                    /* clean -> exit immediately */
    li      s2, 1                               /* prompt_mode = 1 */
    li      s3, DRAG_NONE
    call    render_prompt_bar
    j       .Lpoll_kbd

    /* --- Unsaved-Changes Confirmation Mode ("Save? (y/n)") --- */
.Lkbd_prompt_mode:
    bnez    t2, .Lpoll_kbd                      /* ignore repeats */
    li      t0, KEY_Y
    beq     t1, t0, .Lprompt_yes
    li      t0, KEY_N
    beq     t1, t0, .Lexit_ui_ok
    li      t0, KEY_ESC
    beq     t1, t0, .Lprompt_cancel
    j       .Lpoll_kbd

.Lprompt_yes:
    call    save_font_file
    bgez    a0, .Lexit_ui_ok
    li      s2, 0                               /* save failed -> stay in editor */
    la      a0, str_status_save_err
    mv      a1, s1
    call    render_hint_bar
    j       .Lpoll_kbd

.Lprompt_cancel:
    li      s2, 0
    la      a0, str_status_empty
    mv      a1, s1
    call    render_hint_bar
    j       .Lpoll_kbd

    /* 2. Poll mouse button transitions */
.Lpoll_mouse_btn:
    li      a7, BIOS_MOUSE_BUTTON_TRY_READ
    ecall
    bltz    a0, .Lpoll_mouse_pos

    mv      t0, a0                              /* btn_event */
    mv      t1, a1                              /* x (0..639) */
    mv      t2, a2                              /* y (0..479) */

    andi    t3, t0, MOUSE_EVENT_BTN_MASK        /* changed button mask */
    li      t4, MOUSE_EVENT_DOWN_BIT
    and     t4, t0, t4                          /* nonzero = press */

    /* Handle button release: stop active drag */
    beqz    t4, .Lmouse_btn_up

    /* Ignore clicks while confirm prompt is active */
    bnez    s2, .Lpoll_mouse_btn

    /* Convert pixel (x, y) to text cell (col, row) */
    srli    t1, t1, 3                           /* col = x >> 3 */
    srli    t2, t2, 3                           /* row = y >> 3 */

    /* Left click: picker or edit grid draw */
    li      t5, MOUSE_BTN_LEFT
    beq     t3, t5, .Lmouse_left_down

    /* Right click: edit grid erase */
    li      t5, MOUSE_BTN_RIGHT
    beq     t3, t5, .Lmouse_right_down
    j       .Lpoll_mouse_btn

.Lmouse_btn_up:
    li      t5, MOUSE_BTN_LEFT
    bne     t3, t5, 1f
    li      t6, DRAG_DRAW
    beq     s3, t6, .Lclear_left_drag
    li      t6, DRAG_PICK
    bne     s3, t6, 1f
.Lclear_left_drag:
    li      s3, DRAG_NONE
1:
    li      t5, MOUSE_BTN_RIGHT
    bne     t3, t5, .Lpoll_mouse_btn
    li      t6, DRAG_ERASE
    bne     s3, t6, .Lpoll_mouse_btn
    li      s3, DRAG_NONE
    j       .Lpoll_mouse_btn

.Lmouse_left_down:
    /* Check 16x16 picker interior: cols 14..29, rows 7..22 */
    addi    t4, t1, -PICKER_INT_X
    li      t5, 16
    bgeu    t4, t5, .Lcheck_edit_draw
    addi    t6, t2, -PICKER_INT_Y
    bgeu    t6, t5, .Lcheck_edit_draw

    li      s3, DRAG_PICK
    slli    t6, t6, 4
    or      s0, t6, t4                          /* cur_glyph = (row<<4) | col */
    mv      a0, s0
    call    select_glyph_ui
    j       .Lpoll_mouse_btn

.Lcheck_edit_draw:
    /* Check 8x8 edit grid interior: cols 52..59, rows 7..14 */
    addi    t4, t1, -EDIT_INT_X
    li      t5, 8
    bgeu    t4, t5, .Lpoll_mouse_btn
    addi    t6, t2, -EDIT_INT_Y
    bgeu    t6, t5, .Lpoll_mouse_btn

    li      s3, DRAG_DRAW
    mv      a0, s0                              /* glyph */
    mv      a1, t4                              /* px */
    mv      a2, t6                              /* py */
    li      a3, 1                               /* set pixel */
    call    set_glyph_pixel
    beqz    a0, .Lpoll_mouse_btn
    bnez    s1, .Lpoll_mouse_btn
    li      s1, 1
    la      a0, str_status_empty
    mv      a1, s1
    call    render_hint_bar
    j       .Lpoll_mouse_btn

.Lmouse_right_down:
    /* Check 8x8 edit grid interior: cols 52..59, rows 7..14 */
    addi    t4, t1, -EDIT_INT_X
    li      t5, 8
    bgeu    t4, t5, .Lpoll_mouse_btn
    addi    t6, t2, -EDIT_INT_Y
    bgeu    t6, t5, .Lpoll_mouse_btn

    li      s3, DRAG_ERASE
    mv      a0, s0                              /* glyph */
    mv      a1, t4                              /* px */
    mv      a2, t6                              /* py */
    li      a3, 0                               /* clear pixel */
    call    set_glyph_pixel
    beqz    a0, .Lpoll_mouse_btn
    bnez    s1, .Lpoll_mouse_btn
    li      s1, 1
    la      a0, str_status_empty
    mv      a1, s1
    call    render_hint_bar
    j       .Lpoll_mouse_btn

    /* 3. Poll mouse motion / scroll wheel queue */
.Lpoll_mouse_pos:
    li      s7, 0                               /* s7 = accumulated dwheel */
.Lmouse_pos_loop:
    li      a7, BIOS_MOUSE_POS_TRY_READ
    ecall
    bltz    a0, .Lapply_wheel

    add     s7, s7, a5                          /* accumulate signed dwheel */

    /* If dragging in picker or edit grid, apply live at hovered cell */
    beqz    s3, .Lmouse_pos_loop
    bnez    s2, .Lmouse_pos_loop

    srli    t1, a1, 3                           /* col = x >> 3 */
    srli    t2, a2, 3                           /* row = y >> 3 */

    li      t0, DRAG_PICK
    bne     s3, t0, .Lmouse_drag_edit

    addi    t4, t1, -PICKER_INT_X
    li      t5, 16
    bgeu    t4, t5, .Lmouse_pos_loop
    addi    t6, t2, -PICKER_INT_Y
    bgeu    t6, t5, .Lmouse_pos_loop

    slli    t6, t6, 4
    or      t6, t6, t4                          /* new_glyph */
    beq     t6, s0, .Lmouse_pos_loop
    mv      s0, t6
    mv      a0, s0
    call    select_glyph_ui
    j       .Lmouse_pos_loop

.Lmouse_drag_edit:
    addi    t4, t1, -EDIT_INT_X
    li      t5, 8
    bgeu    t4, t5, .Lmouse_pos_loop
    addi    t6, t2, -EDIT_INT_Y
    bgeu    t6, t5, .Lmouse_pos_loop

    mv      a0, s0
    mv      a1, t4
    mv      a2, t6
    li      t0, DRAG_DRAW
    seqz    a3, zero                            /* a3 = 1 */
    beq     s3, t0, 1f
    li      a3, 0                               /* DRAG_ERASE -> clear */
1:
    call    set_glyph_pixel
    beqz    a0, .Lmouse_pos_loop
    bnez    s1, .Lmouse_pos_loop
    li      s1, 1
    la      a0, str_status_empty
    mv      a1, s1
    call    render_hint_bar
    j       .Lmouse_pos_loop

.Lapply_wheel:
    beqz    s7, .Lsync_cursor
    /* Compute max_scroll = max(0, total_lines - SAMPLE_INT_H) */
    li      t0, SAMPLE_INT_H
    li      t1, 0
    bleu    s5, t0, 1f
    sub     t1, s5, t0                          /* t1 = max_scroll */
1:
    /* dwheel > 0 is wheel up (scroll_top decreases) */
    li      t2, WHEEL_SCROLL_LINES
    mul     t3, s7, t2
    sub     t4, s4, t3                          /* new_scroll = scroll_top - dwheel*3 */
    bgez    t4, 2f
    li      t4, 0
2:
    bleu    t4, t1, 3f
    mv      t4, t1
3:
    beq     t4, s4, .Lsync_cursor
    mv      s4, t4
    mv      a0, s4
    mv      a1, s5
    call    render_sample_pane

    /* 4. Update Sprite 0 mouse pointer and pace to 60 Hz VSYNC */
.Lsync_cursor:
    li      a7, BIOS_MOUSE_STATE
    ecall
    /* Pack (y << 16) | (x & 0xFFFF) and write atomically to OAM slot 0 */
    slli    t0, a2, 16
    slli    t1, a1, 16
    srli    t1, t1, 16
    or      t0, t0, t1
    li      t2, VIDEO_SPRITE_OAM_BASE
    sw      t0, SPRITE_OAM_OFF_X(t2)

    li      a7, BIOS_VIDEO_WAIT_VSYNC
    ecall
    j       .Lmain_loop

/* ============================================================================
 * Clean Exit from Editor UI (leaves edited font live in FONT_RAM)
 * ============================================================================ */
.Lexit_ui_ok:
    call    clear_all_sprites

    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall

    li      a0, 0
    j       .Lret

/* ============================================================================
 * Pre-UI Console Error Paths (DOS UI is still active)
 * ============================================================================ */
.Lerr_usage:
    la      a0, str_usage
    j       .Lprint_err
.Lerr_no_disk:
    la      a0, str_err_no_disk
    j       .Lprint_err
.Lerr_bad_path:
    la      a0, str_err_bad_path
    j       .Lprint_err
.Lerr_open_vol:
    la      a0, str_err_open_vol
    j       .Lprint_err
.Lerr_parent_missing:
    la      a0, str_err_parent
    j       .Lprint_err
.Lerr_is_dir:
    la      a0, str_err_is_dir
    j       .Lprint_err
.Lerr_bad_ext:
    la      a0, str_err_bad_ext
    j       .Lprint_err
.Lerr_invalid_font:
    la      a0, str_err_invalid_font
    j       .Lprint_err
.Lerr_io:
    la      a0, str_err_io
.Lprint_err:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1

.Lret:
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
.size _start, . - _start

/* ============================================================================
 * Helper Routines
 * ============================================================================ */
.section .text

/* ----------------------------------------------------------------------------
 * copy_font_2k(a0 = src, a1 = dst)
 *   Word-copies 2,048 bytes (4-byte aligned src and dst).
 * ---------------------------------------------------------------------------- */
copy_font_2k:
    li      t0, VIDEO_FONT_RAM_SIZE
    add     t1, a1, t0
1:
    lw      t2, 0(a0)
    sw      t2, 0(a1)
    addi    a0, a0, 4
    addi    a1, a1, 4
    bltu    a1, t1, 1b
    ret

/* ----------------------------------------------------------------------------
 * clear_all_sprites()
 *   Zeroes all 16 hardware sprite OAM descriptors.
 * ---------------------------------------------------------------------------- */
clear_all_sprites:
    li      t0, VIDEO_SPRITE_OAM_BASE
    li      t1, VIDEO_SPRITE_OAM_BASE + VIDEO_SPRITE_OAM_SIZE
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b
    ret

/* ----------------------------------------------------------------------------
 * init_mouse_sprite()
 *   Loads 16x16 opaque arrow pointer into SPRITE_PAT[0] and enables Sprite 0.
 * ---------------------------------------------------------------------------- */
init_mouse_sprite:
    la      t0, mouse_cursor_pat
    li      t1, VIDEO_SPRITE_PAT_BASE
    li      t2, VIDEO_SPRITE_PAT_BASE + SPRITE_PAT_STRIDE
1:
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    bltu    t1, t2, 1b

    li      a7, BIOS_MOUSE_STATE
    ecall
    li      t0, VIDEO_SPRITE_OAM_BASE
    sh      a1, SPRITE_OAM_OFF_X(t0)
    sh      a2, SPRITE_OAM_OFF_Y(t0)
    sb      zero, SPRITE_OAM_OFF_PAT(t0)
    li      t1, (SPRITE_FLAG_ENABLE | SPRITE_BLEND_OPAQUE)
    sb      t1, SPRITE_OAM_OFF_FLAGS(t0)
    sh      zero, 6(t0)
    ret

/* ----------------------------------------------------------------------------
 * draw_str_at(a0 = col, a1 = row, a2 = cstr, a3 = attr)
 *   Writes NUL-terminated string directly to TEXT_BUF/TEXT_ATTR at (col, row).
 * ---------------------------------------------------------------------------- */
draw_str_at:
    li      t0, VIDEO_TEXT_COLS
    mul     t1, a1, t0
    add     t1, t1, a0                          /* cell_offset */
    li      t2, VIDEO_TEXT_BUF_BASE
    add     t2, t2, t1
    li      t3, VIDEO_TEXT_ATTR_BASE
    add     t3, t3, t1
1:
    lbu     t4, 0(a2)
    beqz    t4, 2f
    sb      t4, 0(t2)
    sb      a3, 0(t3)
    addi    a2, a2, 1
    addi    t2, t2, 1
    addi    t3, t3, 1
    j       1b
2:
    ret

/* ----------------------------------------------------------------------------
 * draw_box_border(a0 = x, a1 = y, a2 = w, a3 = h)
 *   Draws a 1-cell solid reverse-video border (char 0x00, TEXT_ATTR_REVERSE).
 * ---------------------------------------------------------------------------- */
draw_box_border:
    li      t0, VIDEO_TEXT_COLS
    li      t1, TEXT_ATTR_REVERSE

    /* Top & bottom horizontal edges */
    mul     t2, a1, t0
    add     t2, t2, a0                          /* top-left cell_offset */
    add     t3, a1, a3
    addi    t3, t3, -1
    mul     t3, t3, t0
    add     t3, t3, a0                          /* bottom-left cell_offset */

    li      t4, 0
1:
    bgeu    t4, a2, 2f
    add     t5, t2, t4
    li      t6, VIDEO_TEXT_BUF_BASE
    add     t6, t6, t5
    sb      zero, 0(t6)
    li      t6, VIDEO_TEXT_ATTR_BASE
    add     t6, t6, t5
    sb      t1, 0(t6)

    add     t5, t3, t4
    li      t6, VIDEO_TEXT_BUF_BASE
    add     t6, t6, t5
    sb      zero, 0(t6)
    li      t6, VIDEO_TEXT_ATTR_BASE
    add     t6, t6, t5
    sb      t1, 0(t6)

    addi    t4, t4, 1
    j       1b

    /* Left & right vertical edges */
2:
    li      t4, 1
    addi    t3, a3, -1
3:
    bgeu    t4, t3, 4f
    add     t5, a1, t4
    mul     t5, t5, t0
    add     t5, t5, a0                          /* left cell_offset */

    li      t6, VIDEO_TEXT_BUF_BASE
    add     t6, t6, t5
    sb      zero, 0(t6)
    li      t6, VIDEO_TEXT_ATTR_BASE
    add     t6, t6, t5
    sb      t1, 0(t6)

    add     t5, t5, a2
    addi    t5, t5, -1                          /* right cell_offset */
    li      t6, VIDEO_TEXT_BUF_BASE
    add     t6, t6, t5
    sb      zero, 0(t6)
    li      t6, VIDEO_TEXT_ATTR_BASE
    add     t6, t6, t5
    sb      t1, 0(t6)

    addi    t4, t4, 1
    j       3b
4:
    ret

/* ----------------------------------------------------------------------------
 * draw_static_ui()
 *   Renders title, pane labels, 4 bordered boxes, and all 256 glyphs in the
 *   16x16 overview picker.
 * ---------------------------------------------------------------------------- */
draw_static_ui:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* Labels */
    li      a0, 28
    li      a1, 1
    la      a2, str_title
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

    li      a0, 13
    li      a1, 3
    la      a2, str_hdr_picker1
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

    li      a0, 9
    li      a1, 4
    la      a2, str_hdr_picker2
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

    li      a0, 51
    li      a1, 3
    la      a2, str_hdr_edit1
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

    li      a0, 41
    li      a1, 4
    la      a2, str_hdr_edit2
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

    li      a0, 49
    li      a1, 17
    la      a2, str_hdr_ref1
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

    li      a0, 43
    li      a1, 18
    la      a2, str_hdr_ref2
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

    li      a0, 22
    li      a1, 31
    la      a2, str_hdr_sample
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

    /* Four bordered boxes */
    li      a0, PICKER_BOX_X
    li      a1, PICKER_BOX_Y
    li      a2, PICKER_BOX_W
    li      a3, PICKER_BOX_H
    call    draw_box_border

    li      a0, EDIT_BOX_X
    li      a1, EDIT_BOX_Y
    li      a2, EDIT_BOX_W
    li      a3, EDIT_BOX_H
    call    draw_box_border

    li      a0, REF_BOX_X
    li      a1, REF_BOX_Y
    li      a2, REF_BOX_W
    li      a3, REF_BOX_H
    call    draw_box_border

    li      a0, SAMPLE_BOX_X
    li      a1, SAMPLE_BOX_Y
    li      a2, SAMPLE_BOX_W
    li      a3, SAMPLE_BOX_H
    call    draw_box_border

    /* Populate 16x16 picker interior with glyphs 0x00..0xFF */
    li      t0, 0                               /* r = 0..15 */
.Lpk_row:
    li      t1, 16
    bgeu    t0, t1, .Lpk_done
    addi    t2, t0, PICKER_INT_Y
    li      t3, VIDEO_TEXT_COLS
    mul     t2, t2, t3
    addi    t2, t2, PICKER_INT_X                /* row base cell offset */

    li      t4, 0                               /* c = 0..15 */
.Lpk_col:
    bgeu    t4, t1, .Lpk_next_row
    slli    t5, t0, 4
    or      t5, t5, t4                          /* glyph = (r<<4) | c */
    add     t6, t2, t4
    li      a0, VIDEO_TEXT_BUF_BASE
    add     a0, a0, t6
    sb      t5, 0(a0)
    li      a0, VIDEO_TEXT_ATTR_BASE
    add     a0, a0, t6
    sb      zero, 0(a0)
    addi    t4, t4, 1
    j       .Lpk_col
.Lpk_next_row:
    addi    t0, t0, 1
    j       .Lpk_row
.Lpk_done:

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ----------------------------------------------------------------------------
 * render_glyph_grid(a0 = glyph_ptr, a1 = int_x, a2 = int_y)
 *   Renders an 8x8 glyph bitmap (8 bytes at glyph_ptr) into TEXT_BUF/TEXT_ATTR
 *   using char 0x00 with TEXT_ATTR_REVERSE for lit pixels and NORMAL for off.
 * ---------------------------------------------------------------------------- */
render_glyph_grid:
    li      t0, 0                               /* py = 0..7 */
    li      t1, 8
.Lrgg_row:
    bgeu    t0, t1, .Lrgg_done
    add     t2, a0, t0
    lbu     t2, 0(t2)                           /* row_bits */

    add     t3, a2, t0
    li      t4, VIDEO_TEXT_COLS
    mul     t3, t3, t4
    add     t3, t3, a1                          /* cell_offset for px=0 */

    li      t4, 0                               /* px = 0..7 */
.Lrgg_col:
    bgeu    t4, t1, .Lrgg_next_row
    srl     t5, t2, t4
    andi    t5, t5, 1                           /* TEXT_ATTR_REVERSE (1) or NORMAL (0) */

    add     t6, t3, t4
    li      a4, VIDEO_TEXT_BUF_BASE
    add     a4, a4, t6
    sb      zero, 0(a4)
    li      a4, VIDEO_TEXT_ATTR_BASE
    add     a4, a4, t6
    sb      t5, 0(a4)

    addi    t4, t4, 1
    j       .Lrgg_col
.Lrgg_next_row:
    addi    t0, t0, 1
    j       .Lrgg_row
.Lrgg_done:
    ret

/* ----------------------------------------------------------------------------
 * select_glyph_ui(a0 = glyph_idx 0..255)
 *   Moves the blinking hardware cursor to the glyph in the 16x16 picker and
 *   redraws both the Edit Glyph and Reference Glyph 8x8 grids.
 * ---------------------------------------------------------------------------- */
select_glyph_ui:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    /* Position blinking cursor in 16x16 picker */
    andi    a0, s0, 0x0F
    addi    a0, a0, PICKER_INT_X
    srli    a1, s0, 4
    addi    a1, a1, PICKER_INT_Y
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    /* Redraw Edit Glyph grid from live FONT_RAM */
    slli    t0, s0, 3
    li      a0, VIDEO_FONT_RAM_BASE
    add     a0, a0, t0
    li      a1, EDIT_INT_X
    li      a2, EDIT_INT_Y
    call    render_glyph_grid

    /* Redraw Reference Glyph grid from bios_ref_font */
    slli    t0, s0, 3
    la      a0, bios_ref_font
    add     a0, a0, t0
    li      a1, REF_INT_X
    li      a2, REF_INT_Y
    call    render_glyph_grid

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ----------------------------------------------------------------------------
 * set_glyph_pixel(a0 = glyph, a1 = px 0..7, a2 = py 0..7, a3 = val 0|1) -> a0
 *   Updates pixel (px, py) of `glyph` live in FONT_RAM and updates the
 *   corresponding Edit Glyph cell's TEXT_ATTR.
 *   Returns 1 if the pixel actually changed, 0 if already equal.
 * ---------------------------------------------------------------------------- */
set_glyph_pixel:
    slli    t0, a0, 3
    add     t0, t0, a2
    li      t1, VIDEO_FONT_RAM_BASE
    add     t1, t1, t0                          /* &FONT_RAM[(glyph<<3) + py] */

    lbu     t2, 0(t1)
    li      t3, 1
    sll     t3, t3, a1                          /* bit_mask = 1 << px */

    beqz    a3, .Lsgp_clear
    or      t4, t2, t3
    j       .Lsgp_commit
.Lsgp_clear:
    not     t5, t3
    and     t4, t2, t5

.Lsgp_commit:
    beq     t4, t2, .Lsgp_unchanged
    sb      t4, 0(t1)                           /* live update in FONT_RAM! */

    /* Update Edit Glyph cell attribute */
    addi    t0, a2, EDIT_INT_Y
    li      t1, VIDEO_TEXT_COLS
    mul     t0, t0, t1
    add     t0, t0, a1
    addi    t0, t0, EDIT_INT_X
    li      t1, VIDEO_TEXT_ATTR_BASE
    add     t1, t1, t0
    sb      a3, 0(t1)

    li      a0, 1
    ret

.Lsgp_unchanged:
    li      a0, 0
    ret

/* ----------------------------------------------------------------------------
 * parse_sample_text() -> a0 = line_count
 *   Splits embedded `sample_text_data` into lines of at most SAMPLE_INT_W (74)
 *   characters, stripping '\r' and recording (ptr, len) in sample_line_*.
 * ---------------------------------------------------------------------------- */
parse_sample_text:
    la      t0, sample_text_data                /* cursor */
    la      t1, sample_line_ptrs
    la      t2, sample_line_lens
    li      a0, 0                               /* line_count */
    li      t3, SAMPLE_MAX_LINES

.Lpst_line:
    bgeu    a0, t3, .Lpst_done
    lbu     t4, 0(t0)
    beqz    t4, .Lpst_done                      /* NUL terminator */

    /* Record start of this visual line */
    slli    t5, a0, 2
    add     t6, t1, t5
    sw      t0, 0(t6)

    li      a1, 0                               /* len = 0 */
    li      a2, SAMPLE_INT_W
.Lpst_scan:
    lbu     t4, 0(t0)
    beqz    t4, .Lpst_end_line
    li      a3, '\n'
    beq     t4, a3, .Lpst_nl
    li      a3, '\r'
    beq     t4, a3, .Lpst_cr
    bgeu    a1, a2, .Lpst_end_line              /* hard-wrap at 74 cols */
    addi    a1, a1, 1
    addi    t0, t0, 1
    j       .Lpst_scan

.Lpst_cr:
    /* Consume '\r' and optional following '\n' as line break */
    addi    t0, t0, 1
    lbu     t4, 0(t0)
    li      a3, '\n'
    bne     t4, a3, .Lpst_end_line
.Lpst_nl:
    addi    t0, t0, 1

.Lpst_end_line:
    add     t6, t2, t5
    sw      a1, 0(t6)
    addi    a0, a0, 1
    j       .Lpst_line

.Lpst_done:
    ret

/* ----------------------------------------------------------------------------
 * render_sample_pane(a0 = scroll_top, a1 = total_lines)
 *   Draws 23 rows x 74 cols of sample text inside the bottom pane.
 * ---------------------------------------------------------------------------- */
render_sample_pane:
    la      t0, sample_line_ptrs
    la      t1, sample_line_lens
    li      t2, 0                               /* vis_row = 0..22 */
    li      t3, SAMPLE_INT_H

.Lrsp_row:
    bgeu    t2, t3, .Lrsp_done
    add     t4, a0, t2                          /* line_idx = scroll_top + vis_row */

    addi    t5, t2, SAMPLE_INT_Y
    li      t6, VIDEO_TEXT_COLS
    mul     t5, t5, t6
    addi    t5, t5, SAMPLE_INT_X
    li      a2, VIDEO_TEXT_BUF_BASE
    add     a2, a2, t5                          /* dst TEXT_BUF */
    li      a3, VIDEO_TEXT_ATTR_BASE
    add     a3, a3, t5                          /* dst TEXT_ATTR */

    li      a4, 0                               /* col = 0..73 */
    li      a5, SAMPLE_INT_W

    bgeu    t4, a1, .Lrsp_pad                   /* past end of text -> blank row */

    slli    t5, t4, 2
    add     t6, t0, t5
    lw      t6, 0(t6)                           /* src line ptr */
    add     t5, t1, t5
    lw      t5, 0(t5)                           /* src line len */

.Lrsp_copy:
    bgeu    a4, t5, .Lrsp_pad
    bgeu    a4, a5, .Lrsp_next
    lbu     a6, 0(t6)
    sb      a6, 0(a2)
    sb      zero, 0(a3)
    addi    t6, t6, 1
    addi    a2, a2, 1
    addi    a3, a3, 1
    addi    a4, a4, 1
    j       .Lrsp_copy

.Lrsp_pad:
    bgeu    a4, a5, .Lrsp_next
    sb      zero, 0(a2)
    sb      zero, 0(a3)
    addi    a2, a2, 1
    addi    a3, a3, 1
    addi    a4, a4, 1
    j       .Lrsp_pad

.Lrsp_next:
    addi    t2, t2, 1
    j       .Lrsp_row

.Lrsp_done:
    ret

/* ----------------------------------------------------------------------------
 * clear_status_row()
 *   Clears row 59 (TEXT_BUF and TEXT_ATTR = 0).
 * ---------------------------------------------------------------------------- */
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

/* ----------------------------------------------------------------------------
 * render_hint_bar(a0 = status_cstr, a1 = dirty)
 *   Draws row 59: left side key hints, right side status (or "[Modified]").
 * ---------------------------------------------------------------------------- */
render_hint_bar:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    mv      s0, a0                              /* status_cstr */
    mv      s1, a1                              /* dirty */

    call    clear_status_row

    li      a0, STATUS_COL_LEFT
    li      a1, STATUS_ROW
    la      a2, str_hint_keys
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

    /* If status_cstr is non-empty, show it; else if dirty, show "[Modified]" */
    lbu     t0, 0(s0)
    bnez    t0, .Lrhb_right
    beqz    s1, .Lrhb_done
    la      s0, str_status_modified

.Lrhb_right:
    mv      a0, s0
    call    str_len
    li      t0, STATUS_COL_RIGHT + 1
    sub     a0, t0, a0                          /* right-aligned col */
    li      a1, STATUS_ROW
    mv      a2, s0
    li      a3, TEXT_ATTR_NORMAL
    call    draw_str_at

.Lrhb_done:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ----------------------------------------------------------------------------
 * render_prompt_bar()
 *   Draws the unsaved-changes confirmation prompt on row 59.
 * ---------------------------------------------------------------------------- */
render_prompt_bar:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    call    clear_status_row
    li      a0, STATUS_COL_LEFT
    li      a1, STATUS_ROW
    la      a2, str_prompt_save
    li      a3, TEXT_ATTR_REVERSE
    call    draw_str_at

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ----------------------------------------------------------------------------
 * save_font_file() -> a0 (ERR_OK or < 0)
 *   Packs 8-byte `.font` v1 header + live 2,048-byte FONT_RAM into `file_buf`
 *   and writes it to `target_name_buf` inside `parent_dir_ctx` (creating or
 *   truncating the file as needed).
 * ---------------------------------------------------------------------------- */
save_font_file:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* Build .font v1 image in file_buf */
    la      a0, file_buf
    call    font_write_header
    bltz    a0, .Lsff_done

    li      a0, VIDEO_FONT_RAM_BASE
    la      a1, file_buf + FONT_HEADER_OFF_DATA
    call    copy_font_2k

    /* Open existing target file or create it */
    la      a0, parent_dir_ctx
    la      a1, tmp_file_ctx
    la      a2, target_name_buf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lsff_create
    bltz    a0, .Lsff_done

    /* Reject if somehow replaced by a directory */
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lsff_invalid

    /* Truncate existing file at cursor 0 before writing */
    la      a0, tmp_file_ctx
    call    oafs_file_truncate
    bltz    a0, .Lsff_done
    j       .Lsff_write

.Lsff_create:
    la      a0, parent_dir_ctx
    la      a1, tmp_file_ctx
    la      a2, target_name_buf
    li      a3, 0                               /* regular file */
    li      a4, 0                               /* file_type = 0 */
    call    oafs_dir_create
    bltz    a0, .Lsff_done

.Lsff_write:
    la      a0, tmp_file_ctx
    la      a1, file_buf
    li      a2, FONT_FILE_SIZE
    call    oafs_file_write
    li      t0, FONT_FILE_SIZE
    bne     a0, t0, .Lsff_io_err
    li      a0, ERR_OK
    j       .Lsff_done

.Lsff_invalid:
    li      a0, ERR_INVALID_ARG
    j       .Lsff_done
.Lsff_io_err:
    li      a0, ERR_IO

.Lsff_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Read-Only Data: UI Strings, Mouse Sprite Pattern, Embedded Sample Text
 * ============================================================================ */
.section .rodata

str_title:              .asciz "Oasis32 Font Editor"
str_hdr_picker1:        .asciz "Choose glyph to edit"
str_hdr_picker2:        .asciz "(Left-Click or cursor keys)"
str_hdr_edit1:          .asciz "Edit Glyph"
str_hdr_edit2:          .asciz "(Left-click draw, Right-click erase)"
str_hdr_ref1:           .asciz "Reference Glyph"
str_hdr_ref2:           .asciz "(From standard font in BIOS)"
str_hdr_sample:         .asciz "Example text (Mouse wheel to scroll)"

str_hint_keys:          .asciz "s: Save   Esc: Quit"
str_status_empty:       .asciz ""
str_status_modified:    .asciz "[Modified]"
str_status_saved:       .asciz "Saved"
str_status_save_err:    .asciz "Save error!"
str_prompt_save:        .asciz " Unsaved changes! Save? (y/n, Esc=cancel) "

str_font_ext:           .asciz ".font"
str_usage:              .asciz "Usage: fontedit <file>\n"
str_err_no_disk:        .asciz "fontedit: no disk mounted\n"
str_err_bad_path:       .asciz "fontedit: invalid path\n"
str_err_open_vol:       .asciz "fontedit: failed to open volume\n"
str_err_parent:         .asciz "fontedit: parent directory not found\n"
str_err_is_dir:         .asciz "fontedit: path is a directory\n"
str_err_bad_ext:        .asciz "fontedit: filename must end with .font\n"
str_err_invalid_font:   .asciz "fontedit: invalid .font file\n"
str_err_io:             .asciz "fontedit: disk I/O error\n"

/* 16x16 Hardware Sprite 0 Pointer (hotspot at top-left (0, 0))
 *   Pixel plane (32 B) followed by Mask plane (32 B). */
.balign 4
mouse_cursor_pat:
    /* Pixel Plane (16 rows x 16 bits, '@' = white) */
    cursor_pix_row "#..............."
    cursor_pix_row "##.............."
    cursor_pix_row "#@#............."
    cursor_pix_row "#@@#............"
    cursor_pix_row "#@@@#..........."
    cursor_pix_row "#@@@@#.........."
    cursor_pix_row "#@@@@@#........."
    cursor_pix_row "#@@@@@@#........"
    cursor_pix_row "#@@@@@@@#......."
    cursor_pix_row "#@@@@@@@@#......"
    cursor_pix_row "#@@@@#####......"
    cursor_pix_row "#@@#@#.........."
    cursor_pix_row "#@##@#.........."
    cursor_pix_row "##..#@#........."
    cursor_pix_row "....#@#........."
    cursor_pix_row ".....##........."
    /* Mask Plane (16 rows x 16 bits, '#' or '@' = opaque) */
    cursor_msk_row "#..............."
    cursor_msk_row "##.............."
    cursor_msk_row "#@#............."
    cursor_msk_row "#@@#............"
    cursor_msk_row "#@@@#..........."
    cursor_msk_row "#@@@@#.........."
    cursor_msk_row "#@@@@@#........."
    cursor_msk_row "#@@@@@@#........"
    cursor_msk_row "#@@@@@@@#......."
    cursor_msk_row "#@@@@@@@@#......"
    cursor_msk_row "#@@@@#####......"
    cursor_msk_row "#@@#@#.........."
    cursor_msk_row "#@##@#.........."
    cursor_msk_row "##..#@#........."
    cursor_msk_row "....#@#........."
    cursor_msk_row ".....##........."

/* Embedded sample text for bottom scrollable pane */
sample_text_data:
    .incbin "sample_text.txt"
    .byte 0

/* ============================================================================
 * Uninitialized Buffers (.bss, zeroed in _start)
 * ============================================================================ */
.section .bss
.balign 4
disk_ctx:               .space OAFS_DISK_SIZE
parent_dir_ctx:         .space OAFS_FILE_SIZE
tmp_file_ctx:           .space OAFS_FILE_SIZE
file_buf:               .space FONT_FILE_SIZE
bios_ref_font:          .space VIDEO_FONT_RAM_SIZE
sample_line_ptrs:       .space (SAMPLE_MAX_LINES * 4)
sample_line_lens:       .space (SAMPLE_MAX_LINES * 4)
cwd_buf:                .space PATH_BUF_SIZE
abs_path_buf:           .space PATH_BUF_SIZE
target_name_buf:        .space PATH_COMPONENT_BUF_SIZE
