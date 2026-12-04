/*
 * ============================================================================
 * Oasis32 BIOS — Internal OAXF v1 Serial Receiver (`oaxf_rx.S`)
 * ============================================================================
 * Self-contained BIOS-internal implementation of the OAXF v1 receive protocol
 * (`docs/SerialTransfer.md`) for `boot_from_serial` and `boot_write_sd`.
 *
 * Intentionally independent of `lib/oaxf/` so `internal/bios/` maintains its
 * strict architectural boundary. Preserves ESC-to-cancel before byte 0 by
 * taking the already-received `first_byte` from `boot_serial_wait_first_byte`.
 *
 * Error return codes (when a0 < 0; CANCEL 0x18 already transmitted):
 *   BOOT_OAXF_ERR_TIMEOUT   (-1) : Per-byte 2 s timeout elapsed
 *   BOOT_OAXF_ERR_RETRIES   (-2) : Exceeded 5 consecutive retries
 *   BOOT_OAXF_ERR_TOO_LARGE (-3) : total_size < 32 or total_size > max_len
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/boot_header.h"

#define OAXF_MAGIC                  0x4658414F  /* "OAXF" (little-endian) */
#define OAXF_START_SIZE             12
#define OAXF_DATA_HDR_SIZE          4
#define OAXF_MAX_CHUNK              512
#define OAXF_MAX_RETRIES            5

#define OAXF_CTRL_READY             0x06
#define OAXF_CTRL_RETRY             0x15
#define OAXF_CTRL_CANCEL            0x18

#define OAXF_CRC16_INIT             0xFFFF
#define OAXF_CRC16_POLY             0x1021

#define OAXF_BYTE_TIMEOUT_US        2000000     /* 2.0 s per-byte timeout */
#define OAXF_DRAIN_IDLE_US          50000       /* 50 ms idle drain on retry */

#define BOOT_OAXF_ERR_TIMEOUT       (-1)
#define BOOT_OAXF_ERR_RETRIES       (-2)
#define BOOT_OAXF_ERR_TOO_LARGE     (-3)

.section .text

/* ----------------------------------------------------------------------------
 * Internal: _bios_oaxf_tx_byte(a0 = byte)
 * ---------------------------------------------------------------------------- */
_bios_oaxf_tx_byte:
    li      a7, BIOS_SERIAL_WRITE
    ecall
    ret

/* ----------------------------------------------------------------------------
 * Internal: _bios_oaxf_rx_buf(a0 = dst, a1 = count, a2 = timeout_us)
 *           -> a0 = 0 on OK, -1 on timeout
 * ---------------------------------------------------------------------------- */
_bios_oaxf_rx_buf:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                      /* dst */
    mv      s1, a1                      /* remaining */
    mv      s3, a2                      /* timeout_us */

1:
    beqz    s1, 4f
    li      a7, BIOS_TIME_US
    ecall
    mv      s2, a0                      /* start_us */
2:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bgez    a0, 3f

    li      a7, BIOS_TIME_US
    ecall
    sub     t0, a0, s2
    bltu    t0, s3, 2b

    li      a0, -1                      /* timeout */
    j       5f
3:
    sb      a0, 0(s0)
    addi    s0, s0, 1
    addi    s1, s1, -1
    j       1b
4:
    li      a0, 0
5:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ----------------------------------------------------------------------------
 * Internal: _bios_oaxf_drain_idle()
 *   Discards incoming UART0 bytes until the line is idle for 50 ms.
 * ---------------------------------------------------------------------------- */
_bios_oaxf_drain_idle:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    li      s1, OAXF_DRAIN_IDLE_US
1:
    li      a7, BIOS_TIME_US
    ecall
    mv      s0, a0
2:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bgez    a0, 1b                      /* got a byte -> reset idle timer */

    li      a7, BIOS_TIME_US
    ecall
    sub     t0, a0, s0
    bltu    t0, s1, 2b

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ----------------------------------------------------------------------------
 * Internal: _bios_oaxf_crc16(a0 = crc, a1 = buf, a2 = len) -> a0 = crc16
 *   CRC-16/CCITT-FALSE (poly 0x1021, MSB-first, no final XOR). Leaf function.
 * ---------------------------------------------------------------------------- */
_bios_oaxf_crc16:
    beqz    a2, 4f
    li      t4, OAXF_CRC16_POLY
    li      t5, 0x8000
    li      t6, 0xFFFF
1:
    lbu     t0, 0(a1)
    slli    t0, t0, 8
    xor     a0, a0, t0
    li      t1, 8
2:
    and     t2, a0, t5
    slli    a0, a0, 1
    beqz    t2, 3f
    xor     a0, a0, t4
3:
    and     a0, a0, t6
    addi    t1, t1, -1
    bnez    t1, 2b

    addi    a1, a1, 1
    addi    a2, a2, -1
    bnez    a2, 1b
4:
    ret

/* ============================================================================
 * Public: boot_oaxf_recv_to_ram(a0 = dst_buf, a1 = max_len, a2 = first_byte)
 *         -> a0 = total_size (>= 32) on OK, or BOOT_OAXF_ERR_* (< 0)
 *
 * Receives a complete file over OAXF v1 into `[dst_buf, dst_buf + total_size)`
 * using `first_byte` as byte 0 of the Start Packet. Transmits the final READY
 * before returning success, or transmits CANCEL before returning any error.
 * ============================================================================ */
.global boot_oaxf_recv_to_ram
.type   boot_oaxf_recv_to_ram, @function
boot_oaxf_recv_to_ram:
    /* Stack layout (64 B, 16-byte aligned):
     *   0..11  : 12-byte Start Packet / 4-byte Data Header + 2-byte CRC16
     *   16..47 : saved s0..s7, ra
     */
    addi    sp, sp, -64
    sw      ra, 60(sp)
    sw      s0, 56(sp)                  /* dst_ptr */
    sw      s1, 52(sp)                  /* max_len / remaining */
    sw      s2, 48(sp)                  /* total_size */
    sw      s3, 44(sp)                  /* retry_count */
    sw      s4, 40(sp)                  /* expected_seq (16-bit) */
    sw      s5, 36(sp)                  /* chunk_len */

    mv      s0, a0                      /* s0 = dst_buf */
    mv      s1, a1                      /* s1 = max_len */
    li      s3, 0                       /* s3 = retry_count */

    /* ------------------------------------------------------------------------
     * 1. Receive & validate 12-byte Start Packet
     * ------------------------------------------------------------------------ */
    sb      a2, 0(sp)                   /* byte 0 already read by caller */
    addi    a0, sp, 1
    li      a1, OAXF_START_SIZE - 1
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lox_cancel_timeout
    j       .Lox_check_start

.Lox_retry_start:
    addi    s3, s3, 1
    li      t0, OAXF_MAX_RETRIES
    bgtu    s3, t0, .Lox_cancel_retries

    call    _bios_oaxf_drain_idle
    li      a0, OAXF_CTRL_RETRY
    call    _bios_oaxf_tx_byte

    mv      a0, sp
    li      a1, OAXF_START_SIZE
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lox_cancel_timeout

.Lox_check_start:
    /* Check magic == "OAXF", flags == 0, and CRC-16 over bytes 0..9 */
    lw      t0, 0(sp)
    li      t1, OAXF_MAGIC
    bne     t0, t1, .Lox_retry_start

    lhu     t0, 8(sp)
    bnez    t0, .Lox_retry_start

    li      a0, OAXF_CRC16_INIT
    mv      a1, sp
    li      a2, 10
    call    _bios_oaxf_crc16
    lhu     t0, 10(sp)
    bne     a0, t0, .Lox_retry_start

    /* Valid Start Packet: verify 32 <= total_size <= max_len */
    lw      s2, 4(sp)                   /* s2 = total_size */
    li      t0, BOOT_HEADER_SIZE
    bltu    s2, t0, .Lox_cancel_size
    bgtu    s2, s1, .Lox_cancel_size

    /* Accept transfer: transmit READY to request chunk 0 */
    li      a0, OAXF_CTRL_READY
    call    _bios_oaxf_tx_byte

    /* ------------------------------------------------------------------------
     * 2. Receive Data Packets until remaining == 0
     * ------------------------------------------------------------------------ */
    mv      s1, s2                      /* s1 = remaining */
    li      s3, 0                       /* s3 = retry_count */
    li      s4, 0                       /* s4 = expected_seq */

