/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_rm` (Remove Files / Trees)
 * ============================================================================
 * Signature:
 *   dos_tool_rm(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = ops_ptr)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   rm [-r] <path ...>
 *
 * Supports multi-segment `*` wildcards via `oasis32_glob` (mutation-safe).
 * Fail-fast: stops immediately on the first error or unmatched wildcard.
 *
 * Reference: docs/helpfiles/rm.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "dos_tools.h"
#include "glob.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

#define RM_MAX_DEPTH            16

.section .text.dos_tool_rm, "ax", @progbits
.global dos_tool_rm
.type   dos_tool_rm, @function
dos_tool_rm:
    /* Stack layout (976 B, 16-byte aligned):
     *   [  0.. 15] dir_ctx  (16 B)
     *   [ 16.. 31] file_ctx (16 B)
     *   [ 32..287] path_buf (256 B)
     *   [288..335] name_buf (48 B)
     *   [336..927] glob_ctx (GLOB_CTX_SIZE = 592 B)
     *   [928..975] saved regs (ra, s0..s10 = 12 words = 48 B)
     */
    addi    sp, sp, -976
    sw      ra, 972(sp)
    sw      s0, 968(sp)                 /* disk */
    sw      s1, 964(sp)                 /* cwd */
    sw      s2, 960(sp)                 /* argc */
    sw      s3, 956(sp)                 /* argv */
    sw      s4, 952(sp)                 /* puts_fn */
    sw      s5, 948(sp)                 /* recursive (0 or 1) */
    sw      s6, 944(sp)                 /* arg index i */
    sw      s7, 940(sp)                 /* yield_fn */
    sw      s8, 936(sp)                 /* set_busy_fn */
    sw      s9, 932(sp)                 /* in_glob (0 or 1) */
    sw      s10, 928(sp)                /* matched_count */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)
    lw      s7, DOS_TOOL_OPS_OFF_YIELD(a4)
    lw      s8, DOS_TOOL_OPS_OFF_SET_BUSY(a4)

    li      t0, 2
    bltu    s2, t0, .Lrm_usage

    li      s5, 0                       /* recursive = 0 */
    li      s6, 1                       /* i = 1 */

    /* Check optional -r flag in argv[1] */
    lw      a0, 4(s3)
    la      a1, str_rm_flag_r
    call    str_eq
    beqz    a0, .Lrm_chk_unknown_flag

    li      s5, 1                       /* recursive = 1 */
    li      s6, 2                       /* i = 2 */
    li      t0, 3
    bltu    s2, t0, .Lrm_usage          /* `rm -r` with no paths */
    la      a0, str_rm_busy
    jalr    s8                          /* set busy prompt to "removing" */
    j       .Lrm_arg_loop

.Lrm_chk_unknown_flag:
    lw      t0, 4(s3)
    lbu     t0, 0(t0)
    li      t1, '-'
    beq     t0, t1, .Lrm_usage

.Lrm_arg_loop:
    bgeu    s6, s2, .Lrm_ok

    slli    t0, s6, 2
    add     t0, s3, t0
    lw      a0, 0(t0)                   /* argv[i] */
    call    glob_has_wildcard
    bnez    a0, .Lrm_glob_open

    /* Literal argument */
    li      s9, 0                       /* in_glob = 0 */
    slli    t0, s6, 2
    add     t0, s3, t0
    lw      a1, 0(t0)                   /* argv[i] */
    mv      a0, s1                      /* cwd */
    addi    a2, sp, 32                  /* path_buf */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lrm_err
    j       .Lrm_del_resolved

.Lrm_glob_open:
    li      s9, 1                       /* in_glob = 1 */
    li      s10, 0                      /* matched_count = 0 */
    slli    t0, s6, 2
    add     t0, s3, t0
    lw      a3, 0(t0)                   /* raw pattern */
    addi    a0, sp, 336                 /* glob_ctx */
    mv      a1, s0                      /* disk */
    mv      a2, s1                      /* cwd */
    call    glob_open
    bltz    a0, .Lrm_err

.Lrm_glob_next:
    addi    a0, sp, 336                 /* glob_ctx */
    addi    a1, sp, 32                  /* path_buf */
    li      a2, PATH_BUF_SIZE
    call    glob_next
    bltz    a0, .Lrm_err
    bnez    a0, .Lrm_glob_hit

    /* Glob exhausted: fail if 0 matches, else advance to next arg */
    beqz    s10, .Lrm_no_matches
    addi    s6, s6, 1
    j       .Lrm_arg_loop

.Lrm_glob_hit:
    addi    s10, s10, 1

.Lrm_del_resolved:
    /* Reject "/" explicitly before ancestor check */
    lbu     t0, 32(sp)
    li      t1, PATH_SEP
    bne     t0, t1, .Lrm_invalid
    lbu     t0, 33(sp)
    beqz    t0, .Lrm_invalid

    /* Walk to parent directory */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 32                  /* path_buf */
    mv      a2, sp                      /* dir_ctx */
    addi    a3, sp, 288                 /* name_buf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lrm_err

    /* Open target entry to inspect type */
    mv      a0, sp                      /* dir_ctx */
    addi    a1, sp, 16                  /* file_ctx */
    addi    a2, sp, 288                 /* name_buf */
    call    oafs_dir_open
    bltz    a0, .Lrm_err

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lrm_del_entry

    /* Target is a directory */
    beqz    s5, .Lrm_is_dir

    /* Guard against removing CWD or any ancestor of CWD */
    addi    a0, sp, 32                  /* path_buf */
    mv      a1, s1                      /* cwd */
    call    dos_util_path_is_same_or_ancestor
    bnez    a0, .Lrm_is_cwd

    /* Empty subtree recursively before deleting directory entry */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 16                  /* file_ctx (dir handle) */
    li      a2, 0                       /* depth = 0 */
    mv      a3, s7                      /* yield_fn */
    call    rm_delete_tree
    bltz    a0, .Lrm_err

.Lrm_del_entry:
    mv      a0, sp                      /* dir_ctx */
    addi    a1, sp, 288                 /* name_buf */
    call    oafs_dir_delete
    bltz    a0, .Lrm_err

    jalr    s7                          /* cooperative yield */
    bnez    s9, .Lrm_glob_next
    addi    s6, s6, 1
    j       .Lrm_arg_loop

.Lrm_no_matches:
    slli    t0, s6, 2
    add     t0, s3, t0
    lw      a0, 0(t0)                   /* raw pattern */
    mv      a1, s4                      /* puts_fn */
    call    dos_util_print_no_matches
    li      a0, 1
    j       .Lrm_ret

.Lrm_ok:
    li      a0, 0
    j       .Lrm_ret

.Lrm_usage:
    la      a0, str_rm_usage
    jalr    s4
    li      a0, 1
    j       .Lrm_ret

.Lrm_is_dir:
    la      a0, str_rm_err_dir
    jalr    s4
    li      a0, 1
    j       .Lrm_ret

.Lrm_is_cwd:
    la      a0, str_rm_err_cwd
    jalr    s4
    li      a0, 1
    j       .Lrm_ret

.Lrm_invalid:
    li      a0, ERR_INVALID_ARG
.Lrm_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lrm_ret:
    lw      s10, 928(sp)
    lw      s9, 932(sp)
    lw      s8, 936(sp)
    lw      s7, 940(sp)
    lw      s6, 944(sp)
    lw      s5, 948(sp)
    lw      s4, 952(sp)
    lw      s3, 956(sp)
    lw      s2, 960(sp)
    lw      s1, 964(sp)
    lw      s0, 968(sp)
    lw      ra, 972(sp)
    addi    sp, sp, 976
    ret
.size dos_tool_rm, . - dos_tool_rm

/* ============================================================================
 * Internal Helper: rm_delete_tree(a0 = disk, a1 = dir_handle, a2 = depth,
 *                                 a3 = yield_fn) -> a0 = ERR_OK or < 0
 * ============================================================================ */
.section .text.rm_delete_tree, "ax", @progbits
.type   rm_delete_tree, @function
rm_delete_tree:
    addi    sp, sp, -96
    sw      ra, 92(sp)
    sw      s0, 88(sp)
    sw      s1, 84(sp)
    sw      s2, 80(sp)
    sw      s3, 76(sp)

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3

    li      t0, RM_MAX_DEPTH
    bgeu    s2, t0, .Lrdt_too_deep

.Lrdt_loop:
    jalr    s3
    mv      a0, s1
    call    oafs_dir_rewind
    bltz    a0, .Lrdt_ret

    mv      a0, s1
    addi    a1, sp, 16
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lrdt_ok
    bltz    a0, .Lrdt_ret

    andi    t0, a2, OAFS_FLAG_DIR
    beqz    t0, .Lrdt_del

    mv      a0, s0
    mv      a2, a1
    mv      a1, sp
    call    oafs_file_open_lba
    bltz    a0, .Lrdt_ret

    mv      a0, s0
    mv      a1, sp
    addi    a2, s2, 1
    mv      a3, s3
    call    rm_delete_tree
    bltz    a0, .Lrdt_ret

.Lrdt_del:
    mv      a0, s1
    addi    a1, sp, 16
    call    oafs_dir_delete
    bltz    a0, .Lrdt_ret
    j       .Lrdt_loop

.Lrdt_ok:
    li      a0, ERR_OK
    j       .Lrdt_ret

.Lrdt_too_deep:
    li      a0, PATH_ERR_TOO_LONG

.Lrdt_ret:
    lw      s3, 76(sp)
    lw      s2, 80(sp)
    lw      s1, 84(sp)
    lw      s0, 88(sp)
    lw      ra, 92(sp)
    addi    sp, sp, 96
    ret
.size rm_delete_tree, . - rm_delete_tree

.section .rodata.dos_tool_rm, "a", @progbits
str_rm_flag_r:          .asciz "-r"
str_rm_busy:            .asciz "removing"
str_rm_usage:           .asciz "Usage: rm [-r] <path ...>\n"
str_rm_err_dir:         .asciz "Is a directory (use 'rm -r' or 'rmdir').\n"
str_rm_err_cwd:         .asciz "Cannot remove current directory.\n"
