/*
 * ============================================================================
 * Oasis32 `page` Utility — Pure Visual-Row Layout & Status-Bar Core
 * ============================================================================
 * Zero OAFS, BIOS, or VRAM dependencies; zero `.bss` state. Designed for
 * standalone Tier 1 RAM-only unit testing in `disks/test_suite`.
 *
 * Exports:
 *   - page_render_row(a0=buf, a1=buf_len, a2=row_start, a3=mode,
 *                     a4=hscroll, a5=out_row80) -> a0=next_row_offset
 *   - page_prev_row(a0=buf, a1=buf_len, a2=row_start, a3=mode)
 *                     -> a0=prev_row_offset
 *   - page_format_status(a0=out_row80, a1=filename_cstr,
 *                        a2=shown_bytes, a3=total_bytes) -> (void)
 *
 * Calling Convention (RISC-V ILP32):
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 * ============================================================================
 */

#include "page_layout.h"

/* ============================================================================
 * page_render_row
 * ============================================================================
 * Computes one visual row starting at `row_start` inside `[buf, buf + buf_len)`
 * according to `mode` (`PAGE_MODE_TRUNCATE`, `PAGE_MODE_WRAP`, or
 * `PAGE_MODE_WORDWRAP`), optionally rendering 80 space-padded CP437 bytes into
 * `out_row80` (pass `out_row80 == 0` to compute the row break only).
 *
 * Invariants:
 *   - If `row_start < buf_len`, always makes strict forward progress:
 *     `row_start < next_row_offset <= buf_len`.
 *   - If `row_start >= buf_len`, returns `buf_len` (and space-fills `out_row80`
 *     if non-NULL).
 *   - In WRAP/WORDWRAP modes, an immediately following '\n' at column 80 is
 *     consumed so 80-column lines do not produce spurious blank rows.
 *   - Glyph mapping: '\t' -> PAGE_GLYPH_TAB, '\r' -> PAGE_GLYPH_CR,
 *     0x20..0x7E -> verbatim, other bytes -> PAGE_GLYPH_NONPRINT.
 * ---------------------------------------------------------------------------- */
.section .text.page_render_row, "ax", @progbits
.global page_render_row
.type   page_render_row, @function
page_render_row:
    addi    sp, sp, -16
    sw      s0, 12(sp)
    sw      s1, 8(sp)
    sw      s2, 4(sp)

    /* EOF or past-end guard */
    bgeu    a2, a1, .Lprr_eof

    li      t0, PAGE_MODE_TRUNCATE
    beq     a3, t0, .Lprr_truncate
    li      t0, PAGE_MODE_WRAP
    beq     a3, t0, .Lprr_wrap
    j       .Lprr_wordwrap

/* --- EOF: space-fill output if requested and return buf_len --- */
.Lprr_eof:
    mv      s1, a1                          /* next_row = buf_len */
    mv      s0, a1                          /* vis_start = buf_len */
    li      s2, 0                           /* vis_len = 0 */
    j       .Lprr_emit

/* --- Mode 0: TRUNCATE (single visual row per logical line + hscroll) --- */
.Lprr_truncate:
    mv      t0, a2                          /* i = row_start */
    li      t2, '\n'
.Lprr_trunc_scan:
    bgeu    t0, a1, .Lprr_trunc_eol
    add     t1, a0, t0
    lbu     t3, 0(t1)
    beq     t3, t2, .Lprr_trunc_nl
    addi    t0, t0, 1
    j       .Lprr_trunc_scan

.Lprr_trunc_nl:
    addi    s1, t0, 1                       /* next_row = nl_pos + 1 */
    j       .Lprr_trunc_slice

.Lprr_trunc_eol:
    mv      s1, t0                          /* next_row = buf_len */

.Lprr_trunc_slice:
    /* Logical line length = t0 - row_start; apply hscroll (a4) without wrap */
    sub     t1, t0, a2                      /* line_len */
    bgeu    a4, t1, .Lprr_trunc_blank
    add     s0, a2, a4                      /* vis_start = row_start + hscroll */
    sub     s2, t1, a4                      /* remaining = line_len - hscroll */
    li      t2, PAGE_COLS
    bleu    s2, t2, .Lprr_emit
    mv      s2, t2                          /* clamp vis_len to 80 */
    j       .Lprr_emit

