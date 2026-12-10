/*
 * ============================================================================
 * OasisFS (`OAFS`) Hardware Integration Test Suite — Tier 2 (`oafs_sd_test`)
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Destructive SD hardware integration tests for `oasis32_oafs` (`lib/oafs/`),
 * including end-to-end `oasis32_path` + `oasis32_oafs` traversal (A.6).
 *
 * Precondition:
 *   - Caller (`disks/test_suite/main.S`) has initialized the SD card and
 *     verified the LBA-0 self-boot safety signature.
 *
 * Reference: disks/test_suite/README.md, docs/helpfiles/oafs-api.txt
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs.h"
#include "path.h"
#include "test_harness.h"

#define OAFS_TEST_SUPER_LBA     2048
#define OAFS_TEST_ROOT_LBA      2049
#define OAFS_TEST_FIRST_FREE    2050
#define OAFS_TEST_VOL2_LBA      2064
#define OAFS_TEST_BLOCK_DATA    OAFS_BLOCK_DATA_SIZE
#define OAFS_TEST_DIR_ENTRY_SZ  OAFS_ENTRY_SIZE
#define OAFS_TEST_TAG_BASE      0xCAFE0000


/* ============================================================================
 * Public Entry Point: test_oafs_sd()
 *   Enables error-level OAFS serial logging and runs all Tier 2 SD phases.
 * ============================================================================ */
.section .text

.global test_oafs_sd
.type   test_oafs_sd, @function
test_oafs_sd:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* Enable error-level serial logging from `oasis32_oafs` */
    li      a0, OAFS_LOG_ERROR
    TEST_CALL oafs_set_log_level
    beqz    a0, .Lrun_sd_phases
    mv      a1, a0
    la      a0, str_err_log_level
    li      a2, ERR_OK
    j       test_fail

.Lrun_sd_phases:
    la      a0, tbl_oafs_canaries
    call    test_canary_init_table

    call    test_phase1_volume
    la      a0, tbl_oafs_canaries
    call    test_canary_check_table

    call    test_phase2_file_io
    la      a0, tbl_oafs_canaries
    call    test_canary_check_table

    call    test_phase3_directory
    la      a0, tbl_oafs_canaries
    call    test_canary_check_table

    call    test_phase4_subdirs
    la      a0, tbl_oafs_canaries
    call    test_canary_check_table

    call    test_phase5_no_space
    la      a0, tbl_oafs_canaries
    call    test_canary_check_table

    call    test_phase6_invalid_args
    la      a0, tbl_oafs_canaries
    call    test_canary_check_table

    call    test_phase7_path_oafs
    la      a0, tbl_oafs_canaries
    call    test_canary_check_table

    call    test_phase9_multi_vol_ro
    la      a0, tbl_oafs_canaries
    call    test_canary_check_table

    call    test_phase10_dir_move
    la      a0, tbl_oafs_canaries
    call    test_canary_check_table

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_oafs_sd, . - test_oafs_sd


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
    li      a1, DISK_SECTOR_SIZE
    call    test_memzero

    li      a0, OAFS_TEST_SUPER_LBA
    la      a1, scratch_sector
    li      a7, BIOS_DISK_WRITE
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_1_wr2048

    li      a0, OAFS_TEST_ROOT_LBA
    la      a1, scratch_sector
    li      a7, BIOS_DISK_WRITE
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_1_wr2049

    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NOT_OAFS, str_p1_1_open_unfmt

    /* 1.2 Format (remainder of card) & metadata inspection */
    li      a7, BIOS_DISK_CAPACITY
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_2_cap
    li      t0, OAFS_TEST_SUPER_LBA
    sub     s0, a1, t0                          /* s0 = expected sector_count */

    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 0                               /* 0 = remainder of card */
    la      a3, str_vol_label_1
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_2_fmt

    la      a0, label_buf
    li      a1, OAFS_LABEL_BUF_SIZE
    call    test_memzero

    la      a0, disk_a
    la      a1, label_buf
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_2_info_rc
    TEST_ASSERT_EQ     a1, s0, str_p1_2_info_total
    TEST_ASSERT_EQ_IMM a2, OAFS_TEST_ROOT_LBA, str_p1_2_info_root
    TEST_ASSERT_EQ_IMM a3, 0, str_p1_2_info_free
    TEST_ASSERT_EQ_IMM a4, OAFS_TEST_FIRST_FREE, str_p1_2_info_unch
    TEST_ASSERT_EQ_IMM a5, 0, str_p1_2_info_flags

    la      a0, label_buf
    la      a1, str_vol_label_1
    la      a2, str_p1_2_info_lbl
    call    test_assert_streq

    addi    s1, s0, -2                          /* s1 = sector_count - 2 */

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_2_stat_rc
    TEST_ASSERT_EQ     a1, s1, str_p1_2_stat_tot
    TEST_ASSERT_EQ     a2, s1, str_p1_2_stat_unch
    TEST_ASSERT_EQ_IMM a3, 0, str_p1_2_stat_free

    /* 1.3 Persistence across fresh context (`disk_b`) */
    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero

    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_3_open

    la      a0, label_buf
    li      a1, OAFS_LABEL_BUF_SIZE
    call    test_memzero

    la      a0, disk_b
    la      a1, label_buf
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_3_info_rc
    TEST_ASSERT_EQ     a1, s0, str_p1_3_info_total
    TEST_ASSERT_EQ_IMM a2, OAFS_TEST_ROOT_LBA, str_p1_3_info_root
    TEST_ASSERT_EQ_IMM a3, 0, str_p1_3_info_free
    TEST_ASSERT_EQ_IMM a4, OAFS_TEST_FIRST_FREE, str_p1_3_info_unch
    TEST_ASSERT_EQ_IMM a5, 0, str_p1_3_info_flags

    la      a0, label_buf
    la      a1, str_vol_label_1
    la      a2, str_p1_3_info_lbl
    call    test_assert_streq

    /* 1.4 Label updates & validation */
    la      a0, disk_a
    la      a1, str_lbl_bad_ctrl
    TEST_CALL oafs_disk_set_label
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p1_4_bad_ctrl

    la      a0, disk_a
    la      a1, str_lbl_bad_hi
    TEST_CALL oafs_disk_set_label
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p1_4_bad_hi

    la      a0, disk_a
    la      a1, str_lbl_bad_32
    TEST_CALL oafs_disk_set_label
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p1_4_bad_32

    /* Confirm previous label unchanged */
    la      a0, label_buf
    li      a1, OAFS_LABEL_BUF_SIZE
    call    test_memzero

    la      a0, disk_a
    la      a1, label_buf
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_unch_rc
    la      a0, label_buf
    la      a1, str_vol_label_1
    la      a2, str_p1_4_unch_lbl
    call    test_assert_streq

    /* Update label to "RENAMED_VOL" and verify persistence via disk_b */
    la      a0, disk_a
    la      a1, str_vol_label_2
    TEST_CALL oafs_disk_set_label
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_rename

    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero

    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_reopen

    la      a0, label_buf
    li      a1, OAFS_LABEL_BUF_SIZE
    call    test_memzero

    la      a0, disk_b
    la      a1, label_buf
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_reinfo
    la      a0, label_buf
    la      a1, str_vol_label_2
    la      a2, str_p1_4_relbl
    call    test_assert_streq

    /* Exact 31-char OAFS_LABEL_MAX_LEN label succeeds and persists */
    la      a0, disk_a
    la      a1, str_lbl_ok_31
    TEST_CALL oafs_disk_set_label
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_lbl31_set

    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero
    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_lbl31_open

    la      a0, label_buf
    li      a1, OAFS_LABEL_BUF_SIZE
    call    test_memzero
    la      a0, disk_b
    la      a1, label_buf
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_lbl31_info
    la      a0, label_buf
    la      a1, str_lbl_ok_31
    la      a2, str_p1_4_lbl31_str
    call    test_assert_streq

    /* Clear label with NULL (0) and verify empty string */
    la      a0, disk_a
    li      a1, 0
    TEST_CALL oafs_disk_set_label
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_clear

    la      a0, disk_a
    la      a1, label_buf
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p1_4_clrinfo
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
    sw      s2, 0(sp)                           /* stream.bin head_lba */

    /* 2.1 Empty file baseline */
    la      a0, disk_a
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_1_open_root

    la      a0, root_file
    la      a1, file_a
    la      a2, str_name_stream
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_1_create

    la      a0, file_a
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_1_tell_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_1_tell_cur
    mv      s2, a2                              /* s2 = stream.bin head_lba */

    /* Half-ring check (1-block): raw head.prev_lba == head_lba */
    mv      a0, s2
    la      a1, scratch_sector
    li      a7, BIOS_DISK_READ
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_1_hr_rd
    la      t0, scratch_sector
    lw      t0, 0(t0)
    TEST_ASSERT_EQ t0, s2, str_p2_1_hr_self

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_1_stat_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_1_stat_sz
    TEST_ASSERT_EQ_IMM a2, 1, str_p2_1_stat_blk

    la      a0, file_a
    la      a1, io_buf
    li      a2, 16
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 0, str_p2_1_read_eof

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
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 495, str_p2_2_wr495

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_2_st495_rc
    TEST_ASSERT_EQ_IMM a1, 495, str_p2_2_st495_sz
    TEST_ASSERT_EQ_IMM a2, 1, str_p2_2_st495_blk

    la      a0, file_a
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_2_tl495_rc
    TEST_ASSERT_EQ_IMM a1, 495, str_p2_2_tl495_cur

    /* Write 1 byte (total 496) -> (496, 1 block) */
    la      a0, file_a
    la      a1, io_buf
    addi    a1, a1, 495
    li      a2, 1
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 1, str_p2_2_wr496

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_2_st496_rc
    TEST_ASSERT_EQ_IMM a1, 496, str_p2_2_st496_sz
    TEST_ASSERT_EQ_IMM a2, 1, str_p2_2_st496_blk

    /* Write 1 byte (total 497) -> (497, 2 blocks) */
    la      a0, file_a
    la      a1, io_buf
    addi    a1, a1, 496
    li      a2, 1
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 1, str_p2_2_wr497

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_2_st497_rc
    TEST_ASSERT_EQ_IMM a1, 497, str_p2_2_st497_sz
    TEST_ASSERT_EQ_IMM a2, 2, str_p2_2_st497_blk

    /* 2.3 Multi-block write (up to 1500 bytes -> 4 blocks) & odd-stride reads */
    la      a0, file_a
    la      a1, io_buf
    addi    a1, a1, 497
    li      a2, 1003
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 1003, str_p2_3_wr1500

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_3_st1500_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_3_st1500_sz
    TEST_ASSERT_EQ_IMM a2, 4, str_p2_3_st1500_blk

    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_3_seek0_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_3_seek0_cur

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
    TEST_CALL oafs_file_read
    lhu     t0, 0(s0)
    TEST_ASSERT_EQ a0, t0, str_p2_3_read_chunk
    add     s1, s1, t0
    addi    s0, s0, 2
    j       .Lp2_3_read_loop
