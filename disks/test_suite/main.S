/*
 * ============================================================================
 * Oasis32 Unified Test Suite (`disks/test_suite`, boot image)
 * ============================================================================
 * Two-tier bare-metal test runner linking co-located subsystem `*_test.S`
 * suites against `oasis32_test_harness` + `oasis32_test_sink_bios`:
 *
 *   Tier 1 (Pure RAM-only, always runs first):
 *     - `test_strings_unit` (`lib/strings/src/strings_test.S`)
 *     - `test_path_unit`    (`lib/path/src/path_test.S`)
 *     - `test_font_unit`    (`lib/font/src/font_test.S`)
 *     Zero SD I/O; safe to boot over serial OAXF with any SD card inserted.
 *
 *   Tier 2 (Destructive SD/hardware integration, safety-gated):
 *     - `test_oafs_sd`      (`lib/oafs/src/oafs_sd_test.S`)
 *     Runs ONLY if `BIOS_DISK_INIT` succeeds and LBA 0 starts with "OA32" and
 *     matches `test_suite_sig` ("OASIS_TEST_V1SIG") byte-for-byte. Otherwise
 *     prints `[SKIP]`, lights Green LED, and halts cleanly without touching
 *     any SD sectors.
 *
 * LEDs: Blue = running, Green = passed (including Tier 2 skipped), Red = fail.
 * Reference: disks/test_suite/README.md
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/boot_header.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "test_harness.h"

#define TEST_SUITE_SIG_LEN      16

/* ============================================================================
 * Entry Point & Embedded LBA-0 Self-Boot Signature
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    j       test_suite_main
    .balign 4
test_suite_sig:
    .ascii  "OASIS_TEST_V1SIG"                  /* 16 bytes at LBA 0 + 36 */


/* ============================================================================
 * Main Entry & Two-Tier Test Runner
 * ============================================================================ */
.section .text

test_suite_main:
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

    /* ------------------------------------------------------------------------
     * Tier 1: Pure RAM-only unit tests (zero SD I/O, always runs first)
     * ------------------------------------------------------------------------ */
    call    test_strings_unit
    call    test_draw_unit
    call    test_rand_unit
    call    test_path_unit
    call    test_font_unit
    call    test_pack_unit
    call    test_dos_util_unit
    call    test_glob_unit
    call    test_oafs_unit
    call    test_sd_csd_unit
    call    test_page_layout_unit
    call    test_gapbuf_unit
    call    test_opring_unit
    call    test_tbuf_unit
    call    test_ed_view_unit
    call    test_ed_ui_unit
    call    test_ed_state_unit
    call    test_er_parse_unit
    call    test_sprite_fb_repulsion_unit
    call    test_ball_physics_unit
    call    test_gfp_format_unit

    /* ------------------------------------------------------------------------
     * Tier 2: Destructive disk/hardware integration tests (safety-gated)
     * ------------------------------------------------------------------------ */
    li      a7, BIOS_DISK_INIT
    ecall
    bgez    a0, .Lsd_ready

    li      t0, ERR_NO_DEVICE
    bne     a0, t0, .Lsd_init_fail
    la      a0, str_skip_no_disk
    call    test_skip
    j       .Ltier1_only_done

.Lsd_init_fail:
    mv      a1, a0
    la      a0, str_fail_disk_init
    li      a2, ERR_OK
    j       test_fail

.Lsd_ready:
    call    verify_self_boot_image
    bnez    a0, .Lrun_tier2

    /* Not a self-booted test_suite SD card -> skip Tier 2 safely */
    j       .Ltier1_only_done

.Lrun_tier2:
    call    test_oafs_sd
    call    test_glob_sd
    call    test_dos_tools_tier3

    la      a0, str_all_passed
    call    test_puts
    j       .Ldone_green

.Ltier1_only_done:
    la      a0, str_tier1_passed
    call    test_puts

.Ldone_green:
    li      a0, LED_BIT_GREEN
    call    test_set_led

.Lhalt_ok:
    j       .Lhalt_ok


/* ============================================================================
 * Self-Boot Safety Verification (`LBA 0`)
 * ============================================================================
 * Reads LBA 0 into `lba0_sector` and checks:
 *   1. Bytes [0..3] == BOOT_HEADER_MAGIC ("OA32")
 *   2. Bytes [BOOT_HEADER_SIZE + (test_suite_sig - _start) .. +15] match
 *      `test_suite_sig` in RAM byte-for-byte.
 *
 * Returns:
 *   a0 = 1 if verified (prints `[PASS] ...`)
 *   a0 = 0 if LBA 0 is not a test_suite image (prints `[SKIP] ...`, never writes)
 *   (Hard-fails via `test_fail` on `BIOS_DISK_READ` hardware/I/O error.)
 * ============================================================================ */
verify_self_boot_image:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      a0, 0                               /* LBA 0 */
    la      a1, lba0_sector
    li      a7, BIOS_DISK_READ
    ecall
    bgez    a0, .Lvsb_check_magic

    mv      a1, a0
    la      a0, str_fail_lba0_read
    li      a2, ERR_OK
    j       test_fail

.Lvsb_check_magic:
    la      t0, lba0_sector
    lw      t1, 0(t0)
    li      t2, BOOT_HEADER_MAGIC
    beq     t1, t2, .Lvsb_check_sig

    la      a0, str_skip_not_self_boot
    call    test_skip
    li      a0, 0
    j       .Lvsb_ret

.Lvsb_check_sig:
    /* Compute exact byte offset of `test_suite_sig` inside LBA 0 */
    la      t1, test_suite_sig
    la      t2, _start
    sub     t3, t1, t2                          /* offset within payload */
    addi    t3, t3, BOOT_HEADER_SIZE            /* offset within LBA 0 */

    la      t0, lba0_sector
    add     t0, t0, t3                          /* t0 = &LBA0[sig_offset] */
    li      t4, TEST_SUITE_SIG_LEN              /* 16 bytes */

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
    li      a0, 1
    j       .Lvsb_ret

.Lvsb_sig_mismatch:
    la      a0, str_skip_not_self_boot
    call    test_skip
    li      a0, 0

.Lvsb_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ============================================================================
 * Read-Only Strings
 * ============================================================================ */
.section .rodata

str_banner:
    .asciz  "=== Oasis32 Unified Test Suite ===\n"
str_self_boot_ok:
    .asciz  "Tier 2 gate: Self-boot LBA 0 signature verified"
str_skip_no_disk:
    .asciz  "Tier 2 (disk/OAFS): no disk detected"
str_fail_disk_init:
    .asciz  "Tier 2 (disk/OAFS): BIOS_DISK_INIT"
str_fail_lba0_read:
    .asciz  "Tier 2 (disk/OAFS): LBA 0 read"
str_skip_not_self_boot:
    .asciz  "Tier 2 (disk/OAFS): LBA 0 is not test_suite boot image"
str_all_passed:
    .asciz  "\n=== ALL TESTS PASSED (TIER 1 + TIER 2 + TIER 3) ===\n"
str_tier1_passed:
    .asciz  "\n=== TIER 1 PASSED (TIER 2 + TIER 3 SKIPPED) ===\n"


/* ============================================================================
 * BSS Buffer for LBA-0 Safety Check
 * ============================================================================ */
.section .bss
.balign 4
lba0_sector:
    .space  DISK_SECTOR_SIZE
