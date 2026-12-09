/*
 * ============================================================================
 * Oasis32 Serial Transfer Protocol (`OAXF`) — Receive Operations
 * ============================================================================
 * Implements:
 *   - oaxf_recv_begin
 *   - oaxf_recv_chunk
 *   - oaxf_recv_cancel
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
 * oaxf_recv_begin
 *
 * Sender-initiated receive start:
 *   1. Blocks indefinitely waiting for byte 0 of the 12-byte Start Packet
 *      (retries wait with `OAXF_BYTE_TIMEOUT_US`).
 *   2. Receives the remaining 11 bytes with `OAXF_BYTE_TIMEOUT_US` per byte.
 *   3. Validates `magic == "OAXF"`, `flags == 0`, and `crc16` (draining and
 *      issuing `RETRY` up to `OAXF_MAX_RETRIES` times on error).
 *   4. Initializes `sess` in `OAXF_STATE_AWAIT_READY`—holding the sender
 *      paused so the caller can inspect `total_size` (`a1`) before accepting
 *      (`oaxf_recv_chunk`) or rejecting (`oaxf_recv_cancel`).
 *
 * Arguments:
 *   a0 = sess (out: uninitialized 4-byte-aligned OAXF_SESSION_SIZE B)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAXF_ERR_TIMEOUT (-16),
 *        or OAXF_ERR_RETRIES (-18)
 *   a1 = total_size (valid when a0 == ERR_OK)
 * ---------------------------------------------------------------------------- */
.section .text.oaxf_recv_begin, "ax", @progbits
.global oaxf_recv_begin
.type   oaxf_recv_begin, @function
oaxf_recv_begin:
    li      t2, 0                               /* blocking = 0 (wait forever) */
    j       _oaxf_recv_begin_common

/* ----------------------------------------------------------------------------
 * oaxf_recv_try_begin
 *   Non-blocking variant of `oaxf_recv_begin`: polls `BIOS_SERIAL_TRY_READ`
 *   once for byte 0 of the Start Packet. If no byte is buffered, returns
 *   `ERR_EMPTY` (-3) immediately without blocking so callers can cooperatively
 *   poll keyboard/UI cancel input. Once byte 0 arrives, completes the full
 *   Start Packet handshake identically to `oaxf_recv_begin`.
 * ---------------------------------------------------------------------------- */
.section .text.oaxf_recv_try_begin, "ax", @progbits
.global oaxf_recv_try_begin
.type   oaxf_recv_try_begin, @function
oaxf_recv_try_begin:
    li      t2, 1                               /* non-blocking byte-0 probe */

_oaxf_recv_begin_common:
    beqz    a0, .Lrb_invalid
    andi    t0, a0, 3
    bnez    t0, .Lrb_invalid

    /* Stack layout (32 B, 16-byte aligned):
     *   0..11 : 12-byte Start Packet buffer
     *   16    : s1 (retry_count)
     *   20    : s0 (sess)
     *   24    : ra
     */
    addi    sp, sp, -32
    sw      ra, 24(sp)
    sw      s0, 20(sp)
    sw      s1, 16(sp)

    mv      s0, a0                              /* s0 = sess */
    mv      s1, zero                            /* s1 = retry_count */

.Lrb_wait_start:
    /* First attempt: blocking or non-blocking probe; retries use 2 s timeout */
    bnez    s1, .Lrb_retry_byte0
    bnez    t2, .Lrb_try_byte0
    li      a7, BIOS_SERIAL_READ
    ecall
    sb      a0, 0(sp)
    j       .Lrb_read_rest

.Lrb_try_byte0:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bltz    a0, .Lrb_done                       /* ERR_EMPTY -> return immediately */
    sb      a0, 0(sp)
    j       .Lrb_read_rest

.Lrb_retry_byte0:
    li      a0, OAXF_BYTE_TIMEOUT_US
    call    _oaxf_rx_byte_timeout
    bltz    a0, .Lrb_cancel_timeout
    sb      a0, 0(sp)

