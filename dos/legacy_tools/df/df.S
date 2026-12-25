/*
 * ============================================================================
 * Oasis32 DOS Utility — `df` (Disk Free Space & Volume Label)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/df` (DOS executable).
 *
 * Usage:
 *   df
 *
 * Reference: docs/helpfiles/df.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "oafs.h"

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* data_blocks */
    sw      s1, 20(sp)                  /* total_free */

    mv      s0, a0                      /* argc */

    /* Zero .bss */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    li      t0, 1
    bne     s0, t0, .Lusage

    /* Open user volume */
    la      a0, disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lerr

    la      a0, disk_ctx
    la      a1, label_buf
    call    oafs_disk_get_info
    bltz    a0, .Lerr
    addi    s0, a1, -1                  /* s0 = total data blocks (sector_count - 1) */

    la      a0, disk_ctx
    call    oafs_disk_stat_space
    bltz    a0, .Lerr
    mv      s1, a1                      /* total_free */

    /* Label line */
    la      a0, str_df_label
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, label_buf
    lbu     t0, 0(a0)
    bnez    t0, 1f
    la      a0, str_df_none
1:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 0x0A
    la      a1, dos_util_console_puts
    call    dos_util_putc

    /* Total line */
    la      a0, str_df_total
    mv      a1, s0
    call    print_stat_row

    /* Used line */
    la      a0, str_df_used
    sub     a1, s0, s1
    call    print_stat_row

    /* Free line */
    la      a0, str_df_free
    mv      a1, s1
    call    print_stat_row

    li      a0, 0
    j       .Lret

.Lusage:
    la      a0, str_usage
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lerr:
    la      a1, dos_util_console_puts
    call    dos_util_print_err
    li      a0, 1

.Lret:
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start

/* ============================================================================
 * Internal Helper: print_stat_row(a0 = label_cstr, a1 = blocks)
 *   Prints `<label><blocks> blocks (<blocks/2> KB)\n`.
 * ============================================================================ */
.section .text.print_stat_row, "ax", @progbits
.type   print_stat_row, @function
print_stat_row:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a1

    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s0
    la      a1, dos_util_console_puts
    call    dos_util_print_u32
    la      a0, str_df_blks
    li      a7, DOS_CONSOLE_PUTS
    ecall
    srli    a0, s0, 1
    la      a1, dos_util_console_puts
    call    dos_util_print_u32
    la      a0, str_df_kb
    li      a7, DOS_CONSOLE_PUTS
    ecall

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size print_stat_row, . - print_stat_row

.section .rodata
str_usage:              .asciz "Usage: df\n"
str_df_label:           .asciz "Volume label: "
str_df_none:            .asciz "(none)"
str_df_total:           .asciz "Total: "
str_df_used:            .asciz "Used:  "
str_df_free:            .asciz "Free:  "
str_df_blks:            .asciz " blocks ("
str_df_kb:              .asciz " KB)\n"

.section .bss
.balign 4
disk_ctx:               .space OAFS_DISK_SIZE
label_buf:              .space OAFS_LABEL_BUF_SIZE