.Lp2_3_read_done:

    /* Trailing read must return 0 (EOF) */
    la      a0, file_a
    mv      a1, s1
    li      a2, 16
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 0, str_p2_3_read_eof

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
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_4_seek490_rc
    TEST_ASSERT_EQ_IMM a1, 490, str_p2_4_seek490_cur

    la      a0, io_buf
    li      a1, 490
    li      a2, 20
    li      a3, 0xFF                            /* pattern q(i) = p(i) ^ 0xFF */
    call    test_fill_pattern

    la      a0, file_a
    la      a1, io_buf
    li      a2, 20
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 20, str_p2_4_wr20

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_4_st_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_4_st_sz
    TEST_ASSERT_EQ_IMM a2, 4, str_p2_4_st_blk

    la      a0, file_a
    li      a1, 480
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_4_seek480_rc
    TEST_ASSERT_EQ_IMM a1, 480, str_p2_4_seek480_cur

    la      a0, io_buf
    li      a1, 40
    call    test_memzero

    la      a0, file_a
    la      a1, io_buf
    li      a2, 40
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 40, str_p2_4_rd40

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
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_set496_rc
    TEST_ASSERT_EQ_IMM a1, 496, str_p2_5_set496_cur

    la      a0, file_a
    li      a1, -1
    li      a2, OAFS_SEEK_CUR
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_curm1_rc
    TEST_ASSERT_EQ_IMM a1, 495, str_p2_5_curm1_cur

    la      a0, file_a
    li      a1, -10
    li      a2, OAFS_SEEK_END
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_endm10_rc
    TEST_ASSERT_EQ_IMM a1, 1490, str_p2_5_endm10_cur

    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_END
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_end0_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_end0_cur

    /* Clamping: SEEK_SET(-1) -> CLAMPED, 0 */
    la      a0, file_a
    li      a1, -1
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_cl_setm1_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_5_cl_setm1_cur
    la      a0, file_a
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_5_cl_setm1_tl

    /* Clamping: SEEK_CUR(-99999) -> CLAMPED, 0 */
    la      a0, file_a
    li      a1, -99999
    li      a2, OAFS_SEEK_CUR
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_cl_curm_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_5_cl_curm_cur
    la      a0, file_a
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_5_cl_curm_tl

    /* Clamping: SEEK_SET(99999) -> CLAMPED, 1500 */
    la      a0, file_a
    li      a1, 99999
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_cl_setp_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_cl_setp_cur
    la      a0, file_a
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_cl_setp_tl

    /* Clamping: SEEK_END(+5) -> CLAMPED, 1500 */
    la      a0, file_a
    li      a1, 5
    li      a2, OAFS_SEEK_END
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_cl_endp_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_cl_endp_cur
    la      a0, file_a
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_cl_endp_tl

    /* INT32_MIN (0x80000000) & INT32_MAX (0x7FFFFFFF) across SET/CUR/END */
    la      a0, file_a
    li      a1, 0x80000000
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_imin_set_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_5_imin_set_cur

    la      a0, file_a
    li      a1, 0x7FFFFFFF
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_imax_set_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_imax_set_cur

    la      a0, file_a
    li      a1, 0x80000000
    li      a2, OAFS_SEEK_CUR
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_imin_cur_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_5_imin_cur_cur

    la      a0, file_a
    li      a1, 0x7FFFFFFF
    li      a2, OAFS_SEEK_CUR
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_imax_cur_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_imax_cur_cur

    la      a0, file_a
    li      a1, 0x80000000
    li      a2, OAFS_SEEK_END
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_imin_end_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_5_imin_end_cur

    la      a0, file_a
    li      a1, 0x7FFFFFFF
    li      a2, OAFS_SEEK_END
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_imax_end_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_imax_end_cur

    /* Zero-length read & write on writable file -> 0 bytes, size/cursor unchanged */
    la      a0, file_a
    la      a1, io_buf
    li      a2, 0
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 0, str_p2_5_rd0
    la      a0, file_a
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_rd0_tell

    la      a0, file_a
    la      a1, io_buf
    li      a2, 0
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 0, str_p2_5_wr0
    la      a0, file_a
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_wr0_tell

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_rw0_stat
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_rw0_sz

    /* Half-ring checks on 4-block file (cursor currently at EOF = 1500) */
    la      a0, file_a
    TEST_CALL oafs_file_tell
    mv      s1, a2                              /* s1 = tail_lba */
    mv      a0, s2                              /* head_lba */
    la      a1, scratch_sector
    li      a7, BIOS_DISK_READ
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_hr_rd
    la      t0, scratch_sector
    lw      t0, 0(t0)
    TEST_ASSERT_EQ t0, s1, str_p2_5_hr_tail

    /* O(1) stat & backward seek clamp from head (byte 0) and mid-file (byte 500) */
    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_hr_sk0

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_hr_st0_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_hr_st0_sz
    TEST_ASSERT_EQ_IMM a2, 4, str_p2_5_hr_st0_blk

    /* SEEK_CUR(-1) at byte 0 of multi-block file must clamp to 0 (not wrap via head.prev_lba) */
    la      a0, file_a
    li      a1, -1
    li      a2, OAFS_SEEK_CUR
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CLAMPED, str_p2_5_hr_wrap_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_5_hr_wrap_cur

    /* SEEK_END(0) from head jumps straight to 1500 */
    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_END
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_hr_end_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_hr_end_cur

    /* O(1) stat from mid-file (500) */
    la      a0, file_a
    li      a1, 500
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_hr_sk500
    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_hr_st5_rc
    TEST_ASSERT_EQ_IMM a1, 1500, str_p2_5_hr_st5_sz
    TEST_ASSERT_EQ_IMM a2, 4, str_p2_5_hr_st5_blk

    /* Partial read at EOF (10 B left, request 100 B -> returns 10) */
    la      a0, file_a
    li      a1, 1490
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_peof_sk
    la      a0, file_a
    la      a1, io_buf
    li      a2, 100
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 10, str_p2_5_peof_rd

    /* Mid-file overwrite extending past EOF (seek 1490, write 20 B -> size 1510, still 4 blocks) */
    la      a0, file_a
    li      a1, 1490
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_ext_sk
    la      a0, file_a
    la      a1, io_buf
    li      a2, 20
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 20, str_p2_5_ext_wr
    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_5_ext_st_rc
    TEST_ASSERT_EQ_IMM a1, 1510, str_p2_5_ext_st_sz
    TEST_ASSERT_EQ_IMM a2, 4, str_p2_5_ext_st_blk

    /* 2.6 Truncate & free-list recycling */
    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_base_rc
    TEST_ASSERT_EQ_IMM a3, 0, str_p2_6_base_free
    mv      s0, a2                              /* s0 = baseline unchained_blocks */

    /* Truncate to 500 -> (500, 2 blocks), free_list_blocks == 2 */
    la      a0, file_a
    li      a1, 500
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sk500

    la      a0, file_a
    TEST_CALL oafs_file_truncate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_tr500

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_st500_rc
    TEST_ASSERT_EQ_IMM a1, 500, str_p2_6_st500_sz
    TEST_ASSERT_EQ_IMM a2, 2, str_p2_6_st500_blk

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sp500_rc
    TEST_ASSERT_EQ     a2, s0, str_p2_6_sp500_unch
    TEST_ASSERT_EQ_IMM a3, 2, str_p2_6_sp500_free

    /* Half-ring check after truncate to 2 blocks: head.prev_lba == cur_lba */
    la      a0, file_a
    TEST_CALL oafs_file_tell
    mv      s1, a2
    mv      a0, s2
    la      a1, scratch_sector
    li      a7, BIOS_DISK_READ
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_hr2_rd
    la      t0, scratch_sector
    lw      t0, 0(t0)
    TEST_ASSERT_EQ t0, s1, str_p2_6_hr2_tail

    /* Truncate to 0 -> (0, 1 block), free_list_blocks == 3 */
    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sk0

    la      a0, file_a
    TEST_CALL oafs_file_truncate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_tr0

    /* Half-ring check after truncate to 1 block: head.prev_lba == head_lba (self) */
    mv      a0, s2
    la      a1, scratch_sector
    li      a7, BIOS_DISK_READ
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_hr1_rd
    la      t0, scratch_sector
    lw      t0, 0(t0)
    TEST_ASSERT_EQ t0, s2, str_p2_6_hr1_self

    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_st0_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_p2_6_st0_sz
    TEST_ASSERT_EQ_IMM a2, 1, str_p2_6_st0_blk

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sp0_rc
    TEST_ASSERT_EQ     a2, s0, str_p2_6_sp0_unch
    TEST_ASSERT_EQ_IMM a3, 3, str_p2_6_sp0_free

    /* Write 1000 bytes (needs 2 additional blocks) -> pops free list, unchained unchanged */
    la      a0, file_a
    la      a1, io_buf
    li      a2, 1000
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 1000, str_p2_6_wr1000

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p2_6_sp1k_rc
    TEST_ASSERT_EQ     a2, s0, str_p2_6_sp1k_unch
    TEST_ASSERT_EQ_IMM a3, 1, str_p2_6_sp1k_free

    la      a0, str_pass_p2
    call    test_pass

    lw      s2, 0(sp)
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
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_1_create

    li      t0, OAFS_TEST_TAG_BASE
    add     t0, t0, s1
    la      t1, io_buf
    sw      t0, 0(t1)

    la      a0, file_b
    la      a1, io_buf
    li      a2, 4
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 4, str_p3_1_write

    addi    s0, s0, 4
    addi    s1, s1, 1
    j       .Lp3_1_loop
