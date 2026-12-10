/*
 * ============================================================================
 * Oasis32 Path Library (`oasis32_path`) — Tier 1 Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Hermetic RAM-only unit tests (zero SD/OAFS dependency) covering
 * `docs/helpfiles/paths-api.txt` cases A.1 through A.5:
 *   A.1  path_is_absolute
 *   A.2  path_validate
 *   A.3  path_normalize (absolute, relative, dot-prefixed, in-place, bounds)
 *   A.4  path_resolve   (relative, absolute, unnormalized base, bounds/errors)
 *   A.5  path_next_component (multi, single, root/empty, slashes, bounds)
 *
 * (A.6 end-to-end OasisFS traversal lives in `lib/oafs/src/oafs_sd_test.S`.)
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "path.h"
#include "strings.h"
#include "test_harness.h"

.section .text

/* ============================================================================
 * Public: test_path_unit()
 *   Runs hermetic A.1-A.5 path unit tests and reports pass.
 * ============================================================================ */
.global test_path_unit
.type   test_path_unit, @function
test_path_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)

    la      a0, tbl_path_canaries
    call    test_canary_init_table

    /* ------------------------------------------------------------------------
     * A.1 — path_is_absolute
     * ------------------------------------------------------------------------ */
    la      a0, str_p_root
    TEST_CALL path_is_absolute
    TEST_ASSERT_EQ_IMM a0, 1, str_a1_root

    la      a0, str_p_ab
    TEST_CALL path_is_absolute
    TEST_ASSERT_EQ_IMM a0, 1, str_a1_ab

    la      a0, str_p_rel_a
    TEST_CALL path_is_absolute
    TEST_ASSERT_EQ_IMM a0, 0, str_a1_rel

    la      a0, str_p_dot
    TEST_CALL path_is_absolute
    TEST_ASSERT_EQ_IMM a0, 0, str_a1_dot

    la      a0, str_p_dotdot
    TEST_CALL path_is_absolute
    TEST_ASSERT_EQ_IMM a0, 0, str_a1_dotdot

    la      a0, str_p_empty
    TEST_CALL path_is_absolute
    TEST_ASSERT_EQ_IMM a0, 0, str_a1_empty

    li      a0, 0
    TEST_CALL path_is_absolute
    TEST_ASSERT_EQ_IMM a0, 0, str_a1_null

    /* ------------------------------------------------------------------------
     * A.2 — path_validate
     * ------------------------------------------------------------------------ */
    /* Table of valid absolute paths -> ERR_OK, a1 = 1 */
    la      s0, tbl_val_abs
.La2_abs_loop:
    lw      a0, 0(s0)
    beqz    a0, .La2_rel_start
    TEST_CALL path_validate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a2_val_abs_rc
    TEST_ASSERT_EQ_IMM a1, 1, str_a2_val_abs_flag
    addi    s0, s0, 4
    j       .La2_abs_loop

.La2_rel_start:
    /* Table of valid relative paths -> ERR_OK, a1 = 0 */
    la      s0, tbl_val_rel
.La2_rel_loop:
    lw      a0, 0(s0)
    beqz    a0, .La2_inv_start
    TEST_CALL path_validate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a2_val_rel_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_a2_val_rel_flag
    addi    s0, s0, 4
    j       .La2_rel_loop

.La2_inv_start:
    /* NULL -> ERR_INVALID_ARG */
    li      a0, 0
    TEST_CALL path_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a2_null

    /* Table of invalid paths -> ERR_INVALID_ARG */
    la      s0, tbl_val_invalid
.La2_inv_loop:
    lw      a0, 0(s0)
    beqz    a0, .La2_long_start
    TEST_CALL path_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a2_invalid
    addi    s0, s0, 4
    j       .La2_inv_loop

.La2_long_start:
    /* Table of overlong component paths (48 chars) -> PATH_ERR_TOO_LONG */
    la      s0, tbl_val_too_long
.La2_long_loop:
    lw      a0, 0(s0)
    beqz    a0, .La2_gt_pathmax
    TEST_CALL path_validate
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a2_too_long
    addi    s0, s0, 4
    j       .La2_long_loop

.La2_gt_pathmax:
    /* Total length > PATH_MAX (260 B) with valid <=47 B components -> ERR_OK
     * (unnormalized input may exceed 255 B before collapsing '..'/'//'). */
    la      t0, ptest_long_buf
    li      t1, 0
    li      t2, 260
    li      t3, '/'
    li      t4, 'a'
.La2_build_260:
    bgeu    t1, t2, .La2_build_260_done
    add     t5, t0, t1
    sb      t3, 0(t5)
    sb      t4, 1(t5)
    addi    t1, t1, 2
    j       .La2_build_260
.La2_build_260_done:
    add     t5, t0, t2
    sb      zero, 0(t5)
    mv      a0, t0
    TEST_CALL path_validate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a2_gt255_rc
    TEST_ASSERT_EQ_IMM a1, 1, str_a2_gt255_abs

    /* ------------------------------------------------------------------------
     * A.3 — path_normalize
     * ------------------------------------------------------------------------ */
