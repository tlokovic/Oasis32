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
 * Reference: disks/oafs_test/README.md, docs/Filesystem.md
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/boot_header.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs.h"

#define OAFS_TEST_SIG_LEN       16
#define OAFS_TEST_SUPER_LBA     2048
#define OAFS_TEST_ROOT_LBA      2049
#define OAFS_TEST_FIRST_FREE    2050
#define OAFS_TEST_VOL2_LBA      2064
#define OAFS_TEST_BLOCK_DATA    496
#define OAFS_TEST_DIR_ENTRY_SZ  64
#define OAFS_TEST_TAG_BASE      0xCAFE0000

/* ----------------------------------------------------------------------------
 * Fail-Fast Assertion Macros
 *   Preserves a0-a4 on pass (clobbers only t5-t6).
 *   On failure, prints label, got, exp, lights Red LED, and halts.
 * ---------------------------------------------------------------------------- */
.macro ASSERT_EQ got, exp, lbl
    beq     \got, \exp, 1f
    mv      t5, \got
    mv      t6, \exp
    la      a0, \lbl
    mv      a1, t5
    mv      a2, t6
    j       test_fail
1:
.endm

.macro ASSERT_EQ_IMM got, imm, lbl
    mv      t5, \got
    li      t6, \imm
    beq     t5, t6, 1f
    la      a0, \lbl
    mv      a1, t5
    mv      a2, t6
    j       test_fail
1:
.endm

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
    call    test_phase7_path
    call    test_phase8_strings
    call    test_phase9_multi_vol_ro
    call    test_phase10_font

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
 * Phase 1 — Volume Lifecycle (`oafs_disk_*`, Full Card Capacity)
 * ============================================================================ */
test_phase1_volume:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)                           /* card_capacity */
    sw      s1, 4(sp)                           /* expected unchained_blocks */

    /* 1.1 Unformatted media detection: zero LBA 2048 & 2049, open -> NOT_OAFS */
    la      a0, scratch_sector
    li      a1, SD_SECTOR_SIZE
    call    test_memzero

    li      a0, OAFS_TEST_SUPER_LBA
    la      a1, scratch_sector
    li      a7, BIOS_SD_WRITE
    ecall
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_1_wr2048

    li      a0, OAFS_TEST_ROOT_LBA
    la      a1, scratch_sector
    li      a7, BIOS_SD_WRITE
    ecall
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_1_wr2049

    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    call    oafs_disk_open
    ASSERT_EQ_IMM a0, OAFS_ERR_NOT_OAFS, str_p1_1_open_unfmt

    /* 1.2 Format (remainder of card) & metadata inspection */
    li      a7, BIOS_SD_CAPACITY
    ecall
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_2_cap
    li      t0, OAFS_TEST_SUPER_LBA
    sub     s0, a1, t0                          /* s0 = expected sector_count */

    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 0                               /* 0 = remainder of card */
    la      a3, str_vol_label_1
    call    oafs_disk_format
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_2_fmt

    la      a0, label_buf
    li      a1, OAFS_LABEL_BUF_SIZE
    call    test_memzero

    la      a0, disk_a
    la      a1, label_buf
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_2_info_rc
    ASSERT_EQ     a1, s0, str_p1_2_info_total
    ASSERT_EQ_IMM a2, OAFS_TEST_ROOT_LBA, str_p1_2_info_root
    ASSERT_EQ_IMM a3, 0, str_p1_2_info_free
    ASSERT_EQ_IMM a4, OAFS_TEST_FIRST_FREE, str_p1_2_info_unch
    ASSERT_EQ_IMM a5, 0, str_p1_2_info_flags

    la      a0, label_buf
    la      a1, str_vol_label_1
    la      a2, str_p1_2_info_lbl
    call    test_assert_streq

    addi    s1, s0, -2                          /* s1 = sector_count - 2 */

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_2_stat_rc
    ASSERT_EQ     a1, s1, str_p1_2_stat_tot
    ASSERT_EQ     a2, s1, str_p1_2_stat_unch
    ASSERT_EQ_IMM a3, 0, str_p1_2_stat_free

    /* 1.3 Persistence across fresh context (`disk_b`) */
    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero

    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    call    oafs_disk_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_3_open

    la      a0, label_buf
    li      a1, OAFS_LABEL_BUF_SIZE
    call    test_memzero

    la      a0, disk_b
    la      a1, label_buf
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_3_info_rc
    ASSERT_EQ     a1, s0, str_p1_3_info_total
    ASSERT_EQ_IMM a2, OAFS_TEST_ROOT_LBA, str_p1_3_info_root
    ASSERT_EQ_IMM a3, 0, str_p1_3_info_free
    ASSERT_EQ_IMM a4, OAFS_TEST_FIRST_FREE, str_p1_3_info_unch
    ASSERT_EQ_IMM a5, 0, str_p1_3_info_flags

    la      a0, label_buf
    la      a1, str_vol_label_1
    la      a2, str_p1_3_info_lbl
    call    test_assert_streq

    /* 1.4 Label updates & validation */
    la      a0, disk_a
    la      a1, str_lbl_bad_ctrl
    call    oafs_disk_set_label
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p1_4_bad_ctrl

    la      a0, disk_a
    la      a1, str_lbl_bad_hi
    call    oafs_disk_set_label
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p1_4_bad_hi

    la      a0, disk_a
    la      a1, str_lbl_bad_32
    call    oafs_disk_set_label
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p1_4_bad_32

    /* Confirm previous label unchanged */
    la      a0, label_buf
    li      a1, OAFS_LABEL_BUF_SIZE
    call    test_memzero

    la      a0, disk_a
    la      a1, label_buf
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_unch_rc
    la      a0, label_buf
    la      a1, str_vol_label_1
    la      a2, str_p1_4_unch_lbl
    call    test_assert_streq

    /* Update label to "RENAMED_VOL" and verify persistence via disk_b */
    la      a0, disk_a
    la      a1, str_vol_label_2
    call    oafs_disk_set_label
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_rename

    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero

    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    call    oafs_disk_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_reopen

    la      a0, label_buf
    li      a1, OAFS_LABEL_BUF_SIZE
    call    test_memzero

    la      a0, disk_b
    la      a1, label_buf
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_reinfo
    la      a0, label_buf
    la      a1, str_vol_label_2
    la      a2, str_p1_4_relbl
    call    test_assert_streq

    /* Clear label with NULL (0) and verify empty string */
    la      a0, disk_a
    li      a1, 0
    call    oafs_disk_set_label
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_clear

    la      a0, disk_a
    la      a1, label_buf
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_clrinfo
    la      a0, label_buf
    la      a1, str_empty
    la      a2, str_p1_4_clrlbl
    call    test_assert_streq

    la      a0, str_pass_p1
    call    test_pass

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ============================================================================
 * Phase 2 — File Stream I/O, Exact 496-Byte Boundaries, `seek` & `truncate`
 * ============================================================================ */
test_phase2_file_io:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)                           /* chunk ptr / baseline unchained */
    sw      s1, 4(sp)                           /* read dst offset */

    /* 2.1 Empty file baseline */
    la      a0, disk_a
    la      a1, root_file
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_1_open_root

    la      a0, root_file
    la      a1, file_a
    la      a2, str_name_stream
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_1_create

    la      a0, file_a
    call    oafs_file_tell
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_1_tell_rc
    ASSERT_EQ_IMM a1, 0, str_p2_1_tell_cur

    la      a0, file_a
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_1_stat_rc
    ASSERT_EQ_IMM a1, 0, str_p2_1_stat_sz
    ASSERT_EQ_IMM a2, 1, str_p2_1_stat_blk

    la      a0, file_a
    la      a1, io_buf
    li      a2, 16
    call    oafs_file_read
    ASSERT_EQ_IMM a0, 0, str_p2_1_read_eof

    /* 2.2 Exact 496-byte block boundary progression */
    la      a0, io_buf
    li      a1, 0
    li      a2, 1500
    li      a3, 0x00
    call    test_fill_pattern

    /* Write 495 bytes -> (495, 1 block), cursor 495 */
    la      a0, file_a
    la      a1, io_buf
    li      a2, 495
    call    oafs_file_write
    ASSERT_EQ_IMM a0, 495, str_p2_2_wr495

    la      a0, file_a
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_2_st495_rc
    ASSERT_EQ_IMM a1, 495, str_p2_2_st495_sz
    ASSERT_EQ_IMM a2, 1, str_p2_2_st495_blk

    la      a0, file_a
    call    oafs_file_tell
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_2_tl495_rc
    ASSERT_EQ_IMM a1, 495, str_p2_2_tl495_cur

    /* Write 1 byte (total 496) -> (496, 1 block) */
    la      a0, file_a
    la      a1, io_buf
    addi    a1, a1, 495
    li      a2, 1
    call    oafs_file_write
    ASSERT_EQ_IMM a0, 1, str_p2_2_wr496

    la      a0, file_a
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_2_st496_rc
    ASSERT_EQ_IMM a1, 496, str_p2_2_st496_sz
    ASSERT_EQ_IMM a2, 1, str_p2_2_st496_blk

    /* Write 1 byte (total 497) -> (497, 2 blocks) */
    la      a0, file_a
    la      a1, io_buf
    addi    a1, a1, 496
    li      a2, 1
    call    oafs_file_write
    ASSERT_EQ_IMM a0, 1, str_p2_2_wr497

    la      a0, file_a
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_2_st497_rc
    ASSERT_EQ_IMM a1, 497, str_p2_2_st497_sz
    ASSERT_EQ_IMM a2, 2, str_p2_2_st497_blk

    /* 2.3 Multi-block write (up to 1500 bytes -> 4 blocks) & odd-stride reads */
    la      a0, file_a
    la      a1, io_buf
    addi    a1, a1, 497
    li      a2, 1003
    call    oafs_file_write
    ASSERT_EQ_IMM a0, 1003, str_p2_3_wr1500

    la      a0, file_a
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_3_st1500_rc
    ASSERT_EQ_IMM a1, 1500, str_p2_3_st1500_sz
    ASSERT_EQ_IMM a2, 4, str_p2_3_st1500_blk

    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_3_seek0_rc
    ASSERT_EQ_IMM a1, 0, str_p2_3_seek0_cur

    la      a0, io_buf
    li      a1, 1500
    call    test_memzero

    la      s0, p2_read_chunks                  /* .half table: 1,17,496,513,473,0 */
    la      s1, io_buf
