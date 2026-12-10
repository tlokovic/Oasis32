/*
 * ============================================================================
 * Oasis32 Text Buffer Library — Layer 2a (`opring`) Tier 1 Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Pure RAM-only unit tests using tiny rings (32 B / 48 B) to hammer:
 *   - opring_init (NULL / cap=0 / normal) & opring_clear / opring_clear_side
 *   - All 5 opcodes round-tripped on BOTH Side 0 (Undo) and Side 1 (Redo)
 *     at unaligned & wrap-straddling offsets
 *   - opring_update_near_cp on both sides (in-place update + error check)
 *   - Whole-batch far-end eviction on both sides across wrap boundaries
 *   - Circular arc-sliding (gap_far -> gap_now) in BOTH directions:
 *       * Side 0 counter-clockwise slide (s0_len <= s1_len)
 *       * Side 1 clockwise slide         (s1_len <  s0_len)
 *   - ILP32 ABI preservation (`TEST_CALL`) and 16-byte buffer canaries
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "opring.h"
#include "test_harness.h"

#define OR_TEST_CAP         48
#define OR_BIG_CAP          300

.section .text

.global test_opring_unit
.type   test_opring_unit, @function
test_opring_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    /* Init canaries */
    la      a0, or_slab
    li      a1, OR_TEST_CAP
    call    test_canary_init
    la      a0, or_tmp
    li      a1, 32
    call    test_canary_init
    la      a0, or_big_slab
    li      a1, OR_BIG_CAP
    call    test_canary_init

    la      s0, or_ctx

    /* ------------------------------------------------------------------------
     * 1. opring_init error cases & cap == 0
     * ------------------------------------------------------------------------ */
    li      a0, 0
    la      a1, or_slab
    li      a2, OR_TEST_CAP
    TEST_CALL opring_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_or_init_null_r

    mv      a0, s0
    li      a1, 0
    li      a2, 16
    TEST_CALL opring_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_or_init_null_mem

    mv      a0, s0
    li      a1, 0
    li      a2, 0
    TEST_CALL opring_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_init_cap0

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_peek_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_NONE, str_or_cap0_peek

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 0
    li      a4, 0
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_or_cap0_push

    /* ------------------------------------------------------------------------
     * 2. All 5 opcodes round-trip on Side 0 (Undo)
     *    Total = 6 + 6 + 7 + 8 + 15 = 42 B in 48 B ring
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, or_slab
    li      a2, OR_TEST_CAP
    TEST_CALL opring_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_init_48

    /* Push CP(0x12345678) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 0x12345678
    li      a4, 0
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s0_cp

    /* Test update_near_cp in place: 0x12345678 -> 0x87654321 */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 0x87654321
    TEST_CALL opring_update_near_cp
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s0_ucp_ok

    /* Push DEL_BYTE(0xABCDEF01) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 0xABCDEF01
    li      a4, 0
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s0_db

    /* update_near_cp must fail when near end is DEL_BYTE */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 99
    TEST_CALL opring_update_near_cp
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_or_s0_ucp_fail

    /* Push INS_BYTE(0x00000042, 'Z') */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_INS_BYTE
    li      a3, 0x42
    li      a4, 'Z'
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s0_ib

    /* Push DEL_RANGE(0x00102030, 0x1234) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_RANGE
    li      a3, 0x00102030
    li      a4, 0x1234
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s0_dr

    /* Push INS_RANGE(0xDEADBEEF, 5, "Hello") */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 0xDEADBEEF
    li      a3, 5
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s0_ir_res
    mv      a1, a1                          /* payload_off */
    mv      a0, s0
    la      a2, str_or_hello
    li      a3, 5
    TEST_CALL opring_write_bytes

    /* Verify len == 42, free == 6 */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_side_len
    TEST_ASSERT_EQ_IMM a0, 42, str_or_s0_len42

    mv      a0, s0
    TEST_CALL opring_free
    TEST_ASSERT_EQ_IMM a0, 6, str_or_s0_free6

    /* Peek & read INS_RANGE payload, then pop all 5 in LIFO order */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_peek_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_RANGE, str_or_s0_pk_ir
    TEST_ASSERT_EQ_IMM a1, 0xDEADBEEF, str_or_s0_pk_ir_pos
    TEST_ASSERT_EQ_IMM a2, 5, str_or_s0_pk_ir_len

    mv      a1, a3                          /* payload_off */
    mv      a0, s0
    la      a2, or_tmp
    li      a3, 5
    TEST_CALL opring_read_bytes
    la      t0, or_tmp
    sb      zero, 5(t0)
    la      a0, or_tmp
    la      a1, str_or_hello
    la      a2, str_or_s0_ir_str
    call    test_assert_streq

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_RANGE, str_or_s0_pop_ir

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_RANGE, str_or_s0_pop_dr
    TEST_ASSERT_EQ_IMM a1, 0x00102030, str_or_s0_pop_dr_pos
    TEST_ASSERT_EQ_IMM a2, 0x1234, str_or_s0_pop_dr_len

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_BYTE, str_or_s0_pop_ib
    TEST_ASSERT_EQ_IMM a1, 0x42, str_or_s0_pop_ib_pos
    TEST_ASSERT_EQ_IMM a2, 'Z', str_or_s0_pop_ib_val

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_BYTE, str_or_s0_pop_db
    TEST_ASSERT_EQ_IMM a1, 0xABCDEF01, str_or_s0_pop_db_pos

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_s0_pop_cp
    TEST_ASSERT_EQ_IMM a1, 0x87654321, str_or_s0_pop_cp_pos

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_NONE, str_or_s0_pop_empty

    /* ------------------------------------------------------------------------
     * 3. Mirror test: all 5 opcodes on Side 1 (Redo, wraps immediately!)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 0x11223344
    li      a4, 0
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s1_cp

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, 0x55667788
    TEST_CALL opring_update_near_cp
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s1_ucp_ok

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 0xCAFEBABE
    li      a4, 0
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s1_db

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_INS_BYTE
    li      a3, 0x77
    li      a4, '!'
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s1_ib

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_DEL_RANGE
    li      a3, 0x00AABBCC
    li      a4, 0xBEEF
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s1_dr

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, 0x01020304
    li      a3, 5
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_s1_ir_res
    mv      a0, s0
    la      a2, str_or_hello
    li      a3, 5
    TEST_CALL opring_write_bytes

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_peek_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_RANGE, str_or_s1_pk_ir
    TEST_ASSERT_EQ_IMM a1, 0x01020304, str_or_s1_pk_ir_pos
    TEST_ASSERT_EQ_IMM a2, 5, str_or_s1_pk_ir_len
    mv      a1, a3
    mv      a0, s0
    la      a2, or_tmp
    li      a3, 5
    TEST_CALL opring_read_bytes
    la      t0, or_tmp
    sb      zero, 5(t0)
    la      a0, or_tmp
    la      a1, str_or_hello
    la      a2, str_or_s1_ir_str
    call    test_assert_streq

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_RANGE, str_or_s1_pop_ir

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_RANGE, str_or_s1_pop_dr
    TEST_ASSERT_EQ_IMM a1, 0x00AABBCC, str_or_s1_pop_dr_pos
    TEST_ASSERT_EQ_IMM a2, 0xBEEF, str_or_s1_pop_dr_len

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_BYTE, str_or_s1_pop_ib
    TEST_ASSERT_EQ_IMM a1, 0x77, str_or_s1_pop_ib_pos
    TEST_ASSERT_EQ_IMM a2, '!', str_or_s1_pop_ib_val

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_BYTE, str_or_s1_pop_db
    TEST_ASSERT_EQ_IMM a1, 0xCAFEBABE, str_or_s1_pop_db_pos

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_s1_pop_cp
    TEST_ASSERT_EQ_IMM a1, 0x55667788, str_or_s1_pop_cp_pos

    /* ------------------------------------------------------------------------
     * 4. Whole-batch far-end eviction + wrap-around on tiny 32-byte ring
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, or_slab
    li      a2, 32
    TEST_CALL opring_init

    /* Batch 1 on Side 0: CP(10) + DEL_BYTE(11) = 12 B */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 10
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 11
    li      a4, 0
    TEST_CALL opring_push_fixed

    /* Batch 2 on Side 0: CP(20) + INS_BYTE(21, 'Q') = 13 B (total = 25 B, free = 7 B) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 20
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_INS_BYTE
    li      a3, 21
    li      a4, 'Q'
    TEST_CALL opring_push_fixed

    /* DEL_RANGE (8 B) must fail with TBUF_ERR_NO_SPACE (only 7 B free) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_RANGE
    li      a3, 30
    li      a4, 99
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_or_ev_nospc

    /* Evict furthest whole batch (Batch 1 = 12 B) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 12, str_or_ev_s0_12

    /* Now DEL_RANGE (8 B) succeeds and wraps around 32 B boundary! */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_RANGE
    li      a3, 30
    li      a4, 99
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_ev_wrap_ok

    /* Pop DEL_RANGE, INS_BYTE, CP(20) -> Side 0 empty */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_RANGE, str_or_ev_pop1
    TEST_ASSERT_EQ_IMM a1, 30, str_or_ev_pop1_p
    TEST_ASSERT_EQ_IMM a2, 99, str_or_ev_pop1_l

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_BYTE, str_or_ev_pop2
    TEST_ASSERT_EQ_IMM a2, 'Q', str_or_ev_pop2_v

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_ev_pop3
    TEST_ASSERT_EQ_IMM a1, 20, str_or_ev_pop3_p

    /* ------------------------------------------------------------------------
     * 5A. Arc-sliding: Side 0 counter-clockwise slide (s0_len <= s1_len)
     *     cap = 48: S0 = 24 B (2x12 B batches), S1 = 21 B (6+8+7 B) -> gap_now=3
     *     Evict S0 batch 1 (12 B) -> s0_len=12, s1_len=21, gap_now=3, gap_far=12
     *     Push 15 B INS_RANGE onto S1 -> forces S0 counter-clockwise slide!
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, or_slab
    li      a2, OR_TEST_CAP
    TEST_CALL opring_init

    /* S0 Batch 1: CP(1) + DEL_BYTE(2) = 12 B */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 1
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 2
    li      a4, 0
    TEST_CALL opring_push_fixed

    /* S0 Batch 2: CP(3) + DEL_BYTE(4) = 12 B */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 3
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 4
    li      a4, 0
    TEST_CALL opring_push_fixed

    /* S1: CP(9) + DEL_RANGE(10, 5) + INS_BYTE(11, 'A') = 21 B */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 9
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_DEL_RANGE
    li      a3, 10
    li      a4, 5
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_INS_BYTE
    li      a3, 11
    li      a4, 'A'
    TEST_CALL opring_push_fixed

    /* Evict S0 batch 1 (12 B) -> gap_far = 12, gap_now = 3 */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 12, str_or_sl0_ev

    /* Push 15 B INS_RANGE("ABCDE") onto S1 -> coalesces gap_far by sliding S0! */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, 777
    li      a3, 5
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_sl0_ir
    mv      a0, s0
    la      a2, str_or_abcde
    li      a3, 5
    TEST_CALL opring_write_bytes

    /* Verify ring is 100% full (12 + 36 = 48 B, free == 0) */
    mv      a0, s0
    TEST_CALL opring_free
    TEST_ASSERT_EQ_IMM a0, 0, str_or_sl0_free0

    /* Verify S0 survived slide intact: DEL_BYTE(4), CP(3) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_BYTE, str_or_sl0_s0_db
    TEST_ASSERT_EQ_IMM a1, 4, str_or_sl0_s0_db_p

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_sl0_s0_cp
    TEST_ASSERT_EQ_IMM a1, 3, str_or_sl0_s0_cp_p

    /* Verify S1 intact: INS_RANGE("ABCDE"), INS_BYTE(11,'A'), DEL_RANGE(10,5), CP(9) */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_peek_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_RANGE, str_or_sl0_s1_ir
    TEST_ASSERT_EQ_IMM a1, 777, str_or_sl0_s1_ir_p
    mv      a1, a3
    mv      a0, s0
    la      a2, or_tmp
    li      a3, 5
    TEST_CALL opring_read_bytes
    la      t0, or_tmp
    sb      zero, 5(t0)
    la      a0, or_tmp
    la      a1, str_or_abcde
    la      a2, str_or_sl0_s1_str
    call    test_assert_streq

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_BYTE, str_or_sl0_s1_ib
    TEST_ASSERT_EQ_IMM a2, 'A', str_or_sl0_s1_ib_v

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_RANGE, str_or_sl0_s1_dr
    TEST_ASSERT_EQ_IMM a2, 5, str_or_sl0_s1_dr_l

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_sl0_s1_cp
    TEST_ASSERT_EQ_IMM a1, 9, str_or_sl0_s1_cp_p

    /* ------------------------------------------------------------------------
     * 5B. Arc-sliding: Side 1 clockwise slide (s1_len < s0_len)
     *     cap = 48: S0 = 21 B, S1 = 24 B (2x12 B batches) -> gap_now=3
     *     Evict S1 batch 1 (12 B) -> s0_len=21, s1_len=12, gap_now=3, gap_far=12
     *     Push 15 B INS_RANGE onto S0 -> forces S1 clockwise slide!
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    TEST_CALL opring_clear

    /* S0: CP(100) + DEL_RANGE(101, 7) + INS_BYTE(102, 'M') = 21 B */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 100
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_RANGE
    li      a3, 101
    li      a4, 7
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_INS_BYTE
    li      a3, 102
    li      a4, 'M'
    TEST_CALL opring_push_fixed

    /* S1 Batch 1: CP(200) + DEL_BYTE(201) = 12 B */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 200
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 201
    li      a4, 0
    TEST_CALL opring_push_fixed

    /* S1 Batch 2: CP(300) + DEL_BYTE(301) = 12 B */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 300
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 301
    li      a4, 0
    TEST_CALL opring_push_fixed

    /* Evict S1 batch 1 (12 B) -> gap_far = 12, gap_now = 3 */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 12, str_or_sl1_ev

    /* Push 15 B INS_RANGE("Hello") onto S0 -> coalesces gap_far by sliding S1! */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 888
    li      a3, 5
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_sl1_ir
    mv      a0, s0
    la      a2, str_or_hello
    li      a3, 5
    TEST_CALL opring_write_bytes

    mv      a0, s0
    TEST_CALL opring_free
    TEST_ASSERT_EQ_IMM a0, 0, str_or_sl1_free0

    /* Verify S1 survived clockwise slide intact: DEL_BYTE(301), CP(300) */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_BYTE, str_or_sl1_s1_db
    TEST_ASSERT_EQ_IMM a1, 301, str_or_sl1_s1_db_p

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_sl1_s1_cp
    TEST_ASSERT_EQ_IMM a1, 300, str_or_sl1_s1_cp_p

    /* Verify S0 intact: INS_RANGE("Hello"), INS_BYTE(102,'M'), DEL_RANGE(101,7), CP(100) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_peek_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_RANGE, str_or_sl1_s0_ir
    TEST_ASSERT_EQ_IMM a1, 888, str_or_sl1_s0_ir_p
    mv      a1, a3
    mv      a0, s0
    la      a2, or_tmp
    li      a3, 5
    TEST_CALL opring_read_bytes
    la      t0, or_tmp
    sb      zero, 5(t0)
    la      a0, or_tmp
    la      a1, str_or_hello
    la      a2, str_or_sl1_s0_str
    call    test_assert_streq

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_BYTE, str_or_sl1_s0_ib
    TEST_ASSERT_EQ_IMM a2, 'M', str_or_sl1_s0_ib_v

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_RANGE, str_or_sl1_s0_dr
    TEST_ASSERT_EQ_IMM a2, 7, str_or_sl1_s0_dr_l

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_sl1_s0_cp
    TEST_ASSERT_EQ_IMM a1, 100, str_or_sl1_s0_cp_p

    /* ------------------------------------------------------------------------
     * 6. OP_INS_RANGE len=260 (len_hi != 0), len=0, & far-end eviction over
     *    OP_INS_RANGE on BOTH sides (300-byte slab)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, or_big_slab
    li      a2, OR_BIG_CAP
    TEST_CALL opring_init

    /* Side 0 Batch 1: CP(11) [6B] + INS_RANGE(22, 260) [270B] = 276 B */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 11
    li      a4, 0
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_big_s0_cp1

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 22
    li      a3, 260
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_big_s0_ir260

    /* Side 0 Batch 2: CP(33) [6B] + INS_RANGE(44, 0) [10B] = 16 B (total 292 B) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 33
    li      a4, 0
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_big_s0_cp2

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 44
    li      a3, 0
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_big_s0_ir0

    /* Pop len=0 INS_RANGE and verify (op=5, pos=44, len=0) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_INS_RANGE, str_or_big_s0_pop0_op
    TEST_ASSERT_EQ_IMM a1, 44, str_or_big_s0_pop0_pos
    TEST_ASSERT_EQ_IMM a2, 0, str_or_big_s0_pop0_len

    /* Push DEL_BYTE(55) onto Batch 2 (Batch 2 is now CP(33)+DEL_BYTE(55) = 12 B) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 55
    li      a4, 0
    TEST_CALL opring_push_fixed

    /* Evict Batch 1 from Side 0 far end -> must step forward over 270B INS_RANGE */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 276, str_or_big_s0_ev276

    /* Evict remaining Batch 2 -> must return 12 and empty Side 0 */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 12, str_or_big_s0_ev12
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_side_len
    TEST_ASSERT_EQ_IMM a0, 0, str_or_big_s0_empty

    /* Mirror on Side 1: Batch 1 = CP(66)+INS_RANGE(77, 260) [276 B], Batch 2 = CP(88)+DEL_BYTE(99) [12 B] */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 66
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, 77
    li      a3, 260
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_big_s1_ir260
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 88
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 99
    li      a4, 0
    TEST_CALL opring_push_fixed

    /* Evict Batch 1 from Side 1 far end -> steps backward over 270B INS_RANGE */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 276, str_or_big_s1_ev276

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_BYTE, str_or_big_s1_db
    TEST_ASSERT_EQ_IMM a1, 99, str_or_big_s1_db_p
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_big_s1_cp
    TEST_ASSERT_EQ_IMM a1, 88, str_or_big_s1_cp_p

    /* ------------------------------------------------------------------------
     * 7. Wrap-straddling circular arc slides in BOTH directions (cap = 48)
     * ------------------------------------------------------------------------ */
    /* 7A: Slide Side 0 counter-clockwise across 48->0 boundary */
    mv      a0, s0
    la      a1, or_slab
    li      a2, OR_TEST_CAP
    TEST_CALL opring_init

    /* Advance s0_far to 42: push 42B batch (CP[6] + INS_RANGE(26)[36]), then CP(1)[6], evict 42B */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 0
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 0
    li      a3, 26
    TEST_CALL opring_push_ins_range_reserve
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 1
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 42, str_or_ws0_adv42

    /* Now s0_far=42, s0_len=6 (CP(1)). Finish Batch 1 (DEL_BYTE(2)) -> [42..6) straddles 48->0! */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 2
    li      a4, 0
    TEST_CALL opring_push_fixed
    /* Batch 2: CP(3) + DEL_BYTE(4) at [6..18) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 3
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 4
    li      a4, 0
    TEST_CALL opring_push_fixed

    /* S1: 21 B at [21..42) -> gap_now = 3 */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 9
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_DEL_RANGE
    li      a3, 10
    li      a4, 5
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_INS_BYTE
    li      a3, 11
    li      a4, 'W'
    TEST_CALL opring_push_fixed

    /* Evict S0 Batch 1 (12B straddling 42..6) -> s0=[6..18), gap_far=[42..6) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 12, str_or_ws0_ev12

    /* Push 15B INS_RANGE onto S1 -> slides S0 from [6..18) to [42..6) across 48->0! */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, 555
    li      a3, 5
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_ws0_ir
    mv      a0, s0
    la      a2, str_or_abcde
    li      a3, 5
    TEST_CALL opring_write_bytes

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_BYTE, str_or_ws0_db
    TEST_ASSERT_EQ_IMM a1, 4, str_or_ws0_db_p
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_ws0_cp
    TEST_ASSERT_EQ_IMM a1, 3, str_or_ws0_cp_p

    /* 7B: Slide Side 1 clockwise across 48->0 boundary */
    mv      a0, s0
    TEST_CALL opring_clear

    /* Advance s0_far to 6: push CP(0)[6B], push CP(100)[6B], evict 6B -> s0_far=6, s0_len=6 */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 0
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 100
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 6, str_or_ws1_adv6

    /* Finish S0 = 21 B at [6..27) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_RANGE
    li      a3, 101
    li      a4, 7
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_INS_BYTE
    li      a3, 102
    li      a4, 'R'
    TEST_CALL opring_push_fixed

    /* S1 Batch 1 = 12 B at [42..6) (straddles 48->0!), Batch 2 = 12 B at [30..42) */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 200
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 201
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_CHECKPOINT
    li      a3, 300
    li      a4, 0
    TEST_CALL opring_push_fixed
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    li      a2, OPRING_OP_DEL_BYTE
    li      a3, 301
    li      a4, 0
    TEST_CALL opring_push_fixed

    /* Evict S1 Batch 1 (12B straddling 42..6) -> s1=[30..42), gap_far=[42..6) */
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 12, str_or_ws1_ev12

    /* Push 15B INS_RANGE onto S0 -> slides S1 from [30..42) to [42..6) across 48->0! */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 666
    li      a3, 5
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_or_ws1_ir
    mv      a0, s0
    la      a2, str_or_hello
    li      a3, 5
    TEST_CALL opring_write_bytes

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_DEL_BYTE, str_or_ws1_db
    TEST_ASSERT_EQ_IMM a1, 301, str_or_ws1_db_p
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_pop_near
    TEST_ASSERT_EQ_IMM a0, OPRING_OP_CHECKPOINT, str_or_ws1_cp
    TEST_ASSERT_EQ_IMM a1, 300, str_or_ws1_cp_p

    /* ------------------------------------------------------------------------
     * 8. Input validation & error paths
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    TEST_CALL opring_clear

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_NONE
    li      a3, 0
    li      a4, 0
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_or_err_op0

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_INS_RANGE
    li      a3, 0
    li      a4, 0
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_or_err_op5

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_DEL_RANGE
    li      a3, 0
    li      a4, 0x10000
    TEST_CALL opring_push_fixed
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_or_err_dr_ovf

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 0
    li      a3, 0x10000
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_or_err_ir_ovf

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, 0
    li      a3, 40                          /* 40 + 10 = 50 > 48 */
    TEST_CALL opring_push_ins_range_reserve
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_or_err_ir_nospc

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 0, str_or_err_ev0

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    TEST_CALL opring_evict_far_batch
    TEST_ASSERT_EQ_IMM a0, 0, str_or_err_ev1

    /* ------------------------------------------------------------------------
     * 9. Verify all buffer canaries intact
     * ------------------------------------------------------------------------ */
    la      a0, or_slab
    li      a1, OR_TEST_CAP
    la      a2, str_or_canary_slab
    call    test_canary_check

    la      a0, or_tmp
    li      a1, 32
    la      a2, str_or_canary_tmp
    call    test_canary_check

    la      a0, or_big_slab
    li      a1, OR_BIG_CAP
    la      a2, str_or_canary_big
    call    test_canary_check

    la      a0, str_or_pass
    call    test_pass

    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   test_opring_unit, . - test_opring_unit


