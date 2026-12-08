/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_mv` (Move / Rename Entries)
 * ============================================================================
 * Signature:
 *   dos_tool_mv(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = puts_fn)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   mv <src ...> <dst>
 *
 * Behavior:
 *   - Moves or renames one or more files or directories in O(1) via
 *     `oafs_dir_move` (no `-r` flag; fail-fast on first error).
 *   - Self-move (`src == dst`) is a silent no-op.
 *   - If `<dst>` is an existing directory, moves each `<src>` into
 *     `<dst>/<basename(src)>`. With multiple sources, `<dst>` must be an
 *     existing directory.
 *   - Overwrites an existing target regular file when moving a regular file;
 *     rejects overwriting an existing entry with a directory, overwriting a
 *     directory with a file, moving `/`, moving `cwd` or an ancestor of `cwd`,
 *     or moving a directory into its own subtree.
 *
 * Reference: docs/helpfiles/mv.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "dos_tools.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

.section .text.dos_tool_mv, "ax", @progbits
.global dos_tool_mv
.type   dos_tool_mv, @function
dos_tool_mv:
    /* Stack layout (976 B, 16-byte aligned):
     *   [  0.. 15] tmp_file     (16 B)
     *   [ 16.. 31] src_dir      (16 B)
     *   [ 32.. 47] dst_dir      (16 B)
     *   [ 48..303] src_abs      (256 B)
     *   [304..559] dst_base_abs (256 B)
     *   [560..815] dst_abs      (256 B)
     *   [816..863] src_leaf     (48 B)
     *   [864..911] dst_leaf     (48 B)
     *   [912..975] saved regs (ra, s0..s8)
     */
    addi    sp, sp, -976
    sw      ra, 972(sp)
    sw      s0, 968(sp)                 /* disk */
    sw      s1, 964(sp)                 /* cwd */
    sw      s2, 960(sp)                 /* argc */
    sw      s3, 956(sp)                 /* argv */
    sw      s4, 952(sp)                 /* puts_fn */
    sw      s5, 948(sp)                 /* src_flags */
    sw      s6, 944(sp)                 /* dst_base_is_dir (0 or 1) */
    sw      s7, 940(sp)                 /* arg index i (1 .. argc-2) */
    sw      s8, 936(sp)                 /* dst_idx = argc - 1 */
    sw      s9, 932(sp)                 /* yield_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)
    lw      s9, DOS_TOOL_OPS_OFF_YIELD(a4)

    li      t0, 3
    bltu    s2, t0, .Lmv_usage

    addi    s8, s2, -1                  /* dst_idx = argc - 1 */

    /* Resolve destination (argv[argc - 1]) into dst_base_abs */
    slli    t0, s8, 2
    add     t0, s3, t0
    lw      a1, 0(t0)
    mv      a0, s1                      /* cwd */
    addi    a2, sp, 304                 /* dst_base_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmv_err

    /* Probe dst_base_abs to determine if it is an existing directory */
    li      s6, 0                       /* dst_base_is_dir = 0 */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 304                 /* dst_base_abs */
    mv      a2, sp                      /* tmp_file */
    call    dos_util_open_path
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lmv_chk_multi
    bltz    a0, .Lmv_err
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lmv_chk_multi
    li      s6, 1                       /* dst_base_is_dir = 1 */

.Lmv_chk_multi:
    li      t0, 3
    beq     s2, t0, .Lmv_loop_init
    beqz    s6, .Lmv_dst_not_dir

.Lmv_loop_init:
    li      s7, 1                       /* i = 1 */

.Lmv_src_loop:
    bgeu    s7, s8, .Lmv_ok

    /* Resolve argv[i] into src_abs */
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a1, 0(t0)
    mv      a0, s1                      /* cwd */
    addi    a2, sp, 48                  /* src_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmv_err

    /* Walk to src parent (also rejects src_abs == "/") */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 48                  /* src_abs */
    addi    a2, sp, 16                  /* src_dir */
    addi    a3, sp, 816                 /* src_leaf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lmv_err

    /* Verify src exists and record src_flags */
    addi    a0, sp, 16                  /* src_dir */
    mv      a1, sp                      /* tmp_file */
    addi    a2, sp, 816                 /* src_leaf */
    call    oafs_dir_open
    bltz    a0, .Lmv_err
    mv      s5, a1                      /* src_flags */

    /* Self-move check #1: src_abs == dst_base_abs -> silent no-op */
    addi    a0, sp, 48                  /* src_abs */
    addi    a1, sp, 304                 /* dst_base_abs */
    call    str_eq
    bnez    a0, .Lmv_next_src

    /* Compute final dst_abs */
    beqz    s6, .Lmv_dst_exact

    /* Into-directory: dst_abs = path_resolve(dst_base_abs, src_leaf) */
    addi    a0, sp, 304                 /* dst_base_abs */
    addi    a1, sp, 816                 /* src_leaf */
    addi    a2, sp, 560                 /* dst_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmv_err

    /* Self-move check #2 (e.g. `mv /d/f /d` -> dst_abs == /d/f) */
    addi    a0, sp, 48                  /* src_abs */
    addi    a1, sp, 560                 /* dst_abs */
    call    str_eq
    bnez    a0, .Lmv_next_src
    j       .Lmv_guards

.Lmv_dst_exact:
    addi    a0, sp, 560                 /* dst_abs */
    addi    a1, sp, 304                 /* dst_base_abs */
    li      a2, PATH_BUF_SIZE
    call    str_copy
    bltz    a0, .Lmv_err

.Lmv_guards:
    andi    t0, s5, OAFS_FLAG_DIR
    beqz    t0, .Lmv_walk_dst

    /* Directory guard #1: reject moving CWD or any ancestor of CWD */
    addi    a0, sp, 48                  /* src_abs */
    mv      a1, s1                      /* cwd */
    call    dos_util_path_is_same_or_ancestor
    bnez    a0, .Lmv_is_cwd

    /* Directory guard #2: reject moving directory into its own subtree */
    addi    a0, sp, 48                  /* src_abs */
    addi    a1, sp, 560                 /* dst_abs */
    call    dos_util_path_is_same_or_ancestor
    bnez    a0, .Lmv_into_self

.Lmv_walk_dst:
    mv      a0, s0                      /* disk */
    addi    a1, sp, 560                 /* dst_abs */
    addi    a2, sp, 32                  /* dst_dir */
    addi    a3, sp, 864                 /* dst_leaf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lmv_err

    /* Probe target entry in dst_dir */
    addi    a0, sp, 32                  /* dst_dir */
    mv      a1, sp                      /* tmp_file */
    addi    a2, sp, 864                 /* dst_leaf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lmv_do_move
    bltz    a0, .Lmv_err

    /* Target exists */
    andi    t0, s5, OAFS_FLAG_DIR
    bnez    t0, .Lmv_exists             /* cannot overwrite entry with dir */
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lmv_is_dir             /* cannot overwrite dir with file */

    /* Overwrite existing regular file by deleting target first */
    addi    a0, sp, 32                  /* dst_dir */
    addi    a1, sp, 864                 /* dst_leaf */
    call    oafs_dir_delete
    bltz    a0, .Lmv_err

.Lmv_do_move:
    addi    a0, sp, 16                  /* src_dir */
    addi    a1, sp, 816                 /* src_leaf */
    addi    a2, sp, 32                  /* dst_dir */
    addi    a3, sp, 864                 /* dst_leaf */
    call    oafs_dir_move
    bltz    a0, .Lmv_err

.Lmv_next_src:
    jalr    s9                          /* cooperative yield */
    addi    s7, s7, 1
    j       .Lmv_src_loop

.Lmv_ok:
    li      a0, 0
    j       .Lmv_ret

.Lmv_usage:
    la      a0, str_mv_usage
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_dst_not_dir:
    la      a0, str_mv_err_dst_dir
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_is_dir:
    la      a0, str_mv_err_dir
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_is_cwd:
    la      a0, str_mv_err_cwd
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_into_self:
    la      a0, str_mv_err_self_dir
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_exists:
    li      a0, OAFS_ERR_EXISTS
.Lmv_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lmv_ret:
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
.size dos_tool_mv, . - dos_tool_mv

.section .rodata.dos_tool_mv, "a", @progbits
str_mv_usage:           .asciz "Usage: mv <src ...> <dst>\n"
str_mv_err_dst_dir:     .asciz "Destination must be a directory.\n"
str_mv_err_dir:         .asciz "Is a directory.\n"
str_mv_err_cwd:         .asciz "Cannot move current directory.\n"
str_mv_err_self_dir:    .asciz "Cannot move a directory into itself.\n"