.La3_start:
    /* Table of (src, expected_str) pairs */
    la      s0, tbl_norm_cases
.La3_loop:
    lw      s1, 0(s0)                   /* src */
    beqz    s1, .La3_inplace
    lw      s2, 4(s0)                   /* expected */

    mv      a0, s1
    la      a1, ptest_buf_a
    li      a2, PATH_BUF_SIZE
    TEST_CALL path_normalize
    mv      s3, a0                      /* got len */

    mv      a0, s2
    call    str_len                     /* exp len */
    TEST_ASSERT_EQ s3, a0, str_a3_norm_len

    la      a0, ptest_buf_a
    mv      a1, s2
    la      a2, str_a3_norm_str
    call    test_assert_streq

    addi    s0, s0, 8
    j       .La3_loop

.La3_inplace:
    /* In-place aliasing (src == dst) */
    la      s0, tbl_norm_inplace
.La3_ip_loop:
    lw      s1, 0(s0)                   /* src */
    beqz    s1, .La3_bounds
    lw      s2, 4(s0)                   /* expected */

    la      a0, ptest_buf_a
    mv      a1, s1
    li      a2, PATH_BUF_SIZE
    call    str_copy

    la      a0, ptest_buf_a
    la      a1, ptest_buf_a
    li      a2, PATH_BUF_SIZE
    TEST_CALL path_normalize
    mv      s3, a0

    mv      a0, s2
    call    str_len
    TEST_ASSERT_EQ s3, a0, str_a3_ip_len

    la      a0, ptest_buf_a
    mv      a1, s2
    la      a2, str_a3_ip_str
    call    test_assert_streq

    addi    s0, s0, 8
    j       .La3_ip_loop

.La3_bounds:
    /* dst == NULL -> ERR_INVALID_ARG */
    la      a0, str_p_ab
    li      a1, 0
    li      a2, PATH_BUF_SIZE
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a3_null_dst

    /* dst_size == 0 -> ERR_INVALID_ARG */
    la      a0, str_p_ab
    la      a1, ptest_buf_a
    li      a2, 0
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a3_zero_sz

    /* src == NULL -> ERR_INVALID_ARG */
    li      a0, 0
    la      a1, ptest_buf_a
    li      a2, PATH_BUF_SIZE
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a3_null_src

    /* dst_size == 1 -> PATH_ERR_TOO_LONG (even "/" needs 2 bytes) */
    la      a0, ptest_buf_a
    li      a1, 1
    call    test_canary_init
    la      a0, str_p_root
    la      a1, ptest_buf_a
    li      a2, 1
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a3_sz1
    la      a0, ptest_buf_a
    li      a1, 1
    la      a2, str_p_can_norm1
    call    test_canary_check
    la      a0, ptest_buf_a
    li      a1, 320
    call    test_canary_init

    /* Exact-fit dst_size == out_len + 1 ("/a/c" len 4, dst_size = 5) -> 4 */
    la      a0, ptest_buf_a
    li      a1, 5
    call    test_canary_init
    la      a0, str_n_abs_mix
    la      a1, ptest_buf_a
    li      a2, 5
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, 4, str_a3_exact_fit
    la      a0, ptest_buf_a
    li      a1, 5
    la      a2, str_p_can_norm5
    call    test_canary_check
    la      a0, ptest_buf_a
    la      a1, str_exp_ac
    la      a2, str_a3_exact_str
    call    test_assert_streq

    /* Off-by-one dst_size == out_len ("/a/c" len 4, dst_size = 4) -> TOO_LONG */
    la      a0, ptest_buf_a
    li      a1, 4
    call    test_canary_init
    la      a0, str_n_abs_mix
    la      a1, ptest_buf_a
    li      a2, 4
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a3_off_by_one
    la      a0, ptest_buf_a
    li      a1, 4
    la      a2, str_p_can_norm4
    call    test_canary_check
    la      a0, ptest_buf_a
    li      a1, 320
    call    test_canary_init

    /* Output > PATH_MAX (255) even with dst_size = 300 -> PATH_ERR_TOO_LONG */
    /* Build 7 segments of "/<39 'x'>" = 7 * 40 = 280 chars in ptest_long_buf */
    la      t0, ptest_long_buf
    li      t1, 7
.La3_build_seg:
    li      t2, PATH_SEP
    sb      t2, 0(t0)
    addi    t0, t0, 1
    li      t2, 39
    li      t3, 0x78                    /* 'x' */