.Lrb_read_rest:
    addi    a0, sp, 1
    li      a1, OAXF_START_SIZE - 1             /* remaining 11 bytes */
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _oaxf_rx_buf_timeout
    bltz    a0, .Lrb_bad_start

    /* Validate magic ("OAXF"), flags == 0, and CRC-16 over bytes 0..9 */
    lw      t0, OAXF_START_OFF_MAGIC(sp)
    li      t1, OAXF_MAGIC
    bne     t0, t1, .Lrb_bad_start

    lhu     t0, OAXF_START_OFF_FLAGS(sp)
    bnez    t0, .Lrb_bad_start

    li      a0, OAXF_CRC16_INIT
    mv      a1, sp
    li      a2, OAXF_START_OFF_CRC16            /* 10 bytes */
    call    _oaxf_crc16_update

    lhu     t0, OAXF_START_OFF_CRC16(sp)
    bne     a0, t0, .Lrb_bad_start

    /* Valid Start Packet: initialize `sess` in AWAIT_READY (sender paused) */
    lw      a1, OAXF_START_OFF_TOTAL_SIZE(sp)
    sw      a1, OAXF_SESS_OFF_TOTAL_SIZE(s0)
    sw      a1, OAXF_SESS_OFF_REMAINING(s0)
    sh      zero, OAXF_SESS_OFF_SEQ(s0)
    li      t0, OAXF_DIR_RECV
    sb      t0, OAXF_SESS_OFF_DIR(s0)
    li      t0, OAXF_STATE_AWAIT_READY
    sb      t0, OAXF_SESS_OFF_STATE(s0)
    sw      s1, OAXF_SESS_OFF_RETRIES(s0)

    li      a0, ERR_OK
    j       .Lrb_done

.Lrb_bad_start:
    addi    s1, s1, 1
    li      t0, OAXF_MAX_RETRIES
    bgtu    s1, t0, .Lrb_cancel_retries

    li      a0, OAXF_DRAIN_IDLE_US
    call    _oaxf_drain_idle
    li      a0, OAXF_CTRL_RETRY
    call    _oaxf_tx_byte
    j       .Lrb_wait_start

.Lrb_cancel_retries:
    li      a0, OAXF_DRAIN_IDLE_US
    call    _oaxf_drain_idle
    li      a0, OAXF_CTRL_CANCEL
    call    _oaxf_tx_byte
    li      a0, OAXF_ERR_RETRIES
    j       .Lrb_done

.Lrb_cancel_timeout:
    li      a0, OAXF_CTRL_CANCEL
    call    _oaxf_tx_byte
    li      a0, OAXF_ERR_TIMEOUT

.Lrb_done:
    lw      s1, 16(sp)
    lw      s0, 20(sp)
    lw      ra, 24(sp)
    addi    sp, sp, 32
    ret

.Lrb_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oaxf_recv_chunk
 *
 * Acknowledges the prior Start Packet or Data Packet with `OAXF_CTRL_READY`.
 *   - If `sess->remaining == 0`: marks `sess` as `OAXF_STATE_DONE` and returns
 *     `0` (transfer complete).
 *   - Otherwise: receives and validates the next Data Packet directly into
 *     `dst_buf` (draining and issuing `RETRY` up to `OAXF_MAX_RETRIES` times),
 *     updates `remaining` and `seq`, keeps `sess` in `OAXF_STATE_AWAIT_READY`,
 *     and returns `chunk_len` (`1..512`).
 *
 * Arguments:
 *   a0 = sess    (valid `oaxf_session *` from `oaxf_recv_begin`)
 *   a1 = dst_buf (destination buffer; must be non-NULL when remaining > 0)
 *   a2 = max_len (capacity of `dst_buf`, >= 512 recommended)
 * Returns:
 *   a0 = chunk_len (`1..512`, or `0` on completion), ERR_INVALID_ARG (-2),
 *        OAXF_ERR_TIMEOUT (-16), OAXF_ERR_RETRIES (-18), or OAXF_ERR_PROTOCOL (-19)
 * ---------------------------------------------------------------------------- */
