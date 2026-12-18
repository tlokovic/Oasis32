/*
 * ============================================================================
 * Oasis32 PRNG Library — Tier 1 RAM Unit Tests (`rand_test.S`)
 * ============================================================================
 * Pure RAM-only unit tests (zero SD I/O) linked into `disks/test_suite`.
 * Verifies exact SplitMix32 & xoshiro128++ reference vectors, stream
 * determinism/independence, rand_range bounds/edge cases, buffer canaries,
 * and ILP32 register preservation via `TEST_CALL`.
 * ============================================================================
 */

#include "rand.h"
#include "test_harness.h"

.section .text

/* ============================================================================
 * Public Test Entry: test_rand_unit()
 * ============================================================================ */
.global test_rand_unit
.type   test_rand_unit, @function
test_rand_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    /* Initialize buffer canaries */
    la      s0, rng_test_st1
    mv      a0, s0
    li      a1, RAND_STATE_SIZE
    call    test_canary_init

    la      s1, rng_test_st2
    mv      a0, s1
    li      a1, RAND_STATE_SIZE
    call    test_canary_init

    /* ------------------------------------------------------------------------
     * 1. Exact SplitMix32 + xoshiro128++ vectors for seed = 0x00000000
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, 0
    TEST_CALL rand_seed

    lw      t0, RAND_STATE_OFF_S0(s0)
    TEST_ASSERT_EQ_IMM t0, 0x92CA2F0E, lbl_s0_init0
    lw      t0, RAND_STATE_OFF_S1(s0)
    TEST_ASSERT_EQ_IMM t0, 0x3CD6E3F3, lbl_s0_init1
    lw      t0, RAND_STATE_OFF_S2(s0)
    TEST_ASSERT_EQ_IMM t0, 0x1B147DCC, lbl_s0_init2
    lw      t0, RAND_STATE_OFF_S3(s0)
    TEST_ASSERT_EQ_IMM t0, 0x4C081DBF, lbl_s0_init3

    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0xFBF095FD, lbl_s0_out0
    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0xE5AF35AF, lbl_s0_out1
    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0x62CD0A30, lbl_s0_out2
    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0x7F4FAD17, lbl_s0_out3

    /* ------------------------------------------------------------------------
     * 2. Exact vectors for seed = 0x00000001 (adjacent seed independence)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, 1
    TEST_CALL rand_seed

    lw      t0, RAND_STATE_OFF_S0(s0)
    TEST_ASSERT_EQ_IMM t0, 0x96A0F96B, lbl_s1_init0
    lw      t0, RAND_STATE_OFF_S3(s0)
    TEST_ASSERT_EQ_IMM t0, 0x79ADC7E7, lbl_s1_init3

    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0xBE01A273, lbl_s1_out0
    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0xE86DF75F, lbl_s1_out1
    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0x10223812, lbl_s1_out2
    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0xAFD709CA, lbl_s1_out3

    /* ------------------------------------------------------------------------
     * 3. Exact vectors for seed = 0x12345678 + independent stream determinism
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, 0x12345678
    TEST_CALL rand_seed

    mv      a0, s1
    li      a1, 0x12345678
    TEST_CALL rand_seed

    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0x209AE70A, lbl_sx_out0
    mv      a0, s0
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0xB25C3411, lbl_sx_out1

    /* Second independent state produces identical sequence */
    mv      a0, s1
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0x209AE70A, lbl_det_out0
    mv      a0, s1
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0xB25C3411, lbl_det_out1
    mv      a0, s1
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0x0737DB6A, lbl_det_out2
    mv      a0, s1
    TEST_CALL rand_next_u32
    TEST_ASSERT_EQ_IMM a0, 0x57A51AD5, lbl_det_out3

    /* ------------------------------------------------------------------------
     * 4. rand_range degenerate bounds (hi <= lo returns lo, state untouched)
     * ------------------------------------------------------------------------ */
    lw      s2, RAND_STATE_OFF_S0(s0)            /* snapshot s[0] */
    mv      a0, s0; li a1, 5; li a2, 5
    TEST_CALL rand_range
    TEST_ASSERT_EQ_IMM a0, 5, lbl_rng_eq
    lw      t0, RAND_STATE_OFF_S0(s0)
    TEST_ASSERT_EQ t0, s2, lbl_rng_eq_st

    mv      a0, s0; li a1, 10; li a2, 3
    TEST_CALL rand_range
    TEST_ASSERT_EQ_IMM a0, 10, lbl_rng_rev
    lw      t0, RAND_STATE_OFF_S0(s0)
    TEST_ASSERT_EQ t0, s2, lbl_rng_rev_st

    /* Unit span [42, 43) always returns 42 */
    mv      a0, s0; li a1, 42; li a2, 43
    TEST_CALL rand_range
    TEST_ASSERT_EQ_IMM a0, 42, lbl_rng_unit

    /* ------------------------------------------------------------------------
     * 5. rand_range [0, 640) over 256 samples (bounds + spread)
     * ------------------------------------------------------------------------ */
    li      s2, 256
    li      s3, 0                               /* bit0=seen<320, bit1=seen>=320 */
.Lrt_pos_loop:
    mv      a0, s0; li a1, 0; li a2, 640
    TEST_CALL rand_range
    bltz    a0, .Lrt_pos_fail
    li      t0, 640
    bge     a0, t0, .Lrt_pos_fail
    li      t0, 320
    blt     a0, t0, .Lrt_pos_lo
    ori     s3, s3, 2
    j       .Lrt_pos_next
