/*
 * ============================================================================
 * Oasis32 Font Format Library (`oasis32_font`) — Phase 10 Unit Tests
 * ============================================================================
 * Linked into `disks/oafs_test` (never linked into user tools).
 * Covers positive and negative cases for `font_write_header` and
 * `font_validate_buf`, including unaligned buffers, length boundaries,
 * bad magic bytes, unsupported versions, and non-zero reserved bytes.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "font_format.h"

.macro FASSERT_EQ_IMM got, imm, lbl
    mv      t5, \got
    li      t6, \imm
    beq     t5, t6, 1f
    la      a0, \lbl
    mv      a1, t5
    mv      a2, t6
    j       test_fail
1:
.endm

.section .text

.global test_phase10_font
.type   test_phase10_font, @function
test_phase10_font:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    /* ------------------------------------------------------------------------
     * 10.1 — font_write_header: NULL rejected
     * ------------------------------------------------------------------------ */
    li      a0, 0
    call    font_write_header
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_wh_null

    /* ------------------------------------------------------------------------
     * 10.2 — font_write_header: valid aligned buffer + exact header bytes
     * ------------------------------------------------------------------------ */
    la      s0, font_test_buf
    mv      a0, s0
    call    font_write_header
    FASSERT_EQ_IMM a0, ERR_OK, str_f10_wh_ok

    lbu     t0, 0(s0)
    FASSERT_EQ_IMM t0, 'F', str_f10_wh_b0
    lbu     t0, 1(s0)
    FASSERT_EQ_IMM t0, 'O', str_f10_wh_b1
    lbu     t0, 2(s0)
    FASSERT_EQ_IMM t0, 'N', str_f10_wh_b2
    lbu     t0, 3(s0)
    FASSERT_EQ_IMM t0, 'T', str_f10_wh_b3
    lbu     t0, 4(s0)
    FASSERT_EQ_IMM t0, FONT_FORMAT_VERSION, str_f10_wh_ver
    lbu     t0, 5(s0)
    FASSERT_EQ_IMM t0, 0, str_f10_wh_r0
    lbu     t0, 6(s0)
    FASSERT_EQ_IMM t0, 0, str_f10_wh_r1
    lbu     t0, 7(s0)
    FASSERT_EQ_IMM t0, 0, str_f10_wh_r2

    /* ------------------------------------------------------------------------
     * 10.3 — font_validate_buf: valid buffer (zeros and arbitrary payload)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_OK, str_f10_val_ok

    /* Fill payload with non-zero bytes and revalidate */
    li      t0, 0xA5
    sb      t0, FONT_HEADER_OFF_DATA(s0)
    li      t0, 0xFF
    li      t1, FONT_FILE_SIZE - 1
    add     t1, s0, t1
    sb      t0, 0(t1)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_OK, str_f10_val_payload

    /* ------------------------------------------------------------------------
     * 10.4 — Unaligned buffer (+1 offset) succeeds for both functions
     * ------------------------------------------------------------------------ */
    addi    a0, s0, 1
    call    font_write_header
    FASSERT_EQ_IMM a0, ERR_OK, str_f10_unalign_wh

    addi    a0, s0, 1
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_OK, str_f10_unalign_val

    /* Restore valid header at aligned s0 for negative tests below */
    mv      a0, s0
    call    font_write_header
    FASSERT_EQ_IMM a0, ERR_OK, str_f10_restore

    /* ------------------------------------------------------------------------
     * 10.5 — Negative: NULL buffer & wrong lengths
     * ------------------------------------------------------------------------ */
    li      a0, 0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_val_null

    mv      a0, s0
    li      a1, 0
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_len_0

    mv      a0, s0
    li      a1, FONT_HEADER_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_len_hdr

    mv      a0, s0
    li      a1, FONT_FILE_SIZE - 1
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_len_short

    mv      a0, s0
    li      a1, FONT_FILE_SIZE + 1
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_len_long

    /* ------------------------------------------------------------------------
     * 10.6 — Negative: each magic byte corrupted
     * ------------------------------------------------------------------------ */
    li      t0, 'f'
    sb      t0, 0(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_magic_b0
    li      t0, 'F'
    sb      t0, 0(s0)

    li      t0, '0'
    sb      t0, 1(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_magic_b1
    li      t0, 'O'
    sb      t0, 1(s0)

    li      t0, 'M'
    sb      t0, 2(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_magic_b2
    li      t0, 'N'
    sb      t0, 2(s0)

    li      t0, 'X'
    sb      t0, 3(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_magic_b3
    li      t0, 'T'
    sb      t0, 3(s0)

    /* ------------------------------------------------------------------------
     * 10.7 — Negative: bad version (0 and 2)
     * ------------------------------------------------------------------------ */
    sb      zero, 4(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_ver_0

    li      t0, 2
    sb      t0, 4(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_ver_2

    li      t0, FONT_FORMAT_VERSION
    sb      t0, 4(s0)

    /* ------------------------------------------------------------------------
     * 10.8 — Negative: non-zero reserved bytes (5, 6, 7)
     * ------------------------------------------------------------------------ */
    li      t0, 1
    sb      t0, 5(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_rsv_5
    sb      zero, 5(s0)

    li      t0, 1
    sb      t0, 6(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_rsv_6
    sb      zero, 6(s0)

    li      t0, 0x80
    sb      t0, 7(s0)
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_f10_rsv_7
    sb      zero, 7(s0)

    /* Final sanity check: restored buffer validates again */
    mv      a0, s0
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    FASSERT_EQ_IMM a0, ERR_OK, str_f10_final_ok

    la      a0, str_phase10_ok
    call    test_pass

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_phase10_font, . - test_phase10_font

.section .rodata
str_phase10_ok:     .asciz "Phase 10: oasis32_font unit tests"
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
str_f10_magic_b0:   .asciz "10.6 bad magic[0]"
str_f10_magic_b1:   .asciz "10.6 bad magic[1]"
str_f10_magic_b2:   .asciz "10.6 bad magic[2]"
str_f10_magic_b3:   .asciz "10.6 bad magic[3]"
str_f10_ver_0:      .asciz "10.7 version == 0"
str_f10_ver_2:      .asciz "10.7 version == 2"
str_f10_rsv_5:      .asciz "10.8 reserved[0] != 0"
str_f10_rsv_6:      .asciz "10.8 reserved[1] != 0"
str_f10_rsv_7:      .asciz "10.8 reserved[2] != 0"
str_f10_final_ok:   .asciz "10.8 restored valid"

.section .bss
.balign 4
font_test_buf:      .space (FONT_FILE_SIZE + 4)