.Lp3_1_done:

    /* 3.2 Forward iteration & in-loop oafs_file_open_lba */
    la      a0, root_file
    TEST_CALL oafs_dir_rewind
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_2_rewind

    li      s0, 0                               /* total active entries seen */
    li      s1, 0                               /* bitmask of p3_names seen */
    li      s2, 0                               /* seen "stream.bin" count */

.Lp3_2_loop:
    la      a0, root_file
    la      a1, name_buf
    TEST_CALL oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lp3_2_done
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_2_read_rc
    TEST_ASSERT_EQ_IMM a2, OAFS_FLAG_USED, str_p3_2_flags
    TEST_ASSERT_EQ_IMM a3, OAFS_TYPE_BIN, str_p3_2_type
    mv      s3, a1                              /* s3 = head_lba */
    addi    s0, s0, 1

    /* Open entry by LBA inside the iteration loop */
    la      a0, disk_a
    la      a1, file_b
    mv      a2, s3
    TEST_CALL oafs_file_open_lba
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_2_open_lba

    /* Check if this is "stream.bin" from Phase 2 */
    la      a0, name_buf
    la      a1, str_name_stream
    call    str_eq
    beqz    a0, .Lp3_2_find_in_table

    addi    s2, s2, 1
    la      a0, file_b
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_2_stream_st
    TEST_ASSERT_EQ_IMM a1, 1000, str_p3_2_stream_sz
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
    call    str_eq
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
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 4, str_p3_2_tag_rd

    la      t0, io_buf
    lw      t0, 0(t0)
    li      t1, OAFS_TEST_TAG_BASE
    add     t1, t1, s5
    TEST_ASSERT_EQ t0, t1, str_p3_2_tag_val
    j       .Lp3_2_loop

.Lp3_2_done:
    TEST_ASSERT_EQ_IMM s0, 12, str_p3_2_count
    TEST_ASSERT_EQ_IMM s2, 1, str_p3_2_stream_cnt
    TEST_ASSERT_EQ_IMM s1, 0x7FF, str_p3_2_seen_mask

    /* 3.3 Name & duplicate validation */
    la      a0, root_file
    li      a1, 0
    la      a2, str_f0
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_EXISTS, str_p3_3_dup

    la      a0, root_file
    li      a1, 0
    la      a2, str_empty
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p3_3_empty

    la      a0, root_file
    li      a1, 0
    la      a2, str_name_bad_slash
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p3_3_slash

    la      a0, root_file
    li      a1, 0
    la      a2, str_name_bad_ctrl
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p3_3_ctrl

    la      a0, root_file
    li      a1, 0
    la      a2, str_name_bad_48
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p3_3_len48

    /* 3.4 Tombstone hiding & slot reuse */
    la      a0, root_file
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_st_before
    mv      s0, a1                              /* s0 = dir_size_before (768) */

    /* Delete f3 and f6 (f6 is entry #7 straddling byte 496) */
    la      a0, root_file
    la      a1, str_f3
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_del_f3

    la      a0, root_file
    la      a1, str_f6
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_del_f6

    /* Rewind and iterate: verify tombstones hidden and count == 10 */
    la      a0, root_file
    TEST_CALL oafs_dir_rewind
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_rewind

    li      s1, 0
.Lp3_4_loop:
    la      a0, root_file
    la      a1, name_buf
    TEST_CALL oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lp3_4_done
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_read

    la      a0, name_buf
    la      a1, str_f3
    call    str_eq
    TEST_ASSERT_EQ_IMM a0, 0, str_p3_4_tomb_f3

    la      a0, name_buf
    la      a1, str_f6
    call    str_eq
    TEST_ASSERT_EQ_IMM a0, 0, str_p3_4_tomb_f6

    addi    s1, s1, 1
    j       .Lp3_4_loop
.Lp3_4_done:
    TEST_ASSERT_EQ_IMM s1, 10, str_p3_4_count

    /* Create 2 new files -> must reuse tombstone slots (dir size unchanged) */
    la      a0, root_file
    li      a1, 0
    la      a2, str_reuse1
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_cr1

    la      a0, root_file
    li      a1, 0
    la      a2, str_reuse2
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_cr2

    la      a0, root_file
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_st_after
    TEST_ASSERT_EQ     a1, s0, str_p3_4_reuse_sz

    /* Verify reuse1 and reuse2 are actually readable/openable */
    la      a0, root_file
    la      a1, file_b
    la      a2, str_reuse1
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_open_r1
    la      a0, root_file
    la      a1, file_b
    la      a2, str_reuse2
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_4_open_r2

    /* 3.5 rename & set_type */
    la      a0, root_file
    la      a1, str_f0
    la      a2, str_f1
    TEST_CALL oafs_dir_rename
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_EXISTS, str_p3_5_ren_exists

    la      a0, root_file
    la      a1, str_missing
    la      a2, str_f0_renamed
    TEST_CALL oafs_dir_rename
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p3_5_ren_missing

    la      a0, root_file
    la      a1, str_f0
    la      a2, str_f0
    TEST_CALL oafs_dir_rename
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_ren_same

    la      a0, root_file
    la      a1, str_f0
    la      a2, str_f0_renamed
    TEST_CALL oafs_dir_rename
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_ren_ok

    la      a0, root_file
    la      a1, file_b
    la      a2, str_f0
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p3_5_old_gone

    la      a0, root_file
    la      a1, file_b
    la      a2, str_f0_renamed
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_new_open

    la      a0, file_b
    la      a1, io_buf
    li      a2, 4
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 4, str_p3_5_new_rd

    la      t0, io_buf
    lw      t0, 0(t0)
    TEST_ASSERT_EQ_IMM t0, OAFS_TEST_TAG_BASE, str_p3_5_new_tag

    la      a0, root_file
    la      a1, str_f0_renamed
    li      a2, OAFS_TYPE_TEXT
    TEST_CALL oafs_dir_set_type
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_set_type

    la      a0, root_file
    la      a1, file_b
    la      a2, str_f0_renamed
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p3_5_type_open
    TEST_ASSERT_EQ_IMM a2, OAFS_TYPE_TEXT, str_p3_5_type_val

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
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_0_stat
    mv      s0, a1                              /* s0 = total_free_before */

    /* 4.1 Create subdirectory "sub" and open it */
    la      a0, root_file
    la      a1, sub_file
    la      a2, str_sub
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_1_create

    la      a0, root_file
    la      a1, sub_file
    la      a2, str_sub
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_1_open
    TEST_ASSERT_EQ_IMM a1, (OAFS_FLAG_USED | OAFS_FLAG_DIR), str_p4_1_flags
    TEST_ASSERT_EQ_IMM a2, OAFS_TYPE_NONE, str_p4_1_type

    /* 4.2 Empty subdirectory read -> NOT_FOUND */
    la      a0, sub_file
    li      a1, 0
    TEST_CALL oafs_dir_read
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p4_2_empty

    /* 4.3 Create "hello.txt" (write "hello world") & nested subdir "deep" */
    la      a0, sub_file
    la      a1, file_a
    la      a2, str_hello_txt
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_3_cr_hello

    la      a0, file_a
    la      a1, str_hello_world
    li      a2, 11
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 11, str_p4_3_wr_hello

    la      a0, sub_file
    li      a1, 0
    la      a2, str_deep
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_3_cr_deep

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_3_stat
    mv      s1, a3                              /* s1 = free_list_after_create */

    /* 4.4 Deleting non-empty "sub" -> OAFS_ERR_NOT_EMPTY */
    la      a0, root_file
    la      a1, str_sub
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NOT_EMPTY, str_p4_4_not_empty

    /* 4.5 Delete "deep", "hello.txt", then "sub" */
    la      a0, sub_file
    la      a1, str_deep
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_5_del_deep

    la      a0, sub_file
    la      a1, str_hello_txt
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_5_del_hello

    la      a0, root_file
    la      a1, str_sub
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_5_del_sub

    /* 4.6 Verify all 3 blocks returned to free_list_blocks */
    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p4_6_stat
    TEST_ASSERT_EQ     a1, s0, str_p4_6_tot_free
    addi    t0, s1, 3
    TEST_ASSERT_EQ     a3, t0, str_p4_6_free_list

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
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_1_fmt

    la      a0, disk_a
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_1_root

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_1_stat
    TEST_ASSERT_EQ_IMM a1, 5, str_p5_1_free5

    /* 5.2 Create "a" and "b" (2 blocks -> 3 free), grow "a" to 4*496 = 1984 B */
    la      a0, root_file
    la      a1, file_a
    la      a2, str_a
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_2_cr_a

    la      a0, root_file
    la      a1, file_b
    la      a2, str_b
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_2_cr_b

    /* Write 4 * 496 = 1984 bytes into "a" (fills initial block + 3 new blocks) */
    la      a0, file_a
    la      a1, io_buf
    li      a2, (4 * OAFS_TEST_BLOCK_DATA)
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, (4 * OAFS_TEST_BLOCK_DATA), str_p5_2_wr_a

    /* 5.3 Assert total_free_blocks == 0 */
    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_3_stat
    TEST_ASSERT_EQ_IMM a1, 0, str_p5_3_free0

    /* 5.4 Attempt to write 1 more byte to "a" -> OAFS_ERR_NO_SPACE */
    la      a0, file_a
    la      a1, io_buf
    li      a2, 1
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NO_SPACE, str_p5_4_wr_nospc

    /* 5.5 Attempt to create "c" -> OAFS_ERR_NO_SPACE (no block leak) */
    la      a0, root_file
    li      a1, 0
    la      a2, str_c
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NO_SPACE, str_p5_5_cr_nospc

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_5_stat
    TEST_ASSERT_EQ_IMM a1, 0, str_p5_5_noleak

    /* 5.6 Delete "b" -> free_list_blocks == 1, then create "c" -> ERR_OK, 0 free */
    la      a0, root_file
    la      a1, str_b
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_6_del_b

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_6_stat1
    TEST_ASSERT_EQ_IMM a1, 1, str_p5_6_tot1
    TEST_ASSERT_EQ_IMM a3, 1, str_p5_6_fl1

    la      a0, root_file
    li      a1, 0
    la      a2, str_c
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_6_cr_c

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_6_stat0
    TEST_ASSERT_EQ_IMM a1, 0, str_p5_6_tot0

    /* 5.7 Partial-append OAFS_ERR_NO_SPACE still updates head.prev_lba */
    la      a0, root_file
    la      a1, str_c
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_7_del_c

    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_END
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_7_sk_end

    /* 1 free block remains: writing 1000 B appends 1 block (496 B), then NO_SPACE */
    la      a0, file_a
    la      a1, io_buf
    li      a2, 1000
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NO_SPACE, str_p5_7_partial

    /* O(1) stat & SEEK_END from byte 0 must see the 5th block (5 * 496 = 2480) */
    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_7_stat_rc
    TEST_ASSERT_EQ_IMM a1, (5 * OAFS_TEST_BLOCK_DATA), str_p5_7_stat_sz
    TEST_ASSERT_EQ_IMM a2, 5, str_p5_7_stat_blk

    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_7_sk0

    la      a0, file_a
    li      a1, 0
    li      a2, OAFS_SEEK_END
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_7_end_rc
    TEST_ASSERT_EQ_IMM a1, (5 * OAFS_TEST_BLOCK_DATA), str_p5_7_end_cur

    /* 5.8 Non-vacuous dir_create NO_SPACE rollback (1 free block left, needs 2):
     *     10-sector volume -> 8 data blocks; 7 files fill root block 0 (7*64=448B)
     *     leaving 1 free block; 8th create needs 1 file + 1 dir-growth = 2 blocks
     *     -> OAFS_ERR_NO_SPACE, and total_free MUST remain 1 (no block leak!). */
    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 10
    la      a3, str_vol_tiny
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_8_fmt
    la      a0, disk_a
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_8_root

    la      t0, name_buf
    li      t1, 'n'
    sb      t1, 0(t0)
    sb      zero, 2(t0)
    li      t2, 0
