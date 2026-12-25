/*
 * ============================================================================
 * Oasis32 BIOS SD CSD Parser (`sd_parse_csd_sectors`) — Tier 1 Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into BIOS or production apps).
 * Performs zero SD I/O; tests `sd_parse_csd_sectors` directly in RAM via
 * `TEST_CALL` (enforcing ILP32 `sp` + `s0`-`s11` preservation) with guarded
 * buffers.
 *
 * Covers (sd-physical-layer-simplified-spec.pdf v6.00 §5.3):
 *   - NULL pointer -> 0
 *   - Reserved CSD_STRUCTURE 2 and 3 (Table 5-3) -> 0
 *   - CSD v1.0 malformed READ_BL_LEN (0, 8, 12; Table 5-8) -> 0
 *   - CSD v1.0 valid vectors: 32 MB spec example, 2 GB max, READ_BL_LEN = 11
 *   - CSD v2.0 valid vectors: min SDHC (4,211,712 sectors), C_SIZE = 0 with
 *     high bits in csd[7] masked, C_SIZE = 0x3FFFFE (max non-wrapping)
 *   - CSD v2.0 C_SIZE = 0x3FFFFF (2^32 wrap) -> clamped to 0xFFFFFFFF
 *   - Unaligned (+1) buffer pointer
 * ============================================================================
 */

#include "test_harness.h"

.section .text

