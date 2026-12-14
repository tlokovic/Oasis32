/*
 * ============================================================================
 * Oasis32 `ed` Text Editor — Pure Viewport & Line-Navigation Core (`ed_view`)
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Built strictly on top of the public `tbuf_*` API (`oasis32_textbuf`).
 * Every function sits in its own `.section .text.<name>` for `--gc-sections`.
 *
 * Exports:
 *   - ed_view_init(a0=view, a1=tbuf, a2=rows, a3=cols) -> a0=ERR_OK / ERR_INVALID_ARG
 *   - ed_line_start(a0=tbuf, a1=pos)                   -> a0=line_start (or <0 err)
 *   - ed_line_end(a0=tbuf, a1=pos)                     -> a0=line_end (or <0 err), a1=has_nl
 *   - ed_line_delete_range(a0=tbuf, a1=pos)            -> a0=start (or <0 err), a1=len
 *   - ed_line_offset(a0=tbuf, a1=line_1based)          -> a0=line_start (or <0 err)
 *   - ed_pos_to_line_col(a0=tbuf, a1=pos)              -> a0=line_1based (or <0 err), a1=col_1based
 *   - ed_view_set_cursor(a0=view, a1=pos)              -> a0=ERR_OK (or <0 err)
 *   - ed_view_move_left(a0=view)                       -> a0=ERR_OK (or <0 err)
 *   - ed_view_move_right(a0=view)                      -> a0=ERR_OK (or <0 err)
 *   - ed_view_move_home(a0=view)                       -> a0=ERR_OK (or <0 err)
 *   - ed_view_move_end(a0=view)                        -> a0=ERR_OK (or <0 err)
 *   - ed_view_move_lines(a0=view, a1=delta)            -> a0=ERR_OK (or <0 err)
 *   - ed_view_scroll_lines(a0=view, a1=delta)          -> a0=ERR_OK (or <0 err)
 *   - ed_view_scroll_cols(a0=view, a1=delta)           -> a0=ERR_OK
 *   - ed_view_ensure_visible(a0=view)                  -> a0=ERR_OK (or <0 err)
 *   - ed_view_cursor_screen(a0=view)                   -> a0=vis (0/1 or <0 err), a1=row, a2=col
 *   - ed_view_render_row(a0=tbuf, a1=line_start, a2=view_col, a3=cols, a4=out)
 *                                                      -> a0=next_line (or <0 err), a1=has_next
 *   - ed_view_sel_clear(a0=view)                       -> (void)
 *   - ed_view_sel_begin(a0=view)                       -> (void)
 *   - ed_view_sel_range(a0=view)                       -> a0=has_sel (0/1), a1=start, a2=end
 *   - ed_view_render_row_sel(a0=view, a1=line_start, a2=out_chars, a3=out_attr)
 *                                                      -> a0=next_line (or <0 err), a1=has_next
 *   - ed_find_forward(a0=tbuf, a1=start_pos, a2=pat, a3=pat_len, a4=ci)
 *                                                      -> a0=match_pos / ERR_EMPTY / <0 err
 *   - ed_find_backward(a0=tbuf, a1=max_pos, a2=pat, a3=pat_len, a4=ci)
 *                                                      -> a0=match_pos / ERR_EMPTY / <0 err
 *
 * Calling Convention (RISC-V ILP32):
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "textbuf.h"
#include "ed_view.h"

/* ============================================================================
 * ed_view_init(a0=view, a1=tbuf, a2=rows, a3=cols) -> a0=ERR_OK / ERR_INVALID_ARG
 * ============================================================================ */
.section .text.ed_view_init, "ax", @progbits
.global ed_view_init
.type   ed_view_init, @function
ed_view_init:
    beqz    a0, .Levi_invalid
    beqz    a1, .Levi_invalid
    beqz    a2, .Levi_invalid
    beqz    a3, .Levi_invalid

    sw      a1, ED_VIEW_OFF_TBUF(a0)
    sw      zero, ED_VIEW_OFF_TOP_POS(a0)
    sw      zero, ED_VIEW_OFF_VIEW_COL(a0)
    sw      zero, ED_VIEW_OFF_CUR_POS(a0)
    sw      zero, ED_VIEW_OFF_DESIRED_COL(a0)
    sw      a2, ED_VIEW_OFF_ROWS(a0)
    sw      a3, ED_VIEW_OFF_COLS(a0)
    li      t0, ED_SEL_NONE
    sw      t0, ED_VIEW_OFF_SEL_ANCHOR(a0)
    li      a0, ERR_OK
    ret

.Levi_invalid:
    li      a0, ERR_INVALID_ARG
    ret
.size ed_view_init, . - ed_view_init


/* ============================================================================
 * ed_line_start(a0=tbuf, a1=pos) -> a0=line_start (>=0) or <0 err
 * ============================================================================
 * Returns the logical byte offset of the start of the line containing `pos`
 * (0 <= pos <= doc_len). Scans backwards from `pos - 1` via `tbuf_byte_at`.
 * ============================================================================ */
.section .text.ed_line_start, "ax", @progbits
.global ed_line_start
.type   ed_line_start, @function
ed_line_start:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                          /* s0 = tbuf */
    mv      s1, a1                          /* s1 = pos */

    mv      a0, s0
    call    tbuf_len
    bgtu    s1, a0, .Lels_invalid

.Lels_loop:
    beqz    s1, .Lels_zero
    addi    s1, s1, -1
    mv      a0, s0
    mv      a1, s1
    call    tbuf_byte_at
    bltz    a0, .Lels_ret                   /* propagate <0 error */
    li      t0, '\n'
    bne     a0, t0, .Lels_loop
    addi    a0, s1, 1                       /* line starts right after '\n' */
    j       .Lels_ret

.Lels_zero:
    li      a0, 0
    j       .Lels_ret

.Lels_invalid:
    li      a0, ERR_INVALID_ARG

.Lels_ret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_line_start, . - ed_line_start


/* ============================================================================
 * ed_line_end(a0=tbuf, a1=pos) -> a0=line_end (>=0) or <0 err, a1=has_nl (0/1)
 * ============================================================================
 * Scans forward from `pos` via `tbuf_peek_chunk` to the next '\n' or doc_len.
 * If '\n' is found at offset `k`, returns a0 = k, a1 = 1 (next line = k + 1).
 * If EOF is reached first, returns a0 = doc_len, a1 = 0.
 * ============================================================================ */