.Lp5_8_fill7:
    addi    t3, t2, '0'
    la      t0, name_buf
    sb      t3, 1(t0)
    addi    sp, sp, -16
    sw      t2, 0(sp)
    la      a0, root_file
    li      a1, 0
    la      a2, name_buf
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_8_cr7
    lw      t2, 0(sp)
    addi    sp, sp, 16
    addi    t2, t2, 1
    li      t3, 7
    bltu    t2, t3, .Lp5_8_fill7

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_8_st1_rc
    TEST_ASSERT_EQ_IMM a1, 1, str_p5_8_free1_pre

    /* 8th create needs 2 blocks (file + dir growth) with only 1 free -> NO_SPACE */
    la      t0, name_buf
    li      t1, '7'
    sb      t1, 1(t0)
    la      a0, root_file
    li      a1, 0
    la      a2, name_buf
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NO_SPACE, str_p5_8_cr8_nospc

    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p5_8_st2_rc
    TEST_ASSERT_EQ_IMM a1, 1, str_p5_8_noleak1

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
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_open_null

    la      a0, disk_b
    addi    a0, a0, 1
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_open_unal

    la      a0, disk_b
    li      a1, 0
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_open_lba0

    li      a0, 0
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 0
    li      a3, 0
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_fmt_null

    la      a0, disk_b
    addi    a0, a0, 1
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 0
    li      a3, 0
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_fmt_unal

    la      a0, disk_b
    li      a1, 0
    li      a2, 4
    li      a3, 0
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_fmt_lba0

    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 1
    li      a3, 0
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_fmt_cnt1

    li      a0, 0
    li      a1, 0
    TEST_CALL oafs_disk_set_flags
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_flg_null

    la      a0, disk_a
    addi    a0, a0, 1
    li      a1, 0
    TEST_CALL oafs_disk_set_flags
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_flg_unal

    la      a0, disk_a
    li      a1, 0x02                            /* reserved superblock flag */
    TEST_CALL oafs_disk_set_flags
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_flg_rsvd

    li      a0, 0
    li      a1, 0
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_info_null

    la      a0, disk_a
    addi    a0, a0, 1
    li      a1, 0
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_info_unal

    li      a0, 0
    li      a1, 0
    TEST_CALL oafs_disk_set_label
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_lbl_null

    la      a0, disk_a
    addi    a0, a0, 1
    li      a1, 0
    TEST_CALL oafs_disk_set_label
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_lbl_unal

    li      a0, 0
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_stat_null

    la      a0, disk_a
    addi    a0, a0, 1
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_disk_stat_unal

    /* --- oafs_file_* NULL & unaligned (+1) pointers --- */
    li      a0, 0
    la      a1, file_b
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_froot_dnull

    la      a0, disk_a
    li      a1, 0
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_froot_fnull

    la      a0, disk_a
    addi    a0, a0, 1
    la      a1, file_b
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_froot_dunal

    la      a0, disk_a
    la      a1, file_b
    addi    a1, a1, 1
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_froot_funal

    li      a0, 0
    la      a1, file_b
    li      a2, OAFS_TEST_ROOT_LBA
    TEST_CALL oafs_file_open_lba
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_flba_dnull

    la      a0, disk_a
    li      a1, 0
    li      a2, OAFS_TEST_ROOT_LBA
    TEST_CALL oafs_file_open_lba
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_flba_fnull

    la      a0, disk_a
    addi    a0, a0, 1
    la      a1, file_b
    li      a2, OAFS_TEST_ROOT_LBA
    TEST_CALL oafs_file_open_lba
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_flba_dunal

    la      a0, disk_a
    la      a1, file_b
    addi    a1, a1, 1
    li      a2, OAFS_TEST_ROOT_LBA
    TEST_CALL oafs_file_open_lba
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_flba_funal

    li      a0, 0
    la      a1, io_buf
    li      a2, 1
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fread_null

    la      a0, file_a
    addi    a0, a0, 1
    la      a1, io_buf
    li      a2, 1
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fread_unal

    li      a0, 0
    la      a1, io_buf
    li      a2, 1
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fwrite_null

    la      a0, file_a
    addi    a0, a0, 1
    la      a1, io_buf
    li      a2, 1
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fwrite_unal

    li      a0, 0
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fseek_null

    la      a0, file_a
    addi    a0, a0, 1
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fseek_unal

    li      a0, 0
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ftell_null

    la      a0, file_a
    addi    a0, a0, 1
    TEST_CALL oafs_file_tell
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ftell_unal

    li      a0, 0
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fstat_null

    la      a0, file_a
    addi    a0, a0, 1
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_fstat_unal

    li      a0, 0
    TEST_CALL oafs_file_truncate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ftrunc_null

    la      a0, file_a
    addi    a0, a0, 1
    TEST_CALL oafs_file_truncate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ftrunc_unal

    /* --- oafs_dir_* NULL & unaligned (+1) pointers --- */
    li      a0, 0
    TEST_CALL oafs_dir_rewind
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_drew_null

    la      a0, root_file
    addi    a0, a0, 1
    TEST_CALL oafs_dir_rewind
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_drew_unal

    li      a0, 0
    la      a1, name_buf
    TEST_CALL oafs_dir_read
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_drd_null

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, name_buf
    TEST_CALL oafs_dir_read
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_drd_unal

    li      a0, 0
    la      a1, file_b
    la      a2, str_a
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dopen_dnull

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, file_b
    la      a2, str_a
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dopen_dunal

    la      a0, root_file
    li      a1, 0
    la      a2, str_a
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dopen_fnull

    la      a0, root_file
    la      a1, file_b
    addi    a1, a1, 1
    la      a2, str_a
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dopen_funal

    li      a0, 0
    li      a1, 0
    la      a2, str_b
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dcr_dnull

    la      a0, root_file
    addi    a0, a0, 1
    li      a1, 0
    la      a2, str_b
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dcr_dunal

    la      a0, root_file
    la      a1, file_b
    addi    a1, a1, 1
    la      a2, str_b
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dcr_funal

    li      a0, 0
    la      a1, str_a
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ddel_null

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, str_a
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_ddel_unal

    li      a0, 0
    la      a1, str_a
    la      a2, str_b
    TEST_CALL oafs_dir_rename
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dren_null

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, str_a
    la      a2, str_b
    TEST_CALL oafs_dir_rename
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dren_unal

    li      a0, 0
    la      a1, str_a
    li      a2, 0
    TEST_CALL oafs_dir_set_type
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dtype_null

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, str_a
    li      a2, 0
    TEST_CALL oafs_dir_set_type
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_dtype_unal

    /* --- Invalid whence, negative len, NULL buf with len>0, reserved flags, log level --- */
    la      a0, file_a
    li      a1, 0
    li      a2, 3
    TEST_CALL oafs_file_seek
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_seek_whence

    la      a0, file_a
    la      a1, io_buf
    li      a2, 0x80000000
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_read_neglen

    la      a0, file_a
    li      a1, 0
    li      a2, 1
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_read_nullbuf

    la      a0, file_a
    la      a1, io_buf
    li      a2, 0x80000000
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_write_neglen

    la      a0, file_a
    li      a1, 0
    li      a2, 1
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_write_nullbuf

    la      a0, root_file
    li      a1, 0
    la      a2, str_b
    li      a3, 0x04                            /* reserved flag bit */
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_create_rsvd

    li      a0, 4                               /* out-of-range log level */
    TEST_CALL oafs_set_log_level
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_log_range

    /* --- oafs_dir_move NULL & unaligned (+1) arguments --- */
    li      a0, 0
    la      a1, str_a
    la      a2, root_file
    la      a3, str_b
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_mv_src_null

    la      a0, root_file
    addi    a0, a0, 1
    la      a1, str_a
    la      a2, root_file
    la      a3, str_b
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_mv_src_unal

    la      a0, root_file
    la      a1, str_a
    li      a2, 0
    la      a3, str_b
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_mv_dst_null

    la      a0, root_file
    la      a1, str_a
    la      a2, root_file
    addi    a2, a2, 1
    la      a3, str_b
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_mv_dst_unal

    la      a0, root_file
    li      a1, 0
    la      a2, file_a
    la      a3, str_b
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_mv_old_null

    la      a0, root_file
    la      a1, str_a
    la      a2, file_a
    li      a3, 0
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p6_mv_new_null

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
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_fmt1

    la      a0, disk_a
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_root1

    la      a0, root_file
    la      a1, file_a
    la      a2, str_v1_txt
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_cr_v1

    la      a0, file_a
    la      a1, str_v1_data
    li      a2, 15                              /* "hello from vol1" */
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 15, str_p9_1_wr_v1

    /* Format Vol 2 using disk_b (simultaneous second context) */
    la      a0, disk_b
    li      a1, OAFS_TEST_VOL2_LBA
    li      a2, 6
    la      a3, str_vol_two
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_fmt2

    la      a0, disk_b
    la      a1, label_buf
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_1_info2_rc
    TEST_ASSERT_EQ_IMM a1, 6, str_p9_1_info2_cnt
    TEST_ASSERT_EQ_IMM a2, (OAFS_TEST_VOL2_LBA + 1), str_p9_1_info2_root
    TEST_ASSERT_EQ_IMM a5, 0, str_p9_1_info2_flg

    /* 9.2 Enforce per-volume sector_count bounds on Vol 2 (4 data blocks) */
    la      a0, disk_b
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_2_root2

    la      a0, root_file
    la      a1, file_b
    la      a2, str_v2_txt
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_2_cr_v2

    /* Fill all 4 data blocks (1984 B) -> 0 free, next byte -> NO_SPACE */
    la      a0, file_b
    la      a1, io_buf
    li      a2, (4 * OAFS_TEST_BLOCK_DATA)
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, (4 * OAFS_TEST_BLOCK_DATA), str_p9_2_wr_full

    la      a0, disk_b
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_2_stat
    TEST_ASSERT_EQ_IMM a1, 0, str_p9_2_free0

    la      a0, file_b
    la      a1, io_buf
    li      a2, 1
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NO_SPACE, str_p9_2_nospc

    /* 9.3 Switch a single `oafs_disk` (`disk_a`) back and forth between volumes */
    la      a0, disk_a
    li      a1, OAFS_TEST_VOL2_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_sw_v2

    la      a0, disk_a
    la      a1, label_buf
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v2_info
    TEST_ASSERT_EQ_IMM a1, 6, str_p9_3_v2_cnt
    la      a0, label_buf
    la      a1, str_vol_two
    la      a2, str_p9_3_v2_lbl
    call    test_assert_streq

    la      a0, disk_a
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v2_root

    /* v1.txt must not exist on Vol 2; v2.txt must exist with size 1984 */
    la      a0, root_file
    la      a1, file_a
    la      a2, str_v1_txt
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p9_3_v2_nov1

    la      a0, root_file
    la      a1, file_a
    la      a2, str_v2_txt
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v2_open
    la      a0, file_a
    TEST_CALL oafs_file_stat
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v2_stat
    TEST_ASSERT_EQ_IMM a1, (4 * OAFS_TEST_BLOCK_DATA), str_p9_3_v2_sz

    /* Switch `disk_a` back to Vol 1 and verify v1.txt is intact */
    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_sw_v1

    la      a0, disk_a
    la      a1, label_buf
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v1_info
    TEST_ASSERT_EQ_IMM a1, 8, str_p9_3_v1_cnt
    la      a0, label_buf
    la      a1, str_vol_one
    la      a2, str_p9_3_v1_lbl
    call    test_assert_streq

    la      a0, disk_a
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v1_root

    la      a0, root_file
    la      a1, file_a
    la      a2, str_v1_txt
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_3_v1_open

    la      a0, io_buf
    li      a1, 32
    call    test_memzero

    la      a0, file_a
    la      a1, io_buf
    li      a2, 15
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 15, str_p9_3_v1_rd
    la      a0, io_buf
    la      a1, str_v1_data
    la      a2, str_p9_3_v1_cmp
    call    test_assert_streq

    /* 9.4 Seal Vol 1 read-only (`oafs_disk_set_flags`) & reject all mutations */
    la      a0, disk_a
    li      a1, OAFS_SUPER_FLAG_READONLY
    TEST_CALL oafs_disk_set_flags
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_seal

    la      a0, disk_a
    li      a1, 0
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_flg_rc
    TEST_ASSERT_EQ_IMM a5, OAFS_SUPER_FLAG_READONLY, str_p9_4_flg_val

    /* Re-open Vol 1 into fresh `disk_b` to verify persistence */
    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero

    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_reopen

    la      a0, disk_b
    li      a1, 0
    TEST_CALL oafs_disk_get_info
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_reflg_rc
    TEST_ASSERT_EQ_IMM a5, OAFS_SUPER_FLAG_READONLY, str_p9_4_reflg_val

    /* Reads still succeed on read-only volume */
    la      a0, disk_b
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_ro_root

    la      a0, root_file
    la      a1, file_a
    la      a2, str_v1_txt
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_4_ro_open

    la      a0, io_buf
    li      a1, 32
    call    test_memzero
    la      a0, file_a
    la      a1, io_buf
    li      a2, 15
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 15, str_p9_4_ro_rd
    la      a0, io_buf
    la      a1, str_v1_data
    la      a2, str_p9_4_ro_cmp
    call    test_assert_streq

    /* Every mutating API must fail immediately with OAFS_ERR_READ_ONLY */
    la      a0, disk_b
    la      a1, str_vol_label_2
    TEST_CALL oafs_disk_set_label
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_lbl

    la      a0, disk_b
    li      a1, 0
    TEST_CALL oafs_disk_set_flags
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_flg

    la      a0, file_a
    la      a1, io_buf
    li      a2, 1
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_wr

    la      a0, file_a
    la      a1, io_buf
    li      a2, 0
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_wr0

    la      a0, file_a
    TEST_CALL oafs_file_truncate
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_trunc

    la      a0, root_file
    li      a1, 0
    la      a2, str_v2_txt
    li      a3, 0
    li      a4, 0
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_cr

    la      a0, root_file
    la      a1, str_v1_txt
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_del

    la      a0, root_file
    la      a1, str_v1_txt
    la      a2, str_v2_txt
    TEST_CALL oafs_dir_rename
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_ren

    la      a0, root_file
    la      a1, str_v1_txt
    li      a2, OAFS_TYPE_BIN
    TEST_CALL oafs_dir_set_type
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p9_4_ro_type

    /* 9.5 OAFS_ERR_CORRUPT via raw sector corruption (block header & superblock) */
    /* 9.5a Corrupt root block's prev_lba (offset 0x00) to 0 (invalid under half-ring) */
    li      a0, OAFS_TEST_ROOT_LBA
    la      a1, scratch_sector
    li      a7, BIOS_DISK_READ
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_5_rd_root

    la      t0, scratch_sector
    sw      zero, 0x00(t0)

    li      a0, OAFS_TEST_ROOT_LBA
    la      a1, scratch_sector
    li      a7, BIOS_DISK_WRITE
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_5_wr_prev0

    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero
    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_5_open0

    la      a0, disk_b
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CORRUPT, str_p9_5_corrupt_prev0

    /* 9.5b Restore prev_lba and corrupt bytes_used (offset 0x0C) to 497 (> 496) */
    la      t0, scratch_sector
    li      t1, OAFS_TEST_ROOT_LBA
    sw      t1, 0x00(t0)
    li      t1, 497
    sw      t1, 0x0C(t0)

    li      a0, OAFS_TEST_ROOT_LBA
    la      a1, scratch_sector
    li      a7, BIOS_DISK_WRITE
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_5_wr_root

    /* Reopen into fresh disk_b (cold sector cache) and open root -> OAFS_ERR_CORRUPT */
    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero
    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_5_open1

    la      a0, disk_b
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CORRUPT, str_p9_5_corrupt_blk

    /* Corrupt superblock root_dir_lba (offset 0x10) to 0 -> OAFS_ERR_NOT_OAFS */
    li      a0, OAFS_TEST_SUPER_LBA
    la      a1, scratch_sector
    li      a7, BIOS_DISK_READ
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_5_rd_sb

    la      t0, scratch_sector
    sw      zero, 0x10(t0)

    li      a0, OAFS_TEST_SUPER_LBA
    la      a1, scratch_sector
    li      a7, BIOS_DISK_WRITE
    TEST_ECALL
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p9_5_wr_sb

    la      a0, disk_b
    li      a1, OAFS_DISK_SIZE
    call    test_memzero
    la      a0, disk_b
    li      a1, OAFS_TEST_SUPER_LBA
    TEST_CALL oafs_disk_open
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NOT_OAFS, str_p9_5_corrupt_sb

    la      a0, str_pass_p9
    call    test_pass

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ============================================================================
 * Phase 10 — O(1) Cross-Directory `oafs_dir_move`
 * ============================================================================ */
