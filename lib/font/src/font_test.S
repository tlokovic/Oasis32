/*
 * ============================================================================
 * Oasis32 Font Format Library (`oasis32_font`) — Tier 1 Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Covers positive and negative cases for `font_write_header` and
 * `font_validate_buf`, including unaligned buffers, length boundaries,
 * bad magic bytes, unsupported versions, and non-zero reserved bytes.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "font_format.h"
#include "test_harness.h"

.section .text

.global test_font_unit
.type   test_font_unit, @function
test_font_unit:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    la      a0, font_test_buf
    li      a1, (FONT_FILE_SIZE + 4)
    call    test_canary_init

    /* ------------------------------------------------------------------------
     * 10.1 — font_write_header: NULL rejected
     * ------------------------------------------------------------------------ */
    li      a0, 0
    TEST_CALL font_write_header
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_wh_null

    /* ------------------------------------------------------------------------
     * 10.2 — font_write_header: poison buffer first, verify exact header bytes
     *        and that payload byte [8] is untouched
     * ------------------------------------------------------------------------ */
    la      s0, font_test_buf
    li      t0, 0xAA
    li      t1, 0
    li      t2, 16
.Lf10_poison:
    bgeu    t1, t2, .Lf10_poison_done
    add     t3, s0, t1
    sb      t0, 0(t3)
    addi    t1, t1, 1
    j       .Lf10_poison