.Lrt_pos_lo:
    ori     s3, s3, 1
.Lrt_pos_next:
    addi    s2, s2, -1
    bnez    s2, .Lrt_pos_loop
    TEST_ASSERT_EQ_IMM s3, 3, lbl_rng_pos_spread
    j       .Lrt_neg_start

.Lrt_pos_fail:
    mv      a1, a0
    la      a0, lbl_rng_pos_oob
    li      a2, 640
    j       test_fail

    /* ------------------------------------------------------------------------
     * 6. rand_range [-100, 100) over 256 samples (signed bounds + spread)
     * ------------------------------------------------------------------------ */
.Lrt_neg_start:
    li      s2, 256
    li      s3, 0                               /* bit0=seen<0, bit1=seen>=0 */
.Lrt_neg_loop:
    mv      a0, s0; li a1, -100; li a2, 100
    TEST_CALL rand_range
    li      t0, -100
    blt     a0, t0, .Lrt_neg_fail
    li      t0, 100
    bge     a0, t0, .Lrt_neg_fail
    bltz    a0, .Lrt_neg_lo
    ori     s3, s3, 2
    j       .Lrt_neg_next
.Lrt_neg_lo:
    ori     s3, s3, 1
.Lrt_neg_next:
    addi    s2, s2, -1
    bnez    s2, .Lrt_neg_loop
    TEST_ASSERT_EQ_IMM s3, 3, lbl_rng_neg_spread
    j       .Lrt_maxspan

.Lrt_neg_fail:
    mv      a1, a0
    la      a0, lbl_rng_neg_oob
    li      a2, 100
    j       test_fail

    /* ------------------------------------------------------------------------
     * 7. rand_range extreme full signed span [INT32_MIN, INT32_MAX)
     * ------------------------------------------------------------------------ */
.Lrt_maxspan:
    li      s2, 16
.Lrt_max_loop:
    mv      a0, s0
    li      a1, 0x80000000
    li      a2, 0x7FFFFFFF
    TEST_CALL rand_range
    li      t0, 0x7FFFFFFF
    bne     a0, t0, .Lrt_max_ok
    mv      a1, a0
    la      a0, lbl_rng_max_oob
    mv      a2, t0
    j       test_fail
.Lrt_max_ok:
    addi    s2, s2, -1
    bnez    s2, .Lrt_max_loop

    /* ------------------------------------------------------------------------
     * 8. Verify buffer canaries
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, RAND_STATE_SIZE
    la      a2, lbl_canary_st1
    call    test_canary_check

    mv      a0, s1
    li      a1, RAND_STATE_SIZE
    la      a2, lbl_canary_st2
    call    test_canary_check

    la      a0, str_rng_pass
    call    test_pass

    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_rand_unit, . - test_rand_unit

/* ============================================================================
 * BSS & Read-Only Test Labels
 * ============================================================================ */
.section .bss
TEST_GUARDED_BUF rng_test_st1, RAND_STATE_SIZE
TEST_GUARDED_BUF rng_test_st2, RAND_STATE_SIZE

.section .rodata
str_rng_pass:       .asciz "Tier 1: oasis32_rand unit tests"
lbl_s0_init0:       .asciz "rand_seed(0).s0"
lbl_s0_init1:       .asciz "rand_seed(0).s1"
lbl_s0_init2:       .asciz "rand_seed(0).s2"
lbl_s0_init3:       .asciz "rand_seed(0).s3"
lbl_s0_out0:        .asciz "rng_next(0)[0]"
lbl_s0_out1:        .asciz "rng_next(0)[1]"
lbl_s0_out2:        .asciz "rng_next(0)[2]"
lbl_s0_out3:        .asciz "rng_next(0)[3]"
lbl_s1_init0:       .asciz "rand_seed(1).s0"
lbl_s1_init3:       .asciz "rand_seed(1).s3"
lbl_s1_out0:        .asciz "rng_next(1)[0]"
lbl_s1_out1:        .asciz "rng_next(1)[1]"
lbl_s1_out2:        .asciz "rng_next(1)[2]"
lbl_s1_out3:        .asciz "rng_next(1)[3]"
lbl_sx_out0:        .asciz "rng_next(x)[0]"
lbl_sx_out1:        .asciz "rng_next(x)[1]"
lbl_det_out0:       .asciz "rng_det[0]"
lbl_det_out1:       .asciz "rng_det[1]"
lbl_det_out2:       .asciz "rng_det[2]"
lbl_det_out3:       .asciz "rng_det[3]"
lbl_rng_eq:         .asciz "rand_range(5,5)"
lbl_rng_eq_st:      .asciz "rand_range(5,5)_st"
lbl_rng_rev:        .asciz "rand_range(10,3)"
lbl_rng_rev_st:     .asciz "rand_range(10,3)_st"
lbl_rng_unit:       .asciz "rand_range(42,43)"
lbl_rng_pos_oob:    .asciz "rand_range_pos_oob"
lbl_rng_pos_spread: .asciz "rand_range_pos_spread"
lbl_rng_neg_oob:    .asciz "rand_range_neg_oob"
lbl_rng_neg_spread: .asciz "rand_range_neg_spread"
lbl_rng_max_oob:    .asciz "rand_range_max_oob"
lbl_canary_st1:     .asciz "rng_canary_st1"
lbl_canary_st2:     .asciz "rng_canary_st2"