test_phase10_dir_move:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)                           /* free blocks before moves */

    /* Format a clean 64-sector volume at LBA 2048 */
    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 64
    li      a3, 0
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_fmt

    la      a0, disk_a
    la      a1, root_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_root

    /* Create /d1 (file_a) and /d2 (file_b) */
    la      a0, root_file
    la      a1, file_a
    la      a2, str_p10_d1
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_mk_d1

    la      a0, root_file
    la      a1, file_b
    la      a2, str_p10_d2
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_mk_d2

    /* Create /d1/f.txt with OAFS_TYPE_TEXT and payload "moved_ok" */
    la      a0, file_a
    la      a1, sub_file
    la      a2, str_p10_f
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_mk_f

    la      a0, sub_file
    la      a1, str_p10_payload
    li      a2, 8
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 8, str_p10_wr_f

    /* Create /d1/sub and /d1/sub/child.txt ("deep") */
    la      a0, file_a
    la      a1, sub_file
    la      a2, str_p10_sub
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_mk_sub

    la      a0, sub_file
    la      a1, ptest_leaf_file
    la      a2, str_p10_child
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_mk_child

    la      a0, ptest_leaf_file
    la      a1, str_p10_deep
    li      a2, 4
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 4, str_p10_wr_child

    /* Record free blocks before O(1) moves */
    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_stat0
    mv      s0, a1

    /* 10.1 Cross-dir file move: /d1/f.txt -> /d2/g.txt */
    la      a0, file_a
    la      a1, str_p10_f
    la      a2, file_b
    la      a3, str_p10_g
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_mv_f

    /* Verify /d1/f.txt is gone */
    la      a0, file_a
    la      a1, sub_file
    la      a2, str_p10_f
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p10_old_f_gone

    /* Verify /d2/g.txt exists with OAFS_TYPE_TEXT and "moved_ok" */
    la      a0, file_b
    la      a1, sub_file
    la      a2, str_p10_g
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_open_g
    TEST_ASSERT_EQ_IMM a2, OAFS_TYPE_TEXT, str_p10_g_type

    la      a0, sub_file
    la      a1, io_buf
    li      a2, 16
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 8, str_p10_rd_g
    la      t0, io_buf
    sb      zero, 8(t0)
    mv      a0, t0
    la      a1, str_p10_payload
    la      a2, str_p10_g_data
    call    test_assert_streq

    /* 10.2 Cross-dir dir move: /d1/sub -> /d2/sub_mv */
    la      a0, file_a
    la      a1, str_p10_sub
    la      a2, file_b
    la      a3, str_p10_sub_mv
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_mv_sub

    /* Verify zero new blocks were allocated (O(1) re-link) */
    la      a0, disk_a
    TEST_CALL oafs_disk_stat_space
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_stat1
    TEST_ASSERT_EQ a1, s0, str_p10_o1_blocks

    /* Verify /d2/sub_mv/child.txt still reads "deep" */
    la      a0, file_b
    la      a1, sub_file
    la      a2, str_p10_sub_mv
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_open_submv

    la      a0, sub_file
    la      a1, ptest_leaf_file
    la      a2, str_p10_child
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_open_child

    la      a0, ptest_leaf_file
    la      a1, io_buf
    li      a2, 16
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 4, str_p10_rd_child
    la      t0, io_buf
    sb      zero, 4(t0)
    mv      a0, t0
    la      a1, str_p10_deep
    la      a2, str_p10_child_data
    call    test_assert_streq

    /* 10.3 Same-dir delegation: /d2/g.txt -> /d2/h.txt */
    la      a0, file_b
    la      a1, str_p10_g
    la      a2, file_b
    la      a3, str_p10_h
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_same_dir

    /* 10.4 Error cases: cross-dir EXISTS, NOT_FOUND, move-into-self, cross-vol, READ_ONLY */
    /* Create /d1/clash.txt so moving /d2/h.txt -> /d1/clash.txt tests cross-dir EXISTS */
    la      a0, file_a
    li      a1, 0
    la      a2, str_p10_clash
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_cr_clash

    la      a0, file_b
    la      a1, str_p10_h
    la      a2, file_a
    la      a3, str_p10_clash
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_EXISTS, str_p10_exists

    /* Cross-volume move (file_b on disk_a -> ptest_leaf_file on disk_b) -> ERR_INVALID_ARG */
    la      a0, disk_b
    li      a1, OAFS_TEST_VOL2_LBA
    li      a2, 6
    la      a3, str_vol_two
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_fmt_v2
    la      a0, disk_b
    la      a1, ptest_leaf_file
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_root_v2
    la      a0, file_b
    la      a1, str_p10_h
    la      a2, ptest_leaf_file
    la      a3, str_p10_h
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p10_cross_vol

    la      a0, file_a
    la      a1, str_p10_f
    la      a2, file_b
    la      a3, str_p10_f
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_NOT_FOUND, str_p10_not_found

    la      a0, file_b
    la      a1, str_p10_sub_mv
    la      a2, sub_file
    la      a3, str_p10_sub_mv
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_p10_into_self

    la      a0, disk_a
    li      a1, OAFS_SUPER_FLAG_READONLY
    TEST_CALL oafs_disk_set_flags
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_p10_set_ro

    la      a0, file_b
    la      a1, str_p10_h
    la      a2, file_a
    la      a3, str_p10_h
    TEST_CALL oafs_dir_move
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_READ_ONLY, str_p10_ro

    la      a0, str_pass_p10
    call    test_pass

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ============================================================================
 * Phase 7 (A.6) — End-to-End `oasis32_path` + `oasis32_oafs` Traversal
 * ============================================================================ */

