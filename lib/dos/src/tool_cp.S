/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_cp` (Copy Files & Directory Trees)
 * ============================================================================
 * Signature:
 *   dos_tool_cp(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = puts_fn)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   cp <src ...> <dst>
 *
 * Behavior:
 *   - Copies one or more files or directory trees recursively (no `-r` flag;
 *     bounded depth 16; fail-fast on first error).
 *   - Preserves `file_type` on regular files and overwrites existing regular
 *     files without prompting.
 *   - If `<dst>` is an existing directory, copies each `<src>` into
 *     `<dst>/<basename(src)>`. With multiple sources, `<dst>` must be an
 *     existing directory.
 *   - Copying a directory onto an existing directory merges into it; rejects
 *     self-copy, copying a directory into its own subtree, and file/dir type
 *     collisions.
 *
 * Reference: docs/helpfiles/cp.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "dos_tools.h"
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
    /* Stack layout (928 B, 16-byte aligned):
     *   [  0.. 15] src_file     (16 B)
     *   [ 16.. 31] dst_dir      (16 B)
     *   [ 32.. 47] dst_file     (16 B)
     *   [ 48..303] src_abs      (256 B)
     *   [304..559] dst_base_abs (256 B)
     *   [560..815] dst_abs      (256 B)
     *   [816..863] leaf_buf     (48 B)
     *   [864..927] saved regs (ra, s0..s9)
     */
    addi    sp, sp, -928
    sw      ra, 924(sp)
    sw      s0, 920(sp)                 /* disk */
    sw      s1, 916(sp)                 /* cwd */
    sw      s2, 912(sp)                 /* argc */
    sw      s3, 908(sp)                 /* argv */
    sw      s4, 904(sp)                 /* puts_fn */
    sw      s5, 900(sp)                 /* src_type (FourCC) */
    sw      s6, 896(sp)                 /* dst_base_is_dir (0 or 1) */
    sw      s7, 892(sp)                 /* arg index i (1 .. argc-2) */
    sw      s8, 888(sp)                 /* src_end = argc - 1 */
    sw      s9, 884(sp)                 /* src_flags */
    sw      s10, 880(sp)                /* yield_fn */
    sw      s11, 876(sp)                /* set_busy_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)
    lw      s10, DOS_TOOL_OPS_OFF_YIELD(a4)
    lw      s11, DOS_TOOL_OPS_OFF_SET_BUSY(a4)

    li      t0, 3
    bltu    s2, t0, .Lcp_usage

    addi    s8, s2, -1                  /* s8 = dst_idx = argc - 1 */

    /* Resolve destination (argv[argc - 1]) into dst_base_abs */
    slli    t0, s8, 2
    add     t0, s3, t0
    lw      a1, 0(t0)                   /* argv[argc - 1] */
    mv      a0, s1                      /* cwd */
    addi    a2, sp, 304                 /* dst_base_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcp_err

    /* Probe dst_base_abs to determine if it is an existing directory */
    li      s6, 0                       /* dst_base_is_dir = 0 */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 304                 /* dst_base_abs */
    addi    a2, sp, 32                  /* dst_file (scratch) */
    call    dos_util_open_path
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcp_chk_multi
    bltz    a0, .Lcp_err
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lcp_chk_multi
    li      s6, 1                       /* dst_base_is_dir = 1 */

.Lcp_chk_multi:
    /* Multiple sources require an existing destination directory */
    li      t0, 3
    beq     s2, t0, .Lcp_loop_init
    beqz    s6, .Lcp_dst_not_dir

.Lcp_loop_init:
    la      a0, str_cp_busy
    jalr    s11                         /* set busy prompt to "copying" */
    li      s7, 1                       /* i = 1 */

.Lcp_src_loop:
    bgeu    s7, s8, .Lcp_ok

    /* Resolve argv[i] into src_abs */
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a1, 0(t0)
    mv      a0, s1                      /* cwd */
    addi    a2, sp, 48                  /* src_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcp_err

    /* Open source */
    mv      a0, s0                      /* disk */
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

    addi    a0, sp, 48                  /* src_abs */
    call    dos_util_path_basename
    mv      a1, a0                      /* basename(src) */
    addi    a0, sp, 304                 /* dst_base_abs */
    addi    a2, sp, 560                 /* dst_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcp_err
    j       .Lcp_dispatch_type

.Lcp_dst_exact:
    addi    a0, sp, 560                 /* dst_abs */
    addi    a1, sp, 304                 /* dst_base_abs */
    li      a2, PATH_BUF_SIZE
    call    str_copy
    bltz    a0, .Lcp_err

.Lcp_dispatch_type:
    andi    t0, s9, OAFS_FLAG_DIR
    bnez    t0, .Lcp_handle_dir

    /* --------------------------------------------------------------------
     * Regular file copy
     * -------------------------------------------------------------------- */
    addi    a0, sp, 48                  /* src_abs */
    addi    a1, sp, 560                 /* dst_abs */
    call    str_eq
    bnez    a0, .Lcp_same_file

    mv      a0, s0                      /* disk */
    addi    a1, sp, 560                 /* dst_abs */
    addi    a2, sp, 16                  /* dst_dir */
    addi    a3, sp, 816                 /* leaf_buf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lcp_err

    addi    a0, sp, 16                  /* dst_dir */
    addi    a1, sp, 32                  /* dst_file */
    addi    a2, sp, 816                 /* leaf_buf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcp_create_file
    bltz    a0, .Lcp_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcp_is_dir

    addi    a0, sp, 32                  /* dst_file (cursor == 0) */
    call    oafs_file_truncate
    bltz    a0, .Lcp_err

    addi    a0, sp, 16                  /* dst_dir */
    addi    a1, sp, 816                 /* leaf_buf */
    mv      a2, s5                      /* src_type */
    call    oafs_dir_set_type
    bltz    a0, .Lcp_err
    j       .Lcp_do_file_copy

.Lcp_create_file:
    addi    a0, sp, 16                  /* dst_dir */
    addi    a1, sp, 32                  /* dst_file */
    addi    a2, sp, 816                 /* leaf_buf */
    li      a3, 0
    mv      a4, s5
    call    oafs_dir_create
    bltz    a0, .Lcp_err

.Lcp_do_file_copy:
    mv      a0, sp                      /* src_file */
    addi    a1, sp, 32                  /* dst_file */
    mv      a2, s10                     /* yield_fn */
    call    dos_util_copy_file
    bltz    a0, .Lcp_err
    j       .Lcp_next_src

    /* --------------------------------------------------------------------
     * Recursive directory copy
     * -------------------------------------------------------------------- */
.Lcp_handle_dir:
    /* Reject copying a directory onto itself or into its own subtree */
    addi    a0, sp, 48                  /* src_abs */
    addi    a1, sp, 560                 /* dst_abs */
    call    dos_util_path_is_same_or_ancestor
    bnez    a0, .Lcp_into_self

    mv      a0, s0                      /* disk */
    addi    a1, sp, 560                 /* dst_abs */
    addi    a2, sp, 16                  /* dst_dir (parent) */
    addi    a3, sp, 816                 /* leaf_buf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lcp_err

    addi    a0, sp, 16                  /* dst_dir (parent) */
    addi    a1, sp, 32                  /* dst_file (target dir handle) */
    addi    a2, sp, 816                 /* leaf_buf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcp_create_dir
    bltz    a0, .Lcp_err

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lcp_not_dir            /* cannot overwrite file with dir */
    j       .Lcp_do_tree_copy

.Lcp_create_dir:
    addi    a0, sp, 16                  /* dst_dir (parent) */
    addi    a1, sp, 32                  /* dst_file (target dir handle) */
    addi    a2, sp, 816                 /* leaf_buf */
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lcp_err

.Lcp_do_tree_copy:
    mv      a0, s0                      /* disk */
    mv      a1, sp                      /* src_file (src dir) */
    addi    a2, sp, 32                  /* dst_file (dst dir) */
    li      a3, 0                       /* depth = 0 */
    mv      a4, s10                     /* yield_fn */
    call    cp_copy_tree
    li      t0, CP_ERR_IS_DIR
    beq     a0, t0, .Lcp_is_dir
    li      t0, CP_ERR_NOT_DIR
    beq     a0, t0, .Lcp_not_dir
    bltz    a0, .Lcp_err

.Lcp_next_src:
    addi    s7, s7, 1
    j       .Lcp_src_loop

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
    lw      s11, 876(sp)
    lw      s10, 880(sp)
    lw      s9, 884(sp)
    lw      s8, 888(sp)
    lw      s7, 892(sp)
    lw      s6, 896(sp)
    lw      s5, 900(sp)
    lw      s4, 904(sp)
    lw      s3, 908(sp)
    lw      s2, 912(sp)
    lw      s1, 916(sp)
    lw      s0, 920(sp)
    lw      ra, 924(sp)
    addi    sp, sp, 928
    ret
.size dos_tool_cp, . - dos_tool_cp

/* ============================================================================
 * Internal Helper: cp_copy_tree(a0 = disk, a1 = src_dir, a2 = dst_dir,
 *                               a3 = depth) -> a0 = ERR_OK or < 0
 *   Recursively copies all entries from `src_dir` into `dst_dir` (merging
 *   existing subdirectories and overwriting existing regular files).
 * ============================================================================ */
.section .text.cp_copy_tree, "ax", @progbits
.type   cp_copy_tree, @function
cp_copy_tree:
    /* Stack layout (128 B, 16-byte aligned):
     *   [  0.. 15] src_child (16 B)
     *   [ 16.. 31] dst_child (16 B)
     *   [ 32.. 79] name_buf  (48 B)
     *   [ 80..127] saved regs (ra, s0..s7)
     */
    addi    sp, sp, -128
    sw      ra, 124(sp)
    sw      s0, 120(sp)                 /* disk */
    sw      s1, 116(sp)                 /* src_dir */
    sw      s2, 112(sp)                 /* dst_dir */
    sw      s3, 108(sp)                 /* depth */
    sw      s4, 104(sp)                 /* child_head_lba */
    sw      s5, 100(sp)                 /* child_flags */
    sw      s6, 96(sp)                  /* child_type */
    sw      s7, 92(sp)                  /* yield_fn */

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
    jalr    s7                          /* cooperative yield */
    mv      a0, s1
    addi    a1, sp, 32                  /* name_buf */
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcct_ok
    bltz    a0, .Lcct_ret

    mv      s4, a1                      /* child_head_lba */
    mv      s5, a2                      /* child_flags */
    mv      s6, a3                      /* child_type */

    /* Open source child handle by head_lba */
    mv      a0, s0
    mv      a1, sp                      /* src_child */
    mv      a2, s4
    call    oafs_file_open_lba
    bltz    a0, .Lcct_ret

    /* Probe target entry in dst_dir */
    mv      a0, s2                      /* dst_dir */
    addi    a1, sp, 16                  /* dst_child */
    addi    a2, sp, 32                  /* name_buf */
    call    oafs_dir_open

    andi    t0, s5, OAFS_FLAG_DIR
    bnez    t0, .Lcct_child_dir

    /* Child is a regular file */
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcct_mk_file
    bltz    a0, .Lcct_ret
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcct_err_is_dir

    addi    a0, sp, 16                  /* dst_child */
    call    oafs_file_truncate
    bltz    a0, .Lcct_ret

    mv      a0, s2                      /* dst_dir */
    addi    a1, sp, 32                  /* name_buf */
    mv      a2, s6                      /* child_type */
    call    oafs_dir_set_type
    bltz    a0, .Lcct_ret
    j       .Lcct_copy_file

.Lcct_mk_file:
    mv      a0, s2                      /* dst_dir */
    addi    a1, sp, 16                  /* dst_child */
    addi    a2, sp, 32                  /* name_buf */
    li      a3, 0
    mv      a4, s6
    call    oafs_dir_create
    bltz    a0, .Lcct_ret

.Lcct_copy_file:
    mv      a0, sp                      /* src_child */
    addi    a1, sp, 16                  /* dst_child */
    mv      a2, s7                      /* yield_fn */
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
    mv      a0, s2                      /* dst_dir */
    addi    a1, sp, 16                  /* dst_child */
    addi    a2, sp, 32                  /* name_buf */
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lcct_ret

.Lcct_recurse:
    mv      a0, s0                      /* disk */
    mv      a1, sp                      /* src_child */
    addi    a2, sp, 16                  /* dst_child */
    addi    a3, s3, 1                   /* depth + 1 */
    mv      a4, s7                      /* yield_fn */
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
