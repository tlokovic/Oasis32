/*
 * ============================================================================
 * Oasis32 GolfPaint — Pure .gfp v1 Header Codec (`gfp_format.S`)
 * ============================================================================
 * Pure RV32IMAC leaf functions with zero BIOS/DOS dependencies and zero
 * `.data`/`.bss`. All struct/buffer pointers must be 4-byte aligned.
 *
 * Reference: docs/helpfiles/gfp-format.txt
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "gfp_format.h"

/* ============================================================================
 * Public: gfp_meta_init(a0 = meta)
 *   Initializes `gfp_meta` to a blank 640x480 course (tee/pin = -1, par/best=0).
 * ============================================================================ */
.section .text.gfp_meta_init, "ax", @progbits
.global gfp_meta_init
.type   gfp_meta_init, @function
gfp_meta_init:
    beqz    a0, 1f
    li      t0, GFP_STD_WIDTH
    li      t1, GFP_STD_HEIGHT
    li      t2, -1
    sw      t0, GFP_META_OFF_WIDTH(a0)
    sw      t1, GFP_META_OFF_HEIGHT(a0)
    sw      t2, GFP_META_OFF_TEE_X(a0)
    sw      t2, GFP_META_OFF_TEE_Y(a0)
    sw      t2, GFP_META_OFF_PIN_X(a0)
    sw      t2, GFP_META_OFF_PIN_Y(a0)
    sw      zero, GFP_META_OFF_PAR(a0)
    sw      zero, GFP_META_OFF_BEST(a0)
1:
    ret
.size gfp_meta_init, . - gfp_meta_init

/* ============================================================================
 * Public: gfp_hdr_encode(a0 = meta, a1 = dst_40b) -> a0 = ERR_OK or < 0
 *   Validates `meta` and writes a 40-byte `.gfp` v1 header to `dst_40b`.
 * ============================================================================ */
.section .text.gfp_hdr_encode, "ax", @progbits
.global gfp_hdr_encode
.type   gfp_hdr_encode, @function
gfp_hdr_encode:
    beqz    a0, .Lghe_inv
    beqz    a1, .Lghe_inv

    lw      t0, GFP_META_OFF_WIDTH(a0)
    lw      t1, GFP_META_OFF_HEIGHT(a0)
    beqz    t0, .Lghe_dims
    beqz    t1, .Lghe_dims

    /* Validate tee: either < 0 (undefined) or in [0, w) x [0, h) */
    lw      t2, GFP_META_OFF_TEE_X(a0)
    lw      t3, GFP_META_OFF_TEE_Y(a0)
    bltz    t2, .Lghe_check_pin
    bltz    t3, .Lghe_check_pin
    bgeu    t2, t0, .Lghe_coords
    bgeu    t3, t1, .Lghe_coords

.Lghe_check_pin:
    /* Validate pin: either < 0 (undefined) or in [0, w) x [0, h) */
    lw      t4, GFP_META_OFF_PIN_X(a0)
    lw      t5, GFP_META_OFF_PIN_Y(a0)
    bltz    t4, .Lghe_write
    bltz    t5, .Lghe_write
    bgeu    t4, t0, .Lghe_coords
    bgeu    t5, t1, .Lghe_coords

.Lghe_write:
    li      t6, GFP_MAGIC
    sw      t6, GFP_HDR_OFF_MAGIC(a1)
    li      t6, GFP_VERSION
    sw      t6, GFP_HDR_OFF_VERSION(a1)
    sw      t0, GFP_HDR_OFF_WIDTH(a1)
    sw      t1, GFP_HDR_OFF_HEIGHT(a1)
    sw      t2, GFP_HDR_OFF_TEE_X(a1)
    sw      t3, GFP_HDR_OFF_TEE_Y(a1)
    sw      t4, GFP_HDR_OFF_PIN_X(a1)
    sw      t5, GFP_HDR_OFF_PIN_Y(a1)
    lw      t0, GFP_META_OFF_PAR(a0)
    lw      t1, GFP_META_OFF_BEST(a0)
    sw      t0, GFP_HDR_OFF_PAR(a1)
    sw      t1, GFP_HDR_OFF_BEST(a1)
    li      a0, ERR_OK
    ret

.Lghe_inv:
    li      a0, ERR_INVALID_ARG
    ret
.Lghe_dims:
    li      a0, GFP_ERR_DIMS
    ret
.Lghe_coords:
    li      a0, GFP_ERR_COORDS
    ret
