/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_mv` (Move / Rename Entry)
 * ============================================================================
 * Signature:
 *   dos_tool_mv(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = puts_fn)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   mv <src> <dst>
 *
 * Behavior (non-recursive v1):
 *   - Self-move (`src == dst`) is a no-op (exit 0).
 *   - If `<src>` is a regular file and `<dst>` is an existing directory,
 *     moves into `<dst>/<basename(src)>`.
 *   - Within the same parent directory: uses `oafs_dir_rename` (supporting
 *     files—overwriting an existing target file—and directories, while
 *     guarding against moving `cwd` or an ancestor of `cwd` and rejecting
 *     overwriting an existing entry with a directory).
 *   - Across different parent directories: moves regular files via
 *     copy-then-delete (preserving `file_type`); rejects cross-dir directory
 *     moves until cross-dir `head_lba` re-linking is added.
 *
 * Reference: docs/helpfiles/mv.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

.section .text.dos_tool_mv, "ax", @progbits
.global dos_tool_mv
.type   dos_tool_mv, @function
dos_tool_mv:
    /* Stack layout (720 B, 16-byte aligned):
     *   [  0.. 15] src_file (16 B)
     *   [ 16.. 31] src_dir  (16 B)
     *   [ 32.. 47] dst_dir  (16 B)
     *   [ 48.. 63] dst_file (16 B)
     *   [ 64..319] src_abs  (256 B)
     *   [320..575] dst_abs  (256 B)
     *   [576..623] src_leaf (48 B)
     *   [624..671] dst_leaf (48 B)
     *   [672..719] saved regs (ra, s0..s7)
     */
    addi    sp, sp, -720
    sw      ra, 716(sp)
    sw      s0, 712(sp)                 /* disk */
    sw      s1, 708(sp)                 /* cwd */
    sw      s2, 704(sp)                 /* argc */
    sw      s3, 700(sp)                 /* argv */
    sw      s4, 696(sp)                 /* puts_fn */
    sw      s5, 692(sp)                 /* src_flags */
    sw      s6, 688(sp)                 /* src_type */
    sw      s7, 684(sp)                 /* dst_leaf ptr (same-dir path) */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    mv      s4, a4

    li      t0, 3
    bne     s2, t0, .Lmv_usage

    /* Resolve src and dst against cwd */
    mv      a0, s1                      /* cwd */
    lw      a1, 4(s3)                   /* argv[1] (src) */
    addi    a2, sp, 64                  /* src_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmv_err

    mv      a0, s1                      /* cwd */
    lw      a1, 8(s3)                   /* argv[2] (dst) */
    addi    a2, sp, 320                 /* dst_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmv_err

    /* Walk to src parent (also rejects src == "/") */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 64                  /* src_abs */
    addi    a2, sp, 16                  /* src_dir */
    addi    a3, sp, 576                 /* src_leaf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lmv_err

    /* Open src entry in src_dir */
    addi    a0, sp, 16                  /* src_dir */
    mv      a1, sp                      /* src_file */
    addi    a2, sp, 576                 /* src_leaf */
    call    oafs_dir_open
    bltz    a0, .Lmv_err
    mv      s5, a1                      /* src_flags */
    mv      s6, a2                      /* src_type */

    /* Self-move check #1: src_abs == dst_abs -> no-op */
    addi    a0, sp, 64                  /* src_abs */
    addi    a1, sp, 320                 /* dst_abs */
    call    str_eq
    bnez    a0, .Lmv_ok

    /* Probe dst: if existing directory, resolve into-directory for files */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 320                 /* dst_abs */
    addi    a2, sp, 48                  /* dst_file */
    call    dos_util_open_path
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lmv_check_parent
    bltz    a0, .Lmv_err
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lmv_check_parent

    /* dst is an existing directory */
    andi    t0, s5, OAFS_FLAG_DIR
    bnez    t0, .Lmv_cross_dir_err      /* cannot move dir into another dir yet */

    addi    a0, sp, 64                  /* src_abs */
    call    dos_util_path_basename
    mv      a1, a0                      /* basename(src) */
    addi    a0, sp, 320                 /* base = dst_abs */
    addi    a2, sp, 320                 /* out = dst_abs (in-place safe) */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmv_err

    /* Self-move check #2 (e.g. `mv /d/f /d` -> dst_abs == /d/f) */
    addi    a0, sp, 64                  /* src_abs */
    addi    a1, sp, 320                 /* dst_abs */
    call    str_eq
    bnez    a0, .Lmv_ok

.Lmv_check_parent:
    addi    a0, sp, 64                  /* src_abs */
    addi    a1, sp, 320                 /* dst_abs */
    call    dos_util_path_same_parent
    beqz    a0, .Lmv_cross_dir

    /* --------------------------------------------------------------------
     * Same-parent rename via `oafs_dir_rename` (O(1))
     * -------------------------------------------------------------------- */
    addi    a0, sp, 320                 /* dst_abs */
    call    dos_util_path_basename
    mv      s7, a0                      /* s7 = dst_leaf cstr */

    andi    t0, s5, OAFS_FLAG_DIR
    beqz    t0, .Lmv_same_file

    /* Renaming a directory: guard against moving CWD or an ancestor of CWD */
    addi    a0, sp, 64                  /* src_abs */
    mv      a1, s1                      /* cwd */
    call    dos_util_path_is_same_or_ancestor
    bnez    a0, .Lmv_is_cwd

    /* Do not overwrite an existing entry with a directory */
    addi    a0, sp, 16                  /* src_dir */
    addi    a1, sp, 48                  /* dst_file */
    mv      a2, s7                      /* dst_leaf */
    call    oafs_dir_open
    beqz    a0, .Lmv_exists
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lmv_err
    j       .Lmv_do_rename

.Lmv_same_file:
    /* Renaming a regular file: overwrite existing regular file if present */
    addi    a0, sp, 16                  /* src_dir */
    addi    a1, sp, 48                  /* dst_file */
    mv      a2, s7                      /* dst_leaf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lmv_do_rename
    bltz    a0, .Lmv_err
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lmv_is_dir

    addi    a0, sp, 16                  /* src_dir */
    mv      a1, s7                      /* dst_leaf */
    call    oafs_dir_delete
    bltz    a0, .Lmv_err

.Lmv_do_rename:
    addi    a0, sp, 16                  /* src_dir */
    addi    a1, sp, 576                 /* src_leaf */
    mv      a2, s7                      /* dst_leaf */
    call    oafs_dir_rename
    bltz    a0, .Lmv_err
    j       .Lmv_ok

    /* --------------------------------------------------------------------
     * Cross-directory move: copy-then-delete for regular files
     * -------------------------------------------------------------------- */
.Lmv_cross_dir:
    andi    t0, s5, OAFS_FLAG_DIR
    bnez    t0, .Lmv_cross_dir_err

    mv      a0, s0                      /* disk */
    addi    a1, sp, 320                 /* dst_abs */
    addi    a2, sp, 32                  /* dst_dir */
    addi    a3, sp, 624                 /* dst_leaf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lmv_err

    addi    a0, sp, 32                  /* dst_dir */
    addi    a1, sp, 48                  /* dst_file */
    addi    a2, sp, 624                 /* dst_leaf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lmv_cross_create
    bltz    a0, .Lmv_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lmv_is_dir

    addi    a0, sp, 48                  /* dst_file (cursor == 0) */
    call    oafs_file_truncate
    bltz    a0, .Lmv_err

    addi    a0, sp, 32                  /* dst_dir */
    addi    a1, sp, 624                 /* dst_leaf */
    mv      a2, s6                      /* src_type */
    call    oafs_dir_set_type
    bltz    a0, .Lmv_err
    j       .Lmv_cross_copy

.Lmv_cross_create:
    addi    a0, sp, 32                  /* dst_dir */
    addi    a1, sp, 48                  /* dst_file */
    addi    a2, sp, 624                 /* dst_leaf */
    li      a3, 0                       /* regular file */
    mv      a4, s6                      /* src_type */
    call    oafs_dir_create
    bltz    a0, .Lmv_err

.Lmv_cross_copy:
    mv      a0, sp                      /* src_file */
    addi    a1, sp, 48                  /* dst_file */
    call    dos_util_copy_file
    bltz    a0, .Lmv_err

    /* Copy succeeded: remove source entry */
    addi    a0, sp, 16                  /* src_dir */
    addi    a1, sp, 576                 /* src_leaf */
    call    oafs_dir_delete
    bltz    a0, .Lmv_err

.Lmv_ok:
    li      a0, 0
    j       .Lmv_ret

.Lmv_usage:
    la      a0, str_mv_usage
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

.Lmv_cross_dir_err:
    la      a0, str_mv_err_cross_dir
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
    lw      s7, 684(sp)
    lw      s6, 688(sp)
    lw      s5, 692(sp)
    lw      s4, 696(sp)
    lw      s3, 700(sp)
    lw      s2, 704(sp)
    lw      s1, 708(sp)
    lw      s0, 712(sp)
    lw      ra, 716(sp)
    addi    sp, sp, 720
    ret
.size dos_tool_mv, . - dos_tool_mv

.section .rodata.dos_tool_mv, "a", @progbits
str_mv_usage:           .asciz "Usage: mv <src> <dst>\n"
str_mv_err_dir:         .asciz "Is a directory.\n"
str_mv_err_cwd:         .asciz "Cannot move current directory.\n"
str_mv_err_cross_dir:   .asciz "Cannot move directory across directories.\n"
