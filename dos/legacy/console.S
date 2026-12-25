/*
 * ============================================================================
 * Oasis32 DOS — Scrollable Console Output Pane (Rows 0..56)
 * ============================================================================
 * Manages the 200-row x 80-column pre-wrapped visual scrollback ring buffer
 * (16,000 bytes, character data only) and renders the 57 visible rows into
 * `VIDEO_TEXT_BUF_BASE`.
 *
 * Ring Buffer Invariants:
 *   - `dos_sb_total` >= 1: total logical visual rows allocated so far.
 *   - Active write row = `dos_sb_total - 1`, stored at ring slot
 *     `(dos_sb_total - 1) % 200`.
 *   - `dos_sb_col` in 0..80: 80 indicates pending wrap (the next printable
 *     character advances to a new row; '\n' advances once without inserting
 *     a blank line).
 *   - `dos_sb_scroll` in 0..max_scroll: rows scrolled up from the bottom.
 *     When `dos_sb_scroll > 0`, appending a new row increments `dos_sb_scroll`
 *     (clamped to `max_scroll`) so the viewport stays pinned to history.
 *
 * Reference: docs/DOS.md §5.1
 * ============================================================================
 */

#include "dos_defs.h"

.section .text

/* ============================================================================
 * Internal: dos_console_clear_slot(a0 = slot 0..199)
 *   Zero-fills one 80-byte row in `dos_sb_buf` (20 words). Leaf function.
 * ============================================================================ */
dos_console_clear_slot:
    li      t0, DOS_COLS
    mul     t1, a0, t0
    la      t2, dos_sb_buf
    add     t2, t2, t1
    addi    t3, t2, DOS_COLS
.Lclear_slot_loop:
    sw      zero, 0(t2)
    addi    t2, t2, 4
    bltu    t2, t3, .Lclear_slot_loop
    ret

/* ============================================================================
 * Internal: dos_console_max_scroll() -> a0 = max_scroll (0..143)
 *   Computes `max(0, min(dos_sb_total, 200) - 57)`. Leaf function.
 * ============================================================================ */
dos_console_max_scroll:
    la      t0, dos_sb_total
    lw      t0, 0(t0)
    li      t1, DOS_SCROLLBACK_ROWS
    bleu    t0, t1, 1f
    mv      t0, t1
1:
    li      t1, DOS_CONSOLE_ROWS
    bleu    t0, t1, .Lmax_zero
    sub     a0, t0, t1
    ret
.Lmax_zero:
    li      a0, 0
    ret

/* ============================================================================
 * Internal: dos_console_newline()
 *   Advances to a new visual row, clears its ring slot, resets `dos_sb_col`,
 *   and maintains scroll-pinning if the user is scrolled up into history.
 * ============================================================================ */
dos_console_newline:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* dos_sb_total++ */
    la      t0, dos_sb_total
    lw      t1, 0(t0)
    addi    t1, t1, 1
    sw      t1, 0(t0)

    /* Clear ring slot for new active row: (dos_sb_total - 1) % 200 */
    addi    t2, t1, -1
    li      t3, DOS_SCROLLBACK_ROWS
    remu    a0, t2, t3
    call    dos_console_clear_slot

    /* Reset column to 0 */
    la      t0, dos_sb_col
    sw      zero, 0(t0)

    /* Scroll-pinning: if dos_sb_scroll > 0, increment & clamp to max_scroll */
    la      t0, dos_sb_scroll
    lw      t1, 0(t0)
    beqz    t1, .Lnl_done

    addi    t1, t1, 1
    sw      t1, 0(t0)
    call    dos_console_max_scroll      /* a0 = max_scroll */
    la      t0, dos_sb_scroll
    lw      t1, 0(t0)
    bleu    t1, a0, .Lnl_done
    sw      a0, 0(t0)

.Lnl_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Internal: dos_console_putc_raw(a0 = ch)
 *   Appends one character to the scrollback buffer without re-rendering VRAM.
 * ============================================================================ */