.La3_build_ch:
    sb      t3, 0(t0)
    addi    t0, t0, 1
    addi    t2, t2, -1
    bnez    t2, .La3_build_ch
    addi    t1, t1, -1
    bnez    t1, .La3_build_seg
    sb      zero, 0(t0)

    la      a0, ptest_long_buf
    la      a1, ptest_buf_b
    li      a2, 300
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a3_gt_pathmax

    /* Exact PATH_MAX (255-char) valid path: truncate ptest_long_buf at 255 */
    la      t0, ptest_long_buf
    sb      zero, 255(t0)               /* 6*(40) + "/<14 'x'>" = 255 chars */
    la      a0, ptest_long_buf
    TEST_CALL path_validate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a3_exact_255_val
    TEST_ASSERT_EQ_IMM a1, 1, str_a3_exact_255_abs

    la      a0, ptest_buf_b
    li      a1, PATH_BUF_SIZE           /* 256 bytes exact fit for 255 + NUL */
    call    test_canary_init
    la      a0, ptest_long_buf
    la      a1, ptest_buf_b
    li      a2, PATH_BUF_SIZE
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, PATH_MAX, str_a3_exact_255_len
    la      a0, ptest_buf_b
    li      a1, PATH_BUF_SIZE
    la      a2, str_p_can_255
    call    test_canary_check
    la      a0, ptest_buf_b
    la      a1, ptest_long_buf
    la      a2, str_a3_exact_255_str
    call    test_assert_streq
    la      a0, ptest_buf_b
    li      a1, 320
    call    test_canary_init

    /* Invalid src propagation */
    la      a0, str_p_empty
    la      a1, ptest_buf_a
    li      a2, PATH_BUF_SIZE
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a3_prop_inv

    la      a0, str_p_abs_48
    la      a1, ptest_buf_a
    li      a2, PATH_BUF_SIZE
    TEST_CALL path_normalize
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a3_prop_long

    /* ------------------------------------------------------------------------
     * A.4 — path_resolve
     * ------------------------------------------------------------------------ */
    la      s0, tbl_res_cases
.La4_loop:
    lw      s1, 0(s0)                   /* base_abs */
    beqz    s1, .La4_extra
    lw      s2, 4(s0)                   /* path */
    lw      s3, 8(s0)                   /* expected */

    mv      a0, s1
    mv      a1, s2
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    mv      s4, a0
    mv      a0, s3
    call    str_len
    TEST_ASSERT_EQ s4, a0, str_a4_res_len

    la      a0, ptest_buf_a
    mv      a1, s3
    la      a2, str_a4_res_str
    call    test_assert_streq

    addi    s0, s0, 12
    j       .La4_loop

