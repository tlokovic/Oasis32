/*
 * ============================================================================
 * Oasis32 Serial Transfer Protocol (`OAXF`) — Send Operations
 * ============================================================================
 * Implements:
 *   - oaxf_send_begin
 *   - oaxf_send_chunk
 *
 * Calling Convention (RISC-V ILP32):
 *   - Validates caller `sess` pointer (non-NULL, 4-byte aligned) on entry.
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 *   - Zero library-owned global/.bss state.
 *
 * Reference: docs/SerialTransfer.md §5, §8.4
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "oaxf_internal.h"

.section .text

/* ----------------------------------------------------------------------------
 * oaxf_send_begin
 *
 * Sender-initiated transfer start:
 *   1. Builds the 12-byte Start Packet (`"OAXF"`, `total_size`, `flags = 0`,
 *      `crc16`) on the stack.
 *   2. Transmits the Start Packet and waits up to `OAXF_CTRL_TIMEOUT_US` (5 s)
 *      for the receiver's control byte (retransmitting up to `OAXF_MAX_RETRIES`
 *      times on `RETRY`, or returning `OAXF_ERR_CANCELLED` on `CANCEL`).
 *   3. Initializes `sess` (`OAXF_STATE_DONE` immediately if `total_size == 0`,
 *      otherwise `OAXF_STATE_ACTIVE`).
 *
 * Arguments:
 *   a0 = sess       (out: uninitialized 4-byte-aligned OAXF_SESSION_SIZE B)
 *   a1 = total_size (exact payload length in bytes)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAXF_ERR_TIMEOUT (-16),
 *        OAXF_ERR_CANCELLED (-17), OAXF_ERR_RETRIES (-18), or OAXF_ERR_PROTOCOL (-19)
 * ---------------------------------------------------------------------------- */
.section .text.oaxf_send_begin, "ax", @progbits
.global oaxf_send_begin
.type   oaxf_send_begin, @function
oaxf_send_begin:
    beqz    a0, .Lsb_invalid
    andi    t0, a0, 3
    bnez    t0, .Lsb_invalid

    /* Stack layout (32 B, 16-byte aligned):
     *   0..11 : 12-byte Start Packet
     *   16    : s2 (retry_count)
     *   20    : s1 (total_size)
     *   24    : s0 (sess)
     *   28    : ra
     */
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    mv      s0, a0                              /* s0 = sess */
    mv      s1, a1                              /* s1 = total_size */
    mv      s2, zero                            /* s2 = retry_count */

    /* Populate 12-byte Start Packet in `sp + 0..11` */
    li      t0, OAXF_MAGIC
    sw      t0, OAXF_START_OFF_MAGIC(sp)
    sw      s1, OAXF_START_OFF_TOTAL_SIZE(sp)
    sh      zero, OAXF_START_OFF_FLAGS(sp)

    li      a0, OAXF_CRC16_INIT
    mv      a1, sp
    li      a2, OAXF_START_OFF_CRC16            /* 10 bytes */
    call    _oaxf_crc16_update
    sh      a0, OAXF_START_OFF_CRC16(sp)

    /* Drain any stale RX bytes before transmitting Start Packet */
.Lsb_drain:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bgez    a0, .Lsb_drain

.Lsb_tx_loop:
    mv      a0, sp
    li      a1, OAXF_START_SIZE
    call    _oaxf_tx_buf

    li      a0, OAXF_CTRL_TIMEOUT_US
    call    _oaxf_rx_byte_timeout
    bltz    a0, .Lsb_done                       /* OAXF_ERR_TIMEOUT */

    li      t0, OAXF_CTRL_READY
    beq     a0, t0, .Lsb_ready
    li      t0, OAXF_CTRL_CANCEL
    beq     a0, t0, .Lsb_cancelled
    li      t0, OAXF_CTRL_RETRY
    bne     a0, t0, .Lsb_proto

    addi    s2, s2, 1
    li      t0, OAXF_MAX_RETRIES
    bgtu    s2, t0, .Lsb_retries
    j       .Lsb_tx_loop

.Lsb_ready:
    sw      s1, OAXF_SESS_OFF_TOTAL_SIZE(s0)
    sw      s1, OAXF_SESS_OFF_REMAINING(s0)
    sh      zero, OAXF_SESS_OFF_SEQ(s0)
    li      t0, OAXF_DIR_SEND
    sb      t0, OAXF_SESS_OFF_DIR(s0)
    li      t0, OAXF_STATE_ACTIVE
    bnez    s1, .Lsb_store_state
    li      t0, OAXF_STATE_DONE                 /* 0-byte transfer finished */
.Lsb_store_state:
    sb      t0, OAXF_SESS_OFF_STATE(s0)
    sw      s2, OAXF_SESS_OFF_RETRIES(s0)
    li      a0, ERR_OK
    j       .Lsb_done

.Lsb_cancelled:
    li      a0, OAXF_ERR_CANCELLED
    j       .Lsb_done

.Lsb_retries:
    li      a0, OAXF_ERR_RETRIES
    j       .Lsb_done

.Lsb_proto:
    li      a0, OAXF_ERR_PROTOCOL

.Lsb_done:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

