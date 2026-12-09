/*
 * ============================================================================
 * Oasis32 DOS Utility — `serialterm` (Fullscreen Scrollable Serial Terminal)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/serialterm` (DOS executable).
 *
 * Usage:
 *   serialterm
 *
 * Disables the DOS split-pane GUI and renders directly into public Video RAM
 * (`VIDEO_TEXT_BUF_BASE` and `VIDEO_TEXT_ATTR_BASE`):
 *   - Rows 0..58 (59 rows): 80-column scrollable viewport backed by a 512-row
 *     pre-wrapped ring buffer in `.bss` (`PageUp`/`PageDown` scroll 29 rows
 *     with scroll-pinning when viewing history).
 *   - Row 59: Reverse-video status bar showing the serial parameters on the
 *     left (`921600 8N1, no flow`), `[SCROLLED]` in the center when viewing
 *     history, and `serialterm (ESC to exit)` on the right.
 *   - Serial RX bytes are drained in batches before re-rendering so 921,600
 *     baud bursts never overrun the UART0 RX FIFO; stale RX bytes are left to
 *     print on entry.
 *   - Keyboard press/repeat events are translated to ASCII/CP437 (`Enter` ->
 *     `\n`, `Backspace` -> `\b`, `Tab` -> `\t`, printable keys via
 *     `BIOS_KEYBOARD_KEYCODE_TO_ASCII`) and sent via `BIOS_SERIAL_WRITE`
 *     without local echo. `Esc` restores the DOS GUI and exits 0.
 *
 * Reference: docs/helpfiles/serialterm.txt, docs/helpfiles/bios-serial.txt
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"
#include "dos_abi.h"

#define ST_COLS                 VIDEO_TEXT_COLS         /* 80 */
#define ST_VIEW_ROWS            (VIDEO_TEXT_ROWS - 1)   /* 59 (rows 0..58) */
#define ST_STATUS_ROW           (VIDEO_TEXT_ROWS - 1)   /* row 59 */
#define ST_PAGE_STEP            29                      /* half-screen PageUp/Down */

#define ST_SCROLLBACK_ROWS      512                     /* power of 2 */
#define ST_SCROLLBACK_MASK      (ST_SCROLLBACK_ROWS - 1)
#define ST_SCROLLBACK_SIZE      (ST_SCROLLBACK_ROWS * ST_COLS)

#define CURSOR_BLINK_FRAMES     30

#define _STR_EXP(x)             #x
#define _STR(x)                 _STR_EXP(x)

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* Reject extra arguments before leaving the DOS GUI (require argc == 1) */
    li      t0, 1
    beq     a0, t0, .Lst_init
    la      a0, str_usage
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lst_ret

.Lst_init:
    /* Disable DOS split-pane GUI and clear video text/attr memory */
    li      a0, 0
    li      a7, DOS_SET_GUI_ENABLED
    ecall

    li      a7, BIOS_TEXT_CLEAR
    ecall

    /* Initialize scrollback ring buffer & draw initial screen + status bar */
    call    st_sb_init
    call    st_render_status_bar
    call    st_render_viewport

    /* Flush stale keyboard events (leave serial RX untouched so queued bytes print) */
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

.Lst_loop:
    /* 1. Drain all pending serial RX bytes into scrollback before rendering */
    li      t5, 0                               /* dirty = 0 */
.Lst_rx_drain:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bltz    a0, .Lst_rx_done
    addi    sp, sp, -16
    sw      t5, 0(sp)
    call    st_sb_putc_raw
    lw      t5, 0(sp)
    addi    sp, sp, 16
    li      t5, 1                               /* dirty = 1 */
    j       .Lst_rx_drain

.Lst_rx_done:
    beqz    t5, .Lst_poll_kbd
    call    st_render_viewport

    /* 2. Poll keyboard for press/repeat events */