.section .text.oaxf_recv_chunk, "ax", @progbits
.global oaxf_recv_chunk
.type   oaxf_recv_chunk, @function
oaxf_recv_chunk:
    beqz    a0, .Lrc_invalid
    andi    t0, a0, 3
    bnez    t0, .Lrc_invalid

    lbu     t0, OAXF_SESS_OFF_DIR(a0)
    li      t1, OAXF_DIR_RECV
    bne     t0, t1, .Lrc_invalid
    lbu     t0, OAXF_SESS_OFF_STATE(a0)
    li      t1, OAXF_STATE_AWAIT_READY
    bne     t0, t1, .Lrc_invalid

    /* Check if transfer is ready to complete (`remaining == 0`) */
    lw      t0, OAXF_SESS_OFF_REMAINING(a0)
    beqz    t0, .Lrc_finish_transfer

    /* Remaining > 0: caller must provide a valid destination buffer */
    beqz    a1, .Lrc_invalid
    beqz    a2, .Lrc_invalid

    /* Stack layout (48 B, 16-byte aligned):
     *   0..3  : 4-byte Data Packet header (`seq`, `len`)
     *   4..5  : 2-byte received `crc16`
     *   16..43: saved s0-s5, ra
     */
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)

    mv      s0, a0                              /* s0 = sess */
    mv      s1, a1                              /* s1 = dst_buf */
    mv      s2, a2                              /* s2 = max_len */
    mv      s3, zero                            /* s3 = retry_count */

    /* Acknowledge previous Start Packet or Data Packet so sender sends next */
    li      a0, OAXF_CTRL_READY
    call    _oaxf_tx_byte

.Lrc_recv_pkt:
    /* Read 4-byte header (`seq`, `len`) */
    mv      a0, sp
    li      a1, OAXF_DATA_HDR_SIZE
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _oaxf_rx_buf_timeout
    bltz    a0, .Lrc_bad_pkt

    lhu     s4, OAXF_DATA_OFF_SEQ(sp)           /* s4 = pkt_seq */
    lhu     s5, OAXF_DATA_OFF_LEN(sp)           /* s5 = pkt_len */

    /* Validate `1 <= pkt_len <= OAXF_MAX_CHUNK` and `pkt_len <= remaining` */
    beqz    s5, .Lrc_bad_pkt
    li      t0, OAXF_MAX_CHUNK
    bgtu    s5, t0, .Lrc_bad_pkt
    lw      t0, OAXF_SESS_OFF_REMAINING(s0)
    bgtu    s5, t0, .Lrc_bad_pkt

    /* Valid protocol length, but exceeds caller's `dst_buf` capacity -> PROTOCOL */
    bgtu    s5, s2, .Lrc_cancel_proto

    /* Read `pkt_len` payload bytes directly into `dst_buf` */
    mv      a0, s1
    mv      a1, s5
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _oaxf_rx_buf_timeout
    bltz    a0, .Lrc_bad_pkt

    /* Read 2-byte CRC-16 trailer into `sp + 4..5` */
    addi    a0, sp, 4
    li      a1, OAXF_CRC_SIZE
    li      a2, OAXF_BYTE_TIMEOUT_US
    call    _oaxf_rx_buf_timeout
    bltz    a0, .Lrc_bad_pkt

    /* Verify sequence number */
    lhu     t0, OAXF_SESS_OFF_SEQ(s0)
    bne     s4, t0, .Lrc_bad_pkt

    /* Compute incremental CRC-16 over 4-byte header + `pkt_len` payload */
    li      a0, OAXF_CRC16_INIT
    mv      a1, sp
    li      a2, OAXF_DATA_HDR_SIZE
    call    _oaxf_crc16_update

    mv      a1, s1
    mv      a2, s5
    call    _oaxf_crc16_update

    lhu     t0, 4(sp)
    bne     a0, t0, .Lrc_bad_pkt

    /* Packet valid: advance `remaining` and `seq`, keep state = AWAIT_READY */
    lw      t0, OAXF_SESS_OFF_REMAINING(s0)
    sub     t0, t0, s5
    sw      t0, OAXF_SESS_OFF_REMAINING(s0)

    lhu     t0, OAXF_SESS_OFF_SEQ(s0)
    addi    t0, t0, 1
    sh      t0, OAXF_SESS_OFF_SEQ(s0)

    lw      t0, OAXF_SESS_OFF_RETRIES(s0)
    add     t0, t0, s3
    sw      t0, OAXF_SESS_OFF_RETRIES(s0)

    mv      a0, s5                              /* return chunk_len */
    j       .Lrc_done