.Lf10_poison_done:

    mv      a0, s0
    TEST_CALL font_write_header
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_f10_wh_ok

    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, 'F', str_f10_wh_b0
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, 'O', str_f10_wh_b1
    lbu     t0, 2(s0)
    TEST_ASSERT_EQ_IMM t0, 'N', str_f10_wh_b2
    lbu     t0, 3(s0)
    TEST_ASSERT_EQ_IMM t0, 'T', str_f10_wh_b3
    lbu     t0, 4(s0)
    TEST_ASSERT_EQ_IMM t0, FONT_FORMAT_VERSION, str_f10_wh_ver
    lbu     t0, 5(s0)
    TEST_ASSERT_EQ_IMM t0, 0, str_f10_wh_r0
    lbu     t0, 6(s0)
    TEST_ASSERT_EQ_IMM t0, 0, str_f10_wh_r1
    lbu     t0, 7(s0)
    TEST_ASSERT_EQ_IMM t0, 0, str_f10_wh_r2
    lbu     t0, 8(s0)
    TEST_ASSERT_EQ_IMM t0, 0xAA, str_f10_wh_pay8

    /* ------------------------------------------------------------------------
     * 10.3 — font_validate_buf: valid buffer (zeros and arbitrary payload)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_f10_val_ok

    /* Fill payload with non-zero bytes and revalidate */
    li      t0, 0xA5
    sb      t0, FONT_HEADER_OFF_DATA(s0)
    li      t0, 0xFF
    li      t1, FONT_FILE_SIZE - 1
    add     t1, s0, t1
    sb      t0, 0(t1)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_f10_val_payload

    /* ------------------------------------------------------------------------
     * 10.4 — Unaligned buffer (+1 offset) succeeds for both functions
     * ------------------------------------------------------------------------ */
    addi    a0, s0, 1
    TEST_CALL font_write_header
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_f10_unalign_wh

    addi    a0, s0, 1
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_f10_unalign_val

    /* Restore valid header at aligned s0 for negative tests below */
    mv      a0, s0
    TEST_CALL font_write_header
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_f10_restore

    /* ------------------------------------------------------------------------
     * 10.5 — Negative: NULL buffer & wrong lengths
     * ------------------------------------------------------------------------ */
    li      a0, 0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_val_null

    mv      a0, s0
    li      a1, 0
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_len_0

    mv      a0, s0
    li      a1, FONT_HEADER_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_len_hdr

    mv      a0, s0
    li      a1, FONT_FILE_SIZE - 1
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_len_short

    mv      a0, s0
    li      a1, FONT_FILE_SIZE + 1
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_len_long

    mv      a0, s0
    li      a1, -1
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_len_max

    /* ------------------------------------------------------------------------
     * 10.6 — Negative: each magic byte corrupted
     * ------------------------------------------------------------------------ */
    li      t0, 'f'
    sb      t0, 0(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_magic_b0
    li      t0, 'F'
    sb      t0, 0(s0)

    li      t0, '0'
    sb      t0, 1(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_magic_b1
    li      t0, 'O'
    sb      t0, 1(s0)

    li      t0, 'M'
    sb      t0, 2(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_magic_b2
    li      t0, 'N'
    sb      t0, 2(s0)

    li      t0, 'X'
    sb      t0, 3(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_magic_b3
    li      t0, 'T'
    sb      t0, 3(s0)

    /* ------------------------------------------------------------------------
     * 10.7 — Negative: bad version (0 and 2)
     * ------------------------------------------------------------------------ */
    sb      zero, 4(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_ver_0

    li      t0, 2
    sb      t0, 4(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_ver_2

    li      t0, 0xFF
    sb      t0, 4(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_ver_ff

    li      t0, FONT_FORMAT_VERSION
    sb      t0, 4(s0)

    /* ------------------------------------------------------------------------
     * 10.8 — Negative: non-zero reserved bytes (5, 6, 7)
     * ------------------------------------------------------------------------ */
    li      t0, 1
    sb      t0, 5(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_rsv_5
    sb      zero, 5(s0)

    li      t0, 1
    sb      t0, 6(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_rsv_6
    sb      zero, 6(s0)

    li      t0, 0x80
    sb      t0, 7(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_rsv_7
    sb      zero, 7(s0)

    /* Final sanity check: restored buffer validates again */
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    TEST_CALL font_validate_buf
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_f10_final_ok

    la      a0, font_test_buf
    li      a1, (FONT_FILE_SIZE + 4)
    la      a2, str_f10_can_buf
    call    test_canary_check

    la      a0, str_phase10_ok
    call    test_pass

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_font_unit, . - test_font_unit

.section .rodata
str_phase10_ok:     .asciz "Tier 1: oasis32_font unit tests"
str_f10_wh_null:    .asciz "10.1 font_write_header(NULL)"
str_f10_wh_ok:      .asciz "10.2 font_write_header(buf)"
str_f10_wh_b0:      .asciz "10.2 header[0] == 'F'"
str_f10_wh_b1:      .asciz "10.2 header[1] == 'O'"
str_f10_wh_b2:      .asciz "10.2 header[2] == 'N'"
str_f10_wh_b3:      .asciz "10.2 header[3] == 'T'"
str_f10_wh_ver:     .asciz "10.2 header[4] == version"
str_f10_wh_r0:      .asciz "10.2 header[5] == 0"
str_f10_wh_r1:      .asciz "10.2 header[6] == 0"
str_f10_wh_r2:      .asciz "10.2 header[7] == 0"
str_f10_wh_pay8:    .asciz "10.2 payload[0] untouched"
str_f10_val_ok:     .asciz "10.3 font_validate_buf valid"
str_f10_val_payload:.asciz "10.3 font_validate_buf payload"
str_f10_unalign_wh: .asciz "10.4 unaligned font_write_header"
str_f10_unalign_val:.asciz "10.4 unaligned font_validate_buf"
str_f10_restore:    .asciz "10.4 restore header"
str_f10_val_null:   .asciz "10.5 validate NULL"
str_f10_len_0:      .asciz "10.5 len == 0"
str_f10_len_hdr:    .asciz "10.5 len == 8"
str_f10_len_short:  .asciz "10.5 len == 2055"
str_f10_len_long:   .asciz "10.5 len == 2057"
str_f10_len_max:    .asciz "10.5 len == 0xFFFFFFFF"
str_f10_magic_b0:   .asciz "10.6 bad magic[0]"
str_f10_magic_b1:   .asciz "10.6 bad magic[1]"
str_f10_magic_b2:   .asciz "10.6 bad magic[2]"
str_f10_magic_b3:   .asciz "10.6 bad magic[3]"
str_f10_ver_0:      .asciz "10.7 version == 0"
str_f10_ver_2:      .asciz "10.7 version == 2"
str_f10_ver_ff:     .asciz "10.7 version == 0xFF"
str_f10_rsv_5:      .asciz "10.8 reserved[0] != 0"
str_f10_rsv_6:      .asciz "10.8 reserved[1] != 0"
str_f10_rsv_7:      .asciz "10.8 reserved[2] != 0"
str_f10_final_ok:   .asciz "10.8 restored valid"
str_f10_can_buf:    .asciz "canary: font_test_buf"

.section .bss
TEST_GUARDED_BUF font_test_buf, (FONT_FILE_SIZE + 4)