.La4_extra:
    /* Exact-fit when base_abs ("/a/b/c", len 6) > resolved ("/x", len 2) */
    la      a0, ptest_buf_a
    li      a1, 3
    call    test_canary_init
    la      a0, str_r_abc
    la      a1, str_r_up2_x
    la      a2, ptest_buf_a
    li      a3, 3                       /* exact fit for "/x\0" */
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, 2, str_a4_shrink_len
    la      a0, ptest_buf_a
    li      a1, 3
    la      a2, str_p_can_res3
    call    test_canary_check
    la      a0, ptest_buf_a
    la      a1, str_exp_x
    la      a2, str_a4_shrink_str
    call    test_assert_streq
    la      a0, ptest_buf_a
    li      a1, 320
    call    test_canary_init

    /* Relative base_abs -> ERR_INVALID_ARG */
    la      a0, str_r_rel_base
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_rel_base

    /* NULL / empty / zero dst_size -> ERR_INVALID_ARG */
    li      a0, 0
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_null_base

    la      a0, str_p_root
    li      a1, 0
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_null_path

    la      a0, str_p_root
    la      a1, str_r_ls
    li      a2, 0
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_null_dst

    la      a0, str_p_root
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, 0
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_zero_sz

    /* Empty base_abs or empty path -> ERR_INVALID_ARG */
    la      a0, str_p_empty
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_empty_base

    la      a0, str_p_root
    la      a1, str_p_empty
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_empty_path

    /* dst_size == 1 -> PATH_ERR_TOO_LONG */
    la      a0, ptest_buf_a
    li      a1, 1
    call    test_canary_init
    la      a0, str_p_root
    la      a1, str_p_dot
    la      a2, ptest_buf_a
    li      a3, 1
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a4_sz1
    la      a0, ptest_buf_a
    li      a1, 1
    la      a2, str_p_can_res1
    call    test_canary_check
    la      a0, ptest_buf_a
    li      a1, 320
    call    test_canary_init

    /* In-place aliasing: dst == base_abs and dst == path */
    la      a0, ptest_buf_a
    la      a1, str_r_usrbin
    li      a2, PATH_BUF_SIZE
    call    str_copy
    la      a0, ptest_buf_a
    la      a1, str_r_up_lib_oafs
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, 13, str_a4_alias_base_len
    la      a0, ptest_buf_a
    la      a1, str_r_usrlib_oafs
    la      a2, str_a4_alias_base_str
    call    test_assert_streq

    la      a0, ptest_buf_a
    la      a1, str_r_up_lib_oafs
    li      a2, PATH_BUF_SIZE
    call    str_copy
    la      a0, str_r_usrbin
    la      a1, ptest_buf_a
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, 13, str_a4_alias_path_len
    la      a0, ptest_buf_a
    la      a1, str_r_usrlib_oafs
    la      a2, str_a4_alias_path_str
    call    test_assert_streq

    /* In-place aliasing on absolute-path branch: dst == path and dst == base == path */
    la      a0, ptest_buf_a
    la      a1, str_n_ip_abs
    li      a2, PATH_BUF_SIZE
    call    str_copy
    la      a0, str_r_usrbin
    la      a1, ptest_buf_a
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, 4, str_a4_alias_abs_len
    la      a0, ptest_buf_a
    la      a1, str_exp_ac
    la      a2, str_a4_alias_abs_str
    call    test_assert_streq

    la      a0, ptest_buf_a
    la      a1, str_n_ip_abs
    li      a2, PATH_BUF_SIZE
    call    str_copy
    la      a0, ptest_buf_a
    la      a1, ptest_buf_a
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, 4, str_a4_alias_both_len
    la      a0, ptest_buf_a
    la      a1, str_exp_ac
    la      a2, str_a4_alias_both_str
    call    test_assert_streq

    /* dst_size too small: "/usr/bin/ls" (len 11) into dst_size = 11 -> TOO_LONG */
    la      a0, ptest_buf_a
    li      a1, 11
    call    test_canary_init
    la      a0, str_r_usrbin
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, 11
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a4_small_dst
    la      a0, ptest_buf_a
    li      a1, 11
    la      a2, str_p_can_res11
    call    test_canary_check
    la      a0, ptest_buf_a
    li      a1, 320
    call    test_canary_init

    /* Combined length > PATH_MAX (255): 240-byte base + 20-byte rel -> TOO_LONG */
    /* Truncate ptest_long_buf at 240 bytes (6 * 40) */
    la      t0, ptest_long_buf
    sb      zero, 240(t0)
    la      a0, ptest_long_buf
    la      a1, str_r_20chars
    la      a2, ptest_buf_b
    li      a3, 300
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a4_gt_pathmax

    /* Overlong component in base_abs or path -> PATH_ERR_TOO_LONG */
    la      a0, str_p_abs_48
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a4_base_48

    la      a0, str_p_root
    la      a1, str_p_rel_48
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a4_path_48

    /* Invalid base_abs (relative) + valid absolute path -> ERR_INVALID_ARG
     * (paths-api.txt requires validating base_abs even when path is absolute). */
    la      a0, str_p_rel_abc
    la      a1, str_p_ab
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_inv_base_abs_path

    /* ------------------------------------------------------------------------
     * A.5 — path_next_component
     * ------------------------------------------------------------------------ */
    /* Multi-component "/a/b/c" */
    la      a0, str_r_abc
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_NEZ a0, str_a5_abc_1_cur
    TEST_ASSERT_EQ_IMM a1, 1, str_a5_abc_1_len
    mv      s0, a0
    la      a0, ptest_comp_buf
    la      a1, str_p_rel_a
    la      a2, str_a5_abc_1_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_NEZ a0, str_a5_abc_2_cur
    TEST_ASSERT_EQ_IMM a1, 1, str_a5_abc_2_len
    mv      s0, a0
    la      a0, ptest_comp_buf
    la      a1, str_c_b
    la      a2, str_a5_abc_2_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, 0, str_a5_abc_3_cur
    TEST_ASSERT_EQ_IMM a1, 1, str_a5_abc_3_len
    la      a0, ptest_comp_buf
    la      a1, str_c_c
    la      a2, str_a5_abc_3_str
    call    test_assert_streq

    /* Single-component "/foo" */
    la      a0, str_c_slash_foo
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, 0, str_a5_foo_cur
    TEST_ASSERT_EQ_IMM a1, 3, str_a5_foo_len
    la      a0, ptest_comp_buf
    la      a1, str_c_foo
    la      a2, str_a5_foo_str
    call    test_assert_streq

    /* Root "/" and empty "" */
    la      a0, str_p_root
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, 0, str_a5_root_cur
    TEST_ASSERT_EQ_IMM a1, 0, str_a5_root_len
    la      t0, ptest_comp_buf
    lbu     t0, 0(t0)
    TEST_ASSERT_EQ_IMM t0, 0, str_a5_root_nul

    /* Empty "" — poison comp_buf[0] first to ensure NUL is written */
    la      t0, ptest_comp_buf
    li      t1, 0xAA
    sb      t1, 0(t0)
    la      a0, str_p_empty
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, 0, str_a5_empty_cur
    TEST_ASSERT_EQ_IMM a1, 0, str_a5_empty_len
    la      t0, ptest_comp_buf
    lbu     t0, 0(t0)
    TEST_ASSERT_EQ_IMM t0, 0, str_a5_empty_nul

    /* Redundant & trailing slashes "//a///b//" */
    la      a0, str_c_slashes
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_NEZ a0, str_a5_sl_1_cur
    TEST_ASSERT_EQ_IMM a1, 1, str_a5_sl_1_len
    mv      s0, a0
    la      a0, ptest_comp_buf
    la      a1, str_p_rel_a
    la      a2, str_a5_sl_1_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, 0, str_a5_sl_2_cur
    TEST_ASSERT_EQ_IMM a1, 1, str_a5_sl_2_len
    la      a0, ptest_comp_buf
    la      a1, str_c_b
    la      a2, str_a5_sl_2_str
    call    test_assert_streq

    /* 47-char component: size 48 succeeds, size 47 -> TOO_LONG */
    la      a0, ptest_comp_buf
    li      a1, 48
    call    test_canary_init
    la      a0, str_p_abs_47
    la      a1, ptest_comp_buf
    li      a2, 48
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, 0, str_a5_47_ok_cur
    TEST_ASSERT_EQ_IMM a1, 47, str_a5_47_ok_len
    la      a0, ptest_comp_buf
    la      a1, str_p_abs_47
    addi    a1, a1, 1
    la      a2, str_a5_47_ok_str
    call    test_assert_streq
    la      a0, ptest_comp_buf
    li      a1, 48
    la      a2, str_p_can_c48
    call    test_canary_check

    la      a0, ptest_comp_buf
    li      a1, 47
    call    test_canary_init
    la      a0, str_p_abs_47
    la      a1, ptest_comp_buf
    li      a2, 47
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a5_47_small
    la      a0, ptest_comp_buf
    li      a1, 47
    la      a2, str_p_can_c47
    call    test_canary_check
    la      a0, ptest_comp_buf
    li      a1, 64
    call    test_canary_init

    /* 48-char component -> PATH_ERR_TOO_LONG */
    la      a0, str_p_abs_48
    la      a1, ptest_comp_buf
    li      a2, 64
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a5_48_long

    /* NULL / zero size -> ERR_INVALID_ARG */
    li      a0, 0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a5_null_cur

    la      a0, str_p_ab
    li      a1, 0
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a5_null_dst

    la      a0, str_p_ab
    la      a1, ptest_comp_buf
    li      a2, 0
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a5_zero_sz

    /* Relative path without leading '/': "a/b/c" */
    la      a0, str_p_rel_abc
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_NEZ a0, str_a5_rel_1_cur
    TEST_ASSERT_EQ_IMM a1, 1, str_a5_rel_1_len
    mv      s0, a0
    la      a0, ptest_comp_buf
    la      a1, str_p_rel_a
    la      a2, str_a5_rel_1_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_NEZ a0, str_a5_rel_2_cur
    TEST_ASSERT_EQ_IMM a1, 1, str_a5_rel_2_len
    mv      s0, a0
    la      a0, ptest_comp_buf
    la      a1, str_c_b
    la      a2, str_a5_rel_2_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    TEST_ASSERT_EQ_IMM a0, 0, str_a5_rel_3_cur
    TEST_ASSERT_EQ_IMM a1, 1, str_a5_rel_3_len
    la      a0, ptest_comp_buf
    la      a1, str_c_c
    la      a2, str_a5_rel_3_str
    call    test_assert_streq

    la      a0, tbl_path_canaries
    call    test_canary_check_table

    la      a0, str_pass_path
    call    test_pass

    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_path_unit, . - test_path_unit

