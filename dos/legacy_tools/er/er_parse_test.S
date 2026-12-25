/*
 * ============================================================================
 * Oasis32 `er` Error Browser — Tier 1 RAM-Only Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production binaries).
 * Tests `er_index_lines`, `er_parse_loc`, and `er_format_ed_cmd` via
 * `TEST_CALL` and `TEST_GUARDED_BUF` canaries.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "er_parse.h"
#include "test_harness.h"

.section .text

.global test_er_parse_unit
.type   test_er_parse_unit, @function
test_er_parse_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    /* ------------------------------------------------------------------------
     * 1. `er_index_lines`: empty, LF, CRLF, no-trailing-LF, max_lines clamp
     * ------------------------------------------------------------------------ */
    la      s0, er_ut_lines

    /* 1a. Empty buffer -> 0 lines */
    la      a0, str_er_buf1
    li      a1, 0
    mv      a2, s0
    li      a3, 8
    TEST_CALL er_index_lines
    TEST_ASSERT_EQ_IMM a0, 0, str_er_idx_empty

    /* 1b. "abc\r\n\ndef\n" (10 bytes) -> 3 lines: (0,3), (5,0), (6,3) */
    la      a0, str_er_buf1
    li      a1, 10
    mv      a2, s0
    li      a3, 8
    TEST_CALL er_index_lines
    TEST_ASSERT_EQ_IMM a0, 3, str_er_idx_cnt3
    lw      t0, ER_LINE_OFF_OFF(s0)
    TEST_ASSERT_EQ_IMM t0, 0, str_er_idx_l0_off
    lw      t0, ER_LINE_OFF_LEN(s0)
    TEST_ASSERT_EQ_IMM t0, 3, str_er_idx_l0_len
    lw      t0, (ER_LINE_SIZE + ER_LINE_OFF_OFF)(s0)
    TEST_ASSERT_EQ_IMM t0, 5, str_er_idx_l1_off
    lw      t0, (ER_LINE_SIZE + ER_LINE_OFF_LEN)(s0)
    TEST_ASSERT_EQ_IMM t0, 0, str_er_idx_l1_len
    lw      t0, (2 * ER_LINE_SIZE + ER_LINE_OFF_OFF)(s0)
    TEST_ASSERT_EQ_IMM t0, 6, str_er_idx_l2_off
    lw      t0, (2 * ER_LINE_SIZE + ER_LINE_OFF_LEN)(s0)
    TEST_ASSERT_EQ_IMM t0, 3, str_er_idx_l2_len

    /* 1c. No trailing LF: "x\ny" (3 bytes) -> 2 lines, clamped to max_lines=1 */
    la      a0, str_er_buf2
    li      a1, 3
    mv      a2, s0
    li      a3, 1
    TEST_CALL er_index_lines
    TEST_ASSERT_EQ_IMM a0, 1, str_er_idx_clamp

    /* ------------------------------------------------------------------------
     * 2. `er_parse_loc`: valid & edge cases
     * ------------------------------------------------------------------------ */
    /* 2a. "ERROR: ERR_DOMAIN at /a/b/foo.ity:4" (len 35) */
    la      s1, str_loc_err1
    mv      a0, s1
    li      a1, 35
    TEST_CALL er_parse_loc
    TEST_ASSERT_EQ_IMM a0, 4, str_er_loc1_ln
    addi    t0, s1, 21
    TEST_ASSERT_EQ a1, t0, str_er_loc1_ptr
    TEST_ASSERT_EQ_IMM a2, 12, str_er_loc1_len

    /* 2b. "  at /a/b/bar.ity:12" (len 20) */
    la      s1, str_loc_frame
    mv      a0, s1
    li      a1, 20
    TEST_CALL er_parse_loc
    TEST_ASSERT_EQ_IMM a0, 12, str_er_loc2_ln
    addi    t0, s1, 5
    TEST_ASSERT_EQ a1, t0, str_er_loc2_ptr
    TEST_ASSERT_EQ_IMM a2, 12, str_er_loc2_len

    /* 2c. Start-of-line: "at foo.ity:1" (len 12) */
    la      s1, str_loc_sol
    mv      a0, s1
    li      a1, 12
    TEST_CALL er_parse_loc
    TEST_ASSERT_EQ_IMM a0, 1, str_er_loc3_ln
    addi    t0, s1, 3
    TEST_ASSERT_EQ a1, t0, str_er_loc3_ptr
    TEST_ASSERT_EQ_IMM a2, 7, str_er_loc3_len

    /* 2d. Earlier "at " in message + space in path:
     *     "bad at EOF at /my dir/a.ity:99" (len 30) */
    la      s1, str_loc_multi
    mv      a0, s1
    li      a1, 30
    TEST_CALL er_parse_loc
    TEST_ASSERT_EQ_IMM a0, 99, str_er_loc4_ln
    addi    t0, s1, 14
    TEST_ASSERT_EQ a1, t0, str_er_loc4_ptr
    TEST_ASSERT_EQ_IMM a2, 13, str_er_loc4_len

    /* 2e. Negative cases: word-ending "cat", line 0, overflow, empty path, no match */
    la      a0, str_loc_cat
    li      a1, 12
    TEST_CALL er_parse_loc
    TEST_ASSERT_EQ_IMM a0, 0, str_er_loc_cat

    la      a0, str_loc_zero
    li      a1, 12
    TEST_CALL er_parse_loc
    TEST_ASSERT_EQ_IMM a0, 0, str_er_loc_zero

    la      a0, str_loc_ovf
    li      a1, 21
    TEST_CALL er_parse_loc
    TEST_ASSERT_EQ_IMM a0, 0, str_er_loc_ovf

    la      a0, str_loc_nopath
    li      a1, 5
    TEST_CALL er_parse_loc
    TEST_ASSERT_EQ_IMM a0, 0, str_er_loc_nopath

    la      a0, str_loc_plain
    li      a1, 21
    TEST_CALL er_parse_loc
    TEST_ASSERT_EQ_IMM a0, 0, str_er_loc_plain

    /* ------------------------------------------------------------------------
     * 3. `er_format_ed_cmd`: normal, escaping, and 127-char / cap bounds
     * ------------------------------------------------------------------------ */
    la      s2, er_ut_cmd
    mv      a0, s2
    li      a1, 132
    call    test_canary_init

    /* 3a. Normal: "/a/foo.ity", line 4 -> 'ed --gotoline 4 "/a/foo.ity"\n' (len 29) */
    mv      a0, s2
    li      a1, 132
    la      a2, str_fmt_p1
    li      a3, 10
    li      a4, 4
    TEST_CALL er_format_ed_cmd
    TEST_ASSERT_EQ_IMM a0, 29, str_er_fmt1_len
    mv      a0, s2
    la      a1, str_fmt_exp1
    call    str_eq
    TEST_ASSERT_EQ_IMM a0, 1, str_er_fmt1_eq

    /* 3b. Escaping quotes & backslash: 'a"b\c' -> 'ed --gotoline 7 "a\"b\\c"\n' (len 26) */
    mv      a0, s2
    li      a1, 132
    la      a2, str_fmt_p2
    li      a3, 5
    li      a4, 7
    TEST_CALL er_format_ed_cmd
    TEST_ASSERT_EQ_IMM a0, 26, str_er_fmt2_len
    mv      a0, s2
    la      a1, str_fmt_exp2
    call    str_eq
    TEST_ASSERT_EQ_IMM a0, 1, str_er_fmt2_eq

    /* 3c. Too small dst_cap rejected */
    mv      a0, s2
    li      a1, 20
    la      a2, str_fmt_p1
    li      a3, 10
    li      a4, 4
    TEST_CALL er_format_ed_cmd
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_er_fmt_small

    /* 3d. Exceeding 127-char DOS cmdqueue limit rejected (115-char path -> >127) */
    mv      a0, s2
    li      a1, 132
    la      a2, str_fmt_long
    li      a3, 115
    li      a4, 4
    TEST_CALL er_format_ed_cmd
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_er_fmt_127

    mv      a0, s2
    li      a1, 132
    la      a2, str_er_canary
    call    test_canary_check

    la      a0, str_er_pass
    call    test_pass

    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_er_parse_unit, . - test_er_parse_unit