.section .text.ed_line_end, "ax", @progbits
.global ed_line_end
.type   ed_line_end, @function
ed_line_end:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                          /* s0 = tbuf */
    mv      s1, a1                          /* s1 = cur scan pos */

    mv      a0, s0
    call    tbuf_len
    mv      s2, a0                          /* s2 = doc_len */
    bgtu    s1, s2, .Lele_invalid

.Lele_chunk:
    bgeu    s1, s2, .Lele_eof
    mv      a0, s0
    mv      a1, s1
    call    tbuf_peek_chunk
    bltz    a0, .Lele_err                   /* propagate <0 error */
    beqz    a0, .Lele_eof

    /* Scan chunk [a1, a1 + a0) for '\n' */
    mv      t0, a1                          /* ptr */
    add     t1, a1, a0                      /* ptr_end */
    li      t2, '\n'
.Lele_scan:
    bgeu    t0, t1, .Lele_next_chunk
    lbu     t3, 0(t0)
    beq     t3, t2, .Lele_found_nl
    addi    t0, t0, 1
    j       .Lele_scan

.Lele_found_nl:
    sub     t4, t0, a1                      /* offset within chunk */
    add     a0, s1, t4                      /* line_end */
    li      a1, 1                           /* has_nl = 1 */
    j       .Lele_ret

.Lele_next_chunk:
    add     s1, s1, a0
    j       .Lele_chunk

.Lele_eof:
    mv      a0, s2
    li      a1, 0
    j       .Lele_ret

.Lele_invalid:
    li      a0, ERR_INVALID_ARG
.Lele_err:
    li      a1, 0

.Lele_ret:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_line_end, . - ed_line_end


/* ============================================================================
 * ed_line_delete_range(a0=tbuf, a1=pos) -> a0=start (or <0 err), a1=len
 * ============================================================================
 * Computes the byte range [start, start + len) covering the entire logical
 * line containing `pos`, including its terminating '\n' if present.
 * ============================================================================ */
.section .text.ed_line_delete_range, "ax", @progbits
.global ed_line_delete_range
.type   ed_line_delete_range, @function
ed_line_delete_range:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                          /* s0 = tbuf */
    call    ed_line_start
    bltz    a0, .Leldr_err
    mv      s1, a0                          /* s1 = line_start */

    mv      a0, s0
    mv      a1, s1
    call    ed_line_end
    bltz    a0, .Leldr_err

    /* len = (line_end - line_start) + has_nl */
    sub     t0, a0, s1
    add     a1, t0, a1
    mv      a0, s1
    j       .Leldr_ret

.Leldr_err:
    li      a1, 0

.Leldr_ret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_line_delete_range, . - ed_line_delete_range


/* ============================================================================
 * ed_line_offset(a0=tbuf, a1=line_1based) -> a0=line_start (>=0) or <0 err
 * ============================================================================
 * Returns the byte offset of the start of 1-based logical line `line_1based`
 * (line_1based <= 1 returns 0; if past the last line, clamps to the start of
 * the last logical line). Streams via `tbuf_peek_chunk`.
 * ============================================================================ */
.section .text.ed_line_offset, "ax", @progbits
.global ed_line_offset
.type   ed_line_offset, @function
ed_line_offset:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    li      t0, 1
    bleu    a1, t0, .Lelo_first             /* <= 1 -> offset 0 */

    mv      s0, a0                          /* s0 = tbuf */
    addi    s1, a1, -1                      /* s1 = newlines to cross (>= 1) */
    li      s2, 0                           /* s2 = scan pos */
    li      s3, 0                           /* s3 = start of current line */

.Lelo_chunk:
    mv      a0, s0
    mv      a1, s2
    call    tbuf_peek_chunk
    bltz    a0, .Lelo_ret                   /* propagate <0 error */
    beqz    a0, .Lelo_eof

    mv      t0, a1                          /* ptr */
    add     t1, a1, a0                      /* ptr_end */
    li      t2, '\n'
.Lelo_scan:
    bgeu    t0, t1, .Lelo_next_chunk
    lbu     t3, 0(t0)
    addi    t0, t0, 1
    bne     t3, t2, .Lelo_scan

    /* Found '\n': new line starts at s2 + (t0 - a1) */
    sub     t4, t0, a1
    add     s3, s2, t4
    addi    s1, s1, -1
    bnez    s1, .Lelo_scan
    mv      a0, s3
    j       .Lelo_ret

.Lelo_next_chunk:
    add     s2, s2, a0
    j       .Lelo_chunk

.Lelo_eof:
    mv      a0, s3                          /* clamped to last line start */
    j       .Lelo_ret

.Lelo_first:
    li      a0, 0

.Lelo_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_line_offset, . - ed_line_offset


/* ============================================================================
 * ed_pos_to_line_col(a0=tbuf, a1=pos) -> a0=line_1based (or <0 err), a1=col_1based
 * ============================================================================
 * Computes 1-based (line, col) for logical byte offset `pos` (0..doc_len) by
 * streaming `[0, pos)` via `tbuf_peek_chunk`.
 * ============================================================================ */
.section .text.ed_pos_to_line_col, "ax", @progbits
.global ed_pos_to_line_col
.type   ed_pos_to_line_col, @function
ed_pos_to_line_col:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)

    mv      s0, a0                          /* s0 = tbuf */
    mv      s1, a1                          /* s1 = target pos */

    mv      a0, s0
    call    tbuf_len
    bgtu    s1, a0, .Leplc_invalid

    li      s2, 0                           /* s2 = scan pos */
    li      s3, 1                           /* s3 = line_1based */
    li      s4, 0                           /* s4 = last line_start */

.Leplc_chunk:
    bgeu    s2, s1, .Leplc_done
    mv      a0, s0
    mv      a1, s2
    call    tbuf_peek_chunk
    bltz    a0, .Leplc_err
    beqz    a0, .Leplc_done

    /* Clamp chunk to remaining bytes (s1 - s2) */
    sub     t4, s1, s2
    bleu    a0, t4, .Leplc_n_ok
    mv      a0, t4
.Leplc_n_ok:
    mv      t0, a1                          /* ptr */
    add     t1, a1, a0                      /* ptr_end */
    li      t2, '\n'
.Leplc_scan:
    bgeu    t0, t1, .Leplc_next_chunk
    lbu     t3, 0(t0)
    addi    t0, t0, 1
    bne     t3, t2, .Leplc_scan
    addi    s3, s3, 1
    sub     t5, t0, a1
    add     s4, s2, t5
    j       .Leplc_scan