/* Internal Helper: ptest_walk_to_parent(a0=disk, a1=abs_path,
 *                                       a2=out_parent_dir, a3=out_leaf_48) */
ptest_walk_to_parent:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* disk */
    sw      s1, 36(sp)                  /* cursor */
    sw      s2, 32(sp)                  /* out_parent_dir */
    sw      s3, 28(sp)                  /* out_leaf_48 */
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3

    mv      a0, s0
    mv      a1, s2
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_open_root

.Lwalk_loop:
    mv      a0, s1
    mv      a1, s3
    li      a2, PATH_COMPONENT_BUF_SIZE
    TEST_CALL path_next_component
    bltz    a0, .Lwalk_err
    beqz    a0, .Lwalk_done             /* final component -> s2 is parent */

    /* Intermediate component: descend via oafs_dir_open */
    mv      s1, a0                      /* advance cursor */
    mv      a0, s2                      /* dir_file */
    la      a1, ptest_tmp_file          /* out_file */
    mv      a2, s3                      /* component name */
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_descend_open
    andi    t0, a1, OAFS_FLAG_DIR
    TEST_ASSERT_NEZ t0, str_a6_descend_isdir

    /* Copy 16-byte oafs_file handle ptest_tmp_file -> out_parent_dir */
    la      t0, ptest_tmp_file
    lw      t1, 0(t0)
    lw      t2, 4(t0)
    lw      t3, 8(t0)
    lw      t4, 12(t0)
    sw      t1, 0(s2)
    sw      t2, 4(s2)
    sw      t3, 8(s2)
    sw      t4, 12(s2)
    j       .Lwalk_loop

.Lwalk_err:
    mv      a1, a0
    la      a0, str_a6_next_comp
    li      a2, 0
    j       test_fail

.Lwalk_done:
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret


