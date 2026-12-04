/*
 * ============================================================================
 * Oasis32 Path Library (`oasis32_path`) — Phase 7 Test Suite (`oafs_test`)
 * ============================================================================
 * Implements all unit and OasisFS integration test cases from
 * `docs/Paths.md` Appendix A (A.1 through A.6):
 *   A.1  path_is_absolute
 *   A.2  path_validate
 *   A.3  path_normalize (absolute, relative, dot-prefixed, in-place, bounds)
 *   A.4  path_resolve   (relative, absolute, unnormalized base, bounds/errors)
 *   A.5  path_next_component (multi, single, root/empty, slashes, bounds)
 *   A.6  End-to-end single-pass traversal + OasisFS create/read/delete
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "oafs.h"
#include "path.h"

.macro PASSERT_EQ got, exp, lbl
    beq     \got, \exp, 1f
    mv      t5, \got
    mv      t6, \exp
    la      a0, \lbl
    mv      a1, t5
    mv      a2, t6
    j       test_fail
1:
.endm

.macro PASSERT_EQ_IMM got, imm, lbl
    mv      t5, \got
    li      t6, \imm
    beq     t5, t6, 1f
    la      a0, \lbl
    mv      a1, t5
    mv      a2, t6
    j       test_fail
1:
.endm

.macro PASSERT_NEZ val, lbl
    bnez    \val, 1f
    la      a0, \lbl
    li      a1, 0
    li      a2, 1
    j       test_fail
1:
.endm

.section .text

/* ============================================================================
 * Internal Helper: ptest_strcpy(a0 = dst, a1 = src)
 *   Copies NUL-terminated string `src` to `dst`. Leaf function.
 * ============================================================================ */
ptest_strcpy:
.Lptsc_loop:
    lbu     t0, 0(a1)
    sb      t0, 0(a0)
    beqz    t0, .Lptsc_done
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       .Lptsc_loop
.Lptsc_done:
    ret

/* ============================================================================
 * Internal Helper: ptest_strlen(a0 = s) -> a0 = len
 *   Leaf function.
 * ============================================================================ */
ptest_strlen:
    mv      t0, a0
.Lptsl_loop:
    lbu     t1, 0(t0)
    beqz    t1, .Lptsl_done
    addi    t0, t0, 1
    j       .Lptsl_loop
.Lptsl_done:
    sub     a0, t0, a0
    ret

/* ============================================================================
 * Internal Helper: ptest_walk_to_parent(a0 = disk, a1 = abs_path,
 *                                       a2 = out_parent_dir, a3 = out_leaf_48)
 *   Single-pass traversal per `docs/Paths.md §6`: opens root and descends
 *   through all intermediate components so `out_parent_dir` is positioned on
 *   the parent directory and `out_leaf_48` holds the final component name.
 *   Asserts every step succeeds.
 * ============================================================================ */
ptest_walk_to_parent:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* disk */
    sw      s1, 36(sp)                  /* cursor */
    sw      s2, 32(sp)                  /* out_parent_dir */
    sw      s3, 28(sp)                  /* out_leaf_48 */
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3

    mv      a0, s0
    mv      a1, s2
    call    oafs_file_open_root
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_open_root

.Lwalk_loop:
    mv      a0, s1
    mv      a1, s3
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    bltz    a0, .Lwalk_err
    beqz    a0, .Lwalk_done             /* final component -> s2 is parent! */

    /* Intermediate component: descend via oafs_dir_open */
    mv      s1, a0                      /* advance cursor */
    mv      a0, s2                      /* dir_file */
    la      a1, ptest_tmp_file          /* out_file */
    mv      a2, s3                      /* component name */
    call    oafs_dir_open
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_descend_open
    andi    t0, a1, OAFS_FLAG_DIR
    PASSERT_NEZ t0, str_a6_descend_isdir

    /* Copy 12-byte oafs_file handle ptest_tmp_file -> out_parent_dir */
    la      t0, ptest_tmp_file
    lw      t1, 0(t0)
    lw      t2, 4(t0)
    lw      t3, 8(t0)
    sw      t1, 0(s2)
    sw      t2, 4(s2)
    sw      t3, 8(s2)
    j       .Lwalk_loop

