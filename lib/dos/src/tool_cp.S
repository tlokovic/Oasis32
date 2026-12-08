/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_cp` (Copy Regular File)
 * ============================================================================
 * Signature:
 *   dos_tool_cp(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = puts_fn)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   cp <src> <dst>
 *
 * Behavior (non-recursive v1):
 *   - Copies a single regular file, preserving `file_type`.
 *   - If `<dst>` is an existing directory, copies into `<dst>/<basename(src)>`.
 *   - Overwrites an existing target regular file; rejects self-copy and
 *     directory sources.
 *
 * Reference: docs/helpfiles/cp.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

.section .text.dos_tool_cp, "ax", @progbits
.global dos_tool_cp
.type   dos_tool_cp, @function
dos_tool_cp:
    /* Stack layout (656 B, 16-byte aligned):
     *   [  0.. 15] src_file (16 B)
     *   [ 16.. 31] dst_dir  (16 B)
     *   [ 32.. 47] dst_file (16 B)
     *   [ 48..303] src_abs  (256 B)
     *   [304..559] dst_abs  (256 B)
     *   [560..607] leaf_buf (48 B)
     *   [608..655] saved regs (ra, s0..s5)
     */
    addi    sp, sp, -656
    sw      ra, 652(sp)
    sw      s0, 648(sp)                 /* disk */
    sw      s1, 644(sp)                 /* cwd */
    sw      s2, 640(sp)                 /* argc */
    sw      s3, 636(sp)                 /* argv */
    sw      s4, 632(sp)                 /* puts_fn */
    sw      s5, 628(sp)                 /* src_type (FourCC) */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    mv      s4, a4

    li      t0, 3
    bne     s2, t0, .Lcp_usage

    /* Resolve src and dst against cwd */
    mv      a0, s1                      /* cwd */
    lw      a1, 4(s3)                   /* argv[1] (src) */
    addi    a2, sp, 48                  /* src_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcp_err

    mv      a0, s1                      /* cwd */
    lw      a1, 8(s3)                   /* argv[2] (dst) */
    addi    a2, sp, 304                 /* dst_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcp_err

    /* Open source and verify regular file */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 48                  /* src_abs */
    mv      a2, sp                      /* src_file */
    call    dos_util_open_path
    bltz    a0, .Lcp_err
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcp_is_dir
    mv      s5, a2                      /* save src file_type */

    /* Probe dst: if existing directory, append basename(src) */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 304                 /* dst_abs */
    addi    a2, sp, 32                  /* dst_file */
    call    dos_util_open_path
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcp_check_same
    bltz    a0, .Lcp_err
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lcp_check_same

    /* Into-directory: dst_abs = path_resolve(dst_abs, basename(src_abs)) */
    addi    a0, sp, 48                  /* src_abs */
    call    dos_util_path_basename
    mv      a1, a0                      /* basename(src) */
    addi    a0, sp, 304                 /* base = dst_abs */
    addi    a2, sp, 304                 /* out = dst_abs (in-place safe) */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcp_err

.Lcp_check_same:
    addi    a0, sp, 48                  /* src_abs */
    addi    a1, sp, 304                 /* dst_abs */
    call    str_eq
    bnez    a0, .Lcp_same_file

    /* Walk to destination parent directory */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 304                 /* dst_abs */
    addi    a2, sp, 16                  /* dst_dir */
    addi    a3, sp, 560                 /* leaf_buf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lcp_err

    /* Open existing target (overwrite) or create new file */
    addi    a0, sp, 16                  /* dst_dir */
    addi    a1, sp, 32                  /* dst_file */
    addi    a2, sp, 560                 /* leaf_buf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcp_create_dst
    bltz    a0, .Lcp_err

    /* Target exists: reject directory, else truncate & update file_type */
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcp_is_dir

    addi    a0, sp, 32                  /* dst_file (cursor == 0) */
    call    oafs_file_truncate
    bltz    a0, .Lcp_err

    addi    a0, sp, 16                  /* dst_dir */
    addi    a1, sp, 560                 /* leaf_buf */
    mv      a2, s5                      /* src_type */
    call    oafs_dir_set_type
    bltz    a0, .Lcp_err
    j       .Lcp_do_copy

.Lcp_create_dst:
    addi    a0, sp, 16                  /* dst_dir */
    addi    a1, sp, 32                  /* dst_file */
    addi    a2, sp, 560                 /* leaf_buf */
    li      a3, 0                       /* regular file */
    mv      a4, s5                      /* src_type */
    call    oafs_dir_create
    bltz    a0, .Lcp_err

.Lcp_do_copy:
    mv      a0, sp                      /* src_file */
    addi    a1, sp, 32                  /* dst_file */
    call    dos_util_copy_file
    bltz    a0, .Lcp_err

    li      a0, 0
    j       .Lcp_ret

.Lcp_usage:
    la      a0, str_cp_usage
    jalr    s4
    li      a0, 1
    j       .Lcp_ret

.Lcp_is_dir:
    la      a0, str_cp_err_dir
    jalr    s4
    li      a0, 1
    j       .Lcp_ret

.Lcp_same_file:
    la      a0, str_cp_err_same
    jalr    s4
    li      a0, 1
    j       .Lcp_ret

.Lcp_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lcp_ret:
    lw      s5, 628(sp)
    lw      s4, 632(sp)
    lw      s3, 636(sp)
    lw      s2, 640(sp)
    lw      s1, 644(sp)
    lw      s0, 648(sp)
    lw      ra, 652(sp)
    addi    sp, sp, 656
    ret
.size dos_tool_cp, . - dos_tool_cp

.section .rodata.dos_tool_cp, "a", @progbits
str_cp_usage:           .asciz "Usage: cp <src> <dst>\n"
str_cp_err_dir:         .asciz "Is a directory.\n"
str_cp_err_same:        .asciz "Source and destination are the same file.\n"
