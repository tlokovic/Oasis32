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
#include "bios_ram.h"

#define OAXF_MAGIC                  0x4658414F  /* "OAXF" (little-endian) */
#define OAXF_START_SIZE             12
#define OAXF_DATA_HDR_SIZE          4
#define OAXF_MAX_CHUNK              496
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
 * Streaming OAXF v1 Receiver Session Layout (16 bytes, 4-byte aligned)
 *   0x00 : total_size   (u32)
 *   0x04 : remaining    (u32)
 *   0x08 : expected_seq (u32, low 16 bits used)
 *   0x0C : need_ready   (u32, 1 = transmit READY before next packet / EOF)
 * ============================================================================ */
#define BOAXF_OFF_TOTAL_SIZE        0x00
#define BOAXF_OFF_REMAINING         0x04
#define BOAXF_OFF_EXPECTED_SEQ      0x08
#define BOAXF_OFF_NEED_READY        0x0C

/* ============================================================================
 * Public: boot_oaxf_begin(a0 = sess, a1 = max_len, a2 = first_byte)
 *         -> a0 = total_size (>= 32) on OK, or BOOT_OAXF_ERR_* (< 0)
 *
 * Receives and validates the 12-byte OAXF Start Packet using `first_byte` as
 * byte 0, verifies `32 <= total_size <= max_len`, and initializes `sess` with
 * `need_ready = 1` (deferred READY so the caller can perform validation or
 * cancel before requesting chunk 0). On error, transmits CANCEL first.
 * ============================================================================ */
.global boot_oaxf_begin
.type   boot_oaxf_begin, @function
boot_oaxf_begin:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* sess */
    sw      s1, 36(sp)                  /* max_len */
    sw      s2, 32(sp)                  /* total_size */
    sw      s3, 28(sp)                  /* retry_count */

    mv      s0, a0
    mv      s1, a1
    li      s3, 0

    /* Receive remaining 11 bytes of Start Packet into sp+0..11 */
    sb      a2, 0(sp)
    addi    a0, sp, 1
    li      a1, OAXF_START_SIZE - 1
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lob_retry_start
    j       .Lob_check_start

.Lob_retry_start:
    addi    s3, s3, 1
    li      t0, OAXF_MAX_RETRIES
    bgtu    s3, t0, .Lob_cancel_retries

    /* Record BIOS OAXF retry in USB DPRAM */
    li      t0, BIOS_UART0_OAXF_RETRY_ADDR
    lw      t1, 0(t0)
    addi    t1, t1, 1
    sw      t1, 0(t0)

    call    _bios_oaxf_drain_idle
    li      a0, OAXF_CTRL_RETRY
    call    _bios_oaxf_tx_byte

    mv      a0, sp
    li      a1, OAXF_START_SIZE
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lob_retry_start

.Lob_check_start:
    lw      t0, 0(sp)
    li      t1, OAXF_MAGIC
    bne     t0, t1, .Lob_retry_start

    lhu     t0, 8(sp)
    bnez    t0, .Lob_retry_start

    li      a0, OAXF_CRC16_INIT
    mv      a1, sp
    li      a2, 10
    call    _bios_oaxf_crc16
    lhu     t0, 10(sp)
    bne     a0, t0, .Lob_retry_start

    /* Valid Start Packet: verify 32 <= total_size <= max_len */
    lw      s2, 4(sp)
    li      t0, BOOT_HEADER_SIZE
    bltu    s2, t0, .Lob_cancel_size
    bgtu    s2, s1, .Lob_cancel_size

    /* Initialize streaming session (defer READY until first next_chunk) */
    sw      s2, BOAXF_OFF_TOTAL_SIZE(s0)
    sw      s2, BOAXF_OFF_REMAINING(s0)
    sw      zero, BOAXF_OFF_EXPECTED_SEQ(s0)
    li      t0, 1
    sw      t0, BOAXF_OFF_NEED_READY(s0)

    mv      a0, s2
    j       .Lob_ret

.Lob_cancel_timeout:
    li      a0, OAXF_CTRL_CANCEL
    call    _bios_oaxf_tx_byte
    li      a0, BOOT_OAXF_ERR_TIMEOUT
    j       .Lob_ret

.Lob_cancel_retries:
    li      a0, OAXF_CTRL_CANCEL
    call    _bios_oaxf_tx_byte
    li      a0, BOOT_OAXF_ERR_RETRIES
    j       .Lob_ret

.Lob_cancel_size:
    li      a0, OAXF_CTRL_CANCEL
    call    _bios_oaxf_tx_byte
    li      a0, BOOT_OAXF_ERR_TOO_LARGE

.Lob_ret:
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size boot_oaxf_begin, . - boot_oaxf_begin


