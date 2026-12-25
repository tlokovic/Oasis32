/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_mkdir` (Create Directory)
 * ============================================================================
 * Signature:
 *   dos_tool_mkdir(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = puts_fn)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   mkdir <path>
 *
 * Reference: docs/helpfiles/mkdir.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "dos_tools.h"
#include "oafs.h"
#include "path.h"

.section .text.dos_tool_mkdir, "ax", @progbits
.global dos_tool_mkdir
.type   dos_tool_mkdir, @function
dos_tool_mkdir:
    /* Stack layout (352 B, 16-byte aligned):
     *   [  0.. 15] dir_ctx  (16 B)
     *   [ 16..271] path_buf (256 B)
     *   [272..319] name_buf (48 B)
     *   [320..351] saved regs (ra, s0..s4)
     */
    addi    sp, sp, -352
    sw      ra, 348(sp)
    sw      s0, 344(sp)                 /* disk */
    sw      s1, 340(sp)                 /* cwd */
    sw      s2, 336(sp)                 /* argc */
    sw      s3, 332(sp)                 /* argv */
    sw      s4, 328(sp)                 /* puts_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)

    li      t0, 2
    bne     s2, t0, .Lmkdir_usage

    lw      t0, 4(s3)
    lbu     t0, 0(t0)
    li      t1, '-'
    beq     t0, t1, .Lmkdir_usage

    mv      a0, s1                      /* cwd */
    lw      a1, 4(s3)                   /* argv[1] */
    addi    a2, sp, 16                  /* path_buf */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmkdir_err

    mv      a0, s0                      /* disk */
    addi    a1, sp, 16                  /* path_buf */
    mv      a2, sp                      /* dir_ctx */
    addi    a3, sp, 272                 /* name_buf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lmkdir_err

    mv      a0, sp                      /* dir_ctx */
    li      a1, 0
    addi    a2, sp, 272                 /* name_buf */
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lmkdir_err

    li      a0, 0
    j       .Lmkdir_ret

.Lmkdir_usage:
    la      a0, str_mkdir_usage
    jalr    s4
    li      a0, 1
    j       .Lmkdir_ret

.Lmkdir_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lmkdir_ret:
    lw      s4, 328(sp)
    lw      s3, 332(sp)
    lw      s2, 336(sp)
    lw      s1, 340(sp)
    lw      s0, 344(sp)
    lw      ra, 348(sp)
    addi    sp, sp, 352
    ret
.size dos_tool_mkdir, . - dos_tool_mkdir

.section .rodata.dos_tool_mkdir, "a", @progbits
str_mkdir_usage:        .asciz "Usage: mkdir <path>\n"