.Leplc_next_chunk:
    add     s2, s2, a0
    j       .Leplc_chunk

.Leplc_done:
    mv      a0, s3                          /* line_1based */
    sub     a1, s1, s4
    addi    a1, a1, 1                       /* col_1based = (pos - line_start) + 1 */
    j       .Leplc_ret

.Leplc_invalid:
    li      a0, ERR_INVALID_ARG
.Leplc_err:
    li      a1, 0

.Leplc_ret:
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_pos_to_line_col, . - ed_pos_to_line_col


/* ============================================================================
 * _ed_step_lines(a0=tbuf, a1=line_start, a2=delta) -> a0=new_line_start (<0 err)
 * ============================================================================
 * Internal helper: steps `line_start` by signed `delta` logical lines,
 * clamping at line 0 (offset 0) and the last logical line.
 * ============================================================================ */
.section .text._ed_step_lines, "ax", @progbits
.type   _ed_step_lines, @function
_ed_step_lines:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                          /* s0 = tbuf */
    mv      s1, a1                          /* s1 = cur line_start */
    mv      s2, a2                          /* s2 = signed delta */

    beqz    s2, .Lesl_done
    bltz    s2, .Lesl_up

    /* --- Step forward (delta > 0) --- */
.Lesl_down_loop:
    beqz    s2, .Lesl_done
    mv      a0, s0
    mv      a1, s1
    call    ed_line_end
    bltz    a0, .Lesl_ret                   /* propagate <0 error */
    beqz    a1, .Lesl_done                  /* no '\n' -> already on last line */
    addi    s1, a0, 1                       /* next line start */
    addi    s2, s2, -1
    j       .Lesl_down_loop

    /* --- Step backward (delta < 0) --- */
.Lesl_up:
    /* Use unsigned remaining step count = -delta (handles INT_MIN safely) */
    neg     s2, s2
.Lesl_up_loop:
    beqz    s2, .Lesl_done
    beqz    s1, .Lesl_done                  /* already at offset 0 */
    mv      a0, s0
    addi    a1, s1, -1                      /* byte before line_start is '\n' */
    call    ed_line_start
    bltz    a0, .Lesl_ret                   /* propagate <0 error */
    mv      s1, a0
    addi    s2, s2, -1
    j       .Lesl_up_loop

.Lesl_done:
    mv      a0, s1

.Lesl_ret:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size _ed_step_lines, . - _ed_step_lines


/* ============================================================================
 * ed_view_set_cursor(a0=view, a1=pos) -> a0=ERR_OK or <0 err
 * ============================================================================
 * Sets `cur_pos` (clamped to [0, doc_len]) and syncs `desired_col` to the new
 * column. Does not modify `top_pos` or `view_col` (call `ed_view_ensure_visible`
 * afterward if desired).
 * ============================================================================ */
.section .text.ed_view_set_cursor, "ax", @progbits
.global ed_view_set_cursor
.type   ed_view_set_cursor, @function
ed_view_set_cursor:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                          /* s0 = view */
    mv      s1, a1                          /* s1 = target pos */
    lw      s2, ED_VIEW_OFF_TBUF(s0)        /* s2 = tbuf */

    mv      a0, s2
    call    tbuf_len
    bleu    s1, a0, .Levsc_clamped
    mv      s1, a0                          /* clamp to doc_len */
.Levsc_clamped:
    mv      a0, s2
    mv      a1, s1
    call    ed_line_start
    bltz    a0, .Levsc_ret

    sub     t0, s1, a0                      /* cur_col = cur_pos - line_start */
    sw      s1, ED_VIEW_OFF_CUR_POS(s0)
    sw      t0, ED_VIEW_OFF_DESIRED_COL(s0)
    li      a0, ERR_OK

.Levsc_ret:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_view_set_cursor, . - ed_view_set_cursor


/* ============================================================================
 * ed_view_restore(a0=view, a1=cur_pos, a2=top_pos, a3=view_col)
 *   -> a0=ERR_OK or <0 err
 * ============================================================================
 * Safely restores a persisted `{cur_pos, top_pos, view_col}` tuple onto `view`:
 *   - Clamps `cur_pos` and `top_pos` to `[0, doc_len]`.
 *   - Snaps `top_pos` to its logical line start via `ed_line_start`.
 *   - Restores `view_col`, clears any active selection, and sets `cur_pos` +
 *     `desired_col` via `ed_view_set_cursor`.
 *   - If either `cur_pos` or `top_pos` exceeded `doc_len` (file shrank
 *     externally), calls `ed_view_ensure_visible` so the cursor stays on-screen.
 * ============================================================================ */
.section .text.ed_view_restore, "ax", @progbits
.global ed_view_restore
.type   ed_view_restore, @function
ed_view_restore:
    beqz    a0, .Levr_invalid
    lw      t0, ED_VIEW_OFF_TBUF(a0)
    beqz    t0, .Levr_invalid

    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)

    mv      s0, a0                          /* s0 = view */
    mv      s1, a1                          /* s1 = cur_pos */
    mv      s2, a2                          /* s2 = top_pos */
    mv      s3, a3                          /* s3 = view_col */
    mv      s4, t0                          /* s4 = tbuf */
    li      s5, 0                           /* s5 = clamped flag */

    mv      a0, s4
    call    tbuf_len
    bltz    a0, .Levr_ret

    bleu    s1, a0, 1f
    mv      s1, a0
    li      s5, 1
1:
    bleu    s2, a0, 2f
    mv      s2, a0
    li      s5, 1
2:
    mv      a0, s4
    mv      a1, s2
    call    ed_line_start
    bltz    a0, .Levr_ret

    sw      a0, ED_VIEW_OFF_TOP_POS(s0)
    sw      s3, ED_VIEW_OFF_VIEW_COL(s0)
    li      t0, ED_SEL_NONE
    sw      t0, ED_VIEW_OFF_SEL_ANCHOR(s0)

    mv      a0, s0
    mv      a1, s1
    call    ed_view_set_cursor
    bltz    a0, .Levr_ret

    beqz    s5, .Levr_ok
    mv      a0, s0
    call    ed_view_ensure_visible
    bltz    a0, .Levr_ret

.Levr_ok:
    li      a0, ERR_OK
.Levr_ret:
    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

.Levr_invalid:
    li      a0, ERR_INVALID_ARG
    ret
.size ed_view_restore, . - ed_view_restore


/* ============================================================================
 * ed_view_move_left(a0=view) -> a0=ERR_OK or <0 err
 * ============================================================================ */
