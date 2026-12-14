/*
 * ============================================================================
 * Oasis32 DOS Utility — `ed` (Interactive Text Editor)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/ed` (DOS executable).
 *
 * Usage:
 *   ed [--readonly] [--gotoline <line>] <file>
 *
 * Pre-flight validates CLI args, resolves <file> against CWD, verifies the
 * parent directory exists and <file> is not a directory (and fits in the
 * text slab if it already exists) before disabling the DOS split-pane GUI.
 *
 * Fullscreen 80x60 Layout:
 *   - Rows 0..57 : 58-row editable text viewport (non-wrapping, hscroll)
 *   - Row  58    : Reverse-video status bar (filename[*], Ln/Col, or transient
 *                  command feedback cleared on the next keypress)
 *   - Row  59    : 1-row command prompt (`> `)
 *
 * Controls:
 *   Tap Left Ctrl           : Toggle focus between edit viewport & command bar
 *   Esc                     : Quit if clean (from either panel)
 *   Edit Window:
 *     Printable / Enter/Tab : Insert at cursor (replaces active selection)
 *     Backspace / Delete    : Delete char before / at cursor (or selection)
 *     Arrows / Home / End   : Move cursor (hold Shift to start/extend selection)
 *     Page Up / Page Down   : Move cursor +/- 29 lines (Shift extends selection)
 *     Ctrl+Arrows           : Scroll viewport +/- 1 row/col (Shift: +/- 8)
 *     Alt+Left / Alt+Right  : Undo / Redo (snaps cursor to `out_curspos`)
 *     Alt+Up / Alt+Down     : Previous / Next search match
 *   Command Bar (`> `):
 *     Up / Down             : Recall command history (non-wrapping, keeps draft)
 *     s                     : Save file
 *     rev                   : Revert file from disk (or clear if new)
 *     ed <file>             : Switch to another file (if clean; inherits --readonly)
 *     gl <line>             : Go to 1-based line number
 *     dl                    : Delete whole line at edit cursor
 *     c / x / v             : Copy / Cut selection to clipboard / Paste
 *     f <pat> / F <pat>     : Find pattern (case-insensitive / case-sensitive)
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"
#include "dos_abi.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"
#include "textbuf.h"
#include "ed_config.h"
#include "ed_view.h"
#include "ed_ui.h"
#include "ed_state.h"

#define ED_STATUS_ROW               58
#define ED_CMD_ROW                  59
#define ED_FOCUS_EDIT               0
#define ED_FOCUS_CMD                1

/* ============================================================================
 * Entry Point (`_start`)
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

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

    /* ------------------------------------------------------------------------
     * 1. Parse arguments: ed [--readonly] [--gotoline <line>] <file>
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    mv      a1, s1
    la      a2, ed_cli_opts
    call    ed_parse_args
    bltz    a0, .Lerr_usage

    la      t0, ed_cli_opts
    lw      s2, ED_OPTS_OFF_FNAME(t0)           /* s2 = <file> */
    lw      t1, ED_OPTS_OFF_READONLY(t0)
    la      t2, ed_readonly
    sw      t1, 0(t2)
    lw      t1, ED_OPTS_OFF_GOTOLINE(t0)
    la      t2, ed_gotoline
    sw      t1, 0(t2)

    la      t0, ed_fname_ptr
    sw      s2, 0(t0)

    /* ------------------------------------------------------------------------
     * 2. Resolve path, open user OasisFS volume, and walk to parent dir
     * ------------------------------------------------------------------------ */
    la      a0, ed_cwd_buf
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Lerr_no_disk

    la      a0, ed_cwd_buf
    mv      a1, s2
    la      a2, ed_abs_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lerr_bad_path

    la      a0, ed_disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lerr_open_vol

    la      a0, ed_disk_ctx
    la      a1, ed_parent_dir_ctx
    call    oafs_file_open_root
    bltz    a0, .Lerr_io

    la      s3, ed_abs_path_buf
.Lwalk_parent:
    mv      a0, s3
    la      a1, ed_target_name
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    bltz    a0, .Lerr_bad_path
    beqz    a1, .Lerr_is_dir                    /* "/" itself */
    mv      s3, a0
    beqz    s3, .Lwalk_at_target

    la      a0, ed_parent_dir_ctx
    la      a1, ed_tmp_file_ctx
    la      a2, ed_target_name
    call    oafs_dir_open
    bltz    a0, .Lerr_parent_missing
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lerr_parent_missing

    /* Copy ed_tmp_file_ctx -> ed_parent_dir_ctx (16 bytes) */
    la      t0, ed_tmp_file_ctx
    la      t1, ed_parent_dir_ctx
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
    /* ------------------------------------------------------------------------
     * 3. Initialize textbuf and probe/load target file if it already exists
     * ------------------------------------------------------------------------ */
    la      a0, ed_tbuf
    la      a1, ed_text_mem
    li      a2, ED_TEXT_CAP
    la      a3, ed_hist_mem
    li      a4, ED_HIST_CAP
    call    tbuf_init
    bltz    a0, .Lerr_io

    la      a0, ed_parent_dir_ctx
    la      a1, ed_tmp_file_ctx
    la      a2, ed_target_name
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lchk_open_err
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, .Lerr_not_found                 /* --readonly requires existing file */
    j       .Lenter_ui                          /* new file: start empty */
.Lchk_open_err:
    bltz    a0, .Lerr_io

    /* Reject directories */
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lerr_is_dir

    li      t0, 1
    la      t1, ed_file_exists
    sw      t0, 0(t1)

    /* Check file fits in ED_TEXT_CAP */
    la      a0, ed_tmp_file_ctx
    call    oafs_file_stat
    bltz    a0, .Lerr_io
    li      t0, ED_TEXT_CAP
    bgtu    a1, t0, .Lerr_too_large

    /* Stream file contents into tbuf via tbuf_load_append */
.Lload_loop:
    la      a0, ed_tmp_file_ctx
    la      a1, ed_io_buf
    li      a2, ED_IO_BUF_SIZE
    call    oafs_file_read
    bltz    a0, .Lerr_io
    beqz    a0, .Lenter_ui                      /* EOF */

    mv      a2, a0                              /* bytes_read */
    la      a0, ed_tbuf
    la      a1, ed_io_buf
    call    tbuf_load_append
    bltz    a0, .Lerr_too_large
    j       .Lload_loop

    /* ------------------------------------------------------------------------
     * 4. Enter fullscreen 80x60 text mode & run main event loop
     * ------------------------------------------------------------------------ */
.Lenter_ui:
    la      a0, ed_view
    la      a1, ed_tbuf
    li      a2, ED_VIEW_DEFAULT_ROWS
    li      a3, ED_VIEW_DEFAULT_COLS
    call    ed_view_init

    /* Apply optional --gotoline <line> (overrides /tmp/ed_state); otherwise
     * restore saved cursor/viewport position from /tmp/ed_state if present. */
    la      t0, ed_gotoline
    lw      a1, 0(t0)
    beqz    a1, .Ltry_restore_state
    la      a0, ed_tbuf
    call    ed_line_offset
    bltz    a0, .Linit_cmd
    mv      a1, a0
    la      a0, ed_view
    call    ed_view_set_cursor
    la      a0, ed_view
    call    ed_view_ensure_visible
    j       .Linit_cmd

.Ltry_restore_state:
    call    ed_state_load_table
    bltz    a0, .Linit_cmd
    la      a0, ed_state_tbl
    la      a1, ed_abs_path_buf
    call    ed_state_get
    beqz    a0, .Linit_cmd
    /* a1=cur_pos, a2=top_pos, a3=view_col */
    la      a0, ed_view
    call    ed_view_restore

.Linit_cmd:
    la      a0, ed_cmd
    call    ed_cmd_clear

    la      a0, ed_hist
    call    ed_hist_init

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

    li      a7, BIOS_TEXT_CLEAR
    ecall

    /* Set row 58 (status bar) to reverse video */
    li      t0, VIDEO_TEXT_ATTR_BASE + (ED_STATUS_ROW * ED_UI_COLS)
    addi    t1, t0, ED_UI_COLS
    li      t2, TEXT_ATTR_REVERSE
.Linit_status_attr:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    bltu    t0, t1, .Linit_status_attr

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

    call    ed_render

    /* Main keyboard event loop */
.Lmain_loop:
    li      a7, BIOS_KEYBOARD_READ
    ecall

    /* Feed every event (press & release) to focus-toggle detector */
    mv      a1, a0
    la      a0, ed_lctrl_state
    call    ed_focus_feed
    beqz    a0, .Lmain_loop                     /* ED_LCTRL_ACT_NONE */

    li      t0, ED_LCTRL_ACT_TOGGLE
    beq     a0, t0, .Lact_toggle_focus

    li      t0, ED_LCTRL_ACT_TOGGLE_AND_EV
    bne     a0, t0, .Ldispatch_event

    /* Rollover: toggle focus first, then dispatch stripped event in a1 */
    la      t0, ed_focus
    lw      t1, 0(t0)
    xori    t1, t1, 1
    sw      t1, 0(t0)
    li      s0, 1                               /* force redraw (focus changed) */
    j       .Ldispatch_ev_with_s0