.Lrc_bad_pkt:
    addi    s3, s3, 1
    li      t0, OAXF_MAX_RETRIES
    bgtu    s3, t0, .Lrc_cancel_retries

    li      a0, OAXF_DRAIN_IDLE_US
    call    _oaxf_drain_idle
    li      a0, OAXF_CTRL_RETRY
    call    _oaxf_tx_byte
    j       .Lrc_recv_pkt

.Lrc_cancel_proto:
    li      a0, OAXF_DRAIN_IDLE_US
    call    _oaxf_drain_idle
    li      t0, OAXF_STATE_ABORTED
    sb      t0, OAXF_SESS_OFF_STATE(s0)
    li      a0, OAXF_CTRL_CANCEL
    call    _oaxf_tx_byte
    li      a0, OAXF_ERR_PROTOCOL
    j       .Lrc_done

.Lrc_cancel_retries:
    li      a0, OAXF_DRAIN_IDLE_US
    call    _oaxf_drain_idle
    li      t0, OAXF_STATE_ABORTED
    sb      t0, OAXF_SESS_OFF_STATE(s0)
    li      a0, OAXF_CTRL_CANCEL
    call    _oaxf_tx_byte
    li      a0, OAXF_ERR_RETRIES
    j       .Lrc_done

.Lrc_cancel_timeout:
    li      t0, OAXF_STATE_ABORTED
    sb      t0, OAXF_SESS_OFF_STATE(s0)
    li      a0, OAXF_CTRL_CANCEL
    call    _oaxf_tx_byte
    li      a0, OAXF_ERR_TIMEOUT

.Lrc_done:
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret

.Lrc_finish_transfer:
    /* Send final READY acknowledging the last chunk (or 0-byte Start Packet) */
    li      t0, OAXF_STATE_DONE
    sb      t0, OAXF_SESS_OFF_STATE(a0)
    li      a0, OAXF_CTRL_READY
    li      a7, BIOS_SERIAL_WRITE
    ecall
    li      a0, 0                               /* 0 bytes -> transfer complete */
    ret

.Lrc_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oaxf_recv_cancel
 *
 * Transmits `OAXF_CTRL_CANCEL` (`0x18`) to abort an active receive session
 * immediately and marks `sess` as `OAXF_STATE_ABORTED`. Valid immediately
 * after `oaxf_recv_begin` or after any `oaxf_recv_chunk`.
 *
 * Arguments:
 *   a0 = sess (valid `oaxf_session *` in `OAXF_STATE_AWAIT_READY`)
 * Returns:
 *   a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 * ---------------------------------------------------------------------------- */
.section .text.oaxf_recv_cancel, "ax", @progbits
.global oaxf_recv_cancel
.type   oaxf_recv_cancel, @function
oaxf_recv_cancel:
    beqz    a0, .Lrcan_invalid
    andi    t0, a0, 3
    bnez    t0, .Lrcan_invalid

    lbu     t0, OAXF_SESS_OFF_DIR(a0)
    li      t1, OAXF_DIR_RECV
    bne     t0, t1, .Lrcan_invalid
    lbu     t0, OAXF_SESS_OFF_STATE(a0)
    li      t1, OAXF_STATE_AWAIT_READY
    bne     t0, t1, .Lrcan_invalid

    li      t0, OAXF_STATE_ABORTED
    sb      t0, OAXF_SESS_OFF_STATE(a0)
    li      a0, OAXF_CTRL_CANCEL
    li      a7, BIOS_SERIAL_WRITE
    ecall
    li      a0, ERR_OK
    ret

.Lrcan_invalid:
    li      a0, ERR_INVALID_ARG
    ret
