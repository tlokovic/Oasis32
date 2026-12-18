/*
 * ============================================================================
 * GolfPaint .gfp v1 Format Codec — Tier 1 RAM Unit Tests (`gfp_format_test.S`)
 * ============================================================================
 * Pure RAM-only unit tests (zero SD I/O) linked into `disks/test_suite`.
 * Uses canary-guarded buffers in `.bss` and invokes every public routine via
 * `TEST_CALL` (enforcing ILP32 `sp` and `s0`-`s11` preservation).
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "gfp_format.h"
#include "test_harness.h"

.section .text

.global test_gfp_format_unit
.type   test_gfp_format_unit, @function
test_gfp_format_unit:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    la      s0, gfp_test_hdr

    /* Initialize buffer canaries */
    la      a0, gfp_test_hdr
    li      a1, GFP_HEADER_SIZE
    call    test_canary_init
    la      a0, gfp_test_meta_in
    li      a1, GFP_META_SIZE
    call    test_canary_init
    la      a0, gfp_test_meta_out
    li      a1, GFP_META_SIZE
    call    test_canary_init

    /* ------------------------------------------------------------------------
     * 1. gfp_meta_init defaults + NULL safety
     * ------------------------------------------------------------------------ */
    li      a0, 0
    TEST_CALL gfp_meta_init

    la      a0, gfp_test_meta_in
    TEST_CALL gfp_meta_init

    la      t0, gfp_test_meta_in
    lw      t1, GFP_META_OFF_WIDTH(t0)
    TEST_ASSERT_EQ_IMM t1, GFP_STD_WIDTH, str_gfp_fail_init_w
    lw      t1, GFP_META_OFF_HEIGHT(t0)
    TEST_ASSERT_EQ_IMM t1, GFP_STD_HEIGHT, str_gfp_fail_init_h
    lw      t1, GFP_META_OFF_TEE_X(t0)
    TEST_ASSERT_EQ_IMM t1, -1, str_gfp_fail_init_tx
    lw      t1, GFP_META_OFF_PIN_Y(t0)
    TEST_ASSERT_EQ_IMM t1, -1, str_gfp_fail_init_py
    lw      t1, GFP_META_OFF_PAR(t0)
    TEST_ASSERT_EQ_IMM t1, 0, str_gfp_fail_init_par
    lw      t1, GFP_META_OFF_BEST(t0)
    TEST_ASSERT_EQ_IMM t1, 0, str_gfp_fail_init_best

    /* ------------------------------------------------------------------------
     * 2. Round-trip encode -> decode (default unset tee/pin)
     * ------------------------------------------------------------------------ */
    la      a0, gfp_test_meta_in
    la      a1, gfp_test_hdr
    TEST_CALL gfp_hdr_encode
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gfp_fail_enc_def

    la      a0, gfp_test_hdr
    li      a1, GFP_STD_FILE_SIZE
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_STD_PAYLOAD_SIZE, str_gfp_fail_dec_def

    /* ------------------------------------------------------------------------
     * 3. Round-trip populated course (tee, pin, par, best)
     * ------------------------------------------------------------------------ */
    la      t0, gfp_test_meta_in
    li      t1, 100
    sw      t1, GFP_META_OFF_TEE_X(t0)
    li      t1, 400
    sw      t1, GFP_META_OFF_TEE_Y(t0)
    li      t1, 550
    sw      t1, GFP_META_OFF_PIN_X(t0)
    li      t1, 120
    sw      t1, GFP_META_OFF_PIN_Y(t0)
    li      t1, 3
    sw      t1, GFP_META_OFF_PAR(t0)
    li      t1, 2
    sw      t1, GFP_META_OFF_BEST(t0)

    la      a0, gfp_test_meta_in
    la      a1, gfp_test_hdr
    TEST_CALL gfp_hdr_encode
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gfp_fail_enc_pop

    la      a0, gfp_test_hdr
    li      a1, GFP_STD_FILE_SIZE
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_STD_PAYLOAD_SIZE, str_gfp_fail_dec_pop

    la      t0, gfp_test_meta_out
    lw      t1, GFP_META_OFF_TEE_X(t0)
    TEST_ASSERT_EQ_IMM t1, 100, str_gfp_fail_rt_tx
    lw      t1, GFP_META_OFF_TEE_Y(t0)
    TEST_ASSERT_EQ_IMM t1, 400, str_gfp_fail_rt_ty
    lw      t1, GFP_META_OFF_PIN_X(t0)
    TEST_ASSERT_EQ_IMM t1, 550, str_gfp_fail_rt_px
    lw      t1, GFP_META_OFF_PIN_Y(t0)
    TEST_ASSERT_EQ_IMM t1, 120, str_gfp_fail_rt_py
    lw      t1, GFP_META_OFF_PAR(t0)
    TEST_ASSERT_EQ_IMM t1, 3, str_gfp_fail_rt_par
    lw      t1, GFP_META_OFF_BEST(t0)
    TEST_ASSERT_EQ_IMM t1, 2, str_gfp_fail_rt_best

    /* ------------------------------------------------------------------------
     * 4. Non-multiple-of-8 width & single-negative-coord undefined
     *    w=13 -> row_bytes=2, h=5 -> payload=10, file_size=50
     * ------------------------------------------------------------------------ */
    la      t0, gfp_test_meta_in
    li      t1, 13
    sw      t1, GFP_META_OFF_WIDTH(t0)
    li      t1, 5
    sw      t1, GFP_META_OFF_HEIGHT(t0)
    li      t1, -1
    sw      t1, GFP_META_OFF_TEE_X(t0)
    li      t1, 999                     /* ignored since tee_x < 0 */
    sw      t1, GFP_META_OFF_TEE_Y(t0)
    li      t1, 999                     /* ignored since pin_y < 0 */
    sw      t1, GFP_META_OFF_PIN_X(t0)
    li      t1, -5
    sw      t1, GFP_META_OFF_PIN_Y(t0)

    la      a0, gfp_test_meta_in
    la      a1, gfp_test_hdr
    TEST_CALL gfp_hdr_encode
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gfp_fail_enc_odd

    la      a0, gfp_test_hdr
    li      a1, 50
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, 10, str_gfp_fail_dec_odd

    /* ------------------------------------------------------------------------
     * 5. Validation rejections (NULL, size, magic, version, dims, coords, ovf)
     * ------------------------------------------------------------------------ */
    /* NULL pointers */
    li      a0, 0
    la      a1, gfp_test_hdr
    TEST_CALL gfp_hdr_encode
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gfp_fail_null_enc

    la      a0, gfp_test_hdr
    li      a1, 50
    li      a2, 0
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gfp_fail_null_dec

    /* Reset valid 640x480 header in gfp_test_hdr */
    la      a0, gfp_test_meta_in
    TEST_CALL gfp_meta_init
    la      a0, gfp_test_meta_in
    la      a1, gfp_test_hdr
    TEST_CALL gfp_hdr_encode

    /* Too small (< 40) & size mismatch */
    la      a0, gfp_test_hdr
    li      a1, 39
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_ERR_SIZE, str_gfp_fail_small

    la      a0, gfp_test_hdr
    li      a1, GFP_STD_FILE_SIZE - 1
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_ERR_SIZE, str_gfp_fail_mismatch

    /* Bad magic */
    li      t1, 0x474D494F              /* "OIMG" instead of "OGFP" */
    sw      t1, GFP_HDR_OFF_MAGIC(s0)
    mv      a0, s0
    li      a1, GFP_STD_FILE_SIZE
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_ERR_MAGIC, str_gfp_fail_magic
    li      t1, GFP_MAGIC
    sw      t1, GFP_HDR_OFF_MAGIC(s0)

    /* Bad version (2) */
    li      t1, 2
    sw      t1, GFP_HDR_OFF_VERSION(s0)
    mv      a0, s0
    li      a1, GFP_STD_FILE_SIZE
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_ERR_VERSION, str_gfp_fail_ver
    li      t1, GFP_VERSION
    sw      t1, GFP_HDR_OFF_VERSION(s0)

    /* Zero width */
    sw      zero, GFP_HDR_OFF_WIDTH(s0)
    mv      a0, s0
    li      a1, GFP_STD_FILE_SIZE
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_ERR_DIMS, str_gfp_fail_dims

    /* Overflowing row_bytes * height */
    li      t1, 0x00100000
    sw      t1, GFP_HDR_OFF_WIDTH(s0)
    li      t1, 0x00010000
    sw      t1, GFP_HDR_OFF_HEIGHT(s0)
    mv      a0, s0
    li      a1, GFP_HEADER_SIZE
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_ERR_SIZE, str_gfp_fail_ovf

    /* Restore 640x480 and test OOB tee (640, 0) & OOB pin (0, 480) */
    li      t1, GFP_STD_WIDTH
    sw      t1, GFP_HDR_OFF_WIDTH(s0)
    li      t1, GFP_STD_HEIGHT
    sw      t1, GFP_HDR_OFF_HEIGHT(s0)
    li      t1, GFP_STD_WIDTH
    sw      t1, GFP_HDR_OFF_TEE_X(s0)
    sw      zero, GFP_HDR_OFF_TEE_Y(s0)
    mv      a0, s0
    li      a1, GFP_STD_FILE_SIZE
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_ERR_COORDS, str_gfp_fail_oob_tee

    li      t1, -1
    sw      t1, GFP_HDR_OFF_TEE_X(s0)
    sw      zero, GFP_HDR_OFF_PIN_X(s0)
    li      t1, GFP_STD_HEIGHT
    sw      t1, GFP_HDR_OFF_PIN_Y(s0)
    mv      a0, s0
    li      a1, GFP_STD_FILE_SIZE
    la      a2, gfp_test_meta_out
    TEST_CALL gfp_hdr_decode
    TEST_ASSERT_EQ_IMM a0, GFP_ERR_COORDS, str_gfp_fail_oob_pin

    /* Verify encode also rejects OOB pin */
    la      t0, gfp_test_meta_in
    sw      zero, GFP_META_OFF_PIN_X(t0)
    li      t1, GFP_STD_HEIGHT
    sw      t1, GFP_META_OFF_PIN_Y(t0)
    la      a0, gfp_test_meta_in
    la      a1, gfp_test_hdr
    TEST_CALL gfp_hdr_encode
    TEST_ASSERT_EQ_IMM a0, GFP_ERR_COORDS, str_gfp_fail_enc_oob

    /* Verify canaries */
    la      a0, gfp_test_hdr
    li      a1, GFP_HEADER_SIZE
    la      a2, str_gfp_fail_canary
    call    test_canary_check
    la      a0, gfp_test_meta_in
    li      a1, GFP_META_SIZE
    la      a2, str_gfp_fail_canary
    call    test_canary_check
    la      a0, gfp_test_meta_out
    li      a1, GFP_META_SIZE
    la      a2, str_gfp_fail_canary
    call    test_canary_check

    la      a0, str_pass_gfp
    call    test_pass

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_gfp_format_unit, . - test_gfp_format_unit