.Lox_chunk_loop:
    beqz    s1, .Lox_done_ok

    /* Read 4-byte Data Header: seq (u16) + len (u16) */
    mv      a0, sp
    li      a1, OAXF_DATA_HDR_SIZE
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lox_cancel_timeout

    lhu     t0, 0(sp)                   /* seq */
    slli    t1, s4, 16
    srli    t1, t1, 16
    bne     t0, t1, .Lox_retry_chunk

    lhu     s5, 2(sp)                   /* chunk_len */
    beqz    s5, .Lox_retry_chunk
    li      t0, OAXF_MAX_CHUNK
    bgtu    s5, t0, .Lox_retry_chunk
    bgtu    s5, s1, .Lox_retry_chunk

    /* Read chunk_len payload bytes directly into s0 */
    mv      a0, s0
    mv      a1, s5
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lox_cancel_timeout

    /* Read 2-byte CRC-16 into sp+4 */
    addi    a0, sp, 4
    li      a1, 2
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lox_cancel_timeout

    /* Verify CRC-16 over 4-byte header + chunk_len payload */
    li      a0, OAXF_CRC16_INIT
    mv      a1, sp
    li      a2, OAXF_DATA_HDR_SIZE
    call    _bios_oaxf_crc16
    mv      a1, s0
    mv      a2, s5
    call    _bios_oaxf_crc16

    lhu     t0, 4(sp)
    bne     a0, t0, .Lox_retry_chunk

    /* Chunk valid: advance pointers & send READY (final ACK if remaining==0) */
    add     s0, s0, s5
    sub     s1, s1, s5
    addi    s4, s4, 1
    li      s3, 0

    li      a0, OAXF_CTRL_READY
    call    _bios_oaxf_tx_byte
    j       .Lox_chunk_loop

.Lox_retry_chunk:
    addi    s3, s3, 1
    li      t0, OAXF_MAX_RETRIES
    bgtu    s3, t0, .Lox_cancel_retries

    call    _bios_oaxf_drain_idle
    li      a0, OAXF_CTRL_RETRY
    call    _bios_oaxf_tx_byte
    j       .Lox_chunk_loop

.Lox_done_ok:
    mv      a0, s2                      /* return total_size */
    j       .Lox_ret

.Lox_cancel_timeout:
    li      a0, OAXF_CTRL_CANCEL
    call    _bios_oaxf_tx_byte
    li      a0, BOOT_OAXF_ERR_TIMEOUT
    j       .Lox_ret

.Lox_cancel_retries:
    li      a0, OAXF_CTRL_CANCEL
    call    _bios_oaxf_tx_byte
    li      a0, BOOT_OAXF_ERR_RETRIES
    j       .Lox_ret

.Lox_cancel_size:
    li      a0, OAXF_CTRL_CANCEL
    call    _bios_oaxf_tx_byte
    li      a0, BOOT_OAXF_ERR_TOO_LARGE

.Lox_ret:
    lw      s5, 36(sp)
    lw      s4, 40(sp)
    lw      s3, 44(sp)
    lw      s2, 48(sp)
    lw      s1, 52(sp)
    lw      s0, 56(sp)
    lw      ra, 60(sp)
    addi    sp, sp, 64
    ret
.size boot_oaxf_recv_to_ram, . - boot_oaxf_recv_to_ram