.section .text.ed_view_move_left, "ax", @progbits
.global ed_view_move_left
.type   ed_view_move_left, @function
ed_view_move_left:
    lw      a1, ED_VIEW_OFF_CUR_POS(a0)
    beqz    a1, .Levml_at_zero
    addi    a1, a1, -1
    tail    ed_view_set_cursor
.Levml_at_zero:
    sw      zero, ED_VIEW_OFF_DESIRED_COL(a0)
    li      a0, ERR_OK
    ret
.size ed_view_move_left, . - ed_view_move_left


/* ============================================================================
 * ed_view_move_right(a0=view) -> a0=ERR_OK or <0 err
 * ============================================================================ */
.section .text.ed_view_move_right, "ax", @progbits
.global ed_view_move_right
.type   ed_view_move_right, @function
ed_view_move_right:
    lw      a1, ED_VIEW_OFF_CUR_POS(a0)
    addi    a1, a1, 1
    /* `ed_view_set_cursor` clamps to doc_len and syncs desired_col.
     * Guard against 0xFFFFFFFF wrap just in case. */
    beqz    a1, .Levmr_wrap
    tail    ed_view_set_cursor
.Levmr_wrap:
    addi    a1, a1, -1
    tail    ed_view_set_cursor
.size ed_view_move_right, . - ed_view_move_right


/* ============================================================================
 * ed_view_move_home(a0=view) -> a0=ERR_OK or <0 err
 * ============================================================================ */
.section .text.ed_view_move_home, "ax", @progbits
.global ed_view_move_home
.type   ed_view_move_home, @function
ed_view_move_home:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    mv      s0, a0
    lw      a0, ED_VIEW_OFF_TBUF(s0)
    lw      a1, ED_VIEW_OFF_CUR_POS(s0)
    call    ed_line_start
    bltz    a0, .Levmh_ret

    sw      a0, ED_VIEW_OFF_CUR_POS(s0)
    sw      zero, ED_VIEW_OFF_DESIRED_COL(s0)
    li      a0, ERR_OK

.Levmh_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_view_move_home, . - ed_view_move_home


/* ============================================================================
 * ed_view_move_end(a0=view) -> a0=ERR_OK or <0 err
 * ============================================================================ */
.section .text.ed_view_move_end, "ax", @progbits
.global ed_view_move_end
.type   ed_view_move_end, @function
ed_view_move_end:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    mv      s0, a0
    lw      a0, ED_VIEW_OFF_TBUF(s0)
    lw      a1, ED_VIEW_OFF_CUR_POS(s0)
    call    ed_line_end
    bltz    a0, .Levme_ret

    mv      a1, a0
    mv      a0, s0
    call    ed_view_set_cursor

.Levme_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_view_move_end, . - ed_view_move_end


/* ============================================================================
 * ed_view_move_lines(a0=view, a1=delta) -> a0=ERR_OK or <0 err
 * ============================================================================
 * Moves cursor vertically by signed `delta` logical lines, preserving
 * `desired_col` (clamped to the destination line's length).
 * ============================================================================ */
.section .text.ed_view_move_lines, "ax", @progbits
.global ed_view_move_lines
.type   ed_view_move_lines, @function
ed_view_move_lines:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                          /* s0 = view */
    mv      s1, a1                          /* s1 = delta */
    lw      s2, ED_VIEW_OFF_TBUF(s0)        /* s2 = tbuf */

    mv      a0, s2
    lw      a1, ED_VIEW_OFF_CUR_POS(s0)
    call    ed_line_start
    bltz    a0, .Levmv_ret

    mv      a1, a0                          /* cur_line_start */
    mv      a0, s2
    mv      a2, s1                          /* delta */
    call    _ed_step_lines
    bltz    a0, .Levmv_ret
    mv      s3, a0                          /* s3 = target_line_start */

    mv      a0, s2
    mv      a1, s3
    call    ed_line_end
    bltz    a0, .Levmv_ret

    /* target_len = line_end - target_line_start */
    sub     t0, a0, s3
    lw      t1, ED_VIEW_OFF_DESIRED_COL(s0)
    bleu    t1, t0, .Levmv_use_desired
    mv      t1, t0                          /* clamp col to target line len */
.Levmv_use_desired:
    add     t2, s3, t1
    sw      t2, ED_VIEW_OFF_CUR_POS(s0)
    li      a0, ERR_OK

.Levmv_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_view_move_lines, . - ed_view_move_lines


/* ============================================================================
 * ed_view_scroll_lines(a0=view, a1=delta) -> a0=ERR_OK or <0 err
 * ============================================================================
 * Scrolls `top_pos` vertically by signed `delta` logical lines WITHOUT moving
 * `cur_pos` (powers Ctrl+Up / Ctrl+Down).
 * ============================================================================ */
.section .text.ed_view_scroll_lines, "ax", @progbits
.global ed_view_scroll_lines
.type   ed_view_scroll_lines, @function
ed_view_scroll_lines:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    mv      s0, a0
    mv      a2, a1                          /* delta */
    lw      a0, ED_VIEW_OFF_TBUF(s0)
    lw      a1, ED_VIEW_OFF_TOP_POS(s0)
    call    _ed_step_lines
    bltz    a0, .Levsl_ret

    sw      a0, ED_VIEW_OFF_TOP_POS(s0)
    li      a0, ERR_OK

.Levsl_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_view_scroll_lines, . - ed_view_scroll_lines


/* ============================================================================
 * ed_view_scroll_cols(a0=view, a1=delta) -> a0=ERR_OK
 * ============================================================================
 * Adjusts `view_col` horizontally by signed `delta` WITHOUT moving `cur_pos`
 * (powers Ctrl+Left / Ctrl+Right). Clamps to >= 0 (and saturates on overflow).
 * ============================================================================ */
.section .text.ed_view_scroll_cols, "ax", @progbits
.global ed_view_scroll_cols
.type   ed_view_scroll_cols, @function
ed_view_scroll_cols:
    lw      t0, ED_VIEW_OFF_VIEW_COL(a0)
    bltz    a1, .Levsc_left

    /* Scroll right (delta >= 0) with unsigned saturation */
    add     t1, t0, a1
    bgeu    t1, t0, .Levsc_store
    li      t1, -1                          /* saturate to 0xFFFFFFFF */
    j       .Levsc_store

