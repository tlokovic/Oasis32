/*
 * ============================================================================
 * Oasis32 BIOS — Host Serial Driver (PL011 UART0, 8N1)
 * ============================================================================
 * Exposes the four fundamental byte primitives matching BIOS_SERIAL_* ABI:
 *   - uart0_read      ()        -> a0 = byte (0..255)  [blocking]
 *   - uart0_try_read  ()        -> a0 = byte (0..255)  or ERR_EMPTY (-3)
 *   - uart0_write     (a0=byte) -> a0 = ERR_OK (0)     [blocking]
 *   - uart0_try_write (a0=byte) -> a0 = ERR_OK (0)     or ERR_BUSY (-4)
 * Plus internal BIOS helper:
 *   - uart0_puts      (a0=cstr) -> prints NUL-terminated string
 *
 * Reference: rp2350-datasheet.pdf §12.1.8 (UART0), pp. 883-895
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "hw/rp2350_regs.h"
#include "hw/oasis32_pins.h"
#include "bios_config.h"
#include "bios_ram.h"

.section .text, "ax"

/* ----------------------------------------------------------------------------
 * uart0_init: Configure GP0/GP1 and PL011 UART0 for host serial (8N1, FIFOs)
 * ---------------------------------------------------------------------------- */
.global uart0_init
.type uart0_init, @function
uart0_init:
    li      t0, UART0_BASE
    sw      zero, UART_CR_OFF(t0)       /* Disable UART while configuring */

    li      t1, CFG_HOST_SERIAL_IBRD
    sw      t1, UART_IBRD_OFF(t0)
    li      t1, CFG_HOST_SERIAL_FBRD
    sw      t1, UART_FBRD_OFF(t0)
    li      t1, UART_LCR_8N1_FIFO
    sw      t1, UART_LCR_H_OFF(t0)      /* 8N1 + 32-byte FIFOs (latches BRD) */
    li      t1, UART_CR_EN_TX_RX
    sw      t1, UART_CR_OFF(t0)         /* UARTEN | TXE | RXE */

    /* Route GP0 -> UART0 TX, GP1 -> UART0 RX (Function 2) */
    li      t0, IO_BANK0_BASE
    li      t1, IO_FUNCSEL_UART
    sw      t1, IO_UART0_TX_CTRL_OFF(t0)
    sw      t1, IO_UART0_RX_CTRL_OFF(t0)

    /* Clear RP2350 pad isolation (ISO) on GP0/GP1; enable IE & PUE on GP1 RX */
    li      t0, PADS_BANK0_BASE + ATOMIC_CLR
    li      t1, (PADS_ISO_BIT | PADS_OD_BIT | PADS_PDE_BIT)
    sw      t1, PADS_UART0_TX_OFF(t0)
    li      t1, (PADS_ISO_BIT | PADS_PDE_BIT)
    sw      t1, PADS_UART0_RX_OFF(t0)

    li      t0, PADS_BANK0_BASE + ATOMIC_SET
    li      t1, (PADS_IE_BIT | PADS_PUE_BIT)
    sw      t1, PADS_UART0_RX_OFF(t0)
    ret
.size uart0_init, . - uart0_init

/* ----------------------------------------------------------------------------
 * uart0_read() -> a0 = received byte (0..255), blocking
 * ---------------------------------------------------------------------------- */
.global uart0_read
.type uart0_read, @function
uart0_read:
    li      t0, UART0_BASE
1:
    lw      t1, UART_FR_OFF(t0)
    andi    t1, t1, UART_FR_RXFE_BIT
    bnez    t1, 1b                      /* Spin while RX FIFO is empty */
    lw      a0, UART_DR_OFF(t0)
    li      t0, BIOS_UART0_STATE_BASE
    lw      t2, BIOS_SERIAL_STATS_OFF_RX_BYTES(t0)
    addi    t2, t2, 1
    sw      t2, BIOS_SERIAL_STATS_OFF_RX_BYTES(t0)
    srli    t1, a0, 8                   /* Check PL011 error bits [11:8] */
    bnez    t1, uart0_count_rx_err
    andi    a0, a0, 0xFF
    ret
.size uart0_read, . - uart0_read

/* ----------------------------------------------------------------------------
 * uart0_try_read() -> a0 = received byte (0..255) or ERR_EMPTY (-3)
 * ---------------------------------------------------------------------------- */
.global uart0_try_read
.type uart0_try_read, @function
uart0_try_read:
    li      t0, UART0_BASE
    lw      t1, UART_FR_OFF(t0)
    andi    t1, t1, UART_FR_RXFE_BIT
    bnez    t1, 1f
    lw      a0, UART_DR_OFF(t0)
    li      t0, BIOS_UART0_STATE_BASE
    lw      t2, BIOS_SERIAL_STATS_OFF_RX_BYTES(t0)
    addi    t2, t2, 1
    sw      t2, BIOS_SERIAL_STATS_OFF_RX_BYTES(t0)
    srli    t1, a0, 8                   /* Check PL011 error bits [11:8] */
    bnez    t1, uart0_count_rx_err
    andi    a0, a0, 0xFF
    ret
1:
    li      a0, ERR_EMPTY
    ret
.size uart0_try_read, . - uart0_try_read

/* ----------------------------------------------------------------------------
 * Internal cold path: uart0_count_rx_err(a0 = raw UARTDR, t0 = state base,
 *   t1 = a0 >> 8) -> a0 = a0 & 0xFF
 *   Accumulates PL011 OE (bit 11 -> t1 bit 3), FE (bit 8 -> t1 bit 0), and
 *   BE (bit 10 -> t1 bit 2) counts in BIOS USB DPRAM
 *   (rp2350-datasheet.pdf §12.1.3.2.3, Table 1078, p. 875).
 * ---------------------------------------------------------------------------- */
