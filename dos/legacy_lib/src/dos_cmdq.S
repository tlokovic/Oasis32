/*
 * ============================================================================
 * Oasis32 DOS — Pure Command Queue Line Popper (`dos_cmdq_pop_line`)
 * ============================================================================
 * Pure leaf helper with zero OAFS/BIOS dependencies so it can be unit-tested
 * directly in Tier 1 RAM-only tests (`lib/dos/src/dos_util_test.S`).
 *
 * Scans a raw byte buffer representing `/tmp/cmdqueue`, skips leading blank or
 * whitespace-only lines, strips trailing '\r' (CRLF tolerant), and copies the
 * first non-empty command line into `out_cmd` (NUL-terminated).
 * ============================================================================
 */

#include "dos_util.h"

/* ----------------------------------------------------------------------------
 * dos_cmdq_pop_line(a0 = buf, a1 = len, a2 = out_cmd, a3 = out_cap)
 *
 * Arguments:
 *   a0 = buf     (pointer to queue bytes)
 *   a1 = len     (byte count in buf)
 *   a2 = out_cmd (destination buffer for NUL-terminated command line)
 *   a3 = out_cap (capacity of out_cmd including NUL; e.g. 128 -> max 127 chars)
 *
 * Returns:
 *   a0 =  1  if a non-empty command line was copied to out_cmd
 *         0  if buf is empty or contains only blank/whitespace lines
 *        -1  if the first non-empty line exceeds out_cap - 1 bytes
 *   a1 = next_off (byte offset in buf immediately after the consumed line)
 *
 * Pure leaf: clobbers a0-a1, t0-t6; preserves sp, ra, s0-s11.
 * ---------------------------------------------------------------------------- */
.section .text.dos_cmdq_pop_line, "ax", @progbits
.global dos_cmdq_pop_line
.type   dos_cmdq_pop_line, @function
dos_cmdq_pop_line:
    li      t0, 0                           /* t0 = pos */

.Lcq_line_loop:
    bgeu    t0, a1, .Lcq_empty

    /* 1. Find line_end (first '\n' or len) and next_off */
    mv      t1, t0                          /* t1 = line_end */
    li      t2, '\n'
.Lcq_find_nl:
    bgeu    t1, a1, .Lcq_no_nl
    add     t3, a0, t1
    lbu     t4, 0(t3)
    beq     t4, t2, .Lcq_found_nl
    addi    t1, t1, 1
    j       .Lcq_find_nl

.Lcq_found_nl:
    addi    t5, t1, 1                       /* t5 = next_off = line_end + 1 */
    j       .Lcq_strip_cr

.Lcq_no_nl:
    mv      t5, t1                          /* t5 = next_off = len */

.Lcq_strip_cr:
    /* Strip single trailing '\r' if present */
    bleu    t1, t0, .Lcq_check_ws
    add     t3, a0, t1
    lbu     t4, -1(t3)
    li      t2, '\r'
    bne     t4, t2, .Lcq_check_ws
    addi    t1, t1, -1

.Lcq_check_ws:
    /* Check if [t0, t1) contains at least one non-space/non-tab byte */
    mv      t2, t0
.Lcq_ws_loop:
    bgeu    t2, t1, .Lcq_skip_blank
    add     t3, a0, t2
    lbu     t4, 0(t3)
    li      t6, ' '
    beq     t4, t6, .Lcq_ws_next
    li      t6, '\t'
    bne     t4, t6, .Lcq_have_line
.Lcq_ws_next:
    addi    t2, t2, 1
    j       .Lcq_ws_loop

.Lcq_skip_blank:
    mv      t0, t5                          /* pos = next_off */
    j       .Lcq_line_loop

.Lcq_have_line:
    /* Non-empty line at [t0, t1): verify length <= out_cap - 1 */
    sub     t2, t1, t0                      /* t2 = line_len */
    beqz    a3, .Lcq_too_long
    bgeu    t2, a3, .Lcq_too_long

    /* Copy [t0, t1) to out_cmd[0..line_len-1] and NUL-terminate */
    li      t3, 0
