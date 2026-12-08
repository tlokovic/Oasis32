/*
 * ============================================================================
 * Oasis32 Test Harness — BIOS Console/Serial/LED Sink (`oasis32_test_sink_bios`)
 * ============================================================================
 * Output sink for standalone bootable test images (`disks/test_suite`):
 *   - `test_sink_puts`: dual 80x60 BIOS text overlay + UART serial (LF -> CRLF)
 *   - `test_sink_set_led`: sets RGB status LEDs via `BIOS_LED_WRITE`
 *   - `test_sink_fail_exit`: lights Red LED and halts forever
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"

/* ----------------------------------------------------------------------------
 * test_sink_puts(a0 = cstr)
 *   Prints NUL-terminated string `a0` to both the 80x60 text console and the
 *   serial console (expanding '\n' to "\r\n" on serial).
 * ---------------------------------------------------------------------------- */
.section .text.test_sink_puts, "ax", @progbits
.global test_sink_puts
.type   test_sink_puts, @function
test_sink_puts:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    /* Text console */
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Serial console */
.Ltsp_ser_loop:
    lbu     a0, 0(s0)
    beqz    a0, .Ltsp_done
    li      t0, '\n'
    bne     a0, t0, .Ltsp_ser_emit
    li      a0, '\r'
    li      a7, BIOS_SERIAL_WRITE
    ecall
    li      a0, '\n'
.Ltsp_ser_emit:
    li      a7, BIOS_SERIAL_WRITE
    ecall
    addi    s0, s0, 1
    j       .Ltsp_ser_loop

.Ltsp_done:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_sink_puts, . - test_sink_puts


/* ----------------------------------------------------------------------------
 * test_sink_set_led(a0 = mask)
 *   Sets the three status LEDs from a 3-bit mask (LED_BIT_RED/GREEN/BLUE).
 * ---------------------------------------------------------------------------- */
.section .text.test_sink_set_led, "ax", @progbits
.global test_sink_set_led
.type   test_sink_set_led, @function
test_sink_set_led:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    li      a0, LED_RED
    andi    a1, s0, LED_BIT_RED
    snez    a1, a1
    li      a7, BIOS_LED_WRITE
    ecall

    li      a0, LED_GREEN
    andi    a1, s0, LED_BIT_GREEN
    snez    a1, a1
    li      a7, BIOS_LED_WRITE
    ecall

    li      a0, LED_BLUE
    andi    a1, s0, LED_BIT_BLUE
    snez    a1, a1
    li      a7, BIOS_LED_WRITE
    ecall

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_sink_set_led, . - test_sink_set_led


/* ----------------------------------------------------------------------------
 * test_sink_fail_exit()
 *   Lights the Red LED and halts forever. Does not return.
 * ---------------------------------------------------------------------------- */
.section .text.test_sink_fail_exit, "ax", @progbits
.global test_sink_fail_exit
.type   test_sink_fail_exit, @function
test_sink_fail_exit:
    li      a0, LED_BIT_RED
    call    test_sink_set_led
.Ltsfe_halt:
    j       .Ltsfe_halt
.size test_sink_fail_exit, . - test_sink_fail_exit