.Lprr_trunc_blank:
    mv      s0, t0
    li      s2, 0
    j       .Lprr_emit

/* --- Mode 1: WRAP (hard-wrap at column 80) --- */
.Lprr_wrap:
    mv      t0, a2                          /* i = row_start */
    li      t1, 0                           /* c = 0 */
    li      t2, PAGE_COLS
    li      t3, '\n'
.Lprr_wrap_loop:
    bgeu    t1, t2, .Lprr_wrap_done
    bgeu    t0, a1, .Lprr_wrap_done
    add     t4, a0, t0
    lbu     t5, 0(t4)
    beq     t5, t3, .Lprr_wrap_done
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       .Lprr_wrap_loop

.Lprr_wrap_done:
    mv      s0, a2                          /* vis_start = row_start */
    mv      s2, t1                          /* vis_len = c (0..80) */
    mv      s1, t0                          /* next_row = i */
    /* Consume immediately following '\n' (including after an exact 80-col row) */
    bgeu    t0, a1, .Lprr_emit
    add     t4, a0, t0
    lbu     t5, 0(t4)
    bne     t5, t3, .Lprr_emit
    addi    s1, t0, 1
    j       .Lprr_emit

/* --- Mode 2: WORDWRAP (wrap on space/tab at column 80; fallback hard-wrap) --- */
.Lprr_wordwrap:
    mv      t0, a2                          /* i = row_start */
    li      t1, 0                           /* c = 0 */
    li      t2, -1                          /* last_ws = -1 (none) */
    li      t3, PAGE_COLS
.Lprr_ww_loop:
    bgeu    t1, t3, .Lprr_ww_full
    bgeu    t0, a1, .Lprr_ww_eof
    add     t4, a0, t0
    lbu     t5, 0(t4)
    li      t6, '\n'
    beq     t5, t6, .Lprr_ww_nl
    li      t6, ' '
    beq     t5, t6, .Lprr_ww_ws
    li      t6, '\t'
    bne     t5, t6, .Lprr_ww_next
.Lprr_ww_ws:
    mv      t2, t1                          /* record whitespace offset c */
.Lprr_ww_next:
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       .Lprr_ww_loop

.Lprr_ww_nl:
    mv      s0, a2
    mv      s2, t1
    addi    s1, t0, 1                       /* consume '\n' */
    j       .Lprr_emit

.Lprr_ww_eof:
    mv      s0, a2
    mv      s2, t1
    mv      s1, t0
    j       .Lprr_emit

.Lprr_ww_full:
    /* Scanned 80 bytes without '\n'; inspect byte at row_start + 80 if in bounds */
    mv      s0, a2
    bgeu    t0, a1, .Lprr_ww_hard           /* exact EOF at col 80 */
    add     t4, a0, t0
    lbu     t5, 0(t4)
    li      t6, '\n'
    beq     t5, t6, .Lprr_ww_consume80
    li      t6, ' '
    beq     t5, t6, .Lprr_ww_consume80
    li      t6, '\t'
    beq     t5, t6, .Lprr_ww_consume80

    /* Next char continues a word: break after last_ws if any, else hard-wrap */
    bltz    t2, .Lprr_ww_hard
    addi    s2, t2, 1                       /* vis_len = last_ws + 1 (1..80) */
    add     s1, a2, s2                      /* next_row = row_start + last_ws + 1 */
    j       .Lprr_emit

.Lprr_ww_consume80:
    li      s2, PAGE_COLS
    addi    s1, t0, 1                       /* consume '\n' or boundary space/tab */
    j       .Lprr_emit

.Lprr_ww_hard:
    li      s2, PAGE_COLS
    mv      s1, t0                          /* next_row = row_start + 80 */

/* --- Shared output emission (maps `s2` bytes from `a0 + s0`, space-pads to 80) --- */
.Lprr_emit:
    beqz    a5, .Lprr_ret                   /* NULL out_row80 -> break-only mode */

    li      t0, 0                           /* col = 0 */
    add     t1, a0, s0                      /* src = buf + vis_start */
