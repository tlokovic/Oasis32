/*
 * ============================================================================
 * Oasis32 Glob Library (`oasis32_glob`) — Tier 1 Pure Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Hermetic RAM-only unit tests for `glob_has_wildcard` and `glob_match`.
 * ============================================================================
 */

#include "glob.h"
#include "test_harness.h"

.section .text

.global test_glob_unit
.type   test_glob_unit, @function
test_glob_unit:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* ------------------------------------------------------------------------
     * 1. glob_has_wildcard
     * ------------------------------------------------------------------------ */
    li      a0, 0
    TEST_CALL glob_has_wildcard
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_hw_null

    la      a0, str_gt_empty
    TEST_CALL glob_has_wildcard
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_hw_empty

    la      a0, str_gt_hello
    TEST_CALL glob_has_wildcard
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_hw_lit

    la      a0, str_gt_qmark
    TEST_CALL glob_has_wildcard
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_hw_qmark

    la      a0, str_gt_star
    TEST_CALL glob_has_wildcard
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_hw_star

    la      a0, str_gt_pat_ext
    TEST_CALL glob_has_wildcard
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_hw_ext

    la      a0, str_gt_pat_ab
    TEST_CALL glob_has_wildcard
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_hw_mid

    la      a0, str_gt_pat_foos
    TEST_CALL glob_has_wildcard
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_hw_trail

    /* ------------------------------------------------------------------------
     * 2. glob_match — NULL, empty, exact, literal '?'
     * ------------------------------------------------------------------------ */
    li      a0, 0
    li      a1, 0
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_null0
    li      a0, 0
    la      a1, str_gt_hello
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_null1

    la      a0, str_gt_star
    li      a1, 0
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_null2

    la      a0, str_gt_empty
    la      a1, str_gt_empty
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_ee

    la      a0, str_gt_empty
    la      a1, str_gt_hello
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_eh

    la      a0, str_gt_hello
    la      a1, str_gt_empty
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_he

    la      a0, str_gt_hello
    la      a1, str_gt_hello
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_exact

    la      a0, str_gt_hello
    la      a1, str_gt_hell
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_short

    la      a0, str_gt_hello
    la      a1, str_gt_helloo
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_long

    /* '?' is literal (not a wildcard) */
    la      a0, str_gt_qmark
    la      a1, str_gt_axb
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_qlit_no

    la      a0, str_gt_qmark
    la      a1, str_gt_qmark
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_qlit_yes

    /* ------------------------------------------------------------------------
     * 3. glob_match — single and multi-'*' backtracking cases
     * ------------------------------------------------------------------------ */
    la      a0, str_gt_star
    la      a1, str_gt_empty
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_star_e

    la      a0, str_gt_star
    la      a1, str_gt_hello
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_star_h

    la      a0, str_gt_3star
    la      a1, str_gt_empty
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_3star_e

    la      a0, str_gt_pat_ext
    la      a1, str_gt_foo_txt
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_ext_ok

    la      a0, str_gt_pat_ext
    la      a1, str_gt_dot_txt
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_ext_zero

    la      a0, str_gt_pat_ext
    la      a1, str_gt_foo_txt2
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_ext_no

    la      a0, str_gt_pat_ab
    la      a1, str_gt_ab
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_ab_zero

    la      a0, str_gt_pat_ab
    la      a1, str_gt_axxb
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_ab_mid

    la      a0, str_gt_pat_ab
    la      a1, str_gt_axc
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_ab_no

    la      a0, str_gt_pat_multi
    la      a1, str_gt_aaaab
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_multi_ok

    la      a0, str_gt_pat_sabs
    la      a1, str_gt_ababab
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_sabs_ok

    la      a0, str_gt_pat_sabs
    la      a1, str_gt_ababa
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_sabs_no

    la      a0, str_gt_pat_abc
    la      a1, str_gt_abbc
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_abc_ok

    la      a0, str_gt_pat_abc
    la      a1, str_gt_ac
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_abc_no

    /* Trailing '*' ("foo*", "a*b*"), middle "**", case-sensitivity,
     * high-bit bytes (0x80..0xFF), and false-prefix backtracking */
    la      a0, str_gt_pat_foos
    la      a1, str_gt_foo
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_foos_exact

    la      a0, str_gt_pat_foos
    la      a1, str_gt_foobar
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_foos_more

    la      a0, str_gt_pat_foos
    la      a1, str_gt_fo
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_foos_short

    la      a0, str_gt_pat_abs
    la      a1, str_gt_ab
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_abs_min

    la      a0, str_gt_pat_abs
    la      a1, str_gt_axby
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_abs_mid

    la      a0, str_gt_pat_abs
    la      a1, str_gt_axc
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_abs_no

    la      a0, str_gt_pat_a2b
    la      a1, str_gt_ab
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_a2b_zero

    la      a0, str_gt_pat_a2b
    la      a1, str_gt_axxb
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_a2b_mid

    la      a0, str_gt_pat_a2b
    la      a1, str_gt_axc
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_a2b_no

    la      a0, str_gt_Foo
    la      a1, str_gt_foo
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_case_lit

    la      a0, str_gt_pat_TXT
    la      a1, str_gt_foo_txt
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_case_wild

    la      a0, str_gt_pat_hi
    la      a1, str_gt_hi_ok
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_hi_ok

    la      a0, str_gt_pat_hi
    la      a1, str_gt_hi_no
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_hi_no

    la      a0, str_gt_pat_sab
    la      a1, str_gt_abxab
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 1, str_gt_m_fp_ok

    la      a0, str_gt_pat_sab
    la      a1, str_gt_abxac
    TEST_CALL glob_match
    TEST_ASSERT_EQ_IMM a0, 0, str_gt_m_fp_no

    la      a0, str_pass_glob_t1
    call    test_pass

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_glob_unit, . - test_glob_unit

