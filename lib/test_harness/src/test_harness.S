/*
 * ============================================================================
 * Oasis32 Shared Test Harness Runtime (`oasis32_test_harness`)
 * ============================================================================
 * Sink-agnostic reporting, formatting, assertion, and memory helpers.
 * Delegates I/O, status LEDs, and fail termination to the linked sink:
 *   - test_sink_puts(a0 = cstr)
 *   - test_sink_set_led(a0 = led_mask)
 *   - test_sink_fail_exit()
 * ============================================================================
 */

/* ----------------------------------------------------------------------------
 * test_puts(a0 = cstr)
 *   Prints NUL-terminated string `a0` via the linked output sink.
 * ---------------------------------------------------------------------------- */
.section .text.test_puts, "ax", @progbits
.global test_puts
.type   test_puts, @function
test_puts:
    j       test_sink_puts
.size test_puts, . - test_puts


/* ----------------------------------------------------------------------------
 * test_set_led(a0 = led_mask)
 *   Sets status LEDs (LED_BIT_RED / GREEN / BLUE) via the linked sink.
 * ---------------------------------------------------------------------------- */
.section .text.test_set_led, "ax", @progbits
.global test_set_led
.type   test_set_led, @function
test_set_led:
    j       test_sink_set_led
.size test_set_led, . - test_set_led


/* ----------------------------------------------------------------------------
 * test_puthex32(a0 = value)
 *   Prints `a0` as "0xXXXXXXXX" via the linked output sink.
 * ---------------------------------------------------------------------------- */
.section .text.test_puthex32, "ax", @progbits
.global test_puthex32
.type   test_puthex32, @function
test_puthex32:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    mv      s0, a0                              /* value */

    /* Format "0xXXXXXXXX\0" into stack buffer `sp + 0..10` */
    li      t0, '0'
    sb      t0, 0(sp)
    li      t0, 'x'
    sb      t0, 1(sp)

    addi    t1, sp, 2                           /* dst cursor */
    li      s1, 8                               /* 8 nibbles */
.Ltph_loop:
    srli    t2, s0, 28
    li      t3, 10
    bltu    t2, t3, .Ltph_digit
    addi    t2, t2, ('A' - 10)
    j       .Ltph_store
.Ltph_digit:
    addi    t2, t2, '0'
.Ltph_store:
    sb      t2, 0(t1)
    addi    t1, t1, 1
    slli    s0, s0, 4
    addi    s1, s1, -1
    bnez    s1, .Ltph_loop

    sb      zero, 0(t1)
    mv      a0, sp
    call    test_sink_puts

    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_puthex32, . - test_puthex32


/* ----------------------------------------------------------------------------
 * test_pass(a0 = label)
 *   Prints "[PASS] <label>\n".
 * ---------------------------------------------------------------------------- */
.section .text.test_pass, "ax", @progbits
.global test_pass
.type   test_pass, @function
test_pass:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    la      a0, str_th_pass_pfx
    call    test_sink_puts
    mv      a0, s0
    call    test_sink_puts
    la      a0, str_th_nl
    call    test_sink_puts

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_pass, . - test_pass


/* ----------------------------------------------------------------------------
 * test_skip(a0 = label)
 *   Prints "[SKIP] <label>\n".
 * ---------------------------------------------------------------------------- */
.section .text.test_skip, "ax", @progbits
.global test_skip
.type   test_skip, @function
test_skip:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    la      a0, str_th_skip_pfx
    call    test_sink_puts
    mv      a0, s0
    call    test_sink_puts
    la      a0, str_th_nl
    call    test_sink_puts

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_skip, . - test_skip


/* ----------------------------------------------------------------------------
 * test_fail(a0 = label, a1 = actual, a2 = expected)
 *   Prints "[FAIL] <label> got=0x... exp=0x...\n" and terminates via sink.
 *   Does not return.
 * ---------------------------------------------------------------------------- */
.section .text.test_fail, "ax", @progbits
.global test_fail
.type   test_fail, @function
test_fail:
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    la      a0, str_th_fail_pfx
    call    test_sink_puts
    mv      a0, s0
    call    test_sink_puts
    la      a0, str_th_got
    call    test_sink_puts
    mv      a0, s1
    call    test_puthex32
    la      a0, str_th_exp
    call    test_sink_puts
    mv      a0, s2
    call    test_puthex32
    la      a0, str_th_nl
    call    test_sink_puts

    j       test_sink_fail_exit
.size test_fail, . - test_fail


/* ----------------------------------------------------------------------------
 * test_memzero(a0 = dst, a1 = len)
 *   Zeroes `a1` bytes starting at `a0`. Leaf function.
 * ---------------------------------------------------------------------------- */
.section .text.test_memzero, "ax", @progbits
.global test_memzero
.type   test_memzero, @function
test_memzero:
    beqz    a1, .Ltmz_done
.Ltmz_loop:
    sb      zero, 0(a0)
    addi    a0, a0, 1
    addi    a1, a1, -1
    bnez    a1, .Ltmz_loop
.Ltmz_done:
    ret
.size test_memzero, . - test_memzero


/* ----------------------------------------------------------------------------
 * test_assert_streq(a0 = actual, a1 = expected, a2 = label)
 *   Asserts NUL-terminated strings `a0` and `a1` match.
 *   On mismatch, terminates via `test_fail(a2, actual_byte, expected_byte)`.
 * ---------------------------------------------------------------------------- */
.section .text.test_assert_streq, "ax", @progbits
.global test_assert_streq
.type   test_assert_streq, @function
test_assert_streq:
.Ltase_loop:
    lbu     t0, 0(a0)
    lbu     t1, 0(a1)
    bne     t0, t1, .Ltase_fail
    beqz    t0, .Ltase_ok
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       .Ltase_loop
.Ltase_ok:
    ret
.Ltase_fail:
    mv      a0, a2
    mv      a1, t0
    mv      a2, t1
    j       test_fail
.size test_assert_streq, . - test_assert_streq


/* ============================================================================
 * Read-Only Harness Strings
 * ============================================================================ */
.section .rodata
str_th_pass_pfx:    .asciz "[PASS] "
str_th_skip_pfx:    .asciz "[SKIP] "
str_th_fail_pfx:    .asciz "[FAIL] "
str_th_got:         .asciz " got="
str_th_exp:         .asciz " exp="
str_th_nl:          .asciz "\n"
