/*
 * ============================================================================
 * Oasis32 Serial Transfer Protocol (`OAXF`) — Internal Helpers
 * ============================================================================
 * Private shared helpers for `oaxf_recv.S` and `oaxf_send.S`:
 *   - _oaxf_crc16_update   (incremental CRC-16/CCITT-FALSE)
 *   - _oaxf_tx_byte        (blocking BIOS_SERIAL_WRITE)
 *   - _oaxf_tx_buf         (blocking byte-buffer transmit)
 *   - _oaxf_rx_byte_timeout (BIOS_SERIAL_TRY_READ + BIOS_TIME_US deadline)
 *   - _oaxf_rx_buf_timeout  (multi-byte receive with per-byte timeout)
 *   - _oaxf_drain_idle     (drain incoming bytes until line idle)
 *
 * Calling Convention (RISC-V ILP32):
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 *   - Zero library-owned global/.bss state.
 *
 * Reference: docs/SerialTransfer.md §5-§6
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "oaxf_internal.h"

.section .text

/* ----------------------------------------------------------------------------
 * _oaxf_crc16_update
 *
 * Incremental CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF, MSB-first,
 * no reflect, no final XOR; check("123456789") == 0x29B1).
 *
 * Arguments:
 *   a0 = crc (initial or running 16-bit CRC; pass OAXF_CRC16_INIT to start)
 *   a1 = buf (pointer to input bytes)
 *   a2 = len (byte count)
 * Returns:
 *   a0 = updated 16-bit CRC (0x0000..0xFFFF)
 * ---------------------------------------------------------------------------- */
.section .text._oaxf_crc16_update, "ax", @progbits
.global _oaxf_crc16_update
.type   _oaxf_crc16_update, @function
_oaxf_crc16_update:
    li      t5, 0xFFFF
    and     a0, a0, t5
    beqz    a2, .Lcrc_done

    li      t3, OAXF_CRC16_POLY                 /* 0x1021 */
    li      t4, 0x8000                          /* MSB mask */

.Lcrc_byte_loop:
    lbu     t0, 0(a1)
    slli    t0, t0, 8
    xor     a0, a0, t0
    li      t1, 8                               /* 8 bits per byte */

.Lcrc_bit_loop:
    and     t2, a0, t4
    slli    a0, a0, 1
    beqz    t2, .Lcrc_no_xor
    xor     a0, a0, t3
.Lcrc_no_xor:
    and     a0, a0, t5
    addi    t1, t1, -1
    bnez    t1, .Lcrc_bit_loop

    addi    a1, a1, 1
    addi    a2, a2, -1
    bnez    a2, .Lcrc_byte_loop

.Lcrc_done:
    ret


/* ----------------------------------------------------------------------------
 * _oaxf_tx_byte
 *
 * Sends one byte via blocking `BIOS_SERIAL_WRITE`.
 *
 * Arguments:
 *   a0 = byte (low 8 bits transmitted)
 * ---------------------------------------------------------------------------- */
.section .text._oaxf_tx_byte, "ax", @progbits
.global _oaxf_tx_byte
.type   _oaxf_tx_byte, @function
_oaxf_tx_byte:
    andi    a0, a0, 0xFF
    li      a7, BIOS_SERIAL_WRITE
    ecall
    ret


/* ----------------------------------------------------------------------------
 * _oaxf_tx_buf
 *
 * Sends `len` bytes from `buf` via blocking `BIOS_SERIAL_WRITE`.
 *
 * Arguments:
 *   a0 = buf (source byte buffer)
 *   a1 = len (byte count)
 * ---------------------------------------------------------------------------- */
.section .text._oaxf_tx_buf, "ax", @progbits
.global _oaxf_tx_buf
.type   _oaxf_tx_buf, @function
_oaxf_tx_buf:
    beqz    a1, .Ltxb_done_leaf

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                              /* s0 = buf */
    mv      s1, a1                              /* s1 = remaining */

.Ltxb_loop:
    lbu     a0, 0(s0)
    li      a7, BIOS_SERIAL_WRITE
    ecall
    addi    s0, s0, 1
    addi    s1, s1, -1
    bnez    s1, .Ltxb_loop

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
.Ltxb_done_leaf:
    ret