.Lp2_3_read_loop:
    lhu     a2, 0(s0)
    beqz    a2, .Lp2_3_read_done
    mv      t0, a2                              /* save expected len */
    la      a0, file_a
    mv      a1, s1
    call    oafs_file_read
    lhu     t0, 0(s0)
    ASSERT_EQ a0, t0, str_p2_3_read_chunk
    add     s1, s1, t0
    addi    s0, s0, 2
    j       .Lp2_3_read_loop
.Lp2_3_read_done:

    /* Trailing read must return 0 (EOF) */
    la      a0, file_a
    mv      a1, s1
    li      a2, 16
    call    oafs_file_read
    ASSERT_EQ_IMM a0, 0, str_p2_3_read_eof

    /* Verify all 1500 bytes match p(i) */
    la      a0, io_buf
    li      a1, 0
    li      a2, 1500
    la      a3, str_p2_3_data
    li      a4, 0x00
    call    test_verify_pattern

    /* 2.4 Mid-file overwrite straddling 496-byte boundary */
    la      a0, file_a
    li      a1, 490
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_4_seek490_rc
    ASSERT_EQ_IMM a1, 490, str_p2_4_seek490_cur

    la      a0, io_buf
    li      a1, 490
    li      a2, 20
    li      a3, 0xFF                            /* pattern q(i) = p(i) ^ 0xFF */
    call    test_fill_pattern

    la      a0, file_a
    la      a1, io_buf
    li      a2, 20
    call    oafs_file_write
    ASSERT_EQ_IMM a0, 20, str_p2_4_wr20

    la      a0, file_a
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_4_st_rc
    ASSERT_EQ_IMM a1, 1500, str_p2_4_st_sz
    ASSERT_EQ_IMM a2, 4, str_p2_4_st_blk

    la      a0, file_a
    li      a1, 480
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_4_seek480_rc
    ASSERT_EQ_IMM a1, 480, str_p2_4_seek480_cur

    la      a0, io_buf
    li      a1, 40
    call    test_memzero

    la      a0, file_a
    la      a1, io_buf
    li      a2, 40
    call    oafs_file_read
    ASSERT_EQ_IMM a0, 40, str_p2_4_rd40

    la      a0, io_buf
    li      a1, 480
    li      a2, 10
    la      a3, str_p2_4_pre
    li      a4, 0x00
    call    test_verify_pattern

    la      a0, io_buf
    addi    a0, a0, 10
    li      a1, 490
    li      a2, 20
    la      a3, str_p2_4_mid
    li      a4, 0xFF
    call    test_verify_pattern

    la      a0, io_buf
    addi    a0, a0, 30
    li      a1, 510
    li      a2, 10
    la      a3, str_p2_4_post
    li      a4, 0x00
    call    test_verify_pattern

    /* 2.5 Bidirectional seek & soft-fail clamping */
    la      a0, file_a
    li      a1, 496
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_set496_rc
    ASSERT_EQ_IMM a1, 496, str_p2_5_set496_cur

    la      a0, file_a
    li      a1, -1
    li      a2, OAFS_SEEK_CUR
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_curm1_rc
    ASSERT_EQ_IMM a1, 495, str_p2_5_curm1_cur

    la      a0, file_a
    li      a1, -10
    li      a2, OAFS_SEEK_END
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_endm10_rc
    ASSERT_EQ_IMM a1, 1490, str_p2_5_endm10_cur

    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_END
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_end0_rc
    ASSERT_EQ_IMM a1, 1500, str_p2_5_end0_cur

    /* Clamping: SEEK_SET(-1) -> CLAMPED, 0 */
    la      a0, file_a
    li      a1, -1
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_cl_setm1_rc
    ASSERT_EQ_IMM a1, 0, str_p2_5_cl_setm1_cur
    la      a0, file_a
    call    oafs_file_tell
    ASSERT_EQ_IMM a1, 0, str_p2_5_cl_setm1_tl

    /* Clamping: SEEK_CUR(-99999) -> CLAMPED, 0 */
    la      a0, file_a
    li      a1, -99999
    li      a2, OAFS_SEEK_CUR
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_cl_curm_rc
    ASSERT_EQ_IMM a1, 0, str_p2_5_cl_curm_cur
    la      a0, file_a
    call    oafs_file_tell
    ASSERT_EQ_IMM a1, 0, str_p2_5_cl_curm_tl

    /* Clamping: SEEK_SET(99999) -> CLAMPED, 1500 */
    la      a0, file_a
    li      a1, 99999
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_cl_setp_rc
    ASSERT_EQ_IMM a1, 1500, str_p2_5_cl_setp_cur
    la      a0, file_a
    call    oafs_file_tell
    ASSERT_EQ_IMM a1, 1500, str_p2_5_cl_setp_tl

    /* Clamping: SEEK_END(+5) -> CLAMPED, 1500 */
    la      a0, file_a
    li      a1, 5
    li      a2, OAFS_SEEK_END
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_cl_endp_rc
    ASSERT_EQ_IMM a1, 1500, str_p2_5_cl_endp_cur
    la      a0, file_a
    call    oafs_file_tell
    ASSERT_EQ_IMM a1, 1500, str_p2_5_cl_endp_tl

    /* 2.6 Truncate & free-list recycling */
    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_base_rc
    ASSERT_EQ_IMM a3, 0, str_p2_6_base_free
    mv      s0, a2                              /* s0 = baseline unchained_blocks */

    /* Truncate to 500 -> (500, 2 blocks), free_list_blocks == 2 */
    la      a0, file_a
    li      a1, 500
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sk500

    la      a0, file_a
    call    oafs_file_truncate
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_tr500

    la      a0, file_a
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_st500_rc
    ASSERT_EQ_IMM a1, 500, str_p2_6_st500_sz
    ASSERT_EQ_IMM a2, 2, str_p2_6_st500_blk

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sp500_rc
    ASSERT_EQ     a2, s0, str_p2_6_sp500_unch
    ASSERT_EQ_IMM a3, 2, str_p2_6_sp500_free

    /* Truncate to 0 -> (0, 1 block), free_list_blocks == 3 */
    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sk0

    la      a0, file_a
    call    oafs_file_truncate
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_tr0

    la      a0, file_a
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_st0_rc
    ASSERT_EQ_IMM a1, 0, str_p2_6_st0_sz
    ASSERT_EQ_IMM a2, 1, str_p2_6_st0_blk

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sp0_rc
    ASSERT_EQ     a2, s0, str_p2_6_sp0_unch
    ASSERT_EQ_IMM a3, 3, str_p2_6_sp0_free

    /* Write 1000 bytes (needs 2 additional blocks) -> pops free list, unchained unchanged */
    la      a0, file_a
    la      a1, io_buf
    li      a2, 1000
    call    oafs_file_write
    ASSERT_EQ_IMM a0, 1000, str_p2_6_wr1000

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sp1k_rc
    ASSERT_EQ     a2, s0, str_p2_6_sp1k_unch
    ASSERT_EQ_IMM a3, 1, str_p2_6_sp1k_free

    la      a0, str_pass_p2
    call    test_pass

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Phase 3 — Directory Straddling, Tombstones, `rename` & `set_type`
 * ============================================================================ */
test_phase3_directory:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)

    /* 3.1 Create 11 files (f0..f9 + 47-char name) with unique 4-byte tags */
    la      s0, p3_names
    li      s1, 0                               /* file index 0..10 */
.Lp3_1_loop:
    lw      a2, 0(s0)
    beqz    a2, .Lp3_1_done

    la      a0, root_file
    la      a1, file_b
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_1_create

    li      t0, OAFS_TEST_TAG_BASE
    add     t0, t0, s1
    la      t1, io_buf
    sw      t0, 0(t1)

    la      a0, file_b
    la      a1, io_buf
    li      a2, 4
    call    oafs_file_write
    ASSERT_EQ_IMM a0, 4, str_p3_1_write

    addi    s0, s0, 4
    addi    s1, s1, 1
    j       .Lp3_1_loop
.Lp3_1_done:

    /* 3.2 Forward iteration & in-loop oafs_file_open_lba */
    la      a0, root_file
    call    oafs_dir_rewind
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_2_rewind

    li      s0, 0                               /* total active entries seen */
    li      s1, 0                               /* bitmask of p3_names seen */
    li      s2, 0                               /* seen "stream.bin" count */

