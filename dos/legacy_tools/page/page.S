/*
 * ============================================================================
 * Oasis32 DOS Utility — `page` (Interactive Text File Pager)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/page` (DOS executable).
 *
 * Usage:
 *   page [--wrap | --wordwrap] <file>
 *
 * Pre-flight validates CLI args, resolves <file> against CWD, and verifies
 * it is a regular file before disabling the DOS split-pane GUI.
 *
 * Fullscreen 80x60 UI:
 *   - Rows 0..58 : Scrollable viewport backed by a 32 KB sliding RAM window
 *                  over OasisFS (`page_layout.S` handles wrapping & glyphs).
 *   - Row  59    : Reverse-video status bar (`<filename>   N of M, Q%`).
 *
 * Controls:
 *   Up / Down         : Scroll 1 visual row
 *   Page Up / Down    : Scroll half screen (29 visual rows)
 *   Left / Right      : Scroll 1 col horizontally (Shift: 8 cols; default mode)
 *   Home / End        : Jump to top / bottom of file
 *   Esc               : Quit and restore DOS GUI
 *
 * Reference: docs/helpfiles/page.txt, docs/helpfiles/dos-abi.txt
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
#include "page_layout.h"

#define PAGE_WIN_SIZE           65536           /* 64 KB sliding RAM window */
#define PAGE_WIN_BACK_PAD       16384           /* 16 KB lookbehind -> 48 KB lookahead */
#define PAGE_WIN_MARGIN         8192            /* Reload threshold near edges */
#define PAGE_HALF_STEP          29              /* Half of 59-row viewport */
#define PAGE_HSCROLL_MAX        65535

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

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
     * 1. Parse CLI: page [--wrap | --wordwrap] <file>
     * ------------------------------------------------------------------------ */
    li      t0, 2
    beq     s0, t0, .Lcli_argc2
    li      t0, 3
    beq     s0, t0, .Lcli_argc3
    j       .Lerr_usage

.Lcli_argc2:
    lw      s2, 4(s1)                           /* argv[1] */
    lbu     t0, 0(s2)
    li      t1, '-'
    beq     t0, t1, .Lerr_usage                 /* reject lone/unknown flag */
    li      t0, PAGE_MODE_TRUNCATE
    la      t1, page_mode
    sw      t0, 0(t1)
    j       .Lcli_ok

.Lcli_argc3:
    lw      a0, 4(s1)                           /* argv[1] = flag */
    la      a1, str_flag_wrap
    call    str_eq
    bnez    a0, .Lcli_set_wrap

    lw      a0, 4(s1)
    la      a1, str_flag_wordwrap
    call    str_eq
    bnez    a0, .Lcli_set_wordwrap
    j       .Lerr_usage

.Lcli_set_wrap:
    li      t0, PAGE_MODE_WRAP
    j       .Lcli_store_mode
.Lcli_set_wordwrap:
    li      t0, PAGE_MODE_WORDWRAP
.Lcli_store_mode:
    la      t1, page_mode
    sw      t0, 0(t1)
    lw      s2, 8(s1)                           /* argv[2] = <file> */

.Lcli_ok:
    la      t0, page_fname_ptr
    sw      s2, 0(t0)

    /* ------------------------------------------------------------------------
     * 2. Pre-flight: resolve path, open user volume & verify regular file
     * ------------------------------------------------------------------------ */
    la      a0, page_cwd_buf
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Lerr_status

    la      a0, page_cwd_buf
    mv      a1, s2
    la      a2, page_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lerr_status

    la      a0, page_disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lerr_status

    la      a0, page_disk_ctx
    la      a1, page_path_buf
    la      a2, page_file_ctx
    call    dos_util_open_path
    bltz    a0, .Lerr_status

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lerr_is_dir

    la      a0, page_file_ctx
    call    oafs_file_stat
    bltz    a0, .Lerr_status
    la      t0, page_file_size
    sw      a1, 0(t0)

    /* ------------------------------------------------------------------------
     * 3. Enter fullscreen 80x60 text mode & initialize attributes
     * ------------------------------------------------------------------------ */
    li      a0, 0
    li      a7, DOS_SET_GUI_ENABLED
    ecall

    li      a7, BIOS_TEXT_CLEAR
    ecall

    /* Hide hardware text cursor */
    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    /* Set row 59 (status bar) to reverse video; rows 0..58 stay normal (0) */
    li      t0, VIDEO_TEXT_ATTR_BASE + (PAGE_VIEW_ROWS * PAGE_COLS)
    li      t1, VIDEO_TEXT_ATTR_BASE + (VIDEO_TEXT_ROWS * PAGE_COLS)
    li      t2, TEXT_ATTR_REVERSE