.Lwalk_err:
    mv      a1, a0
    la      a0, str_a6_next_comp
    li      a2, 0
    j       test_fail

.Lwalk_done:
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret

/* ============================================================================
 * Public: test_phase7_path()
 *   Runs Appendix A.1–A.6 tests and reports Phase 7 pass.
 * ============================================================================ */
.global test_phase7_path
.type   test_phase7_path, @function
test_phase7_path:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)

    /* ------------------------------------------------------------------------
     * A.1 — path_is_absolute
     * ------------------------------------------------------------------------ */
    la      a0, str_p_root
    call    path_is_absolute
    PASSERT_EQ_IMM a0, 1, str_a1_root

    la      a0, str_p_ab
    call    path_is_absolute
    PASSERT_EQ_IMM a0, 1, str_a1_ab

    la      a0, str_p_rel_a
    call    path_is_absolute
    PASSERT_EQ_IMM a0, 0, str_a1_rel

    la      a0, str_p_dot
    call    path_is_absolute
    PASSERT_EQ_IMM a0, 0, str_a1_dot

    la      a0, str_p_dotdot
    call    path_is_absolute
    PASSERT_EQ_IMM a0, 0, str_a1_dotdot

    la      a0, str_p_empty
    call    path_is_absolute
    PASSERT_EQ_IMM a0, 0, str_a1_empty

    li      a0, 0
    call    path_is_absolute
    PASSERT_EQ_IMM a0, 0, str_a1_null

    /* ------------------------------------------------------------------------
     * A.2 — path_validate
     * ------------------------------------------------------------------------ */
    /* Table of valid absolute paths -> ERR_OK, a1 = 1 */
    la      s0, tbl_val_abs
.La2_abs_loop:
    lw      a0, 0(s0)
    beqz    a0, .La2_rel_start
    call    path_validate
    PASSERT_EQ_IMM a0, ERR_OK, str_a2_val_abs_rc
    PASSERT_EQ_IMM a1, 1, str_a2_val_abs_flag
    addi    s0, s0, 4
    j       .La2_abs_loop

.La2_rel_start:
    /* Table of valid relative paths -> ERR_OK, a1 = 0 */
    la      s0, tbl_val_rel
.La2_rel_loop:
    lw      a0, 0(s0)
    beqz    a0, .La2_inv_start
    call    path_validate
    PASSERT_EQ_IMM a0, ERR_OK, str_a2_val_rel_rc
    PASSERT_EQ_IMM a1, 0, str_a2_val_rel_flag
    addi    s0, s0, 4
    j       .La2_rel_loop

.La2_inv_start:
    /* NULL -> ERR_INVALID_ARG */
    li      a0, 0
    call    path_validate
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a2_null

    /* Table of invalid paths -> ERR_INVALID_ARG */
    la      s0, tbl_val_invalid
.La2_inv_loop:
    lw      a0, 0(s0)
    beqz    a0, .La2_long_start
    call    path_validate
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a2_invalid
    addi    s0, s0, 4
    j       .La2_inv_loop

.La2_long_start:
    /* Table of overlong component paths (48 chars) -> PATH_ERR_TOO_LONG */
    la      s0, tbl_val_too_long
