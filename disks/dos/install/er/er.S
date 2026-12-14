/*
 * ============================================================================
 * Oasis32 DOS Utility — `er` (Interactive Error Browser)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/er` (DOS executable).
 *
 * Usage:
 *   er
 *
 * Reads `/tmp/error` (`DOS_ERROR_LOG_PATH`), displays it in a fullscreen
 * 80x60 browser (rows 0..58 viewport with no line wrapping and the current
 * line highlighted in reverse video; row 59 reverse-video title bar), and
 * lets the user navigate line-by-line:
 *   - Up / Down           : Move selection 1 line (scrolls vertically)
 *   - Page Up / Page Down : Move selection 29 lines
 *   - Home / End          : Jump to first / last line
 *   - Left / Right        : Scroll horizontally 1 col (Shift: 8 cols)
 *   - Enter               : If the selected line ends with `at <file>:<line>`,
 *                           enqueue `ed --gotoline <line> "<file>"` in
 *                           `/sys/cmdqueue` and exit to DOS
 *   - Esc                 : Cancel and return to DOS
 *
 * Pre-flight checks that `/tmp/error` exists, is a regular file, and is
 * non-empty before disabling the DOS split-pane GUI.
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"
#include "dos_abi.h"
#include "oafs.h"
#include "strings.h"
#include "er_parse.h"

#define ER_COLS                 VIDEO_TEXT_COLS     /* 80 */
#define ER_VIEW_ROWS            59                  /* rows 0..58 */
#define ER_STATUS_ROW           59                  /* row 59 */
#define ER_HALF_STEP            29
#define ER_FILE_BUF_CAP         32768               /* 32 KB max error log */
#define ER_MAX_LINES            1024                /* up to 1,024 indexed lines */
#define ER_CMD_BUF_CAP          132                 /* 127 + '\n' + NUL + pad */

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
     * 1. Validate CLI arguments (no arguments accepted)
     * ------------------------------------------------------------------------ */
    li      t0, 1
    bne     s0, t0, .Lerr_usage

    /* ------------------------------------------------------------------------
     * 2. Open user OasisFS volume and load `/tmp/error`
     * ------------------------------------------------------------------------ */
    la      a0, er_disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lerr_disk

    la      a0, er_disk_ctx
    la      a1, er_dir_ctx
    call    oafs_file_open_root
    bltz    a0, .Lerr_disk

    /* Descend into /tmp */
    la      a0, er_dir_ctx
    la      a1, er_file_ctx
    la      a2, str_dir_tmp
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lerr_no_file
    bltz    a0, .Lerr_disk
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lerr_no_file
    call    er_copy_file_to_dir

    /* Open /tmp/error */
    la      a0, er_dir_ctx
    la      a1, er_file_ctx
    la      a2, str_file_error
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lerr_no_file
    bltz    a0, .Lerr_disk
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lerr_no_file

    /* Check non-empty */
    la      a0, er_file_ctx
    call    oafs_file_stat
    bltz    a0, .Lerr_disk
    beqz    a1, .Lerr_empty

    /* Read up to ER_FILE_BUF_CAP bytes */
    li      s1, 0                               /* s1 = total bytes read */
    li      s2, ER_FILE_BUF_CAP
.Lread_loop:
    bgeu    s1, s2, .Lread_done
    la      a0, er_file_ctx
    la      a1, er_file_buf
    add     a1, a1, s1
    sub     a2, s2, s1
    call    oafs_file_read
    bltz    a0, .Lerr_disk
    beqz    a0, .Lread_done
    add     s1, s1, a0
    j       .Lread_loop

.Lread_done:
    beqz    s1, .Lerr_empty

    /* Index lines */
    la      a0, er_file_buf
    mv      a1, s1
    la      a2, er_lines
    li      a3, ER_MAX_LINES
    call    er_index_lines
    beqz    a0, .Lerr_empty
    la      t0, er_line_count
    sw      a0, 0(t0)

    /* Auto-select first line matching `at <file>:<line>` (fallback: line 0) */
    mv      s2, a0                              /* s2 = line_count */
    li      s1, 0                               /* s1 = idx */
    la      s3, er_lines
.Lfind_first:
    bgeu    s1, s2, .Lfirst_none
    lw      t0, ER_LINE_OFF_OFF(s3)
    lw      a1, ER_LINE_OFF_LEN(s3)
    la      a0, er_file_buf
    add     a0, a0, t0
    call    er_parse_loc
    bnez    a0, .Lfirst_found
    addi    s1, s1, 1
    addi    s3, s3, ER_LINE_SIZE
    j       .Lfind_first