.Lattr_status:
    bgeu    t0, t1, .Lattr_done
    sb      t2, 0(t0)
    addi    t0, t0, 1
    j       .Lattr_status
.Lattr_done:

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

    /* Initial render at offset 0 */
    call    page_redraw

    /* ------------------------------------------------------------------------
     * 4. Interactive keyboard loop
     * ------------------------------------------------------------------------ */
.Lkey_loop:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    bltz    a0, .Lkey_loop

    /* React to key-down and key-repeat events only (ignore key-up) */
    li      t0, KEY_EVENT_DOWN_BIT | KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    beqz    t0, .Lkey_loop

    andi    t1, a0, KEY_EVENT_CODE_MASK         /* t1 = keycode */
    srli    t2, a0, KEY_EVENT_MOD_SHIFT
    andi    t2, t2, 0xFF                        /* t2 = modifiers */

    li      t0, KEY_ESC
    beq     t1, t0, .Lquit

    li      t0, KEY_DOWN
    beq     t1, t0, .Lkey_down
    li      t0, KEY_UP
    beq     t1, t0, .Lkey_up
    li      t0, KEY_PAGEDOWN
    beq     t1, t0, .Lkey_pgdn
    li      t0, KEY_PAGEUP
    beq     t1, t0, .Lkey_pgup
    li      t0, KEY_HOME
    beq     t1, t0, .Lkey_home
    li      t0, KEY_END
    beq     t1, t0, .Lkey_end
    li      t0, KEY_LEFT
    beq     t1, t0, .Lkey_left
    li      t0, KEY_RIGHT
    beq     t1, t0, .Lkey_right
    j       .Lkey_loop

.Lkey_down:
    li      a0, 1
    call    page_scroll_down
    beqz    a0, .Lkey_loop
    call    page_redraw
    j       .Lkey_loop

.Lkey_pgdn:
    li      a0, PAGE_HALF_STEP
    call    page_scroll_down
    beqz    a0, .Lkey_loop
    call    page_redraw
    j       .Lkey_loop

.Lkey_up:
    li      a0, 1
    call    page_scroll_up
    beqz    a0, .Lkey_loop
    call    page_redraw
    j       .Lkey_loop

.Lkey_pgup:
    li      a0, PAGE_HALF_STEP
    call    page_scroll_up
    beqz    a0, .Lkey_loop
    call    page_redraw
    j       .Lkey_loop

.Lkey_home:
    la      t0, page_top_off
    lw      t1, 0(t0)
    la      t2, page_hscroll
    lw      t3, 0(t2)
    or      t4, t1, t3
    beqz    t4, .Lkey_loop                      /* already at top-left */
    sw      zero, 0(t0)
    sw      zero, 0(t2)
    call    page_redraw
    j       .Lkey_loop

.Lkey_end:
    call    page_jump_end
    beqz    a0, .Lkey_loop
    call    page_redraw
    j       .Lkey_loop

.Lkey_left:
    la      t0, page_mode
    lw      t0, 0(t0)
    bnez    t0, .Lkey_loop                      /* truncate mode only */
    li      t3, 1
    andi    t0, t2, (KEY_MOD_LSHIFT | KEY_MOD_RSHIFT)
    beqz    t0, 1f
    li      t3, 8
1:
    la      t0, page_hscroll
    lw      t1, 0(t0)
    beqz    t1, .Lkey_loop
    bltu    t1, t3, 2f
    sub     t1, t1, t3
    j       3f
2:
    li      t1, 0
3:
    sw      t1, 0(t0)
    call    page_redraw
    j       .Lkey_loop

.Lkey_right:
    la      t0, page_mode
    lw      t0, 0(t0)
    bnez    t0, .Lkey_loop                      /* truncate mode only */
    li      t3, 1
    andi    t0, t2, (KEY_MOD_LSHIFT | KEY_MOD_RSHIFT)
    beqz    t0, 1f
    li      t3, 8
1:
    la      t0, page_hscroll
    lw      t1, 0(t0)
    add     t1, t1, t3
    li      t4, PAGE_HSCROLL_MAX
    bleu    t1, t4, 2f
    mv      t1, t4
2:
    sw      t1, 0(t0)
    call    page_redraw
    j       .Lkey_loop