/* ============================================================================
 * Read-Only Test Data & Tables
 * ============================================================================ */
.section .rodata

str_pass_path:          .asciz "Tier 1: oasis32_path unit tests"

/* --- Common Path Strings --- */
str_p_root:             .asciz "/"
str_p_ab:               .asciz "/a/b"
str_p_sl_ab:            .asciz "///a//b/"
str_p_abs_dot:          .asciz "/."
str_p_abs_dotdot:       .asciz "/.."
str_p_abs_47:           .asciz "/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
str_p_abs_48:           .asciz "/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
str_p_rel_48:           .asciz "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
str_p_nested_48:        .asciz "/a/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa/b"
str_p_rel_a:            .asciz "a"
str_p_dot:              .asciz "."
str_p_dotdot:           .asciz ".."
str_p_rel_abc:          .asciz "a/b/c"
str_p_rel_up_a_dot:     .asciz "../a/."
str_p_rel_edges:        .asciz " ~\\"
str_p_empty:            .asciz ""
str_p_ctrl01:           .byte  0x01, 0x00
str_p_ctrl1f:           .byte  0x1F, 0x00
str_p_tab:              .byte  'a', 0x09, 'b', 0x00
str_p_nl:               .byte  'a', 0x0A, 'b', 0x00
str_p_del:              .byte  'a', 0x7F, 0x00
str_p_hi80:             .byte  'a', 0x80, 0x00
str_p_hiff:             .byte  0xFF, 0x00