test_phase7_path_oafs:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* Format disk_a (super_lba = 2048, remainder of card) */
    la      a0, disk_a
    li      a1, OAFS_TEST_SUPER_LBA
    li      a2, 0
    li      a3, 0
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_format

    /* 1. Create "/p1" (dir) */
    la      a0, str_a6_root
    la      a1, str_a6_p1
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, 3, str_a6_res_p1

    la      a0, disk_a
    la      a1, ptest_buf_a
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent

    la      a0, ptest_dir_file
    li      a1, 0
    la      a2, ptest_comp_buf
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_cr_p1

    /* 2. Create "/p1/p2" (dir) */
    la      a0, str_a6_abs_p1
    la      a1, str_a6_p2
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, 6, str_a6_res_p2

    la      a0, disk_a
    la      a1, ptest_buf_a
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent

    la      a0, ptest_dir_file
    li      a1, 0
    la      a2, ptest_comp_buf
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_cr_p2

    /* 3. Create "/p1/p2/file.txt" and write "path-ok" (7 bytes) */
    la      a0, str_a6_root
    la      a1, str_a6_full_file
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, 15, str_a6_res_file

    la      a0, disk_a
    la      a1, ptest_buf_a
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent

    la      a0, ptest_dir_file
    la      a1, ptest_leaf_file
    la      a2, ptest_comp_buf
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_cr_file

    la      a0, ptest_leaf_file
    la      a1, str_a6_payload
    li      a2, 7
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 7, str_a6_wr_file

    /* 4. Resolve relative "../p2/./file.txt" from base "/p1/p2", open & read */
    la      a0, str_a6_abs_p2
    la      a1, str_a6_rel_lookup
    la      a2, ptest_buf_a
    li      a3, PATH_BUF_SIZE
    TEST_CALL path_resolve
    TEST_ASSERT_EQ_IMM a0, 15, str_a6_res_rel

    la      a0, disk_a
    la      a1, ptest_buf_a
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent

    la      a0, ptest_dir_file
    la      a1, ptest_leaf_file
    la      a2, ptest_comp_buf
    TEST_CALL oafs_dir_open
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_open_file

    la      a0, ptest_leaf_file
    la      a1, ptest_buf_b
    li      a2, 7
    TEST_CALL oafs_file_read
    TEST_ASSERT_EQ_IMM a0, 7, str_a6_rd_file
    la      t0, ptest_buf_b
    sb      zero, 7(t0)

    la      a0, ptest_buf_b
    la      a1, str_a6_payload
    la      a2, str_a6_verify_data
    call    test_assert_streq

    /* 5. Clean up: delete "/p1/p2/file.txt", "/p1/p2", "/p1" */
    la      a0, disk_a
    la      a1, str_a6_full_file
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent
    la      a0, ptest_dir_file
    la      a1, ptest_comp_buf
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_del_file

    la      a0, disk_a
    la      a1, str_a6_abs_p2
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent
    la      a0, ptest_dir_file
    la      a1, ptest_comp_buf
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_del_p2

    la      a0, disk_a
    la      a1, str_a6_abs_p1
    la      a2, ptest_dir_file
    la      a3, ptest_comp_buf
    call    ptest_walk_to_parent
    la      a0, ptest_dir_file
    la      a1, ptest_comp_buf
    TEST_CALL oafs_dir_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_a6_del_p1

    la      a0, str_pass_p7_oafs
    call    test_pass

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ============================================================================
 * Local Pattern Generators / Verifiers
 * ============================================================================ */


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

str_err_log_level:
    .asciz  "oafs_set_log_level failed"

str_pass_p1:
    .asciz  "Tier 2 / Phase 1: Volume lifecycle"
str_pass_p2:
    .asciz  "Tier 2 / Phase 2: File stream I/O, boundaries, seek & truncate"
str_pass_p3:
    .asciz  "Tier 2 / Phase 3: Directory straddling, tombstones, rename & set_type"
str_pass_p4:
    .asciz  "Tier 2 / Phase 4: Subdirectories & OAFS_ERR_NOT_EMPTY"
str_pass_p5:
    .asciz  "Tier 2 / Phase 5: Bounded tiny-volume OAFS_ERR_NO_SPACE & recovery"
str_pass_p6:
    .asciz  "Tier 2 / Phase 6: Negative argument validation sweep"
str_pass_p7_oafs:
    .asciz  "Tier 2 / Phase 7: oasis32_path + oasis32_oafs traversal"
str_pass_p9:
    .asciz  "Tier 2 / Phase 9: Multi-volume, switching, bounds & read-only"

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
str_p1_2_cap:           .asciz "P1.2 BIOS_DISK_CAPACITY"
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
str_lbl_ok_31:          .asciz "0123456789012345678901234567890"
str_p1_4_lbl31_set:     .asciz "P1.4 set 31-char label"
str_p1_4_lbl31_open:    .asciz "P1.4 reopen 31-char label"
str_p1_4_lbl31_info:    .asciz "P1.4 info 31-char label"
str_p1_4_lbl31_str:     .asciz "P1.4 verify 31-char label"
str_p2_5_imin_set_rc:   .asciz "P2.5 SEEK_SET(INT32_MIN) rc"
str_p2_5_imin_set_cur:  .asciz "P2.5 SEEK_SET(INT32_MIN) cur"
str_p2_5_imax_set_rc:   .asciz "P2.5 SEEK_SET(INT32_MAX) rc"
str_p2_5_imax_set_cur:  .asciz "P2.5 SEEK_SET(INT32_MAX) cur"
str_p2_5_imin_cur_rc:   .asciz "P2.5 SEEK_CUR(INT32_MIN) rc"
str_p2_5_imin_cur_cur:  .asciz "P2.5 SEEK_CUR(INT32_MIN) cur"
str_p2_5_imax_cur_rc:   .asciz "P2.5 SEEK_CUR(INT32_MAX) rc"
str_p2_5_imax_cur_cur:  .asciz "P2.5 SEEK_CUR(INT32_MAX) cur"
str_p2_5_imin_end_rc:   .asciz "P2.5 SEEK_END(INT32_MIN) rc"
str_p2_5_imin_end_cur:  .asciz "P2.5 SEEK_END(INT32_MIN) cur"
str_p2_5_imax_end_rc:   .asciz "P2.5 SEEK_END(INT32_MAX) rc"
str_p2_5_imax_end_cur:  .asciz "P2.5 SEEK_END(INT32_MAX) cur"
str_p2_5_rd0:           .asciz "P2.5 file_read(0) writable"
str_p2_5_wr0:           .asciz "P2.5 file_write(0) writable"
str_p2_5_rw0_stat:      .asciz "P2.5 stat after 0-len rw"
str_p2_5_rw0_sz:        .asciz "P2.5 size after 0-len rw"
str_p9_5_rd_root:       .asciz "P9.5 raw read root"
str_p9_5_wr_root:       .asciz "P9.5 raw write corrupt root"
str_p9_5_open1:         .asciz "P9.5 reopen for corrupt blk"
str_p9_5_corrupt_blk:   .asciz "P9.5 open_root corrupt blk"
str_p9_5_rd_sb:         .asciz "P9.5 raw read superblock"
str_p9_5_wr_sb:         .asciz "P9.5 raw write corrupt sb"
str_p9_5_corrupt_sb:    .asciz "P9.5 open corrupt sb"
str_p2_1_hr_rd:         .asciz "P2.1 half-ring read head"
str_p2_1_hr_self:       .asciz "P2.1 head.prev == self"
str_p2_5_hr_rd:         .asciz "P2.5 half-ring read head"
str_p2_5_hr_tail:       .asciz "P2.5 head.prev == tail"
str_p2_5_hr_sk0:        .asciz "P2.5 seek 0"
str_p2_5_hr_st0_rc:     .asciz "P2.5 stat@0 rc"
str_p2_5_hr_st0_sz:     .asciz "P2.5 stat@0 sz"
str_p2_5_hr_st0_blk:    .asciz "P2.5 stat@0 blk"
str_p2_5_hr_wrap_rc:    .asciz "P2.5 SEEK_CUR(-1)@0 rc"
str_p2_5_hr_wrap_cur:   .asciz "P2.5 SEEK_CUR(-1)@0 cur"
str_p2_5_hr_end_rc:     .asciz "P2.5 SEEK_END(0)@0 rc"
str_p2_5_hr_end_cur:    .asciz "P2.5 SEEK_END(0)@0 cur"
str_p2_5_hr_sk500:      .asciz "P2.5 seek 500"
str_p2_5_hr_st5_rc:     .asciz "P2.5 stat@500 rc"
str_p2_5_hr_st5_sz:     .asciz "P2.5 stat@500 sz"
str_p2_5_hr_st5_blk:    .asciz "P2.5 stat@500 blk"
str_p2_6_hr2_rd:        .asciz "P2.6 trunc2 read head"
str_p2_6_hr2_tail:      .asciz "P2.6 trunc2 head.prev"
str_p2_6_hr1_rd:        .asciz "P2.6 trunc1 read head"
str_p2_6_hr1_self:      .asciz "P2.6 trunc1 head.prev == self"
str_p5_7_del_c:         .asciz "P5.7 delete c"
str_p5_7_sk_end:        .asciz "P5.7 seek end"
str_p5_7_partial:       .asciz "P5.7 partial write NO_SPACE"
str_p5_7_stat_rc:       .asciz "P5.7 stat after partial rc"
str_p5_7_stat_sz:       .asciz "P5.7 stat after partial sz"
str_p5_7_stat_blk:      .asciz "P5.7 stat after partial blk"
str_p5_7_sk0:           .asciz "P5.7 seek 0"
str_p5_7_end_rc:        .asciz "P5.7 SEEK_END after partial rc"
str_p5_7_end_cur:       .asciz "P5.7 SEEK_END after partial cur"
str_p2_5_rd0_tell:      .asciz "P2.5 rd0 tell"
str_p2_5_wr0_tell:      .asciz "P2.5 wr0 tell"
str_p2_5_peof_sk:       .asciz "P2.5 partial EOF seek"
str_p2_5_peof_rd:       .asciz "P2.5 partial EOF read==10"
str_p2_5_ext_sk:        .asciz "P2.5 extend seek"
str_p2_5_ext_wr:        .asciz "P2.5 extend write==20"
str_p2_5_ext_st_rc:     .asciz "P2.5 extend stat rc"
str_p2_5_ext_st_sz:     .asciz "P2.5 extend stat sz==1510"
str_p2_5_ext_st_blk:    .asciz "P2.5 extend stat blk==4"
str_p3_4_open_r1:       .asciz "P3.4 open reuse1"
str_p3_4_open_r2:       .asciz "P3.4 open reuse2"
str_p5_8_fmt:           .asciz "P5.8 fmt 10-sec"
str_p5_8_root:          .asciz "P5.8 open root"
str_p5_8_cr7:           .asciz "P5.8 create 7 files"
str_p5_8_st1_rc:        .asciz "P5.8 stat pre rc"
str_p5_8_free1_pre:     .asciz "P5.8 free==1 pre"
str_p5_8_cr8_nospc:     .asciz "P5.8 8th create NO_SPACE"
str_p5_8_st2_rc:        .asciz "P5.8 stat post rc"
str_p5_8_noleak1:       .asciz "P5.8 free==1 no leak"
str_p6_mv_src_null:     .asciz "P6 dir_move src NULL"
str_p6_mv_src_unal:     .asciz "P6 dir_move src unal"
str_p6_mv_dst_null:     .asciz "P6 dir_move dst NULL"
str_p6_mv_dst_unal:     .asciz "P6 dir_move dst unal"
str_p6_mv_old_null:     .asciz "P6 dir_move old NULL"
str_p6_mv_new_null:     .asciz "P6 dir_move new NULL"
str_p10_clash:          .asciz "clash.txt"
str_p10_cr_clash:       .asciz "P10.4 create clash.txt"
str_p10_fmt_v2:         .asciz "P10.4 fmt vol2"
str_p10_root_v2:        .asciz "P10.4 root vol2"
str_p10_cross_vol:      .asciz "P10.4 cross-vol INVALID"
str_p9_5_wr_prev0:      .asciz "P9.5 raw write prev=0"
str_p9_5_open0:         .asciz "P9.5 reopen for prev=0"
str_p9_5_corrupt_prev0: .asciz "P9.5 open_root prev=0 corrupt"

