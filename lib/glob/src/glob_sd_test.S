/*
 * ============================================================================
 * Oasis32 Glob Library (`oasis32_glob`) — Tier 2 OAFS Integration Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Safety-gated behind LBA-0 self-boot check; formats a fresh 128-sector OAFS
 * volume at LBA 2048 and exercises `glob_open` / `glob_next` across:
 *   - Literal paths (file, "/", missing)
 *   - Relative patterns with `..`
 *   - Leaf wildcards (files + dirs)
 *   - Intermediate wildcards (dirs only) + literal leaf
 *   - Multi-segment wildcards with literal middle (star/sub/star.txt)
 *   - Max wildcard depth (4 ok, 5 -> GLOB_ERR_TOO_MANY_WILDCARDS)
 *   - Unmatched wildcards and missing leading prefixes
 *   - Mutation safety (deleting yielded files between `glob_next` calls)
 *   - Invalid args & undersized output buffer
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "glob.h"
#include "oafs.h"
#include "path.h"
#include "test_harness.h"

#define GLOB_TEST_SUPER_LBA     2048
#define GLOB_TEST_SECTORS       128

.section .text

.global test_glob_sd
.type   test_glob_sd, @function
test_glob_sd:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      a0, tbl_glob_canaries
    call    test_canary_init_table

    /* Format fresh volume at LBA 2048 */
    la      a0, g_disk
    li      a1, GLOB_TEST_SUPER_LBA
    li      a2, GLOB_TEST_SECTORS
    la      a3, str_g_label
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_fmt

    /* Build test directory tree:
     *   /top.txt
     *   /a/1.txt (OAFS_TYPE_TEXT), /a/2.log, /a/sub/x.txt, /a/sub/y.txt
     *   /b/1.txt, /b/sub/z.txt
     *   /c/only.log
     *   /d1/d2/d3/d4/deep.txt
     */
    la      a0, g_disk
    la      a1, g_root
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_root

    la      a0, g_root
    li      a1, 0
    la      a2, str_g_top
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    /* /a and children */
    la      a0, g_root
    la      a1, g_dir_a
    la      a2, str_g_a
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_dir_a
    li      a1, 0
    la      a2, str_g_1txt
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_dir_a
    li      a1, 0
    la      a2, str_g_2log
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_dir_a
    la      a1, g_dir_sub
    la      a2, str_g_sub
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_dir_sub
    li      a1, 0
    la      a2, str_g_xtxt
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_dir_sub
    li      a1, 0
    la      a2, str_g_ytxt
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    /* /b and children */
    la      a0, g_root
    la      a1, g_dir_b
    la      a2, str_g_b
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_dir_b
    li      a1, 0
    la      a2, str_g_1txt
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_dir_b
    la      a1, g_tmp
    la      a2, str_g_sub
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_tmp
    li      a1, 0
    la      a2, str_g_ztxt
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    /* /c/only.log */
    la      a0, g_root
    la      a1, g_tmp
    la      a2, str_g_c
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_tmp
    li      a1, 0
    la      a2, str_g_onlylog
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    /* /d1/d2/d3/d4/deep.txt */
    la      a0, g_root
    la      a1, g_tmp
    la      a2, str_g_d1
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_tmp
    la      a1, g_tmp2
    la      a2, str_g_d2
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_tmp2
    la      a1, g_tmp
    la      a2, str_g_d3
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_tmp
    la      a1, g_tmp2
    la      a2, str_g_d4
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    la      a0, g_tmp2
    li      a1, 0
    la      a2, str_g_deep
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_seed

    /* ------------------------------------------------------------------------
     * 1. Literal paths: /a/1.txt (with file_type), /, /missing
     * ------------------------------------------------------------------------ */
    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_a1
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t1_open

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t1_m1
    TEST_ASSERT_EQ_IMM a2, OAFS_TYPE_TEXT, str_g_t1_type
    la      a0, g_out
    la      a1, str_g_pat_a1
    la      a2, str_g_t1_str
    call    test_assert_streq

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 0, str_g_t1_eof

    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_slash
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t1_root_open

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t1_root_m1
    andi    t0, a1, OAFS_FLAG_DIR
    TEST_ASSERT_NEZ t0, str_g_t1_root_dir

    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_miss
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t1_miss_open

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 0, str_g_t1_miss_eof

    /* ------------------------------------------------------------------------
     * 2. Relative + '..' resolution: cwd=/a/sub, pat=../*.txt -> /a/1.txt
     * ------------------------------------------------------------------------ */
    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_cwd_asub
    la      a3, str_g_pat_rel
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t2_open

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t2_m1
    la      a0, g_out
    la      a1, str_g_pat_a1
    la      a2, str_g_t2_str
    call    test_assert_streq

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 0, str_g_t2_eof

    /* ------------------------------------------------------------------------
     * 3. Intermediate wildcard (dirs only) + literal leaf: /<star>/1.txt
     *    Must skip /top.txt (file) and /c (no 1.txt), yielding /a/1.txt, /b/1.txt
     * ------------------------------------------------------------------------ */
    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_mid_lit
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t3_open

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t3_m1
    la      a0, g_out
    la      a1, str_g_pat_a1
    la      a2, str_g_t3_s1
    call    test_assert_streq

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t3_m2
    la      a0, g_out
    la      a1, str_g_exp_b1
    la      a2, str_g_t3_s2
    call    test_assert_streq

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 0, str_g_t3_eof

    /* ------------------------------------------------------------------------
     * 4. Multi-segment wildcard with literal middle: /<star>/sub/<star>.txt
     *    Yields /a/sub/x.txt, /a/sub/y.txt, /b/sub/z.txt
     * ------------------------------------------------------------------------ */
    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_multi
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t4_open

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t4_m1
    la      a0, g_out
    la      a1, str_g_exp_ax
    la      a2, str_g_t4_s1
    call    test_assert_streq

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t4_m2
    la      a0, g_out
    la      a1, str_g_exp_ay
    la      a2, str_g_t4_s2
    call    test_assert_streq

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t4_m3
    la      a0, g_out
    la      a1, str_g_exp_bz
    la      a2, str_g_t4_s3
    call    test_assert_streq

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 0, str_g_t4_eof

    /* ------------------------------------------------------------------------
     * 5. Max wildcard depth (4 ok -> /d1/d2/d3/d4, 5 -> TOO_MANY_WILDCARDS)
     * ------------------------------------------------------------------------ */
    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_4wc
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t5_open4

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t5_m1
    la      a0, g_out
    la      a1, str_g_exp_d4
    la      a2, str_g_t5_s1
    call    test_assert_streq

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 0, str_g_t5_eof

    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_5wc
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, GLOB_ERR_TOO_MANY_WILDCARDS, str_g_t5_5wc

    /* ------------------------------------------------------------------------
     * 6. Unmatched wildcards & missing leading prefix
     * ------------------------------------------------------------------------ */
    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_nomatch
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t6_open1

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 0, str_g_t6_eof1

    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_nopfx
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t6_open2

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 0, str_g_t6_eof2

    /* ------------------------------------------------------------------------
     * 7. Mutation safety: delete each yielded file in /a/sub/*.txt mid-iteration
     * ------------------------------------------------------------------------ */
    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_asub
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t7_open

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t7_m1
    la      a0, g_out
    la      a1, str_g_exp_ax
    la      a2, str_g_t7_s1
    call    test_assert_streq

    /* Delete x.txt while glob_ctx is live */
    la      a0, g_dir_sub
    la      a1, str_g_xtxt
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t7_del1

    /* Next match must still yield y.txt cleanly */
    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 1, str_g_t7_m2
    la      a0, g_out
    la      a1, str_g_exp_ay
    la      a2, str_g_t7_s2
    call    test_assert_streq

    la      a0, g_dir_sub
    la      a1, str_g_ytxt
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t7_del2

    la      a0, g_ctx
    la      a1, g_out
    li      a2, PATH_BUF_SIZE
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, 0, str_g_t7_eof

    /* ------------------------------------------------------------------------
     * 8. Error handling: NULL ctx & undersized out_path buffer
     * ------------------------------------------------------------------------ */
    li      a0, 0
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_a1
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_g_t8_null

    la      a0, g_ctx
    la      a1, g_disk
    la      a2, str_g_slash
    la      a3, str_g_pat_a1
    TEST_CALL glob_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_g_t8_open

    la      a0, g_ctx
    la      a1, g_out
    li      a2, 4                       /* too small for "/a/1.txt" */
    TEST_CALL glob_next
    TEST_ASSERT_EQ_IMM a0, PATH_ERR_TOO_LONG, str_g_t8_small

    la      a0, tbl_glob_canaries
    call    test_canary_check_table

    la      a0, str_pass_glob_t2
    call    test_pass

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_glob_sd, . - test_glob_sd