/* --- Normalization Inputs & Expected Outputs --- */
str_n_slashes3:         .asciz "///"
str_n_abs_mix:          .asciz "/a/b/../c/./"
str_n_abs_clamp1:       .asciz "/a/../../b"
str_n_abs_clamp2:       .asciz "/a/b/../../.."
str_n_rel_dot2:         .asciz "./."
str_n_rel_a_up:         .asciz "a/.."
str_n_rel_dot_a_up:     .asciz "./a/.."
str_n_rel_ab_sl:        .asciz "a//b/"
str_n_rel_up_ab_up:     .asciz "../a/b/.."
str_n_rel_a_up2_b:      .asciz "a/../../b"
str_n_rel_up2_a_up_b:   .asciz "../../a/../b"
str_n_rel_up2:          .asciz "../.."
str_n_dot3:             .asciz "/..."
str_n_hidden:           .asciz "/.hidden"
str_n_dot2foo:          .asciz "/..foo"
str_n_adot_bdot2:       .asciz "/a./b.."
str_n_ip_abs:           .asciz "/a/b/../c/"

str_exp_ac:             .asciz "/a/c"
str_exp_b:              .asciz "/b"
str_exp_ab_rel:         .asciz "a/b"
str_exp_up_a:           .asciz "../a"
str_exp_up_b:           .asciz "../b"
str_exp_up2_b:          .asciz "../../b"
str_exp_x:              .asciz "/x"

/* --- Resolution Inputs & Expected Outputs --- */
str_r_usrbin:           .asciz "/usr/bin"
str_r_ls:               .asciz "ls"
str_r_usrbin_ls:        .asciz "/usr/bin/ls"
str_r_up_lib_oafs:      .asciz "../lib/oafs"
str_r_usrlib_oafs:      .asciz "/usr/lib/oafs"
str_r_up4:              .asciz "../../../.."
str_r_docs_dos:         .asciz "docs/DOS.md"
str_r_abs_docs_dos:     .asciz "/docs/DOS.md"
str_r_unnorm_base:      .asciz "/a//b/./"
str_r_up_c:             .asciz "../c"
str_r_etc_cfg:          .asciz "/etc/config"
str_r_abs_ab_up_b:      .asciz "/a/../b/"
str_r_abc:              .asciz "/a/b/c"
str_r_up2_x:            .asciz "../../../x"
str_r_rel_base:         .asciz "usr/bin"
str_r_20chars:          .asciz "12345678901234567890"

/* --- Component Iteration Strings --- */
str_c_b:                .asciz "b"
str_c_c:                .asciz "c"
str_c_slash_foo:        .asciz "/foo"
str_c_foo:              .asciz "foo"
str_c_slashes:          .asciz "//a///b//"

/* --- Pointer Tables (4-byte aligned) --- */
.balign 4
tbl_val_abs:
    .word   str_p_root, str_p_ab, str_p_sl_ab, str_p_abs_dot
    .word   str_p_abs_dotdot, str_p_abs_47, 0

tbl_val_rel:
    .word   str_p_rel_a, str_p_dot, str_p_dotdot, str_p_rel_abc
    .word   str_p_rel_up_a_dot, str_p_rel_edges, 0

tbl_val_invalid:
    .word   str_p_empty, str_p_ctrl01, str_p_ctrl1f, str_p_tab
    .word   str_p_nl, str_p_del, str_p_hi80, str_p_hiff, 0

tbl_val_too_long:
    .word   str_p_abs_48, str_p_rel_48, str_p_nested_48, 0

tbl_norm_cases:
    .word   str_p_root,         str_p_root
    .word   str_n_slashes3,     str_p_root
    .word   str_p_abs_dot,      str_p_root
    .word   str_p_abs_dotdot,   str_p_root
    .word   str_n_abs_mix,      str_exp_ac
    .word   str_n_abs_clamp1,   str_exp_b
    .word   str_n_abs_clamp2,   str_p_root
    .word   str_p_dot,          str_p_dot
    .word   str_n_rel_dot2,     str_p_dot
    .word   str_n_rel_a_up,     str_p_dot
    .word   str_n_rel_dot_a_up, str_p_dot
    .word   str_n_rel_ab_sl,    str_exp_ab_rel
    .word   str_n_rel_up_ab_up, str_exp_up_a
    .word   str_n_rel_a_up2_b,  str_exp_up_b
    .word   str_n_rel_up2_a_up_b, str_exp_up2_b
    .word   str_p_dotdot,       str_p_dotdot
    .word   str_n_rel_up2,      str_n_rel_up2
    .word   str_n_dot3,         str_n_dot3
    .word   str_n_hidden,       str_n_hidden
    .word   str_n_dot2foo,      str_n_dot2foo
    .word   str_n_adot_bdot2,   str_n_adot_bdot2
    .word   0, 0

tbl_norm_inplace:
    .word   str_n_ip_abs,       str_exp_ac
    .word   str_n_rel_a_up2_b,  str_exp_up_b
    .word   str_n_rel_dot2,     str_p_dot
    .word   0, 0