.Ldispatch_event:
    li      s0, 0
.Ldispatch_ev_with_s0:
    /* Ignore key releases for all other actions */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t1, a1, t0
    beqz    t1, .Lmaybe_redraw

    andi    s2, a1, KEY_EVENT_CODE_MASK         /* s2 = keycode */
    srli    s3, a1, KEY_EVENT_MOD_SHIFT
    andi    s3, s3, 0xFF                        /* s3 = modifiers */

    /* Ignore pure modifier presses (0xE0..0xE7) so they don't wipe feedback */
    li      t0, KEY_LCTRL
    bgeu    s2, t0, .Lmaybe_redraw

    /* Any non-modifier keypress dismisses transient status-bar feedback */
    la      t0, ed_status_msg
    lw      t1, 0(t0)
    sw      zero, 0(t0)
    or      s0, s0, t1                          /* redraw if focus toggled OR msg cleared */

    /* Immediate quit shortcut from either panel (disabled if KEY_NONE) */
#if ED_KEY_QUIT_SHORTCUT != KEY_NONE
    li      t0, ED_KEY_QUIT_SHORTCUT
    beq     s2, t0, .Lact_esc_quit
#endif

    /* Dispatch by active panel focus */
    la      t0, ed_focus
    lw      t0, 0(t0)
    bnez    t0, .Lcmd_dispatch
    j       .Ledit_dispatch

.Lact_esc_quit:
    la      a0, ed_cmd
    call    ed_cmd_clear
    la      a0, ed_hist
    call    ed_hist_reset
    la      t0, ed_dirty
    lw      t0, 0(t0)
    bnez    t0, .Lquit_dirty
    call    ed_state_save_cur
    j       .Lquit_ok

.Lquit_dirty:
    la      t0, str_msg_dirty
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lcmd_ok_focus

.Lact_toggle_focus:
    la      t0, ed_status_msg
    sw      zero, 0(t0)
    la      t0, ed_focus
    lw      t1, 0(t0)
    xori    t1, t1, 1
    sw      t1, 0(t0)
    j       .Lredraw

/* ============================================================================
 * Command-Bar Input Dispatch (`ed_focus == ED_FOCUS_CMD`)
 * ============================================================================ */
.Lcmd_dispatch:
    li      t0, KEY_ENTER
    beq     s2, t0, .Lcmd_exec
    li      t0, KEY_KP_ENTER
    beq     s2, t0, .Lcmd_exec
    li      t0, KEY_BACKSPACE
    beq     s2, t0, .Lcmd_bs
    li      t0, KEY_DELETE
    beq     s2, t0, .Lcmd_del
    li      t0, KEY_LEFT
    beq     s2, t0, .Lcmd_left
    li      t0, KEY_RIGHT
    beq     s2, t0, .Lcmd_right
    li      t0, KEY_UP
    beq     s2, t0, .Lcmd_hist_up
    li      t0, KEY_DOWN
    beq     s2, t0, .Lcmd_hist_down
    li      t0, KEY_HOME
    beq     s2, t0, .Lcmd_home
    li      t0, KEY_END
    beq     s2, t0, .Lcmd_end

    /* Ignore Ctrl/Alt chords in command bar */
    andi    t0, s3, (KEY_MOD_LCTRL | KEY_MOD_RCTRL | KEY_MOD_LALT | KEY_MOD_RALT)
    bnez    t0, .Lmaybe_redraw

    mv      a0, s2
    mv      a1, s3
    li      a7, BIOS_KEYBOARD_KEYCODE_TO_ASCII
    ecall
    beqz    a0, .Lmaybe_redraw
    mv      a1, a0
    la      a0, ed_cmd
    call    ed_cmd_insert
    j       .Lredraw

.Lcmd_bs:
    la      a0, ed_cmd
    call    ed_cmd_backspace
    j       .Lredraw

.Lcmd_del:
    la      a0, ed_cmd
    call    ed_cmd_delete
    j       .Lredraw

.Lcmd_left:
    la      t0, ed_cmd
    lw      t1, ED_CMD_OFF_CUR(t0)
    beqz    t1, .Lmaybe_redraw
    addi    t1, t1, -1
    sw      t1, ED_CMD_OFF_CUR(t0)
    j       .Lredraw

.Lcmd_right:
    la      t0, ed_cmd
    lw      t1, ED_CMD_OFF_CUR(t0)
    lw      t2, ED_CMD_OFF_LEN(t0)
    bgeu    t1, t2, .Lmaybe_redraw
    addi    t1, t1, 1
    sw      t1, ED_CMD_OFF_CUR(t0)
    j       .Lredraw

.Lcmd_home:
    la      t0, ed_cmd
    sw      zero, ED_CMD_OFF_CUR(t0)
    j       .Lredraw

.Lcmd_end:
    la      t0, ed_cmd
    lw      t1, ED_CMD_OFF_LEN(t0)
    sw      t1, ED_CMD_OFF_CUR(t0)
    j       .Lredraw

.Lcmd_hist_up:
    la      a0, ed_hist
    la      a1, ed_cmd
    call    ed_hist_up
    beqz    a0, .Lmaybe_redraw
    j       .Lredraw

.Lcmd_hist_down:
    la      a0, ed_hist
    la      a1, ed_cmd
    call    ed_hist_down
    beqz    a0, .Lmaybe_redraw
    j       .Lredraw

.Lcmd_exec:
    la      a0, ed_hist
    la      a1, ed_cmd + ED_CMD_OFF_BUF
    call    ed_hist_push

    la      a0, ed_cmd + ED_CMD_OFF_BUF
    call    ed_cmd_parse
    mv      s2, a0                              /* s2 = cmd_id */
    mv      s3, a1                              /* s3 = arg_val or pat_ptr */

    li      t0, ED_CMD_ID_EMPTY
    beq     s2, t0, .Lcmd_ok_focus
    li      t0, ED_CMD_ID_SAVE
    beq     s2, t0, .Lcmd_do_save
    li      t0, ED_CMD_ID_REVERT
    beq     s2, t0, .Lcmd_do_revert
    li      t0, ED_CMD_ID_EDIT
    beq     s2, t0, .Lcmd_do_edit
    li      t0, ED_CMD_ID_DEL_LINE
    beq     s2, t0, .Lcmd_do_del_line
    li      t0, ED_CMD_ID_GOTO_LINE
    beq     s2, t0, .Lcmd_do_goto
    li      t0, ED_CMD_ID_COPY
    beq     s2, t0, .Lcmd_do_copy
    li      t0, ED_CMD_ID_CUT
    beq     s2, t0, .Lcmd_do_cut
    li      t0, ED_CMD_ID_PASTE
    beq     s2, t0, .Lcmd_do_paste
    li      t0, ED_CMD_ID_FIND_CI
    beq     s2, t0, .Lcmd_do_find
    li      t0, ED_CMD_ID_FIND_CS
    beq     s2, t0, .Lcmd_do_find
    li      t0, ED_CMD_ID_BAD_ARG
    beq     s2, t0, .Lcmd_err_arg

    /* ED_CMD_ID_UNKNOWN */
    la      t0, str_msg_unknown
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lcmd_ok_focus

.Lcmd_err_arg:
    la      t0, str_msg_bad_arg
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lcmd_ok_focus

.Lcmd_do_save:
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, .Lcmd_readonly
    call    ed_save_file
    bltz    a0, .Lcmd_save_fail
    la      t0, ed_dirty
    sw      zero, 0(t0)
    li      t0, 1
    la      t1, ed_file_exists
    sw      t0, 0(t1)
    la      t0, str_msg_saved
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lcmd_ok_focus

.Lcmd_save_fail:
    la      t0, str_msg_save_fail
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lcmd_ok_focus

.Lcmd_do_revert:
    call    ed_revert_file
    j       .Lcmd_ok_focus

.Lcmd_do_edit:
    la      t0, ed_dirty
    lw      t0, 0(t0)
    bnez    t0, .Lquit_dirty
    mv      a0, s3                              /* arg_ptr inside ed_cmd */
    call    ed_switch_file
    bnez    a0, .Lcmd_ok_focus                  /* non-zero = error msg set */
    j       .Lquit_ok

.Lcmd_do_del_line:
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, .Lcmd_readonly
    la      t0, ed_view
    lw      s2, ED_VIEW_OFF_CUR_POS(t0)
    la      a0, ed_tbuf
    mv      a1, s2
    call    ed_line_delete_range
    bltz    a0, .Lcmd_ok_focus
    beqz    a1, .Lcmd_ok_focus
    mv      s3, a0                              /* s3 = line_start */
    addi    sp, sp, -16
    sw      a1, 0(sp)
    la      a0, ed_tbuf
    mv      a1, s2
    call    tbuf_checkpoint
    lw      a2, 0(sp)
    addi    sp, sp, 16
    la      a0, ed_tbuf
    mv      a1, s3
    call    tbuf_delete
    bltz    a0, .Lcmd_ok_focus
    li      t0, 1
    la      t1, ed_dirty
    sw      t0, 0(t1)
    la      a0, ed_view
    call    ed_view_sel_clear
    la      a0, ed_view
    mv      a1, s3
    call    ed_view_set_cursor
    la      a0, ed_view
    call    ed_view_ensure_visible
    j       .Lcmd_ok_focus