.Lprr_copy_loop:
    bgeu    t0, s2, .Lprr_pad_loop
    lbu     t2, 0(t1)
    li      t3, '\t'
    beq     t2, t3, .Lprr_g_tab
    li      t3, '\r'
    beq     t2, t3, .Lprr_g_cr
    li      t3, 0x20
    bltu    t2, t3, .Lprr_g_nonprint
    li      t3, 0x7E
    bgtu    t2, t3, .Lprr_g_nonprint
    j       .Lprr_store_glyph
.Lprr_g_tab:
    li      t2, PAGE_GLYPH_TAB
    j       .Lprr_store_glyph
.Lprr_g_cr:
    li      t2, PAGE_GLYPH_CR
    j       .Lprr_store_glyph
.Lprr_g_nonprint:
    li      t2, PAGE_GLYPH_NONPRINT
.Lprr_store_glyph:
    add     t3, a5, t0
    sb      t2, 0(t3)
    addi    t1, t1, 1
    addi    t0, t0, 1
    j       .Lprr_copy_loop

.Lprr_pad_loop:
    li      t3, PAGE_COLS
    li      t2, ' '
.Lprr_pad_next:
    bgeu    t0, t3, .Lprr_ret
    add     t4, a5, t0
    sb      t2, 0(t4)
    addi    t0, t0, 1
    j       .Lprr_pad_next

.Lprr_ret:
    mv      a0, s1                          /* return next_row_offset */
    lw      s2, 4(sp)
    lw      s1, 8(sp)
    lw      s0, 12(sp)
    addi    sp, sp, 16
    ret
.size page_render_row, . - page_render_row


/* ============================================================================
 * page_prev_row
 * ============================================================================
 * Given `row_start` inside `[buf, buf + buf_len)`, finds the exact starting
 * byte offset of the immediately preceding visual row in `mode`.
 *
 * Strategy:
 *   1. Scan backward from `p = row_start - 1` until `p == 0` or `buf[p - 1] == '\n'`,
 *      locating the start of the logical line containing the previous row.
 *   2. Step forward with `page_render_row(..., out_row80 = NULL)` until
 *      `next_row >= row_start`; the last `cur` before reaching `row_start` is
 *      the exact previous visual row.
 *
 * Arguments:
 *   a0 = buf
 *   a1 = buf_len
 *   a2 = row_start
 *   a3 = mode
 * Returns:
 *   a0 = prev_row_offset (0 if `row_start == 0`)
 * ---------------------------------------------------------------------------- */
.section .text.page_prev_row, "ax", @progbits
.global page_prev_row
.type   page_prev_row, @function
page_prev_row:
    beqz    a2, .Lppr_zero

    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)

    mv      s0, a0                          /* s0 = buf */
    mv      s1, a1                          /* s1 = buf_len */
    mv      s2, a2                          /* s2 = row_start */
    bleu    s2, s1, 1f
    mv      s2, s1                          /* clamp row_start <= buf_len */
1:
    mv      s3, a3                          /* s3 = mode */

    beqz    s2, .Lppr_ret_zero

    /* 1. Scan backward from p = row_start - 1 to start of logical line */
    addi    t0, s2, -1
    li      t3, '\n'
.Lppr_scan:
    beqz    t0, .Lppr_scan_done
    add     t1, s0, t0
    lbu     t2, -1(t1)
    beq     t2, t3, .Lppr_scan_done
    addi    t0, t0, -1
    j       .Lppr_scan

.Lppr_scan_done:
    mv      s4, t0                          /* s4 = cur (logical line start) */

    /* 2. Step forward with page_render_row until next >= row_start */
.Lppr_fwd:
    mv      a0, s0
    mv      a1, s1
    mv      a2, s4
    mv      a3, s3
    li      a4, 0
    li      a5, 0                           /* out_row80 = NULL */
    call    page_render_row
    bgeu    a0, s2, .Lppr_found
    mv      s4, a0
    j       .Lppr_fwd

.Lppr_found:
    mv      a0, s4
    j       .Lppr_done