dos_console_putc_raw:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    andi    s0, a0, 0xFF

    /* '\n' (0x0A): advance to next visual row */
    li      t0, 0x0A
    beq     s0, t0, .Lputc_nl

    /* '\r' (0x0D): carriage return to column 0 */
    li      t0, 0x0D
    beq     s0, t0, .Lputc_cr

    /* Printable / other byte: resolve pending wrap if col >= 80 */
    la      t0, dos_sb_col
    lw      t1, 0(t0)
    li      t2, DOS_COLS
    bltu    t1, t2, .Lputc_store
    call    dos_console_newline

.Lputc_store:
    /* Write byte at dos_sb_buf[((dos_sb_total - 1) % 200) * 80 + dos_sb_col] */
    la      t0, dos_sb_total
    lw      t0, 0(t0)
    addi    t0, t0, -1
    li      t1, DOS_SCROLLBACK_ROWS
    remu    t0, t0, t1
    li      t1, DOS_COLS
    mul     t0, t0, t1
    la      t2, dos_sb_col
    lw      t3, 0(t2)
    add     t0, t0, t3
    la      t4, dos_sb_buf
    add     t4, t4, t0
    sb      s0, 0(t4)

    /* dos_sb_col++ (may reach 80 -> pending wrap on next printable char) */
    addi    t3, t3, 1
    sw      t3, 0(t2)
    j       .Lputc_ret

.Lputc_nl:
    call    dos_console_newline
    j       .Lputc_ret

.Lputc_cr:
    la      t0, dos_sb_col
    sw      zero, 0(t0)

.Lputc_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_console_init()
 *   Clears scrollback ring buffer and resets state to row 0, col 0.
 * ============================================================================ */
.global dos_console_init
.type   dos_console_init, @function
dos_console_init:
    la      t0, dos_sb_buf
    li      t1, DOS_SCROLLBACK_SIZE
    add     t1, t0, t1
.Linit_zero:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Linit_zero

    li      t0, 1
    la      t1, dos_sb_total
    sw      t0, 0(t1)
    la      t1, dos_sb_col
    sw      zero, 0(t1)
    la      t1, dos_sb_scroll
    sw      zero, 0(t1)
    ret

/* ============================================================================
 * Public: dos_console_render()
 *   Copies the 57 visible scrollback rows into `VIDEO_TEXT_BUF_BASE` (rows
 *   0..56) using 32-bit word stores. Leaf function.
 * ============================================================================ */
.global dos_console_render
.type   dos_console_render, @function
dos_console_render:
    la      t0, dos_sb_total
    lw      t0, 0(t0)                   /* t0 = dos_sb_total */
    li      t1, DOS_SCROLLBACK_ROWS
    mv      t2, t0                      /* t2 = stored = min(total, 200) */
    bleu    t2, t1, 1f
    mv      t2, t1
1:
    li      t3, DOS_CONSOLE_ROWS
    li      t4, VIDEO_TEXT_BUF_BASE     /* t4 = dst pointer in TEXT_BUF */
    la      t5, dos_sb_buf              /* t5 = ring base */

    bgtu    t2, t3, .Lrender_scrolled

    /* Case A: stored <= 57 — copy rows 0..stored-1, then zero-fill remainder */
    li      t6, 0                       /* r = 0 */
.Lrender_small_copy:
    bgeu    t6, t2, .Lrender_small_zero
    li      a0, DOS_COLS
    mul     a1, t6, a0
    add     a1, t5, a1                  /* src = dos_sb_buf + r * 80 */
    addi    a2, a1, DOS_COLS
.Lcopy_row_a:
    lw      a3, 0(a1)
    sw      a3, 0(t4)
    addi    a1, a1, 4
    addi    t4, t4, 4
    bltu    a1, a2, .Lcopy_row_a
    addi    t6, t6, 1
    j       .Lrender_small_copy

.Lrender_small_zero:
    li      a0, VIDEO_TEXT_BUF_BASE + (DOS_CONSOLE_ROWS * DOS_COLS)
.Lzero_rem:
    bgeu    t4, a0, .Lrender_done
    sw      zero, 0(t4)
    addi    t4, t4, 4
    j       .Lzero_rem

