/*
 * ============================================================================
 * Oasis32 Test Harness — Buffer Guard / Canary Helpers
 * ============================================================================
 * Plants and verifies 16-byte `0xDD` canary zones immediately before (`buf-16`)
 * and immediately after (`buf+size`) buffers declared via `TEST_GUARDED_BUF`.
 *
 * Because `size` is a runtime parameter, callers can pass either the full
 * allocated size or a smaller `dst_size <= alloc_size` to catch off-by-one
 * writes on exact-fit / truncation boundary tests.
 *
 * Table format for `test_canary_init_table` / `test_canary_check_table`:
 *   3-word entries: `.word buf_ptr, size, label_ptr`, terminated by `.word 0`.
 * ============================================================================
 */

#include "test_harness.h"

/* ----------------------------------------------------------------------------
 * test_canary_init(a0 = buf, a1 = size)
 *   Fills [buf - 16, buf) and [buf + size, buf + size + 16) with 0xDD.
 *   Leaf function.
 * ---------------------------------------------------------------------------- */
.section .text.test_canary_init, "ax", @progbits
.global test_canary_init
.type   test_canary_init, @function
test_canary_init:
    li      t2, TEST_CANARY_BYTE

    /* Pre-canary: [buf - 16, buf) */
    addi    t0, a0, -TEST_CANARY_SIZE
    li      t1, TEST_CANARY_SIZE
.Ltci_pre:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, -1
    bnez    t1, .Ltci_pre

    /* Post-canary: [buf + size, buf + size + 16) */
    add     t0, a0, a1
    li      t1, TEST_CANARY_SIZE
.Ltci_post:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, -1
    bnez    t1, .Ltci_post

    ret
.size test_canary_init, . - test_canary_init


/* ----------------------------------------------------------------------------
 * test_canary_check(a0 = buf, a1 = size, a2 = label)
 *   Verifies [buf - 16, buf) and [buf + size, buf + size + 16) all equal 0xDD.
 *   On mismatch, calls test_fail(label, got, exp) where:
 *     - pre-canary:  got = (idx << 16) | actual,            exp = (idx << 16) | 0xDD
 *     - post-canary: got = ((0x8000 | idx) << 16) | actual, exp = ((0x8000 | idx) << 16) | 0xDD
 *   Leaf function on pass.
 * ---------------------------------------------------------------------------- */
.section .text.test_canary_check, "ax", @progbits
.global test_canary_check
.type   test_canary_check, @function
test_canary_check:
    li      t3, TEST_CANARY_BYTE

    /* Pre-canary: [buf - 16, buf) */
    addi    t0, a0, -TEST_CANARY_SIZE
    li      t1, 0                               /* byte index 0..15 */
    li      t4, TEST_CANARY_SIZE
.Ltcc_pre:
    lbu     t2, 0(t0)
    bne     t2, t3, .Ltcc_fail_pre
    addi    t0, t0, 1
    addi    t1, t1, 1
    bltu    t1, t4, .Ltcc_pre

    /* Post-canary: [buf + size, buf + size + 16) */
    add     t0, a0, a1
    li      t1, 0
.Ltcc_post:
    lbu     t2, 0(t0)
    bne     t2, t3, .Ltcc_fail_post
    addi    t0, t0, 1
    addi    t1, t1, 1
    bltu    t1, t4, .Ltcc_post

    ret

.Ltcc_fail_pre:
    slli    t5, t1, 16
    mv      a0, a2
    or      a1, t5, t2
    or      a2, t5, t3
    j       test_fail

.Ltcc_fail_post:
    li      t5, 0x8000
    or      t5, t5, t1
    slli    t5, t5, 16
    mv      a0, a2
    or      a1, t5, t2
    or      a2, t5, t3
    j       test_fail
.size test_canary_check, . - test_canary_check


/* ----------------------------------------------------------------------------
 * test_canary_init_table(a0 = tbl)
 *   Initializes canaries for every (buf, size, label) entry until buf == 0.
 * ---------------------------------------------------------------------------- */
.section .text.test_canary_init_table, "ax", @progbits
.global test_canary_init_table
.type   test_canary_init_table, @function
test_canary_init_table:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

.Ltcit_loop:
    lw      a0, 0(s0)
    beqz    a0, .Ltcit_done
    lw      a1, 4(s0)
    call    test_canary_init
    addi    s0, s0, 12
    j       .Ltcit_loop

.Ltcit_done:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_canary_init_table, . - test_canary_init_table


/* ----------------------------------------------------------------------------
 * test_canary_check_table(a0 = tbl)
 *   Verifies canaries for every (buf, size, label) entry until buf == 0.
 * ---------------------------------------------------------------------------- */
.section .text.test_canary_check_table, "ax", @progbits
.global test_canary_check_table
.type   test_canary_check_table, @function
test_canary_check_table:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

.Ltcct_loop:
    lw      a0, 0(s0)
    beqz    a0, .Ltcct_done
    lw      a1, 4(s0)
    lw      a2, 8(s0)
    call    test_canary_check
    addi    s0, s0, 12
    j       .Ltcct_loop

.Ltcct_done:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_canary_check_table, . - test_canary_check_table
