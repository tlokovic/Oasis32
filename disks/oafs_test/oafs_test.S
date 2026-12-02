/*
 * ============================================================================
 * OasisFS (`OAFS`) Hardware Integration Test Suite (`oafs_test.oa32`)
 * ============================================================================
 * Standalone bootable black-box test disk for `oasis32_oafs` (`lib/oafs/`).
 *
 * Safety Gate:
 *   - Embeds a 16-byte signature (`oafs_test_sig`) inside LBA 0 immediately
 *     after the 32-byte "OA32" boot header.
 *   - On boot, reads LBA 0 and refuses to run unless LBA 0 starts with "OA32"
 *     and matches `oafs_test_sig` byte-for-byte.
 *
 * Output & LEDs:
 *   - Prints all status/assertion lines to both the 80x60 text console
 *     (`BIOS_TEXT_PUTS`) and the serial console (`BIOS_SERIAL_WRITE`).
 *   - LEDs: Blue = running, Green = all passed, Red = safety/test failure.
 *   - Enables `OAFS_LOG_ERROR` by default so unexpected internal errors dump
 *     diagnostics to serial automatically.
 *
 * Reference: disks/oafs_test/README.md, docs/OasisFS.md
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/boot_header.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs.h"

#define OAFS_TEST_SIG_LEN       16

/* ============================================================================
 * Entry Point & Embedded LBA-0 Self-Boot Signature
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    j       oafs_test_main
    .balign 4
oafs_test_sig:
    .ascii  "OAFS_TEST_V1_SIG"                  /* 16 bytes at LBA 0 + 36 */


/* ============================================================================
 * Main Entry & Test Runner
 * ============================================================================ */
.section .text

oafs_test_main:
    /* 1. Zero `.bss` (`[__bss_start, __bss_end)`) */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    /* 2. Clear 640x480 bitmap framebuffer and 80x60 text overlay */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
.Lfb_clear:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lfb_clear

    li      a7, BIOS_TEXT_CLEAR
    ecall

    /* 3. Set Blue LED (running) and print banner */
    li      a0, LED_BIT_BLUE
    call    test_set_led

    la      a0, str_banner
    call    test_puts

    /* 4. Initialize SD card */
    li      a7, BIOS_SD_INIT
    ecall
    bgez    a0, .Lsd_ready
    la      a1, str_err_sd_init
    mv      a2, a0
    mv      a0, a1
    mv      a1, a2
    li      a2, ERR_OK
    j       test_fail

.Lsd_ready:
    /* 5. Self-boot safety gate: verify LBA 0 holds THIS bootable image */
    call    verify_self_boot_image

    /* 6. Enable error-level serial logging from `oasis32_oafs` */
    li      a0, OAFS_LOG_ERROR
    call    oafs_set_log_level
    beqz    a0, .Lrun_phases
    mv      a1, a0
    la      a0, str_err_log_level
    li      a2, ERR_OK
    j       test_fail

.Lrun_phases:
    call    test_phase1_volume
    call    test_phase2_file_io
    call    test_phase3_directory
    call    test_phase4_subdirs
    call    test_phase5_no_space
    call    test_phase6_invalid_args

    /* All phases passed! */
    la      a0, str_all_passed
    call    test_puts

    li      a0, LED_BIT_GREEN
    call    test_set_led

.Lhalt_ok:
    j       .Lhalt_ok


/* ============================================================================
 * Self-Boot Safety Verification (`LBA 0`)
 * ============================================================================
 * Reads LBA 0 into `scratch_sector` and verifies:
 *   1. Bytes [0..3] == BOOT_HEADER_MAGIC ("OA32")
 *   2. Bytes [BOOT_HEADER_SIZE + (oafs_test_sig - _start) .. +15] match
 *      `oafs_test_sig` in RAM byte-for-byte.
 * Halts with Red LED if verification fails.
 * ---------------------------------------------------------------------------- */