.Lst_poll_kbd:
    li      a7, BIOS_KEYBOARD_TRY_READ
    ecall
    bltz    a0, .Lst_loop

    /* Ignore key-release events (require KEY_EVENT_DOWN_BIT) */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t1, a0, t0
    beqz    t1, .Lst_loop

    /* Extract keycode (a0[7:0]) and modifiers (a0[15:8]) */
    andi    t0, a0, KEY_EVENT_CODE_MASK
    srli    t1, a0, KEY_EVENT_MOD_SHIFT
    andi    t1, t1, 0xFF

    /* Esc quits back to DOS */
    li      t2, KEY_ESC
    beq     t0, t2, .Lst_exit

    /* PageUp / PageDown scroll history */
    li      t2, KEY_PAGEUP
    beq     t0, t2, .Lst_page_up
    li      t2, KEY_PAGEDOWN
    beq     t0, t2, .Lst_page_down

    /* Control keys: Enter -> '\n', Backspace -> '\b', Tab -> '\t' */
    li      t2, KEY_ENTER
    beq     t0, t2, .Lst_send_nl
    li      t2, KEY_KP_ENTER
    beq     t0, t2, .Lst_send_nl
    li      t2, KEY_BACKSPACE
    beq     t0, t2, .Lst_send_bs
    li      t2, KEY_TAB
    beq     t0, t2, .Lst_send_tab

    /* Printable keys via BIOS_KEYBOARD_KEYCODE_TO_ASCII(keycode, mods) */
    mv      a0, t0
    mv      a1, t1
    li      a7, BIOS_KEYBOARD_KEYCODE_TO_ASCII
    ecall
    beqz    a0, .Lst_loop
    j       .Lst_tx_byte

.Lst_page_up:
    li      a0, ST_PAGE_STEP
    call    st_scroll_up
    j       .Lst_loop

.Lst_page_down:
    li      a0, ST_PAGE_STEP
    call    st_scroll_down
    j       .Lst_loop

.Lst_send_nl:
    li      a0, '\n'
    j       .Lst_tx_byte

.Lst_send_bs:
    li      a0, '\b'
    j       .Lst_tx_byte

.Lst_send_tab:
    li      a0, '\t'

.Lst_tx_byte:
    li      a7, BIOS_SERIAL_WRITE
    ecall
    j       .Lst_loop

.Lst_exit:
    li      a0, 1
    li      a7, DOS_SET_GUI_ENABLED
    ecall
    li      a0, 0

.Lst_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size _start, . - _start

/* ============================================================================
 * Internal: st_sb_init()
 *   Zero-fills the 512x80 scrollback ring buffer and resets state to (0, 0).
 * ============================================================================ */
.section .text.st_sb_init, "ax", @progbits
.type   st_sb_init, @function
st_sb_init:
    la      t0, st_sb_buf
    li      t1, ST_SCROLLBACK_SIZE
    add     t1, t0, t1
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b

    li      t0, 1
    la      t1, st_sb_total
    sw      t0, 0(t1)
    la      t1, st_sb_col
    sw      zero, 0(t1)
    la      t1, st_sb_scroll
    sw      zero, 0(t1)
    la      t1, st_cursor_vis
    li      t0, -1                              /* force initial cursor sync */
    sw      t0, 0(t1)
    ret
.size st_sb_init, . - st_sb_init

/* ============================================================================
 * Internal: st_sb_clear_slot(a0 = slot 0..511)
 *   Zero-fills one 80-byte row in `st_sb_buf`. Leaf function.
 * ============================================================================ */
.section .text.st_sb_clear_slot, "ax", @progbits
.type   st_sb_clear_slot, @function
st_sb_clear_slot:
    li      t0, ST_COLS
    mul     t1, a0, t0
    la      t2, st_sb_buf
    add     t2, t2, t1
    addi    t3, t2, ST_COLS
1:
    sw      zero, 0(t2)
    addi    t2, t2, 4
    bltu    t2, t3, 1b
    ret
.size st_sb_clear_slot, . - st_sb_clear_slot

/* ============================================================================
 * Internal: st_sb_max_scroll() -> a0 = max(0, min(st_sb_total, 512) - 59)
 * ============================================================================ */