.Lcmd_do_goto:
    la      a0, ed_tbuf
    mv      a1, s3                              /* 1-based target line */
    call    ed_line_offset
    bltz    a0, .Lcmd_ok_focus
    mv      s3, a0
    la      a0, ed_view
    call    ed_view_sel_clear
    la      a0, ed_view
    mv      a1, s3
    call    ed_view_set_cursor
    la      a0, ed_view
    call    ed_view_ensure_visible
    j       .Lcmd_ok_focus

.Lcmd_do_copy:
    call    ed_copy_sel
    j       .Lcmd_ok_focus

.Lcmd_do_cut:
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, .Lcmd_readonly
    call    ed_cut_sel
    j       .Lcmd_ok_focus

.Lcmd_do_paste:
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, .Lcmd_readonly
    call    ed_paste_clip
    j       .Lcmd_ok_focus

.Lcmd_readonly:
    la      t0, str_msg_readonly
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lcmd_ok_focus

.Lcmd_do_find:
    la      t1, ed_search_pat
    li      t2, 0
1:
    lbu     t3, 0(s3)
    sb      t3, 0(t1)
    beqz    t3, 2f
    addi    s3, s3, 1
    addi    t1, t1, 1
    addi    t2, t2, 1
    j       1b
2:
    la      t0, ed_search_len
    sw      t2, 0(t0)
    li      t0, ED_CMD_ID_FIND_CI
    seqz    t3, zero
    beq     s2, t0, 3f
    li      t3, 0
3:
    la      t0, ed_search_ci
    sw      t3, 0(t0)
    call    ed_find_cmd
    j       .Lcmd_ok_focus

.Lcmd_ok_focus:
    la      a0, ed_cmd
    call    ed_cmd_clear
#if ED_CMD_ENTER_RETURNS_FOCUS
    la      t0, ed_focus
    sw      zero, 0(t0)                         /* return focus to edit pane */
#endif
    j       .Lredraw

/* ============================================================================
 * Edit-Window Input Dispatch (`ed_focus == ED_FOCUS_EDIT`)
 * ============================================================================ */
.Ledit_dispatch:
    /* Check Alt-action chords (Undo / Redo / Prev Match / Next Match) */
    andi    t0, s3, ED_MOD_ALT_ACTION
    beqz    t0, .Lchk_ctrl

    li      t1, ED_KEY_UNDO
    beq     s2, t1, .Lact_undo
    li      t1, ED_KEY_REDO
    beq     s2, t1, .Lact_redo
    li      t1, ED_KEY_FIND_PREV
    beq     s2, t1, .Lact_find_prev
    li      t1, ED_KEY_FIND_NEXT
    beq     s2, t1, .Lact_find_next
    j       .Lmaybe_redraw

.Lchk_ctrl:
    /* Check viewport scroll chords (without moving logical cursor) */
    andi    t0, s3, ED_MOD_SCROLL
    beqz    t0, .Lchk_special

    li      t1, ED_KEY_SCROLL_UP
    beq     s2, t1, .Lact_scroll_up
    li      t1, ED_KEY_SCROLL_DOWN
    beq     s2, t1, .Lact_scroll_dn
    li      t1, ED_KEY_SCROLL_LEFT
    beq     s2, t1, .Lact_scroll_left
    li      t1, ED_KEY_SCROLL_RIGHT
    beq     s2, t1, .Lact_scroll_right
    j       .Lmaybe_redraw

.Lchk_special:
    /* Navigation keys */
    li      t0, KEY_LEFT
    beq     s2, t0, .Lact_left
    li      t0, KEY_RIGHT
    beq     s2, t0, .Lact_right
    li      t0, KEY_UP
    beq     s2, t0, .Lact_up
    li      t0, KEY_DOWN
    beq     s2, t0, .Lact_down
    li      t0, KEY_HOME
    beq     s2, t0, .Lact_home
    li      t0, KEY_END
    beq     s2, t0, .Lact_end
    li      t0, KEY_PAGEUP
    beq     s2, t0, .Lact_pgup
    li      t0, KEY_PAGEDOWN
    beq     s2, t0, .Lact_pgdn

    /* Editing keys */
    li      t0, KEY_ENTER
    beq     s2, t0, .Lact_enter
    li      t0, KEY_KP_ENTER
    beq     s2, t0, .Lact_enter
    li      t0, KEY_TAB
    beq     s2, t0, .Lact_tab
    li      t0, KEY_BACKSPACE
    beq     s2, t0, .Lact_backspace
    li      t0, KEY_DELETE
    beq     s2, t0, .Lact_delete

    /* Printable ASCII translation */
    mv      a0, s2
    mv      a1, s3
    li      a7, BIOS_KEYBOARD_KEYCODE_TO_ASCII
    ecall
    beqz    a0, .Lmaybe_redraw
    call    ed_insert_char
    j       .Lredraw

/* --- Viewport Scrolling (no cursor movement, no ensure_visible) --- */
.Lact_scroll_up:
    li      a1, -1
    andi    t0, s3, ED_MOD_SCROLL_FAST
    beqz    t0, 1f
    li      a1, -ED_SCROLL_FAST_STEP
1:
    la      a0, ed_view
    call    ed_view_scroll_lines
    j       .Lredraw

.Lact_scroll_dn:
    li      a1, 1
    andi    t0, s3, ED_MOD_SCROLL_FAST
    beqz    t0, 1f
    li      a1, ED_SCROLL_FAST_STEP
1:
    la      a0, ed_view
    call    ed_view_scroll_lines
    j       .Lredraw

.Lact_scroll_left:
    li      a1, -1
    andi    t0, s3, ED_MOD_SCROLL_FAST
    beqz    t0, 1f
    li      a1, -ED_SCROLL_FAST_STEP
1:
    la      a0, ed_view
    call    ed_view_scroll_cols
    j       .Lredraw

.Lact_scroll_right:
    li      a1, 1
    andi    t0, s3, ED_MOD_SCROLL_FAST
    beqz    t0, 1f
    li      a1, ED_SCROLL_FAST_STEP
1:
    la      a0, ed_view
    call    ed_view_scroll_cols
    j       .Lredraw

/* --- Cursor Navigation (Shift starts/extends selection; plain clears) --- */
.Lact_left:
    mv      a0, s3
    call    ed_nav_prep_sel
    la      a0, ed_view
    call    ed_view_move_left
    j       .Lensure_and_redraw

.Lact_right:
    mv      a0, s3
    call    ed_nav_prep_sel
    la      a0, ed_view
    call    ed_view_move_right
    j       .Lensure_and_redraw

.Lact_up:
    mv      a0, s3
    call    ed_nav_prep_sel
    la      a0, ed_view
    li      a1, -1
    call    ed_view_move_lines
    j       .Lensure_and_redraw

.Lact_down:
    mv      a0, s3
    call    ed_nav_prep_sel
    la      a0, ed_view
    li      a1, 1
    call    ed_view_move_lines
    j       .Lensure_and_redraw

.Lact_home:
    mv      a0, s3
    call    ed_nav_prep_sel
    la      a0, ed_view
    call    ed_view_move_home
    j       .Lensure_and_redraw

.Lact_end:
    mv      a0, s3
    call    ed_nav_prep_sel
    la      a0, ed_view
    call    ed_view_move_end
    j       .Lensure_and_redraw

.Lact_pgup:
    mv      a0, s3
    call    ed_nav_prep_sel
    la      a0, ed_view
    li      a1, -ED_PAGE_STEP
    call    ed_view_move_lines
    j       .Lensure_and_redraw

.Lact_pgdn:
    mv      a0, s3
    call    ed_nav_prep_sel
    la      a0, ed_view
    li      a1, ED_PAGE_STEP
    call    ed_view_move_lines
    j       .Lensure_and_redraw

/* --- Editing Actions --- */
.Lact_enter:
    li      a0, '\n'
    call    ed_insert_char
    j       .Lredraw

.Lact_tab:
    li      a0, '\t'
    call    ed_insert_char
    j       .Lredraw

.Lact_backspace:
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, .Lact_readonly
    la      a0, ed_view
    call    ed_view_sel_range
    bnez    a0, .Lact_del_sel
    la      t0, ed_view
    lw      s2, ED_VIEW_OFF_CUR_POS(t0)
    beqz    s2, .Lensure_and_redraw
    la      a0, ed_tbuf
    mv      a1, s2
    call    tbuf_checkpoint
    la      a0, ed_tbuf
    addi    a1, s2, -1
    li      a2, 1
    call    tbuf_delete
    bltz    a0, .Lredraw
    li      t0, 1
    la      t1, ed_dirty
    sw      t0, 0(t1)
    la      a0, ed_view
    addi    a1, s2, -1
    call    ed_view_set_cursor
    j       .Lensure_and_redraw