.La2_long_loop:
    lw      a0, 0(s0)
    beqz    a0, .La3_start
    call    path_validate
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a2_too_long
    addi    s0, s0, 4
    j       .La2_long_loop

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
    call    path_normalize
    mv      s3, a0                      /* got len */

    mv      a0, s2
    call    ptest_strlen                /* exp len */
    PASSERT_EQ s3, a0, str_a3_norm_len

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
    call    ptest_strcpy

    la      a0, ptest_buf_a
    la      a1, ptest_buf_a
    li      a2, PATH_BUF_SIZE
    call    path_normalize
    mv      s3, a0

    mv      a0, s2
    call    ptest_strlen
    PASSERT_EQ s3, a0, str_a3_ip_len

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
    call    path_normalize
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a3_null_dst

    /* dst_size == 0 -> ERR_INVALID_ARG */
    la      a0, str_p_ab
    la      a1, ptest_buf_a
    li      a2, 0
    call    path_normalize
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a3_zero_sz

    /* Exact-fit dst_size == out_len + 1 ("/a/c" len 4, dst_size = 5) -> 4 */
    la      a0, str_n_abs_mix
    la      a1, ptest_buf_a
    li      a2, 5
    call    path_normalize
    PASSERT_EQ_IMM a0, 4, str_a3_exact_fit
    la      a0, ptest_buf_a
    la      a1, str_exp_ac
    la      a2, str_a3_exact_str
    call    test_assert_streq

    /* Off-by-one dst_size == out_len ("/a/c" len 4, dst_size = 4) -> TOO_LONG */
    la      a0, str_n_abs_mix
    la      a1, ptest_buf_a
    li      a2, 4
    call    path_normalize
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a3_off_by_one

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
    call    path_normalize
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a3_gt_pathmax

    /* Invalid src propagation */
    la      a0, str_p_empty
    la      a1, ptest_buf_a
    li      a2, PATH_BUF_SIZE
    call    path_normalize
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a3_prop_inv

    la      a0, str_p_abs_48
    la      a1, ptest_buf_a
    li      a2, PATH_BUF_SIZE
    call    path_normalize
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a3_prop_long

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
    call    path_resolve
    mv      s4, a0
    mv      a0, s3
    call    ptest_strlen
    PASSERT_EQ s4, a0, str_a4_res_len

    la      a0, ptest_buf_a
    mv      a1, s3
    la      a2, str_a4_res_str
    call    test_assert_streq

    addi    s0, s0, 12
    j       .La4_loop

