/*
 * ============================================================================
 * Oasis32 DOS Utility Library (`oasis32_dos_util`) — Tier 1 Pure Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Hermetic RAM-only unit tests for the pure helpers in `lib/dos/src/dos_util.S`:
 *   - dos_util_err_str
 *   - dos_util_path_basename
 *   - dos_util_path_is_same_or_ancestor
 *   - dos_util_path_same_parent
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "oafs.h"
#include "path.h"
#include "test_harness.h"

.section .text

.global test_dos_util_unit
.type   test_dos_util_unit, @function
test_dos_util_unit:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* ------------------------------------------------------------------------
     * 1. dos_util_err_str
     * ------------------------------------------------------------------------ */
    li      a0, OAFS_ERR_NOT_FOUND
    TEST_CALL dos_util_err_str
    la      a1, str_exp_not_found
    la      a2, str_lbl_err_nf
    call    test_assert_streq

    li      a0, OAFS_ERR_EXISTS
    TEST_CALL dos_util_err_str
    la      a1, str_exp_exists
    la      a2, str_lbl_err_ex
    call    test_assert_streq

    li      a0, OAFS_ERR_NO_SPACE
    TEST_CALL dos_util_err_str
    la      a1, str_exp_no_space
    la      a2, str_lbl_err_ns
    call    test_assert_streq

    li      a0, OAFS_ERR_NOT_EMPTY
    TEST_CALL dos_util_err_str
    la      a1, str_exp_not_empty
    la      a2, str_lbl_err_ne
    call    test_assert_streq

    li      a0, OAFS_ERR_CORRUPT
    TEST_CALL dos_util_err_str
    la      a1, str_exp_corrupt
    la      a2, str_lbl_err_co
    call    test_assert_streq

    li      a0, OAFS_ERR_READ_ONLY
    TEST_CALL dos_util_err_str
    la      a1, str_exp_ro
    la      a2, str_lbl_err_ro
    call    test_assert_streq

    li      a0, ERR_NO_DEVICE
    TEST_CALL dos_util_err_str
    la      a1, str_exp_no_dev
    la      a2, str_lbl_err_nd
    call    test_assert_streq

    li      a0, ERR_IO
    TEST_CALL dos_util_err_str
    la      a1, str_exp_io
    la      a2, str_lbl_err_io
    call    test_assert_streq

    li      a0, PATH_ERR_TOO_LONG
    TEST_CALL dos_util_err_str
    la      a1, str_exp_too_long
    la      a2, str_lbl_err_tl
    call    test_assert_streq

    li      a0, ERR_INVALID_ARG
    TEST_CALL dos_util_err_str
    la      a1, str_exp_invalid
    la      a2, str_lbl_err_inv
    call    test_assert_streq

    li      a0, -999
    TEST_CALL dos_util_err_str
    la      a1, str_exp_invalid
    la      a2, str_lbl_err_unk
    call    test_assert_streq

    /* ------------------------------------------------------------------------
     * 2. dos_util_path_basename
     * ------------------------------------------------------------------------ */
    la      a0, str_p_root
    TEST_CALL dos_util_path_basename
    la      a1, str_empty
    la      a2, str_lbl_base_root
    call    test_assert_streq

    la      a0, str_p_foo
    TEST_CALL dos_util_path_basename
    la      a1, str_exp_foo
    la      a2, str_lbl_base_foo
    call    test_assert_streq

    la      a0, str_p_deep
    TEST_CALL dos_util_path_basename
    la      a1, str_exp_c_txt
    la      a2, str_lbl_base_deep
    call    test_assert_streq

    /* ------------------------------------------------------------------------
     * 3. dos_util_path_is_same_or_ancestor
     * ------------------------------------------------------------------------ */
    la      a0, str_p_root
    la      a1, str_p_root
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_rr

    la      a0, str_p_root
    la      a1, str_p_ab
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_rchild

    la      a0, str_p_a
    la      a1, str_p_a
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_same

    la      a0, str_p_a
    la      a1, str_p_ab
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_child

    la      a0, str_p_a
    la      a1, str_p_deep
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_deep

    la      a0, str_p_a
    la      a1, str_p_a_prefix_trap
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_anc_prefix

    la      a0, str_p_ab
    la      a1, str_p_a
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_anc_rev

    la      a0, str_p_a
    la      a1, str_p_root
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_anc_aroot

    /* ------------------------------------------------------------------------
     * 4. dos_util_path_same_parent
     * ------------------------------------------------------------------------ */
    la      a0, str_p_a
    la      a1, str_p_foo
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_sp_root

    la      a0, str_p_dir_a
    la      a1, str_p_dir_b
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_sp_dir

    la      a0, str_p_dir_a
    la      a1, str_p_a
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_sp_diff_depth

    la      a0, str_p_dir1_a
    la      a1, str_p_dir2_a
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_sp_diff_name

    la      a0, str_p_d_a
    la      a1, str_p_dd_a
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_sp_prefix

    la      a0, str_pass_dos_util
    call    test_pass

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_dos_util_unit, . - test_dos_util_unit