.Lact_delete:
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, .Lact_readonly
    la      a0, ed_view
    call    ed_view_sel_range
    bnez    a0, .Lact_del_sel
    la      a0, ed_tbuf
    call    tbuf_len
    la      t0, ed_view
    lw      s2, ED_VIEW_OFF_CUR_POS(t0)
    bgeu    s2, a0, .Lensure_and_redraw
    la      a0, ed_tbuf
    mv      a1, s2
    call    tbuf_checkpoint
    la      a0, ed_tbuf
    mv      a1, s2
    li      a2, 1
    call    tbuf_delete
    bltz    a0, .Lredraw
    li      t0, 1
    la      t1, ed_dirty
    sw      t0, 0(t1)
    la      a0, ed_view
    mv      a1, s2
    call    ed_view_set_cursor
    j       .Lensure_and_redraw

/* Shared Backspace/Delete path when a selection [a1, a2) is active */
.Lact_del_sel:
    mv      s2, a1                              /* s2 = sel_start */
    sub     s3, a2, a1                          /* s3 = sel_len */
    la      t0, ed_view
    lw      a1, ED_VIEW_OFF_CUR_POS(t0)
    la      a0, ed_tbuf
    call    tbuf_checkpoint
    la      a0, ed_tbuf
    mv      a1, s2
    mv      a2, s3
    call    tbuf_delete
    bltz    a0, .Lredraw
    la      a0, ed_view
    call    ed_view_sel_clear
    li      t0, 1
    la      t1, ed_dirty
    sw      t0, 0(t1)
    la      a0, ed_view
    mv      a1, s2
    call    ed_view_set_cursor
    j       .Lensure_and_redraw

.Lact_undo:
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, .Lact_readonly
    la      t0, ed_view
    lw      a1, ED_VIEW_OFF_CUR_POS(t0)
    la      a0, ed_tbuf
    call    tbuf_undo
    bnez    a0, .Lmaybe_redraw                  /* TBUF_UNDO_EMPTY or <0 */
    mv      s2, a1                              /* save out_curspos */
    la      a0, ed_view
    call    ed_view_sel_clear
    li      t0, 1
    la      t1, ed_dirty
    sw      t0, 0(t1)
    la      a0, ed_view
    mv      a1, s2
    call    ed_view_set_cursor
    j       .Lensure_and_redraw

.Lact_redo:
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, .Lact_readonly
    la      t0, ed_view
    lw      a1, ED_VIEW_OFF_CUR_POS(t0)
    la      a0, ed_tbuf
    call    tbuf_redo
    bnez    a0, .Lmaybe_redraw                  /* TBUF_UNDO_EMPTY or <0 */
    mv      s2, a1                              /* save out_curspos */
    la      a0, ed_view
    call    ed_view_sel_clear
    li      t0, 1
    la      t1, ed_dirty
    sw      t0, 0(t1)
    la      a0, ed_view
    mv      a1, s2
    call    ed_view_set_cursor
    j       .Lensure_and_redraw

.Lact_find_prev:
    call    ed_find_prev
    j       .Lredraw

.Lact_find_next:
    call    ed_find_next
    j       .Lredraw

.Lact_readonly:
    la      t0, str_msg_readonly
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lredraw

.Lmaybe_redraw:
    /* If a transient status message was cleared on this key, refresh bar */
    beqz    s0, .Lmain_loop
    j       .Lredraw

.Lensure_and_redraw:
    la      a0, ed_view
    call    ed_view_ensure_visible
.Lredraw:
    call    ed_render
    j       .Lmain_loop

/* --- Clean Exit --- */
.Lquit_ok:
    li      a0, 1
    li      a1, 30
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall
    li      a0, 0
    j       .Lexit

/* --- Pre-Flight Error Handlers (DOS UI still active) --- */
.Lerr_usage:
    la      a0, str_err_usage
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
.Lerr_too_large:
    la      a0, str_err_too_large
    j       .Lprint_err
.Lerr_not_found:
    la      a0, str_err_not_found
    j       .Lprint_err
.Lerr_io:
    la      a0, str_err_io
.Lprint_err:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1

.Lexit:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start


/* ============================================================================
 * ed_nav_prep_sel(a0=mods) -> (void)
 * ============================================================================ */
.section .text.ed_nav_prep_sel, "ax", @progbits
.type   ed_nav_prep_sel, @function
ed_nav_prep_sel:
    andi    t0, a0, ED_MOD_SELECT
    la      a0, ed_view
    bnez    t0, 1f
    tail    ed_view_sel_clear
1:
    tail    ed_view_sel_begin
.size ed_nav_prep_sel, . - ed_nav_prep_sel


/* ============================================================================
 * ed_insert_char(a0=byte) -> (void)
 * ============================================================================
 * If a selection is active, replaces it with `byte` in a single atomic
 * `tbuf_checkpoint` batch; otherwise inserts `byte` at `cur_pos`.
 * ============================================================================ */
.section .text.ed_insert_char, "ax", @progbits
.type   ed_insert_char, @function
ed_insert_char:
    la      t0, ed_readonly
    lw      t0, 0(t0)
    beqz    t0, 1f
    la      t0, str_msg_readonly
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    ret
1:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                              /* s0 = byte */
    la      t0, ed_view
    lw      s1, ED_VIEW_OFF_CUR_POS(t0)         /* s1 = orig cur_pos (for cp) */

    la      a0, ed_view
    call    ed_view_sel_range
    beqz    a0, .Leic_no_sel

    /* Replace active selection [a1, a2) in one undo batch */
    mv      s2, a1                              /* s2 = sel_start */
    sub     s3, a2, a1                          /* s3 = sel_len */

    la      a0, ed_tbuf
    mv      a1, s1
    call    tbuf_checkpoint

    la      a0, ed_tbuf
    mv      a1, s2
    mv      a2, s3
    call    tbuf_delete
    bltz    a0, .Leic_ret

    la      a0, ed_view
    call    ed_view_sel_clear

    mv      s1, s2                              /* insert at sel_start */
    j       .Leic_do_ins

.Leic_no_sel:
    la      a0, ed_tbuf
    mv      a1, s1
    call    tbuf_checkpoint

.Leic_do_ins:
    la      a0, ed_tbuf
    mv      a1, s1
    mv      a2, s0
    call    tbuf_insert_byte
    bltz    a0, .Leic_full

    li      t0, 1
    la      t1, ed_dirty
    sw      t0, 0(t1)

    la      a0, ed_view
    addi    a1, s1, 1
    call    ed_view_set_cursor

    la      a0, ed_view
    call    ed_view_ensure_visible
    j       .Leic_ret

.Leic_full:
    la      t0, str_msg_buf_full
    la      t1, ed_status_msg
    sw      t0, 0(t1)

.Leic_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_insert_char, . - ed_insert_char


/* ============================================================================
 * ed_clip_write_range(a0 = sel_start, a1 = sel_len) -> a0 = 0 on ok, < 0 err
 *   Creates `/tmp` if missing and streams `[sel_start, sel_start + sel_len)`
 *   from `ed_tbuf` to `/tmp/clipboard` via `ed_io_buf` (preserves
 *   `ed_parent_dir_ctx`).
 * ============================================================================ */
.section .text.ed_clip_write_range, "ax", @progbits
.type   ed_clip_write_range, @function
ed_clip_write_range:
    addi    sp, sp, -48                         /* 0..15: tmp_dir_ctx, 16..47: regs */
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)

    mv      s0, a0                              /* s0 = cur pos */
    mv      s1, a1                              /* s1 = remaining */

    la      a0, ed_disk_ctx
    mv      a1, sp                              /* tmp_dir_ctx = root */
    call    oafs_file_open_root
    bltz    a0, .Lecw_err

    /* Open or create /tmp */
    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_dir_tmp
    call    oafs_dir_open
    bgez    a0, .Lecw_chk_tmp
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lecw_err
    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_dir_tmp
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lecw_err
    j       .Lecw_tmp_ok

.Lecw_chk_tmp:
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lecw_err

.Lecw_tmp_ok:
    /* Copy ed_tmp_file_ctx -> tmp_dir_ctx (sp) */
    la      t0, ed_tmp_file_ctx
    lw      t1,  0(t0); sw t1,  0(sp)
    lw      t1,  4(t0); sw t1,  4(sp)
    lw      t1,  8(t0); sw t1,  8(sp)
    lw      t1, 12(t0); sw t1, 12(sp)

    /* Open+truncate or create /tmp/clipboard */
    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_file_clip
    call    oafs_dir_open
    bltz    a0, .Lecw_create
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lecw_err
    la      a0, ed_tmp_file_ctx
    call    oafs_file_truncate
    bltz    a0, .Lecw_err
    j       .Lecw_stream

.Lecw_create:
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lecw_err
    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_file_clip
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    call    oafs_dir_create
    bltz    a0, .Lecw_err