.La4_extra:
    /* Exact-fit when base_abs ("/a/b/c", len 6) > resolved ("/x", len 2) */
    la      a0, str_r_abc
    la      a1, str_r_up2_x
    la      a2, ptest_buf_a
    li      a3, 3                       /* exact fit for "/x\0" */
    call    path_resolve
    PASSERT_EQ_IMM a0, 2, str_a4_shrink_len
    la      a0, ptest_buf_a
    la      a1, str_exp_x
    la      a2, str_a4_shrink_str
    call    test_assert_streq

    /* Relative base_abs -> ERR_INVALID_ARG */
    la      a0, str_r_rel_base
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_rel_base

    /* NULL / empty / zero dst_size -> ERR_INVALID_ARG */
    li      a0, 0
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_null_base

    la      a0, str_p_root
    li      a1, 0
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_null_path

    la      a0, str_p_root
    la      a1, str_r_ls
    li      a2, 0
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_null_dst

    la      a0, str_p_root
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, 0
    call    path_resolve
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a4_zero_sz

    /* dst_size too small: "/usr/bin/ls" (len 11) into dst_size = 11 -> TOO_LONG */
    la      a0, str_r_usrbin
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, 11
    call    path_resolve
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a4_small_dst

    /* Combined length > PATH_MAX (255): 240-byte base + 20-byte rel -> TOO_LONG */
    /* Truncate ptest_long_buf at 240 bytes (6 * 40) */
    la      t0, ptest_long_buf
    sb      zero, 240(t0)
    la      a0, ptest_long_buf
    la      a1, str_r_20chars
    la      a2, ptest_buf_b
    li      a3, 300
    call    path_resolve
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a4_gt_pathmax

    /* Overlong component in base_abs or path -> PATH_ERR_TOO_LONG */
    la      a0, str_p_abs_48
    la      a1, str_r_ls
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a4_base_48

    la      a0, str_p_root
    la      a1, str_p_rel_48
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a4_path_48

    /* ------------------------------------------------------------------------
     * A.5 — path_next_component
     * ------------------------------------------------------------------------ */
    /* Multi-component "/a/b/c" */
    la      a0, str_r_abc
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_NEZ a0, str_a5_abc_1_cur
    PASSERT_EQ_IMM a1, 1, str_a5_abc_1_len
    mv      s0, a0
    la      a0, ptest_comp_buf
    la      a1, str_p_rel_a
    la      a2, str_a5_abc_1_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_NEZ a0, str_a5_abc_2_cur
    PASSERT_EQ_IMM a1, 1, str_a5_abc_2_len
    mv      s0, a0
    la      a0, ptest_comp_buf
    la      a1, str_c_b
    la      a2, str_a5_abc_2_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_EQ_IMM a0, 0, str_a5_abc_3_cur
    PASSERT_EQ_IMM a1, 1, str_a5_abc_3_len
    la      a0, ptest_comp_buf
    la      a1, str_c_c
    la      a2, str_a5_abc_3_str
    call    test_assert_streq

    /* Single-component "/foo" */
    la      a0, str_c_slash_foo
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_EQ_IMM a0, 0, str_a5_foo_cur
    PASSERT_EQ_IMM a1, 3, str_a5_foo_len
    la      a0, ptest_comp_buf
    la      a1, str_c_foo
    la      a2, str_a5_foo_str
    call    test_assert_streq

    /* Root "/" and empty "" */
    la      a0, str_p_root
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_EQ_IMM a0, 0, str_a5_root_cur
    PASSERT_EQ_IMM a1, 0, str_a5_root_len
    la      t0, ptest_comp_buf
    lbu     t0, 0(t0)
    PASSERT_EQ_IMM t0, 0, str_a5_root_nul

    la      a0, str_p_empty
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_EQ_IMM a0, 0, str_a5_empty_cur
    PASSERT_EQ_IMM a1, 0, str_a5_empty_len

    /* Redundant & trailing slashes "//a///b//" */
    la      a0, str_c_slashes
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_NEZ a0, str_a5_sl_1_cur
    mv      s0, a0
    la      a0, ptest_comp_buf
    la      a1, str_p_rel_a
    la      a2, str_a5_sl_1_str
    call    test_assert_streq

    mv      a0, s0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_EQ_IMM a0, 0, str_a5_sl_2_cur
    la      a0, ptest_comp_buf
    la      a1, str_c_b
    la      a2, str_a5_sl_2_str
    call    test_assert_streq

    /* 47-char component: size 48 succeeds, size 47 -> TOO_LONG */
    la      a0, str_p_abs_47
    la      a1, ptest_comp_buf
    li      a2, 48
    call    path_next_component
    PASSERT_EQ_IMM a0, 0, str_a5_47_ok_cur
    PASSERT_EQ_IMM a1, 47, str_a5_47_ok_len

    la      a0, str_p_abs_47
    la      a1, ptest_comp_buf
    li      a2, 47
    call    path_next_component
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a5_47_small

    /* 48-char component -> PATH_ERR_TOO_LONG */
    la      a0, str_p_abs_48
    la      a1, ptest_comp_buf
    li      a2, 64
    call    path_next_component
    PASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_a5_48_long

    /* NULL / zero size -> ERR_INVALID_ARG */
    li      a0, 0
    la      a1, ptest_comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a5_null_cur

    la      a0, str_p_ab
    li      a1, 0
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a5_null_dst

    la      a0, str_p_ab
    la      a1, ptest_comp_buf
    li      a2, 0
    call    path_next_component
    PASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_a5_zero_sz

    /* ------------------------------------------------------------------------
     * A.6 — End-to-End oasis32_path + oasis32_oafs Integration
     * ------------------------------------------------------------------------ */
    /* Format disk_a (super_lba = 2048, remainder of card) so we have ample free blocks */
    la      a0, disk_a
    li      a1, 2048
    li      a2, 0
    li      a3, 0
    call    oafs_disk_format
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_format

    /* 1. Create "/p1" (dir) */
    la      a0, str_p_root
    la      a1, str_a6_p1
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, 3, str_a6_res_p1

    la      a0, disk_a
    la      a1, ptest_buf_a
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent

    la      a0, ptest_dir_file
    li      a1, 0
    la      a2, ptest_comp_buf
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_cr_p1

    /* 2. Create "/p1/p2" (dir) */
    la      a0, str_a6_abs_p1
    la      a1, str_a6_p2
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, 6, str_a6_res_p2

    la      a0, disk_a
    la      a1, ptest_buf_a
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent

    la      a0, ptest_dir_file
    li      a1, 0
    la      a2, ptest_comp_buf
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_cr_p2

    /* 3. Create "/p1/p2/file.txt" and write "path-ok" (7 bytes) */
    la      a0, str_p_root
    la      a1, str_a6_full_file
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, 15, str_a6_res_file

    la      a0, disk_a
    la      a1, ptest_buf_a
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent

    la      a0, ptest_dir_file
    la      a1, ptest_leaf_file
    la      a2, ptest_comp_buf
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_cr_file

    la      a0, ptest_leaf_file
    la      a1, str_a6_payload
    li      a2, 7
    call    oafs_file_write
    PASSERT_EQ_IMM a0, 7, str_a6_wr_file

    /* 4. Resolve relative "../p2/./file.txt" from base "/p1/p2", open & read */
    la      a0, str_a6_abs_p2
    la      a1, str_a6_rel_lookup
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    PASSERT_EQ_IMM a0, 15, str_a6_res_rel

    la      a0, disk_a
    la      a1, ptest_buf_a
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent

    la      a0, ptest_dir_file
    la      a1, ptest_leaf_file
    la      a2, ptest_comp_buf
    call    oafs_dir_open
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_open_file

    la      a0, ptest_leaf_file
    la      a1, ptest_buf_b
    li      a2, 7
    call    oafs_file_read
    PASSERT_EQ_IMM a0, 7, str_a6_rd_file
    la      t0, ptest_buf_b
    sb      zero, 7(t0)

    la      a0, ptest_buf_b
    la      a1, str_a6_payload
    la      a2, str_a6_verify_data
    call    test_assert_streq

    /* 5. Clean up: delete "/p1/p2/file.txt", "/p1/p2", "/p1" */
    la      a0, disk_a
    la      a1, str_a6_full_file
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent
    la      a0, ptest_dir_file
    la      a1, ptest_comp_buf
    call    oafs_dir_delete
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_del_file

    la      a0, disk_a
    la      a1, str_a6_abs_p2
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent
    la      a0, ptest_dir_file
    la      a1, ptest_comp_buf
    call    oafs_dir_delete
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_del_p2

    la      a0, disk_a
    la      a1, str_a6_abs_p1
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent
    la      a0, ptest_dir_file
    la      a1, ptest_comp_buf
    call    oafs_dir_delete
    PASSERT_EQ_IMM a0, ERR_OK, str_a6_del_p1

    la      a0, str_pass_p7
    call    test_pass

    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Read-Only Test Data & Tables
 * ============================================================================ */