.size gfp_hdr_encode, . - gfp_hdr_encode

/* ============================================================================
 * Public: gfp_hdr_decode(a0 = src_40b, a1 = file_size, a2 = out_meta)
 *           -> a0 = payload_size (>= 0) or < 0 on error
 *   Validates all `.gfp` v1 header rules against `file_size`. On error,
 *   `out_meta` is left untouched.
 * ============================================================================ */
.section .text.gfp_hdr_decode, "ax", @progbits
.global gfp_hdr_decode
.type   gfp_hdr_decode, @function
gfp_hdr_decode:
    beqz    a0, .Lghd_inv
    beqz    a2, .Lghd_inv

    /* Rule 1: file_size >= 40 */
    li      t0, GFP_HEADER_SIZE
    bltu    a1, t0, .Lghd_size

    /* Rule 2: magic == "OGFP" */
    lw      t0, GFP_HDR_OFF_MAGIC(a0)
    li      t1, GFP_MAGIC
    bne     t0, t1, .Lghd_magic

    /* Rule 3: version == 1 */
    lw      t0, GFP_HDR_OFF_VERSION(a0)
    li      t1, GFP_VERSION
    bne     t0, t1, .Lghd_ver

    /* Rule 4: width > 0 && height > 0 */
    lw      t0, GFP_HDR_OFF_WIDTH(a0)
    lw      t1, GFP_HDR_OFF_HEIGHT(a0)
    beqz    t0, .Lghd_dims
    beqz    t1, .Lghd_dims

    /* Rule 5: overflow-safe row_bytes = ((w - 1) >> 3) + 1;
     *         payload_size = row_bytes * h; file_size == 40 + payload_size */
    addi    t2, t0, -1
    srli    t2, t2, 3
    addi    t2, t2, 1                   /* row_bytes */
    mulhu   t3, t2, t1                  /* high 32 bits of product */
    bnez    t3, .Lghd_size              /* overflow */
    mul     t2, t2, t1                  /* t2 = payload_size */
    addi    t3, t2, GFP_HEADER_SIZE
    bltu    t3, t2, .Lghd_size          /* 40 + payload_size overflow */
    bne     t3, a1, .Lghd_size          /* file_size mismatch */

    /* Rule 6: tee undefined (< 0) or in [0, w) x [0, h) */
    lw      t3, GFP_HDR_OFF_TEE_X(a0)
    lw      t4, GFP_HDR_OFF_TEE_Y(a0)
    bltz    t3, .Lghd_check_pin
    bltz    t4, .Lghd_check_pin
    bgeu    t3, t0, .Lghd_coords
    bgeu    t4, t1, .Lghd_coords

.Lghd_check_pin:
    /* Rule 7: pin undefined (< 0) or in [0, w) x [0, h) */
    lw      t5, GFP_HDR_OFF_PIN_X(a0)
    lw      t6, GFP_HDR_OFF_PIN_Y(a0)
    bltz    t5, .Lghd_ok
    bltz    t6, .Lghd_ok
    bgeu    t5, t0, .Lghd_coords
    bgeu    t6, t1, .Lghd_coords

.Lghd_ok:
    sw      t0, GFP_META_OFF_WIDTH(a2)
    sw      t1, GFP_META_OFF_HEIGHT(a2)
    sw      t3, GFP_META_OFF_TEE_X(a2)
    sw      t4, GFP_META_OFF_TEE_Y(a2)
    sw      t5, GFP_META_OFF_PIN_X(a2)
    sw      t6, GFP_META_OFF_PIN_Y(a2)
    lw      t0, GFP_HDR_OFF_PAR(a0)
    lw      t1, GFP_HDR_OFF_BEST(a0)
    sw      t0, GFP_META_OFF_PAR(a2)
    sw      t1, GFP_META_OFF_BEST(a2)
    mv      a0, t2                      /* return payload_size */
    ret

.Lghd_inv:
    li      a0, ERR_INVALID_ARG
    ret
.Lghd_size:
    li      a0, GFP_ERR_SIZE
    ret
.Lghd_magic:
    li      a0, GFP_ERR_MAGIC
    ret
.Lghd_ver:
    li      a0, GFP_ERR_VERSION
    ret
.Lghd_dims:
    li      a0, GFP_ERR_DIMS
    ret
.Lghd_coords:
    li      a0, GFP_ERR_COORDS
    ret
.size gfp_hdr_decode, . - gfp_hdr_decode
