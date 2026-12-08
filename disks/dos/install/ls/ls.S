/*
 * ============================================================================
 * Oasis32 DOS Utility — `ls` (List Directory Entries)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/ls` (DOS executable).
 *
 * Usage:
 *   ls [-l] [path]
 *
 * Reference: docs/helpfiles/ls.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* argc / entry flags */
    sw      s1, 20(sp)                  /* long_mode (0 or 1) */
    sw      s2, 16(sp)                  /* path_arg ptr / entry head_lba */
    sw      s3, 12(sp)                  /* argv */

    mv      s0, a0
    mv      s3, a1

    /* Zero .bss */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    li      s1, 0                       /* long_mode = 0 */
    la      s2, str_dot                 /* default path = "." */

    li      t0, 1
    beq     s0, t0, .Lls_open
    li      t0, 3
    bgtu    s0, t0, .Lls_usage

    /* Inspect argv[1] */
    lw      s2, 4(s3)
    mv      a0, s2
    la      a1, str_flag_l
    call    str_eq
    bnez    a0, .Lls_opt_l

    /* argv[1] is not "-l": reject argc == 3 or unknown "-*" flag */
    li      t0, 2
    bne     s0, t0, .Lls_usage
    lbu     t0, 0(s2)
    li      t1, '-'
    beq     t0, t1, .Lls_usage
    j       .Lls_open

.Lls_opt_l:
    li      s1, 1                       /* long_mode = 1 */
    la      s2, str_dot
    li      t0, 3
    bne     s0, t0, .Lls_open
    lw      s2, 8(s3)                   /* argv[2] */

.Lls_open:
    la      a0, disk_ctx
    mv      a1, s2
    la      a2, path_buf
    li      a3, 0
    call    dos_util_mount_and_resolve
    bltz    a0, .Lls_err

    la      a0, disk_ctx
    la      a1, path_buf
    la      a2, file_ctx
    call    dos_util_open_path
    bltz    a0, .Lls_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lls_dir

    /* Regular file: find basename in path_buf */
    la      t0, path_buf
    mv      t1, t0                      /* last_slash */
    li      t2, PATH_SEP
.Lls_find_slash:
    lbu     t3, 0(t0)
    beqz    t3, .Lls_print_file
    bne     t3, t2, 1f
    mv      t1, t0
1:
    addi    t0, t0, 1
    j       .Lls_find_slash
.Lls_print_file:
    addi    a0, t1, 1
    bnez    s1, .Lls_print_file_long
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 0x0A
    call    dos_util_putc
    j       .Lls_ok

.Lls_print_file_long:
    li      a1, 0                       /* regular file flags */
    la      a2, file_ctx
    call    ls_print_long_entry
    bltz    a0, .Lls_err
    j       .Lls_ok

.Lls_dir:
    la      a0, file_ctx
    call    oafs_dir_rewind
    bltz    a0, .Lls_err

.Lls_read_loop:
    la      a0, file_ctx
    la      a1, name_buf
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lls_ok
    bltz    a0, .Lls_err

    mv      s2, a1                      /* save entry head_lba */
    mv      s0, a2                      /* save entry flags */
    bnez    s1, .Lls_dir_long

    la      a0, name_buf
    li      a7, DOS_CONSOLE_PUTS
    ecall
    andi    t0, s0, OAFS_FLAG_DIR
    beqz    t0, 2f
    li      a0, PATH_SEP                /* trailing '/' for directories */
    call    dos_util_putc
2:
    li      a0, 0x0A
    call    dos_util_putc
    j       .Lls_read_loop

.Lls_dir_long:
    andi    t0, s0, OAFS_FLAG_DIR
    bnez    t0, .Lls_dir_long_print

    /* Regular file entry: open head_lba into child_ctx for magic + O(1) stat */
    la      a0, disk_ctx
    la      a1, child_ctx
    mv      a2, s2
    call    oafs_file_open_lba
    bltz    a0, .Lls_err