.Lfirst_none:
    li      s1, 0
.Lfirst_found:
    la      t0, er_cur_line
    sw      s1, 0(t0)
    call    er_ensure_visible

    /* ------------------------------------------------------------------------
     * 3. Enter fullscreen 80x60 text mode
     * ------------------------------------------------------------------------ */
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

    /* Hide hardware text cursor */
    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    /* Set row 59 (title bar) to reverse video */
    li      t0, VIDEO_TEXT_ATTR_BASE + (ER_STATUS_ROW * ER_COLS)
    addi    t1, t0, ER_COLS
    li      t2, TEXT_ATTR_REVERSE
.Linit_title_attr:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    bltu    t0, t1, .Linit_title_attr

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

    call    er_render

    /* ------------------------------------------------------------------------
     * 4. Interactive keyboard loop
     * ------------------------------------------------------------------------ */
.Lkey_loop:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    bltz    a0, .Lkey_loop

    /* React to key-down and key-repeat events only */
    li      t0, KEY_EVENT_DOWN_BIT | KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    beqz    t0, .Lkey_loop

    andi    s1, a0, KEY_EVENT_CODE_MASK         /* s1 = keycode */
    srli    s2, a0, KEY_EVENT_MOD_SHIFT
    andi    s2, s2, 0xFF                        /* s2 = modifiers */

    /* Ignore pure modifier presses (0xE0..0xE7) */
    li      t0, KEY_LCTRL
    bgeu    s1, t0, .Lkey_loop

    /* Dismiss any transient status message on next non-modifier keypress */
    la      t0, er_status_msg
    lw      s3, 0(t0)                           /* s3 = had_msg */
    sw      zero, 0(t0)

    li      t0, KEY_ESC
    beq     s1, t0, .Lquit_ok

    li      t0, KEY_ENTER
    beq     s1, t0, .Lkey_enter
    li      t0, KEY_KP_ENTER
    beq     s1, t0, .Lkey_enter

    li      t0, KEY_UP
    beq     s1, t0, .Lkey_up
    li      t0, KEY_DOWN
    beq     s1, t0, .Lkey_down
    li      t0, KEY_PAGEUP
    beq     s1, t0, .Lkey_pgup
    li      t0, KEY_PAGEDOWN
    beq     s1, t0, .Lkey_pgdn
    li      t0, KEY_HOME
    beq     s1, t0, .Lkey_home
    li      t0, KEY_END
    beq     s1, t0, .Lkey_end
    li      t0, KEY_LEFT
    beq     s1, t0, .Lkey_left
    li      t0, KEY_RIGHT
    beq     s1, t0, .Lkey_right

    bnez    s3, .Lredraw
    j       .Lkey_loop

.Lkey_up:
    la      t0, er_cur_line
    lw      t1, 0(t0)
    beqz    t1, .Lmaybe_redraw
    addi    t1, t1, -1
    sw      t1, 0(t0)
    call    er_ensure_visible
    j       .Lredraw

.Lkey_down:
    la      t0, er_cur_line
    lw      t1, 0(t0)
    la      t2, er_line_count
    lw      t2, 0(t2)
    addi    t2, t2, -1
    bgeu    t1, t2, .Lmaybe_redraw
    addi    t1, t1, 1
    sw      t1, 0(t0)
    call    er_ensure_visible
    j       .Lredraw

.Lkey_pgup:
    la      t0, er_cur_line
    lw      t1, 0(t0)
    beqz    t1, .Lmaybe_redraw
    li      t2, ER_HALF_STEP
    bltu    t1, t2, 1f
    sub     t1, t1, t2
    j       2f
1:
    li      t1, 0
2:
    sw      t1, 0(t0)
    call    er_ensure_visible
    j       .Lredraw

.Lkey_pgdn:
    la      t0, er_cur_line
    lw      t1, 0(t0)
    la      t2, er_line_count
    lw      t2, 0(t2)
    addi    t2, t2, -1
    bgeu    t1, t2, .Lmaybe_redraw
    addi    t1, t1, ER_HALF_STEP
    bleu    t1, t2, 1f
    mv      t1, t2
1:
    sw      t1, 0(t0)
    call    er_ensure_visible
    j       .Lredraw

.Lkey_home:
    la      t0, er_cur_line
    lw      t1, 0(t0)
    beqz    t1, .Lmaybe_redraw
    sw      zero, 0(t0)
    call    er_ensure_visible
    j       .Lredraw