.section .text.st_sb_max_scroll, "ax", @progbits
.type   st_sb_max_scroll, @function
st_sb_max_scroll:
    la      t0, st_sb_total
    lw      t0, 0(t0)
    li      t1, ST_SCROLLBACK_ROWS
    bleu    t0, t1, 1f
    mv      t0, t1
1:
    li      t1, ST_VIEW_ROWS
    bleu    t0, t1, 2f
    sub     a0, t0, t1
    ret
2:
    li      a0, 0
    ret
.size st_sb_max_scroll, . - st_sb_max_scroll

/* ============================================================================
 * Internal: st_sb_newline()
 *   Advances to a new visual row, clears its ring slot, resets col = 0, and
 *   maintains scroll-pinning when viewing history (`st_sb_scroll > 0`).
 * ============================================================================ */
.section .text.st_sb_newline, "ax", @progbits
.type   st_sb_newline, @function
st_sb_newline:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, st_sb_total
    lw      t1, 0(t0)
    addi    t1, t1, 1
    sw      t1, 0(t0)

    addi    a0, t1, -1
    andi    a0, a0, ST_SCROLLBACK_MASK
    call    st_sb_clear_slot

    la      t0, st_sb_col
    sw      zero, 0(t0)

    /* Scroll-pinning: if st_sb_scroll > 0, increment & clamp to max_scroll */
    la      t0, st_sb_scroll
    lw      t1, 0(t0)
    beqz    t1, 1f
    addi    t1, t1, 1
    sw      t1, 0(t0)
    call    st_sb_max_scroll
    la      t0, st_sb_scroll
    lw      t1, 0(t0)
    bleu    t1, a0, 1f
    sw      a0, 0(t0)
1:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size st_sb_newline, . - st_sb_newline

/* ============================================================================
 * Internal: st_sb_putc_raw(a0 = byte)
 *   Appends one received byte into the scrollback buffer without rendering.
 *   Handles `\n`, `\r`, `\b` (non-destructive), `\t` (8-col tab stop), and
 *   raw CP437 glyphs with pending-wrap at col 80.
 * ============================================================================ */
.section .text.st_sb_putc_raw, "ax", @progbits
.type   st_sb_putc_raw, @function
st_sb_putc_raw:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    andi    s0, a0, 0xFF

    li      t0, '\n'
    beq     s0, t0, .Lp_nl
    li      t0, '\r'
    beq     s0, t0, .Lp_cr
    li      t0, '\b'
    beq     s0, t0, .Lp_bs
    li      t0, '\t'
    beq     s0, t0, .Lp_tab

    /* Resolve pending wrap if col >= 80 */
    la      t0, st_sb_col
    lw      t1, 0(t0)
    li      t2, ST_COLS
    bltu    t1, t2, .Lp_store
    call    st_sb_newline

.Lp_store:
    la      t0, st_sb_total
    lw      t0, 0(t0)
    addi    t0, t0, -1
    andi    t0, t0, ST_SCROLLBACK_MASK
    li      t1, ST_COLS
    mul     t0, t0, t1
    la      t2, st_sb_col
    lw      t3, 0(t2)
    add     t0, t0, t3
    la      t4, st_sb_buf
    add     t4, t4, t0
    sb      s0, 0(t4)

    addi    t3, t3, 1
    sw      t3, 0(t2)
    j       .Lp_ret

.Lp_nl:
    call    st_sb_newline
    j       .Lp_ret

.Lp_cr:
    la      t0, st_sb_col
    sw      zero, 0(t0)
    j       .Lp_ret

.Lp_bs:
    la      t0, st_sb_col
    lw      t1, 0(t0)
    beqz    t1, .Lp_ret
    addi    t1, t1, -1
    sw      t1, 0(t0)
    j       .Lp_ret

.Lp_tab:
    /* Advance to next 8-column tab stop (clamped to ST_COLS) */
    la      t0, st_sb_col
    lw      t1, 0(t0)
    addi    t1, t1, 8
    andi    t1, t1, ~7
    li      t2, ST_COLS
    bleu    t1, t2, 1f
    mv      t1, t2
1:
    sw      t1, 0(t0)

.Lp_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size st_sb_putc_raw, . - st_sb_putc_raw