.section .rodata

str_pass_p7:            .asciz "Phase 7: oasis32_path unit & OasisFS traversal"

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

/* --- Integration Strings (A.6) --- */
str_a6_p1:              .asciz "p1"
str_a6_p2:              .asciz "p2"
str_a6_abs_p1:          .asciz "/p1"
str_a6_abs_p2:          .asciz "/p1/p2"
str_a6_full_file:       .asciz "/p1/p2/file.txt"
str_a6_rel_lookup:      .asciz "../p2/./file.txt"
str_a6_payload:         .asciz "path-ok"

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
str_a1_root:            .asciz "P7 A.1 is_abs('/')"
str_a1_ab:              .asciz "P7 A.1 is_abs('/a/b')"
str_a1_rel:             .asciz "P7 A.1 is_abs('a')"
str_a1_dot:             .asciz "P7 A.1 is_abs('.')"
str_a1_dotdot:          .asciz "P7 A.1 is_abs('..')"
str_a1_empty:           .asciz "P7 A.1 is_abs('')"
str_a1_null:            .asciz "P7 A.1 is_abs(NULL)"

str_a2_val_abs_rc:      .asciz "P7 A.2 validate abs rc"
str_a2_val_abs_flag:    .asciz "P7 A.2 validate abs flag"
str_a2_val_rel_rc:      .asciz "P7 A.2 validate rel rc"
str_a2_val_rel_flag:    .asciz "P7 A.2 validate rel flag"
str_a2_null:            .asciz "P7 A.2 validate(NULL)"
str_a2_invalid:         .asciz "P7 A.2 validate invalid"
str_a2_too_long:        .asciz "P7 A.2 validate 48-char"