.Lkey_end:
    la      t0, er_cur_line
    lw      t1, 0(t0)
    la      t2, er_line_count
    lw      t2, 0(t2)
    addi    t2, t2, -1
    beq     t1, t2, .Lmaybe_redraw
    sw      t2, 0(t0)
    call    er_ensure_visible
    j       .Lredraw

.Lkey_left:
    la      t0, er_hscroll
    lw      t1, 0(t0)
    beqz    t1, .Lmaybe_redraw
    li      t2, 1
    andi    t3, s2, (KEY_MOD_LSHIFT | KEY_MOD_RSHIFT)
    beqz    t3, 1f
    li      t2, 8
1:
    bltu    t1, t2, 2f
    sub     t1, t1, t2
    j       3f
2:
    li      t1, 0
3:
    sw      t1, 0(t0)
    j       .Lredraw

.Lkey_right:
    li      t2, 1
    andi    t3, s2, (KEY_MOD_LSHIFT | KEY_MOD_RSHIFT)
    beqz    t3, 1f
    li      t2, 8
1:
    la      t0, er_hscroll
    lw      t1, 0(t0)
    add     t1, t1, t2
    sw      t1, 0(t0)
    j       .Lredraw

.Lkey_enter:
    /* Check if currently selected line has `at <file>:<line>` */
    la      t0, er_cur_line
    lw      t1, 0(t0)
    slli    t1, t1, 3                           /* * ER_LINE_SIZE (8) */
    la      t2, er_lines
    add     t2, t2, t1
    lw      t3, ER_LINE_OFF_OFF(t2)
    lw      a1, ER_LINE_OFF_LEN(t2)
    la      a0, er_file_buf
    add     a0, a0, t3
    call    er_parse_loc                        /* a0=line, a1=path, a2=len */
    beqz    a0, .Lmaybe_redraw                  /* no location on this line */

    /* Format `ed --gotoline <line> "<path>"\n` */
    mv      a4, a0                              /* line_num */
    mv      a3, a2                              /* path_len */
    mv      a2, a1                              /* path_ptr */
    la      a0, er_cmd_buf
    li      a1, ER_CMD_BUF_CAP
    call    er_format_ed_cmd
    bltz    a0, .Lenter_too_long

    /* Enqueue command into /sys/cmdqueue */
    call    er_enqueue_cmd
    bltz    a0, .Lenter_io_err
    j       .Lquit_ok

.Lenter_too_long:
    la      t0, str_msg_too_long
    la      t1, er_status_msg
    sw      t0, 0(t1)
    j       .Lredraw

.Lenter_io_err:
    la      t0, str_msg_queue_err
    la      t1, er_status_msg
    sw      t0, 0(t1)
    j       .Lredraw

.Lmaybe_redraw:
    beqz    s3, .Lkey_loop
.Lredraw:
    call    er_render
    j       .Lkey_loop

/* ----------------------------------------------------------------------------
 * Clean Exit from Fullscreen UI
 * ---------------------------------------------------------------------------- */
.Lquit_ok:
    li      a0, 1
    li      a7, DOS_SET_GUI_ENABLED
    ecall
    li      a0, 0
    j       .Lret

/* ----------------------------------------------------------------------------
 * Pre-flight Errors (still in DOS console)
 * ---------------------------------------------------------------------------- */
.Lerr_usage:
    la      a0, str_err_usage
    j       .Lprint_err
.Lerr_no_file:
    la      a0, str_err_no_file
    j       .Lprint_err
.Lerr_empty:
    la      a0, str_err_empty
    j       .Lprint_err
.Lerr_disk:
    la      a0, str_err_disk
.Lprint_err:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1

.Lret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start


/* ============================================================================
 * er_ensure_visible() — clamp `er_top_line` so `er_cur_line` is on screen
 * ============================================================================ */
.section .text.er_ensure_visible, "ax", @progbits
.type   er_ensure_visible, @function
er_ensure_visible:
    la      t0, er_cur_line
    lw      t1, 0(t0)                           /* cur */
    la      t2, er_top_line
    lw      t3, 0(t2)                           /* top */

    bltu    t1, t3, .Lev_above
    addi    t4, t3, ER_VIEW_ROWS                /* top + 59 */
    bltu    t1, t4, .Lev_done
    addi    t3, t1, -(ER_VIEW_ROWS - 1)         /* top = cur - 58 */
    sw      t3, 0(t2)
    ret

.Lev_above:
    sw      t1, 0(t2)
.Lev_done:
    ret