.Lecw_stream:
    beqz    s1, .Lecw_ok
    li      s2, ED_IO_BUF_SIZE
    bgeu    s1, s2, 1f
    mv      s2, s1
1:
    la      a0, ed_tbuf
    mv      a1, s0
    la      a2, ed_io_buf
    mv      a3, s2
    call    tbuf_read
    bltz    a0, .Lecw_err

    la      a0, ed_tmp_file_ctx
    la      a1, ed_io_buf
    mv      a2, s2
    call    oafs_file_write
    bltz    a0, .Lecw_err

    add     s0, s0, s2
    sub     s1, s1, s2
    j       .Lecw_stream

.Lecw_ok:
    li      a0, 0
    j       .Lecw_ret
.Lecw_err:
    li      a0, -1
.Lecw_ret:
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size ed_clip_write_range, . - ed_clip_write_range


/* ============================================================================
 * ed_copy_sel() / ed_cut_sel() / ed_paste_clip()
 * ============================================================================ */
.section .text.ed_copy_sel, "ax", @progbits
.type   ed_copy_sel, @function
ed_copy_sel:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      a0, ed_view
    call    ed_view_sel_range
    beqz    a0, .Lecs_none
    sub     a2, a2, a1                          /* sel_len */
    mv      a0, a1                              /* sel_start */
    mv      a1, a2                              /* sel_len */
    call    ed_clip_write_range
    bltz    a0, .Lecs_fail

    la      t0, str_msg_copied
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lecs_ret

.Lecs_none:
    la      t0, str_msg_no_sel
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lecs_ret

.Lecs_fail:
    la      t0, str_msg_clip_fail
    la      t1, ed_status_msg
    sw      t0, 0(t1)

.Lecs_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_copy_sel, . - ed_copy_sel


.section .text.ed_cut_sel, "ax", @progbits
.type   ed_cut_sel, @function
ed_cut_sel:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)

    la      a0, ed_view
    call    ed_view_sel_range
    beqz    a0, .Lexs_none
    mv      s0, a1                              /* s0 = sel_start */
    sub     s1, a2, a1                          /* s1 = sel_len */

    mv      a0, s0
    mv      a1, s1
    call    ed_clip_write_range
    bltz    a0, .Lexs_fail

    la      t0, ed_view
    lw      a1, ED_VIEW_OFF_CUR_POS(t0)
    la      a0, ed_tbuf
    call    tbuf_checkpoint

    la      a0, ed_tbuf
    mv      a1, s0
    mv      a2, s1
    call    tbuf_delete
    bltz    a0, .Lexs_ret

    la      a0, ed_view
    call    ed_view_sel_clear
    li      t0, 1
    la      t1, ed_dirty
    sw      t0, 0(t1)
    la      a0, ed_view
    mv      a1, s0
    call    ed_view_set_cursor
    la      a0, ed_view
    call    ed_view_ensure_visible

    la      t0, str_msg_cut
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lexs_ret

.Lexs_none:
    la      t0, str_msg_no_sel
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lexs_ret

.Lexs_fail:
    la      t0, str_msg_clip_fail
    la      t1, ed_status_msg
    sw      t0, 0(t1)

.Lexs_ret:
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_cut_sel, . - ed_cut_sel


.section .text.ed_paste_clip, "ax", @progbits
.type   ed_paste_clip, @function
ed_paste_clip:
    addi    sp, sp, -48                         /* 0..15: tmp_dir_ctx, 16..47: regs */
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)

    /* Open /tmp/clipboard (missing or 0-byte -> "Clipboard empty") */
    la      a0, ed_disk_ctx
    mv      a1, sp
    call    oafs_file_open_root
    bltz    a0, .Lepc_fail

    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_dir_tmp
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lepc_empty
    bltz    a0, .Lepc_fail
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lepc_empty

    la      t0, ed_tmp_file_ctx
    lw      t1,  0(t0); sw t1,  0(sp)
    lw      t1,  4(t0); sw t1,  4(sp)
    lw      t1,  8(t0); sw t1,  8(sp)
    lw      t1, 12(t0); sw t1, 12(sp)

    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_file_clip
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lepc_empty
    bltz    a0, .Lepc_fail
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lepc_empty

    la      a0, ed_tmp_file_ctx
    call    oafs_file_stat
    bltz    a0, .Lepc_fail
    mv      s0, a1                              /* s0 = clip_len */
    beqz    s0, .Lepc_empty

    la      a0, ed_view
    call    ed_view_sel_range
    mv      s1, a0                              /* s1 = has_sel */
    mv      s2, a1                              /* s2 = sel_start (if has_sel) */
    sub     s3, a2, a1                          /* s3 = sel_len (0 if !has_sel) */
    bnez    s1, 1f
    la      t0, ed_view
    lw      s2, ED_VIEW_OFF_CUR_POS(t0)         /* ins_pos = cur_pos */
    li      s3, 0
1:
    /* Atomic capacity pre-check: free + sel_len >= clip_len */
    la      a0, ed_tbuf
    call    tbuf_free
    add     t0, a0, s3
    bltu    t0, s0, .Lepc_full

    la      t0, ed_view
    lw      a1, ED_VIEW_OFF_CUR_POS(t0)
    la      a0, ed_tbuf
    call    tbuf_checkpoint

    beqz    s1, .Lepc_stream
    la      a0, ed_tbuf
    mv      a1, s2
    mv      a2, s3
    call    tbuf_delete
    bltz    a0, .Lepc_ret
    la      a0, ed_view
    call    ed_view_sel_clear

.Lepc_stream:
    mv      s4, s2                              /* s4 = cur ins_pos */
.Lepc_loop:
    beqz    s0, .Lepc_done
    li      a2, ED_IO_BUF_SIZE
    bgeu    s0, a2, 1f
    mv      a2, s0
1:
    la      a0, ed_tmp_file_ctx
    la      a1, ed_io_buf
    call    oafs_file_read
    bltz    a0, .Lepc_fail
    beqz    a0, .Lepc_done
    mv      s3, a0                              /* s3 = bytes_read */

    la      a0, ed_tbuf
    mv      a1, s4
    la      a2, ed_io_buf
    mv      a3, s3
    call    tbuf_insert
    bltz    a0, .Lepc_full

    add     s4, s4, s3
    sub     s0, s0, s3
    j       .Lepc_loop

.Lepc_done:
    li      t0, 1
    la      t1, ed_dirty
    sw      t0, 0(t1)
    la      a0, ed_view
    mv      a1, s4
    call    ed_view_set_cursor
    la      a0, ed_view
    call    ed_view_ensure_visible

    la      t0, str_msg_pasted
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lepc_ret

.Lepc_empty:
    la      t0, str_msg_clip_empty
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lepc_ret

.Lepc_fail:
    la      t0, str_msg_clip_fail
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lepc_ret

.Lepc_full:
    la      t0, str_msg_buf_full
    la      t1, ed_status_msg
    sw      t0, 0(t1)

.Lepc_ret:
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size ed_paste_clip, . - ed_paste_clip


/* ============================================================================
 * Search Helpers: ed_select_match / ed_find_cmd / ed_find_next / ed_find_prev
 * ============================================================================ */
.section .text.ed_select_match, "ax", @progbits
.type   ed_select_match, @function
/* a0 = match_pos, a1 = dist, a2 = is_backward */
ed_select_match:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    mv      s0, a0                              /* s0 = match_pos */
    /* Format status message: "Found match <dist> chars forward/backward" */
    la      a0, ed_find_msg_buf
    /* a1 = dist, a2 = is_backward */
    call    ed_fmt_find_msg
    la      t0, ed_find_msg_buf
    la      t1, ed_status_msg
    sw      t0, 0(t1)

    /* Select [match_pos, match_pos + ed_search_len) */
    la      t0, ed_view
    sw      s0, ED_VIEW_OFF_SEL_ANCHOR(t0)
    la      t1, ed_search_len
    lw      t1, 0(t1)
    add     a1, s0, t1
    la      a0, ed_view
    call    ed_view_set_cursor
    la      a0, ed_view
    call    ed_view_ensure_visible

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_select_match, . - ed_select_match


.section .text.ed_find_cmd, "ax", @progbits
.type   ed_find_cmd, @function
ed_find_cmd:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    la      t0, ed_view
    lw      s0, ED_VIEW_OFF_CUR_POS(t0)         /* s0 = ref_pos */

    /* 1. Try forward from cur_pos */
    la      a0, ed_tbuf
    mv      a1, s0
    la      a2, ed_search_pat
    la      t0, ed_search_len
    lw      a3, 0(t0)
    la      t0, ed_search_ci
    lw      a4, 0(t0)
    call    ed_find_forward
    bltz    a0, .Lefc_try_bwd

    sub     a1, a0, s0                          /* dist forward */
    li      a2, 0
    call    ed_select_match
    j       .Lefc_ret

