/*
 * ============================================================================
 * Oasis32 String Library (`oasis32_strings`) — Tier 1 Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Hermetic RAM-only unit tests for all functions in `lib/strings/`:
 *   - str_len, str_eq, str_copy
 *   - str_toupper, str_tolower
 *   - str_u32_to_dec
 *   - str_tokenize_next (double quotes, backslash escapes, empty quotes, errors)
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "strings.h"
#include "test_harness.h"

.section .text

.global test_strings_unit
.type   test_strings_unit, @function
test_strings_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)

    la      a0, stest_buf
    li      a1, 64
    call    test_canary_init

    /* ------------------------------------------------------------------------
     * 8.1 — str_len
     * ------------------------------------------------------------------------ */
    li      a0, 0
    TEST_CALL str_len
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_len_null

    la      a0, str_s_empty
    TEST_CALL str_len
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_len_empty

    la      a0, str_s_hello
    TEST_CALL str_len
    TEST_ASSERT_EQ_IMM a0, 5, str_s8_len_hello

    /* ------------------------------------------------------------------------
     * 8.2 — str_eq
     * ------------------------------------------------------------------------ */
    la      a0, str_s_abc
    la      a1, str_s_abc2
    TEST_CALL str_eq
    TEST_ASSERT_EQ_IMM a0, 1, str_s8_eq_same

    la      a0, str_s_abc
    la      a1, str_s_abd
    TEST_CALL str_eq
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_eq_diff

    la      a0, str_s_abc
    la      a1, str_s_ab
    TEST_CALL str_eq
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_eq_prefix

    la      a0, str_s_empty
    la      a1, str_s_empty2
    TEST_CALL str_eq
    TEST_ASSERT_EQ_IMM a0, 1, str_s8_eq_empty

    li      a0, 0
    li      a1, 0
    TEST_CALL str_eq
    TEST_ASSERT_EQ_IMM a0, 1, str_s8_eq_null2

    li      a0, 0
    la      a1, str_s_empty
    TEST_CALL str_eq
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_eq_null_l

    la      a0, str_s_empty
    li      a1, 0
    TEST_CALL str_eq
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_eq_null_r

    /* ------------------------------------------------------------------------
     * 8.3 — str_copy
     * ------------------------------------------------------------------------ */
    la      a0, stest_buf
    li      a1, 6
    call    test_canary_init

    la      a0, stest_buf
    la      a1, str_s_hello
    li      a2, 6                       /* exact fit for "hello\0" */
    TEST_CALL str_copy
    TEST_ASSERT_EQ_IMM a0, 5, str_s8_cp_exact
    la      a0, stest_buf
    li      a1, 6
    la      a2, str_s8_can_cp6
    call    test_canary_check
    la      a0, stest_buf
    la      a1, str_s_hello
    la      a2, str_s8_cp_exact_str
    call    test_assert_streq

    la      a0, stest_buf
    li      a1, 5
    call    test_canary_init

    la      a0, stest_buf
    la      a1, str_s_hello
    li      a2, 5                       /* off-by-one -> STR_ERR_TOO_LONG */
    TEST_CALL str_copy
    TEST_ASSERT_EQ_IMM a0, STR_ERR_TOO_LONG, str_s8_cp_long
    la      a0, stest_buf
    li      a1, 5
    la      a2, str_s8_can_cp5
    call    test_canary_check
    la      a0, stest_buf
    la      a1, str_s_hell              /* must hold truncated prefix "hell\0" */
    la      a2, str_s8_cp_trunc_str
    call    test_assert_streq

    /* Empty string "" and dst_size == 1 */
    la      a0, stest_buf
    li      a1, 1
    call    test_canary_init
    la      a0, stest_buf
    la      a1, str_s_empty
    li      a2, 1
    TEST_CALL str_copy
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_cp_empty_1
    la      a0, stest_buf
    li      a1, 1
    la      a2, str_s8_can_cp1e
    call    test_canary_check
    la      t0, stest_buf
    lbu     t0, 0(t0)
    TEST_ASSERT_EQ_IMM t0, 0, str_s8_cp_empty_nul

    la      a0, stest_buf
    la      a1, str_s_hello
    li      a2, 1                       /* dst_size == 1 on non-empty -> TOO_LONG + "" */
    TEST_CALL str_copy
    TEST_ASSERT_EQ_IMM a0, STR_ERR_TOO_LONG, str_s8_cp_sz1_long
    la      a0, stest_buf
    li      a1, 1
    la      a2, str_s8_can_cp1l
    call    test_canary_check
    la      t0, stest_buf
    lbu     t0, 0(t0)
    TEST_ASSERT_EQ_IMM t0, 0, str_s8_cp_sz1_nul

    la      a0, stest_buf
    li      a1, 64
    call    test_canary_init

    li      a0, 0
    la      a1, str_s_hello
    li      a2, 16
    TEST_CALL str_copy
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_cp_null_d

    la      a0, stest_buf
    li      a1, 0
    li      a2, 16
    TEST_CALL str_copy
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_cp_null_s

    la      a0, stest_buf
    la      a1, str_s_hello
    li      a2, 0
    TEST_CALL str_copy
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_cp_zero

    /* ------------------------------------------------------------------------
     * 8.4 — str_toupper / str_tolower
     * ------------------------------------------------------------------------ */
    li      a0, 0
    TEST_CALL str_toupper
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_up_null

    li      a0, 0
    TEST_CALL str_tolower
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_lo_null

    la      a0, stest_buf
    la      a1, str_s_mixed
    li      a2, 64
    TEST_CALL str_copy
    TEST_ASSERT_EQ_IMM a0, 12, str_s8_case_cp

    la      a0, stest_buf
    TEST_CALL str_toupper
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_s8_up_rc
    la      a0, stest_buf
    la      a1, str_s_upper
    la      a2, str_s8_up_str
    call    test_assert_streq

    la      a0, stest_buf
    TEST_CALL str_tolower
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_s8_lo_rc
    la      a0, stest_buf
    la      a1, str_s_lower
    la      a2, str_s8_lo_str
    call    test_assert_streq

    /* ASCII boundary chars ('@', '[', '`', '{', 0x80, 0xFF) must be untouched */
    la      a0, stest_buf
    la      a1, str_s_bounds
    li      a2, 64
    TEST_CALL str_copy
    TEST_ASSERT_EQ_IMM a0, 6, str_s8_bnd_cp

    la      a0, stest_buf
    TEST_CALL str_toupper
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_s8_bnd_up_rc
    la      a0, stest_buf
    la      a1, str_s_bounds
    la      a2, str_s8_bnd_up_str
    call    test_assert_streq

    la      a0, stest_buf
    TEST_CALL str_tolower
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_s8_bnd_lo_rc
    la      a0, stest_buf
    la      a1, str_s_bounds
    la      a2, str_s8_bnd_lo_str
    call    test_assert_streq

    /* ------------------------------------------------------------------------
     * 8.5 — str_u32_to_dec
     * ------------------------------------------------------------------------ */
    li      a0, 0
    la      a1, stest_buf
    li      a2, 16
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, 1, str_s8_dec0_len
    la      a0, stest_buf
    la      a1, str_s_dec0
    la      a2, str_s8_dec0_str
    call    test_assert_streq

    li      a0, 42
    la      a1, stest_buf
    li      a2, 16
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, 2, str_s8_dec42_len
    la      a0, stest_buf
    la      a1, str_s_dec42
    la      a2, str_s8_dec42_str
    call    test_assert_streq

    la      a0, stest_buf
    li      a1, 11
    call    test_canary_init

    li      a0, 0xFFFFFFFF              /* 4294967295 (10 digits) */
    la      a1, stest_buf
    li      a2, 11                      /* exact fit */
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, 10, str_s8_decmax_len
    la      a0, stest_buf
    li      a1, 11
    la      a2, str_s8_can_dec11
    call    test_canary_check
    la      a0, stest_buf
    la      a1, str_s_decmax
    la      a2, str_s8_decmax_str
    call    test_assert_streq

    la      a0, stest_buf
    li      a1, 10
    call    test_canary_init

    li      a0, 0xFFFFFFFF
    la      a1, stest_buf
    li      a2, 10                      /* off-by-one -> STR_ERR_TOO_LONG */
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, STR_ERR_TOO_LONG, str_s8_dec_long
    la      a0, stest_buf
    li      a1, 10
    la      a2, str_s8_can_dec10
    call    test_canary_check

    /* dst_size == 1 (always TOO_LONG) & dst_size == 2 (exact fit for single digit) */
    la      a0, stest_buf
    li      a1, 1
    call    test_canary_init
    li      a0, 0
    la      a1, stest_buf
    li      a2, 1
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, STR_ERR_TOO_LONG, str_s8_dec_sz1
    la      a0, stest_buf
    li      a1, 1
    la      a2, str_s8_can_dec1
    call    test_canary_check

    la      a0, stest_buf
    li      a1, 2
    call    test_canary_init
    li      a0, 9
    la      a1, stest_buf
    li      a2, 2
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, 1, str_s8_dec_sz2_ok
    la      a0, stest_buf
    li      a1, 2
    la      a2, str_s8_can_dec2
    call    test_canary_check
    la      a0, stest_buf
    la      a1, str_s_dec9
    la      a2, str_s8_dec_sz2_str
    call    test_assert_streq

    li      a0, 10
    la      a1, stest_buf
    li      a2, 2                       /* "10" needs 3 -> TOO_LONG */
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, STR_ERR_TOO_LONG, str_s8_dec_sz2_10
    la      a0, stest_buf
    li      a1, 2
    la      a2, str_s8_can_dec2_10
    call    test_canary_check

    la      a0, stest_buf
    li      a1, 64
    call    test_canary_init

    /* Powers of 10 & signed 32-bit boundary (0x7FFFFFFF / 0x80000000) */
    li      a0, 10
    la      a1, stest_buf
    li      a2, 16
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, 2, str_s8_dec10_len
    la      a0, stest_buf
    la      a1, str_s_dec10
    la      a2, str_s8_dec10_str
    call    test_assert_streq

    li      a0, 1000000000              /* 10^9 (10 digits) */
    la      a1, stest_buf
    li      a2, 16
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, 10, str_s8_dec1e9_len
    la      a0, stest_buf
    la      a1, str_s_dec1e9
    la      a2, str_s8_dec1e9_str
    call    test_assert_streq

    li      a0, 0x7FFFFFFF              /* 2147483647 */
    la      a1, stest_buf
    li      a2, 16
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, 10, str_s8_deci32max_len
    la      a0, stest_buf
    la      a1, str_s_deci32max
    la      a2, str_s8_deci32max_str
    call    test_assert_streq

    li      a0, 0x80000000              /* 2147483648 (unsigned!) */
    la      a1, stest_buf
    li      a2, 16
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, 10, str_s8_deci32min_len
    la      a0, stest_buf
    la      a1, str_s_deci32min
    la      a2, str_s8_deci32min_str
    call    test_assert_streq

    li      a0, 7
    li      a1, 0
    li      a2, 16
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_dec_null

    li      a0, 7
    la      a1, stest_buf
    li      a2, 0
    TEST_CALL str_u32_to_dec
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_dec_zero

    /* ------------------------------------------------------------------------
     * 8.6 — str_tokenize_next
     * ------------------------------------------------------------------------ */
    /* Empty & whitespace-only -> ERR_EMPTY */
    la      a0, str_s_empty
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, ERR_EMPTY, str_s8_tok_empty

    la      a0, str_s_ws_only
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, ERR_EMPTY, str_s8_tok_ws

    /* Multi-token with spaces & tabs: "  ls   -l\t/docs  " */
    la      a0, str_s_tok_basic
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_NEZ a0, str_s8_tok_b1_cur
    TEST_ASSERT_EQ_IMM a1, 2, str_s8_tok_b1_len
    mv      s0, a0
    la      a0, stest_buf
    la      a1, str_s_exp_ls
    la      a2, str_s8_tok_b1_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_NEZ a0, str_s8_tok_b2_cur
    TEST_ASSERT_EQ_IMM a1, 2, str_s8_tok_b2_len
    mv      s0, a0
    la      a0, stest_buf
    la      a1, str_s_exp_dashl
    la      a2, str_s8_tok_b2_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_tok_b3_cur
    TEST_ASSERT_EQ_IMM a1, 5, str_s8_tok_b3_len
    la      a0, stest_buf
    la      a1, str_s_exp_docs
    la      a2, str_s8_tok_b3_str
    call    test_assert_streq

    /* Double-quoted argument: format -label "My Oasis Disk" */
    la      a0, str_s_tok_quoted
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_NEZ a0, str_s8_tok_q1_cur
    mv      s0, a0
    la      a0, stest_buf
    la      a1, str_s_exp_format
    la      a2, str_s8_tok_q1_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_NEZ a0, str_s8_tok_q2_cur
    mv      s0, a0
    la      a0, stest_buf
    la      a1, str_s_exp_label
    la      a2, str_s8_tok_q2_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_tok_q3_cur
    TEST_ASSERT_EQ_IMM a1, 13, str_s8_tok_q3_len
    la      a0, stest_buf
    la      a1, str_s_exp_mydisk
    la      a2, str_s8_tok_q3_str
    call    test_assert_streq

    /* Empty quoted token: '"" foo ""' -> "", "foo", "" */
    la      a0, str_s_tok_emptyq
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_NEZ a0, str_s8_tok_eq1_cur
    TEST_ASSERT_EQ_IMM a1, 0, str_s8_tok_eq1_len
    mv      s0, a0
    la      a0, stest_buf
    la      a1, str_s_empty
    la      a2, str_s8_tok_eq1_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_NEZ a0, str_s8_tok_eq2_cur
    TEST_ASSERT_EQ_IMM a1, 3, str_s8_tok_eq2_len
    mv      s0, a0
    la      a0, stest_buf
    la      a1, str_s_exp_foo
    la      a2, str_s8_tok_eq2_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_tok_eq3_cur
    TEST_ASSERT_EQ_IMM a1, 0, str_s8_tok_eq3_len
    la      a0, stest_buf
    la      a1, str_s_empty
    la      a2, str_s8_tok_eq3_str
    call    test_assert_streq

    /* Unquoted literal backslash, quoted escapes & adjacent quotes:
     *   a\b "c\"d\\e\n\r\t\x1a\xFF" foo"bar baz" */
    la      a0, str_s_tok_esc
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_NEZ a0, str_s8_tok_e1_cur
    mv      s0, a0
    la      a0, stest_buf
    la      a1, str_s_exp_a_bs_b
    la      a2, str_s8_tok_e1_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_NEZ a0, str_s8_tok_e2_cur
    TEST_ASSERT_EQ_IMM a1, 10, str_s8_tok_e2_len
    mv      s0, a0
    la      a0, stest_buf
    la      a1, str_s_exp_cde
    la      a2, str_s8_tok_e2_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_tok_e3_cur
    la      a0, stest_buf
    la      a1, str_s_exp_foobar
    la      a2, str_s8_tok_e3_str
    call    test_assert_streq

    /* Unquoted trailing backslash is literal "abc\\" (no escaping outside quotes) */
    la      a0, str_s_tok_trail1
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_tok_tr1
    la      a0, stest_buf
    la      a1, str_s_tok_trail1
    la      a2, str_s8_tok_tr1_str
    call    test_assert_streq

    /* Error cases: unclosed quote, trailing escape in quotes, bad escapes */
    la      a0, str_s_tok_unclosed
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_UNCLOSED_QUOTE, str_s8_tok_uncl

    la      a0, str_s_tok_trail2
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_TRAILING_ESC, str_s8_tok_tr2

    la      a0, str_s_tok_bad_q
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_BAD_ESCAPE, str_s8_tok_bad_q

    la      a0, str_s_tok_bad_sp
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_BAD_ESCAPE, str_s8_tok_bad_sp

    la      a0, str_s_tok_bad_x00
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_BAD_ESCAPE, str_s8_tok_bad_x00

    la      a0, str_s_tok_bad_x1
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_BAD_ESCAPE, str_s8_tok_bad_x1

    la      a0, str_s_tok_bad_xgg
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_BAD_ESCAPE, str_s8_tok_bad_xgg

    la      a0, str_s_tok_bad_x1g
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_BAD_ESCAPE, str_s8_tok_bad_x1g

    la      a0, str_s_tok_bad_xg1
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_BAD_ESCAPE, str_s8_tok_bad_xg1

    la      a0, stest_buf
    li      a1, 5
    call    test_canary_init

    la      a0, str_s_hello
    la      a1, stest_buf
    li      a2, 5                       /* "hello" needs 6 */
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_TOO_LONG, str_s8_tok_long
    la      a0, stest_buf
    li      a1, 5
    la      a2, str_s8_can_tok5
    call    test_canary_check

    /* Exact-fit out_size == len + 1 ("hello" in 6 bytes) */
    la      a0, stest_buf
    li      a1, 6
    call    test_canary_init
    la      a0, str_s_hello
    la      a1, stest_buf
    li      a2, 6
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_tok_fit_cur
    TEST_ASSERT_EQ_IMM a1, 5, str_s8_tok_fit_len
    la      a0, stest_buf
    li      a1, 6
    la      a2, str_s8_can_tok6
    call    test_canary_check
    la      a0, stest_buf
    la      a1, str_s_hello
    la      a2, str_s8_tok_fit_str
    call    test_assert_streq

    /* out_size == 1: empty quotes "" fits (must write NUL), non-empty "hello" -> TOO_LONG */
    la      a0, stest_buf
    li      a1, 1
    call    test_canary_init
    la      t0, stest_buf
    li      t1, 0xAA
    sb      t1, 0(t0)
    la      a0, str_s_tok_qempty
    la      a1, stest_buf
    li      a2, 1
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_tok_sz1_ok_cur
    TEST_ASSERT_EQ_IMM a1, 0, str_s8_tok_sz1_ok_len
    la      t0, stest_buf
    lbu     t0, 0(t0)
    TEST_ASSERT_EQ_IMM t0, 0, str_s8_tok_sz1_ok_nul
    la      a0, stest_buf
    li      a1, 1
    la      a2, str_s8_can_tok1_ok
    call    test_canary_check

    la      a0, str_s_hello
    la      a1, stest_buf
    li      a2, 1
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, STR_ERR_TOO_LONG, str_s8_tok_sz1_long
    la      a0, stest_buf
    li      a1, 1
    la      a2, str_s8_can_tok1_long
    call    test_canary_check

    la      a0, stest_buf
    li      a1, 64
    call    test_canary_init

    /* Adjacent empty quotes '""""' -> single empty token "" */
    la      a0, str_s_tok_quadq
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_tok_qq_cur
    TEST_ASSERT_EQ_IMM a1, 0, str_s8_tok_qq_len
    la      a0, stest_buf
    la      a1, str_s_empty
    la      a2, str_s8_tok_qq_str
    call    test_assert_streq

    /* Trailing whitespace after single token -> next_cursor == 0 */
    la      a0, str_s_tok_trail_ws
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, 0, str_s8_tok_tws_cur
    TEST_ASSERT_EQ_IMM a1, 5, str_s8_tok_tws_len
    la      a0, stest_buf
    la      a1, str_s_hello
    la      a2, str_s8_tok_tws_str
    call    test_assert_streq

    li      a0, 0
    la      a1, stest_buf
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_tok_nullc

    la      a0, str_s_hello
    li      a1, 0
    li      a2, 64
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_tok_nullb

    la      a0, str_s_hello
    la      a1, stest_buf
    li      a2, 0
    TEST_CALL str_tokenize_next
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_s8_tok_zero

    la      a0, stest_buf
    li      a1, 64
    la      a2, str_s8_can_buf
    call    test_canary_check

    la      a0, str_pass_strings
    call    test_pass

    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_strings_unit, . - test_strings_unit

