/*
 * ============================================================================
 * Oasis32 DOS Utility — `serialstat` (Serial Port Health Counter Inspector)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/serialstat` (DOS executable).
 *
 * Usage:
 *   serialstat            Display BIOS serial RX error & boot OAXF retry counts.
 *   serialstat --reset    Reset all four BIOS serial health counters to zero.
 *
 * Strictly uses public BIOS + DOS ABIs (`BIOS_SERIAL_GET_STATS`,
 * `BIOS_SERIAL_RESET_STATS`, `DOS_CONSOLE_PUTS`).
 *
 * Reference: docs/helpfiles/serialstat.txt, docs/helpfiles/bios-serial.txt
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "dos_abi.h"
#include "strings.h"

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                      /* s0 = argc */
    mv      s1, a1                      /* s1 = argv */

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
    beq     s0, t0, .Lshow_stats

    li      t0, 2
    bne     s0, t0, .Lusage

    lw      a0, 4(s1)                   /* argv[1] */
    la      a1, str_flag_reset
    call    str_eq
    beqz    a0, .Lusage

    /* Reset counters */
    li      a7, BIOS_SERIAL_RESET_STATS
    ecall
    bltz    a0, .Lerr_unsupported

    la      a0, str_reset_ok
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 0
    j       .Lret

.Lshow_stats:
    la      a0, stats_buf
    li      a7, BIOS_SERIAL_GET_STATS
    ecall
    bltz    a0, .Lerr_unsupported

    la      a0, str_hdr
    li      a7, DOS_CONSOLE_PUTS
    ecall

    la      s0, stats_buf

    la      a0, str_lbl_rx
    lw      a1, BIOS_SERIAL_STATS_OFF_RX_BYTES(s0)
    call    print_row

    la      a0, str_lbl_tx
    lw      a1, BIOS_SERIAL_STATS_OFF_TX_BYTES(s0)
    call    print_row

    la      a0, str_lbl_oe
    lw      a1, BIOS_SERIAL_STATS_OFF_RX_OVERRUN(s0)
    call    print_row

    la      a0, str_lbl_fe
    lw      a1, BIOS_SERIAL_STATS_OFF_RX_FRAMING(s0)
    call    print_row

    la      a0, str_lbl_be
    lw      a1, BIOS_SERIAL_STATS_OFF_RX_BREAK(s0)
    call    print_row

    la      a0, str_lbl_retries
    lw      a1, BIOS_SERIAL_STATS_OFF_BOOT_RETRIES(s0)
    call    print_row

    li      a0, 0
    j       .Lret

.Lusage:
    la      a0, str_usage
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lerr_unsupported:
    la      a0, str_err_unsupported
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1

.Lret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start

/* ============================================================================
 * Internal Helper: print_row(a0 = label_cstr, a1 = uint32_t value)
 * ============================================================================ */
.section .text.print_row, "ax", @progbits
.type   print_row, @function
print_row:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    mv      s0, a1
    li      a7, DOS_CONSOLE_PUTS
    ecall

    mv      a0, s0
    la      a1, dec_buf
    li      a2, 16
    call    str_u32_to_dec

    la      a0, dec_buf
    li      a7, DOS_CONSOLE_PUTS
    ecall

    la      a0, str_nl
    li      a7, DOS_CONSOLE_PUTS
    ecall

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size print_row, . - print_row

/* ============================================================================
 * Read-Only Strings
 * ============================================================================ */
.section .rodata
str_flag_reset:         .asciz "--reset"
str_usage:              .asciz "Usage: serialstat [--reset]\n"
str_reset_ok:           .asciz "Serial health counters reset.\n"
str_err_unsupported:    .asciz "BIOS does not support serial health counters.\n"
str_hdr:                .asciz "Serial Health Counters (since boot / last reset):\n"
str_lbl_rx:             .asciz "  RX Bytes:          "
str_lbl_tx:             .asciz "  TX Bytes:          "
str_lbl_oe:             .asciz "  RX Overrun (OE):   "
str_lbl_fe:             .asciz "  RX Framing (FE):   "
str_lbl_be:             .asciz "  RX Break   (BE):   "
str_lbl_retries:        .asciz "  Boot OAXF Retries: "
str_nl:                 .asciz "\n"

/* ============================================================================
 * BSS Scratch Buffer
 * ============================================================================ */
.section .bss
.balign 4
stats_buf:              .space BIOS_SERIAL_STATS_SIZE
dec_buf:                .space 16