.Lls_dir_long_print:
    la      a0, name_buf
    mv      a1, s0
    la      a2, child_ctx
    call    ls_print_long_entry
    bltz    a0, .Lls_err
    j       .Lls_read_loop

.Lls_ok:
    li      a0, 0
    j       .Lls_ret

.Lls_usage:
    la      a0, str_usage
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lls_ret

.Lls_err:
    call    dos_util_print_err
    li      a0, 1

.Lls_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start

/* ============================================================================
 * Internal Helper: ls_print_long_entry(a0 = name, a1 = flags, a2 = file_or_0)
 *   Prints one long-format `ls -l` row:
 *     `<type> <10-char right-aligned size>  <name>[/]\n`
 *   where <type> is 'd' (dir, size '-'), 'x' (extensionless file with "OAEX"
 *   magic), or '-' (other regular file). Returns ERR_OK or < 0 on OAFS error.
 * ============================================================================ */
.section .text.ls_print_long_entry, "ax", @progbits
.type   ls_print_long_entry, @function
ls_print_long_entry:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* name_cstr */
    sw      s1, 20(sp)                  /* flags / pad count */
    sw      s2, 16(sp)                  /* file handle */
    sw      s3, 12(sp)                  /* type char ('-', 'x') */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    andi    t0, s1, OAFS_FLAG_DIR
    beqz    t0, .Llsle_file

    /* Directory row: "d          -  <name>/\n" (no extra SD read) */
    la      a0, str_ls_long_dir
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s0
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, str_slash_nl
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, ERR_OK
    j       .Llsle_ret

.Llsle_file:
    li      s3, '-'

    /* If name has no '.', peek first 4 bytes (head block is already cached!) */
    mv      t0, s0
    li      t1, '.'
.Llsle_dot_scan:
    lbu     t2, 0(t0)
    beqz    t2, .Llsle_check_magic
    beq     t2, t1, .Llsle_stat         /* has extension -> keep '-' */
    addi    t0, t0, 1
    j       .Llsle_dot_scan

.Llsle_check_magic:
    mv      a0, s2
    la      a1, dec_buf
    li      a2, 4
    call    oafs_file_read
    bltz    a0, .Llsle_ret
    li      t0, 4
    bne     a0, t0, .Llsle_stat
    la      t0, dec_buf
    lw      t1, 0(t0)
    li      t2, DOS_EXE_HEADER_MAGIC
    bne     t1, t2, .Llsle_stat
    li      s3, 'x'

.Llsle_stat:
    mv      a0, s2
    call    oafs_file_stat
    bltz    a0, .Llsle_ret

    /* Format byte size into dec_buf -> a0 = dec_len (1..10) */
    mv      a0, a1
    la      a1, dec_buf
    li      a2, 16
    call    str_u32_to_dec
    li      t0, 11
    sub     s1, t0, a0                  /* pad spaces = 11 - dec_len (1..10) */

    mv      a0, s3                      /* '-' or 'x' */
    call    dos_util_putc

.Llsle_pad:
    blez    s1, .Llsle_size
    li      a0, ' '
    call    dos_util_putc
    addi    s1, s1, -1
    j       .Llsle_pad

.Llsle_size:
    la      a0, dec_buf
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, str_ls_two_sp
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s0
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 0x0A
    call    dos_util_putc
    li      a0, ERR_OK

.Llsle_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ls_print_long_entry, . - ls_print_long_entry

.section .rodata
str_dot:                .asciz "."
str_flag_l:             .asciz "-l"
str_usage:              .asciz "Usage: ls [-l] [path]\n"
str_ls_long_dir:        .asciz "d          -  "
str_ls_two_sp:          .asciz "  "
str_slash_nl:           .asciz "/\n"

.section .bss
.balign 4
disk_ctx:               .space OAFS_DISK_SIZE
file_ctx:               .space OAFS_FILE_SIZE
child_ctx:              .space OAFS_FILE_SIZE
path_buf:               .space PATH_BUF_SIZE
name_buf:               .space PATH_COMPONENT_BUF_SIZE
.balign 4
dec_buf:                .space 16