/* ============================================================================
 * Read-Only Test Data & Labels
 * ============================================================================ */
.section .rodata

str_pass_strings:       .asciz "Tier 1: oasis32_strings unit tests"

str_s_empty:            .asciz ""
str_s_empty2:           .asciz ""
str_s_hello:            .asciz "hello"
str_s_hell:             .asciz "hell"
str_s_bounds:           .byte  '@', '[', '`', '{', 0x80, 0xFF, 0x00
str_s_abc:              .asciz "abc"
str_s_abc2:             .asciz "abc"
str_s_abd:              .asciz "abd"
str_s_ab:               .asciz "ab"
str_s_mixed:            .asciz "aYes_123!@zA"
str_s_upper:            .asciz "AYES_123!@ZA"
str_s_lower:            .asciz "ayes_123!@za"
str_s_dec0:             .asciz "0"
str_s_dec9:             .asciz "9"
str_s_dec10:            .asciz "10"
str_s_dec42:            .asciz "42"
str_s_dec1e9:           .asciz "1000000000"
str_s_deci32max:        .asciz "2147483647"
str_s_deci32min:        .asciz "2147483648"
str_s_decmax:           .asciz "4294967295"

str_s_ws_only:          .asciz "   \t  "
str_s_tok_basic:        .asciz "  ls   -l\t/docs  "
str_s_exp_ls:           .asciz "ls"
str_s_exp_dashl:        .asciz "-l"
str_s_exp_docs:         .asciz "/docs"

