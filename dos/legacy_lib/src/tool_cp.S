/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_cp` (Copy Files & Directory Trees)
 * ============================================================================
 * Signature:
 *   dos_tool_cp(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = ops_ptr)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   cp <src ...> <dst>
 *
 * Supports multi-segment `*` wildcards on source arguments via `oasis32_glob`
 * (fail-fast on first error or unmatched wildcard; multi-match glob requires
 * `<dst>` to be an existing directory before any copy begins).
 *
 * Reference: docs/helpfiles/cp.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "dos_tools.h"
#include "glob.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

#define CP_MAX_DEPTH            16
#define CP_ERR_IS_DIR           (-100)
#define CP_ERR_NOT_DIR          (-101)

.section .text.dos_tool_cp, "ax", @progbits
.global dos_tool_cp
.type   dos_tool_cp, @function
dos_tool_cp:
    /* Stack layout (1536 B, 16-byte aligned):
     *   [   0..  15] src_file      (16 B)
     *   [  16..  31] dst_dir       (16 B)
     *   [  32..  47] dst_file      (16 B)
     *   [  48.. 303] src_abs       (256 B)
     *   [ 304.. 559] dst_base_abs  (256 B)
     *   [ 560.. 815] dst_abs       (256 B)
     *   [ 816.. 863] leaf_buf      (48 B)
     *   [ 864..1455] glob_ctx      (GLOB_CTX_SIZE = 592 B)
     *   [1456..1459] in_glob       (4 B)
     *   [1460..1463] matched_count (4 B)
     *   [1472..1535] saved regs    (ra, s0..s11 = 13 words)
     */
    addi    sp, sp, -1536
    sw      ra, 1532(sp)
    sw      s0, 1528(sp)                /* disk */
    sw      s1, 1524(sp)                /* cwd */
    sw      s2, 1520(sp)                /* argc */
    sw      s3, 1516(sp)                /* argv */
    sw      s4, 1512(sp)                /* puts_fn */
    sw      s5, 1508(sp)                /* src_type (FourCC) */
    sw      s6, 1504(sp)                /* dst_base_is_dir (0 or 1) */
    sw      s7, 1500(sp)                /* arg index i (1 .. argc-2) */
    sw      s8, 1496(sp)                /* dst_idx = argc - 1 */
    sw      s9, 1492(sp)                /* src_flags */
    sw      s10, 1488(sp)               /* yield_fn */
    sw      s11, 1484(sp)               /* set_busy_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)
    lw      s10, DOS_TOOL_OPS_OFF_YIELD(a4)
    lw      s11, DOS_TOOL_OPS_OFF_SET_BUSY(a4)

    li      t0, 3
    bltu    s2, t0, .Lcp_usage

    /* Reject leading unknown '-' flags */
    lw      t0, 4(s3)
    lbu     t0, 0(t0)
    li      t1, '-'
    beq     t0, t1, .Lcp_usage

    addi    s8, s2, -1                  /* s8 = dst_idx = argc - 1 */

    /* Resolve destination (argv[argc - 1]) into dst_base_abs */
    slli    t0, s8, 2
    add     t0, s3, t0
    lw      a1, 0(t0)
    mv      a0, s1                      /* cwd */
    addi    a2, sp, 304                 /* dst_base_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcp_err

    /* Probe dst_base_abs to determine if it is an existing directory */
    li      s6, 0
    mv      a0, s0
    addi    a1, sp, 304
    addi    a2, sp, 32
    call    dos_util_open_path
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcp_chk_multi
    bltz    a0, .Lcp_err
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lcp_chk_multi
    li      s6, 1

.Lcp_chk_multi:
    /* Multiple raw source args require an existing destination directory */
    li      t0, 3
    beq     s2, t0, .Lcp_loop_init
    beqz    s6, .Lcp_dst_not_dir

.Lcp_loop_init:
    la      a0, str_cp_busy
    jalr    s11                         /* set busy prompt to "copying" */
    li      s7, 1                       /* i = 1 */

.Lcp_src_loop:
    bgeu    s7, s8, .Lcp_ok

    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a0, 0(t0)                   /* argv[i] */
    call    glob_has_wildcard
    bnez    a0, .Lcp_glob_start

    /* Literal source argument */
    sw      zero, 1456(sp)              /* in_glob = 0 */
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a1, 0(t0)
    mv      a0, s1                      /* cwd */
    addi    a2, sp, 48                  /* src_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcp_err
    j       .Lcp_copy_resolved

.Lcp_glob_start:
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a3, 0(t0)                   /* raw pattern */
    addi    a0, sp, 864                 /* glob_ctx */
    mv      a1, s0                      /* disk */
    mv      a2, s1                      /* cwd */
    call    glob_open
    bltz    a0, .Lcp_err

    /* If dst is NOT a directory, peek to ensure exactly 1 match before copying */
    bnez    s6, .Lcp_glob_stream

    addi    a0, sp, 864
    addi    a1, sp, 48                  /* src_abs = match 1 */
    li      a2, PATH_BUF_SIZE
    call    glob_next
    bltz    a0, .Lcp_err
    beqz    a0, .Lcp_no_matches

    addi    a0, sp, 864
    addi    a1, sp, 560                 /* scratch = match 2? */
    li      a2, PATH_BUF_SIZE
    call    glob_next
    bltz    a0, .Lcp_err
    bnez    a0, .Lcp_dst_not_dir        /* 2+ matches require dir dst */

    sw      zero, 1456(sp)              /* single match ready in src_abs */
    j       .Lcp_copy_resolved

.Lcp_glob_stream:
    li      t0, 1
    sw      t0, 1456(sp)                /* in_glob = 1 */
    sw      zero, 1460(sp)              /* matched_count = 0 */

.Lcp_glob_next:
    addi    a0, sp, 864
    addi    a1, sp, 48                  /* src_abs */
    li      a2, PATH_BUF_SIZE
    call    glob_next
    bltz    a0, .Lcp_err
    bnez    a0, .Lcp_glob_hit

    lw      t0, 1460(sp)
    beqz    t0, .Lcp_no_matches
    addi    s7, s7, 1
    j       .Lcp_src_loop

.Lcp_glob_hit:
    lw      t0, 1460(sp)
    addi    t0, t0, 1
    sw      t0, 1460(sp)

.Lcp_copy_resolved:
    /* Open source */
    mv      a0, s0
    addi    a1, sp, 48                  /* src_abs */
    mv      a2, sp                      /* src_file */
    call    dos_util_open_path
    bltz    a0, .Lcp_err
    mv      s9, a1                      /* src_flags */
    mv      s5, a2                      /* src_type */

    /* Compute final dst_abs */
    beqz    s6, .Lcp_dst_exact

    /* Into-directory: reject src_abs == "/" */
    lbu     t0, 48(sp)
    li      t1, PATH_SEP
    bne     t0, t1, .Lcp_invalid
    lbu     t0, 49(sp)
    beqz    t0, .Lcp_invalid

    addi    a0, sp, 48
    call    dos_util_path_basename
    mv      a1, a0
    addi    a0, sp, 304                 /* dst_base_abs */
    addi    a2, sp, 560                 /* dst_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcp_err
    j       .Lcp_dispatch_type

.Lcp_dst_exact:
    addi    a0, sp, 560
    addi    a1, sp, 304
    li      a2, PATH_BUF_SIZE
    call    str_copy
    bltz    a0, .Lcp_err

.Lcp_dispatch_type:
    andi    t0, s9, OAFS_FLAG_DIR
    bnez    t0, .Lcp_handle_dir

    /* Regular file copy */
    addi    a0, sp, 48
    addi    a1, sp, 560
    call    str_eq
    bnez    a0, .Lcp_same_file

    mv      a0, s0
    addi    a1, sp, 560
    addi    a2, sp, 16                  /* dst_dir */
    addi    a3, sp, 816                 /* leaf_buf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lcp_err

    addi    a0, sp, 16
    addi    a1, sp, 32                  /* dst_file */
    addi    a2, sp, 816
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcp_create_file
    bltz    a0, .Lcp_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcp_is_dir

    addi    a0, sp, 32
    call    oafs_file_truncate
    bltz    a0, .Lcp_err

    addi    a0, sp, 16
    addi    a1, sp, 816
    mv      a2, s5
    call    oafs_dir_set_type
    bltz    a0, .Lcp_err
    j       .Lcp_do_file_copy

.Lcp_create_file:
    addi    a0, sp, 16
    addi    a1, sp, 32
    addi    a2, sp, 816
    li      a3, 0
    mv      a4, s5
    call    oafs_dir_create
    bltz    a0, .Lcp_err

.Lcp_do_file_copy:
    mv      a0, sp
    addi    a1, sp, 32
    mv      a2, s10                     /* yield_fn */
    call    dos_util_copy_file
    bltz    a0, .Lcp_err
    j       .Lcp_next_src

    /* Recursive directory copy */
.Lcp_handle_dir:
    addi    a0, sp, 48
    addi    a1, sp, 560
    call    dos_util_path_is_same_or_ancestor
    bnez    a0, .Lcp_into_self

    mv      a0, s0
    addi    a1, sp, 560
    addi    a2, sp, 16
    addi    a3, sp, 816
    call    dos_util_walk_to_parent
    bltz    a0, .Lcp_err

    addi    a0, sp, 16
    addi    a1, sp, 32
    addi    a2, sp, 816
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcp_create_dir
    bltz    a0, .Lcp_err

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lcp_not_dir
    j       .Lcp_do_tree_copy

.Lcp_create_dir:
    addi    a0, sp, 16
    addi    a1, sp, 32
    addi    a2, sp, 816
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lcp_err

.Lcp_do_tree_copy:
    mv      a0, s0
    mv      a1, sp
    addi    a2, sp, 32
    li      a3, 0
    mv      a4, s10
    call    cp_copy_tree
    li      t0, CP_ERR_IS_DIR
    beq     a0, t0, .Lcp_is_dir
    li      t0, CP_ERR_NOT_DIR
    beq     a0, t0, .Lcp_not_dir
    bltz    a0, .Lcp_err

.Lcp_next_src:
    lw      t0, 1456(sp)
    bnez    t0, .Lcp_glob_next
    addi    s7, s7, 1
    j       .Lcp_src_loop

.Lcp_no_matches:
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a0, 0(t0)
    mv      a1, s4
    call    dos_util_print_no_matches
    li      a0, 1
    j       .Lcp_ret

.Lcp_ok:
    li      a0, 0
    j       .Lcp_ret

.Lcp_usage:
    la      a0, str_cp_usage
    jalr    s4
    li      a0, 1
    j       .Lcp_ret

.Lcp_dst_not_dir:
    la      a0, str_cp_err_dst_dir
    jalr    s4
    li      a0, 1
    j       .Lcp_ret

.Lcp_is_dir:
    la      a0, str_cp_err_dir
    jalr    s4
    li      a0, 1
    j       .Lcp_ret

.Lcp_not_dir:
    la      a0, str_cp_err_not_dir
    jalr    s4
    li      a0, 1
    j       .Lcp_ret

.Lcp_same_file:
    la      a0, str_cp_err_same
    jalr    s4
    li      a0, 1
    j       .Lcp_ret

.Lcp_into_self:
    la      a0, str_cp_err_self_dir
    jalr    s4
    li      a0, 1
    j       .Lcp_ret

.Lcp_invalid:
    li      a0, ERR_INVALID_ARG
.Lcp_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lcp_ret:
    lw      s11, 1484(sp)
    lw      s10, 1488(sp)
    lw      s9, 1492(sp)
    lw      s8, 1496(sp)
    lw      s7, 1500(sp)
    lw      s6, 1504(sp)
    lw      s5, 1508(sp)
    lw      s4, 1512(sp)
    lw      s3, 1516(sp)
    lw      s2, 1520(sp)
    lw      s1, 1524(sp)
    lw      s0, 1528(sp)
    lw      ra, 1532(sp)
    addi    sp, sp, 1536
    ret
.size dos_tool_cp, . - dos_tool_cp

/* ============================================================================
 * Internal Helper: cp_copy_tree(a0 = disk, a1 = src_dir, a2 = dst_dir,
 *                               a3 = depth, a4 = yield_fn) -> ERR_OK or < 0
 * ============================================================================ */
.section .text.cp_copy_tree, "ax", @progbits
.type   cp_copy_tree, @function
cp_copy_tree:
    addi    sp, sp, -128
    sw      ra, 124(sp)
    sw      s0, 120(sp)
    sw      s1, 116(sp)
    sw      s2, 112(sp)
    sw      s3, 108(sp)
    sw      s4, 104(sp)
    sw      s5, 100(sp)
    sw      s6, 96(sp)
    sw      s7, 92(sp)

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    mv      s7, a4

    li      t0, CP_MAX_DEPTH
    bgeu    s3, t0, .Lcct_too_deep

    mv      a0, s1
    call    oafs_dir_rewind
    bltz    a0, .Lcct_ret

.Lcct_loop:
    jalr    s7
    mv      a0, s1
    addi    a1, sp, 32
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcct_ok
    bltz    a0, .Lcct_ret

    mv      s4, a1
    mv      s5, a2
    mv      s6, a3

    mv      a0, s0
    mv      a1, sp
    mv      a2, s4
    call    oafs_file_open_lba
    bltz    a0, .Lcct_ret

    mv      a0, s2
    addi    a1, sp, 16
    addi    a2, sp, 32
    call    oafs_dir_open

    andi    t0, s5, OAFS_FLAG_DIR
    bnez    t0, .Lcct_child_dir

    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcct_mk_file
    bltz    a0, .Lcct_ret
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcct_err_is_dir

    addi    a0, sp, 16
    call    oafs_file_truncate
    bltz    a0, .Lcct_ret

    mv      a0, s2
    addi    a1, sp, 32
    mv      a2, s6
    call    oafs_dir_set_type
    bltz    a0, .Lcct_ret
    j       .Lcct_copy_file

.Lcct_mk_file:
    mv      a0, s2
    addi    a1, sp, 16
    addi    a2, sp, 32
    li      a3, 0
    mv      a4, s6
    call    oafs_dir_create
    bltz    a0, .Lcct_ret

.Lcct_copy_file:
    mv      a0, sp
    addi    a1, sp, 16
    mv      a2, s7
    call    dos_util_copy_file
    bltz    a0, .Lcct_ret
    j       .Lcct_loop

.Lcct_child_dir:
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcct_mk_dir
    bltz    a0, .Lcct_ret
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lcct_err_not_dir
    j       .Lcct_recurse

.Lcct_mk_dir:
    mv      a0, s2
    addi    a1, sp, 16
    addi    a2, sp, 32
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lcct_ret

.Lcct_recurse:
    mv      a0, s0
    mv      a1, sp
    addi    a2, sp, 16
    addi    a3, s3, 1
    mv      a4, s7
    call    cp_copy_tree
    bltz    a0, .Lcct_ret
    j       .Lcct_loop

.Lcct_ok:
    li      a0, ERR_OK
    j       .Lcct_ret

.Lcct_too_deep:
    li      a0, PATH_ERR_TOO_LONG
    j       .Lcct_ret

.Lcct_err_is_dir:
    li      a0, CP_ERR_IS_DIR
    j       .Lcct_ret

.Lcct_err_not_dir:
    li      a0, CP_ERR_NOT_DIR

.Lcct_ret:
    lw      s7, 92(sp)
    lw      s6, 96(sp)
    lw      s5, 100(sp)
    lw      s4, 104(sp)
    lw      s3, 108(sp)
    lw      s2, 112(sp)
    lw      s1, 116(sp)
    lw      s0, 120(sp)
    lw      ra, 124(sp)
    addi    sp, sp, 128
    ret
.size cp_copy_tree, . - cp_copy_tree

.section .rodata.dos_tool_cp, "a", @progbits
str_cp_usage:           .asciz "Usage: cp <src ...> <dst>\n"
str_cp_busy:            .asciz "copying"
str_cp_err_dst_dir:     .asciz "Destination must be a directory.\n"
str_cp_err_dir:         .asciz "Is a directory.\n"
str_cp_err_not_dir:     .asciz "Not a directory.\n"
str_cp_err_same:        .asciz "Source and destination are the same file.\n"
str_cp_err_self_dir:    .asciz "Cannot copy a directory into itself.\n"
