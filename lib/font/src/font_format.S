/*
 * ============================================================================
 * Oasis32 Custom Font Format Library (`oasis32_font`)
 * ============================================================================
 * Pure leaf helpers for validating and writing `.font` v1 headers.
 * Byte-wise accesses are used so unaligned caller buffers never trap.
 *
 * Reference: docs/helpfiles/font-format.txt, lib/font/include/font_format.h
 * ============================================================================
 */

#include "font_format.h"

/* ----------------------------------------------------------------------------
 * font_validate_buf(a0 = buf_ptr, a1 = len) -> a0
 *   Validates that [buf_ptr, buf_ptr + len) is a well-formed `.font` v1 image:
 *     - buf_ptr != NULL
 *     - len == FONT_FILE_SIZE (2056)
 *     - bytes [0..3] == 'F', 'O', 'N', 'T'
 *     - byte  [4]    == FONT_FORMAT_VERSION (1)
 *     - bytes [5..7] == 0, 0, 0
 *   Returns ERR_OK (0) on success, ERR_INVALID_ARG (-2) otherwise.
 * ---------------------------------------------------------------------------- */
.section .text.font_validate_buf, "ax", @progbits
.global font_validate_buf
.type   font_validate_buf, @function
font_validate_buf:
    beqz    a0, .Lfv_invalid
    li      t0, FONT_FILE_SIZE
    bne     a1, t0, .Lfv_invalid

    lbu     t0, 0(a0)
    li      t1, 'F'
    bne     t0, t1, .Lfv_invalid

    lbu     t0, 1(a0)
    li      t1, 'O'
    bne     t0, t1, .Lfv_invalid

    lbu     t0, 2(a0)
    li      t1, 'N'
    bne     t0, t1, .Lfv_invalid

    lbu     t0, 3(a0)
    li      t1, 'T'
    bne     t0, t1, .Lfv_invalid

    lbu     t0, FONT_HEADER_OFF_VERSION(a0)
    li      t1, FONT_FORMAT_VERSION
    bne     t0, t1, .Lfv_invalid

    lbu     t0, 5(a0)
    lbu     t1, 6(a0)
    or      t0, t0, t1
    lbu     t1, 7(a0)
    or      t0, t0, t1
    bnez    t0, .Lfv_invalid

    li      a0, ERR_OK
    ret

.Lfv_invalid:
    li      a0, ERR_INVALID_ARG
    ret
.size font_validate_buf, . - font_validate_buf

/* ----------------------------------------------------------------------------
 * font_write_header(a0 = dst_ptr) -> a0
 *   Writes the 8-byte `.font` v1 header ("FONT", version=1, reserved=0,0,0)
 *   to `dst_ptr`.
 *   Returns ERR_OK (0) on success, ERR_INVALID_ARG (-2) if dst_ptr == NULL.
 * ---------------------------------------------------------------------------- */
.section .text.font_write_header, "ax", @progbits
.global font_write_header
.type   font_write_header, @function
font_write_header:
    beqz    a0, .Lfwh_invalid

    li      t0, 'F'
    sb      t0, 0(a0)
    li      t0, 'O'
    sb      t0, 1(a0)
    li      t0, 'N'
    sb      t0, 2(a0)
    li      t0, 'T'
    sb      t0, 3(a0)
    li      t0, FONT_FORMAT_VERSION
    sb      t0, FONT_HEADER_OFF_VERSION(a0)
    sb      zero, 5(a0)
    sb      zero, 6(a0)
    sb      zero, 7(a0)

    li      a0, ERR_OK
    ret

.Lfwh_invalid:
    li      a0, ERR_INVALID_ARG
    ret
.size font_write_header, . - font_write_header