/* ============================================================================
 * Internal: st_scroll_up(a0 = lines) / st_scroll_down(a0 = lines)
 * ============================================================================ */
.section .text.st_scroll_up, "ax", @progbits
.type   st_scroll_up, @function
st_scroll_up:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    call    st_sb_max_scroll            /* a0 = max_scroll */
    la      t0, st_sb_scroll
    lw      t1, 0(t0)
    add     t2, t1, s0
    bleu    t2, a0, 1f
    mv      t2, a0
1:
    beq     t2, t1, 2f
    sw      t2, 0(t0)
    call    st_render_status_bar
    call    st_render_viewport
2:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size st_scroll_up, . - st_scroll_up

.section .text.st_scroll_down, "ax", @progbits
.type   st_scroll_down, @function
st_scroll_down:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, st_sb_scroll
    lw      t1, 0(t0)
    beqz    t1, 2f
    bgeu    a0, t1, 1f
    sub     t2, t1, a0
    j       3f
1:
    li      t2, 0
3:
    sw      t2, 0(t0)
    call    st_render_status_bar
    call    st_render_viewport
2:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size st_scroll_down, . - st_scroll_down

/* ============================================================================
 * Internal: st_render_viewport()
 *   Copies the 59 visible scrollback rows into `VIDEO_TEXT_BUF_BASE` (rows
 *   0..58) and updates hardware cursor visibility/position.
 * ============================================================================ */
.section .text.st_render_viewport, "ax", @progbits
.type   st_render_viewport, @function
st_render_viewport:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, st_sb_total
    lw      t0, 0(t0)                   /* t0 = total */
    li      t1, ST_SCROLLBACK_ROWS
    mv      t2, t0                      /* t2 = stored = min(total, 512) */
    bleu    t2, t1, 1f
    mv      t2, t1
1:
    li      t3, ST_VIEW_ROWS
    li      t4, VIDEO_TEXT_BUF_BASE
    la      t5, st_sb_buf

    bgtu    t2, t3, .Lrv_scrolled

    /* Case A: stored <= 59 — copy rows 0..stored-1, zero-fill remainder */
    li      t6, 0
.Lrv_small_loop:
    bgeu    t6, t2, .Lrv_small_zero
    li      a0, ST_COLS
    mul     a1, t6, a0
    add     a1, t5, a1
    addi    a2, a1, ST_COLS
.Lrv_copy_a:
    lw      a3, 0(a1)
    sw      a3, 0(t4)
    addi    a1, a1, 4
    addi    t4, t4, 4
    bltu    a1, a2, .Lrv_copy_a
    addi    t6, t6, 1
    j       .Lrv_small_loop

.Lrv_small_zero:
    li      a0, VIDEO_TEXT_BUF_BASE + (ST_VIEW_ROWS * ST_COLS)
.Lrv_zero_loop:
    bgeu    t4, a0, .Lrv_cursor
    sw      zero, 0(t4)
    addi    t4, t4, 4
    j       .Lrv_zero_loop

.Lrv_scrolled:
    /* Case B: stored > 59 — top_row = (total - 59) - scroll */
    la      a0, st_sb_scroll
    lw      a0, 0(a0)
    sub     t6, t0, t3
    sub     t6, t6, a0                  /* top_row */
    li      a4, 0                       /* r = 0..58 */
.Lrv_full_loop:
    bgeu    a4, t3, .Lrv_cursor
    add     a0, t6, a4
    andi    a0, a0, ST_SCROLLBACK_MASK
    li      a1, ST_COLS
    mul     a0, a0, a1
    add     a1, t5, a0
    addi    a2, a1, ST_COLS
.Lrv_copy_b:
    lw      a3, 0(a1)
    sw      a3, 0(t4)
    addi    a1, a1, 4
    addi    t4, t4, 4
    bltu    a1, a2, .Lrv_copy_b
    addi    a4, a4, 1
    j       .Lrv_full_loop