.section .rodata
str_er_buf1:        .ascii "abc\r\n\ndef\n"
str_er_buf2:        .ascii "x\ny"
str_loc_err1:       .ascii "ERROR: ERR_DOMAIN at /a/b/foo.ity:4"
str_loc_frame:      .ascii "  at /a/b/bar.ity:12"
str_loc_sol:        .ascii "at foo.ity:1"
str_loc_multi:      .ascii "bad at EOF at /my dir/a.ity:99"
str_loc_cat:        .ascii "cat /a/b.ity:4"
str_loc_zero:       .ascii "at foo.ity:0"
str_loc_ovf:        .ascii "at foo.ity:4294967296"
str_loc_nopath:     .ascii "at :4"
str_loc_plain:      .ascii "  ... (3 more frames)"
str_fmt_p1:         .ascii "/a/foo.ity"
str_fmt_exp1:       .asciz "ed --gotoline 4 \"/a/foo.ity\"\n"
str_fmt_p2:         .ascii "a\"b\\c"
str_fmt_exp2:       .asciz "ed --gotoline 7 \"a\\\"b\\\\c\"\n"
str_fmt_long:       .ascii "/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

str_er_idx_empty:   .asciz "er: idx empty"
str_er_idx_cnt3:    .asciz "er: idx cnt 3"
str_er_idx_l0_off:  .asciz "er: idx l0 off"
str_er_idx_l0_len:  .asciz "er: idx l0 len"
str_er_idx_l1_off:  .asciz "er: idx l1 off"
str_er_idx_l1_len:  .asciz "er: idx l1 len"
str_er_idx_l2_off:  .asciz "er: idx l2 off"
str_er_idx_l2_len:  .asciz "er: idx l2 len"
str_er_idx_clamp:   .asciz "er: idx clamp"
str_er_loc1_ln:     .asciz "er: loc1 line"
str_er_loc1_ptr:    .asciz "er: loc1 ptr"
str_er_loc1_len:    .asciz "er: loc1 len"
str_er_loc2_ln:     .asciz "er: loc2 line"
str_er_loc2_ptr:    .asciz "er: loc2 ptr"
str_er_loc2_len:    .asciz "er: loc2 len"
str_er_loc3_ln:     .asciz "er: loc3 line"
str_er_loc3_ptr:    .asciz "er: loc3 ptr"
str_er_loc3_len:    .asciz "er: loc3 len"
str_er_loc4_ln:     .asciz "er: loc4 line"
str_er_loc4_ptr:    .asciz "er: loc4 ptr"
str_er_loc4_len:    .asciz "er: loc4 len"
str_er_loc_cat:     .asciz "er: loc reject cat"
str_er_loc_zero:    .asciz "er: loc reject 0"
str_er_loc_ovf:     .asciz "er: loc reject ovf"
str_er_loc_nopath:  .asciz "er: loc reject nopath"
str_er_loc_plain:   .asciz "er: loc reject plain"
str_er_fmt1_len:    .asciz "er: fmt1 len"
str_er_fmt1_eq:     .asciz "er: fmt1 eq"
str_er_fmt2_len:    .asciz "er: fmt2 len"
str_er_fmt2_eq:     .asciz "er: fmt2 eq"
str_er_fmt_small:   .asciz "er: fmt small cap"
str_er_fmt_127:     .asciz "er: fmt >127 reject"
str_er_canary:      .asciz "er: fmt canaries"
str_er_pass:        .asciz "Tier 1 (er/er_parse): line index, at file:line, cmd fmt"


.section .bss
.balign 4
er_ut_lines:        .space (8 * ER_LINE_SIZE)
TEST_GUARDED_BUF er_ut_cmd, 132