str_s_tok_quoted:       .asciz "format -label \"My Oasis Disk\""
str_s_exp_format:       .asciz "format"
str_s_exp_label:        .asciz "-label"
str_s_exp_mydisk:       .asciz "My Oasis Disk"

str_s_tok_emptyq:       .asciz "\"\" foo \"\""
str_s_exp_foo:          .asciz "foo"

str_s_tok_esc:          .asciz "a\\b \"c\\\"d\\\\e\\n\\r\\t\\x1a\\xFF\" foo\"bar baz\""
str_s_exp_a_bs_b:       .asciz "a\\b"
str_s_exp_cde:          .asciz "c\"d\\e\n\r\t\x1a\xFF"
str_s_exp_foobar:       .asciz "foobar baz"

str_s_tok_unclosed:     .asciz "\"unclosed"
str_s_tok_trail1:       .asciz "abc\\"
str_s_tok_trail2:       .asciz "\"abc\\"
str_s_tok_bad_q:        .asciz "\"\\q\""
str_s_tok_bad_sp:       .asciz "\"\\ \""
str_s_tok_bad_x00:      .asciz "\"\\x00\""
str_s_tok_bad_x1:       .asciz "\"\\x1\""
str_s_tok_bad_xgg:      .asciz "\"\\xGG\""
str_s_tok_bad_x1g:      .asciz "\"\\x1G\""
str_s_tok_bad_xg1:      .asciz "\"\\xG1\""
str_s_tok_qempty:       .asciz "\"\""
str_s_tok_quadq:        .asciz "\"\"\"\""
str_s_tok_trail_ws:     .asciz "hello   \t  "

