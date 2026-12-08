/*
 * ============================================================================
 * Oasis32 DOS Utility — `rm` (Remove Regular File)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/rm` (DOS executable).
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

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                      /* argc */
    mv      s1, a1                      /* argv */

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
    la      a2, dir_ctx
    la      a3, name_buf
    call    dos_util_walk_to_parent
    bltz    a0, .Lerr

    /* Verify target is a regular file before deleting */
    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, name_buf
    call    oafs_dir_open
    bltz    a0, .Lerr

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lis_dir

    la      a0, dir_ctx
    la      a1, name_buf
    call    oafs_dir_delete
    bltz    a0, .Lerr

    li      a0, 0
    j       .Lret

.Lusage:
    la      a0, str_usage
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lis_dir:
    la      a0, str_err_rm_dir
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lerr:
    call    dos_util_print_err
    li      a0, 1

.Lret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size _start, . - _start

.section .rodata
str_usage:              .asciz "Usage: rm <path>\n"
str_err_rm_dir:         .asciz "Is a directory (use 'rmdir' for directories).\n"

.section .bss
.balign 4
disk_ctx:               .space OAFS_DISK_SIZE
dir_ctx:                .space OAFS_FILE_SIZE
file_ctx:               .space OAFS_FILE_SIZE
path_buf:               .space PATH_BUF_SIZE
name_buf:               .space PATH_COMPONENT_BUF_SIZE