.Lp3_2_loop:
    la      a0, root_file
    la      a1, name_buf
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lp3_2_done
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_2_read_rc
    ASSERT_EQ_IMM a2, OAFS_FLAG_USED, str_p3_2_flags
    ASSERT_EQ_IMM a3, OAFS_TYPE_BIN, str_p3_2_type
    mv      s3, a1                              /* s3 = head_lba */
    addi    s0, s0, 1

    /* Open entry by LBA inside the iteration loop */
    la      a0, disk_a
    la      a1, file_b
    mv      a2, s3
    call    oafs_file_open_lba
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_2_open_lba

    /* Check if this is "stream.bin" from Phase 2 */
    la      a0, name_buf
    la      a1, str_name_stream
    call    test_streq
    beqz    a0, .Lp3_2_find_in_table

    addi    s2, s2, 1
    la      a0, file_b
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_2_stream_st
    ASSERT_EQ_IMM a1, 1000, str_p3_2_stream_sz
    j       .Lp3_2_loop

.Lp3_2_find_in_table:
    la      s4, p3_names
    li      s5, 0
.Lp3_2_tbl_loop:
    lw      a1, 0(s4)
    bnez    a1, .Lp3_2_tbl_cmp
    /* Unexpected entry name */
    la      a0, str_p3_2_unknown
    mv      a1, s0
    li      a2, 0
    j       test_fail
.Lp3_2_tbl_cmp:
    la      a0, name_buf
    call    test_streq
    bnez    a0, .Lp3_2_tbl_hit
    addi    s4, s4, 4
    addi    s5, s5, 1
    j       .Lp3_2_tbl_loop

.Lp3_2_tbl_hit:
    li      t0, 1
    sll     t0, t0, s5
    or      s1, s1, t0                          /* mark index s5 seen */

    la      a0, file_b
    la      a1, io_buf
    li      a2, 4
    call    oafs_file_read
    ASSERT_EQ_IMM a0, 4, str_p3_2_tag_rd

    la      t0, io_buf
    lw      t0, 0(t0)
    li      t1, OAFS_TEST_TAG_BASE
    add     t1, t1, s5
    ASSERT_EQ t0, t1, str_p3_2_tag_val
    j       .Lp3_2_loop

.Lp3_2_done:
    ASSERT_EQ_IMM s0, 12, str_p3_2_count
    ASSERT_EQ_IMM s2, 1, str_p3_2_stream_cnt
    ASSERT_EQ_IMM s1, 0x7FF, str_p3_2_seen_mask

    /* 3.3 Name & duplicate validation */
    la      a0, root_file
    li      a1, 0
    la      a2, str_f0
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, OAFS_ERR_EXISTS, str_p3_3_dup

    la      a0, root_file
    li      a1, 0
    la      a2, str_empty
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p3_3_empty

    la      a0, root_file
    li      a1, 0
    la      a2, str_name_bad_slash
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p3_3_slash

    la      a0, root_file
    li      a1, 0
    la      a2, str_name_bad_ctrl
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p3_3_ctrl

    la      a0, root_file
    li      a1, 0
    la      a2, str_name_bad_48
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p3_3_len48

    /* 3.4 Tombstone hiding & slot reuse */
    la      a0, root_file
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_st_before
    mv      s0, a1                              /* s0 = dir_size_before (768) */

    /* Delete f3 and f6 (f6 is entry #7 straddling byte 496) */
    la      a0, root_file
    la      a1, str_f3
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_del_f3

    la      a0, root_file
    la      a1, str_f6
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_del_f6

    /* Rewind and iterate: verify tombstones hidden and count == 10 */
    la      a0, root_file
    call    oafs_dir_rewind
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_rewind

    li      s1, 0
.Lp3_4_loop:
    la      a0, root_file
    la      a1, name_buf
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lp3_4_done
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_read

    la      a0, name_buf
    la      a1, str_f3
    call    test_streq
    ASSERT_EQ_IMM a0, 0, str_p3_4_tomb_f3

    la      a0, name_buf
    la      a1, str_f6
    call    test_streq
    ASSERT_EQ_IMM a0, 0, str_p3_4_tomb_f6

    addi    s1, s1, 1
    j       .Lp3_4_loop
.Lp3_4_done:
    ASSERT_EQ_IMM s1, 10, str_p3_4_count

    /* Create 2 new files -> must reuse tombstone slots (dir size unchanged) */
    la      a0, root_file
    li      a1, 0
    la      a2, str_reuse1
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_cr1

    la      a0, root_file
    li      a1, 0
    la      a2, str_reuse2
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_cr2

    la      a0, root_file
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_st_after
    ASSERT_EQ     a1, s0, str_p3_4_reuse_sz

    /* 3.5 rename & set_type */
    la      a0, root_file
    la      a1, str_f0
    la      a2, str_f1
    call    oafs_dir_rename
    ASSERT_EQ_IMM a0, OAFS_ERR_EXISTS, str_p3_5_ren_exists

    la      a0, root_file
    la      a1, str_missing
    la      a2, str_f0_renamed
    call    oafs_dir_rename
    ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p3_5_ren_missing

    la      a0, root_file
    la      a1, str_f0
    la      a2, str_f0
    call    oafs_dir_rename
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_ren_same

    la      a0, root_file
    la      a1, str_f0
    la      a2, str_f0_renamed
    call    oafs_dir_rename
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_ren_ok

    la      a0, root_file
    la      a1, file_b
    la      a2, str_f0
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p3_5_old_gone

    la      a0, root_file
    la      a1, file_b
    la      a2, str_f0_renamed
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_new_open

    la      a0, file_b
    la      a1, io_buf
    li      a2, 4
    call    oafs_file_read
    ASSERT_EQ_IMM a0, 4, str_p3_5_new_rd

    la      t0, io_buf
    lw      t0, 0(t0)
    ASSERT_EQ_IMM t0, OAFS_TEST_TAG_BASE, str_p3_5_new_tag

    la      a0, root_file
    la      a1, str_f0_renamed
    li      a2, OAFS_TYPE_TEXT
    call    oafs_dir_set_type
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_set_type

    la      a0, root_file
    la      a1, file_b
    la      a2, str_f0_renamed
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_type_open
    ASSERT_EQ_IMM a2, OAFS_TYPE_TEXT, str_p3_5_type_val

    la      a0, str_pass_p3
    call    test_pass

    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret


/* ============================================================================
 * Phase 4 — Subdirectories & `OAFS_ERR_NOT_EMPTY`
 * ============================================================================ */
test_phase4_subdirs:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)                           /* total_free_before */
    sw      s1, 4(sp)                           /* free_list_after_create */

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_0_stat
    mv      s0, a1                              /* s0 = total_free_before */

    /* 4.1 Create subdirectory "sub" and open it */
    la      a0, root_file
    la      a1, sub_file
    la      a2, str_sub
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_1_create

    la      a0, root_file
    la      a1, sub_file
    la      a2, str_sub
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_1_open
    ASSERT_EQ_IMM a1, (OAFS_FLAG_USED | OAFS_FLAG_DIR), str_p4_1_flags
    ASSERT_EQ_IMM a2, OAFS_TYPE_NONE, str_p4_1_type

    /* 4.2 Empty subdirectory read -> NOT_FOUND */
    la      a0, sub_file
    li      a1, 0
    call    oafs_dir_read
    ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p4_2_empty

    /* 4.3 Create "hello.txt" (write "hello world") & nested subdir "deep" */
    la      a0, sub_file
    la      a1, file_a
    la      a2, str_hello_txt
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_3_cr_hello

    la      a0, file_a
    la      a1, str_hello_world
    li      a2, 11
    call    oafs_file_write
    ASSERT_EQ_IMM a0, 11, str_p4_3_wr_hello

    la      a0, sub_file
    li      a1, 0
    la      a2, str_deep
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_3_cr_deep

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_3_stat
    mv      s1, a3                              /* s1 = free_list_after_create */

    /* 4.4 Deleting non-empty "sub" -> OAFS_ERR_NOT_EMPTY */
    la      a0, root_file
    la      a1, str_sub
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, OAFS_ERR_NOT_EMPTY, str_p4_4_not_empty

    /* 4.5 Delete "deep", "hello.txt", then "sub" */
    la      a0, sub_file
    la      a1, str_deep
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_5_del_deep

    la      a0, sub_file
    la      a1, str_hello_txt
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_5_del_hello

    la      a0, root_file
    la      a1, str_sub
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_5_del_sub

    /* 4.6 Verify all 3 blocks returned to free_list_blocks */
    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p4_6_stat
    ASSERT_EQ     a1, s0, str_p4_6_tot_free
    addi    t0, s1, 3
    ASSERT_EQ     a3, t0, str_p4_6_free_list

    la      a0, str_pass_p4
    call    test_pass

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Phase 5 — Bounded Tiny-Volume `OAFS_ERR_NO_SPACE` & Recovery
 * ============================================================================ */
