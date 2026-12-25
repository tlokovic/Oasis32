/*
 * ============================================================================
 * Oasis32 DOS Utility — `cls` (Clear Console Screen & Scrollback)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/cls` (DOS executable).
 *
 * Usage:
 *   cls
 *
 * Strictly uses public DOS ABI (`DOS_CONSOLE_CLEAR`, `DOS_CONSOLE_PUTS`).
 * Reference: docs/helpfiles/cls.txt, docs/helpfiles/dos-abi.txt
 * ============================================================================
 */

#include "dos_abi.h"

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, 1
    bne     a0, t0, .Lusage

    li      a7, DOS_CONSOLE_CLEAR
    ecall
    li      a0, 0
    j       .Lret

.Lusage:
    la      a0, str_usage
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1

.Lret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size _start, . - _start

.section .rodata
str_usage:              .asciz "Usage: cls\n"
