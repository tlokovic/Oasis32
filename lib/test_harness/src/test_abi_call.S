/*
 * ============================================================================
 * Oasis32 Test Harness — ABI-Checking Call & Ecall Trampolines
 * ============================================================================
 * Provides `test_abi_call` (via `TEST_CALL fn`) and `test_abi_ecall` (via
 * `TEST_ECALL`) to enforce RV32I ILP32 callee-saved register invariants:
 *
 *   - Leaves `a0`-`a7` untouched on both entry and return.
 *   - Saves caller `ra`, `sp`, and `s0`-`s11` into a 4-frame static stack in
 *     `.bss` (off the program stack so `sp` corruption is caught cleanly, and
 *     reentrant up to 4 nested levels).
 *   - Preloads `s0`-`s11` with 12 distinct 32-bit sentinels (`0xA5500000` ..
 *     `0xA55B000B`) before invoking the target, asserting every one plus `sp`
 *     returns unchanged.
 *   - `test_abi_ecall` additionally preloads and asserts `ra` (`0xA55E000E`)
 *     returns unchanged per the Oasis32 BIOS/OS `ecall` contract.
 * ============================================================================
 */

#define ABI_FRAME_SIZE          56              /* 14 words: ra, sp, s0..s11 */
#define ABI_MAX_DEPTH           4
#define ABI_STACK_BYTES         (ABI_FRAME_SIZE * ABI_MAX_DEPTH)

#define ABI_SENTINEL_S0         0xA5500000
#define ABI_SENTINEL_S1         0xA5510001
#define ABI_SENTINEL_S2         0xA5520002
#define ABI_SENTINEL_S3         0xA5530003
#define ABI_SENTINEL_S4         0xA5540004
#define ABI_SENTINEL_S5         0xA5550005
#define ABI_SENTINEL_S6         0xA5560006
#define ABI_SENTINEL_S7         0xA5570007
#define ABI_SENTINEL_S8         0xA5580008
#define ABI_SENTINEL_S9         0xA5590009
#define ABI_SENTINEL_S10        0xA55A000A
#define ABI_SENTINEL_S11        0xA55B000B
#define ABI_SENTINEL_RA         0xA55E000E

.section .text.test_abi_call, "ax", @progbits

/* ----------------------------------------------------------------------------
 * test_abi_call(t6 = target_fn, a0..a7 = args)
 * ---------------------------------------------------------------------------- */
.global test_abi_call
.type   test_abi_call, @function
test_abi_call:
    li      t5, 0
    j       .Labi_enter
.size test_abi_call, . - test_abi_call

/* ----------------------------------------------------------------------------
 * test_abi_ecall(a7 = svc_id, a0..a5 = args)
 * ---------------------------------------------------------------------------- */
.global test_abi_ecall
.type   test_abi_ecall, @function
test_abi_ecall:
    li      t5, 1

.Labi_enter:
    /* Push a frame onto the static `.bss` save stack (without touching a0-a7) */
    la      t0, test_abi_depth
    lw      t1, 0(t0)
    li      t2, ABI_STACK_BYTES
    bgeu    t1, t2, .Labi_fail_overflow
    addi    t2, t1, ABI_FRAME_SIZE
    sw      t2, 0(t0)

    la      t0, test_abi_frames
    add     t0, t0, t1

    /* Save caller ra, sp, and s0-s11 */
    sw      ra,  0(t0)
    sw      sp,  4(t0)
    sw      s0,  8(t0)
    sw      s1, 12(t0)
    sw      s2, 16(t0)
    sw      s3, 20(t0)
    sw      s4, 24(t0)
    sw      s5, 28(t0)
    sw      s6, 32(t0)
    sw      s7, 36(t0)
    sw      s8, 40(t0)
    sw      s9, 44(t0)
    sw      s10, 48(t0)
    sw      s11, 52(t0)

    /* Preload s0-s11 with distinct sentinels */
    li      s0,  ABI_SENTINEL_S0
    li      s1,  ABI_SENTINEL_S1
    li      s2,  ABI_SENTINEL_S2
    li      s3,  ABI_SENTINEL_S3
    li      s4,  ABI_SENTINEL_S4
    li      s5,  ABI_SENTINEL_S5
    li      s6,  ABI_SENTINEL_S6
    li      s7,  ABI_SENTINEL_S7
    li      s8,  ABI_SENTINEL_S8
    li      s9,  ABI_SENTINEL_S9
    li      s10, ABI_SENTINEL_S10
    li      s11, ABI_SENTINEL_S11

    bnez    t5, .Labi_do_ecall

    /* Invoke function under test */
    jalr    ra, t6, 0
    j       .Labi_verify

.Labi_do_ecall:
    /* Preload ra with sentinel and execute ecall */
    li      ra, ABI_SENTINEL_RA
    ecall
    li      t1, ABI_SENTINEL_RA
    bne     ra, t1, .Labi_fail_ra