test_phase5_no_space:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* 5.1 Re-format with sector_count = 7 (super + root dir + 5 allocatable blocks) */
    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 7
    la      a3, str_vol_tiny
    call    oafs_disk_format
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_1_fmt

    la      a0, disk_a
    la      a1, root_file
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_1_root

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_1_stat
    ASSERT_EQ_IMM a1, 5, str_p5_1_free5

    /* 5.2 Create "a" and "b" (2 blocks -> 3 free), grow "a" to 4*496 = 1984 B */
    la      a0, root_file
    la      a1, file_a
    la      a2, str_a
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_2_cr_a

    la      a0, root_file
    la      a1, file_b
    la      a2, str_b
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_2_cr_b

    /* Write 4 * 496 = 1984 bytes into "a" (fills initial block + 3 new blocks) */
    la      a0, file_a
    la      a1, io_buf
    li      a2, (4 * OAFS_TEST_BLOCK_DATA)
    call    oafs_file_write
    ASSERT_EQ_IMM a0, (4 * OAFS_TEST_BLOCK_DATA), str_p5_2_wr_a

    /* 5.3 Assert total_free_blocks == 0 */
    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_3_stat
    ASSERT_EQ_IMM a1, 0, str_p5_3_free0

    /* 5.4 Attempt to write 1 more byte to "a" -> OAFS_ERR_NO_SPACE */
    la      a0, file_a
    la      a1, io_buf
    li      a2, 1
    call    oafs_file_write
    ASSERT_EQ_IMM a0, OAFS_ERR_NO_SPACE, str_p5_4_wr_nospc

    /* 5.5 Attempt to create "c" -> OAFS_ERR_NO_SPACE (no block leak) */
    la      a0, root_file
    li      a1, 0
    la      a2, str_c
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, OAFS_ERR_NO_SPACE, str_p5_5_cr_nospc

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_5_stat
    ASSERT_EQ_IMM a1, 0, str_p5_5_noleak

    /* 5.6 Delete "b" -> free_list_blocks == 1, then create "c" -> ERR_OK, 0 free */
    la      a0, root_file
    la      a1, str_b
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_6_del_b

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_6_stat1
    ASSERT_EQ_IMM a1, 1, str_p5_6_tot1
    ASSERT_EQ_IMM a3, 1, str_p5_6_fl1

    la      a0, root_file
    li      a1, 0
    la      a2, str_c
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_6_cr_c

    la      a0, disk_a
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p5_6_stat0
    ASSERT_EQ_IMM a1, 0, str_p5_6_tot0

    la      a0, str_pass_p5
    call    test_pass

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ============================================================================
 * Phase 6 — Negative Argument Validation Sweep
 * ============================================================================ */
test_phase6_invalid_args:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* --- oafs_disk_* NULL, unaligned (+1), & invalid super_lba/flags --- */
    li      a0, 0
    li      a1, OAFS_TEST_SUPER_LBA
    call    oafs_disk_open
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_open_null

    la      a0, disk_b
    addi    a0, a0, 1
    li      a1, OAFS_TEST_SUPER_LBA
    call    oafs_disk_open
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_open_unal

    la      a0, disk_b
    li      a1, 0
    call    oafs_disk_open
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_open_lba0

    li      a0, 0
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 0
    li      a3, 0
    call    oafs_disk_format
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_fmt_null

    la      a0, disk_b
    addi    a0, a0, 1
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 0
    li      a3, 0
    call    oafs_disk_format
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_fmt_unal

    la      a0, disk_b
    li      a1, 0
    li      a2, 4
    li      a3, 0
    call    oafs_disk_format
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_fmt_lba0

    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 1
    li      a3, 0
    call    oafs_disk_format
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_fmt_cnt1

    li      a0, 0
    li      a1, 0
    call    oafs_disk_set_flags
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_flg_null

    la      a0, disk_a
    addi    a0, a0, 1
    li      a1, 0
    call    oafs_disk_set_flags
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_flg_unal

    la      a0, disk_a
    li      a1, 0x02                            /* reserved superblock flag */
    call    oafs_disk_set_flags
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_flg_rsvd

    li      a0, 0
    li      a1, 0
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_info_null

    la      a0, disk_a
    addi    a0, a0, 1
    li      a1, 0
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_info_unal

    li      a0, 0
    li      a1, 0
    call    oafs_disk_set_label
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_lbl_null

    la      a0, disk_a
    addi    a0, a0, 1
    li      a1, 0
    call    oafs_disk_set_label
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_lbl_unal

    li      a0, 0
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_stat_null

    la      a0, disk_a
    addi    a0, a0, 1
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_stat_unal

    /* --- oafs_file_* NULL & unaligned (+1) pointers --- */
    li      a0, 0
    la      a1, file_b
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_froot_dnull

    la      a0, disk_a
    li      a1, 0
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_froot_fnull

    la      a0, disk_a
    addi    a0, a0, 1
    la      a1, file_b
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_froot_dunal

    la      a0, disk_a
    la      a1, file_b
    addi    a1, a1, 1
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_froot_funal

    li      a0, 0
    la      a1, file_b
    li      a2, OAFS_TEST_ROOT_LBA
    call    oafs_file_open_lba
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_flba_dnull

    la      a0, disk_a
    li      a1, 0
    li      a2, OAFS_TEST_ROOT_LBA
    call    oafs_file_open_lba
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_flba_fnull

    la      a0, disk_a
    addi    a0, a0, 1
    la      a1, file_b
    li      a2, OAFS_TEST_ROOT_LBA
    call    oafs_file_open_lba
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_flba_dunal

    la      a0, disk_a
    la      a1, file_b
    addi    a1, a1, 1
    li      a2, OAFS_TEST_ROOT_LBA
    call    oafs_file_open_lba
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_flba_funal

    li      a0, 0
    la      a1, io_buf
    li      a2, 1
    call    oafs_file_read
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fread_null

    la      a0, file_a
    addi    a0, a0, 1
    la      a1, io_buf
    li      a2, 1
    call    oafs_file_read
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fread_unal

    li      a0, 0
    la      a1, io_buf
    li      a2, 1
    call    oafs_file_write
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fwrite_null

    la      a0, file_a
    addi    a0, a0, 1
    la      a1, io_buf
    li      a2, 1
    call    oafs_file_write
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fwrite_unal

    li      a0, 0
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fseek_null

    la      a0, file_a
    addi    a0, a0, 1
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fseek_unal

    li      a0, 0
    call    oafs_file_tell
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ftell_null

    la      a0, file_a
    addi    a0, a0, 1
    call    oafs_file_tell
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ftell_unal

    li      a0, 0
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fstat_null

    la      a0, file_a
    addi    a0, a0, 1
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fstat_unal

    li      a0, 0
    call    oafs_file_truncate
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ftrunc_null

    la      a0, file_a
    addi    a0, a0, 1
    call    oafs_file_truncate
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ftrunc_unal

    /* --- oafs_dir_* NULL & unaligned (+1) pointers --- */
    li      a0, 0
    call    oafs_dir_rewind
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_drew_null

    la      a0, root_file
    addi    a0, a0, 1
    call    oafs_dir_rewind
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_drew_unal

    li      a0, 0
    la      a1, name_buf
    call    oafs_dir_read
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_drd_null

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, name_buf
    call    oafs_dir_read
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_drd_unal

    li      a0, 0
    la      a1, file_b
    la      a2, str_a
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dopen_dnull

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, file_b
    la      a2, str_a
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dopen_dunal

    la      a0, root_file
    li      a1, 0
    la      a2, str_a
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dopen_fnull

    la      a0, root_file
    la      a1, file_b
    addi    a1, a1, 1
    la      a2, str_a
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dopen_funal

    li      a0, 0
    li      a1, 0
    la      a2, str_b
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dcr_dnull

    la      a0, root_file
    addi    a0, a0, 1
    li      a1, 0
    la      a2, str_b
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dcr_dunal

    la      a0, root_file
    la      a1, file_b
    addi    a1, a1, 1
    la      a2, str_b
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dcr_funal

    li      a0, 0
    la      a1, str_a
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ddel_null

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, str_a
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ddel_unal

    li      a0, 0
    la      a1, str_a
    la      a2, str_b
    call    oafs_dir_rename
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dren_null

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, str_a
    la      a2, str_b
    call    oafs_dir_rename
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dren_unal

    li      a0, 0
    la      a1, str_a
    li      a2, 0
    call    oafs_dir_set_type
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dtype_null

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, str_a
    li      a2, 0
    call    oafs_dir_set_type
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dtype_unal

    /* --- Invalid whence, negative len, NULL buf with len>0, reserved flags, log level --- */
    la      a0, file_a
    li      a1, 0
    li      a2, 3
    call    oafs_file_seek
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_seek_whence

    la      a0, file_a
    la      a1, io_buf
    li      a2, 0x80000000
    call    oafs_file_read
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_read_neglen

    la      a0, file_a
    li      a1, 0
    li      a2, 1
    call    oafs_file_read
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_read_nullbuf

    la      a0, file_a
    la      a1, io_buf
    li      a2, 0x80000000
    call    oafs_file_write
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_write_neglen

    la      a0, file_a
    li      a1, 0
    li      a2, 1
    call    oafs_file_write
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_write_nullbuf

    la      a0, root_file
    li      a1, 0
    la      a2, str_b
    li      a3, 0x04                            /* reserved flag bit */
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_create_rsvd

    li      a0, 4                               /* out-of-range log level */
    call    oafs_set_log_level
    ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_log_range

    la      a0, str_pass_p6
    call    test_pass

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ============================================================================
 * Phase 9 — Position-Agnostic Multi-Volume, Switching, Bounds & Read-Only
 * ============================================================================ */