.section .rodata
str_pass_gfp:            .asciz "Tier 1 (gfp-format) unit tests"
str_gfp_fail_init_w:     .asciz "gfp init: width"
str_gfp_fail_init_h:     .asciz "gfp init: height"
str_gfp_fail_init_tx:    .asciz "gfp init: tee_x"
str_gfp_fail_init_py:    .asciz "gfp init: pin_y"
str_gfp_fail_init_par:   .asciz "gfp init: par"
str_gfp_fail_init_best:  .asciz "gfp init: best"
str_gfp_fail_enc_def:    .asciz "gfp enc: default"
str_gfp_fail_dec_def:    .asciz "gfp dec: default"
str_gfp_fail_enc_pop:    .asciz "gfp enc: populated"
str_gfp_fail_dec_pop:    .asciz "gfp dec: populated"
str_gfp_fail_rt_tx:      .asciz "gfp rt: tee_x"
str_gfp_fail_rt_ty:      .asciz "gfp rt: tee_y"
str_gfp_fail_rt_px:      .asciz "gfp rt: pin_x"
str_gfp_fail_rt_py:      .asciz "gfp rt: pin_y"
str_gfp_fail_rt_par:     .asciz "gfp rt: par"
str_gfp_fail_rt_best:    .asciz "gfp rt: best"
str_gfp_fail_enc_odd:    .asciz "gfp enc: odd dims"
str_gfp_fail_dec_odd:    .asciz "gfp dec: odd dims"
str_gfp_fail_null_enc:   .asciz "gfp null: encode"
str_gfp_fail_null_dec:   .asciz "gfp null: decode"
str_gfp_fail_small:      .asciz "gfp err: small"
str_gfp_fail_mismatch:   .asciz "gfp err: size mismatch"
str_gfp_fail_magic:      .asciz "gfp err: magic"
str_gfp_fail_ver:        .asciz "gfp err: version"
str_gfp_fail_dims:       .asciz "gfp err: zero dims"
str_gfp_fail_ovf:        .asciz "gfp err: overflow"
str_gfp_fail_oob_tee:    .asciz "gfp err: oob tee"
str_gfp_fail_oob_pin:    .asciz "gfp err: oob pin"
str_gfp_fail_enc_oob:    .asciz "gfp enc: oob pin"
str_gfp_fail_canary:     .asciz "gfp canary"

.section .bss
TEST_GUARDED_BUF gfp_test_hdr, GFP_HEADER_SIZE
TEST_GUARDED_BUF gfp_test_meta_in, GFP_META_SIZE
TEST_GUARDED_BUF gfp_test_meta_out, GFP_META_SIZE