.Lrender_scrolled:
    /* Case B: stored > 57 — top_row = (dos_sb_total - 57) - dos_sb_scroll */
    la      a0, dos_sb_scroll
    lw      a0, 0(a0)
    sub     t6, t0, t3                  /* dos_sb_total - 57 */
    sub     t6, t6, a0                  /* t6 = top_row */
    li      a4, 0                       /* screen row r = 0..56 */
.Lrender_full_loop:
    bgeu    a4, t3, .Lrender_done
    add     a0, t6, a4                  /* logical_row = top_row + r */
    remu    a0, a0, t1                  /* slot = logical_row % 200 */
    li      a1, DOS_COLS
    mul     a0, a0, a1
    add     a1, t5, a0                  /* src = dos_sb_buf + slot * 80 */
    addi    a2, a1, DOS_COLS
.Lcopy_row_b:
    lw      a3, 0(a1)
    sw      a3, 0(t4)
    addi    a1, a1, 4
    addi    t4, t4, 4
    bltu    a1, a2, .Lcopy_row_b
    addi    a4, a4, 1
    j       .Lrender_full_loop

.Lrender_done:
    ret

/* ============================================================================
 * Public: dos_console_putc(a0 = ch) -> a0 = ERR_OK
 * ============================================================================ */
.global dos_console_putc
.type   dos_console_putc, @function
dos_console_putc:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    call    dos_console_putc_raw
    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, 1f
    call    dos_console_render
1:
    li      a0, ERR_OK
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_console_puts(a0 = cstr_ptr) -> a0 = ERR_OK
 * ============================================================================ */
.global dos_console_puts
.type   dos_console_puts, @function
dos_console_puts:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

.Lputs_loop:
    lbu     a0, 0(s0)
    beqz    a0, .Lputs_done
    call    dos_console_putc_raw
    addi    s0, s0, 1
    j       .Lputs_loop

.Lputs_done:
    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, 1f
    call    dos_console_render
1:
    li      a0, ERR_OK
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_console_scroll_up(a0 = lines)
 *   Scrolls the console viewport up toward older history (clamped to max).
 * ============================================================================ */
.global dos_console_scroll_up
.type   dos_console_scroll_up, @function
dos_console_scroll_up:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    call    dos_console_max_scroll      /* a0 = max_scroll */
    la      t0, dos_sb_scroll
    lw      t1, 0(t0)                   /* old scroll */
    add     t2, t1, s0                  /* candidate = old + lines */
    bleu    t2, a0, 1f
    mv      t2, a0                      /* clamp to max_scroll */
1:
    beq     t2, t1, .Lsup_done
    sw      t2, 0(t0)
    la      t3, dos_ui_enabled
    lw      t3, 0(t3)
    beqz    t3, .Lsup_done
    call    dos_console_render
.Lsup_done:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_console_scroll_down(a0 = lines)
 *   Scrolls the console viewport down toward the live tail (clamped to 0).
 * ============================================================================ */
.global dos_console_scroll_down
.type   dos_console_scroll_down, @function
dos_console_scroll_down:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_sb_scroll
    lw      t1, 0(t0)
    beqz    t1, .Lsdown_done
    bgeu    a0, t1, 1f
    sub     t2, t1, a0
    j       2f
1:
    li      t2, 0
2:
    sw      t2, 0(t0)
    la      t3, dos_ui_enabled
    lw      t3, 0(t3)
    beqz    t3, .Lsdown_done
    call    dos_console_render
.Lsdown_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_console_scroll_bottom()
 *   Snaps the console viewport directly to the bottom (live tail).
 * ============================================================================ */
.global dos_console_scroll_bottom
.type   dos_console_scroll_bottom, @function
dos_console_scroll_bottom:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_sb_scroll
    lw      t1, 0(t0)
    beqz    t1, .Lsbot_done
    sw      zero, 0(t0)
    la      t2, dos_ui_enabled
    lw      t2, 0(t2)
    beqz    t2, .Lsbot_done
    call    dos_console_render
.Lsbot_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * BSS State (16,012 bytes)
 * ============================================================================ */
.section .bss
.balign 4
dos_sb_buf:
    .space  DOS_SCROLLBACK_SIZE
dos_sb_total:
    .word   0
dos_sb_col:
    .word   0
dos_sb_scroll:
    .word   0