test_phase9_multi_vol_ro:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* 9.1 Format two disjoint volumes on the same SD card:
     *   Vol 1: super_lba = 2048, sector_count = 8 ("VOL_ONE") -> 6 free blocks
     *   Vol 2: super_lba = 2064, sector_count = 6 ("VOL_TWO") -> 4 free blocks
     */
    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 8
    la      a3, str_vol_one
    call    oafs_disk_format
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_fmt1

    la      a0, disk_a
    la      a1, root_file
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_root1

    la      a0, root_file
    la      a1, file_a
    la      a2, str_v1_txt
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_cr_v1

    la      a0, file_a
    la      a1, str_v1_data
    li      a2, 15                              /* "hello from vol1" */
    call    oafs_file_write
    ASSERT_EQ_IMM a0, 15, str_p9_1_wr_v1

    /* Format Vol 2 using disk_b (simultaneous second context) */
    la      a0, disk_b
    li      a1, OAFS_TEST_VOL2_LBA
    li      a2, 6
    la      a3, str_vol_two
    call    oafs_disk_format
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_fmt2

    la      a0, disk_b
    la      a1, label_buf
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_info2_rc
    ASSERT_EQ_IMM a1, 6, str_p9_1_info2_cnt
    ASSERT_EQ_IMM a2, (OAFS_TEST_VOL2_LBA + 1), str_p9_1_info2_root
    ASSERT_EQ_IMM a5, 0, str_p9_1_info2_flg

    /* 9.2 Enforce per-volume sector_count bounds on Vol 2 (4 data blocks) */
    la      a0, disk_b
    la      a1, root_file
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_2_root2

    la      a0, root_file
    la      a1, file_b
    la      a2, str_v2_txt
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_2_cr_v2

    /* Fill all 4 data blocks (1984 B) -> 0 free, next byte -> NO_SPACE */
    la      a0, file_b
    la      a1, io_buf
    li      a2, (4 * OAFS_TEST_BLOCK_DATA)
    call    oafs_file_write
    ASSERT_EQ_IMM a0, (4 * OAFS_TEST_BLOCK_DATA), str_p9_2_wr_full

    la      a0, disk_b
    call    oafs_disk_stat_space
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_2_stat
    ASSERT_EQ_IMM a1, 0, str_p9_2_free0

    la      a0, file_b
    la      a1, io_buf
    li      a2, 1
    call    oafs_file_write
    ASSERT_EQ_IMM a0, OAFS_ERR_NO_SPACE, str_p9_2_nospc

    /* 9.3 Switch a single `oafs_disk` (`disk_a`) back and forth between volumes */
    la      a0, disk_a
    li      a1, OAFS_TEST_VOL2_LBA
    call    oafs_disk_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_sw_v2

    la      a0, disk_a
    la      a1, label_buf
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v2_info
    ASSERT_EQ_IMM a1, 6, str_p9_3_v2_cnt
    la      a0, label_buf
    la      a1, str_vol_two
    la      a2, str_p9_3_v2_lbl
    call    test_assert_streq

    la      a0, disk_a
    la      a1, root_file
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v2_root

    /* v1.txt must not exist on Vol 2; v2.txt must exist with size 1984 */
    la      a0, root_file
    la      a1, file_a
    la      a2, str_v1_txt
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p9_3_v2_nov1

    la      a0, root_file
    la      a1, file_a
    la      a2, str_v2_txt
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v2_open
    la      a0, file_a
    call    oafs_file_stat
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v2_stat
    ASSERT_EQ_IMM a1, (4 * OAFS_TEST_BLOCK_DATA), str_p9_3_v2_sz

    /* Switch `disk_a` back to Vol 1 and verify v1.txt is intact */
    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    call    oafs_disk_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_sw_v1

    la      a0, disk_a
    la      a1, label_buf
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v1_info
    ASSERT_EQ_IMM a1, 8, str_p9_3_v1_cnt
    la      a0, label_buf
    la      a1, str_vol_one
    la      a2, str_p9_3_v1_lbl
    call    test_assert_streq

    la      a0, disk_a
    la      a1, root_file
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v1_root

    la      a0, root_file
    la      a1, file_a
    la      a2, str_v1_txt
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v1_open

    la      a0, io_buf
    li      a1, 32
    call    test_memzero

    la      a0, file_a
    la      a1, io_buf
    li      a2, 15
    call    oafs_file_read
    ASSERT_EQ_IMM a0, 15, str_p9_3_v1_rd
    la      a0, io_buf
    la      a1, str_v1_data
    la      a2, str_p9_3_v1_cmp
    call    test_assert_streq

    /* 9.4 Seal Vol 1 read-only (`oafs_disk_set_flags`) & reject all mutations */
    la      a0, disk_a
    li      a1, OAFS_SUPER_FLAG_READONLY
    call    oafs_disk_set_flags
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_seal

    la      a0, disk_a
    li      a1, 0
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_flg_rc
    ASSERT_EQ_IMM a5, OAFS_SUPER_FLAG_READONLY, str_p9_4_flg_val

    /* Re-open Vol 1 into fresh `disk_b` to verify persistence */
    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero

    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    call    oafs_disk_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_reopen

    la      a0, disk_b
    li      a1, 0
    call    oafs_disk_get_info
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_reflg_rc
    ASSERT_EQ_IMM a5, OAFS_SUPER_FLAG_READONLY, str_p9_4_reflg_val

    /* Reads still succeed on read-only volume */
    la      a0, disk_b
    la      a1, root_file
    call    oafs_file_open_root
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_ro_root

    la      a0, root_file
    la      a1, file_a
    la      a2, str_v1_txt
    call    oafs_dir_open
    ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_ro_open

    la      a0, io_buf
    li      a1, 32
    call    test_memzero
    la      a0, file_a
    la      a1, io_buf
    li      a2, 15
    call    oafs_file_read
    ASSERT_EQ_IMM a0, 15, str_p9_4_ro_rd
    la      a0, io_buf
    la      a1, str_v1_data
    la      a2, str_p9_4_ro_cmp
    call    test_assert_streq

    /* Every mutating API must fail immediately with OAFS_ERR_READ_ONLY */
    la      a0, disk_b
    la      a1, str_vol_label_2
    call    oafs_disk_set_label
    ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_lbl

    la      a0, disk_b
    li      a1, 0
    call    oafs_disk_set_flags
    ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_flg

    la      a0, file_a
    la      a1, io_buf
    li      a2, 1
    call    oafs_file_write
    ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_wr

    la      a0, file_a
    la      a1, io_buf
    li      a2, 0
    call    oafs_file_write
    ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_wr0

    la      a0, file_a
    call    oafs_file_truncate
    ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_trunc

    la      a0, root_file
    li      a1, 0
    la      a2, str_v2_txt
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_cr

    la      a0, root_file
    la      a1, str_v1_txt
    call    oafs_dir_delete
    ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_del

    la      a0, root_file
    la      a1, str_v1_txt
    la      a2, str_v2_txt
    call    oafs_dir_rename
    ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_ren

    la      a0, root_file
    la      a1, str_v1_txt
    li      a2, OAFS_TYPE_BIN
    call    oafs_dir_set_type
    ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_type

    la      a0, str_pass_p9
    call    test_pass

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
.global test_pass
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
.global test_fail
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


/* ----------------------------------------------------------------------------
 * test_memzero
 *   Zeroes `a1` bytes starting at `a0`.
 * ---------------------------------------------------------------------------- */
test_memzero:
    beqz    a1, .Ltmz_done
.Ltmz_loop:
    sb      zero, 0(a0)
    addi    a0, a0, 1
    addi    a1, a1, -1
    bnez    a1, .Ltmz_loop
.Ltmz_done:
    ret


/* ----------------------------------------------------------------------------
 * test_streq
 *   Compares NUL-terminated strings `a0` and `a1`.
 *   Returns `a0 = 1` if identical, `0` otherwise.
 * ---------------------------------------------------------------------------- */
test_streq:
.Ltse_loop:
    lbu     t0, 0(a0)
    lbu     t1, 0(a1)
    bne     t0, t1, .Ltse_ne
    beqz    t0, .Ltse_eq
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       .Ltse_loop
.Ltse_eq:
    li      a0, 1
    ret
.Ltse_ne:
    li      a0, 0
    ret


/* ----------------------------------------------------------------------------
 * test_assert_streq
 *   Asserts NUL-terminated strings `a0` (actual) and `a1` (expected) match.
 *   On mismatch, halts via `test_fail(a2, actual_byte, expected_byte)`.
 * ---------------------------------------------------------------------------- */
.global test_assert_streq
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


/* ----------------------------------------------------------------------------
 * test_fill_pattern
 *   Fills `a2` bytes at `a0` with deterministic pattern starting at index `a1`.
 *   `a3 = 0x00` for pattern p(i), `a3 = 0xFF` for pattern q(i) = p(i) ^ 0xFF.
 *   p(i) = ((i * 37) ^ (i >> 8) ^ 0xA5) & 0xFF
 * ---------------------------------------------------------------------------- */
test_fill_pattern:
    beqz    a2, .Ltfp_done
    li      t2, 37
.Ltfp_loop:
    mul     t0, a1, t2
    srli    t1, a1, 8
    xor     t0, t0, t1
    xori    t0, t0, 0xA5
    xor     t0, t0, a3
    sb      t0, 0(a0)
    addi    a0, a0, 1
    addi    a1, a1, 1
    addi    a2, a2, -1
    bnez    a2, .Ltfp_loop
.Ltfp_done:
    ret


/* ----------------------------------------------------------------------------
 * test_verify_pattern
 *   Verifies `a2` bytes at `a0` match pattern starting at index `a1`.
 *   `a3` = fail label string, `a4` = xor mask (0x00 for p, 0xFF for q).
 *   On mismatch, halts with got=(idx<<16)|actual, exp=(idx<<16)|expected.
 * ---------------------------------------------------------------------------- */
test_verify_pattern:
    beqz    a2, .Ltvp_done
    li      t2, 37
.Ltvp_loop:
    mul     t0, a1, t2
    srli    t1, a1, 8
    xor     t0, t0, t1
    xori    t0, t0, 0xA5
    xor     t0, t0, a4
    andi    t0, t0, 0xFF                        /* expected byte */
    lbu     t3, 0(a0)                           /* actual byte */
    bne     t3, t0, .Ltvp_fail
    addi    a0, a0, 1
    addi    a1, a1, 1
    addi    a2, a2, -1
    bnez    a2, .Ltvp_loop
.Ltvp_done:
    ret
.Ltvp_fail:
    slli    t4, a1, 16
    or      a1, t4, t3
    or      a2, t4, t0
    mv      a0, a3
    j       test_fail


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

