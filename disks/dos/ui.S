/*
 * ============================================================================
 * Oasis32 DOS — Split-Pane UI Controller, Separator Bar & Input Polling
 * ============================================================================
 * Owns the separator bar (row 57), global UI enable state, full-screen redraw,
 * and the cooperative keyboard polling pass (`dos_poll_ui`).
 *
 * Reference: docs/DOS.md §5
 * ============================================================================
 */

#include "dos_defs.h"

.section .text

/* ============================================================================
 * Public: dos_ui_render_sep()
 *   Renders row 57 in reverse video (`TEXT_ATTR_REVERSE`) filled with spaces:
 *     - Right-aligned `dos_sep_title_ptr` ending at column 78 (inclusive).
 *     - Left-aligned `dos_sep_cwd_ptr` starting at column 1; if longer than
 *       the available width (`title_start_col - 1 - DOS_SEP_GAP_COLS`),
 *       truncated on the left with `"..."` so the tail of CWD stays visible.
 *   Leaf function.
 * ============================================================================ */
.global dos_ui_render_sep
.type   dos_ui_render_sep, @function
dos_ui_render_sep:
    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lsep_done

    /* 1. Fill row 57 TEXT_BUF with spaces (0x20) and TEXT_ATTR with REVERSE */
    li      t0, VIDEO_TEXT_BUF_BASE + (DOS_SEP_ROW * DOS_COLS)
    li      t1, VIDEO_TEXT_ATTR_BASE + (DOS_SEP_ROW * DOS_COLS)
    addi    t2, t0, DOS_COLS
    la      t3, dos_sep_fill_char
    lbu     t3, 0(t3)
    li      t4, TEXT_ATTR_REVERSE
.Lsep_fill:
    sb      t3, 0(t0)
    sb      t4, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    bltu    t0, t2, .Lsep_fill

    /* 2. Measure title string length (clamped to DOS_SEP_TITLE_END_COL + 1) */
    li      t6, DOS_SEP_TITLE_END_COL + 1       /* default title_start_col = 79 */
    la      t3, dos_sep_title_ptr
    lw      t3, 0(t3)
    beqz    t3, .Lsep_draw_cwd
    mv      t4, t3
    li      t5, 0
.Lsep_title_len:
    bgeu    t5, t6, .Lsep_draw_title
    lbu     a0, 0(t4)
    beqz    a0, .Lsep_draw_title
    addi    t4, t4, 1
    addi    t5, t5, 1
    j       .Lsep_title_len

    /* 3. Draw title right-aligned ending at column 78: start = 79 - len */
.Lsep_draw_title:
    beqz    t5, .Lsep_draw_cwd
    sub     t6, t6, t5                          /* t6 = title_start_col */
    li      t0, VIDEO_TEXT_BUF_BASE + (DOS_SEP_ROW * DOS_COLS)
    add     t0, t0, t6
.Lsep_title_copy:
    lbu     a0, 0(t3)
    sb      a0, 0(t0)
    addi    t3, t3, 1
    addi    t0, t0, 1
    addi    t5, t5, -1
    bnez    t5, .Lsep_title_copy

    /* 4. Draw CWD starting at col 1, left-truncated with "..." if too long */
.Lsep_draw_cwd:
    /* max_cwd_width = title_start_col - DOS_SEP_CWD_COL - DOS_SEP_GAP_COLS */
    addi    t6, t6, -(DOS_SEP_CWD_COL + DOS_SEP_GAP_COLS)
    blez    t6, .Lsep_done

    la      t3, dos_sep_cwd_ptr
    lw      t3, 0(t3)
    beqz    t3, .Lsep_done

    /* Measure full cwd_len */
    mv      t4, t3
    li      t5, 0
.Lsep_cwd_len:
    lbu     a0, 0(t4)
    beqz    a0, .Lsep_cwd_check
    addi    t4, t4, 1
    addi    t5, t5, 1
    j       .Lsep_cwd_len

.Lsep_cwd_check:
    beqz    t5, .Lsep_done
    li      t0, VIDEO_TEXT_BUF_BASE + (DOS_SEP_ROW * DOS_COLS) + DOS_SEP_CWD_COL
    bleu    t5, t6, .Lsep_cwd_copy              /* fits verbatim */

    /* Truncate on the left: write "..." if max_cwd_width >= 3 */
    li      a0, 3
    bltu    t6, a0, .Lsep_cwd_tail_only
    li      a1, 0x2E                            /* '.' */
    sb      a1, 0(t0)
    sb      a1, 1(t0)
    sb      a1, 2(t0)
    addi    t0, t0, 3
    addi    t6, t6, -3                          /* tail_len = max_cwd_width - 3 */

.Lsep_cwd_tail_only:
    sub     a0, t5, t6                          /* skip = cwd_len - tail_len */
    add     t3, t3, a0                          /* src = cwd + skip */
    mv      t5, t6                              /* count = tail_len */