str_a3_norm_len:        .asciz "P7 A.3 normalize len"
str_a3_norm_str:        .asciz "P7 A.3 normalize str"
str_a3_ip_len:          .asciz "P7 A.3 in-place len"
str_a3_ip_str:          .asciz "P7 A.3 in-place str"
str_a3_null_dst:        .asciz "P7 A.3 normalize dst=NULL"
str_a3_zero_sz:         .asciz "P7 A.3 normalize size=0"
str_a3_exact_fit:       .asciz "P7 A.3 normalize exact fit"
str_a3_exact_str:       .asciz "P7 A.3 normalize exact str"
str_a3_off_by_one:      .asciz "P7 A.3 normalize off-by-one"
str_a3_gt_pathmax:      .asciz "P7 A.3 normalize >PATH_MAX"
str_a3_prop_inv:        .asciz "P7 A.3 normalize prop inv"
str_a3_prop_long:       .asciz "P7 A.3 normalize prop 48"

str_a4_res_len:         .asciz "P7 A.4 resolve len"
str_a4_res_str:         .asciz "P7 A.4 resolve str"
str_a4_shrink_len:      .asciz "P7 A.4 resolve shrink len"
str_a4_shrink_str:      .asciz "P7 A.4 resolve shrink str"
str_a4_rel_base:        .asciz "P7 A.4 resolve rel base"
str_a4_null_base:       .asciz "P7 A.4 resolve base=NULL"
str_a4_null_path:       .asciz "P7 A.4 resolve path=NULL"
str_a4_null_dst:        .asciz "P7 A.4 resolve dst=NULL"
str_a4_zero_sz:         .asciz "P7 A.4 resolve size=0"
str_a4_small_dst:       .asciz "P7 A.4 resolve small dst"
str_a4_gt_pathmax:      .asciz "P7 A.4 resolve >PATH_MAX"
str_a4_base_48:         .asciz "P7 A.4 resolve base 48"
str_a4_path_48:         .asciz "P7 A.4 resolve path 48"