.Lquit:
    li      a0, 1
    li      a7, DOS_SET_GUI_ENABLED
    ecall
    li      a0, 0
    j       .Lret

/* --- Pre-flight error exits (DOS GUI still active) --- */
.Lerr_usage:
    la      a0, str_usage
    j       .Lerr_print

.Lerr_is_dir:
    la      a0, str_err_is_dir
    j       .Lerr_print

.Lerr_status:
    call    dos_util_err_str

.Lerr_print:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1

.Lret:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start


/* ============================================================================
 * page_ensure_window(a0 = target_off)
 * ============================================================================
 * Ensures `page_win_buf` contains `target_off` with at least PAGE_WIN_MARGIN
 * bytes of lookahead (unless window reaches EOF) and lookbehind (unless
 * window starts at 0). Reloads from OAFS centered on `target_off` if needed.
 * ---------------------------------------------------------------------------- */
.section .text.page_ensure_window, "ax", @progbits
.type   page_ensure_window, @function
page_ensure_window:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    mv      s0, a0                              /* s0 = target_off */
    la      t0, page_file_size
    lw      s1, 0(t0)                           /* s1 = file_size */
    beqz    s1, .Lew_done                       /* 0-byte file: nothing to load */

    la      t0, page_win_len
    lw      t1, 0(t0)                           /* t1 = win_len */
    beqz    t1, .Lew_reload                     /* cold load */

    la      t0, page_win_base
    lw      t2, 0(t0)                           /* t2 = win_base */
    add     t3, t2, t1                          /* t3 = win_end */

    /* Target outside [win_base, win_end]? */
    bltu    s0, t2, .Lew_reload
    bgtu    s0, t3, .Lew_reload

    /* Too close to left edge while win_base > 0? */
    beqz    t2, .Lew_check_right
    sub     t4, s0, t2
    li      t5, PAGE_WIN_MARGIN
    bltu    t4, t5, .Lew_reload

.Lew_check_right:
    /* Too close to right edge while win_end < file_size? */
    bgeu    t3, s1, .Lew_done
    sub     t4, t3, s0
    li      t5, PAGE_WIN_MARGIN
    bltu    t4, t5, .Lew_reload
    j       .Lew_done

.Lew_reload:
    /* Position window with 16 KB lookbehind and 48 KB lookahead */
    li      t0, PAGE_WIN_BACK_PAD
    li      s2, 0
    bleu    s0, t0, 1f
    sub     s2, s0, t0
1:
    la      a0, page_file_ctx
    mv      a1, s2
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    bltz    a0, .Lew_done

    li      s0, 0                               /* s0 = bytes loaded */
.Lew_read_loop:
    li      t0, PAGE_WIN_SIZE
    bgeu    s0, t0, .Lew_commit
    sub     a2, t0, s0
    la      a0, page_file_ctx
    la      a1, page_win_buf
    add     a1, a1, s0
    call    oafs_file_read
    blez    a0, .Lew_commit
    add     s0, s0, a0
    j       .Lew_read_loop

.Lew_commit:
    la      t0, page_win_base
    sw      s2, 0(t0)
    la      t0, page_win_len
    sw      s0, 0(t0)

.Lew_done:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size page_ensure_window, . - page_ensure_window


/* ============================================================================
 * page_redraw()
 * ============================================================================
 * Renders all 59 viewport rows directly into VIDEO_TEXT_BUF_BASE and updates
 * row 59 (status bar) and `page_at_eof`. Tracks absolute file offset per row
 * and slides the RAM window mid-screen if 59 rows span > 48 KB.
 * ---------------------------------------------------------------------------- */
.section .text.page_redraw, "ax", @progbits
.type   page_redraw, @function
page_redraw:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)
    sw      s6, 16(sp)

    la      t0, page_top_off
    lw      s0, 0(t0)                           /* s0 = cur_abs */
    la      t0, page_file_size
    lw      s6, 0(t0)                           /* s6 = file_size */
    la      t0, page_mode
    lw      s2, 0(t0)                           /* s2 = mode */
    la      t0, page_hscroll
    lw      s3, 0(t0)                           /* s3 = hscroll */
    li      s4, 0                               /* s4 = row (0..58) */
    li      s5, VIDEO_TEXT_BUF_BASE             /* s5 = vram_row ptr */