str_pass_p1:
    .asciz  "Phase 1: Volume lifecycle"
str_pass_p2:
    .asciz  "Phase 2: File stream I/O, boundaries, seek & truncate"
str_pass_p3:
    .asciz  "Phase 3: Directory straddling, tombstones, rename & set_type"
str_pass_p4:
    .asciz  "Phase 4: Subdirectories & OAFS_ERR_NOT_EMPTY"
str_pass_p5:
    .asciz  "Phase 5: Bounded tiny-volume OAFS_ERR_NO_SPACE & recovery"
str_pass_p6:
    .asciz  "Phase 6: Negative argument validation sweep"
str_pass_p9:
    .asciz  "Phase 9: Multi-volume, switching, bounds & read-only"

/* --- Test Data Tables --- */
.balign 2
p2_read_chunks:
    .half   1, 17, 496, 513, 473, 0

.balign 4
p3_names:
    .word   str_f0
    .word   str_f1
    .word   str_f2
    .word   str_f3
    .word   str_f4
    .word   str_f5
    .word   str_f6
    .word   str_f7
    .word   str_f8
    .word   str_f9
    .word   str_name_max47
    .word   0

/* --- Test Labels, Filenames & Payloads --- */
str_empty:
    .asciz  ""
str_vol_label_1:
    .asciz  "OAFS_TEST_VOL"
str_vol_label_2:
    .asciz  "RENAMED_VOL"
str_vol_tiny:
    .asciz  "TINY"
str_vol_one:
    .asciz  "VOL_ONE"
str_vol_two:
    .asciz  "VOL_TWO"
str_v1_txt:
    .asciz  "v1.txt"
str_v2_txt:
    .asciz  "v2.txt"
str_v1_data:
    .asciz  "hello from vol1"
str_lbl_bad_ctrl:
    .byte   0x01, 'B', 'A', 'D', 0
str_lbl_bad_hi:
    .byte   0x80, 'B', 'A', 'D', 0
str_lbl_bad_32:
    .asciz  "01234567890123456789012345678901"

str_name_stream:
    .asciz  "stream.bin"
str_f0:
    .asciz  "f0"
str_f1:
    .asciz  "f1"
str_f2:
    .asciz  "f2"
str_f3:
    .asciz  "f3"
str_f4:
    .asciz  "f4"
str_f5:
    .asciz  "f5"
str_f6:
    .asciz  "f6"
str_f7:
    .asciz  "f7"
str_f8:
    .asciz  "f8"
str_f9:
    .asciz  "f9"
str_name_max47:
    .asciz  "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
str_name_bad_slash:
    .asciz  "a/b"
str_name_bad_ctrl:
    .byte   0x01, 'b', 'a', 'd', 0
str_name_bad_48:
    .asciz  "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
str_reuse1:
    .asciz  "reuse1"
str_reuse2:
    .asciz  "reuse2"
str_missing:
    .asciz  "no_such_file"
str_f0_renamed:
    .asciz  "f0_renamed"

str_sub:
    .asciz  "sub"
str_hello_txt:
    .asciz  "hello.txt"
str_hello_world:
    .asciz  "hello world"
str_deep:
    .asciz  "deep"

str_a:
    .asciz  "a"
str_b:
    .asciz  "b"
str_c:
    .asciz  "c"

/* --- Phase 1 Assertion Labels --- */
str_p1_1_wr2048:        .asciz "P1.1 zero LBA 2048"
str_p1_1_wr2049:        .asciz "P1.1 zero LBA 2049"
str_p1_1_open_unfmt:    .asciz "P1.1 open unformatted"
str_p1_2_cap:           .asciz "P1.2 BIOS_SD_CAPACITY"
str_p1_2_fmt:           .asciz "P1.2 format"
str_p1_2_info_rc:       .asciz "P1.2 get_info rc"
str_p1_2_info_total:    .asciz "P1.2 get_info total_sectors"
str_p1_2_info_root:     .asciz "P1.2 get_info root_dir_lba"
str_p1_2_info_free:     .asciz "P1.2 get_info free_list_lba"
str_p1_2_info_unch:     .asciz "P1.2 get_info first_unchained"
str_p1_2_info_flags:    .asciz "P1.2 get_info flags"
str_p1_2_info_lbl:      .asciz "P1.2 get_info label"
str_p1_2_stat_rc:       .asciz "P1.2 stat_space rc"
str_p1_2_stat_tot:      .asciz "P1.2 stat_space total_free"
str_p1_2_stat_unch:     .asciz "P1.2 stat_space unchained"
str_p1_2_stat_free:     .asciz "P1.2 stat_space free_list"
str_p1_3_open:          .asciz "P1.3 open disk_b"
str_p1_3_info_rc:       .asciz "P1.3 disk_b get_info rc"
str_p1_3_info_total:    .asciz "P1.3 disk_b total_sectors"
str_p1_3_info_root:     .asciz "P1.3 disk_b root_dir_lba"
str_p1_3_info_free:     .asciz "P1.3 disk_b free_list_lba"
str_p1_3_info_unch:     .asciz "P1.3 disk_b first_unchained"
str_p1_3_info_flags:    .asciz "P1.3 disk_b flags"
str_p1_3_info_lbl:      .asciz "P1.3 disk_b label"
str_p1_4_bad_ctrl:      .asciz "P1.4 set_label ctrl char"
str_p1_4_bad_hi:        .asciz "P1.4 set_label non-ASCII"
str_p1_4_bad_32:        .asciz "P1.4 set_label len 32"
str_p1_4_unch_rc:       .asciz "P1.4 get_info unchanged rc"
str_p1_4_unch_lbl:      .asciz "P1.4 label unchanged"
str_p1_4_rename:        .asciz "P1.4 set_label RENAMED_VOL"
str_p1_4_reopen:        .asciz "P1.4 reopen disk_b"
str_p1_4_reinfo:        .asciz "P1.4 disk_b get_info rc"
str_p1_4_relbl:         .asciz "P1.4 disk_b renamed label"
str_p1_4_clear:         .asciz "P1.4 set_label NULL"
str_p1_4_clrinfo:       .asciz "P1.4 get_info cleared rc"
str_p1_4_clrlbl:        .asciz "P1.4 label cleared"

