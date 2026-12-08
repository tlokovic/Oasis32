/*
 * ============================================================================
 * Oasis32 DOS Utility — `cat` (Print File Contents to Console)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/cat` (DOS executable).
 *
 * Usage:
 *   cat <path>
 *
 * Reference: docs/helpfiles/cat.txt
 * ============================================================================
 */

#include "abi/devices.h"
#include "dos_abi.h"
#include "oafs.h"
#include "path.h"

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* argc / last_byte */
    sw      s1, 20(sp)                  /* argv */

    mv      s0, a0
    mv      s1, a1

    /* Zero .bss */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    li      t0, 2
    bne     s0, t0, .Lusage

    la      a0, disk_ctx
    lw      a1, 4(s1)                   /* argv[1] */
    la      a2, path_buf
    li      a3, 0
    call    dos_util_mount_and_resolve
    bltz    a0, .Lerr

    la      a0, disk_ctx
    la      a1, path_buf
    la      a2, file_ctx
    call    dos_util_open_path
    bltz    a0, .Lerr

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lis_dir

    /* Stream file contents in 512-byte chunks, replacing embedded NULs */
    li      s0, 0                       /* last_byte printed */
.Lread_loop:
    la      a0, file_ctx
    la      a1, io_buf
    li      a2, SD_SECTOR_SIZE
    call    oafs_file_read
    bltz    a0, .Lerr
    beqz    a0, .Leof

    la      t0, io_buf
    add     t1, t0, a0
    sb      zero, 0(t1)
    lbu     s0, -1(t1)
    li      t2, 0x20                    /* ' ' */
.Lsan_loop:
    lbu     t3, 0(t0)
    bnez    t3, 1f
    sb      t2, 0(t0)
1:
    addi    t0, t0, 1
    bltu    t0, t1, .Lsan_loop

    la      a0, io_buf
    li      a7, DOS_CONSOLE_PUTS
    ecall
    j       .Lread_loop

.Leof:
    beqz    s0, .Lok
    li      t0, 0x0A
    beq     s0, t0, .Lok
    li      a0, 0x0A
    call    dos_util_putc

.Lok:
    li      a0, 0
    j       .Lret

.Lusage:
    la      a0, str_usage
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lis_dir:
    la      a0, str_err_is_dir
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lerr:
    call    dos_util_print_err
    li      a0, 1

.Lret:
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start

.section .rodata
str_usage:              .asciz "Usage: cat <path>\n"
str_err_is_dir:         .asciz "Is a directory.\n"

.section .bss
.balign 4
disk_ctx:               .space OAFS_DISK_SIZE
file_ctx:               .space OAFS_FILE_SIZE
path_buf:               .space PATH_BUF_SIZE
.balign 4
io_buf:                 .space SD_SECTOR_SIZE + 4