.Lcq_copy:
    bgeu    t3, t2, .Lcq_copy_done
    add     t4, a0, t0
    add     t4, t4, t3
    lbu     t6, 0(t4)
    add     t4, a2, t3
    sb      t6, 0(t4)
    addi    t3, t3, 1
    j       .Lcq_copy

.Lcq_copy_done:
    add     t4, a2, t2
    sb      zero, 0(t4)
    li      a0, DOS_CMDQ_POP_OK
    mv      a1, t5
    ret

.Lcq_too_long:
    beqz    a3, 1f
    sb      zero, 0(a2)
1:
    li      a0, DOS_CMDQ_POP_TOO_LONG
    mv      a1, t5
    ret

.Lcq_empty:
    beqz    a3, 2f
    sb      zero, 0(a2)
2:
    li      a0, DOS_CMDQ_POP_EMPTY
    mv      a1, a1                          /* next_off = len */
    ret
.size dos_cmdq_pop_line, . - dos_cmdq_pop_line

/* ----------------------------------------------------------------------------
 * dos_cmdq_split_semi(a0 = cmd_cstr, a1 = out_buf, a2 = out_cap)
 *
 * Arguments:
 *   a0 = cmd_cstr (NUL-terminated interactive command line)
 *   a1 = out_buf  (destination buffer for '\n'-terminated queue lines)
 *   a2 = out_cap  (capacity of out_buf in bytes)
 *
 * Returns:
 *   a0 = DOS_CMDQ_SPLIT_SINGLE   (0)  if no unquoted ';' is present
 *        DOS_CMDQ_SPLIT_EMPTY    (1)  if unquoted ';' present, all segments blank
 *        DOS_CMDQ_SPLIT_MULTI    (2)  if >= 1 non-empty '\n'-terminated line written
 *        DOS_CMDQ_SPLIT_TOO_LONG (-1) if output exceeds out_cap
 *   a1 = out_len (bytes written to out_buf when a0 == MULTI, else 0)
 *
 * Pure leaf: clobbers a0-a1, t0-t6; preserves sp, ra, s0-s11.
 * ---------------------------------------------------------------------------- */
.section .text.dos_cmdq_split_semi, "ax", @progbits
.global dos_cmdq_split_semi
.type   dos_cmdq_split_semi, @function
dos_cmdq_split_semi:
    /* Pass 1: check whether any unquoted ';' exists */
    mv      t0, a0                          /* t0 = cursor */
    li      t1, 0                           /* t1 = in_quote (0/1) */
.Lcs_scan:
    lbu     t2, 0(t0)
    beqz    t2, .Lcs_single
    bnez    t1, .Lcs_scan_in_q

    li      t6, '"'
    beq     t2, t6, .Lcs_scan_open_q
    li      t6, ';'
    beq     t2, t6, .Lcs_has_semi
    addi    t0, t0, 1
    j       .Lcs_scan

.Lcs_scan_open_q:
    li      t1, 1
    addi    t0, t0, 1
    j       .Lcs_scan

.Lcs_scan_in_q:
    li      t6, '"'
    beq     t2, t6, .Lcs_scan_close_q
    li      t6, '\\'
    bne     t2, t6, .Lcs_scan_q_next
    lbu     t6, 1(t0)
    beqz    t6, .Lcs_scan_q_next
    addi    t0, t0, 1                       /* skip escaped byte */
.Lcs_scan_q_next:
    addi    t0, t0, 1
    j       .Lcs_scan

.Lcs_scan_close_q:
    li      t1, 0
    addi    t0, t0, 1
    j       .Lcs_scan

.Lcs_single:
    li      a0, DOS_CMDQ_SPLIT_SINGLE
    li      a1, 0
    ret

    /* Pass 2: split on unquoted ';', trimming spaces/tabs around each segment */
