/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_rm` (Remove Regular File)
 * ============================================================================
 * Signature:
 *   dos_tool_rm(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = puts_fn)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   rm <path>
 *
 * Reference: docs/helpfiles/rm.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "oafs.h"
#include "path.h"

.section .text.dos_tool_rm, "ax", @progbits
.global dos_tool_rm
.type   dos_tool_rm, @function
dos_tool_rm:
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
    mv      s4, a4

    li      t0, 2
    bne     s2, t0, .Lrm_usage

    mv      a0, s1                      /* cwd */
    lw      a1, 4(s3)                   /* argv[1] */
    addi    a2, sp, 32                  /* path_buf */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lrm_err

    mv      a0, s0                      /* disk */
    addi    a1, sp, 32                  /* path_buf */
    mv      a2, sp                      /* dir_ctx */
    addi    a3, sp, 288                 /* name_buf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lrm_err

    /* Verify target is a regular file before deleting */
    mv      a0, sp                      /* dir_ctx */
    addi    a1, sp, 16                  /* file_ctx */
    addi    a2, sp, 288                 /* name_buf */
    call    oafs_dir_open
    bltz    a0, .Lrm_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lrm_is_dir

    mv      a0, sp                      /* dir_ctx */
    addi    a1, sp, 288                 /* name_buf */
    call    oafs_dir_delete
    bltz    a0, .Lrm_err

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

.Lrm_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lrm_ret:
    lw      s4, 344(sp)
    lw      s3, 348(sp)
    lw      s2, 352(sp)
    lw      s1, 356(sp)
    lw      s0, 360(sp)
    lw      ra, 364(sp)
    addi    sp, sp, 368
    ret
.size dos_tool_rm, . - dos_tool_rm

.section .rodata.dos_tool_rm, "a", @progbits
str_rm_usage:           .asciz "Usage: rm <path>\n"
str_rm_err_dir:         .asciz "Is a directory (use 'rmdir' for directories).\n"