tbl_res_cases:
    .word   str_r_usrbin,       str_r_ls,           str_r_usrbin_ls
    .word   str_r_usrbin,       str_r_up_lib_oafs,  str_r_usrlib_oafs
    .word   str_r_usrbin,       str_r_up4,          str_p_root
    .word   str_r_usrbin,       str_p_dot,          str_r_usrbin
    .word   str_p_root,         str_p_dot,          str_p_root
    .word   str_p_root,         str_p_dotdot,       str_p_root
    .word   str_p_root,         str_r_docs_dos,     str_r_abs_docs_dos
    .word   str_r_unnorm_base,  str_r_up_c,         str_exp_ac
    .word   str_r_usrbin,       str_r_etc_cfg,      str_r_etc_cfg
    .word   str_r_usrbin,       str_r_abs_ab_up_b,  str_exp_b
    .word   0, 0, 0

/* --- Assertion Labels --- */
str_a1_root:            .asciz "A.1 is_abs('/')"
str_a1_ab:              .asciz "A.1 is_abs('/a/b')"
str_a1_rel:             .asciz "A.1 is_abs('a')"
str_a1_dot:             .asciz "A.1 is_abs('.')"
str_a1_dotdot:          .asciz "A.1 is_abs('..')"
str_a1_empty:           .asciz "A.1 is_abs('')"
str_a1_null:            .asciz "A.1 is_abs(NULL)"

str_a2_val_abs_rc:      .asciz "A.2 validate abs rc"
str_a2_val_abs_flag:    .asciz "A.2 validate abs flag"
str_a2_val_rel_rc:      .asciz "A.2 validate rel rc"
str_a2_val_rel_flag:    .asciz "A.2 validate rel flag"
str_a2_null:            .asciz "A.2 validate(NULL)"
str_a2_invalid:         .asciz "A.2 validate invalid"
str_a2_too_long:        .asciz "A.2 validate 48-char"

str_a3_norm_len:        .asciz "A.3 normalize len"
str_a3_norm_str:        .asciz "A.3 normalize str"
str_a3_ip_len:          .asciz "A.3 in-place len"
str_a3_ip_str:          .asciz "A.3 in-place str"
str_a3_null_dst:        .asciz "A.3 normalize dst=NULL"
str_a3_zero_sz:         .asciz "A.3 normalize size=0"
str_a3_exact_fit:       .asciz "A.3 normalize exact fit"
str_a3_exact_str:       .asciz "A.3 normalize exact str"
str_a3_off_by_one:      .asciz "A.3 normalize off-by-one"
str_a3_gt_pathmax:      .asciz "A.3 normalize >PATH_MAX"
str_a3_prop_inv:        .asciz "A.3 normalize prop inv"
str_a3_prop_long:       .asciz "A.3 normalize prop 48"

str_a4_res_len:         .asciz "A.4 resolve len"
str_a4_res_str:         .asciz "A.4 resolve str"
str_a4_shrink_len:      .asciz "A.4 resolve shrink len"
str_a4_shrink_str:      .asciz "A.4 resolve shrink str"
str_a4_rel_base:        .asciz "A.4 resolve rel base"
str_a4_null_base:       .asciz "A.4 resolve base=NULL"
str_a4_null_path:       .asciz "A.4 resolve path=NULL"
str_a4_null_dst:        .asciz "A.4 resolve dst=NULL"
str_a4_zero_sz:         .asciz "A.4 resolve size=0"
str_a4_small_dst:       .asciz "A.4 resolve small dst"
str_a4_gt_pathmax:      .asciz "A.4 resolve >PATH_MAX"
str_a4_base_48:         .asciz "A.4 resolve base 48"
str_a4_path_48:         .asciz "A.4 resolve path 48"

str_a5_abc_1_cur:       .asciz "A.5 '/a/b/c' step 1 cur"
str_a5_abc_1_len:       .asciz "A.5 '/a/b/c' step 1 len"
str_a5_abc_1_str:       .asciz "A.5 '/a/b/c' step 1 str"
str_a5_abc_2_cur:       .asciz "A.5 '/a/b/c' step 2 cur"
str_a5_abc_2_len:       .asciz "A.5 '/a/b/c' step 2 len"
str_a5_abc_2_str:       .asciz "A.5 '/a/b/c' step 2 str"
str_a5_abc_3_cur:       .asciz "A.5 '/a/b/c' step 3 cur"
str_a5_abc_3_len:       .asciz "A.5 '/a/b/c' step 3 len"
str_a5_abc_3_str:       .asciz "A.5 '/a/b/c' step 3 str"
str_a5_foo_cur:         .asciz "A.5 '/foo' cur"
str_a5_foo_len:         .asciz "A.5 '/foo' len"
str_a5_foo_str:         .asciz "A.5 '/foo' str"
str_a5_root_cur:        .asciz "A.5 '/' cur"
str_a5_root_len:        .asciz "A.5 '/' len"
str_a5_root_nul:        .asciz "A.5 '/' nul"
str_a5_empty_cur:       .asciz "A.5 '' cur"
str_a5_empty_len:       .asciz "A.5 '' len"
str_a5_empty_nul:       .asciz "A.5 '' nul"
str_a5_sl_1_cur:        .asciz "A.5 '//a///b//' 1 cur"
str_a5_sl_1_len:        .asciz "A.5 '//a///b//' 1 len"
str_a5_sl_1_str:        .asciz "A.5 '//a///b//' 1 str"
str_a5_sl_2_cur:        .asciz "A.5 '//a///b//' 2 cur"
str_a5_sl_2_len:        .asciz "A.5 '//a///b//' 2 len"
str_a5_sl_2_str:        .asciz "A.5 '//a///b//' 2 str"
str_a5_47_ok_cur:       .asciz "A.5 47-char ok cur"
str_a5_47_ok_len:       .asciz "A.5 47-char ok len"
str_a5_47_ok_str:       .asciz "A.5 47-char ok str"
str_a2_gt255_rc:        .asciz "A.2 validate >255 rc"
str_a2_gt255_abs:       .asciz "A.2 validate >255 abs"
str_a4_inv_base_abs_path: .asciz "A.4 inv base + abs path"
str_a5_47_small:        .asciz "A.5 47-char size=47"
str_a5_48_long:         .asciz "A.5 48-char too long"
str_a5_null_cur:        .asciz "A.5 cursor=NULL"
str_a5_null_dst:        .asciz "A.5 dst=NULL"
str_a5_zero_sz:         .asciz "A.5 size=0"

