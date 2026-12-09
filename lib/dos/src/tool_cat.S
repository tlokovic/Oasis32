/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_cat` (Print File Contents)
 * ============================================================================
 * Signature:
 *   dos_tool_cat(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = puts_fn)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   cat <path>
 *
 * Reference: docs/helpfiles/cat.txt
 * ============================================================================
 */

#include "abi/devices.h"
#include "dos_abi.h"
#include "dos_tools.h"
#include "oafs.h"
#include "path.h"

.section .text.dos_tool_cat, "ax", @progbits
.global dos_tool_cat
.type   dos_tool_cat, @function
dos_tool_cat:
    /* Stack layout (832 B, 16-byte aligned):
     *   [  0.. 15] file_ctx (16 B)
     *   [ 16..271] path_buf (256 B)
     *   [272..787] io_buf   (DISK_SECTOR_SIZE + 4 = 516 B)
     *   [788..799] pad      (12 B)
     *   [800..831] saved regs (ra, s0..s5)
     */
    addi    sp, sp, -832
    sw      ra, 828(sp)
    sw      s0, 824(sp)                 /* disk */
    sw      s1, 820(sp)                 /* cwd */
    sw      s2, 816(sp)                 /* argc */
    sw      s3, 812(sp)                 /* argv */
    sw      s4, 808(sp)                 /* puts_fn */
    sw      s5, 804(sp)                 /* last_byte printed */
    sw      s6, 800(sp)                 /* yield_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)
    lw      s6, DOS_TOOL_OPS_OFF_YIELD(a4)

    li      t0, 2
    bne     s2, t0, .Lcat_usage

    lw      t0, 4(s3)
    lbu     t0, 0(t0)
    li      t1, '-'
    beq     t0, t1, .Lcat_usage

    mv      a0, s1                      /* cwd */
    lw      a1, 4(s3)                   /* argv[1] */
    addi    a2, sp, 16                  /* path_buf */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcat_err

    mv      a0, s0                      /* disk */
    addi    a1, sp, 16                  /* path_buf */
    mv      a2, sp                      /* file_ctx */
    call    dos_util_open_path
    bltz    a0, .Lcat_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcat_is_dir

    /* Stream file contents in 512-byte chunks, replacing embedded NULs */
    li      s5, 0                       /* last_byte printed */
.Lcat_read_loop:
    mv      a0, sp                      /* file_ctx */
    addi    a1, sp, 272                 /* io_buf */
    li      a2, DISK_SECTOR_SIZE
    call    oafs_file_read
    bltz    a0, .Lcat_err
    beqz    a0, .Lcat_eof

    addi    t0, sp, 272                 /* io_buf */
    add     t1, t0, a0
    sb      zero, 0(t1)
    lbu     s5, -1(t1)
    li      t2, 0x20                    /* ' ' */
.Lcat_san_loop:
    lbu     t3, 0(t0)
    bnez    t3, 1f
    sb      t2, 0(t0)
1:
    addi    t0, t0, 1
    bltu    t0, t1, .Lcat_san_loop

    addi    a0, sp, 272                 /* io_buf */
    jalr    s4
    jalr    s6                          /* cooperative yield */
    j       .Lcat_read_loop

.Lcat_eof:
    beqz    s5, .Lcat_ok
    li      t0, 0x0A
    beq     s5, t0, .Lcat_ok
    li      a0, 0x0A
    mv      a1, s4
    call    dos_util_putc

.Lcat_ok:
    li      a0, 0
    j       .Lcat_ret

.Lcat_usage:
    la      a0, str_cat_usage
    jalr    s4
    li      a0, 1
    j       .Lcat_ret

.Lcat_is_dir:
    la      a0, str_cat_err_dir
    jalr    s4
    li      a0, 1
    j       .Lcat_ret

.Lcat_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lcat_ret:
    lw      s6, 800(sp)
    lw      s5, 804(sp)
    lw      s4, 808(sp)
    lw      s3, 812(sp)
    lw      s2, 816(sp)
    lw      s1, 820(sp)
    lw      s0, 824(sp)
    lw      ra, 828(sp)
    addi    sp, sp, 832
    ret
.size dos_tool_cat, . - dos_tool_cat

.section .rodata.dos_tool_cat, "a", @progbits
str_cat_usage:          .asciz "Usage: cat <path>\n"
str_cat_err_dir:        .asciz "Is a directory.\n"