.Lsb_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oaxf_send_chunk
 *
 * Transmits one Data Packet (`seq`, `len`, `src_buf[0..len-1]`, `crc16`) and
 * waits up to `OAXF_CTRL_TIMEOUT_US` (5 s) for the receiver's control byte.
 * Retransmits up to `OAXF_MAX_RETRIES` times on `RETRY`. On `READY`, advances
 * `seq` and decrements `remaining` (marking `OAXF_STATE_DONE` when 0).
 *
 * Arguments:
 *   a0 = sess    (valid `oaxf_session *` from `oaxf_send_begin`)
 *   a1 = src_buf (source payload bytes)
 *   a2 = len     (chunk length, `1 <= len <= 512` and `len <= remaining`)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAXF_ERR_TIMEOUT (-16),
 *        OAXF_ERR_CANCELLED (-17), OAXF_ERR_RETRIES (-18), or OAXF_ERR_PROTOCOL (-19)
 * ---------------------------------------------------------------------------- */
.section .text.oaxf_send_chunk, "ax", @progbits
.global oaxf_send_chunk
.type   oaxf_send_chunk, @function
oaxf_send_chunk:
    beqz    a0, .Lsc_invalid
    andi    t0, a0, 3
    bnez    t0, .Lsc_invalid

    lbu     t0, OAXF_SESS_OFF_DIR(a0)
    li      t1, OAXF_DIR_SEND
    bne     t0, t1, .Lsc_invalid
    lbu     t0, OAXF_SESS_OFF_STATE(a0)
    li      t1, OAXF_STATE_ACTIVE
    bne     t0, t1, .Lsc_invalid

    beqz    a1, .Lsc_invalid
    beqz    a2, .Lsc_invalid
    li      t0, OAXF_MAX_CHUNK
    bgtu    a2, t0, .Lsc_invalid
    lw      t0, OAXF_SESS_OFF_REMAINING(a0)
    bgtu    a2, t0, .Lsc_invalid

    /* Stack layout (32 B, 16-byte aligned):
     *   0..3  : 4-byte Data Packet header (`seq`, `len`)
     *   4..5  : 2-byte `crc16`
     *   12    : s3 (retry_count)
     *   16    : s2 (len)
     *   20    : s1 (src_buf)
     *   24    : s0 (sess)
     *   28    : ra
     */
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                              /* s0 = sess */
    mv      s1, a1                              /* s1 = src_buf */
    mv      s2, a2                              /* s2 = len */
    mv      s3, zero                            /* s3 = retry_count */

    /* Build 4-byte header and compute incremental CRC-16 */
    lhu     t0, OAXF_SESS_OFF_SEQ(s0)
    sh      t0, OAXF_DATA_OFF_SEQ(sp)
    sh      s2, OAXF_DATA_OFF_LEN(sp)

    li      a0, OAXF_CRC16_INIT
    mv      a1, sp
    li      a2, OAXF_DATA_HDR_SIZE
    call    _oaxf_crc16_update

    mv      a1, s1
    mv      a2, s2
    call    _oaxf_crc16_update
    sh      a0, 4(sp)

.Lsc_tx_loop:
    /* Transmit header (4 B), payload (`len` B), and CRC-16 (2 B) */
    mv      a0, sp
    li      a1, OAXF_DATA_HDR_SIZE
    call    _oaxf_tx_buf

    mv      a0, s1
    mv      a1, s2
    call    _oaxf_tx_buf

    addi    a0, sp, 4
    li      a1, OAXF_CRC_SIZE
    call    _oaxf_tx_buf

    /* Wait for receiver control byte */
    li      a0, OAXF_CTRL_TIMEOUT_US
    call    _oaxf_rx_byte_timeout
    bltz    a0, .Lsc_abort                      /* OAXF_ERR_TIMEOUT */

    li      t0, OAXF_CTRL_READY
    beq     a0, t0, .Lsc_ready
    li      t0, OAXF_CTRL_CANCEL
    beq     a0, t0, .Lsc_cancelled
    li      t0, OAXF_CTRL_RETRY
    bne     a0, t0, .Lsc_proto

    addi    s3, s3, 1
    li      t0, OAXF_MAX_RETRIES
    bgtu    s3, t0, .Lsc_retries
    j       .Lsc_tx_loop

.Lsc_ready:
    lw      t0, OAXF_SESS_OFF_RETRIES(s0)
    add     t0, t0, s3
    sw      t0, OAXF_SESS_OFF_RETRIES(s0)

    lhu     t0, OAXF_SESS_OFF_SEQ(s0)
    addi    t0, t0, 1
    sh      t0, OAXF_SESS_OFF_SEQ(s0)

    lw      t0, OAXF_SESS_OFF_REMAINING(s0)
    sub     t0, t0, s2
    sw      t0, OAXF_SESS_OFF_REMAINING(s0)
    bnez    t0, .Lsc_ok

    li      t0, OAXF_STATE_DONE
    sb      t0, OAXF_SESS_OFF_STATE(s0)

.Lsc_ok:
    li      a0, ERR_OK
    j       .Lsc_done

.Lsc_cancelled:
    li      a0, OAXF_ERR_CANCELLED
    j       .Lsc_abort

.Lsc_retries:
    li      a0, OAXF_ERR_RETRIES
    j       .Lsc_abort

.Lsc_proto:
    li      a0, OAXF_ERR_PROTOCOL

.Lsc_abort:
    li      t0, OAXF_STATE_ABORTED
    sb      t0, OAXF_SESS_OFF_STATE(s0)

.Lsc_done:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

.Lsc_invalid:
    li      a0, ERR_INVALID_ARG
    ret