.Lefc_try_bwd:
    /* 2. Fallback: search backward from cur_pos - 1 */
    beqz    s0, .Lefc_not_found
    la      a0, ed_tbuf
    addi    a1, s0, -1
    la      a2, ed_search_pat
    la      t0, ed_search_len
    lw      a3, 0(t0)
    la      t0, ed_search_ci
    lw      a4, 0(t0)
    call    ed_find_backward
    bltz    a0, .Lefc_not_found

    sub     a1, s0, a0                          /* dist backward */
    li      a2, 1
    call    ed_select_match
    j       .Lefc_ret

.Lefc_not_found:
    la      t0, str_msg_not_found
    la      t1, ed_status_msg
    sw      t0, 0(t1)

.Lefc_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_find_cmd, . - ed_find_cmd


.section .text.ed_find_next, "ax", @progbits
.type   ed_find_next, @function
ed_find_next:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    la      t0, ed_search_len
    lw      t0, 0(t0)
    beqz    t0, .Lefn_no_pat

    la      a0, ed_view
    call    ed_view_sel_range
    bnez    a0, 1f
    la      t0, ed_view
    lw      a1, ED_VIEW_OFF_CUR_POS(t0)
1:
    mv      s0, a1                              /* s0 = ref_pos */
    la      a0, ed_tbuf
    addi    a1, s0, 1                           /* start strictly after ref_pos */
    la      a2, ed_search_pat
    la      t0, ed_search_len
    lw      a3, 0(t0)
    la      t0, ed_search_ci
    lw      a4, 0(t0)
    call    ed_find_forward
    bltz    a0, .Lefn_none

    sub     a1, a0, s0
    li      a2, 0
    call    ed_select_match
    j       .Lefn_ret

.Lefn_no_pat:
    la      t0, str_msg_no_pat
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lefn_ret

.Lefn_none:
    la      t0, str_msg_no_next
    la      t1, ed_status_msg
    sw      t0, 0(t1)

.Lefn_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_find_next, . - ed_find_next


.section .text.ed_find_prev, "ax", @progbits
.type   ed_find_prev, @function
ed_find_prev:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    la      t0, ed_search_len
    lw      t0, 0(t0)
    beqz    t0, .Lefp_no_pat

    la      a0, ed_view
    call    ed_view_sel_range
    bnez    a0, 1f
    la      t0, ed_view
    lw      a1, ED_VIEW_OFF_CUR_POS(t0)
1:
    mv      s0, a1                              /* s0 = ref_pos */
    beqz    s0, .Lefp_none

    la      a0, ed_tbuf
    addi    a1, s0, -1
    la      a2, ed_search_pat
    la      t0, ed_search_len
    lw      a3, 0(t0)
    la      t0, ed_search_ci
    lw      a4, 0(t0)
    call    ed_find_backward
    bltz    a0, .Lefp_none

    sub     a1, s0, a0
    li      a2, 1
    call    ed_select_match
    j       .Lefp_ret

.Lefp_no_pat:
    la      t0, str_msg_no_pat
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lefp_ret

.Lefp_none:
    la      t0, str_msg_no_prev
    la      t1, ed_status_msg
    sw      t0, 0(t1)

.Lefp_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_find_prev, . - ed_find_prev


/* ============================================================================
 * ed_render() -> (void)
 * ============================================================================
 * Renders rows 0..57 (edit viewport), row 58 (reverse-video status bar),
 * row 59 (command bar), and positions the blinking hardware cursor in the
 * active panel.
 * ============================================================================ */
.section .text.ed_render, "ax", @progbits
.type   ed_render, @function
ed_render:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)

    /* 1. Render rows 0..57 directly into VIDEO_TEXT_BUF_BASE & VIDEO_TEXT_ATTR_BASE */
    la      t0, ed_view
    lw      s0, ED_VIEW_OFF_TOP_POS(t0)         /* s0 = cur line_pos */
    li      s1, VIDEO_TEXT_ATTR_BASE            /* s1 = dst attr row ptr */
    li      s2, 0                               /* s2 = row (0..57) */
    li      s3, VIDEO_TEXT_BUF_BASE             /* s3 = dst char row ptr */
    li      s4, 1                               /* s4 = has_more_lines */
    li      s5, ED_VIEW_DEFAULT_ROWS

.Ler_row_loop:
    bgeu    s2, s5, .Ler_status
    beqz    s4, .Ler_blank_row

    la      a0, ed_view
    mv      a1, s0
    mv      a2, s3
    mv      a3, s1
    call    ed_view_render_row_sel
    bltz    a0, .Ler_blank_row
    mv      s0, a0                              /* next line_start */
    mv      s4, a1                              /* has_next */
    j       .Ler_next_row

.Ler_blank_row:
    mv      t0, s3
    mv      t3, s1
    addi    t1, s3, ED_VIEW_DEFAULT_COLS
    li      t2, ' '
1:
    sb      t2, 0(t0)
    sb      zero, 0(t3)
    addi    t0, t0, 1
    addi    t3, t3, 1
    bltu    t0, t1, 1b

.Ler_next_row:
    addi    s3, s3, ED_VIEW_DEFAULT_COLS
    addi    s1, s1, ED_VIEW_DEFAULT_COLS
    addi    s2, s2, 1
    j       .Ler_row_loop

    /* 2. Render row 58 (reverse-video status bar) */
.Ler_status:
    la      t0, ed_status_msg
    lw      s0, 0(t0)                           /* s0 = msg_cstr (or 0) */
    li      a3, 1
    li      a4, 1
    bnez    s0, .Ler_fmt_status                 /* skip line/col scan if msg active */

    la      t0, ed_view
    lw      a1, ED_VIEW_OFF_CUR_POS(t0)
    la      a0, ed_tbuf
    call    ed_pos_to_line_col
    bltz    a0, .Ler_fmt_status
    mv      a3, a0                              /* line_1based */
    mv      a4, a1                              /* col_1based */

.Ler_fmt_status:
    li      a0, VIDEO_TEXT_BUF_BASE + (ED_STATUS_ROW * ED_UI_COLS)
    la      t0, ed_fname_ptr
    lw      a1, 0(t0)
    la      t0, ed_readonly
    lw      t0, 0(t0)
    bnez    t0, 1f
    la      t0, ed_dirty
    lw      a2, 0(t0)
    j       2f
1:
    li      a2, ED_STATUS_READONLY
2:
    mv      a5, s0
    call    ed_format_status

    /* 3. Render row 59 (command bar) */
    la      a0, ed_cmd
    li      a1, VIDEO_TEXT_BUF_BASE + (ED_CMD_ROW * ED_UI_COLS)
    call    ed_cmd_render
    mv      s0, a0                              /* s0 = cmd cursor col (2..79) */

    /* 4. Position blinking hardware cursor in active panel */
    la      t0, ed_focus
    lw      t0, 0(t0)
    bnez    t0, .Ler_cmd_cursor

    la      a0, ed_view
    call    ed_view_cursor_screen
    blez    a0, .Ler_hide_cur

    mv      a0, a2                              /* col */
    /* a1 already = row */
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    li      a0, 1
    li      a1, ED_CURSOR_BLINK_FRAMES
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall
    j       .Ler_ret

.Ler_cmd_cursor:
    mv      a0, s0                              /* col */
    li      a1, ED_CMD_ROW                      /* row 59 */
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    li      a0, 1
    li      a1, ED_CURSOR_BLINK_FRAMES
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall
    j       .Ler_ret

.Ler_hide_cur:
    li      a0, 0
    li      a1, ED_CURSOR_BLINK_FRAMES
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

.Ler_ret:
    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_render, . - ed_render


/* ============================================================================
 * ed_save_file() -> a0=ERR_OK or <0 err
 * ============================================================================ */
.section .text.ed_save_file, "ax", @progbits
.type   ed_save_file, @function
ed_save_file:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    la      a0, ed_parent_dir_ctx
    la      a1, ed_tmp_file_ctx
    la      a2, ed_target_name
    call    oafs_dir_open
    bgez    a0, .Lesf_stream
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lesf_ret

    la      a0, ed_parent_dir_ctx
    la      a1, ed_tmp_file_ctx
    la      a2, ed_target_name
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    call    oafs_dir_create
    bltz    a0, .Lesf_ret

.Lesf_stream:
    la      a0, ed_tbuf
    call    tbuf_len
    mv      s0, a0                              /* s0 = doc_len */
    li      s1, 0                               /* s1 = pos */

.Lesf_loop:
    bgeu    s1, s0, .Lesf_trunc
    la      a0, ed_tbuf
    mv      a1, s1
    call    tbuf_peek_chunk
    bltz    a0, .Lesf_ret
    beqz    a0, .Lesf_trunc
    mv      s2, a0                              /* s2 = chunk_len */

    la      a0, ed_tmp_file_ctx
    /* a1 already = chunk_ptr */
    mv      a2, s2
    call    oafs_file_write
    bltz    a0, .Lesf_ret

    add     s1, s1, s2
    j       .Lesf_loop

.Lesf_trunc:
    la      a0, ed_tmp_file_ctx
    call    oafs_file_truncate

