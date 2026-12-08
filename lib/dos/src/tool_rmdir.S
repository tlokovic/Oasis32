/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_rmdir` (Remove Empty Directory)
 * ============================================================================
 * Signature:
 *   dos_tool_rmdir(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = puts_fn)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   rmdir <path>
 *
 * Reference: docs/helpfiles/rmdir.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "dos_tools.h"
#include "oafs.h"
#include "path.h"

.section .text.dos_tool_rmdir, "ax", @progbits
.global dos_tool_rmdir
.type   dos_tool_rmdir, @function
dos_tool_rmdir:
    /* Stack layout (368 B, 16-byte aligned):
     *   [  0.. 15] dir_ctx  (16 B)
     *   [ 16.. 31] file_ctx (16 B)
     *   [ 32..287] path_buf (256 B)
     *   [288..335] name_buf (48 B)
     *   [336..367] saved regs (ra, s0..s4)
     */
    addi    sp, sp, -368
    sw      ra, 364(sp)
    sw      s0, 360(sp)                 /* disk */
    sw      s1, 356(sp)                 /* cwd */
    sw      s2, 352(sp)                 /* argc */
    sw      s3, 348(sp)                 /* argv */
    sw      s4, 344(sp)                 /* puts_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)

    li      t0, 2
    bne     s2, t0, .Lrmdir_usage

    lw      t0, 4(s3)
    lbu     t0, 0(t0)
    li      t1, '-'
    beq     t0, t1, .Lrmdir_usage

    mv      a0, s1                      /* cwd */
    lw      a1, 4(s3)                   /* argv[1] */
    addi    a2, sp, 32                  /* path_buf */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lrmdir_err

    /* Prevent removing the current working directory */
    addi    a0, sp, 32                  /* path_buf */
    mv      a1, s1                      /* cwd */
    call    str_eq
    bnez    a0, .Lrmdir_is_cwd

    mv      a0, s0                      /* disk */
    addi    a1, sp, 32                  /* path_buf */
    mv      a2, sp                      /* dir_ctx */
    addi    a3, sp, 288                 /* name_buf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lrmdir_err

    /* Verify target is a directory before deleting */
    mv      a0, sp                      /* dir_ctx */
    addi    a1, sp, 16                  /* file_ctx */
    addi    a2, sp, 288                 /* name_buf */
    call    oafs_dir_open
    bltz    a0, .Lrmdir_err

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lrmdir_not_dir

    mv      a0, sp                      /* dir_ctx */
    addi    a1, sp, 288                 /* name_buf */
    call    oafs_dir_delete
    bltz    a0, .Lrmdir_err

    li      a0, 0
    j       .Lrmdir_ret

.Lrmdir_usage:
    la      a0, str_rmdir_usage
    jalr    s4
    li      a0, 1
    j       .Lrmdir_ret

.Lrmdir_is_cwd:
    la      a0, str_rmdir_err_cwd
    jalr    s4
    li      a0, 1
    j       .Lrmdir_ret

.Lrmdir_not_dir:
    la      a0, str_rmdir_err_file
    jalr    s4
    li      a0, 1
    j       .Lrmdir_ret

.Lrmdir_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lrmdir_ret:
    lw      s4, 344(sp)
    lw      s3, 348(sp)
    lw      s2, 352(sp)
    lw      s1, 356(sp)
    lw      s0, 360(sp)
    lw      ra, 364(sp)
    addi    sp, sp, 368
    ret
.size dos_tool_rmdir, . - dos_tool_rmdir

.section .rodata.dos_tool_rmdir, "a", @progbits
str_rmdir_usage:        .asciz "Usage: rmdir <path>\n"
str_rmdir_err_cwd:      .asciz "Cannot remove current directory.\n"
str_rmdir_err_file:     .asciz "Not a directory (use 'rm' for files).\n"