.Lppr_ret_zero:
    li      a0, 0

.Lppr_done:
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

.Lppr_zero:
    li      a0, 0
    ret
.size page_prev_row, . - page_prev_row


/* ============================================================================
 * Private Local Helper: .Lfmt_u32_dec
 * ============================================================================
 * Appends unsigned decimal representation of `a0` to `a1` (no NUL written).
 * Returns updated pointer in `a0`. Pure leaf; uses RV32M `divu`/`remu`.
 * ---------------------------------------------------------------------------- */
.section .text.page_format_status, "ax", @progbits
.type   .Lfmt_u32_dec, @function
.Lfmt_u32_dec:
    mv      t0, a0                          /* val */
    mv      t1, a1                          /* start_dst */
    mv      t2, a1                          /* cur_dst */
    li      t3, 10
.Lfud_loop:
    remu    t4, t0, t3
    divu    t0, t0, t3
    addi    t4, t4, '0'
    sb      t4, 0(t2)
    addi    t2, t2, 1
    bnez    t0, .Lfud_loop

    /* Reverse digits in [t1, t2) in place */
    mv      a0, t2                          /* return end_dst */
    addi    t2, t2, -1
.Lfud_rev:
    bgeu    t1, t2, .Lfud_done
    lbu     t3, 0(t1)
    lbu     t4, 0(t2)
    sb      t4, 0(t1)
    sb      t3, 0(t2)
    addi    t1, t1, 1
    addi    t2, t2, -1
    j       .Lfud_rev
.Lfud_done:
    ret


/* ============================================================================
 * page_format_status
 * ============================================================================
 * Formats an exact 80-byte status bar (no NUL terminator):
 *   " <filename>   ...   <N> of <M>, <Q>% "
 *
 * - If `total_bytes == 0` or `shown_bytes >= total_bytes`, Q = 100.
 * - Otherwise computes overflow-safe `(shown_bytes * 100) / total_bytes`
 *   (scaling both right while `total_bytes >= 0x02000000` so `* 100` never
 *   overflows 32-bit unsigned).
 * - If `filename_cstr` exceeds the space available before the right-aligned
 *   stats (leaving >= 2 spaces between them), left-truncates with `"..."`.
 *
 * Arguments:
 *   a0 = out_row80     (80-byte destination buffer)
 *   a1 = filename_cstr (NUL-terminated string, or 0 for blank)
 *   a2 = shown_bytes   (last visible byte position, N)
 *   a3 = total_bytes   (total file size, M)
 * ---------------------------------------------------------------------------- */
.global page_format_status
.type   page_format_status, @function
page_format_status:
    /* Stack layout (64 B, 16-byte aligned):
     *   0..39  : 40-byte scratch buffer for right-side stats ("N of M, Q%")
     *   40..63 : saved s0-s4, ra
     */
    addi    sp, sp, -64
    sw      ra, 60(sp)
    sw      s0, 56(sp)
    sw      s1, 52(sp)
    sw      s2, 48(sp)
    sw      s3, 44(sp)
    sw      s4, 40(sp)

    mv      s0, a0                          /* s0 = out_row80 */
    mv      s1, a1                          /* s1 = filename_cstr */
    mv      s2, a2                          /* s2 = shown_bytes */
    mv      s3, a3                          /* s3 = total_bytes */

    /* 1. Space-fill out_row80[0..79] */
    li      t0, 0
    li      t1, PAGE_COLS
    li      t2, ' '
.Lpfs_fill:
    bgeu    t0, t1, .Lpfs_pct
    add     t3, s0, t0
    sb      t2, 0(t3)
    addi    t0, t0, 1
    j       .Lpfs_fill

    /* 2. Compute overflow-safe percentage Q in s4 (0..100) */
.Lpfs_pct:
    beqz    s3, .Lpfs_pct_100
    bgeu    s2, s3, .Lpfs_pct_100
    mv      t0, s2                          /* num = shown_bytes */
    mv      t1, s3                          /* den = total_bytes */
    li      t2, 0x02000000                  /* 33,554,432 -> *100 < 2^32 */