.Lrd_row_loop:
    li      t0, PAGE_VIEW_ROWS
    bgeu    s4, t0, .Lrd_status

    bgeu    s0, s6, .Lrd_row_eof

    mv      a0, s0
    call    page_ensure_window

    la      t0, page_win_base
    lw      s1, 0(t0)                           /* s1 = win_base */
    la      a0, page_win_buf
    la      t0, page_win_len
    lw      a1, 0(t0)
    sub     a2, s0, s1                          /* local offset */
    mv      a3, s2
    mv      a4, s3
    mv      a5, s5
    call    page_render_row
    add     s0, s1, a0                          /* cur_abs = win_base + next_local */
    j       .Lrd_row_next

.Lrd_row_eof:
    /* Past EOF: space-fill remaining rows without touching win_buf */
    la      a0, page_win_buf
    li      a1, 0
    li      a2, 0
    mv      a3, s2
    li      a4, 0
    mv      a5, s5
    call    page_render_row

.Lrd_row_next:
    addi    s5, s5, PAGE_COLS
    addi    s4, s4, 1
    j       .Lrd_row_loop

.Lrd_status:
    /* Update at_eof = (cur_abs >= file_size) */
    li      t1, 0
    bltu    s0, s6, 1f
    li      t1, 1
1:
    la      t0, page_at_eof
    sw      t1, 0(t0)

    li      a0, VIDEO_TEXT_BUF_BASE + (PAGE_VIEW_ROWS * PAGE_COLS)
    la      t0, page_fname_ptr
    lw      a1, 0(t0)
    mv      a2, s0                              /* shown_bytes */
    mv      a3, s6                              /* total_bytes */
    call    page_format_status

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
.size page_redraw, . - page_redraw


/* ============================================================================
 * page_can_scroll_down(a0 = abs_top_off) -> a0 = 1 if 59 rows stay < file_size
 * ============================================================================ */
.section .text.page_can_scroll_down, "ax", @progbits
.type   page_can_scroll_down, @function
page_can_scroll_down:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)

    mv      s0, a0                              /* s0 = cur_abs */
    la      t0, page_file_size
    lw      s1, 0(t0)                           /* s1 = file_size */
    la      t0, page_mode
    lw      s2, 0(t0)                           /* s2 = mode */
    li      s4, 0                               /* s4 = row count */

.Lcsd_loop:
    li      t0, PAGE_VIEW_ROWS
    bgeu    s4, t0, .Lcsd_check
    bgeu    s0, s1, .Lcsd_no

    mv      a0, s0
    call    page_ensure_window

    la      t0, page_win_base
    lw      s3, 0(t0)                           /* s3 = win_base */
    la      a0, page_win_buf
    la      t0, page_win_len
    lw      a1, 0(t0)
    sub     a2, s0, s3                          /* local offset */
    mv      a3, s2
    li      a4, 0
    li      a5, 0                               /* break-only */
    call    page_render_row
    add     s0, s3, a0                          /* cur_abs = win_base + next_local */
    addi    s4, s4, 1
    j       .Lcsd_loop

.Lcsd_check:
    sltu    a0, s0, s1                          /* 1 iff end < file_size */
    j       .Lcsd_ret

.Lcsd_no:
    li      a0, 0

.Lcsd_ret:
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size page_can_scroll_down, . - page_can_scroll_down


/* ============================================================================
 * page_scroll_down(a0 = n_rows) -> a0 = 1 if top_off changed, 0 otherwise
 * ============================================================================ */
.section .text.page_scroll_down, "ax", @progbits
.type   page_scroll_down, @function
page_scroll_down:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    mv      s0, a0                              /* s0 = remaining steps */
    li      s1, 0                               /* s1 = moved flag */

    /* Fast-path: if last redraw already reached EOF, cannot scroll down */
    la      t0, page_at_eof
    lw      t0, 0(t0)
    bnez    t0, .Lsd_done

.Lsd_loop:
    beqz    s0, .Lsd_done
    la      t0, page_top_off
    lw      s2, 0(t0)                           /* s2 = cur top_off */

    mv      a0, s2
    call    page_can_scroll_down
    beqz    a0, .Lsd_done

    /* Re-ensure window for s2 (page_can_scroll_down may have slid it forward) */
    mv      a0, s2
    call    page_ensure_window

    /* Advance top_off by 1 visual row */
    la      t0, page_win_base
    lw      t1, 0(t0)
    la      a0, page_win_buf
    la      t0, page_win_len
    lw      a1, 0(t0)
    sub     a2, s2, t1                          /* local offset */
    la      t0, page_mode
    lw      a3, 0(t0)
    li      a4, 0
    li      a5, 0
    call    page_render_row

    la      t0, page_win_base
    lw      t1, 0(t0)
    add     t1, t1, a0                          /* new abs top_off */
    la      t0, page_top_off
    sw      t1, 0(t0)
    li      s1, 1
    addi    s0, s0, -1
    j       .Lsd_loop