.section .rodata
str_pass_glob_t1:   .asciz "Tier 1 (oasis32_glob): glob_has_wildcard & glob_match"

str_gt_empty:       .asciz ""
str_gt_hello:       .asciz "hello"
str_gt_hell:        .asciz "hell"
str_gt_helloo:      .asciz "helloo"
str_gt_qmark:       .asciz "a?b"
str_gt_axb:         .asciz "axb"
str_gt_star:        .asciz "*"
str_gt_3star:       .asciz "***"
str_gt_pat_ext:     .asciz "*.txt"
str_gt_foo_txt:     .asciz "foo.txt"
str_gt_dot_txt:     .asciz ".txt"
str_gt_foo_txt2:    .asciz "foo.txt2"
str_gt_pat_ab:      .asciz "a*b"
str_gt_ab:          .asciz "ab"
str_gt_axxb:        .asciz "axxb"
str_gt_axc:         .asciz "axc"
str_gt_pat_multi:   .asciz "*a*a*b"
str_gt_aaaab:       .asciz "aaaab"
str_gt_pat_sabs:    .asciz "*a*b"
str_gt_ababab:      .asciz "ababab"
str_gt_ababa:       .asciz "ababa"
str_gt_pat_abc:     .asciz "a*b*c"
str_gt_abbc:        .asciz "abbc"
str_gt_ac:          .asciz "ac"
str_gt_pat_foos:    .asciz "foo*"
str_gt_foo:         .asciz "foo"
str_gt_Foo:         .asciz "Foo"
str_gt_foobar:      .asciz "foobar"
str_gt_fo:          .asciz "fo"
str_gt_pat_abs:     .asciz "a*b*"
str_gt_axby:        .asciz "axby"
str_gt_pat_a2b:     .asciz "a**b"
str_gt_pat_TXT:     .asciz "*.TXT"
str_gt_pat_hi:      .byte  0x80, '*', 0xFF, 0x00
str_gt_hi_ok:       .byte  0x80, 0xAA, 0xFF, 0x00
str_gt_hi_no:       .byte  0x80, 0xAA, 0xFE, 0x00
str_gt_pat_sab:     .asciz "*ab"
str_gt_abxab:       .asciz "abxab"
str_gt_abxac:       .asciz "abxac"