/* --- Phase 7 (A.6) Path + OAFS Integration Strings & Labels --- */
str_a6_root:            .asciz "/"
str_a6_p1:              .asciz "p1"
str_a6_p2:              .asciz "p2"
str_a6_abs_p1:          .asciz "/p1"
str_a6_abs_p2:          .asciz "/p1/p2"
str_a6_full_file:       .asciz "/p1/p2/file.txt"
str_a6_rel_lookup:      .asciz "../p2/./file.txt"
str_a6_payload:         .asciz "path-ok"

str_a6_format:          .asciz "P7 A.6 disk_format"
str_a6_open_root:       .asciz "P7 A.6 open_root"
str_a6_next_comp:       .asciz "P7 A.6 next_component"
str_a6_descend_open:    .asciz "P7 A.6 descend dir_open"
str_a6_descend_isdir:   .asciz "P7 A.6 descend is_dir"
str_a6_res_p1:          .asciz "P7 A.6 resolve /p1"
str_a6_cr_p1:           .asciz "P7 A.6 create /p1"
str_a6_res_p2:          .asciz "P7 A.6 resolve /p1/p2"
str_a6_cr_p2:           .asciz "P7 A.6 create /p1/p2"
str_a6_res_file:        .asciz "P7 A.6 resolve file.txt"
str_a6_cr_file:         .asciz "P7 A.6 create file.txt"
str_a6_wr_file:         .asciz "P7 A.6 write file.txt"
str_a6_res_rel:         .asciz "P7 A.6 resolve ../p2/./file.txt"
str_a6_open_file:       .asciz "P7 A.6 open file.txt"
str_a6_rd_file:         .asciz "P7 A.6 read file.txt"
str_a6_verify_data:     .asciz "P7 A.6 verify payload"
str_a6_del_file:        .asciz "P7 A.6 delete file.txt"
str_a6_del_p2:          .asciz "P7 A.6 delete /p1/p2"
str_a6_del_p1:          .asciz "P7 A.6 delete /p1"

/* --- Phase 10 (`oafs_dir_move`) Strings --- */
str_pass_p10:           .asciz "Tier 2 / Phase 10: O(1) cross-directory oafs_dir_move"
str_p10_d1:             .asciz "d1"
str_p10_d2:             .asciz "d2"
str_p10_f:              .asciz "f.txt"
str_p10_g:              .asciz "g.txt"
str_p10_h:              .asciz "h.txt"
str_p10_sub:            .asciz "sub"
str_p10_sub_mv:         .asciz "sub_mv"
str_p10_child:          .asciz "child.txt"
str_p10_payload:        .asciz "moved_ok"
str_p10_deep:           .asciz "deep"
str_p10_fmt:            .asciz "P10 format"
str_p10_root:           .asciz "P10 open root"
str_p10_mk_d1:          .asciz "P10 mkdir d1"
str_p10_mk_d2:          .asciz "P10 mkdir d2"
str_p10_mk_f:           .asciz "P10 create f.txt"
str_p10_wr_f:           .asciz "P10 write f.txt"
str_p10_mk_sub:         .asciz "P10 mkdir sub"
str_p10_mk_child:       .asciz "P10 create child.txt"
str_p10_wr_child:       .asciz "P10 write child.txt"
str_p10_stat0:          .asciz "P10 stat before"
str_p10_mv_f:           .asciz "P10 move f.txt -> d2/g.txt"
str_p10_old_f_gone:     .asciz "P10 d1/f.txt gone"
str_p10_open_g:         .asciz "P10 open d2/g.txt"
str_p10_g_type:         .asciz "P10 d2/g.txt file_type"
str_p10_rd_g:           .asciz "P10 read d2/g.txt"
str_p10_g_data:         .asciz "P10 d2/g.txt data"
str_p10_mv_sub:         .asciz "P10 move sub -> d2/sub_mv"
str_p10_stat1:          .asciz "P10 stat after"
str_p10_o1_blocks:      .asciz "P10 O(1) zero extra blocks"
str_p10_open_submv:     .asciz "P10 open d2/sub_mv"
str_p10_open_child:     .asciz "P10 open d2/sub_mv/child.txt"
str_p10_rd_child:       .asciz "P10 read child.txt"
str_p10_child_data:     .asciz "P10 child.txt data"
str_p10_same_dir:       .asciz "P10 same-dir move delegation"
str_p10_exists:         .asciz "P10 move OAFS_ERR_EXISTS"
str_p10_not_found:      .asciz "P10 move OAFS_ERR_NOT_FOUND"
str_p10_into_self:      .asciz "P10 move dir into self"
str_p10_set_ro:         .asciz "P10 seal read-only"
str_p10_ro:             .asciz "P10 move OAFS_ERR_READ_ONLY"

/* --- Canary Table & Labels --- */
str_o_can_disk_a:       .asciz "canary: disk_a"
str_o_can_disk_b:       .asciz "canary: disk_b"
str_o_can_root_file:    .asciz "canary: root_file"
str_o_can_file_a:       .asciz "canary: file_a"
str_o_can_file_b:       .asciz "canary: file_b"
str_o_can_sub_file:     .asciz "canary: sub_file"
str_o_can_pdir:         .asciz "canary: ptest_dir_file"
str_o_can_pleaf:        .asciz "canary: ptest_leaf_file"
str_o_can_ptmp:         .asciz "canary: ptest_tmp_file"
str_o_can_pcomp:        .asciz "canary: ptest_comp_buf"
str_o_can_pbuf_a:       .asciz "canary: ptest_buf_a"
str_o_can_pbuf_b:       .asciz "canary: ptest_buf_b"
str_o_can_scratch:      .asciz "canary: scratch_sector"
str_o_can_io:           .asciz "canary: io_buf"
str_o_can_name:         .asciz "canary: name_buf"
str_o_can_label:        .asciz "canary: label_buf"

.balign 4
tbl_oafs_canaries:
    .word   disk_a,          OAFS_DISK_SIZE,      str_o_can_disk_a
    .word   disk_b,          OAFS_DISK_SIZE,      str_o_can_disk_b
    .word   root_file,       OAFS_FILE_SIZE,      str_o_can_root_file
    .word   file_a,          OAFS_FILE_SIZE,      str_o_can_file_a
    .word   file_b,          OAFS_FILE_SIZE,      str_o_can_file_b
    .word   sub_file,        OAFS_FILE_SIZE,      str_o_can_sub_file
    .word   ptest_dir_file,  OAFS_FILE_SIZE,      str_o_can_pdir
    .word   ptest_leaf_file, OAFS_FILE_SIZE,      str_o_can_pleaf
    .word   ptest_tmp_file,  OAFS_FILE_SIZE,      str_o_can_ptmp
    .word   ptest_comp_buf,  64,                  str_o_can_pcomp
    .word   ptest_buf_a,     320,                 str_o_can_pbuf_a
    .word   ptest_buf_b,     320,                 str_o_can_pbuf_b
    .word   scratch_sector,  DISK_SECTOR_SIZE,      str_o_can_scratch
    .word   io_buf,          2048,                str_o_can_io
    .word   name_buf,        OAFS_NAME_BUF_SIZE,  str_o_can_name
    .word   label_buf,       OAFS_LABEL_BUF_SIZE, str_o_can_label
    .word   0


/* ============================================================================
 * Uninitialized Test Buffers (`.bss`, guarded with 16-byte pre/post canaries)
 * ============================================================================ */
.section .bss

TEST_GUARDED_BUF disk_a,          OAFS_DISK_SIZE
TEST_GUARDED_BUF disk_b,          OAFS_DISK_SIZE

TEST_GUARDED_BUF root_file,       OAFS_FILE_SIZE
TEST_GUARDED_BUF file_a,          OAFS_FILE_SIZE
TEST_GUARDED_BUF file_b,          OAFS_FILE_SIZE
TEST_GUARDED_BUF sub_file,        OAFS_FILE_SIZE

TEST_GUARDED_BUF ptest_dir_file,  OAFS_FILE_SIZE
TEST_GUARDED_BUF ptest_leaf_file, OAFS_FILE_SIZE
TEST_GUARDED_BUF ptest_tmp_file,  OAFS_FILE_SIZE
TEST_GUARDED_BUF ptest_comp_buf,  64
TEST_GUARDED_BUF ptest_buf_a,     320
TEST_GUARDED_BUF ptest_buf_b,     320

TEST_GUARDED_BUF scratch_sector,  DISK_SECTOR_SIZE
TEST_GUARDED_BUF io_buf,          2048
TEST_GUARDED_BUF name_buf,        OAFS_NAME_BUF_SIZE
TEST_GUARDED_BUF label_buf,       OAFS_LABEL_BUF_SIZE