.Lsep_cwd_copy:
    beqz    t5, .Lsep_done
    lbu     a0, 0(t3)
    sb      a0, 0(t0)
    addi    t3, t3, 1
    addi    t0, t0, 1
    addi    t5, t5, -1
    j       .Lsep_cwd_copy

.Lsep_done:
    ret

/* ============================================================================
 * Public: dos_ui_redraw_all()
 *   Clears all 80x60 text attributes to normal polarity and redraws all three
 *   split-pane regions (console, separator, prompt + cursor).
 * ============================================================================ */
.global dos_ui_redraw_all
.type   dos_ui_redraw_all, @function
dos_ui_redraw_all:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lredraw_done

    /* Ensure normal polarity across all 80x60 cells */
    li      t0, VIDEO_TEXT_ATTR_BASE
    li      t1, VIDEO_TEXT_ATTR_BASE + VIDEO_TEXT_ATTR_SIZE
.Lattr_zero:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lattr_zero

    call    dos_console_render
    call    dos_ui_render_sep
    call    dos_prompt_render

.Lredraw_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_ui_init()
 *   Clears text VRAM, initializes console & prompt state, draws the split-pane
 *   UI, and enables the 0.5 s blinking hardware edit cursor.
 * ============================================================================ */
.global dos_ui_init
.type   dos_ui_init, @function
dos_ui_init:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      t0, 1
    la      t1, dos_ui_enabled
    sw      t0, 0(t1)
    la      t1, dos_enter_enabled
    sw      t0, 0(t1)

    call    dos_console_init
    call    dos_prompt_init
    call    dos_ui_redraw_all

    /* Enable blinking hardware cursor (0.5 s half-period = 30 frames @ 60 Hz) */
    li      a0, 1
    li      a1, DOS_CURSOR_BLINK_FRAMES
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_set_gui_enabled(a0 = enabled) -> a0 = ERR_OK
 *   Disables or re-enables the Oasis32 DOS split-pane UI (`docs/DOS.md §5.2`):
 *     - Disabling (a0 == 0): sets `dos_ui_enabled = 0` and hides the blinking
 *       hardware text cursor so a full-screen DOS executable owns VRAM/input.
 *     - Enabling (a0 != 0): sets `dos_ui_enabled = 1`, restores default
 *       VIDEO_CTRL layer flags, redraws the full split-pane UI from resident
 *       scrollback/separator/prompt state, and restores the blinking cursor.
 * ============================================================================ */
.global dos_set_gui_enabled
.type   dos_set_gui_enabled, @function
dos_set_gui_enabled:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    beqz    a0, .Lsge_disable

    /* Enable & redraw split-pane UI */
    li      t0, 1
    la      t1, dos_ui_enabled
    sw      t0, 0(t1)

    /* Ensure all display layers are enabled with VBLANK-latched OAM */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_LATCH_OAM_BIT
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    call    dos_ui_redraw_all

    li      a0, 1
    li      a1, DOS_CURSOR_BLINK_FRAMES
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall
    call    dos_prompt_update_cursor
    j       .Lsge_done

.Lsge_disable:
    la      t1, dos_ui_enabled
    sw      zero, 0(t1)

    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

.Lsge_done:
    li      a0, ERR_OK
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_poll_ui(a0 = submitted_cmd_buf) -> a0 = cmd_len (0 if none)
 *   Drains pending BIOS keyboard events and updates the split-pane UI.
 *   If a non-empty command is submitted via Enter/KP_Enter (while
 *   `dos_enter_enabled != 0` and `submitted_cmd_buf != 0`), copies the command
 *   into `submitted_cmd_buf`, snaps console scroll to the bottom, and returns
 *   its length (> 0) immediately.
 * ============================================================================ */
.global dos_poll_ui
.type   dos_poll_ui, @function
dos_poll_ui:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* submitted_cmd_buf */
    sw      s1, 20(sp)                  /* keycode */
    sw      s2, 16(sp)                  /* mods */
    mv      s0, a0

    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lpoll_none

    call    dos_busy_tick