/* ============================================================================
 * Public: boot_oaxf_next_chunk(a0 = sess, a1 = dst_buf)
 *         -> a0 = chunk_len (1..512), 0 on EOF (final READY sent),
 *            or BOOT_OAXF_ERR_* (< 0, CANCEL sent)
 *
 * Transmits any deferred READY, then receives one verified Data Packet into
 * `dst_buf` (which must hold at least 512 bytes). Leaves `need_ready = 1` so
 * the caller can validate or write to SD while the host waits for READY.
 * ============================================================================ */
.global boot_oaxf_next_chunk
.type   boot_oaxf_next_chunk, @function
boot_oaxf_next_chunk:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* sess */
    sw      s1, 36(sp)                  /* dst_buf */
    sw      s2, 32(sp)                  /* remaining */
    sw      s3, 28(sp)                  /* retry_count */
    sw      s4, 24(sp)                  /* expected_seq */
    sw      s5, 20(sp)                  /* chunk_len */

    mv      s0, a0
    mv      s1, a1

    /* Send deferred READY for previous packet (or Start Packet) */
    lw      t0, BOAXF_OFF_NEED_READY(s0)
    beqz    t0, .Lon_check_eof
    sw      zero, BOAXF_OFF_NEED_READY(s0)
    li      a0, OAXF_CTRL_READY
    call    _bios_oaxf_tx_byte

.Lon_check_eof:
    lw      s2, BOAXF_OFF_REMAINING(s0)
    beqz    s2, .Lon_eof

    lw      s4, BOAXF_OFF_EXPECTED_SEQ(s0)
    li      s3, 0

.Lon_rx_loop:
    /* Read 4-byte Data Header: seq (u16) + len (u16) */
    mv      a0, sp
    li      a1, OAXF_DATA_HDR_SIZE
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lon_retry_chunk

    lhu     t0, 0(sp)                   /* seq */
    slli    t1, s4, 16
    srli    t1, t1, 16
    bne     t0, t1, .Lon_retry_chunk

    lhu     s5, 2(sp)                   /* chunk_len */
    beqz    s5, .Lon_retry_chunk
    li      t0, OAXF_MAX_CHUNK
    bgtu    s5, t0, .Lon_retry_chunk
    bgtu    s5, s2, .Lon_retry_chunk

    /* Read chunk_len payload bytes into dst_buf */
    mv      a0, s1
    mv      a1, s5
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lon_retry_chunk

    /* Read 2-byte CRC-16 into sp+4 */
    addi    a0, sp, 4
    li      a1, 2
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _bios_oaxf_rx_buf
    bnez    a0, .Lon_retry_chunk

    /* Verify CRC-16 over 4-byte header + chunk_len payload */
    li      a0, OAXF_CRC16_INIT
    mv      a1, sp
    li      a2, OAXF_DATA_HDR_SIZE
    call    _bios_oaxf_crc16
    mv      a1, s1
    mv      a2, s5
    call    _bios_oaxf_crc16

    lhu     t0, 4(sp)
    bne     a0, t0, .Lon_retry_chunk

    /* Chunk valid: update session and defer READY until next call */
    sub     s2, s2, s5
    addi    s4, s4, 1
    sw      s2, BOAXF_OFF_REMAINING(s0)
    sw      s4, BOAXF_OFF_EXPECTED_SEQ(s0)
    li      t0, 1
    sw      t0, BOAXF_OFF_NEED_READY(s0)

    mv      a0, s5
    j       .Lon_ret

.Lon_retry_chunk:
    addi    s3, s3, 1
    li      t0, OAXF_MAX_RETRIES
    bgtu    s3, t0, .Lon_cancel_retries

    /* Record BIOS OAXF retry in USB DPRAM */
    li      t0, BIOS_UART0_OAXF_RETRY_ADDR
    lw      t1, 0(t0)
    addi    t1, t1, 1
    sw      t1, 0(t0)

    call    _bios_oaxf_drain_idle
    li      a0, OAXF_CTRL_RETRY
    call    _bios_oaxf_tx_byte
    j       .Lon_rx_loop

.Lon_eof:
    li      a0, 0
    j       .Lon_ret

.Lon_cancel_timeout:
    li      a0, OAXF_CTRL_CANCEL
    call    _bios_oaxf_tx_byte
    li      a0, BOOT_OAXF_ERR_TIMEOUT
    j       .Lon_ret

.Lon_cancel_retries:
    li      a0, OAXF_CTRL_CANCEL
    call    _bios_oaxf_tx_byte
    li      a0, BOOT_OAXF_ERR_RETRIES

.Lon_ret:
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size boot_oaxf_next_chunk, . - boot_oaxf_next_chunk


/* ============================================================================
 * Public: boot_oaxf_cancel()
 *   Transmits OAXF_CTRL_CANCEL (0x18) to abort an active transfer cleanly.
 * ============================================================================ */
.global boot_oaxf_cancel
.type   boot_oaxf_cancel, @function
boot_oaxf_cancel:
    li      a0, OAXF_CTRL_CANCEL
    j       _bios_oaxf_tx_byte
.size boot_oaxf_cancel, . - boot_oaxf_cancel