/* --- Phase 2 Assertion Labels --- */
str_p2_1_open_root:     .asciz "P2.1 open_root"
str_p2_1_create:        .asciz "P2.1 create stream.bin"
str_p2_1_tell_rc:       .asciz "P2.1 tell rc"
str_p2_1_tell_cur:      .asciz "P2.1 tell cursor 0"
str_p2_1_stat_rc:       .asciz "P2.1 stat rc"
str_p2_1_stat_sz:       .asciz "P2.1 stat size 0"
str_p2_1_stat_blk:      .asciz "P2.1 stat blocks 1"
str_p2_1_read_eof:      .asciz "P2.1 read empty EOF"
str_p2_2_wr495:         .asciz "P2.2 write 495"
str_p2_2_st495_rc:      .asciz "P2.2 stat(495) rc"
str_p2_2_st495_sz:      .asciz "P2.2 stat(495) size"
str_p2_2_st495_blk:     .asciz "P2.2 stat(495) blocks"
str_p2_2_tl495_rc:      .asciz "P2.2 tell(495) rc"
str_p2_2_tl495_cur:     .asciz "P2.2 tell(495) cursor"
str_p2_2_wr496:         .asciz "P2.2 write +1 (496)"
str_p2_2_st496_rc:      .asciz "P2.2 stat(496) rc"
str_p2_2_st496_sz:      .asciz "P2.2 stat(496) size"
str_p2_2_st496_blk:     .asciz "P2.2 stat(496) blocks"
str_p2_2_wr497:         .asciz "P2.2 write +1 (497)"
str_p2_2_st497_rc:      .asciz "P2.2 stat(497) rc"
str_p2_2_st497_sz:      .asciz "P2.2 stat(497) size"
str_p2_2_st497_blk:     .asciz "P2.2 stat(497) blocks"
str_p2_3_wr1500:        .asciz "P2.3 write 1003 (1500)"
str_p2_3_st1500_rc:     .asciz "P2.3 stat(1500) rc"
str_p2_3_st1500_sz:     .asciz "P2.3 stat(1500) size"
str_p2_3_st1500_blk:    .asciz "P2.3 stat(1500) blocks"
str_p2_3_seek0_rc:      .asciz "P2.3 seek(0) rc"
str_p2_3_seek0_cur:     .asciz "P2.3 seek(0) cursor"
str_p2_3_read_chunk:    .asciz "P2.3 odd-stride read len"
str_p2_3_read_eof:      .asciz "P2.3 trailing read EOF"
str_p2_3_data:          .asciz "P2.3 data verify p(i)"
str_p2_4_seek490_rc:    .asciz "P2.4 seek(490) rc"
str_p2_4_seek490_cur:   .asciz "P2.4 seek(490) cursor"
str_p2_4_wr20:          .asciz "P2.4 overwrite 20"
str_p2_4_st_rc:         .asciz "P2.4 stat rc"
str_p2_4_st_sz:         .asciz "P2.4 stat size 1500"
str_p2_4_st_blk:        .asciz "P2.4 stat blocks 4"
str_p2_4_seek480_rc:    .asciz "P2.4 seek(480) rc"
str_p2_4_seek480_cur:   .asciz "P2.4 seek(480) cursor"
str_p2_4_rd40:          .asciz "P2.4 read 40"
str_p2_4_pre:           .asciz "P2.4 verify [480..490)"
str_p2_4_mid:           .asciz "P2.4 verify [490..510)"
str_p2_4_post:          .asciz "P2.4 verify [510..520)"
str_p2_5_set496_rc:     .asciz "P2.5 SEEK_SET(496) rc"
str_p2_5_set496_cur:    .asciz "P2.5 SEEK_SET(496) cur"
str_p2_5_curm1_rc:      .asciz "P2.5 SEEK_CUR(-1) rc"
str_p2_5_curm1_cur:     .asciz "P2.5 SEEK_CUR(-1) cur"
str_p2_5_endm10_rc:     .asciz "P2.5 SEEK_END(-10) rc"
str_p2_5_endm10_cur:    .asciz "P2.5 SEEK_END(-10) cur"
str_p2_5_end0_rc:       .asciz "P2.5 SEEK_END(0) rc"
str_p2_5_end0_cur:      .asciz "P2.5 SEEK_END(0) cur"
str_p2_5_cl_setm1_rc:   .asciz "P2.5 clamp SET(-1) rc"
str_p2_5_cl_setm1_cur:  .asciz "P2.5 clamp SET(-1) cur"
str_p2_5_cl_setm1_tl:   .asciz "P2.5 clamp SET(-1) tell"
str_p2_5_cl_curm_rc:    .asciz "P2.5 clamp CUR(-99999) rc"
str_p2_5_cl_curm_cur:   .asciz "P2.5 clamp CUR(-99999) cur"
str_p2_5_cl_curm_tl:    .asciz "P2.5 clamp CUR(-99999) tell"
str_p2_5_cl_setp_rc:    .asciz "P2.5 clamp SET(99999) rc"
str_p2_5_cl_setp_cur:   .asciz "P2.5 clamp SET(99999) cur"
str_p2_5_cl_setp_tl:    .asciz "P2.5 clamp SET(99999) tell"
str_p2_5_cl_endp_rc:    .asciz "P2.5 clamp END(+5) rc"
str_p2_5_cl_endp_cur:   .asciz "P2.5 clamp END(+5) cur"
str_p2_5_cl_endp_tl:    .asciz "P2.5 clamp END(+5) tell"
str_p2_6_base_rc:       .asciz "P2.6 stat_space base rc"
str_p2_6_base_free:     .asciz "P2.6 base free_list 0"
str_p2_6_sk500:         .asciz "P2.6 seek(500)"
str_p2_6_tr500:         .asciz "P2.6 truncate(500)"
str_p2_6_st500_rc:      .asciz "P2.6 stat(500) rc"
str_p2_6_st500_sz:      .asciz "P2.6 stat(500) size"
str_p2_6_st500_blk:     .asciz "P2.6 stat(500) blocks"
str_p2_6_sp500_rc:      .asciz "P2.6 space(500) rc"
str_p2_6_sp500_unch:    .asciz "P2.6 space(500) unchained"
str_p2_6_sp500_free:    .asciz "P2.6 space(500) free_list"
str_p2_6_sk0:           .asciz "P2.6 seek(0)"
str_p2_6_tr0:           .asciz "P2.6 truncate(0)"
str_p2_6_st0_rc:        .asciz "P2.6 stat(0) rc"
str_p2_6_st0_sz:        .asciz "P2.6 stat(0) size"
str_p2_6_st0_blk:       .asciz "P2.6 stat(0) blocks"
str_p2_6_sp0_rc:        .asciz "P2.6 space(0) rc"
str_p2_6_sp0_unch:      .asciz "P2.6 space(0) unchained"
str_p2_6_sp0_free:      .asciz "P2.6 space(0) free_list"
str_p2_6_wr1000:        .asciz "P2.6 write 1000"
str_p2_6_sp1k_rc:       .asciz "P2.6 space(1k) rc"
str_p2_6_sp1k_unch:     .asciz "P2.6 space(1k) unchained"
str_p2_6_sp1k_free:     .asciz "P2.6 space(1k) free_list"

/* --- Phase 3 Assertion Labels --- */
str_p3_1_create:        .asciz "P3.1 create file"
str_p3_1_write:         .asciz "P3.1 write 4B tag"
str_p3_2_rewind:        .asciz "P3.2 dir_rewind"
str_p3_2_read_rc:       .asciz "P3.2 dir_read rc"
str_p3_2_flags:         .asciz "P3.2 entry flags"
str_p3_2_type:          .asciz "P3.2 entry file_type"
str_p3_2_open_lba:      .asciz "P3.2 file_open_lba"
str_p3_2_stream_st:     .asciz "P3.2 stream.bin stat"
str_p3_2_stream_sz:     .asciz "P3.2 stream.bin size"
str_p3_2_unknown:       .asciz "P3.2 unknown dir entry"
str_p3_2_tag_rd:        .asciz "P3.2 read 4B tag"
str_p3_2_tag_val:       .asciz "P3.2 verify 4B tag"
str_p3_2_count:         .asciz "P3.2 active entry count"
str_p3_2_stream_cnt:    .asciz "P3.2 stream.bin seen"
str_p3_2_seen_mask:     .asciz "P3.2 all 11 files seen"
str_p3_3_dup:           .asciz "P3.3 duplicate name"
str_p3_3_empty:         .asciz "P3.3 empty name"
str_p3_3_slash:         .asciz "P3.3 slash in name"
str_p3_3_ctrl:          .asciz "P3.3 ctrl char in name"
str_p3_3_len48:         .asciz "P3.3 48-char name"
str_p3_4_st_before:     .asciz "P3.4 dir stat before"
str_p3_4_del_f3:        .asciz "P3.4 delete f3"
str_p3_4_del_f6:        .asciz "P3.4 delete f6 (straddle)"
str_p3_4_rewind:        .asciz "P3.4 dir_rewind"
str_p3_4_read:          .asciz "P3.4 dir_read"
str_p3_4_tomb_f3:       .asciz "P3.4 tombstone f3 leaked"
str_p3_4_tomb_f6:       .asciz "P3.4 tombstone f6 leaked"
str_p3_4_count:         .asciz "P3.4 post-delete count"
str_p3_4_cr1:           .asciz "P3.4 create reuse1"
str_p3_4_cr2:           .asciz "P3.4 create reuse2"
str_p3_4_st_after:      .asciz "P3.4 dir stat after"
str_p3_4_reuse_sz:      .asciz "P3.4 tombstone slot reuse"
str_p3_5_ren_exists:    .asciz "P3.5 rename onto existing"
str_p3_5_ren_missing:   .asciz "P3.5 rename missing"
str_p3_5_ren_same:      .asciz "P3.5 rename same name"
str_p3_5_ren_ok:        .asciz "P3.5 rename f0->f0_renamed"
str_p3_5_old_gone:      .asciz "P3.5 old f0 not found"
str_p3_5_new_open:      .asciz "P3.5 open f0_renamed"
str_p3_5_new_rd:        .asciz "P3.5 read f0_renamed tag"
str_p3_5_new_tag:       .asciz "P3.5 f0_renamed tag match"
str_p3_5_set_type:      .asciz "P3.5 set_type TEXT"
str_p3_5_type_open:     .asciz "P3.5 open after set_type"
str_p3_5_type_val:      .asciz "P3.5 file_type == TEXT"

/* --- Phase 4 Assertion Labels --- */
str_p4_0_stat:          .asciz "P4.0 stat_space before"
str_p4_1_create:        .asciz "P4.1 create subdir sub"
str_p4_1_open:          .asciz "P4.1 open subdir sub"
str_p4_1_flags:         .asciz "P4.1 sub flags"
str_p4_1_type:          .asciz "P4.1 sub file_type"
str_p4_2_empty:         .asciz "P4.2 empty subdir read"
str_p4_3_cr_hello:      .asciz "P4.3 create hello.txt"
str_p4_3_wr_hello:      .asciz "P4.3 write hello world"
str_p4_3_cr_deep:       .asciz "P4.3 create subdir deep"
str_p4_3_stat:          .asciz "P4.3 stat_space mid"
str_p4_4_not_empty:     .asciz "P4.4 delete non-empty sub"
str_p4_5_del_deep:      .asciz "P4.5 delete deep"
str_p4_5_del_hello:     .asciz "P4.5 delete hello.txt"
str_p4_5_del_sub:       .asciz "P4.5 delete sub"
str_p4_6_stat:          .asciz "P4.6 stat_space after"
str_p4_6_tot_free:      .asciz "P4.6 total_free restored"
str_p4_6_free_list:     .asciz "P4.6 free_list +3 blocks"

/* --- Phase 5 Assertion Labels --- */
str_p5_1_fmt:           .asciz "P5.1 format 2055 sectors"
str_p5_1_root:          .asciz "P5.1 open_root"
str_p5_1_stat:          .asciz "P5.1 stat_space"
str_p5_1_free5:         .asciz "P5.1 5 free blocks"
str_p5_2_cr_a:          .asciz "P5.2 create a"
str_p5_2_cr_b:          .asciz "P5.2 create b"
str_p5_2_wr_a:          .asciz "P5.2 write 4*496 to a"
str_p5_3_stat:          .asciz "P5.3 stat_space"
str_p5_3_free0:         .asciz "P5.3 0 free blocks"
str_p5_4_wr_nospc:      .asciz "P5.4 write +1 NO_SPACE"
str_p5_5_cr_nospc:      .asciz "P5.5 create c NO_SPACE"
str_p5_5_stat:          .asciz "P5.5 stat_space"
str_p5_5_noleak:        .asciz "P5.5 no block leak"
str_p5_6_del_b:         .asciz "P5.6 delete b"
str_p5_6_stat1:         .asciz "P5.6 stat_space after del"
str_p5_6_tot1:          .asciz "P5.6 total_free == 1"
str_p5_6_fl1:           .asciz "P5.6 free_list == 1"
str_p5_6_cr_c:          .asciz "P5.6 create c"
str_p5_6_stat0:         .asciz "P5.6 stat_space after c"
str_p5_6_tot0:          .asciz "P5.6 total_free == 0"