verify_self_boot_image:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      a0, 0                               /* LBA 0 */
    la      a1, scratch_sector
    li      a7, BIOS_SD_READ
    ecall
    bgez    a0, .Lvsb_check_magic

    mv      a1, a0
    la      a0, str_err_lba0_read
    li      a2, ERR_OK
    j       test_fail

.Lvsb_check_magic:
    la      t0, scratch_sector
    lw      t1, 0(t0)
    li      t2, BOOT_HEADER_MAGIC
    beq     t1, t2, .Lvsb_check_sig

    la      a0, str_err_not_self_boot
    mv      a1, t1
    mv      a2, t2
    j       test_fail

.Lvsb_check_sig:
    /* Compute exact byte offset of `oafs_test_sig` inside LBA 0 */
    la      t1, oafs_test_sig
    la      t2, _start
    sub     t3, t1, t2                          /* offset within payload */
    addi    t3, t3, BOOT_HEADER_SIZE            /* offset within LBA 0 */

    la      t0, scratch_sector
    add     t0, t0, t3                          /* t0 = &LBA0[sig_offset] */
    li      t4, OAFS_TEST_SIG_LEN               /* 16 bytes */

.Lvsb_cmp_loop:
    lbu     t5, 0(t0)
    lbu     t6, 0(t1)
    bne     t5, t6, .Lvsb_sig_mismatch
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t4, t4, -1
    bnez    t4, .Lvsb_cmp_loop

    la      a0, str_self_boot_ok
    call    test_pass

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lvsb_sig_mismatch:
    la      a0, str_err_not_self_boot
    mv      a1, t5
    mv      a2, t6
    j       test_fail


/* ============================================================================
 * Test Phase Stubs (see disks/oafs_test/README.md §3)
 * ============================================================================ */

test_phase1_volume:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    la      a0, str_todo_p1
    call    test_puts
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

test_phase2_file_io:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    la      a0, str_todo_p2
    call    test_puts
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

test_phase3_directory:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    la      a0, str_todo_p3
    call    test_puts
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

test_phase4_subdirs:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    la      a0, str_todo_p4
    call    test_puts
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

test_phase5_no_space:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    la      a0, str_todo_p5
    call    test_puts
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

test_phase6_invalid_args:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    la      a0, str_todo_p6
    call    test_puts
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ============================================================================
 * Test Harness Helpers (Dual Text + Serial Console, Hex Print, LEDs)
 * ============================================================================ */

/* ----------------------------------------------------------------------------
 * test_puts
 *   Prints NUL-terminated string `a0` to both the 80x60 text console and the
 *   serial console (expanding '\n' to "\r\n" on serial).
 * ---------------------------------------------------------------------------- */
test_puts:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    /* Text console */
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Serial console */
.Ltp_ser_loop:
    lbu     a0, 0(s0)
    beqz    a0, .Ltp_done
    li      t0, '\n'
    bne     a0, t0, .Ltp_ser_emit
    li      a0, '\r'
    li      a7, BIOS_SERIAL_WRITE
    ecall
    li      a0, '\n'
.Ltp_ser_emit:
    li      a7, BIOS_SERIAL_WRITE
    ecall
    addi    s0, s0, 1
    j       .Ltp_ser_loop

.Ltp_done:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ----------------------------------------------------------------------------
 * test_puthex32
 *   Prints `a0` as "0xXXXXXXXX" to both text and serial consoles.
 * ---------------------------------------------------------------------------- */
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
    call    test_puts

    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret


/* ----------------------------------------------------------------------------
 * test_pass
 *   Prints "[PASS] <label>\n" where `a0` = label string.
 * ---------------------------------------------------------------------------- */
test_pass:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    la      a0, str_pass_pfx
    call    test_puts
    mv      a0, s0
    call    test_puts
    la      a0, str_nl
    call    test_puts

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ----------------------------------------------------------------------------
 * test_fail (does not return)
 *   Prints "[FAIL] <label> got=0x... exp=0x...\n", lights Red LED, and halts.
 *   a0 = label string, a1 = actual value, a2 = expected value
 * ---------------------------------------------------------------------------- */