.Lesf_ret:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_save_file, . - ed_save_file


/* ============================================================================
 * ed_revert_file() -> (void)
 * ============================================================================
 * Reloads `<file>` from disk (allowed in `--readonly` mode as a refresh), or
 * clears the buffer if `<file>` does not exist on disk yet. Resets `dirty=0`,
 * undo history, and cursor/viewport to (0, 0, 0). Validates file existence and
 * size before clearing the current buffer so failed reverts preserve edits.
 * ============================================================================ */
.section .text.ed_revert_file, "ax", @progbits
.type   ed_revert_file, @function
ed_revert_file:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      a0, ed_parent_dir_ctx
    la      a1, ed_tmp_file_ctx
    la      a2, ed_target_name
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lrev_new_empty
    bltz    a0, .Lrev_fail
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lrev_fail

    /* Check file size before destroying current buffer */
    la      a0, ed_tmp_file_ctx
    call    oafs_file_stat
    bltz    a0, .Lrev_fail
    li      t0, ED_TEXT_CAP
    bgtu    a1, t0, .Lrev_too_large

    /* Reset tbuf and stream file from disk */
    la      a0, ed_tbuf
    la      a1, ed_text_mem
    li      a2, ED_TEXT_CAP
    la      a3, ed_hist_mem
    li      a4, ED_HIST_CAP
    call    tbuf_init
    bltz    a0, .Lrev_fail

.Lrev_loop:
    la      a0, ed_tmp_file_ctx
    la      a1, ed_io_buf
    li      a2, ED_IO_BUF_SIZE
    call    oafs_file_read
    bltz    a0, .Lrev_fail_reset
    beqz    a0, .Lrev_loaded

    mv      a2, a0
    la      a0, ed_tbuf
    la      a1, ed_io_buf
    call    tbuf_load_append
    bltz    a0, .Lrev_fail_reset
    j       .Lrev_loop

.Lrev_loaded:
    li      t0, 1
    la      t1, ed_file_exists
    sw      t0, 0(t1)
    j       .Lrev_finish

.Lrev_new_empty:
    la      a0, ed_tbuf
    la      a1, ed_text_mem
    li      a2, ED_TEXT_CAP
    la      a3, ed_hist_mem
    li      a4, ED_HIST_CAP
    call    tbuf_init
    la      t0, ed_file_exists
    sw      zero, 0(t0)

.Lrev_finish:
    la      t0, ed_dirty
    sw      zero, 0(t0)
    la      a0, ed_view
    la      a1, ed_tbuf
    li      a2, ED_VIEW_DEFAULT_ROWS
    li      a3, ED_VIEW_DEFAULT_COLS
    call    ed_view_init
    la      t0, str_msg_reverted
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lrev_ret

.Lrev_too_large:
    la      t0, str_msg_rev_large
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    j       .Lrev_ret

.Lrev_fail_reset:
    /* Mid-stream I/O error after tbuf was cleared: re-sync view safely */
    la      a0, ed_view
    la      a1, ed_tbuf
    li      a2, ED_VIEW_DEFAULT_ROWS
    li      a3, ED_VIEW_DEFAULT_COLS
    call    ed_view_init
.Lrev_fail:
    la      t0, str_msg_rev_fail
    la      t1, ed_status_msg
    sw      t0, 0(t1)

.Lrev_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_revert_file, . - ed_revert_file


/* ============================================================================
 * ed_state_load_table() -> a0 = 0 (valid table in ed_state_tbl), -1 otherwise
 * ============================================================================ */
.section .text.ed_state_load_table, "ax", @progbits
.type   ed_state_load_table, @function
ed_state_load_table:
    addi    sp, sp, -48                         /* 0..15: tmp_dir_ctx, 16..47: regs */
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)

    la      a0, ed_disk_ctx
    mv      a1, sp
    call    oafs_file_open_root
    bltz    a0, .Lesl_fail

    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_dir_tmp
    call    oafs_dir_open
    bltz    a0, .Lesl_fail
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lesl_fail

    la      t0, ed_tmp_file_ctx
    lw      t1,  0(t0); sw t1,  0(sp)
    lw      t1,  4(t0); sw t1,  4(sp)
    lw      t1,  8(t0); sw t1,  8(sp)
    lw      t1, 12(t0); sw t1, 12(sp)

    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_file_state
    call    oafs_dir_open
    bltz    a0, .Lesl_fail
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lesl_fail

    la      a0, ed_tmp_file_ctx
    call    oafs_file_stat
    bltz    a0, .Lesl_fail
    li      t0, ED_STATE_HDR_SIZE
    bltu    a1, t0, .Lesl_fail
    li      t0, ED_STATE_TABLE_SIZE
    bgtu    a1, t0, .Lesl_fail

    mv      s0, a1                              /* s0 = expected_size */
    li      s1, 0                               /* s1 = bytes_read */
.Lesl_read_loop:
    bgeu    s1, s0, .Lesl_validate
    la      a0, ed_tmp_file_ctx
    la      a1, ed_state_tbl
    add     a1, a1, s1
    sub     a2, s0, s1
    call    oafs_file_read
    bltz    a0, .Lesl_fail
    beqz    a0, .Lesl_validate
    add     s1, s1, a0
    j       .Lesl_read_loop

.Lesl_validate:
    la      a0, ed_state_tbl
    mv      a1, s1
    call    ed_state_validate
    bltz    a0, .Lesl_fail
    li      a0, 0
    j       .Lesl_ret

.Lesl_fail:
    li      a0, -1
.Lesl_ret:
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size ed_state_load_table, . - ed_state_load_table


/* ============================================================================
 * ed_state_save_cur() -> (void)
 * ============================================================================
 * Updates `/tmp/ed_state` with the current file's `{cur_pos, top_pos, view_col}`.
 * Skips brand-new files that were never saved to disk (`ed_file_exists == 0`).
 * Best-effort: I/O errors are silently ignored so exiting is never blocked.
 * ============================================================================ */
.section .text.ed_state_save_cur, "ax", @progbits
.type   ed_state_save_cur, @function
ed_state_save_cur:
    la      t0, ed_file_exists
    lw      t0, 0(t0)
    bnez    t0, 1f
    ret
1:
    addi    sp, sp, -48                         /* 0..15: tmp_dir_ctx, 16..47: regs */
    sw      ra, 44(sp)
    sw      s0, 40(sp)

    /* Load existing cache if valid, else start fresh */
    call    ed_state_load_table
    bgez    a0, .Lessc_put
    la      a0, ed_state_tbl
    call    ed_state_init

.Lessc_put:
    la      t0, ed_view
    lw      a2, ED_VIEW_OFF_CUR_POS(t0)
    lw      a3, ED_VIEW_OFF_TOP_POS(t0)
    lw      a4, ED_VIEW_OFF_VIEW_COL(t0)
    la      a0, ed_state_tbl
    la      a1, ed_abs_path_buf
    call    ed_state_put
    bltz    a0, .Lessc_ret

    la      a0, ed_state_tbl
    call    ed_state_serialized_size
    mv      s0, a0                              /* s0 = write_len */

    /* Open or create /tmp */
    la      a0, ed_disk_ctx
    mv      a1, sp
    call    oafs_file_open_root
    bltz    a0, .Lessc_ret

    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_dir_tmp
    call    oafs_dir_open
    bgez    a0, .Lessc_chk_tmp
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lessc_ret
    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_dir_tmp
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lessc_ret
    j       .Lessc_tmp_ok

.Lessc_chk_tmp:
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lessc_ret

.Lessc_tmp_ok:
    la      t0, ed_tmp_file_ctx
    lw      t1,  0(t0); sw t1,  0(sp)
    lw      t1,  4(t0); sw t1,  4(sp)
    lw      t1,  8(t0); sw t1,  8(sp)
    lw      t1, 12(t0); sw t1, 12(sp)

    /* Open+truncate or create /tmp/ed_state */
    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_file_state
    call    oafs_dir_open
    bltz    a0, .Lessc_create
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lessc_ret
    la      a0, ed_tmp_file_ctx
    call    oafs_file_truncate
    bltz    a0, .Lessc_ret
    j       .Lessc_write

.Lessc_create:
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lessc_ret
    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_file_state
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    call    oafs_dir_create
    bltz    a0, .Lessc_ret

.Lessc_write:
    la      a0, ed_tmp_file_ctx
    la      a1, ed_state_tbl
    mv      a2, s0
    call    oafs_file_write

.Lessc_ret:
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size ed_state_save_cur, . - ed_state_save_cur


/* ============================================================================
 * ed_switch_file(a0 = arg_ptr) -> a0 = 0 (enqueued & state saved; ready to exit)
 *                                   or -1 (error; ed_status_msg set)
 * ============================================================================
 * Resolves `arg_ptr` (trimmed of trailing whitespace) relative to the current
 * file's parent directory, formats `ed [--readonly] "<abs_path>"\n`, appends
 * it to `/sys/cmdqueue`, and saves current view state to `/tmp/ed_state`.
 * ============================================================================ */