/* ----------------------------------------------------------------------------
 * _oaxf_rx_byte_timeout
 *
 * Polls `BIOS_SERIAL_TRY_READ` until a byte arrives or `timeout_us`
 * microseconds have elapsed (wrap-safe 32-bit `BIOS_TIME_US` subtraction).
 *
 * Arguments:
 *   a0 = timeout_us (microseconds)
 * Returns:
 *   a0 = byte (0..255) on success, or OAFS-style OAXF_ERR_TIMEOUT (-16)
 * ---------------------------------------------------------------------------- */
.section .text._oaxf_rx_byte_timeout, "ax", @progbits
.global _oaxf_rx_byte_timeout
.type   _oaxf_rx_byte_timeout, @function
_oaxf_rx_byte_timeout:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                              /* s0 = timeout_us */

    /* Record start timestamp (`us_lo` in a0) */
    li      a7, BIOS_TIME_US
    ecall
    mv      s1, a0                              /* s1 = start_us */

.Lrbt_poll:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bgez    a0, .Lrbt_done                      /* got byte 0..255 */

    li      a7, BIOS_TIME_US
    ecall
    sub     t0, a0, s1                          /* elapsed_us (wrap-safe u32) */
    bltu    t0, s0, .Lrbt_poll

    li      a0, OAXF_ERR_TIMEOUT

.Lrbt_done:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ----------------------------------------------------------------------------
 * _oaxf_rx_buf_timeout
 *
 * Receives `len` bytes into `buf`, applying `byte_timeout_us` to each byte.
 *
 * Arguments:
 *   a0 = buf             (destination buffer)
 *   a1 = len             (byte count)
 *   a2 = byte_timeout_us (per-byte timeout in microseconds)
 * Returns:
 *   a0 = ERR_OK (0) or OAXF_ERR_TIMEOUT (-16)
 * ---------------------------------------------------------------------------- */
.section .text._oaxf_rx_buf_timeout, "ax", @progbits
.global _oaxf_rx_buf_timeout
.type   _oaxf_rx_buf_timeout, @function
_oaxf_rx_buf_timeout:
    beqz    a1, .Lrxb_ok_leaf

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                              /* s0 = buf */
    mv      s1, a1                              /* s1 = remaining */
    mv      s2, a2                              /* s2 = byte_timeout_us */

.Lrxb_loop:
    mv      a0, s2
    call    _oaxf_rx_byte_timeout
    bltz    a0, .Lrxb_done                      /* propagate OAXF_ERR_TIMEOUT */
    sb      a0, 0(s0)
    addi    s0, s0, 1
    addi    s1, s1, -1
    bnez    s1, .Lrxb_loop

    li      a0, ERR_OK

.Lrxb_done:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lrxb_ok_leaf:
    li      a0, ERR_OK
    ret


/* ----------------------------------------------------------------------------
 * _oaxf_drain_idle
 *
 * Discards incoming serial bytes until the line has been quiet for `idle_us`
 * microseconds (used before transmitting `OAXF_CTRL_RETRY`).
 *
 * Arguments:
 *   a0 = idle_us (quiet period in microseconds, e.g. OAXF_DRAIN_IDLE_US)
 * ---------------------------------------------------------------------------- */
.section .text._oaxf_drain_idle, "ax", @progbits
.global _oaxf_drain_idle
.type   _oaxf_drain_idle, @function
_oaxf_drain_idle:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

.Ldi_loop:
    mv      a0, s0
    call    _oaxf_rx_byte_timeout
    bgez    a0, .Ldi_loop                       /* keep draining while bytes arrive */

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ----------------------------------------------------------------------------
 * oaxf_session_retries(a0 = sess) -> a0 = cumulative retry count (u32, or 0)
 *   Returns the total packet retries observed across the session so far.
 * ---------------------------------------------------------------------------- */
.section .text.oaxf_session_retries, "ax", @progbits
.global oaxf_session_retries
.type   oaxf_session_retries, @function
oaxf_session_retries:
    beqz    a0, 1f
    andi    t0, a0, 3
    bnez    t0, 1f
    lw      a0, OAXF_SESS_OFF_RETRIES(a0)
    ret
1:
    li      a0, 0
    ret
.size oaxf_session_retries, . - oaxf_session_retries