.Lcs_has_semi:
    mv      t0, a0                          /* t0 = cursor */
    li      t5, 0                           /* t5 = out_len */

.Lcs_seg_loop:
    /* Skip leading spaces and tabs */
    lbu     t2, 0(t0)
    beqz    t2, .Lcs_done
    li      t6, ' '
    beq     t2, t6, .Lcs_skip_ws
    li      t6, '\t'
    beq     t2, t6, .Lcs_skip_ws
    li      t6, ';'
    beq     t2, t6, .Lcs_skip_ws
    j       .Lcs_seg_start

.Lcs_skip_ws:
    addi    t0, t0, 1
    j       .Lcs_seg_loop

.Lcs_seg_start:
    mv      t3, t0                          /* t3 = seg_start */
    mv      t4, t0                          /* t4 = last_non_ws_end */
    li      t1, 0                           /* t1 = in_quote */

.Lcs_seg_scan:
    lbu     t2, 0(t0)
    beqz    t2, .Lcs_seg_emit
    bnez    t1, .Lcs_seg_in_q

    li      t6, ';'
    beq     t2, t6, .Lcs_seg_emit
    li      t6, '"'
    beq     t2, t6, .Lcs_seg_open_q
    li      t6, ' '
    beq     t2, t6, .Lcs_seg_next
    li      t6, '\t'
    beq     t2, t6, .Lcs_seg_next
    addi    t4, t0, 1                       /* non-ws byte extends trimmed end */
.Lcs_seg_next:
    addi    t0, t0, 1
    j       .Lcs_seg_scan

.Lcs_seg_open_q:
    li      t1, 1
    addi    t4, t0, 1
    addi    t0, t0, 1
    j       .Lcs_seg_scan

.Lcs_seg_in_q:
    addi    t4, t0, 1
    li      t6, '"'
    beq     t2, t6, .Lcs_seg_close_q
    li      t6, '\\'
    bne     t2, t6, .Lcs_seg_q_next
    lbu     t6, 1(t0)
    beqz    t6, .Lcs_seg_q_next
    addi    t0, t0, 1
    addi    t4, t0, 1
.Lcs_seg_q_next:
    addi    t0, t0, 1
    j       .Lcs_seg_scan

.Lcs_seg_close_q:
    li      t1, 0
    addi    t0, t0, 1
    j       .Lcs_seg_scan

.Lcs_seg_emit:
    /* Copy [t3, t4) + '\n' into out_buf + t5 */
    sub     t1, t4, t3                      /* t1 = seg_len (>= 1) */
    sub     t6, a2, t5                      /* t6 = remaining cap */
    bgeu    t1, t6, .Lcs_too_long           /* need seg_len + 1 <= rem */

    add     t6, a1, t5                      /* t6 = dst cursor */
.Lcs_copy:
    bgeu    t3, t4, .Lcs_copy_done
    lbu     t2, 0(t3)
    sb      t2, 0(t6)
    addi    t3, t3, 1
    addi    t6, t6, 1
    j       .Lcs_copy

.Lcs_copy_done:
    li      t2, '\n'
    sb      t2, 0(t6)
    add     t5, t5, t1
    addi    t5, t5, 1

    /* Advance past terminating ';' if present */
    lbu     t2, 0(t0)
    li      t6, ';'
    bne     t2, t6, .Lcs_seg_loop
    addi    t0, t0, 1
    j       .Lcs_seg_loop

.Lcs_done:
    beqz    t5, .Lcs_empty
    li      a0, DOS_CMDQ_SPLIT_MULTI
    mv      a1, t5
    ret

.Lcs_empty:
    li      a0, DOS_CMDQ_SPLIT_EMPTY
    li      a1, 0
    ret

.Lcs_too_long:
    li      a0, DOS_CMDQ_SPLIT_TOO_LONG
    li      a1, 0
    ret
.size dos_cmdq_split_semi, . - dos_cmdq_split_semi