.Levsc_left:
    /* Scroll left (delta < 0), clamp at 0 */
    neg     t2, a1                          /* unsigned magnitude */
    bleu    t0, t2, .Levsc_zero
    sub     t1, t0, t2
    j       .Levsc_store

.Levsc_zero:
    li      t1, 0

.Levsc_store:
    sw      t1, ED_VIEW_OFF_VIEW_COL(a0)
    li      a0, ERR_OK
    ret
.size ed_view_scroll_cols, . - ed_view_scroll_cols


/* ============================================================================
 * ed_view_ensure_visible(a0=view) -> a0=ERR_OK or <0 err
 * ============================================================================
 * Adjusts `top_pos` and `view_col` minimally so `cur_pos` is visible within
 * [0..rows-1] x [0..cols-1]. Also re-sanitizes `top_pos` onto a valid line
 * start <= doc_len (safe after arbitrary edits or undo/redo jumps).
 * ============================================================================ */
.section .text.ed_view_ensure_visible, "ax", @progbits
.global ed_view_ensure_visible
.type   ed_view_ensure_visible, @function
ed_view_ensure_visible:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)

    mv      s0, a0                          /* s0 = view */
    lw      s1, ED_VIEW_OFF_TBUF(s0)        /* s1 = tbuf */

    /* 1. Clamp cur_pos and top_pos to doc_len, snap top_pos to line start */
    mv      a0, s1
    call    tbuf_len
    mv      s2, a0                          /* s2 = doc_len */

    lw      s3, ED_VIEW_OFF_CUR_POS(s0)
    bleu    s3, s2, .Levev_cur_ok
    mv      s3, s2
    sw      s3, ED_VIEW_OFF_CUR_POS(s0)
.Levev_cur_ok:

    lw      a1, ED_VIEW_OFF_TOP_POS(s0)
    bleu    a1, s2, .Levev_top_le
    mv      a1, s2
.Levev_top_le:
    mv      a0, s1
    call    ed_line_start
    bltz    a0, .Levev_ret
    mv      s4, a0                          /* s4 = sanitized top_pos */
    sw      s4, ED_VIEW_OFF_TOP_POS(s0)

    /* 2. Find cur_line_start and cur_col */
    mv      a0, s1
    mv      a1, s3
    call    ed_line_start
    bltz    a0, .Levev_ret
    mv      s5, a0                          /* s5 = cur_line_start */
    sub     t0, s3, s5                      /* t0 = cur_col */

    /* 3. Horizontal clamp: view_col <= cur_col < view_col + cols */
    lw      t1, ED_VIEW_OFF_VIEW_COL(s0)
    lw      t2, ED_VIEW_OFF_COLS(s0)
    bgeu    t0, t1, .Levev_chk_right
    mv      t1, t0                          /* cur_col < view_col -> snap left */
    j       .Levev_store_vcol
.Levev_chk_right:
    sub     t3, t0, t1                      /* cur_col - view_col (>= 0) */
    bltu    t3, t2, .Levev_store_vcol       /* already visible horizontally */
    sub     t1, t0, t2
    addi    t1, t1, 1                       /* view_col = cur_col - cols + 1 */
.Levev_store_vcol:
    sw      t1, ED_VIEW_OFF_VIEW_COL(s0)

    /* 4. Vertical clamp */
    bltu    s5, s4, .Levev_above

    /* cur_line_start >= top_pos: check if within `rows` lines of top_pos */
    lw      s2, ED_VIEW_OFF_ROWS(s0)        /* s2 = remaining rows to check */
    mv      s3, s4                          /* s3 = scan line_start */
.Levev_vis_loop:
    beq     s3, s5, .Levev_ok               /* found on screen! */
    addi    s2, s2, -1
    beqz    s2, .Levev_below                /* exhausted `rows` lines */
    mv      a0, s1
    mv      a1, s3
    call    ed_line_end
    bltz    a0, .Levev_ret
    beqz    a1, .Levev_below                /* defensive (shouldn't happen) */
    addi    s3, a0, 1
    j       .Levev_vis_loop

.Levev_above:
    sw      s5, ED_VIEW_OFF_TOP_POS(s0)
    j       .Levev_ok

.Levev_below:
    /* Place cur_line_start on the bottom row: top_pos = step(cur_line, -(rows-1)) */
    lw      t0, ED_VIEW_OFF_ROWS(s0)
    addi    t0, t0, -1
    neg     a2, t0
    mv      a0, s1
    mv      a1, s5
    call    _ed_step_lines
    bltz    a0, .Levev_ret
    sw      a0, ED_VIEW_OFF_TOP_POS(s0)

.Levev_ok:
    li      a0, ERR_OK

.Levev_ret:
    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_view_ensure_visible, . - ed_view_ensure_visible


/* ============================================================================
 * ed_view_cursor_screen(a0=view) -> a0=vis (0/1 or <0 err), a1=row, a2=col
 * ============================================================================
 * Computes the cursor's screen coordinates (row in 0..rows-1, col in 0..cols-1)
 * relative to `(top_pos, view_col)`. Returns a0=0 if the cursor is currently
 * scrolled off-screen (e.g., after Ctrl+Arrows).
 * ============================================================================ */
.section .text.ed_view_cursor_screen, "ax", @progbits
.global ed_view_cursor_screen
.type   ed_view_cursor_screen, @function
ed_view_cursor_screen:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)

    mv      s0, a0                          /* s0 = view */
    lw      s1, ED_VIEW_OFF_TBUF(s0)        /* s1 = tbuf */
    lw      s2, ED_VIEW_OFF_CUR_POS(s0)     /* s2 = cur_pos */

    mv      a0, s1
    mv      a1, s2
    call    ed_line_start
    bltz    a0, .Levcs_err
    mv      s3, a0                          /* s3 = cur_line_start */

    /* Check vertical lower bound: cur_line_start >= top_pos */
    lw      s4, ED_VIEW_OFF_TOP_POS(s0)     /* s4 = scan line */
    bltu    s3, s4, .Levcs_hidden

    /* Check horizontal bounds: view_col <= cur_col < view_col + cols */
    sub     t0, s2, s3                      /* cur_col */
    lw      t1, ED_VIEW_OFF_VIEW_COL(s0)
    bltu    t0, t1, .Levcs_hidden
    sub     s5, t0, t1                      /* s5 = screen_col */
    lw      t2, ED_VIEW_OFF_COLS(s0)
    bgeu    s5, t2, .Levcs_hidden

    /* Walk from top_pos up to `rows` lines to find screen_row */
    li      s2, 0                           /* s2 = row counter */