.Lpfs_scale:
    bltu    t1, t2, .Lpfs_div
    srli    t0, t0, 1
    srli    t1, t1, 1
    j       .Lpfs_scale
.Lpfs_div:
    li      t2, 100
    mul     t0, t0, t2
    divu    s4, t0, t1
    j       .Lpfs_build_stats

.Lpfs_pct_100:
    li      s4, 100

    /* 3. Build "<N> of <M>, <Q>%" into sp[0..] */
.Lpfs_build_stats:
    mv      a0, s2
    mv      a1, sp
    call    .Lfmt_u32_dec                   /* a0 = p after N */
    li      t0, ' '
    sb      t0, 0(a0)
    li      t0, 'o'
    sb      t0, 1(a0)
    li      t0, 'f'
    sb      t0, 2(a0)
    li      t0, ' '
    sb      t0, 3(a0)
    addi    a1, a0, 4

    mv      a0, s3
    call    .Lfmt_u32_dec                   /* a0 = p after M */
    li      t0, ','
    sb      t0, 0(a0)
    li      t0, ' '
    sb      t0, 1(a0)
    addi    a1, a0, 2

    mv      a0, s4
    call    .Lfmt_u32_dec                   /* a0 = p after Q */
    li      t0, '%'
    sb      t0, 0(a0)
    addi    a0, a0, 1

    sub     t0, a0, sp                      /* t0 = stats_len (<= 30) */
    li      t1, PAGE_COLS - 1               /* 79 (leave 1 trailing space) */
    sub     t1, t1, t0                      /* t1 = stats_col */

    /* Copy stats into out_row80[stats_col .. 78] */
    li      t2, 0
.Lpfs_cp_stats:
    bgeu    t2, t0, .Lpfs_name
    add     t3, sp, t2
    lbu     t4, 0(t3)
    add     t3, s0, t1
    add     t3, t3, t2
    sb      t4, 0(t3)
    addi    t2, t2, 1
    j       .Lpfs_cp_stats

    /* 4. Copy filename verbatim into out_row80[1 .. stats_col - 3],
     *    left-truncating with "..." if longer than max_name. */
.Lpfs_name:
    beqz    s1, .Lpfs_done
    addi    t2, t1, -3                      /* max_name = stats_col - 3 (>= 46) */

    /* Measure filename length */
    li      t3, 0
.Lpfs_nlen:
    add     t4, s1, t3
    lbu     t5, 0(t4)
    beqz    t5, .Lpfs_nlen_done
    addi    t3, t3, 1
    j       .Lpfs_nlen

.Lpfs_nlen_done:
    bgtu    t3, t2, .Lpfs_trunc_name

    /* Fits verbatim at out_row80[1 .. name_len] */
    li      t4, 0
.Lpfs_cp_name:
    bgeu    t4, t3, .Lpfs_done
    add     t5, s1, t4
    lbu     t6, 0(t5)
    add     t5, s0, t4
    sb      t6, 1(t5)
    addi    t4, t4, 1
    j       .Lpfs_cp_name

.Lpfs_trunc_name:
    /* Write "..." at out_row80[1..3], then tail (max_name - 3) bytes */
    li      t4, '.'
    sb      t4, 1(s0)
    sb      t4, 2(s0)
    sb      t4, 3(s0)
    addi    t2, t2, -3                      /* tail_len = max_name - 3 */
    sub     t5, t3, t2                      /* src_off = name_len - tail_len */
    add     t5, s1, t5                      /* src_ptr */
    li      t4, 0
.Lpfs_cp_tail:
    bgeu    t4, t2, .Lpfs_done
    add     t6, t5, t4
    lbu     t0, 0(t6)
    add     t6, s0, t4
    sb      t0, 4(t6)
    addi    t4, t4, 1
    j       .Lpfs_cp_tail

.Lpfs_done:
    lw      s4, 40(sp)
    lw      s3, 44(sp)
    lw      s2, 48(sp)
    lw      s1, 52(sp)
    lw      s0, 56(sp)
    lw      ra, 60(sp)
    addi    sp, sp, 64
    ret
.size page_format_status, . - page_format_status