.Lrv_cursor:
    /* Show blinking cursor at bottom when scroll == 0; hide when scrolled up */
    la      t0, st_sb_scroll
    lw      t0, 0(t0)
    bnez    t0, .Lrv_hide_cursor

    /* Cursor visible */
    la      t0, st_cursor_vis
    lw      t1, 0(t0)
    li      t2, 1
    beq     t1, t2, .Lrv_pos_cursor
    sw      t2, 0(t0)
    li      a0, 1
    li      a1, CURSOR_BLINK_FRAMES
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

.Lrv_pos_cursor:
    la      t0, st_sb_col
    lw      a0, 0(t0)
    li      t1, ST_COLS - 1
    bleu    a0, t1, 1f
    mv      a0, t1
1:
    la      t0, st_sb_total
    lw      a1, 0(t0)
    addi    a1, a1, -1
    li      t1, ST_VIEW_ROWS - 1
    bleu    a1, t1, 2f
    mv      a1, t1
2:
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    j       .Lrv_done

.Lrv_hide_cursor:
    la      t0, st_cursor_vis
    lw      t1, 0(t0)
    beqz    t1, .Lrv_done
    sw      zero, 0(t0)
    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

.Lrv_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size st_render_viewport, . - st_render_viewport

/* ============================================================================
 * Internal: st_render_status_bar()
 *   Draws row 59 in reverse video:
 *     Left   (col 1)  : "921600 8N1, no flow control"
 *     Center (col 35) : "[SCROLLED]" (only when st_sb_scroll > 0)
 *     Right  (col 55) : "serialterm (ESC to exit)"
 * ============================================================================ */
.section .text.st_render_status_bar, "ax", @progbits
.type   st_render_status_bar, @function
st_render_status_bar:
    /* Fill row 59 TEXT_BUF with spaces (0x20) and TEXT_ATTR with REVERSE (0x01) */
    li      t0, VIDEO_TEXT_BUF_BASE + (ST_STATUS_ROW * ST_COLS)
    li      t1, VIDEO_TEXT_ATTR_BASE + (ST_STATUS_ROW * ST_COLS)
    addi    t2, t0, ST_COLS
    li      t3, 0x20202020
    li      t4, 0x01010101
1:
    sw      t3, 0(t0)
    sw      t4, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    bltu    t0, t2, 1b

    /* Left label at col 1 */
    li      t0, VIDEO_TEXT_BUF_BASE + (ST_STATUS_ROW * ST_COLS) + 1
    la      t1, str_status_left
2:
    lbu     t2, 0(t1)
    beqz    t2, 3f
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       2b
3:
    /* Optional "[SCROLLED]" indicator at col 35 when viewing history */
    la      t0, st_sb_scroll
    lw      t0, 0(t0)
    beqz    t0, 5f
    li      t0, VIDEO_TEXT_BUF_BASE + (ST_STATUS_ROW * ST_COLS) + 35
    la      t1, str_status_scrolled
4:
    lbu     t2, 0(t1)
    beqz    t2, 5f
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       4b
5:
    /* Right label ("serialterm (ESC to exit)", 24 chars) at col 55..78 */
    li      t0, VIDEO_TEXT_BUF_BASE + (ST_STATUS_ROW * ST_COLS) + 55
    la      t1, str_status_right
6:
    lbu     t2, 0(t1)
    beqz    t2, 7f
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       6b
7:
    ret
.size st_render_status_bar, . - st_render_status_bar

/* ============================================================================
 * Read-Only Strings
 * ============================================================================ */
.section .rodata
str_usage:
    .asciz "Usage: serialterm\n"
str_status_left:
    .asciz _STR(BIOS_SERIAL_BAUD) " 8N1, no flow"
str_status_scrolled:
    .asciz "[SCROLLED]"
str_status_right:
    .asciz "serialterm (ESC to exit)"

/* ============================================================================
 * BSS Buffers (40,960 B scrollback ring + 16 B state)
 * ============================================================================ */
.section .bss
.balign 4
st_sb_buf:
    .space ST_SCROLLBACK_SIZE
st_sb_total:
    .space 4
st_sb_col:
    .space 4
st_sb_scroll:
    .space 4
st_cursor_vis:
    .space 4