.Labi_verify:
    /* Pop frame pointer (without touching a0-a7) */
    la      t0, test_abi_depth
    lw      t1, 0(t0)
    addi    t1, t1, -ABI_FRAME_SIZE
    sw      t1, 0(t0)
    la      t0, test_abi_frames
    add     t0, t0, t1

    /* Verify sp first so failure reporting always has a valid stack */
    lw      t1, 4(t0)
    bne     sp, t1, .Labi_fail_sp

    /* Verify s0-s11 against their sentinels */
    li      t1, ABI_SENTINEL_S0
    bne     s0, t1, .Labi_fail_s0
    li      t1, ABI_SENTINEL_S1
    bne     s1, t1, .Labi_fail_s1
    li      t1, ABI_SENTINEL_S2
    bne     s2, t1, .Labi_fail_s2
    li      t1, ABI_SENTINEL_S3
    bne     s3, t1, .Labi_fail_s3
    li      t1, ABI_SENTINEL_S4
    bne     s4, t1, .Labi_fail_s4
    li      t1, ABI_SENTINEL_S5
    bne     s5, t1, .Labi_fail_s5
    li      t1, ABI_SENTINEL_S6
    bne     s6, t1, .Labi_fail_s6
    li      t1, ABI_SENTINEL_S7
    bne     s7, t1, .Labi_fail_s7
    li      t1, ABI_SENTINEL_S8
    bne     s8, t1, .Labi_fail_s8
    li      t1, ABI_SENTINEL_S9
    bne     s9, t1, .Labi_fail_s9
    li      t1, ABI_SENTINEL_S10
    bne     s10, t1, .Labi_fail_s10
    li      t1, ABI_SENTINEL_S11
    bne     s11, t1, .Labi_fail_s11

    /* All callee-saved registers intact: restore caller context and return */
    lw      ra,  0(t0)
    lw      s0,  8(t0)
    lw      s1, 12(t0)
    lw      s2, 16(t0)
    lw      s3, 20(t0)
    lw      s4, 24(t0)
    lw      s5, 28(t0)
    lw      s6, 32(t0)
    lw      s7, 36(t0)
    lw      s8, 40(t0)
    lw      s9, 44(t0)
    lw      s10, 48(t0)
    lw      s11, 52(t0)
    ret

/* --- Failure Handlers (restore valid sp before calling test_fail) --- */
.Labi_fail_overflow:
    la      a0, str_abi_overflow
    mv      a1, t1
    mv      a2, t2
    j       test_fail

.Labi_fail_ra:
    mv      a1, ra
    mv      a2, t1
    la      t0, test_abi_depth
    lw      t1, 0(t0)
    addi    t1, t1, -ABI_FRAME_SIZE
    sw      t1, 0(t0)
    la      t0, test_abi_frames
    add     t0, t0, t1
    lw      sp, 4(t0)
    la      a0, str_abi_fail_ra
    j       test_fail

.Labi_fail_sp:
    mv      a1, sp
    mv      a2, t1
    mv      sp, t1
    la      a0, str_abi_fail_sp
    j       test_fail

.Labi_fail_s0:
    la      a0, str_abi_fail_s0
    mv      a1, s0
    mv      a2, t1
    j       test_fail
.Labi_fail_s1:
    la      a0, str_abi_fail_s1
    mv      a1, s1
    mv      a2, t1
    j       test_fail
.Labi_fail_s2:
    la      a0, str_abi_fail_s2
    mv      a1, s2
    mv      a2, t1
    j       test_fail
.Labi_fail_s3:
    la      a0, str_abi_fail_s3
    mv      a1, s3
    mv      a2, t1
    j       test_fail
.Labi_fail_s4:
    la      a0, str_abi_fail_s4
    mv      a1, s4
    mv      a2, t1
    j       test_fail
.Labi_fail_s5:
    la      a0, str_abi_fail_s5
    mv      a1, s5
    mv      a2, t1
    j       test_fail
.Labi_fail_s6:
    la      a0, str_abi_fail_s6
    mv      a1, s6
    mv      a2, t1
    j       test_fail
.Labi_fail_s7:
    la      a0, str_abi_fail_s7
    mv      a1, s7
    mv      a2, t1
    j       test_fail
.Labi_fail_s8:
    la      a0, str_abi_fail_s8
    mv      a1, s8
    mv      a2, t1
    j       test_fail
.Labi_fail_s9:
    la      a0, str_abi_fail_s9
    mv      a1, s9
    mv      a2, t1
    j       test_fail
.Labi_fail_s10:
    la      a0, str_abi_fail_s10
    mv      a1, s10
    mv      a2, t1
    j       test_fail
.Labi_fail_s11:
    la      a0, str_abi_fail_s11
    mv      a1, s11
    mv      a2, t1
    j       test_fail
.size test_abi_ecall, . - test_abi_ecall


/* ============================================================================
 * Read-Only Failure Labels
 * ============================================================================ */
.section .rodata
str_abi_overflow:   .asciz "ABI: trampoline overflow"
str_abi_fail_ra:    .asciz "ABI: ecall clobbered ra"
str_abi_fail_sp:    .asciz "ABI: sp clobbered"
str_abi_fail_s0:    .asciz "ABI: s0 clobbered"
str_abi_fail_s1:    .asciz "ABI: s1 clobbered"
str_abi_fail_s2:    .asciz "ABI: s2 clobbered"
str_abi_fail_s3:    .asciz "ABI: s3 clobbered"
str_abi_fail_s4:    .asciz "ABI: s4 clobbered"
str_abi_fail_s5:    .asciz "ABI: s5 clobbered"
str_abi_fail_s6:    .asciz "ABI: s6 clobbered"
str_abi_fail_s7:    .asciz "ABI: s7 clobbered"
str_abi_fail_s8:    .asciz "ABI: s8 clobbered"
str_abi_fail_s9:    .asciz "ABI: s9 clobbered"
str_abi_fail_s10:   .asciz "ABI: s10 clobbered"
str_abi_fail_s11:   .asciz "ABI: s11 clobbered"


/* ============================================================================
 * Static `.bss` Save Stack (4 frames * 56 B = 224 B)
 * ============================================================================ */
.section .bss
.balign 4
test_abi_depth:
    .space  4
.balign 4
test_abi_frames:
    .space  ABI_STACK_BYTES