.global test_sd_csd_unit
.type   test_sd_csd_unit, @function
test_sd_csd_unit:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    la      s0, sd_csd_ut_buf
    mv      a0, s0
    li      a1, 20
    call    test_canary_init

    /* 1. NULL pointer -> 0 */
    li      a0, 0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0, str_csd_null

    /* 2. Reserved CSD_STRUCTURE == 2 (0x80) -> 0 */
    mv      a0, s0
    li      a1, 16
    call    test_memzero
    li      t0, 0x80
    sb      t0, 0(s0)
    li      t0, 0x09
    sb      t0, 5(s0)
    li      t0, 0x10
    sb      t0, 9(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0, str_csd_ver2

    /* 3. Reserved CSD_STRUCTURE == 3 (0xC0) -> 0 */
    li      t0, 0xC0
    sb      t0, 0(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0, str_csd_ver3

    /* 4. CSD v1.0 all-zero (READ_BL_LEN = 0; previously shifted by -7 -> 25) -> 0 */
    mv      a0, s0
    li      a1, 16
    call    test_memzero
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0, str_csd_v1_zero

    /* 5. CSD v1.0 READ_BL_LEN = 8 (below valid 9..11) -> 0 */
    li      t0, 0x08
    sb      t0, 5(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0, str_csd_v1_bl8

    /* 6. CSD v1.0 READ_BL_LEN = 12 and 15 (above valid 9..11) -> 0 */
    li      t0, 0x0C
    sb      t0, 5(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0, str_csd_v1_bl12

    li      t0, 0xFF                        /* CCC=0xF, READ_BL_LEN=15 */
    sb      t0, 5(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0, str_csd_v1_bl15

    /* 7. CSD v1.0 spec example: READ_BL_LEN=9, C_SIZE_MULT=3, C_SIZE=2000
     *    with realistic non-zero neighboring fields in shared bytes:
     *    csd[0][5:0], csd[5][7:4] CCC, csd[6][7:2] READ_BL_PARTIAL=1,
     *    csd[8][5:0], csd[9][7:2], csd[10][6:0].
     *    -> (2000 + 1) << (9 + 3 - 7) = 2001 * 32 = 64032 (0xFA20) */
    mv      a0, s0
    li      a1, 16
    call    test_memzero
    li      t0, 0x3F                        /* CSD_STRUCTURE=0, low bits non-zero */
    sb      t0, 0(s0)
    li      t0, 0xB9                        /* CCC low=0xB, READ_BL_LEN=9 */
    sb      t0, 5(s0)
    li      t0, 0xFD                        /* READ_BL_PARTIAL=1 & neighbors, C_SIZE[11:10]=01 */
    sb      t0, 6(s0)
    li      t0, 0xF4                        /* C_SIZE[9:2] */
    sb      t0, 7(s0)
    li      t0, 0x3F                        /* C_SIZE[1:0]=00, VDD_R_CURR=0x3F */
    sb      t0, 8(s0)
    li      t0, 0xFD                        /* VDD_W_CURR=0xFC, C_SIZE_MULT[2:1]=01 */
    sb      t0, 9(s0)
    li      t0, 0xFF                        /* C_SIZE_MULT[0]=1, ERASE_BLK_EN/SECTOR=0x7F */
    sb      t0, 10(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 64032, str_csd_v1_32mb

    /* 8. CSD v1.0 2 GiB max: READ_BL_LEN=10, C_SIZE_MULT=7, C_SIZE=4095
     *    with non-zero neighboring bits
     *    -> 4096 << (10 + 7 - 7) = 4,194,304 (0x00400000) */
    li      t0, 0x15
    sb      t0, 0(s0)
    li      t0, 0x5A
    sb      t0, 5(s0)
    li      t0, 0x83                        /* READ_BL_PARTIAL=1, C_SIZE[11:10]=11 */
    sb      t0, 6(s0)
    li      t0, 0xFF
    sb      t0, 7(s0)
    li      t0, 0xFF                        /* C_SIZE[1:0]=11, low bits non-zero */
    sb      t0, 8(s0)
    li      t0, 0xE3                        /* high bits non-zero, C_SIZE_MULT[2:1]=11 */
    sb      t0, 9(s0)
    li      t0, 0xBF                        /* C_SIZE_MULT[0]=1, low bits non-zero */
    sb      t0, 10(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0x00400000, str_csd_v1_2gb

    /* 9. CSD v1.0 max valid READ_BL_LEN=11, C_SIZE_MULT=0, C_SIZE=0 -> 16
     *    with all neighboring bits set to 1 to catch missing masks */
    mv      a0, s0
    li      a1, 16
    call    test_memzero
    li      t0, 0x3F
    sb      t0, 0(s0)
    li      t0, 0xFB                        /* CCC=0xF, READ_BL_LEN=11 */
    sb      t0, 5(s0)
    li      t0, 0xFC                        /* neighbors=1, C_SIZE[11:10]=00 */
    sb      t0, 6(s0)
    li      t0, 0x3F                        /* C_SIZE[1:0]=00, neighbors=1 */
    sb      t0, 8(s0)
    li      t0, 0xFC                        /* neighbors=1, C_SIZE_MULT[2:1]=00 */
    sb      t0, 9(s0)
    li      t0, 0x7F                        /* C_SIZE_MULT[0]=0, neighbors=1 */
    sb      t0, 10(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 16, str_csd_v1_bl11

    /* 9b. CSD v1.0 min valid shift: READ_BL_LEN=9, C_SIZE_MULT=0, C_SIZE=0
     *     -> (0 + 1) << (9 + 0 - 7) = 4 sectors (with non-zero neighbors) */
    li      t0, 0xF9                        /* CCC=0xF, READ_BL_LEN=9 */
    sb      t0, 5(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 4, str_csd_v1_min_shift

    /* 10. CSD v2.0 min SDHC: C_SIZE = 0x001010 (4112) -> 4,211,712 (0x404400) */
    mv      a0, s0
    li      a1, 16
    call    test_memzero
    li      t0, 0x40
    sb      t0, 0(s0)
    li      t0, 0x10
    sb      t0, 8(s0)
    sb      t0, 9(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 4211712, str_csd_v2_min_sdhc

    /* 10b. CSD v2.0 min SDXC: C_SIZE = 0x00FFFF -> 65536 * 1024 = 0x04000000 */
    li      t0, 0x7F                        /* CSD_STRUCTURE=1, low bits non-zero */
    sb      t0, 0(s0)
    li      t0, 0xC0                        /* csd[7][7:6]=11 masked, C_SIZE[21:16]=0 */
    sb      t0, 7(s0)
    li      t0, 0xFF
    sb      t0, 8(s0)
    sb      t0, 9(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0x04000000, str_csd_v2_min_sdxc

    /* 11. CSD v2.0 C_SIZE=0 with csd[7][7:6] = 0b11 masked -> 1024 */
    li      t0, 0xC0
    sb      t0, 7(s0)
    sb      zero, 8(s0)
    sb      zero, 9(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 1024, str_csd_v2_zero_mask

    /* 12. CSD v2.0 C_SIZE=0x3FFFFE (max non-wrapping) -> 0xFFFFFC00 */
    li      t0, 0x3F
    sb      t0, 7(s0)
    li      t0, 0xFF
    sb      t0, 8(s0)
    li      t0, 0xFE
    sb      t0, 9(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0xFFFFFC00, str_csd_v2_max_nowrap

    /* 13. CSD v2.0 C_SIZE=0x3FFFFF (2^32 wrap) -> clamped to 0xFFFFFFFF */
    li      t0, 0xFF
    sb      t0, 9(s0)
    mv      a0, s0
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 0xFFFFFFFF, str_csd_v2_clamp

    /* 14. Unaligned (+1) buffer: CSD v2.0 C_SIZE = 1 -> 2048 */
    mv      a0, s0
    li      a1, 20
    call    test_memzero
    li      t0, 0x40
    sb      t0, 1(s0)
    li      t0, 0x01
    sb      t0, 10(s0)
    addi    a0, s0, 1
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 2048, str_csd_unaligned

    /* 14b. Unaligned (+1) buffer: CSD v1.0 32 MB example -> 64032 */
    mv      a0, s0
    li      a1, 20
    call    test_memzero
    li      t0, 0xB9
    sb      t0, 6(s0)
    li      t0, 0xFD
    sb      t0, 7(s0)
    li      t0, 0xF4
    sb      t0, 8(s0)
    li      t0, 0x3F
    sb      t0, 9(s0)
    li      t0, 0xFD
    sb      t0, 10(s0)
    li      t0, 0xFF
    sb      t0, 11(s0)
    addi    a0, s0, 1
    TEST_CALL sd_parse_csd_sectors
    TEST_ASSERT_EQ_IMM a0, 64032, str_csd_v1_unaligned

    /* Verify buffer canaries remained intact */
    mv      a0, s0
    li      a1, 20
    la      a2, str_csd_canary
    call    test_canary_check

    la      a0, str_csd_pass
    call    test_pass

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_sd_csd_unit, . - test_sd_csd_unit


/* ============================================================================
 * .rodata — Test Labels
 * ============================================================================ */
.section .rodata

str_csd_null:           .asciz "sd_csd: null"
str_csd_ver2:           .asciz "sd_csd: struct_ver2"
str_csd_ver3:           .asciz "sd_csd: struct_ver3"
str_csd_v1_zero:        .asciz "sd_csd: v1_all_zero"
str_csd_v1_bl8:         .asciz "sd_csd: v1_bl_len_8"
str_csd_v1_bl12:        .asciz "sd_csd: v1_bl_len_12"
str_csd_v1_bl15:        .asciz "sd_csd: v1_bl_len_15"
str_csd_v1_32mb:        .asciz "sd_csd: v1_32mb_example"
str_csd_v1_2gb:         .asciz "sd_csd: v1_2gb_max"
str_csd_v1_bl11:        .asciz "sd_csd: v1_bl_len_11"
str_csd_v1_min_shift:   .asciz "sd_csd: v1_min_shift_4"
str_csd_v2_min_sdhc:    .asciz "sd_csd: v2_min_sdhc"
str_csd_v2_min_sdxc:    .asciz "sd_csd: v2_min_sdxc"
str_csd_v2_zero_mask:   .asciz "sd_csd: v2_csize0_mask"
str_csd_v2_max_nowrap:  .asciz "sd_csd: v2_max_nowrap"
str_csd_v2_clamp:       .asciz "sd_csd: v2_clamp_u32"
str_csd_unaligned:      .asciz "sd_csd: unaligned"
str_csd_v1_unaligned:   .asciz "sd_csd: v1_unaligned"
str_csd_canary:         .asciz "sd_csd: canary"
str_csd_pass:           .asciz "Tier 1 (bios sd_csd): sd_parse_csd_sectors"


/* ============================================================================
 * .bss — Guarded Scratch Buffer (20 B for aligned + +1 unaligned tests)
 * ============================================================================ */
.section .bss
    TEST_GUARDED_BUF sd_csd_ut_buf, 20