/* --- Phase 6 Assertion Labels --- */
str_p6_disk_open_null:  .asciz "P6 disk_open(NULL)"
str_p6_disk_open_unal:  .asciz "P6 disk_open(+1)"
str_p6_disk_open_lba0:  .asciz "P6 disk_open(lba=0)"
str_p6_disk_fmt_null:   .asciz "P6 disk_format(NULL)"
str_p6_disk_fmt_unal:   .asciz "P6 disk_format(+1)"
str_p6_disk_fmt_lba0:   .asciz "P6 disk_format(lba=0)"
str_p6_disk_fmt_cnt1:   .asciz "P6 disk_format(cnt=1)"
str_p6_disk_flg_null:   .asciz "P6 disk_set_flags(NULL)"
str_p6_disk_flg_unal:   .asciz "P6 disk_set_flags(+1)"
str_p6_disk_flg_rsvd:   .asciz "P6 disk_set_flags(rsvd)"
str_p6_disk_info_null:  .asciz "P6 disk_get_info(NULL)"
str_p6_disk_info_unal:  .asciz "P6 disk_get_info(+1)"
str_p6_disk_lbl_null:   .asciz "P6 disk_set_label(NULL)"
str_p6_disk_lbl_unal:   .asciz "P6 disk_set_label(+1)"
str_p6_disk_stat_null:  .asciz "P6 disk_stat_space(NULL)"
str_p6_disk_stat_unal:  .asciz "P6 disk_stat_space(+1)"
str_p6_froot_dnull:     .asciz "P6 open_root(d=NULL)"
str_p6_froot_fnull:     .asciz "P6 open_root(f=NULL)"
str_p6_froot_dunal:     .asciz "P6 open_root(d=+1)"
str_p6_froot_funal:     .asciz "P6 open_root(f=+1)"
str_p6_flba_dnull:      .asciz "P6 open_lba(d=NULL)"
str_p6_flba_fnull:      .asciz "P6 open_lba(f=NULL)"
str_p6_flba_dunal:      .asciz "P6 open_lba(d=+1)"
str_p6_flba_funal:      .asciz "P6 open_lba(f=+1)"
str_p6_fread_null:      .asciz "P6 file_read(NULL)"
str_p6_fread_unal:      .asciz "P6 file_read(+1)"
str_p6_fwrite_null:     .asciz "P6 file_write(NULL)"
str_p6_fwrite_unal:     .asciz "P6 file_write(+1)"
str_p6_fseek_null:      .asciz "P6 file_seek(NULL)"
str_p6_fseek_unal:      .asciz "P6 file_seek(+1)"
str_p6_ftell_null:      .asciz "P6 file_tell(NULL)"
str_p6_ftell_unal:      .asciz "P6 file_tell(+1)"
str_p6_fstat_null:      .asciz "P6 file_stat(NULL)"
str_p6_fstat_unal:      .asciz "P6 file_stat(+1)"
str_p6_ftrunc_null:     .asciz "P6 file_truncate(NULL)"
str_p6_ftrunc_unal:     .asciz "P6 file_truncate(+1)"
str_p6_drew_null:       .asciz "P6 dir_rewind(NULL)"
str_p6_drew_unal:       .asciz "P6 dir_rewind(+1)"
str_p6_drd_null:        .asciz "P6 dir_read(NULL)"
str_p6_drd_unal:        .asciz "P6 dir_read(+1)"
str_p6_dopen_dnull:     .asciz "P6 dir_open(d=NULL)"
str_p6_dopen_dunal:     .asciz "P6 dir_open(d=+1)"
str_p6_dopen_fnull:     .asciz "P6 dir_open(f=NULL)"
str_p6_dopen_funal:     .asciz "P6 dir_open(f=+1)"
str_p6_dcr_dnull:       .asciz "P6 dir_create(d=NULL)"
str_p6_dcr_dunal:       .asciz "P6 dir_create(d=+1)"
str_p6_dcr_funal:       .asciz "P6 dir_create(f=+1)"
str_p6_ddel_null:       .asciz "P6 dir_delete(NULL)"
str_p6_ddel_unal:       .asciz "P6 dir_delete(+1)"
str_p6_dren_null:       .asciz "P6 dir_rename(NULL)"
str_p6_dren_unal:       .asciz "P6 dir_rename(+1)"
str_p6_dtype_null:      .asciz "P6 dir_set_type(NULL)"
str_p6_dtype_unal:      .asciz "P6 dir_set_type(+1)"
str_p6_seek_whence:     .asciz "P6 file_seek(whence=3)"
str_p6_read_neglen:     .asciz "P6 file_read(len<0)"
str_p6_read_nullbuf:    .asciz "P6 file_read(buf=NULL)"
str_p6_write_neglen:    .asciz "P6 file_write(len<0)"
str_p6_write_nullbuf:   .asciz "P6 file_write(buf=NULL)"
str_p6_create_rsvd:     .asciz "P6 dir_create(rsvd flag)"
str_p6_log_range:       .asciz "P6 set_log_level(4)"

/* --- Phase 9 Assertion Labels --- */
str_p9_1_fmt1:          .asciz "P9.1 format vol1"
str_p9_1_root1:         .asciz "P9.1 open_root vol1"
str_p9_1_cr_v1:         .asciz "P9.1 create v1.txt"
str_p9_1_wr_v1:         .asciz "P9.1 write v1.txt"
str_p9_1_fmt2:          .asciz "P9.1 format vol2"
str_p9_1_info2_rc:      .asciz "P9.1 vol2 get_info rc"
str_p9_1_info2_cnt:     .asciz "P9.1 vol2 sector_count"
str_p9_1_info2_root:    .asciz "P9.1 vol2 root_dir_lba"
str_p9_1_info2_flg:     .asciz "P9.1 vol2 flags"
str_p9_2_root2:         .asciz "P9.2 open_root vol2"
str_p9_2_cr_v2:         .asciz "P9.2 create v2.txt"
str_p9_2_wr_full:       .asciz "P9.2 fill vol2"
str_p9_2_stat:          .asciz "P9.2 vol2 stat_space"
str_p9_2_free0:         .asciz "P9.2 vol2 0 free"
str_p9_2_nospc:         .asciz "P9.2 vol2 NO_SPACE"
str_p9_3_sw_v2:         .asciz "P9.3 switch disk_a->vol2"
str_p9_3_v2_info:       .asciz "P9.3 vol2 info"
str_p9_3_v2_cnt:        .asciz "P9.3 vol2 sector_count"
str_p9_3_v2_lbl:        .asciz "P9.3 vol2 label"
str_p9_3_v2_root:       .asciz "P9.3 vol2 root"
str_p9_3_v2_nov1:       .asciz "P9.3 v1.txt absent on vol2"
str_p9_3_v2_open:       .asciz "P9.3 open v2.txt"
str_p9_3_v2_stat:       .asciz "P9.3 stat v2.txt"
str_p9_3_v2_sz:         .asciz "P9.3 v2.txt size"
str_p9_3_sw_v1:         .asciz "P9.3 switch disk_a->vol1"
str_p9_3_v1_info:       .asciz "P9.3 vol1 info"
str_p9_3_v1_cnt:        .asciz "P9.3 vol1 sector_count"
str_p9_3_v1_lbl:        .asciz "P9.3 vol1 label"
str_p9_3_v1_root:       .asciz "P9.3 vol1 root"
str_p9_3_v1_open:       .asciz "P9.3 open v1.txt"
str_p9_3_v1_rd:         .asciz "P9.3 read v1.txt"
str_p9_3_v1_cmp:        .asciz "P9.3 verify v1.txt"
str_p9_4_seal:          .asciz "P9.4 set_flags READONLY"
str_p9_4_flg_rc:        .asciz "P9.4 get_info rc"
str_p9_4_flg_val:       .asciz "P9.4 flags == READONLY"
str_p9_4_reopen:        .asciz "P9.4 reopen vol1"
str_p9_4_reflg_rc:      .asciz "P9.4 reopen get_info rc"
str_p9_4_reflg_val:     .asciz "P9.4 reopen flags == RO"
str_p9_4_ro_root:       .asciz "P9.4 RO open_root"
str_p9_4_ro_open:       .asciz "P9.4 RO dir_open"
str_p9_4_ro_rd:         .asciz "P9.4 RO file_read"
str_p9_4_ro_cmp:        .asciz "P9.4 RO verify data"
str_p9_4_ro_lbl:        .asciz "P9.4 RO set_label"
str_p9_4_ro_flg:        .asciz "P9.4 RO set_flags"
str_p9_4_ro_wr:         .asciz "P9.4 RO file_write"
str_p9_4_ro_wr0:        .asciz "P9.4 RO file_write(0)"
str_p9_4_ro_trunc:      .asciz "P9.4 RO file_truncate"
str_p9_4_ro_cr:         .asciz "P9.4 RO dir_create"
str_p9_4_ro_del:        .asciz "P9.4 RO dir_delete"
str_p9_4_ro_ren:        .asciz "P9.4 RO dir_rename"
str_p9_4_ro_type:       .asciz "P9.4 RO dir_set_type"


/* ============================================================================
 * Uninitialized Test Buffers (`.bss`, zeroed at startup)
 * ============================================================================ */
.section .bss

.balign 4
.global disk_a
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