str_p_can_norm5:        .asciz "canary: path_normalize(5)"
str_p_can_norm4:        .asciz "canary: path_normalize(4)"
str_p_can_res3:         .asciz "canary: path_resolve(3)"
str_p_can_res11:        .asciz "canary: path_resolve(11)"
str_p_can_c48:          .asciz "canary: path_next_comp(48)"
str_p_can_c47:          .asciz "canary: path_next_comp(47)"
str_p_can_comp:         .asciz "canary: ptest_comp_buf"
str_p_can_buf_a:        .asciz "canary: ptest_buf_a"
str_p_can_buf_b:        .asciz "canary: ptest_buf_b"
str_p_can_long:         .asciz "canary: ptest_long_buf"
str_a3_null_src:        .asciz "A.3 normalize src=NULL"
str_a3_sz1:             .asciz "A.3 normalize size=1"
str_p_can_norm1:        .asciz "canary: path_normalize(1)"
str_a3_exact_255_val:   .asciz "A.3 validate 255-char"
str_a3_exact_255_abs:   .asciz "A.3 validate 255 abs"
str_a3_exact_255_len:   .asciz "A.3 normalize 255 len"
str_a3_exact_255_str:   .asciz "A.3 normalize 255 str"
str_p_can_255:          .asciz "canary: path_normalize(256)"
str_a4_empty_base:      .asciz "A.4 resolve base=''"
str_a4_empty_path:      .asciz "A.4 resolve path=''"
str_a4_sz1:             .asciz "A.4 resolve size=1"
str_p_can_res1:         .asciz "canary: path_resolve(1)"
str_a4_alias_base_len:  .asciz "A.4 alias base len"
str_a4_alias_base_str:  .asciz "A.4 alias base str"
str_a4_alias_path_len:  .asciz "A.4 alias path len"
str_a4_alias_path_str:  .asciz "A.4 alias path str"
str_a4_alias_abs_len:   .asciz "A.4 alias abs path len"
str_a4_alias_abs_str:   .asciz "A.4 alias abs path str"
str_a4_alias_both_len:  .asciz "A.4 alias both len"
str_a4_alias_both_str:  .asciz "A.4 alias both str"
str_a5_rel_1_cur:       .asciz "A.5 'a/b/c' 1 cur"
str_a5_rel_1_len:       .asciz "A.5 'a/b/c' 1 len"
str_a5_rel_1_str:       .asciz "A.5 'a/b/c' 1 str"
str_a5_rel_2_cur:       .asciz "A.5 'a/b/c' 2 cur"
str_a5_rel_2_len:       .asciz "A.5 'a/b/c' 2 len"
str_a5_rel_2_str:       .asciz "A.5 'a/b/c' 2 str"
str_a5_rel_3_cur:       .asciz "A.5 'a/b/c' 3 cur"
str_a5_rel_3_len:       .asciz "A.5 'a/b/c' 3 len"
str_a5_rel_3_str:       .asciz "A.5 'a/b/c' 3 str"

.balign 4
tbl_path_canaries:
    .word   ptest_comp_buf, 64,  str_p_can_comp
    .word   ptest_buf_a,    320, str_p_can_buf_a
    .word   ptest_buf_b,    320, str_p_can_buf_b
    .word   ptest_long_buf, 320, str_p_can_long
    .word   0

/* ============================================================================
 * Uninitialized Test Buffers (`.bss`, guarded with 16-byte pre/post canaries)
 * ============================================================================ */
.section .bss
TEST_GUARDED_BUF ptest_comp_buf, 64
TEST_GUARDED_BUF ptest_buf_a,    320
TEST_GUARDED_BUF ptest_buf_b,    320
TEST_GUARDED_BUF ptest_long_buf, 320