.size er_ensure_visible, . - er_ensure_visible


/* ============================================================================
 * er_render() — redraw rows 0..58 (with reverse highlight on cur) & row 59
 * ============================================================================ */
.section .text.er_render, "ax", @progbits
.type   er_render, @function
er_render:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)

    la      t0, er_top_line
    lw      s0, 0(t0)                           /* s0 = line_idx */
    la      t0, er_cur_line
    lw      s1, 0(t0)                           /* s1 = cur_line */
    la      t0, er_line_count
    lw      s2, 0(t0)                           /* s2 = line_count */
    la      t0, er_hscroll
    lw      s3, 0(t0)                           /* s3 = hscroll */

    li      s4, VIDEO_TEXT_BUF_BASE            /* s4 = char row ptr */
    li      s5, VIDEO_TEXT_ATTR_BASE            /* s5 = attr row ptr */
    li      t6, 0                               /* t6 = screen row 0..58 */

.Lren_row:
    li      t0, ER_VIEW_ROWS
    bgeu    t6, t0, .Lren_title

    /* Fill 80 attr bytes: reverse video iff line_idx == cur_line */
    li      t1, 0
    bne     s0, s1, 1f
    li      t1, TEXT_ATTR_REVERSE
1:
    mv      t2, s5
    addi    t3, s5, ER_COLS
.Lren_attr:
    sb      t1, 0(t2)
    addi    t2, t2, 1
    bltu    t2, t3, .Lren_attr

    /* Render line text into s4[0..79] */
    mv      t2, s4                              /* dst */
    addi    t3, s4, ER_COLS                     /* dst_end */
    bgeu    s0, s2, .Lren_pad

    /* Lookup er_lines[s0] */
    slli    t0, s0, 3
    la      t1, er_lines
    add     t1, t1, t0
    lw      t4, ER_LINE_OFF_OFF(t1)
    lw      t5, ER_LINE_OFF_LEN(t1)
    bgeu    s3, t5, .Lren_pad                   /* scrolled past end of line */

    la      t0, er_file_buf
    add     t0, t0, t4
    add     t0, t0, s3                          /* src = buf + off + hscroll */
    sub     t5, t5, s3                          /* rem = len - hscroll */

.Lren_chars:
    beqz    t5, .Lren_pad
    bgeu    t2, t3, .Lren_row_next
    lbu     t1, 0(t0)
    /* Map control bytes to printable CP437 glyphs (matching `page`) */
    li      a0, 0x20
    bltu    t1, a0, .Lren_ctrl
    li      a0, 0x7F
    beq     t1, a0, .Lren_qmark
    j       .Lren_put
.Lren_ctrl:
    li      a0, '\t'
    beq     t1, a0, .Lren_tab
    li      a0, '\r'
    beq     t1, a0, .Lren_cr
.Lren_qmark:
    li      t1, '?'
    j       .Lren_put
.Lren_tab:
    li      t1, 0x1A
    j       .Lren_put
.Lren_cr:
    li      t1, 0x19
.Lren_put:
    sb      t1, 0(t2)
    addi    t0, t0, 1
    addi    t2, t2, 1
    addi    t5, t5, -1
    j       .Lren_chars

.Lren_pad:
    li      t1, ' '
.Lren_pad_loop:
    bgeu    t2, t3, .Lren_row_next
    sb      t1, 0(t2)
    addi    t2, t2, 1
    j       .Lren_pad_loop

.Lren_row_next:
    addi    s0, s0, 1
    addi    s4, s4, ER_COLS
    addi    s5, s5, ER_COLS
    addi    t6, t6, 1
    j       .Lren_row

    /* Render row 59 title bar (or transient status message) */
.Lren_title:
    la      t0, er_status_msg
    lw      t0, 0(t0)
    bnez    t0, 1f
    la      t0, str_title_bar
1:
    li      t2, VIDEO_TEXT_BUF_BASE + (ER_STATUS_ROW * ER_COLS)
    addi    t3, t2, ER_COLS
.Lren_tcopy:
    bgeu    t2, t3, .Lren_done
    lbu     t1, 0(t0)
    beqz    t1, .Lren_tpad
    sb      t1, 0(t2)
    addi    t0, t0, 1
    addi    t2, t2, 1
    j       .Lren_tcopy
.Lren_tpad:
    li      t1, ' '
.Lren_tpad_loop:
    bgeu    t2, t3, .Lren_done
    sb      t1, 0(t2)
    addi    t2, t2, 1
    j       .Lren_tpad_loop