.Levcs_row_loop:
    beq     s4, s3, .Levcs_visible
    addi    s2, s2, 1
    lw      t0, ED_VIEW_OFF_ROWS(s0)
    bgeu    s2, t0, .Levcs_hidden

    mv      a0, s1
    mv      a1, s4
    call    ed_line_end
    bltz    a0, .Levcs_err
    beqz    a1, .Levcs_hidden
    addi    s4, a0, 1
    j       .Levcs_row_loop

.Levcs_visible:
    li      a0, 1
    mv      a1, s2                          /* screen_row */
    mv      a2, s5                          /* screen_col */
    j       .Levcs_ret

.Levcs_hidden:
    li      a0, 0
.Levcs_err:
    li      a1, 0
    li      a2, 0

.Levcs_ret:
    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_view_cursor_screen, . - ed_view_cursor_screen


/* ============================================================================
 * ed_view_render_row(a0=tbuf, a1=line_start, a2=view_col, a3=cols, a4=out)
 *   -> a0=next_line_start (or <0 err), a1=has_next (0/1)
 * ============================================================================
 * Renders one logical line starting at `line_start` into `out[0..cols-1]` with
 * horizontal scroll `view_col`, single-cell special-character glyphs, and
 * space padding. Pass `out == 0` to compute `next_line_start` without writing.
 * ============================================================================ */
.section .text.ed_view_render_row, "ax", @progbits
.global ed_view_render_row
.type   ed_view_render_row, @function
ed_view_render_row:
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

    mv      s0, a0                          /* s0 = tbuf */
    mv      s1, a1                          /* s1 = line_start */
    mv      s2, a2                          /* s2 = view_col */
    mv      s3, a3                          /* s3 = cols */
    mv      s4, a4                          /* s4 = out ptr */

    /* Find line_end and has_nl */
    call    ed_line_end
    bltz    a0, .Levrr_err
    mv      s5, a0                          /* s5 = line_end */
    mv      s6, a1                          /* s6 = has_nl */

    beqz    s4, .Levrr_done                 /* out == NULL -> skip render */

    /* Compute visible slice: vis_pos & vis_len */
    sub     t0, s5, s1                      /* line_len */
    bgeu    s2, t0, .Levrr_no_vis
    add     s1, s1, s2                      /* s1 = vis_pos = line_start + view_col */
    sub     s7, t0, s2                      /* remaining on line */
    bleu    s7, s3, .Levrr_vis_ok
    mv      s7, s3                          /* clamp vis_len to cols */
    j       .Levrr_vis_ok

.Levrr_no_vis:
    li      s7, 0                           /* vis_len = 0 */

.Levrr_vis_ok:
    sub     s3, s3, s7                      /* s3 = pad_len = cols - vis_len */

    /* Stream s7 bytes via tbuf_peek_chunk and map to CP437 glyphs */
.Levrr_chunk:
    beqz    s7, .Levrr_pad
    mv      a0, s0
    mv      a1, s1
    call    tbuf_peek_chunk
    bltz    a0, .Levrr_err
    beqz    a0, .Levrr_pad                  /* defensive */

    /* n = min(chunk_len, s7) */
    bleu    a0, s7, .Levrr_n_ok
    mv      a0, s7
.Levrr_n_ok:
    mv      t0, a1                          /* src ptr */
    mv      t1, a0                          /* count */
    li      t4, 0x20                        /* ' ' */
    li      t5, 0x7E                        /* '~' */

.Levrr_byte_loop:
    lbu     t2, 0(t0)
    bltu    t2, t4, .Levrr_ctrl
    bgtu    t2, t5, .Levrr_nonprint
    j       .Levrr_emit

.Levrr_ctrl:
    li      t3, '\t'
    beq     t2, t3, .Levrr_tab
    li      t3, '\r'
    beq     t2, t3, .Levrr_cr
.Levrr_nonprint:
    li      t2, ED_GLYPH_NONPRINT
    j       .Levrr_emit
.Levrr_tab:
    li      t2, ED_GLYPH_TAB
    j       .Levrr_emit
.Levrr_cr:
    li      t2, ED_GLYPH_CR

.Levrr_emit:
    sb      t2, 0(s4)
    addi    s4, s4, 1
    addi    t0, t0, 1
    addi    t1, t1, -1
    bnez    t1, .Levrr_byte_loop

    add     s1, s1, a0
    sub     s7, s7, a0
    j       .Levrr_chunk

    /* Space-pad remaining s3 columns */
.Levrr_pad:
    beqz    s3, .Levrr_done
    li      t0, ' '
.Levrr_pad_loop:
    sb      t0, 0(s4)
    addi    s4, s4, 1
    addi    s3, s3, -1
    bnez    s3, .Levrr_pad_loop

.Levrr_done:
    add     a0, s5, s6                      /* next_line_start = line_end + has_nl */
    mv      a1, s6                          /* has_next */
    j       .Levrr_ret

.Levrr_err:
    li      a1, 0

.Levrr_ret:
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
.size ed_view_render_row, . - ed_view_render_row


/* ============================================================================
 * ed_view_sel_clear(a0=view) -> (void)
 * ============================================================================ */
.section .text.ed_view_sel_clear, "ax", @progbits
.global ed_view_sel_clear
.type   ed_view_sel_clear, @function
ed_view_sel_clear:
    li      t0, ED_SEL_NONE
    sw      t0, ED_VIEW_OFF_SEL_ANCHOR(a0)
    ret
.size ed_view_sel_clear, . - ed_view_sel_clear


/* ============================================================================
 * ed_view_sel_begin(a0=view) -> (void)
 * ============================================================================
 * Anchors a selection at `cur_pos` if no selection is currently anchored.
 * ============================================================================ */
.section .text.ed_view_sel_begin, "ax", @progbits
.global ed_view_sel_begin
.type   ed_view_sel_begin, @function
ed_view_sel_begin:
    lw      t0, ED_VIEW_OFF_SEL_ANCHOR(a0)
    li      t1, ED_SEL_NONE
    bne     t0, t1, 1f
    lw      t2, ED_VIEW_OFF_CUR_POS(a0)
    sw      t2, ED_VIEW_OFF_SEL_ANCHOR(a0)
1:
    ret
.size ed_view_sel_begin, . - ed_view_sel_begin


/* ============================================================================
 * ed_view_sel_range(a0=view) -> a0=has_sel (0/1), a1=sel_start, a2=sel_end
 * ============================================================================
 * Returns ordered selection range [sel_start, sel_end) if non-empty.
 * ============================================================================ */