.section .rodata
str_pass_glob_t2:   .asciz "Tier 2 (oasis32_glob): multi-segment OAFS traversal & mutation safety"
str_g_label:        .asciz "GLOBTEST"
str_g_slash:        .asciz "/"
str_g_top:          .asciz "top.txt"
str_g_a:            .asciz "a"
str_g_b:            .asciz "b"
str_g_c:            .asciz "c"
str_g_sub:          .asciz "sub"
str_g_1txt:         .asciz "1.txt"
str_g_2log:         .asciz "2.log"
str_g_xtxt:         .asciz "x.txt"
str_g_ytxt:         .asciz "y.txt"
str_g_ztxt:         .asciz "z.txt"
str_g_onlylog:      .asciz "only.log"
str_g_d1:           .asciz "d1"
str_g_d2:           .asciz "d2"
str_g_d3:           .asciz "d3"
str_g_d4:           .asciz "d4"
str_g_deep:         .asciz "deep.txt"

str_g_cwd_asub:     .asciz "/a/sub"
str_g_pat_a1:       .asciz "/a/1.txt"
str_g_pat_miss:     .asciz "/missing"
str_g_pat_rel:      .asciz "../*.txt"
str_g_pat_mid_lit:  .asciz "/*/1.txt"
str_g_pat_multi:    .asciz "/*/sub/*.txt"
str_g_pat_4wc:      .asciz "/*/*/*/*"
str_g_pat_5wc:      .asciz "/*/*/*/*/*"
str_g_pat_nomatch:  .asciz "/a/*.nope"
str_g_pat_nopfx:    .asciz "/no_such_dir/*"
str_g_pat_asub:     .asciz "/a/sub/*.txt"