/* --- Assertion Labels --- */
str_s8_len_null:        .asciz "str_len(NULL)"
str_s8_tok_e2_len:      .asciz "tok esc2 len"
str_s8_tok_tr1_str:     .asciz "tok unquoted bs str"
str_s8_tok_bad_q:       .asciz "tok bad esc \\q"
str_s8_tok_bad_sp:      .asciz "tok bad esc \\ "
str_s8_tok_bad_x00:     .asciz "tok bad esc \\x00"
str_s8_tok_bad_x1:      .asciz "tok bad esc \\x1"
str_s8_tok_bad_xgg:     .asciz "tok bad esc \\xGG"
str_s8_tok_bad_x1g:     .asciz "tok bad esc \\x1G"
str_s8_tok_bad_xg1:     .asciz "tok bad esc \\xG1"
str_s8_tok_eq2_str:     .asciz "tok emptyq 2 str"
str_s8_tok_sz1_ok_nul:  .asciz "tok sz1 empty nul"
str_s8_len_empty:       .asciz "str_len('')"
str_s8_len_hello:       .asciz "str_len('hello')"
str_s8_eq_same:         .asciz "str_eq same"
str_s8_eq_diff:         .asciz "str_eq diff"
str_s8_eq_prefix:       .asciz "str_eq prefix"
str_s8_eq_empty:        .asciz "str_eq empty"
str_s8_eq_null2:        .asciz "str_eq(NULL,NULL)"
str_s8_eq_null_l:       .asciz "str_eq(NULL,'')"
str_s8_eq_null_r:       .asciz "str_eq('',NULL)"
str_s8_cp_exact:        .asciz "str_copy exact"
str_s8_cp_exact_str:    .asciz "str_copy exact str"
str_s8_cp_long:         .asciz "str_copy too long"
str_s8_cp_long_nul:     .asciz "str_copy long nul"
str_s8_cp_null_d:       .asciz "str_copy dst=NULL"
str_s8_cp_null_s:       .asciz "str_copy src=NULL"
str_s8_cp_zero:         .asciz "str_copy size=0"
str_s8_up_null:         .asciz "str_toupper(NULL)"
str_s8_lo_null:         .asciz "str_tolower(NULL)"
str_s8_case_cp:         .asciz "case copy"
str_s8_up_rc:           .asciz "str_toupper rc"
str_s8_up_str:          .asciz "str_toupper str"
str_s8_lo_rc:           .asciz "str_tolower rc"
str_s8_lo_str:          .asciz "str_tolower str"
str_s8_dec0_len:        .asciz "dec(0) len"
str_s8_dec0_str:        .asciz "dec(0) str"
str_s8_dec42_len:       .asciz "dec(42) len"
str_s8_dec42_str:       .asciz "dec(42) str"
str_s8_decmax_len:      .asciz "dec(UINT32_MAX) len"
str_s8_decmax_str:      .asciz "dec(UINT32_MAX) str"
str_s8_dec_long:        .asciz "dec too long"
str_s8_dec_null:        .asciz "dec dst=NULL"
str_s8_dec_zero:        .asciz "dec size=0"
str_s8_tok_empty:       .asciz "tok empty"
str_s8_tok_ws:          .asciz "tok ws only"
str_s8_tok_b1_cur:      .asciz "tok basic 1 cur"
str_s8_tok_b1_len:      .asciz "tok basic 1 len"
str_s8_tok_b1_str:      .asciz "tok basic 1 str"
str_s8_tok_b2_cur:      .asciz "tok basic 2 cur"
str_s8_tok_b2_len:      .asciz "tok basic 2 len"
str_s8_tok_b2_str:      .asciz "tok basic 2 str"
str_s8_tok_b3_cur:      .asciz "tok basic 3 cur"
str_s8_tok_b3_len:      .asciz "tok basic 3 len"
str_s8_tok_b3_str:      .asciz "tok basic 3 str"
str_s8_tok_q1_cur:      .asciz "tok quoted 1 cur"
str_s8_tok_q1_str:      .asciz "tok quoted 1 str"
str_s8_tok_q2_cur:      .asciz "tok quoted 2 cur"
str_s8_tok_q2_str:      .asciz "tok quoted 2 str"
str_s8_tok_q3_cur:      .asciz "tok quoted 3 cur"
str_s8_tok_q3_len:      .asciz "tok quoted 3 len"
str_s8_tok_q3_str:      .asciz "tok quoted 3 str"
str_s8_tok_eq1_cur:     .asciz "tok emptyq 1 cur"
str_s8_tok_eq1_len:     .asciz "tok emptyq 1 len"
str_s8_tok_eq1_str:     .asciz "tok emptyq 1 str"
str_s8_tok_eq2_cur:     .asciz "tok emptyq 2 cur"
str_s8_tok_eq2_len:     .asciz "tok emptyq 2 len"
str_s8_tok_eq3_cur:     .asciz "tok emptyq 3 cur"
str_s8_tok_eq3_len:     .asciz "tok emptyq 3 len"
str_s8_tok_eq3_str:     .asciz "tok emptyq 3 str"
str_s8_tok_e1_cur:      .asciz "tok esc 1 cur"
str_s8_tok_e1_str:      .asciz "tok esc 1 str"
str_s8_tok_e2_cur:      .asciz "tok esc 2 cur"
str_s8_tok_e2_str:      .asciz "tok esc 2 str"
str_s8_tok_e3_cur:      .asciz "tok esc 3 cur"
str_s8_tok_e3_str:      .asciz "tok esc 3 str"
str_s8_tok_uncl:        .asciz "tok unclosed quote"
str_s8_tok_tr1:         .asciz "tok trailing esc 1"
str_s8_tok_tr2:         .asciz "tok trailing esc 2"
str_s8_tok_long:        .asciz "tok too long"
str_s8_tok_nullc:       .asciz "tok cursor=NULL"
str_s8_tok_nullb:       .asciz "tok buf=NULL"
str_s8_tok_zero:        .asciz "tok size=0"
str_s8_can_cp6:         .asciz "canary: str_copy(6)"
str_s8_can_cp5:         .asciz "canary: str_copy(5)"
str_s8_can_dec11:       .asciz "canary: dec(11)"
str_s8_can_dec10:       .asciz "canary: dec(10)"
str_s8_can_tok5:        .asciz "canary: tok(5)"
str_s8_can_buf:         .asciz "canary: stest_buf"
str_s8_cp_trunc_str:    .asciz "str_copy trunc prefix"
str_s8_cp_empty_1:      .asciz "str_copy '' size=1"
str_s8_cp_empty_nul:    .asciz "str_copy '' nul"
str_s8_can_cp1e:        .asciz "canary: str_copy('',1)"
str_s8_cp_sz1_long:     .asciz "str_copy 'hello' size=1"
str_s8_cp_sz1_nul:      .asciz "str_copy size=1 nul"
str_s8_can_cp1l:        .asciz "canary: str_copy(1)"
str_s8_bnd_cp:          .asciz "bounds copy"
str_s8_bnd_up_rc:       .asciz "bounds toupper rc"
str_s8_bnd_up_str:      .asciz "bounds toupper str"
str_s8_bnd_lo_rc:       .asciz "bounds tolower rc"
str_s8_bnd_lo_str:      .asciz "bounds tolower str"
str_s8_dec_sz1:         .asciz "dec size=1"
str_s8_can_dec1:        .asciz "canary: dec(1)"
str_s8_dec_sz2_ok:      .asciz "dec(9) size=2"
str_s8_can_dec2:        .asciz "canary: dec(2)"
str_s8_dec_sz2_str:     .asciz "dec(9) str"
str_s8_dec_sz2_10:      .asciz "dec(10) size=2"
str_s8_can_dec2_10:     .asciz "canary: dec(10,2)"
str_s8_dec10_len:       .asciz "dec(10) len"
str_s8_dec10_str:       .asciz "dec(10) str"
str_s8_dec1e9_len:      .asciz "dec(1e9) len"
str_s8_dec1e9_str:      .asciz "dec(1e9) str"
str_s8_deci32max_len:   .asciz "dec(INT32_MAX) len"
str_s8_deci32max_str:   .asciz "dec(INT32_MAX) str"
str_s8_deci32min_len:   .asciz "dec(0x80000000) len"
str_s8_deci32min_str:   .asciz "dec(0x80000000) str"
str_s8_tok_fit_cur:     .asciz "tok exact fit cur"
str_s8_tok_fit_len:     .asciz "tok exact fit len"
str_s8_tok_fit_str:     .asciz "tok exact fit str"
str_s8_can_tok6:        .asciz "canary: tok(6)"
str_s8_tok_sz1_ok_cur:  .asciz "tok '' size=1 cur"
str_s8_tok_sz1_ok_len:  .asciz "tok '' size=1 len"
str_s8_can_tok1_ok:     .asciz "canary: tok('',1)"
str_s8_tok_sz1_long:    .asciz "tok 'hello' size=1"
str_s8_can_tok1_long:   .asciz "canary: tok(1)"
str_s8_tok_qq_cur:      .asciz "tok quad quotes cur"
str_s8_tok_qq_len:      .asciz "tok quad quotes len"
str_s8_tok_qq_str:      .asciz "tok quad quotes str"
str_s8_tok_tws_cur:     .asciz "tok trail ws cur"
str_s8_tok_tws_len:     .asciz "tok trail ws len"
str_s8_tok_tws_str:     .asciz "tok trail ws str"

/* ============================================================================
 * BSS Buffer (guarded with 16-byte pre/post canaries)
 * ============================================================================ */
.section .bss
TEST_GUARDED_BUF stest_buf, 64