.section .text.ed_view_sel_range, "ax", @progbits
.global ed_view_sel_range
.type   ed_view_sel_range, @function
ed_view_sel_range:
    lw      t0, ED_VIEW_OFF_SEL_ANCHOR(a0)
    li      t1, ED_SEL_NONE
    beq     t0, t1, .Levsr_none
    lw      t2, ED_VIEW_OFF_CUR_POS(a0)
    beq     t0, t2, .Levsr_none

    bltu    t0, t2, .Levsr_fwd
    mv      a1, t2                          /* cur < anchor */
    mv      a2, t0
    li      a0, 1
    ret

.Levsr_fwd:
    mv      a1, t0                          /* anchor < cur */
    mv      a2, t2
    li      a0, 1
    ret

.Levsr_none:
    li      a0, 0
    li      a1, 0
    li      a2, 0
    ret
.size ed_view_sel_range, . - ed_view_sel_range


/* ============================================================================
 * ed_view_render_row_sel(a0=view, a1=line_start, a2=out_chars, a3=out_attr)
 *   -> a0=next_line_start (or <0 err), a1=has_next (0/1)
 * ============================================================================
 * Renders one logical line into `out_chars[0..cols-1]` via `ed_view_render_row`
 * and populates `out_attr[0..cols-1]` with 0 (NORMAL) or 1 (REVERSE) for any
 * byte offset in [line_start, line_end + has_nl) that falls inside the active
 * selection [sel_start, sel_end).
 * ============================================================================ */
.section .text.ed_view_render_row_sel, "ax", @progbits
.global ed_view_render_row_sel
.type   ed_view_render_row_sel, @function
ed_view_render_row_sel:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)
    sw      s6, 16(sp)

    mv      s0, a0                          /* s0 = view */
    mv      s1, a1                          /* s1 = line_start */
    mv      s2, a3                          /* s2 = out_attr */

    /* 1. Render characters via ed_view_render_row */
    mv      a4, a2                          /* out_chars */
    lw      a0, ED_VIEW_OFF_TBUF(s0)
    /* a1 already = line_start */
    lw      a2, ED_VIEW_OFF_VIEW_COL(s0)
    lw      a3, ED_VIEW_OFF_COLS(s0)
    call    ed_view_render_row
    bltz    a0, .Levrrs_ret
    mv      s3, a0                          /* s3 = next_line_start (= line_end + has_nl) */
    mv      s4, a1                          /* s4 = has_next */

    beqz    s2, .Levrrs_done                /* out_attr == NULL -> skip */

    /* 2. Query active selection */
    mv      a0, s0
    call    ed_view_sel_range               /* a0=has_sel, a1=sel_start, a2=sel_end */
    lw      t0, ED_VIEW_OFF_COLS(s0)        /* t0 = cols */
    beqz    a0, .Levrrs_fill_norm

    /* Clamp selection interval to this row's byte span [line_start, next_line_start)
     * and horizontal window [row_vis_start, row_vis_start + cols). */
    lw      t1, ED_VIEW_OFF_VIEW_COL(s0)
    add     t2, s1, t1                      /* t2 = byte_pos at screen col 0 */
    li      t3, 0                           /* t3 = col index (0..cols-1) */

.Levrrs_attr_loop:
    bgeu    t3, t0, .Levrrs_done
    li      t4, 0                           /* default NORMAL */
    bgeu    t2, s3, .Levrrs_store_attr      /* past line_end + has_nl -> NORMAL */
    bltu    t2, a1, .Levrrs_store_attr      /* before sel_start -> NORMAL */
    bgeu    t2, a2, .Levrrs_store_attr      /* at/after sel_end -> NORMAL */
    li      t4, 1                           /* REVERSE */
.Levrrs_store_attr:
    add     t5, s2, t3
    sb      t4, 0(t5)
    addi    t2, t2, 1
    addi    t3, t3, 1
    j       .Levrrs_attr_loop

.Levrrs_fill_norm:
    li      t3, 0
.Levrrs_norm_loop:
    bgeu    t3, t0, .Levrrs_done
    add     t5, s2, t3
    sb      zero, 0(t5)
    addi    t3, t3, 1
    j       .Levrrs_norm_loop

.Levrrs_done:
    mv      a0, s3
    mv      a1, s4

.Levrrs_ret:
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
.size ed_view_render_row_sel, . - ed_view_render_row_sel


/* ============================================================================
 * _ed_match_at(a0=tbuf, a1=pos, a2=pat, a3=pat_len, a4=ci) -> a0=1/0 or <0 err
 * ============================================================================
 * Internal helper: checks whether tbuf[pos .. pos+pat_len) matches pat[0..pat_len).
 * Streams via `tbuf_peek_chunk` so cross-gap and paged backends work cleanly.
 * ============================================================================ */
.section .text._ed_match_at, "ax", @progbits
.type   _ed_match_at, @function
_ed_match_at:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)

    mv      s0, a0                          /* s0 = tbuf */
    mv      s1, a1                          /* s1 = cur pos */
    mv      s2, a2                          /* s2 = cur pat ptr */
    mv      s3, a3                          /* s3 = remaining len */
    mv      s4, a4                          /* s4 = case_insens */

.Lema_chunk:
    beqz    s3, .Lema_yes
    mv      a0, s0
    mv      a1, s1
    call    tbuf_peek_chunk
    bltz    a0, .Lema_ret                   /* propagate <0 error */
    beqz    a0, .Lema_no

    bleu    a0, s3, .Lema_n_ok
    mv      a0, s3
.Lema_n_ok:
    mv      t0, a1                          /* chunk ptr */
    mv      t1, a0                          /* count */
    li      t5, 'A'
    li      t6, 'Z'
.Lema_cmp:
    lbu     t2, 0(t0)
    lbu     t3, 0(s2)
    beq     t2, t3, .Lema_next_byte
    beqz    s4, .Lema_no
    /* Case-insensitive ASCII fold: 'A'..'Z' -> 'a'..'z' */
    bltu    t2, t5, 1f
    bgtu    t2, t6, 1f
    addi    t2, t2, 32
1:
    bltu    t3, t5, 2f
    bgtu    t3, t6, 2f
    addi    t3, t3, 32
2:
    bne     t2, t3, .Lema_no

.Lema_next_byte:
    addi    t0, t0, 1
    addi    s2, s2, 1
    addi    t1, t1, -1
    bnez    t1, .Lema_cmp

    add     s1, s1, a0
    sub     s3, s3, a0
    j       .Lema_chunk