str_a5_abc_1_cur:       .asciz "P7 A.5 '/a/b/c' step 1 cur"
str_a5_abc_1_len:       .asciz "P7 A.5 '/a/b/c' step 1 len"
str_a5_abc_1_str:       .asciz "P7 A.5 '/a/b/c' step 1 str"
str_a5_abc_2_cur:       .asciz "P7 A.5 '/a/b/c' step 2 cur"
str_a5_abc_2_len:       .asciz "P7 A.5 '/a/b/c' step 2 len"
str_a5_abc_2_str:       .asciz "P7 A.5 '/a/b/c' step 2 str"
str_a5_abc_3_cur:       .asciz "P7 A.5 '/a/b/c' step 3 cur"
str_a5_abc_3_len:       .asciz "P7 A.5 '/a/b/c' step 3 len"
str_a5_abc_3_str:       .asciz "P7 A.5 '/a/b/c' step 3 str"
str_a5_foo_cur:         .asciz "P7 A.5 '/foo' cur"
str_a5_foo_len:         .asciz "P7 A.5 '/foo' len"
str_a5_foo_str:         .asciz "P7 A.5 '/foo' str"
str_a5_root_cur:        .asciz "P7 A.5 '/' cur"
str_a5_root_len:        .asciz "P7 A.5 '/' len"
str_a5_root_nul:        .asciz "P7 A.5 '/' nul"
str_a5_empty_cur:       .asciz "P7 A.5 '' cur"
str_a5_empty_len:       .asciz "P7 A.5 '' len"
str_a5_sl_1_cur:        .asciz "P7 A.5 '//a///b//' 1 cur"
str_a5_sl_1_str:        .asciz "P7 A.5 '//a///b//' 1 str"
str_a5_sl_2_cur:        .asciz "P7 A.5 '//a///b//' 2 cur"
str_a5_sl_2_str:        .asciz "P7 A.5 '//a///b//' 2 str"
str_a5_47_ok_cur:       .asciz "P7 A.5 47-char ok cur"
str_a5_47_ok_len:       .asciz "P7 A.5 47-char ok len"
str_a5_47_small:        .asciz "P7 A.5 47-char size=47"
str_a5_48_long:         .asciz "P7 A.5 48-char too long"
str_a5_null_cur:        .asciz "P7 A.5 cursor=NULL"
str_a5_null_dst:        .asciz "P7 A.5 dst=NULL"
str_a5_zero_sz:         .asciz "P7 A.5 size=0"

str_a6_format:          .asciz "P7 A.6 disk_format"
str_a6_open_root:       .asciz "P7 A.6 open_root"
str_a6_next_comp:       .asciz "P7 A.6 next_component"
str_a6_descend_open:    .asciz "P7 A.6 descend dir_open"
str_a6_descend_isdir:   .asciz "P7 A.6 descend is_dir"
str_a6_res_p1:          .asciz "P7 A.6 resolve /p1"
str_a6_cr_p1:           .asciz "P7 A.6 create /p1"
str_a6_res_p2:          .asciz "P7 A.6 resolve /p1/p2"
str_a6_cr_p2:           .asciz "P7 A.6 create /p1/p2"
str_a6_res_file:        .asciz "P7 A.6 resolve file.txt"
str_a6_cr_file:         .asciz "P7 A.6 create file.txt"
str_a6_wr_file:         .asciz "P7 A.6 write file.txt"
str_a6_res_rel:         .asciz "P7 A.6 resolve ../p2/./file.txt"
str_a6_open_file:       .asciz "P7 A.6 open file.txt"
str_a6_rd_file:         .asciz "P7 A.6 read file.txt"
str_a6_verify_data:     .asciz "P7 A.6 verify payload"
str_a6_del_file:        .asciz "P7 A.6 delete file.txt"
str_a6_del_p2:          .asciz "P7 A.6 delete /p1/p2"
str_a6_del_p1:          .asciz "P7 A.6 delete /p1"

/* ============================================================================
 * Uninitialized Test Buffers (`.bss`)
 * ============================================================================ */
.section .bss
.balign 4
ptest_dir_file:
    .space  OAFS_FILE_SIZE
.balign 4
ptest_leaf_file:
    .space  OAFS_FILE_SIZE
.balign 4
ptest_tmp_file:
    .space  OAFS_FILE_SIZE
.balign 4
ptest_comp_buf:
    .space  64
.balign 4
ptest_buf_a:
    .space  320
.balign 4
ptest_buf_b:
    .space  320
.balign 4
ptest_long_buf:
    .space  320