.section .text.ed_switch_file, "ax", @progbits
.type   ed_switch_file, @function
ed_switch_file:
    addi    sp, sp, -48                         /* 0..15: sys_dir_ctx, 16..47: regs */
    sw      ra, 44(sp)
    sw      s0, 40(sp)

    /* 1. Copy arg_ptr to ed_io_buf and strip trailing spaces/tabs */
    la      t0, ed_io_buf
    mv      t1, t0
1:
    lbu     t2, 0(a0)
    sb      t2, 0(t1)
    beqz    t2, 2f
    addi    a0, a0, 1
    addi    t1, t1, 1
    j       1b
2:
    beq     t1, t0, .Lesw_bad_path
    addi    t1, t1, -1
    lbu     t2, 0(t1)
    li      t3, ' '
    beq     t2, t3, 3f
    li      t3, '\t'
    bne     t2, t3, 4f
3:
    sb      zero, 0(t1)
    j       2b
4:
    /* 2. Extract parent directory of ed_abs_path_buf into ed_cwd_buf */
    la      t0, ed_abs_path_buf
    mv      t1, t0                              /* last_slash */
    mv      t2, t0
5:
    lbu     t3, 0(t2)
    beqz    t3, 6f
    li      t4, '/'
    bne     t3, t4, 55f
    mv      t1, t2
55:
    addi    t2, t2, 1
    j       5b
6:
    la      t5, ed_cwd_buf
    bne     t1, t0, 7f
    /* File is directly under "/" -> parent is "/" */
    li      t3, '/'
    sb      t3, 0(t5)
    sb      zero, 1(t5)
    j       8f
7:
    bgeu    t0, t1, 75f
    lbu     t3, 0(t0)
    sb      t3, 0(t5)
    addi    t0, t0, 1
    addi    t5, t5, 1
    j       7b
75:
    sb      zero, 0(t5)
8:
    /* 3. Resolve target path relative to parent dir (in-place into ed_cwd_buf) */
    la      a0, ed_cwd_buf
    la      a1, ed_io_buf
    la      a2, ed_cwd_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lesw_bad_path

    /* 4. Format `ed [--readonly] "<abs_path>"\n` into ed_io_buf */
    la      a0, ed_io_buf
    li      a1, ED_IO_BUF_SIZE
    la      a2, ed_cwd_buf
    la      t0, ed_readonly
    lw      a3, 0(t0)
    call    ed_format_switch_cmd
    bltz    a0, .Lesw_too_long
    mv      s0, a0                              /* s0 = cmd_len */

    /* 5. Append to /sys/cmdqueue (creating /sys and /sys/cmdqueue if missing) */
    la      a0, ed_disk_ctx
    mv      a1, sp
    call    oafs_file_open_root
    bltz    a0, .Lesw_q_err

    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_dir_sys
    call    oafs_dir_open
    bgez    a0, .Lesw_chk_sys
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lesw_q_err
    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_dir_sys
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lesw_q_err
    j       .Lesw_sys_ok

.Lesw_chk_sys:
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lesw_q_err

.Lesw_sys_ok:
    la      t0, ed_tmp_file_ctx
    lw      t1,  0(t0); sw t1,  0(sp)
    lw      t1,  4(t0); sw t1,  4(sp)
    lw      t1,  8(t0); sw t1,  8(sp)
    lw      t1, 12(t0); sw t1, 12(sp)

    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_file_cmdq
    call    oafs_dir_open
    bgez    a0, .Lesw_cq_seek
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lesw_q_err
    mv      a0, sp
    la      a1, ed_tmp_file_ctx
    la      a2, str_file_cmdq
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    call    oafs_dir_create
    bltz    a0, .Lesw_q_err
    j       .Lesw_cq_write

.Lesw_cq_seek:
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lesw_q_err
    la      a0, ed_tmp_file_ctx
    li      a1, 0
    li      a2, OAFS_SEEK_END
    call    oafs_file_seek
    bltz    a0, .Lesw_q_err

.Lesw_cq_write:
    la      a0, ed_tmp_file_ctx
    la      a1, ed_io_buf
    mv      a2, s0
    call    oafs_file_write
    bltz    a0, .Lesw_q_err

    /* 6. Save current view state and signal caller to exit 0 */
    call    ed_state_save_cur
    li      a0, 0
    j       .Lesw_ret

.Lesw_bad_path:
    la      t0, str_msg_bad_path
    j       .Lesw_set_err
.Lesw_too_long:
    la      t0, str_msg_cmd_long
    j       .Lesw_set_err
.Lesw_q_err:
    la      t0, str_msg_queue_err
.Lesw_set_err:
    la      t1, ed_status_msg
    sw      t0, 0(t1)
    li      a0, -1

.Lesw_ret:
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size ed_switch_file, . - ed_switch_file


/* ============================================================================
 * Read-Only Strings
 * ============================================================================ */
.section .rodata

str_err_usage:      .asciz "usage: ed [--readonly] [--gotoline <line>] <file>\n"
str_err_no_disk:    .asciz "ed: no disk mounted\n"
str_err_bad_path:   .asciz "ed: invalid path\n"
str_err_open_vol:   .asciz "ed: failed to open volume\n"
str_err_parent:     .asciz "ed: parent directory not found\n"
str_err_is_dir:     .asciz "ed: target is a directory\n"
str_err_not_found:  .asciz "ed: file not found\n"
str_err_too_large:  .asciz "ed: file exceeds 256 KB buffer\n"
str_err_io:         .asciz "ed: disk I/O error\n"

str_msg_saved:      .asciz "Saved"
str_msg_save_fail:  .asciz "Save failed"
str_msg_dirty:      .asciz "File has unsaved changes (" ED_CMD_STR_SAVE " to save, " ED_CMD_STR_REVERT " to revert)"
str_msg_reverted:   .asciz "Reverted"
str_msg_rev_fail:   .asciz "Revert failed"
str_msg_rev_large:  .asciz "File exceeds 256 KB buffer"
str_msg_bad_path:   .asciz "Invalid path"
str_msg_cmd_long:   .asciz "Path too long for command queue"
str_msg_queue_err:  .asciz "Failed to write /sys/cmdqueue"
str_msg_unknown:    .asciz "Unknown command"
str_msg_bad_arg:    .asciz "Invalid argument"
str_msg_buf_full:   .asciz "Buffer full"
str_msg_readonly:   .asciz "Can't modify READONLY file"
str_msg_copied:     .asciz "Copied"
str_msg_cut:        .asciz "Cut"
str_msg_pasted:     .asciz "Pasted"
str_msg_no_sel:     .asciz "Nothing selected"
str_msg_clip_fail:  .asciz "Clipboard I/O error"
str_msg_clip_empty: .asciz "Clipboard empty"
str_dir_tmp:        .asciz "tmp"
str_file_clip:      .asciz "clipboard"
str_file_state:     .asciz "ed_state"
str_dir_sys:        .asciz "sys"
str_file_cmdq:      .asciz "cmdqueue"
str_msg_not_found:  .asciz "Pattern not found"
str_msg_no_pat:     .asciz "No search pattern"
str_msg_no_next:    .asciz "No next match"
str_msg_no_prev:    .asciz "No previous match"


/* ============================================================================
 * BSS Storage
 * ============================================================================ */
.section .bss
.balign 4
ed_fname_ptr:       .space  4
ed_readonly:        .space  4
ed_gotoline:        .space  4
ed_cli_opts:        .space  ED_OPTS_SIZE
ed_dirty:           .space  4
ed_file_exists:     .space  4
ed_focus:           .space  4
ed_lctrl_state:     .space  ED_LCTRL_SIZE
ed_status_msg:      .space  4
.balign 4
ed_cmd:             .space  ED_CMD_SIZE
.balign 4
ed_hist:            .space  ED_HIST_SIZE
.balign 4
ed_disk_ctx:        .space  OAFS_DISK_SIZE
.balign 4
ed_parent_dir_ctx:  .space  OAFS_FILE_SIZE
.balign 4
ed_tmp_file_ctx:    .space  OAFS_FILE_SIZE
.balign 4
ed_tbuf:            .space  TBUF_SIZE
.balign 4
ed_view:            .space  ED_VIEW_SIZE
.balign 4
ed_cwd_buf:         .space  PATH_BUF_SIZE
.balign 4
ed_abs_path_buf:    .space  PATH_BUF_SIZE
.balign 4
ed_target_name:     .space  PATH_COMPONENT_BUF_SIZE
.balign 4
ed_io_buf:          .space  ED_IO_BUF_SIZE
.balign 4
ed_text_mem:        .space  ED_TEXT_CAP
.balign 4
ed_hist_mem:        .space  ED_HIST_CAP
.balign 4
ed_search_len:      .space  4
ed_search_ci:       .space  4
ed_search_pat:      .space  80
.balign 4
ed_find_msg_buf:    .space  ED_FIND_MSG_BUF_SIZE
.balign 4
ed_state_tbl:       .space  ED_STATE_TABLE_SIZE
