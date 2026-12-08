/*
 * ============================================================================
 * Oasis32 Shared Test Harness (`oasis32_test_harness`)
 * ============================================================================
 * Shared fail-fast assertion macros for RISC-V assembly test suites.
 *
 * All macros preserve `a0`-`a4` on pass (clobbering only `t5`-`t6`).
 * On failure, they tail-jump to `test_fail(a0=label, a1=got, a2=expected)`.
 *
 * Harness runtime functions (in `src/test_harness.S` & `src/test_abi_call.S`):
 *   - test_puts(a0=cstr)
 *   - test_puthex32(a0=val)
 *   - test_pass(a0=label)
 *   - test_skip(a0=label)
 *   - test_fail(a0=label, a1=got, a2=exp)          [does not return]
 *   - test_set_led(a0=led_mask)
 *   - test_assert_streq(a0=actual, a1=exp, a2=label)
 *   - test_memzero(a0=dst, a1=len)
 *   - test_abi_call(t6=fn, a0..a7=args)            [via TEST_CALL fn]
 *   - test_abi_ecall(a7=svc, a0..a5=args)          [via TEST_ECALL]
 *
 * Link-time sink contract (implemented by `oasis32_test_sink_bios`, etc.):
 *   - test_sink_puts(a0=cstr)
 *   - test_sink_set_led(a0=led_mask)
 *   - test_sink_fail_exit()                        [does not return]
 * ============================================================================
 */

#ifndef OASIS32_TEST_HARNESS_H
#define OASIS32_TEST_HARNESS_H

#ifdef __ASSEMBLER__

.macro TEST_ASSERT_EQ got, exp, lbl
    beq     \got, \exp, 1f
    mv      t5, \got
    mv      t6, \exp
    la      a0, \lbl
    mv      a1, t5
    mv      a2, t6
    j       test_fail
1:
.endm

.macro TEST_ASSERT_EQ_IMM got, imm, lbl
    mv      t5, \got
    li      t6, \imm
    beq     t5, t6, 1f
    la      a0, \lbl
    mv      a1, t5
    mv      a2, t6
    j       test_fail
1:
.endm

.macro TEST_ASSERT_NEZ val, lbl
    bnez    \val, 1f
    la      a0, \lbl
    li      a1, 0
    li      a2, 1
    j       test_fail
1:
.endm

/* ABI-checking call trampoline: preserves a0-a7, asserts sp & s0-s11 unchanged */
.macro TEST_CALL fn
    la      t6, \fn
    call    test_abi_call
.endm

/* ABI-checking ecall trampoline: preserves a0-a7, asserts ra, sp & s0-s11 unchanged */
.macro TEST_ECALL
    call    test_abi_ecall
.endm

#endif /* __ASSEMBLER__ */

#endif /* OASIS32_TEST_HARNESS_H */
