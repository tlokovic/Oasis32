/*
 * ============================================================================
 * Oasis32 GolfPaint — .gfp v1 Binary Format Header (`gfp_format.h`)
 * ============================================================================
 * Pure #define header usable from RISC-V `.S` assembly.
 *
 * Binary header layout (40 bytes = 0x28, little-endian, 4-byte aligned):
 *   +0x00  uint32_t  magic    "OGFP" (0x5046474F)
 *   +0x04  uint32_t  version  1
 *   +0x08  uint32_t  width    > 0 (640 standard)
 *   +0x0C  uint32_t  height   > 0 (480 standard)
 *   +0x10  int32_t   tee_x    0..width-1, or < 0 if undefined
 *   +0x14  int32_t   tee_y    0..height-1, or < 0 if undefined
 *   +0x18  int32_t   pin_x    0..width-1, or < 0 if undefined
 *   +0x1C  int32_t   pin_y    0..height-1, or < 0 if undefined
 *   +0x20  uint32_t  par      0 = TBD
 *   +0x24  uint32_t  best     0 = not yet completed
 *   +0x28  uint8[]   data     row_bytes * height (38,400 B for 640x480)
 *
 * Public functions (in `gfp_format.S`, RV32IMAC pure leaf, zero BIOS/DOS deps):
 *   - gfp_meta_init(a0 = meta)
 *   - gfp_hdr_encode(a0 = meta, a1 = dst_40b) -> a0 = ERR_OK (0) or < 0
 *   - gfp_hdr_decode(a0 = src_40b, a1 = file_size, a2 = out_meta)
 *       -> a0 = payload_size (>= 0) or < 0
 *
 * Reference: docs/helpfiles/gfp-format.txt
 * ============================================================================
 */

#ifndef OASIS32_GFP_FORMAT_H
#define OASIS32_GFP_FORMAT_H

/* ----------------------------------------------------------------------------
 * On-Disk Header Constants (40 bytes = 0x28)
 * ---------------------------------------------------------------------------- */
#define GFP_MAGIC                   0x5046474F  /* "OGFP" little-endian */
#define GFP_VERSION                 1
#define GFP_HEADER_SIZE             40
#define GFP_STD_WIDTH               640
#define GFP_STD_HEIGHT              480
#define GFP_STD_PAYLOAD_SIZE        38400       /* 80 * 480 */
#define GFP_STD_FILE_SIZE           38440       /* 40 + 38,400 */

#define GFP_HDR_OFF_MAGIC           0x00
#define GFP_HDR_OFF_VERSION         0x04
#define GFP_HDR_OFF_WIDTH           0x08
#define GFP_HDR_OFF_HEIGHT          0x0C
#define GFP_HDR_OFF_TEE_X           0x10
#define GFP_HDR_OFF_TEE_Y           0x14
#define GFP_HDR_OFF_PIN_X           0x18
#define GFP_HDR_OFF_PIN_Y           0x1C
#define GFP_HDR_OFF_PAR             0x20
#define GFP_HDR_OFF_BEST            0x24

/* ----------------------------------------------------------------------------
 * In-Memory Metadata Struct (`gfp_meta`, 32 bytes, 4-byte aligned)
 * ---------------------------------------------------------------------------- */
#define GFP_META_OFF_WIDTH          0x00
#define GFP_META_OFF_HEIGHT         0x04
#define GFP_META_OFF_TEE_X          0x08
#define GFP_META_OFF_TEE_Y          0x0C
#define GFP_META_OFF_PIN_X          0x10
#define GFP_META_OFF_PIN_Y          0x14
#define GFP_META_OFF_PAR            0x18
#define GFP_META_OFF_BEST           0x1C
#define GFP_META_SIZE               32

/* ----------------------------------------------------------------------------
 * Error Codes (BIOS ERR_* occupies -1..-6; -7..-15 reserved)
 * ---------------------------------------------------------------------------- */
#define GFP_ERR_SIZE                (-16)       /* bad file_size or overflow */
#define GFP_ERR_MAGIC               (-17)       /* magic != "OGFP" */
#define GFP_ERR_VERSION             (-18)       /* version != 1 */
#define GFP_ERR_DIMS                (-19)       /* width == 0 or height == 0 */
#define GFP_ERR_COORDS              (-20)       /* tee or pin out of bounds */

#endif /* OASIS32_GFP_FORMAT_H */
