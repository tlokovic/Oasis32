/*
 * ============================================================================
 * Oasis32 DOS Utility — `rmdir` (Remove Empty Directory)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/rmdir` (DOS executable).
 *
 * Usage:
 *   rmdir <path>
 *
 * Reference: docs/helpfiles/rmdir.txt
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
    la      a3, cwd_buf
    call    dos_util_mount_and_resolve
    bltz    a0, .Lerr

    /* Prevent removing the current working directory */
    la      a0, path_buf
    la      a1, cwd_buf
    call    str_eq
    bnez    a0, .Lis_cwd

    la      a0, disk_ctx
    la      a1, path_buf
    la      a2, dir_ctx
    la      a3, name_buf
    call    dos_util_walk_to_parent
    bltz    a0, .Lerr

    /* Verify target is a directory before deleting */
    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, name_buf
    call    oafs_dir_open
    bltz    a0, .Lerr

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lnot_dir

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

.Lis_cwd:
    la      a0, str_err_rm_cwd
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lnot_dir:
    la      a0, str_err_rmdir_file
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
str_usage:              .asciz "Usage: rmdir <path>\n"
str_err_rm_cwd:         .asciz "Cannot remove current directory.\n"
str_err_rmdir_file:     .asciz "Not a directory (use 'rm' for files).\n"

.section .bss
.balign 4
disk_ctx:               .space OAFS_DISK_SIZE
dir_ctx:                .space OAFS_FILE_SIZE
file_ctx:               .space OAFS_FILE_SIZE
cwd_buf:                .space PATH_BUF_SIZE
path_buf:               .space PATH_BUF_SIZE
name_buf:               .space PATH_COMPONENT_BUF_SIZE