.type uart0_count_rx_err, @function
uart0_count_rx_err:
    andi    t2, t1, (UART_DR_OE_BIT >> 8)
    beqz    t2, 1f
    lw      t2, BIOS_SERIAL_STATS_OFF_RX_OVERRUN(t0)
    addi    t2, t2, 1
    sw      t2, BIOS_SERIAL_STATS_OFF_RX_OVERRUN(t0)
1:
    andi    t2, t1, (UART_DR_FE_BIT >> 8)
    beqz    t2, 2f
    lw      t2, BIOS_SERIAL_STATS_OFF_RX_FRAMING(t0)
    addi    t2, t2, 1
    sw      t2, BIOS_SERIAL_STATS_OFF_RX_FRAMING(t0)
2:
    andi    t2, t1, (UART_DR_BE_BIT >> 8)
    beqz    t2, 3f
    lw      t2, BIOS_SERIAL_STATS_OFF_RX_BREAK(t0)
    addi    t2, t2, 1
    sw      t2, BIOS_SERIAL_STATS_OFF_RX_BREAK(t0)
3:
    andi    a0, a0, 0xFF
    ret
.size uart0_count_rx_err, . - uart0_count_rx_err

/* ----------------------------------------------------------------------------
 * uart0_get_stats(a0 = dst_ptr) -> a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 *   Copies 6 x uint32_t (24 B) into 4-byte-aligned dst_ptr in Public RAM.
 * ---------------------------------------------------------------------------- */
.global uart0_get_stats
.type uart0_get_stats, @function
uart0_get_stats:
    andi    t0, a0, 3
    bnez    t0, .Lugs_invalid
    li      t0, USER_RAM_BASE
    bltu    a0, t0, .Lugs_invalid
    li      t0, (VIDEO_RAM_END + 1 - BIOS_SERIAL_STATS_SIZE)
    bgtu    a0, t0, .Lugs_invalid

    li      t0, BIOS_UART0_STATE_BASE
    lw      t1, 0(t0)
    sw      t1, 0(a0)
    lw      t1, 4(t0)
    sw      t1, 4(a0)
    lw      t1, 8(t0)
    sw      t1, 8(a0)
    lw      t1, 12(t0)
    sw      t1, 12(a0)
    lw      t1, 16(t0)
    sw      t1, 16(a0)
    lw      t1, 20(t0)
    sw      t1, 20(a0)
    li      a0, ERR_OK
    ret
.Lugs_invalid:
    li      a0, ERR_INVALID_ARG
    ret
.size uart0_get_stats, . - uart0_get_stats

/* ----------------------------------------------------------------------------
 * uart0_reset_stats() -> a0 = ERR_OK (zeroes all 6 serial health counters)
 * ---------------------------------------------------------------------------- */
.global uart0_reset_stats
.type uart0_reset_stats, @function
uart0_reset_stats:
    li      t0, BIOS_UART0_STATE_BASE
    sw      zero, 0(t0)
    sw      zero, 4(t0)
    sw      zero, 8(t0)
    sw      zero, 12(t0)
    sw      zero, 16(t0)
    sw      zero, 20(t0)
    li      a0, ERR_OK
    ret
.size uart0_reset_stats, . - uart0_reset_stats

/* ----------------------------------------------------------------------------
 * uart0_write(a0 = byte) -> a0 = ERR_OK (0), blocking
 * ---------------------------------------------------------------------------- */
.global uart0_write
.type uart0_write, @function
uart0_write:
    li      t0, UART0_BASE
1:
    lw      t1, UART_FR_OFF(t0)
    andi    t1, t1, UART_FR_TXFF_BIT
    bnez    t1, 1b                      /* Spin while TX FIFO is full */
    andi    a0, a0, 0xFF
    sw      a0, UART_DR_OFF(t0)
    li      t0, BIOS_UART0_STATE_BASE
    lw      t1, BIOS_SERIAL_STATS_OFF_TX_BYTES(t0)
    addi    t1, t1, 1
    sw      t1, BIOS_SERIAL_STATS_OFF_TX_BYTES(t0)
    li      a0, ERR_OK
    ret
.size uart0_write, . - uart0_write

/* ----------------------------------------------------------------------------
 * uart0_try_write(a0 = byte) -> a0 = ERR_OK (0) or ERR_BUSY (-4)
 * ---------------------------------------------------------------------------- */
.global uart0_try_write
.type uart0_try_write, @function
uart0_try_write:
    li      t0, UART0_BASE
    lw      t1, UART_FR_OFF(t0)
    andi    t1, t1, UART_FR_TXFF_BIT
    bnez    t1, 1f
    andi    a0, a0, 0xFF
    sw      a0, UART_DR_OFF(t0)
    li      t0, BIOS_UART0_STATE_BASE
    lw      t1, BIOS_SERIAL_STATS_OFF_TX_BYTES(t0)
    addi    t1, t1, 1
    sw      t1, BIOS_SERIAL_STATS_OFF_TX_BYTES(t0)
    li      a0, ERR_OK
    ret
1:
    li      a0, ERR_BUSY
    ret
.size uart0_try_write, . - uart0_try_write

/* ----------------------------------------------------------------------------
 * uart0_puts(a0 = NUL-terminated string pointer)
 * ---------------------------------------------------------------------------- */
.global uart0_puts
.type uart0_puts, @function
uart0_puts:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0
1:
    lbu     a0, 0(s0)
    beqz    a0, 2f
    call    uart0_write
    addi    s0, s0, 1
    j       1b
2:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size uart0_puts, . - uart0_puts