test_fail:
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    la      a0, str_fail_pfx
    call    test_puts
    mv      a0, s0
    call    test_puts
    la      a0, str_got
    call    test_puts
    mv      a0, s1
    call    test_puthex32
    la      a0, str_exp
    call    test_puts
    mv      a0, s2
    call    test_puthex32
    la      a0, str_nl
    call    test_puts

    li      a0, LED_BIT_RED
    call    test_set_led

.Lhalt_fail:
    j       .Lhalt_fail


/* ----------------------------------------------------------------------------
 * test_set_led
 *   Sets the three status LEDs from a 3-bit mask in `a0` (LED_BIT_RED/GREEN/BLUE).
 * ---------------------------------------------------------------------------- */
test_set_led:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    li      a0, LED_RED
    andi    a1, s0, LED_BIT_RED
    snez    a1, a1
    li      a7, BIOS_LED_WRITE
    ecall

    li      a0, LED_GREEN
    andi    a1, s0, LED_BIT_GREEN
    snez    a1, a1
    li      a7, BIOS_LED_WRITE
    ecall

    li      a0, LED_BLUE
    andi    a1, s0, LED_BIT_BLUE
    snez    a1, a1
    li      a7, BIOS_LED_WRITE
    ecall

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ============================================================================
 * Read-Only Strings
 * ============================================================================ */
.section .rodata

str_banner:
    .asciz  "=== OasisFS (OAFS) Integration Test Suite ===\n"
str_self_boot_ok:
    .asciz  "Self-boot LBA 0 signature verified"
str_all_passed:
    .asciz  "\n=== ALL TESTS PASSED ===\n"
str_pass_pfx:
    .asciz  "[PASS] "
str_fail_pfx:
    .asciz  "[FAIL] "
str_got:
    .asciz  " got="
str_exp:
    .asciz  " exp="
str_nl:
    .asciz  "\n"

str_err_sd_init:
    .asciz  "BIOS_SD_INIT failed"
str_err_lba0_read:
    .asciz  "LBA 0 read failed"
str_err_not_self_boot:
    .asciz  "SAFETY HALT: LBA 0 is not oafs_test boot image"
str_err_log_level:
    .asciz  "oafs_set_log_level failed"

str_todo_p1:
    .asciz  "[TODO] Phase 1: Volume lifecycle\n"
str_todo_p2:
    .asciz  "[TODO] Phase 2: File stream I/O, boundaries, seek & truncate\n"
str_todo_p3:
    .asciz  "[TODO] Phase 3: Directory straddling, tombstones, rename & set_type\n"
str_todo_p4:
    .asciz  "[TODO] Phase 4: Subdirectories & OAFS_ERR_NOT_EMPTY\n"
str_todo_p5:
    .asciz  "[TODO] Phase 5: Bounded tiny-volume OAFS_ERR_NO_SPACE & recovery\n"
str_todo_p6:
    .asciz  "[TODO] Phase 6: Negative argument validation sweep\n"


/* ============================================================================
 * Uninitialized Test Buffers (`.bss`, zeroed at startup)
 * ============================================================================ */
.section .bss

.balign 4
disk_a:
    .space  OAFS_DISK_SIZE
.balign 4
disk_b:
    .space  OAFS_DISK_SIZE

.balign 4
root_file:
    .space  OAFS_FILE_SIZE
.balign 4
file_a:
    .space  OAFS_FILE_SIZE
.balign 4
file_b:
    .space  OAFS_FILE_SIZE
.balign 4
sub_file:
    .space  OAFS_FILE_SIZE

.balign 4
scratch_sector:
    .space  SD_SECTOR_SIZE
.balign 4
io_buf:
    .space  2048
.balign 4
name_buf:
    .space  OAFS_NAME_BUF_SIZE
.balign 4
label_buf:
    .space  OAFS_LABEL_BUF_SIZE