str_gt_hw_null:     .asciz "glob_has_wildcard(NULL)"
str_gt_hw_empty:    .asciz "glob_has_wildcard('')"
str_gt_hw_lit:      .asciz "glob_has_wildcard('hello')"
str_gt_hw_qmark:    .asciz "glob_has_wildcard('a?b')"
str_gt_hw_star:     .asciz "glob_has_wildcard('*')"
str_gt_hw_ext:      .asciz "glob_has_wildcard('*.txt')"
str_gt_hw_mid:      .asciz "glob_has_wildcard('a*b')"
str_gt_hw_trail:    .asciz "glob_has_wildcard('foo*')"
str_gt_m_null0:     .asciz "glob_match(NULL, NULL)"
str_gt_m_null1:     .asciz "glob_match(NULL, s)"
str_gt_m_null2:     .asciz "glob_match(p, NULL)"
str_gt_m_ee:        .asciz "glob_match('', '')"
str_gt_m_eh:        .asciz "glob_match('', 'hello')"
str_gt_m_he:        .asciz "glob_match('hello', '')"
str_gt_m_exact:     .asciz "glob_match exact"
str_gt_m_short:     .asciz "glob_match short"
str_gt_m_long:      .asciz "glob_match long"
str_gt_m_qlit_no:   .asciz "glob_match '?' literal no"
str_gt_m_qlit_yes:  .asciz "glob_match '?' literal yes"
str_gt_m_star_e:    .asciz "glob_match('*', '')"
str_gt_m_star_h:    .asciz "glob_match('*', 'hello')"
str_gt_m_3star_e:   .asciz "glob_match('***', '')"
str_gt_m_ext_ok:    .asciz "glob_match('*.txt', 'foo.txt')"
str_gt_m_ext_zero:  .asciz "glob_match('*.txt', '.txt')"
str_gt_m_ext_no:    .asciz "glob_match('*.txt', 'foo.txt2')"
str_gt_m_ab_zero:   .asciz "glob_match('a*b', 'ab')"
str_gt_m_ab_mid:    .asciz "glob_match('a*b', 'axxb')"
str_gt_m_ab_no:     .asciz "glob_match('a*b', 'axc')"
str_gt_m_multi_ok:  .asciz "glob_match('*a*a*b', 'aaaab')"
str_gt_m_sabs_ok:   .asciz "glob_match('*a*b', 'ababab')"
str_gt_m_sabs_no:   .asciz "glob_match('*a*b', 'ababa')"
str_gt_m_abc_ok:    .asciz "glob_match('a*b*c', 'abbc')"
str_gt_m_abc_no:    .asciz "glob_match('a*b*c', 'ac')"
str_gt_m_foos_exact:.asciz "glob_match('foo*', 'foo')"
str_gt_m_foos_more: .asciz "glob_match('foo*', 'foobar')"
str_gt_m_foos_short:.asciz "glob_match('foo*', 'fo')"
str_gt_m_abs_min:   .asciz "glob_match('a*b*', 'ab')"
str_gt_m_abs_mid:   .asciz "glob_match('a*b*', 'axby')"
str_gt_m_abs_no:    .asciz "glob_match('a*b*', 'axc')"
str_gt_m_a2b_zero:  .asciz "glob_match('a**b', 'ab')"
str_gt_m_a2b_mid:   .asciz "glob_match('a**b', 'axxb')"
str_gt_m_a2b_no:    .asciz "glob_match('a**b', 'axc')"
str_gt_m_case_lit:  .asciz "glob_match case lit"
str_gt_m_case_wild: .asciz "glob_match case wild"
str_gt_m_hi_ok:     .asciz "glob_match high-bit ok"
str_gt_m_hi_no:     .asciz "glob_match high-bit no"
str_gt_m_fp_ok:     .asciz "glob_match('*ab', 'abxab')"
str_gt_m_fp_no:     .asciz "glob_match('*ab', 'abxac')"