/* ============================================================================
 * Test Strings & Fixtures
 * ============================================================================ */
.section .rodata
str_or_pass:            .asciz "Tier 1 (textbuf/opring): 5-op bookends, wrap, evict, arc-slide"
str_or_hello:           .asciz "Hello"
str_or_abcde:           .asciz "ABCDE"

str_or_init_null_r:     .asciz "opring: init(NULL r)"
str_or_init_null_mem:   .asciz "opring: init(NULL mem)"
str_or_init_cap0:       .asciz "opring: init(cap=0)"
str_or_cap0_peek:       .asciz "opring: cap=0 peek"
str_or_cap0_push:       .asciz "opring: cap=0 push"
str_or_init_48:         .asciz "opring: init(48)"
str_or_s0_cp:           .asciz "opring: s0 push CP"
str_or_s0_ucp_ok:       .asciz "opring: s0 update_near_cp ok"
str_or_s0_db:           .asciz "opring: s0 push DEL_BYTE"
str_or_s0_ucp_fail:     .asciz "opring: s0 update_near_cp fail"
str_or_s0_ib:           .asciz "opring: s0 push INS_BYTE"
str_or_s0_dr:           .asciz "opring: s0 push DEL_RANGE"
str_or_s0_ir_res:       .asciz "opring: s0 reserve INS_RANGE"
str_or_s0_len42:        .asciz "opring: s0 len==42"
str_or_s0_free6:        .asciz "opring: s0 free==6"
str_or_s0_pk_ir:        .asciz "opring: s0 peek INS_RANGE"
str_or_s0_pk_ir_pos:    .asciz "opring: s0 peek INS_RANGE pos"
str_or_s0_pk_ir_len:    .asciz "opring: s0 peek INS_RANGE len"
str_or_s0_ir_str:       .asciz "opring: s0 INS_RANGE payload"
str_or_s0_pop_ir:       .asciz "opring: s0 pop INS_RANGE"
str_or_s0_pop_dr:       .asciz "opring: s0 pop DEL_RANGE"
str_or_s0_pop_dr_pos:   .asciz "opring: s0 pop DEL_RANGE pos"
str_or_s0_pop_dr_len:   .asciz "opring: s0 pop DEL_RANGE len"
str_or_s0_pop_ib:       .asciz "opring: s0 pop INS_BYTE"
str_or_s0_pop_ib_pos:   .asciz "opring: s0 pop INS_BYTE pos"
str_or_s0_pop_ib_val:   .asciz "opring: s0 pop INS_BYTE val"
str_or_s0_pop_db:       .asciz "opring: s0 pop DEL_BYTE"
str_or_s0_pop_db_pos:   .asciz "opring: s0 pop DEL_BYTE pos"
str_or_s0_pop_cp:       .asciz "opring: s0 pop CP"
str_or_s0_pop_cp_pos:   .asciz "opring: s0 pop CP pos"
str_or_s0_pop_empty:    .asciz "opring: s0 pop empty"
str_or_s1_cp:           .asciz "opring: s1 push CP"
str_or_s1_ucp_ok:       .asciz "opring: s1 update_near_cp ok"
str_or_s1_db:           .asciz "opring: s1 push DEL_BYTE"
str_or_s1_ib:           .asciz "opring: s1 push INS_BYTE"
str_or_s1_dr:           .asciz "opring: s1 push DEL_RANGE"
str_or_s1_ir_res:       .asciz "opring: s1 reserve INS_RANGE"
str_or_s1_pk_ir:        .asciz "opring: s1 peek INS_RANGE"
str_or_s1_pk_ir_pos:    .asciz "opring: s1 peek INS_RANGE pos"
str_or_s1_pk_ir_len:    .asciz "opring: s1 peek INS_RANGE len"
str_or_s1_ir_str:       .asciz "opring: s1 INS_RANGE payload"
str_or_s1_pop_ir:       .asciz "opring: s1 pop INS_RANGE"
str_or_s1_pop_dr:       .asciz "opring: s1 pop DEL_RANGE"
str_or_s1_pop_dr_pos:   .asciz "opring: s1 pop DEL_RANGE pos"
str_or_s1_pop_dr_len:   .asciz "opring: s1 pop DEL_RANGE len"
str_or_s1_pop_ib:       .asciz "opring: s1 pop INS_BYTE"
str_or_s1_pop_ib_pos:   .asciz "opring: s1 pop INS_BYTE pos"
str_or_s1_pop_ib_val:   .asciz "opring: s1 pop INS_BYTE val"
str_or_s1_pop_db:       .asciz "opring: s1 pop DEL_BYTE"
str_or_s1_pop_db_pos:   .asciz "opring: s1 pop DEL_BYTE pos"
str_or_s1_pop_cp:       .asciz "opring: s1 pop CP"
str_or_s1_pop_cp_pos:   .asciz "opring: s1 pop CP pos"
str_or_ev_nospc:        .asciz "opring: evict pre -ENOSPC"
str_or_ev_s0_12:        .asciz "opring: evict s0 batch 12B"
str_or_ev_wrap_ok:      .asciz "opring: push wrap after evict"
str_or_ev_pop1:         .asciz "opring: evict pop1 op"
str_or_ev_pop1_p:       .asciz "opring: evict pop1 pos"
str_or_ev_pop1_l:       .asciz "opring: evict pop1 len"
str_or_ev_pop2:         .asciz "opring: evict pop2 op"
str_or_ev_pop2_v:       .asciz "opring: evict pop2 val"
str_or_ev_pop3:         .asciz "opring: evict pop3 op"
str_or_ev_pop3_p:       .asciz "opring: evict pop3 pos"
str_or_sl0_ev:          .asciz "opring: slide0 evict 12B"
str_or_sl0_ir:          .asciz "opring: slide0 reserve INS_RANGE"
str_or_sl0_free0:       .asciz "opring: slide0 free==0"
str_or_sl0_s0_db:       .asciz "opring: slide0 s0 DEL_BYTE"
str_or_sl0_s0_db_p:     .asciz "opring: slide0 s0 DEL_BYTE pos"
str_or_sl0_s0_cp:       .asciz "opring: slide0 s0 CP"
str_or_sl0_s0_cp_p:     .asciz "opring: slide0 s0 CP pos"
str_or_sl0_s1_ir:       .asciz "opring: slide0 s1 INS_RANGE"
str_or_sl0_s1_ir_p:     .asciz "opring: slide0 s1 INS_RANGE pos"
str_or_sl0_s1_str:      .asciz "opring: slide0 s1 INS_RANGE str"
str_or_sl0_s1_ib:       .asciz "opring: slide0 s1 INS_BYTE"
str_or_sl0_s1_ib_v:     .asciz "opring: slide0 s1 INS_BYTE val"
str_or_sl0_s1_dr:       .asciz "opring: slide0 s1 DEL_RANGE"
str_or_sl0_s1_dr_l:     .asciz "opring: slide0 s1 DEL_RANGE len"
str_or_sl0_s1_cp:       .asciz "opring: slide0 s1 CP"
str_or_sl0_s1_cp_p:     .asciz "opring: slide0 s1 CP pos"
str_or_sl1_ev:          .asciz "opring: slide1 evict 12B"
str_or_sl1_ir:          .asciz "opring: slide1 reserve INS_RANGE"
str_or_sl1_free0:       .asciz "opring: slide1 free==0"
str_or_sl1_s1_db:       .asciz "opring: slide1 s1 DEL_BYTE"
str_or_sl1_s1_db_p:     .asciz "opring: slide1 s1 DEL_BYTE pos"
str_or_sl1_s1_cp:       .asciz "opring: slide1 s1 CP"
str_or_sl1_s1_cp_p:     .asciz "opring: slide1 s1 CP pos"
str_or_sl1_s0_ir:       .asciz "opring: slide1 s0 INS_RANGE"
str_or_sl1_s0_ir_p:     .asciz "opring: slide1 s0 INS_RANGE pos"
str_or_sl1_s0_str:      .asciz "opring: slide1 s0 INS_RANGE str"
str_or_sl1_s0_ib:       .asciz "opring: slide1 s0 INS_BYTE"
str_or_sl1_s0_ib_v:     .asciz "opring: slide1 s0 INS_BYTE val"
str_or_sl1_s0_dr:       .asciz "opring: slide1 s0 DEL_RANGE"
str_or_sl1_s0_dr_l:     .asciz "opring: slide1 s0 DEL_RANGE len"
str_or_sl1_s0_cp:       .asciz "opring: slide1 s0 CP"
str_or_sl1_s0_cp_p:     .asciz "opring: slide1 s0 CP pos"
str_or_canary_slab:     .asciz "opring: slab canary"
str_or_canary_tmp:      .asciz "opring: tmp canary"
str_or_canary_big:      .asciz "opring: big_slab canary"
str_or_big_s0_cp1:      .asciz "opring: big s0 cp1"
str_or_big_s0_ir260:    .asciz "opring: big s0 ir260"
str_or_big_s0_cp2:      .asciz "opring: big s0 cp2"
str_or_big_s0_ir0:      .asciz "opring: big s0 ir0"
str_or_big_s0_pop0_op:  .asciz "opring: big s0 pop0 op"
str_or_big_s0_pop0_pos: .asciz "opring: big s0 pop0 pos"
str_or_big_s0_pop0_len: .asciz "opring: big s0 pop0 len"
str_or_big_s0_ev276:    .asciz "opring: big s0 evict 276B"
str_or_big_s0_ev12:     .asciz "opring: big s0 evict 12B"
str_or_big_s0_empty:    .asciz "opring: big s0 empty"
str_or_big_s1_ir260:    .asciz "opring: big s1 ir260"
str_or_big_s1_ev276:    .asciz "opring: big s1 evict 276B"
str_or_big_s1_db:       .asciz "opring: big s1 db"
str_or_big_s1_db_p:     .asciz "opring: big s1 db pos"
str_or_big_s1_cp:       .asciz "opring: big s1 cp"
str_or_big_s1_cp_p:     .asciz "opring: big s1 cp pos"
str_or_ws0_adv42:       .asciz "opring: ws0 adv42"
str_or_ws0_ev12:        .asciz "opring: ws0 ev12"
str_or_ws0_ir:          .asciz "opring: ws0 slide ir"
str_or_ws0_db:          .asciz "opring: ws0 pop db"
str_or_ws0_db_p:        .asciz "opring: ws0 pop db pos"
str_or_ws0_cp:          .asciz "opring: ws0 pop cp"
str_or_ws0_cp_p:        .asciz "opring: ws0 pop cp pos"
str_or_ws1_adv6:        .asciz "opring: ws1 adv6"
str_or_ws1_ev12:        .asciz "opring: ws1 ev12"
str_or_ws1_ir:          .asciz "opring: ws1 slide ir"
str_or_ws1_db:          .asciz "opring: ws1 pop db"
str_or_ws1_db_p:        .asciz "opring: ws1 pop db pos"
str_or_ws1_cp:          .asciz "opring: ws1 pop cp"
str_or_ws1_cp_p:        .asciz "opring: ws1 pop cp pos"
str_or_err_op0:         .asciz "opring: err op=0"
str_or_err_op5:         .asciz "opring: err op=5 fixed"
str_or_err_dr_ovf:      .asciz "opring: err DEL_RANGE u16 ovf"
str_or_err_ir_ovf:      .asciz "opring: err INS_RANGE u16 ovf"
str_or_err_ir_nospc:    .asciz "opring: err INS_RANGE > cap"
str_or_err_ev0:         .asciz "opring: err evict empty s0"
str_or_err_ev1:         .asciz "opring: err evict empty s1"

/* ============================================================================
 * BSS Buffers
 * ============================================================================ */
.section .bss
    .balign 4
or_ctx:
    .space  OPRING_SIZE
TEST_GUARDED_BUF or_slab,     OR_TEST_CAP
TEST_GUARDED_BUF or_tmp,      32
TEST_GUARDED_BUF or_big_slab, OR_BIG_CAP