.Lema_yes:
    li      a0, 1
    j       .Lema_ret
.Lema_no:
    li      a0, 0

.Lema_ret:
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _ed_match_at, . - _ed_match_at


/* ============================================================================
 * ed_find_forward(a0=tbuf, a1=start_pos, a2=pat, a3=pat_len, a4=ci)
 *   -> a0=match_pos (>=0), ERR_EMPTY (-3), or <0 err
 * ============================================================================
 * Scans forward from `start_pos` for the first occurrence of `pat[0..pat_len)`.
 * Uses `tbuf_peek_chunk` to scan for `pat[0]` at full speed before verifying
 * the full pattern via `_ed_match_at`.
 * ============================================================================ */
.section .text.ed_find_forward, "ax", @progbits
.global ed_find_forward
.type   ed_find_forward, @function
ed_find_forward:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)
    sw      s6, 16(sp)

    beqz    a3, .Leff_invalid
    beqz    a2, .Leff_invalid

    mv      s0, a0                          /* s0 = tbuf */
    mv      s1, a1                          /* s1 = scan pos */
    mv      s2, a2                          /* s2 = pat */
    mv      s3, a3                          /* s3 = pat_len */
    mv      s4, a4                          /* s4 = case_insens */

    mv      a0, s0
    call    tbuf_len
    bltu    a0, s3, .Leff_not_found
    sub     s5, a0, s3                      /* s5 = last_valid_start (inclusive) */
    bgtu    s1, s5, .Leff_not_found

    /* Pre-fold pat[0] for fast first-byte screening */
    lbu     s6, 0(s2)
    beqz    s4, .Leff_chunk
    li      t0, 'A'
    li      t1, 'Z'
    bltu    s6, t0, .Leff_chunk
    bgtu    s6, t1, .Leff_chunk
    addi    s6, s6, 32

.Leff_chunk:
    bgtu    s1, s5, .Leff_not_found
    mv      a0, s0
    mv      a1, s1
    call    tbuf_peek_chunk
    bltz    a0, .Leff_ret                   /* propagate <0 error */
    beqz    a0, .Leff_not_found

    /* Clamp chunk scan to (s5 - s1 + 1) candidate starts */
    sub     t0, s5, s1
    addi    t0, t0, 1
    bleu    a0, t0, .Leff_n_ok
    mv      a0, t0
.Leff_n_ok:
    mv      t1, a1                          /* chunk ptr */
    add     t2, a1, a0                      /* chunk end */
    li      t4, 'A'
    li      t5, 'Z'
.Leff_scan:
    bgeu    t1, t2, .Leff_next_chunk
    lbu     t3, 0(t1)
    beqz    s4, 1f
    bltu    t3, t4, 1f
    bgtu    t3, t5, 1f
    addi    t3, t3, 32
1:
    beq     t3, s6, .Leff_candidate
    addi    t1, t1, 1
    j       .Leff_scan

.Leff_candidate:
    sub     t0, t1, a1                      /* offset in chunk */
    add     s1, s1, t0                      /* candidate pos */
    li      t0, 1
    beq     s3, t0, .Leff_found             /* 1-byte pattern already matched! */

    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    mv      a4, s4
    call    _ed_match_at
    bltz    a0, .Leff_ret
    bnez    a0, .Leff_found

    addi    s1, s1, 1
    j       .Leff_chunk                     /* resume from s1 + 1 */

.Leff_next_chunk:
    add     s1, s1, a0
    j       .Leff_chunk

.Leff_found:
    mv      a0, s1
    j       .Leff_ret

.Leff_not_found:
    li      a0, ERR_EMPTY
    j       .Leff_ret

.Leff_invalid:
    li      a0, ERR_INVALID_ARG

.Leff_ret:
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
.size ed_find_forward, . - ed_find_forward


/* ============================================================================
 * ed_find_backward(a0=tbuf, a1=max_pos, a2=pat, a3=pat_len, a4=ci)
 *   -> a0=match_pos (>=0), ERR_EMPTY (-3), or <0 err
 * ============================================================================
 * Searches backwards from `min(max_pos, doc_len - pat_len)` down to 0 for the
 * nearest occurrence of `pat[0..pat_len)`.
 * ============================================================================ */
.section .text.ed_find_backward, "ax", @progbits
.global ed_find_backward
.type   ed_find_backward, @function
ed_find_backward:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)

    beqz    a3, .Lefb_invalid
    beqz    a2, .Lefb_invalid

    mv      s0, a0                          /* s0 = tbuf */
    mv      s1, a1                          /* s1 = max_pos */
    mv      s2, a2                          /* s2 = pat */
    mv      s3, a3                          /* s3 = pat_len */
    mv      s4, a4                          /* s4 = case_insens */

    mv      a0, s0
    call    tbuf_len
    bltu    a0, s3, .Lefb_not_found
    sub     t0, a0, s3                      /* last_valid_start */
    bleu    s1, t0, 1f
    mv      s1, t0                          /* clamp max_pos to last_valid_start */
1:
    /* Pre-fold pat[0] */
    lbu     s5, 0(s2)
    beqz    s4, .Lefb_loop
    li      t0, 'A'
    li      t1, 'Z'
    bltu    s5, t0, .Lefb_loop
    bgtu    s5, t1, .Lefb_loop
    addi    s5, s5, 32

.Lefb_loop:
    mv      a0, s0
    mv      a1, s1
    call    tbuf_byte_at
    bltz    a0, .Lefb_ret
    beqz    s4, 2f
    li      t0, 'A'
    li      t1, 'Z'
    bltu    a0, t0, 2f
    bgtu    a0, t1, 2f
    addi    a0, a0, 32
2:
    bne     a0, s5, .Lefb_dec
    li      t0, 1
    beq     s3, t0, .Lefb_found

    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    mv      a4, s4
    call    _ed_match_at
    bltz    a0, .Lefb_ret
    bnez    a0, .Lefb_found

.Lefb_dec:
    beqz    s1, .Lefb_not_found
    addi    s1, s1, -1
    j       .Lefb_loop

.Lefb_found:
    mv      a0, s1
    j       .Lefb_ret

.Lefb_not_found:
    li      a0, ERR_EMPTY
    j       .Lefb_ret

.Lefb_invalid:
    li      a0, ERR_INVALID_ARG

.Lefb_ret:
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size ed_find_backward, . - ed_find_backward