str_g_exp_b1:       .asciz "/b/1.txt"
str_g_exp_ax:       .asciz "/a/sub/x.txt"
str_g_exp_ay:       .asciz "/a/sub/y.txt"
str_g_exp_bz:       .asciz "/b/sub/z.txt"
str_g_exp_d4:       .asciz "/d1/d2/d3/d4"

str_g_fmt:          .asciz "glob_sd format"
str_g_root:         .asciz "glob_sd root"
str_g_seed:         .asciz "glob_sd seed"
str_g_t1_open:      .asciz "glob T1 open /a/1.txt"
str_g_t1_m1:        .asciz "glob T1 match /a/1.txt"
str_g_t1_type:      .asciz "glob T1 file_type"
str_g_t1_str:       .asciz "glob T1 path /a/1.txt"
str_g_t1_eof:       .asciz "glob T1 eof"
str_g_t1_root_open: .asciz "glob T1 open /"
str_g_t1_root_m1:   .asciz "glob T1 match /"
str_g_t1_root_dir:  .asciz "glob T1 / is dir"
str_g_t1_miss_open: .asciz "glob T1 open /missing"
str_g_t1_miss_eof:  .asciz "glob T1 /missing eof"
str_g_t2_open:      .asciz "glob T2 open ../*.txt"
str_g_t2_m1:        .asciz "glob T2 match"
str_g_t2_str:       .asciz "glob T2 path"
str_g_t2_eof:       .asciz "glob T2 eof"
str_g_t3_open:      .asciz "glob T3 open /*/1.txt"
str_g_t3_m1:        .asciz "glob T3 m1"
str_g_t3_s1:        .asciz "glob T3 s1"
str_g_t3_m2:        .asciz "glob T3 m2"
str_g_t3_s2:        .asciz "glob T3 s2"
str_g_t3_eof:       .asciz "glob T3 eof"
str_g_t4_open:      .asciz "glob T4 open /*/sub/*.txt"
str_g_t4_m1:        .asciz "glob T4 m1"
str_g_t4_s1:        .asciz "glob T4 s1"
str_g_t4_m2:        .asciz "glob T4 m2"
str_g_t4_s2:        .asciz "glob T4 s2"
str_g_t4_m3:        .asciz "glob T4 m3"
str_g_t4_s3:        .asciz "glob T4 s3"
str_g_t4_eof:       .asciz "glob T4 eof"
str_g_t5_open4:     .asciz "glob T5 open 4 wildcards"
str_g_t5_m1:        .asciz "glob T5 m1"
str_g_t5_s1:        .asciz "glob T5 s1"
str_g_t5_eof:       .asciz "glob T5 eof"
str_g_t5_5wc:       .asciz "glob T5 5 wildcards err"
str_g_t6_open1:     .asciz "glob T6 open nomatch"
str_g_t6_eof1:      .asciz "glob T6 eof nomatch"
str_g_t6_open2:     .asciz "glob T6 open nopfx"
str_g_t6_eof2:      .asciz "glob T6 eof nopfx"
str_g_t7_open:      .asciz "glob T7 open mutation"
str_g_t7_m1:        .asciz "glob T7 m1"
str_g_t7_s1:        .asciz "glob T7 s1"
str_g_t7_del1:      .asciz "glob T7 del x.txt"
str_g_t7_m2:        .asciz "glob T7 m2"
str_g_t7_s2:        .asciz "glob T7 s2"
str_g_t7_del2:      .asciz "glob T7 del y.txt"
str_g_t7_eof:       .asciz "glob T7 eof"
str_g_t8_null:      .asciz "glob T8 null ctx"
str_g_t8_open:      .asciz "glob T8 open small"
str_g_t8_small:     .asciz "glob T8 small out buf"

str_g_can_ctx:      .asciz "glob g_ctx canary"
str_g_can_out:      .asciz "glob g_out canary"

.balign 4
tbl_glob_canaries:
    .word   g_ctx, GLOB_CTX_SIZE, str_g_can_ctx
    .word   g_out, PATH_BUF_SIZE, str_g_can_out
    .word   0,     0,             0

.section .bss
.balign 4
g_disk:             .space OAFS_DISK_SIZE
g_root:             .space OAFS_FILE_SIZE
g_dir_a:            .space OAFS_FILE_SIZE
g_dir_b:            .space OAFS_FILE_SIZE
g_dir_sub:          .space OAFS_FILE_SIZE
g_tmp:              .space OAFS_FILE_SIZE
g_tmp2:             .space OAFS_FILE_SIZE

TEST_GUARDED_BUF g_ctx, GLOB_CTX_SIZE
TEST_GUARDED_BUF g_out, PATH_BUF_SIZE