.Lpoll_loop:
    li      a7, BIOS_KEYBOARD_TRY_READ
    ecall
    bltz    a0, .Lpoll_none             /* ERR_EMPTY -> done polling */

    /* Ignore key-release events (bit 16 == 0) */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, .Lpoll_loop

    andi    s1, a0, KEY_EVENT_CODE_MASK /* s1 = keycode (0..255) */
    srli    s2, a0, KEY_EVENT_MOD_SHIFT
    andi    s2, s2, 0xFF                /* s2 = modifier bitmask */

    /* Page Up / Page Down -> half-page console scroll (28 rows) */
    li      t0, KEY_PAGEUP
    beq     s1, t0, .Lkey_pgup
    li      t0, KEY_PAGEDOWN
    beq     s1, t0, .Lkey_pgdn

    /* Up / Down -> Ctrl+Up/Down scrolls 1 line; unmodified navigates history */
    li      t0, KEY_UP
    beq     s1, t0, .Lkey_up
    li      t0, KEY_DOWN
    beq     s1, t0, .Lkey_down

    /* Prompt navigation & editing keys */
    li      t0, KEY_LEFT
    beq     s1, t0, .Lkey_left
    li      t0, KEY_RIGHT
    beq     s1, t0, .Lkey_right
    li      t0, KEY_HOME
    beq     s1, t0, .Lkey_home
    li      t0, KEY_END
    beq     s1, t0, .Lkey_end
    li      t0, KEY_BACKSPACE
    beq     s1, t0, .Lkey_bs
    li      t0, KEY_DELETE
    beq     s1, t0, .Lkey_del
    li      t0, KEY_ESC
    beq     s1, t0, .Lkey_esc

    /* Enter / Keypad Enter */
    li      t0, KEY_ENTER
    beq     s1, t0, .Lkey_enter
    li      t0, KEY_KP_ENTER
    beq     s1, t0, .Lkey_enter

    /* Printable ASCII insertion: ignore if Ctrl/Alt/GUI is held */
    andi    t0, s2, DOS_MOD_NON_SHIFT_MASK
    bnez    t0, .Lpoll_loop

    mv      a0, s1
    mv      a1, s2
    li      a7, BIOS_KEYBOARD_KEYCODE_TO_ASCII
    ecall
    beqz    a0, .Lpoll_loop
    call    dos_prompt_insert
    j       .Lpoll_loop

.Lkey_pgup:
    li      a0, DOS_PAGE_SCROLL_LINES
    call    dos_console_scroll_up
    j       .Lpoll_loop

.Lkey_pgdn:
    li      a0, DOS_PAGE_SCROLL_LINES
    call    dos_console_scroll_down
    j       .Lpoll_loop

.Lkey_up:
    andi    t0, s2, DOS_MOD_CTRL_MASK
    bnez    t0, .Lkey_ctrl_up
    call    dos_prompt_hist_up
    j       .Lpoll_loop
.Lkey_ctrl_up:
    li      a0, 1
    call    dos_console_scroll_up
    j       .Lpoll_loop

.Lkey_down:
    andi    t0, s2, DOS_MOD_CTRL_MASK
    bnez    t0, .Lkey_ctrl_down
    call    dos_prompt_hist_down
    j       .Lpoll_loop
.Lkey_ctrl_down:
    li      a0, 1
    call    dos_console_scroll_down
    j       .Lpoll_loop

.Lkey_left:
    call    dos_prompt_left
    j       .Lpoll_loop

.Lkey_right:
    call    dos_prompt_right
    j       .Lpoll_loop

.Lkey_home:
    call    dos_prompt_home
    j       .Lpoll_loop

.Lkey_end:
    call    dos_prompt_end
    j       .Lpoll_loop

.Lkey_bs:
    call    dos_prompt_backspace
    j       .Lpoll_loop

.Lkey_del:
    call    dos_prompt_delete
    j       .Lpoll_loop

.Lkey_esc:
    call    dos_prompt_clear
    j       .Lpoll_loop

.Lkey_enter:
    /* Response-input mode: latch response (even if empty) and snap scroll */
    la      t0, dos_resp_mode
    lw      t0, 0(t0)
    beqz    t0, .Lkey_enter_shell
    la      t0, dos_resp_pending_ready
    lw      t0, 0(t0)
    bnez    t0, .Lpoll_loop
    call    dos_prompt_latch_response
    call    dos_console_scroll_bottom
    j       .Lpoll_loop

.Lkey_enter_shell:
    la      t0, dos_enter_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lpoll_loop
    beqz    s0, .Lpoll_loop

    mv      a0, s0
    call    dos_prompt_take_cmd         /* a0 = len (0 if empty -> no-op) */
    beqz    a0, .Lpoll_loop

    /* Non-empty command submitted: snap console to bottom & return len */
    mv      s1, a0
    call    dos_console_scroll_bottom
    mv      a0, s1
    j       .Lpoll_ret

.Lpoll_none:
    li      a0, 0

.Lpoll_ret:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Read-Only Defaults & Initialized UI Globals
 * ============================================================================ */
.section .rodata
str_default_sep_title:
    .asciz  "Oasis32 DOS v1.0"
str_init_cwd:
    .asciz  "<no disk>"

.section .data
.balign 4
.global dos_ui_enabled
dos_ui_enabled:
    .word   1
.global dos_enter_enabled
dos_enter_enabled:
    .word   1
.global dos_sep_title_ptr
dos_sep_title_ptr:
    .word   str_default_sep_title
.global dos_sep_cwd_ptr
dos_sep_cwd_ptr:
    .word   str_init_cwd
.global dos_sep_fill_char
dos_sep_fill_char:
    .word   DOS_SEP_FILL_CHAR