.Lsd_done:
    mv      a0, s1
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size page_scroll_down, . - page_scroll_down


/* ============================================================================
 * page_scroll_up(a0 = n_rows) -> a0 = 1 if top_off changed, 0 otherwise
 * ============================================================================ */
.section .text.page_scroll_up, "ax", @progbits
.type   page_scroll_up, @function
page_scroll_up:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    mv      s0, a0                              /* s0 = remaining steps */
    li      s1, 0                               /* s1 = moved flag */

.Lsu_loop:
    beqz    s0, .Lsu_done
    la      t0, page_top_off
    lw      s2, 0(t0)
    beqz    s2, .Lsu_done

    mv      a0, s2
    call    page_ensure_window

    la      t0, page_win_base
    lw      t1, 0(t0)
    la      a0, page_win_buf
    la      t0, page_win_len
    lw      a1, 0(t0)
    sub     a2, s2, t1
    la      t0, page_mode
    lw      a3, 0(t0)
    call    page_prev_row

    la      t0, page_win_base
    lw      t1, 0(t0)
    add     t1, t1, a0
    la      t0, page_top_off
    sw      t1, 0(t0)
    li      s1, 1
    addi    s0, s0, -1
    j       .Lsu_loop

.Lsu_done:
    mv      a0, s1
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size page_scroll_up, . - page_scroll_up


/* ============================================================================
 * page_jump_end() -> a0 = 1 if top_off changed, 0 otherwise
 * ============================================================================
 * Steps backward up to 59 visual rows from `file_size` so the last row sits
 * on row 58 (or row 0 if the entire file fits in <= 59 rows).
 * ---------------------------------------------------------------------------- */
.section .text.page_jump_end, "ax", @progbits
.type   page_jump_end, @function
page_jump_end:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    la      t0, page_file_size
    lw      s0, 0(t0)                           /* s0 = cur abs offset (start at EOF) */
    li      s1, PAGE_VIEW_ROWS                  /* step back up to 59 rows */

.Lje_loop:
    beqz    s1, .Lje_commit
    beqz    s0, .Lje_commit

    mv      a0, s0
    call    page_ensure_window

    la      t0, page_win_base
    lw      t1, 0(t0)
    la      a0, page_win_buf
    la      t0, page_win_len
    lw      a1, 0(t0)
    sub     a2, s0, t1
    la      t0, page_mode
    lw      a3, 0(t0)
    call    page_prev_row

    la      t0, page_win_base
    lw      t1, 0(t0)
    add     s0, t1, a0
    addi    s1, s1, -1
    j       .Lje_loop

.Lje_commit:
    la      t0, page_top_off
    lw      s2, 0(t0)
    beq     s0, s2, .Lje_unchanged
    sw      s0, 0(t0)
    li      a0, 1
    j       .Lje_done

.Lje_unchanged:
    li      a0, 0

.Lje_done:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size page_jump_end, . - page_jump_end


/* ============================================================================
 * .rodata — CLI Flags & Messages
 * ============================================================================ */
.section .rodata
str_flag_wrap:          .asciz  "--wrap"
str_flag_wordwrap:      .asciz  "--wordwrap"
str_usage:              .asciz  "Usage: page [--wrap | --wordwrap] <file>\n"
str_err_is_dir:         .asciz  "Is a directory.\n"


/* ============================================================================
 * .bss — OAFS Contexts, Path Buffers, Pager State & 32 KB Sliding Window
 * ============================================================================ */
.section .bss
.balign 4
page_disk_ctx:          .space  OAFS_DISK_SIZE
page_file_ctx:          .space  OAFS_FILE_SIZE
page_cwd_buf:           .space  PATH_BUF_SIZE
page_path_buf:          .space  PATH_BUF_SIZE

.balign 4
page_file_size:         .space  4
page_win_base:          .space  4
page_win_len:           .space  4
page_top_off:           .space  4
page_hscroll:           .space  4
page_mode:              .space  4
page_fname_ptr:         .space  4
page_at_eof:            .space  4

.balign 4
page_win_buf:           .space  PAGE_WIN_SIZE
