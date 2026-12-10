/*
 * ============================================================================
 * Oasis32 Custom Font Format (`.font`) — Public Constants & API
 * ============================================================================
 * Shared definitions for the `.font` v1 binary format (8-byte header +
 * 2,048-byte raw FONT_RAM table = 2,056 bytes total).
 *
 * RULE: Pure #define integer/hex expressions and C-style comments only
 *       (safe for direct #include in `.S` assembly and `.ld.S` linker scripts).
 *
 * Functions provided by `oasis32_font` (`lib/font/src/font_format.S`):
 *   - font_validate_buf(a0 = buf_ptr, a1 = len) -> a0 (ERR_OK / ERR_INVALID_ARG)
 *   - font_write_header(a0 = dst_ptr)           -> a0 (ERR_OK / ERR_INVALID_ARG)
 *   Both helpers perform strictly byte-wise accesses and accept arbitrary
 *   byte-aligned (unaligned) caller buffers without trapping.
 *
 * Reference: docs/helpfiles/font-format.txt
 * ============================================================================
 */

#ifndef OASIS32_FONT_FORMAT_H
#define OASIS32_FONT_FORMAT_H

#include "abi/memory_map.h"
#include "abi/bios_abi.h"

/* 8-byte ".font" v1 header */
#define FONT_HEADER_MAGIC           0x544E4F46  /* ASCII "FONT" little-endian */
#define FONT_FORMAT_VERSION         1
#define FONT_HEADER_SIZE            8

#define FONT_HEADER_OFF_MAGIC       0x00        /* uint32_t: "FONT" */
#define FONT_HEADER_OFF_VERSION     0x04        /* uint8_t:  1 */
#define FONT_HEADER_OFF_RESERVED    0x05        /* uint8_t[3]: must be 0 */
#define FONT_HEADER_OFF_DATA        0x08        /* uint8_t[2048]: raw FONT_RAM */

/* Payload & total file sizes */
#define FONT_DATA_SIZE              VIDEO_FONT_RAM_SIZE                     /* 2048 */
#define FONT_FILE_SIZE              (FONT_HEADER_SIZE + FONT_DATA_SIZE)     /* 2056 */

#endif /* OASIS32_FONT_FORMAT_H */