.section .rodata
str_pass_dos_util:      .asciz "Tier 1 (dos_util): err_str, basename, ancestor, same_parent"

str_exp_not_found:      .asciz "Not found.\n"
str_exp_exists:         .asciz "Already exists.\n"
str_exp_no_space:       .asciz "Disk full.\n"
str_exp_not_empty:      .asciz "Directory not empty.\n"
str_exp_corrupt:        .asciz "Filesystem corrupt.\n"
str_exp_ro:             .asciz "Volume is read-only.\n"
str_exp_no_dev:         .asciz "No disk inserted.\n"
str_exp_io:             .asciz "Disk I/O error.\n"
str_exp_too_long:       .asciz "Path or name too long.\n"
str_exp_invalid:        .asciz "Invalid path or argument.\n"

str_empty:              .asciz ""
str_p_root:             .asciz "/"
str_p_foo:              .asciz "/foo"
str_exp_foo:            .asciz "foo"
str_p_deep:             .asciz "/a/b/c.txt"
str_exp_c_txt:          .asciz "c.txt"
str_p_a:                .asciz "/a"
str_p_ab:               .asciz "/a/b"
str_p_a_prefix_trap:    .asciz "/ab"
str_p_dir_a:            .asciz "/dir/a"
str_p_dir_b:            .asciz "/dir/b"
str_p_dir1_a:           .asciz "/dir1/a"
str_p_dir2_a:           .asciz "/dir2/a"
str_p_d_a:              .asciz "/d/a"
str_p_dd_a:             .asciz "/dd/a"

str_lbl_err_nf:         .asciz "dos_util_err_str(NOT_FOUND)"
str_lbl_err_ex:         .asciz "dos_util_err_str(EXISTS)"
str_lbl_err_ns:         .asciz "dos_util_err_str(NO_SPACE)"
str_lbl_err_ne:         .asciz "dos_util_err_str(NOT_EMPTY)"
str_lbl_err_co:         .asciz "dos_util_err_str(CORRUPT)"
str_lbl_err_ro:         .asciz "dos_util_err_str(READ_ONLY)"
str_lbl_err_nd:         .asciz "dos_util_err_str(NO_DEVICE)"
str_lbl_err_io:         .asciz "dos_util_err_str(ERR_IO)"
str_lbl_err_tl:         .asciz "dos_util_err_str(TOO_LONG)"
str_lbl_err_inv:        .asciz "dos_util_err_str(INVALID_ARG)"
str_lbl_err_unk:        .asciz "dos_util_err_str(unknown)"
str_lbl_base_root:      .asciz "dos_util_path_basename(/)"
str_lbl_base_foo:       .asciz "dos_util_path_basename(/foo)"
str_lbl_base_deep:      .asciz "dos_util_path_basename(/a/b/c.txt)"
str_lbl_anc_rr:         .asciz "dos_util_path_is_same_or_ancestor(/,/)"
str_lbl_anc_rchild:     .asciz "dos_util_path_is_same_or_ancestor(/,/a/b)"
str_lbl_anc_same:       .asciz "dos_util_path_is_same_or_ancestor(/a,/a)"
str_lbl_anc_child:      .asciz "dos_util_path_is_same_or_ancestor(/a,/a/b)"
str_lbl_anc_deep:       .asciz "dos_util_path_is_same_or_ancestor(/a,/a/b/c.txt)"
str_lbl_anc_prefix:     .asciz "dos_util_path_is_same_or_ancestor(/a,/ab)"
str_lbl_anc_rev:        .asciz "dos_util_path_is_same_or_ancestor(/a/b,/a)"
str_lbl_anc_aroot:      .asciz "dos_util_path_is_same_or_ancestor(/a,/)"
str_lbl_sp_root:        .asciz "dos_util_path_same_parent(/a,/foo)"
str_lbl_sp_dir:         .asciz "dos_util_path_same_parent(/dir/a,/dir/b)"
str_lbl_sp_diff_depth:  .asciz "dos_util_path_same_parent(/dir/a,/a)"
str_lbl_sp_diff_name:   .asciz "dos_util_path_same_parent(/dir1/a,/dir2/a)"
str_lbl_sp_prefix:      .asciz "dos_util_path_same_parent(/d/a,/dd/a)"