.Lren_done:
    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size er_render, . - er_render


/* ============================================================================
 * er_enqueue_cmd(a0 = cmd_len) -> a0 = 0 on ok, < 0 on error
 *   Appends `er_cmd_buf[0..cmd_len)` to `/sys/cmdqueue` (creating `/sys` and
 *   `/sys/cmdqueue` if missing).
 * ============================================================================ */
.section .text.er_enqueue_cmd, "ax", @progbits
.type   er_enqueue_cmd, @function
er_enqueue_cmd:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0                              /* s0 = cmd_len */

    la      a0, er_disk_ctx
    la      a1, er_dir_ctx
    call    oafs_file_open_root
    bltz    a0, .Leq_err

    /* Open or create /sys */
    la      a0, er_dir_ctx
    la      a1, er_file_ctx
    la      a2, str_dir_sys
    call    oafs_dir_open
    bgez    a0, .Leq_sys_chk
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Leq_err
    la      a0, er_dir_ctx
    la      a1, er_file_ctx
    la      a2, str_dir_sys
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Leq_err
    j       .Leq_sys_ok

.Leq_sys_chk:
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Leq_err

.Leq_sys_ok:
    call    er_copy_file_to_dir

    /* Open+seek-end or create /sys/cmdqueue */
    la      a0, er_dir_ctx
    la      a1, er_file_ctx
    la      a2, str_cmdqueue
    call    oafs_dir_open
    bgez    a0, .Leq_cq_open
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Leq_err
    la      a0, er_dir_ctx
    la      a1, er_file_ctx
    la      a2, str_cmdqueue
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    call    oafs_dir_create
    bltz    a0, .Leq_err
    j       .Leq_write

.Leq_cq_open:
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Leq_err
    la      a0, er_file_ctx
    li      a1, 0
    li      a2, OAFS_SEEK_END
    call    oafs_file_seek
    bltz    a0, .Leq_err

.Leq_write:
    la      a0, er_file_ctx
    la      a1, er_cmd_buf
    mv      a2, s0
    call    oafs_file_write
    bltz    a0, .Leq_err
    li      a0, 0
    j       .Leq_ret

.Leq_err:
    li      a0, -1
.Leq_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size er_enqueue_cmd, . - er_enqueue_cmd


/* ============================================================================
 * er_copy_file_to_dir() — copies 16-byte `er_file_ctx` into `er_dir_ctx`
 * ============================================================================ */
.section .text.er_copy_file_to_dir, "ax", @progbits
.type   er_copy_file_to_dir, @function
er_copy_file_to_dir:
    la      t0, er_file_ctx
    la      t1, er_dir_ctx
    lw      t2,  0(t0); sw t2,  0(t1)
    lw      t2,  4(t0); sw t2,  4(t1)
    lw      t2,  8(t0); sw t2,  8(t1)
    lw      t2, 12(t0); sw t2, 12(t1)
    ret
.size er_copy_file_to_dir, . - er_copy_file_to_dir


/* ============================================================================
 * Read-Only Strings
 * ============================================================================ */
.section .rodata
str_dir_tmp:        .asciz "tmp"
str_file_error:     .asciz "error"
str_dir_sys:        .asciz "sys"
str_cmdqueue:       .asciz "cmdqueue"
str_title_bar:      .asciz " Error browser (enter to edit, ESC to cancel)"
str_msg_too_long:   .asciz " Path too long for command queue (127-char limit)"
str_msg_queue_err:  .asciz " Failed to write /sys/cmdqueue"
str_err_usage:      .asciz "usage: er\n"
str_err_no_file:    .asciz "er: /tmp/error not found\n"
str_err_empty:      .asciz "er: /tmp/error is empty\n"
str_err_disk:       .asciz "er: disk I/O error\n"


/* ============================================================================
 * BSS Storage
 * ============================================================================ */
.section .bss
.balign 4
er_disk_ctx:        .space OAFS_DISK_SIZE
.balign 4
er_dir_ctx:         .space OAFS_FILE_SIZE
.balign 4
er_file_ctx:        .space OAFS_FILE_SIZE
.balign 4
er_line_count:      .space 4
er_cur_line:        .space 4
er_top_line:        .space 4
er_hscroll:         .space 4
er_status_msg:      .space 4
.balign 4
er_cmd_buf:         .space ER_CMD_BUF_CAP
.balign 4
er_lines:           .space (ER_MAX_LINES * ER_LINE_SIZE)
.balign 4
er_file_buf:        .space ER_FILE_BUF_CAP
