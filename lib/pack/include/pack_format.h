/*
 * ============================================================================
 * Oasis32 `.pack` v1 Archive Format (`oasis32_pack`) — Public Constants & API
 * ============================================================================
 * Pure #define header usable from both RISC-V `.S` assembly and `.ld.S` scripts.
 *
 * Zero global `.data` or `.bss`, zero BIOS/DOS/disk dependencies. Every
 * function lives in its own `.text.<fn>` section so `--gc-sections` strips
 * unused helpers.
 *
 * Calling Convention (RISC-V ILP32, RV32IMAC_Zifencei):
 *   - Inputs : a0-a5
 *   - Return : a0 primary status (PACK_OK = 0 or PACK_ERR_BAD_* > 0),
 *              secondary outputs in a1-a5 where noted
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 *
 * Functions (`lib/pack/src/pack_format.S`):
 *   pack_crc32_update(a0 = crc, a1 = buf_ptr, a2 = len) -> a0 = crc
 *       Pure leaf: IEEE 802.3 CRC-32 step (init 0xFFFFFFFF, final `not`).
 *
 *   pack_header_encode(a0 = dst_32b, a1 = flags, a2 = stored_size,
 *                      a3 = uncomp_size, a4 = payload_crc32, a5 = entry_count)
 *       -> a0 = PACK_OK (0) or PACK_ERR_BAD_FLAGS (4)
 *       Encodes a 32-byte "OAPK" v1 header (method = 0, stored) into 4-byte-
 *       aligned `dst_32b` and stamps IEEE 802.3 `header_crc32` at +0x1C.
 *
 *   pack_header_validate(a0 = hdr_32b, a1 = avail_bytes)
 *       -> a0 = PACK_OK (0) or PACK_ERR_BAD_* (1..6)
 *       Validates a 4-byte-aligned 32-byte "OAPK" v1 header against
 *       `avail_bytes` (= file_size - archive_offset, exact match required).
 *       When a0 == PACK_OK:
 *         a1 = flags, a2 = stored_size, a3 = uncomp_size,
 *         a4 = payload_crc32, a5 = entry_count.
 *
 *   pack_entry_encode(a0 = dst_12b, a1 = entry_type, a2 = path_len,
 *                     a3 = file_type, a4 = data_size)
 *       -> a0 = PACK_OK (0), PACK_ERR_BAD_ENTRY (7), or PACK_ERR_BAD_SIZE (6)
 *       Pure leaf: validates and encodes a 12-byte entry header into 4-byte-
 *       aligned `dst_12b`.
 *
 *   pack_entry_decode(a0 = hdr_12b)
 *       -> a0 = PACK_OK (0), PACK_ERR_BAD_ENTRY (7), or PACK_ERR_BAD_SIZE (6)
 *       Pure leaf: validates and decodes a 4-byte-aligned 12-byte entry header.
 *       When a0 == PACK_OK:
 *         a1 = entry_type, a2 = path_len, a3 = file_type, a4 = data_size.
 *
 *   pack_validate_rel_path(a0 = path_ptr, a1 = path_len)
 *       -> a0 = PACK_OK (0) or PACK_ERR_BAD_PATH (8)
 *       Pure leaf: validates a raw relative path slice against all .pack
 *       path-safety rules (1..255 B, no NUL, no leading/trailing '/', no "//",
 *       no "." or "..", each component 1..47 B).
 *
 * Reference: docs/helpfiles/pack-format.txt
 * ============================================================================
 */

#ifndef OASIS32_PACK_FORMAT_H
#define OASIS32_PACK_FORMAT_H

/* ----------------------------------------------------------------------------
 * Archive Header Constants (32 bytes, little-endian)
 * ---------------------------------------------------------------------------- */
#define PACK_HEADER_MAGIC           0x4B50414F  /* ASCII "OAPK" little-endian */
#define PACK_FORMAT_VERSION         1
#define PACK_HEADER_SIZE            32
#define PACK_HEADER_CRC_LEN         28          /* Bytes [+0x00..+0x1B] */

#define PACK_METHOD_STORED          0           /* Uncompressed record stream */

#define PACK_FLAG_UNPACK_AT_ROOT    0x0001      /* Hint: extract at "/" vs PWD */
#define PACK_FLAGS_KNOWN_MASK       0x0001

#define PACK_HEADER_OFF_MAGIC       0x00        /* uint32_t: "OAPK" */
#define PACK_HEADER_OFF_VERSION     0x04        /* uint8_t:  1 */
#define PACK_HEADER_OFF_METHOD      0x05        /* uint8_t:  0 = stored */
#define PACK_HEADER_OFF_FLAGS       0x06        /* uint16_t: PACK_FLAG_* */
#define PACK_HEADER_OFF_STORED_SZ   0x08        /* uint32_t: stored payload B */
#define PACK_HEADER_OFF_UNCOMP_SZ   0x0C        /* uint32_t: uncomp stream B */
#define PACK_HEADER_OFF_PAYLOAD_CRC 0x10        /* uint32_t: IEEE 802.3 CRC-32 */
#define PACK_HEADER_OFF_ENTRY_CNT   0x14        /* uint32_t: total entries */
#define PACK_HEADER_OFF_RESERVED    0x18        /* uint8[4]: must be 0 */
#define PACK_HEADER_OFF_HDR_CRC     0x1C        /* uint32_t: CRC-32 [+00..+1B] */
#define PACK_HEADER_OFF_PAYLOAD     0x20        /* start of payload stream */

/* ----------------------------------------------------------------------------
 * Uncompressed Entry Record Header Constants (12 bytes, little-endian)
 * ---------------------------------------------------------------------------- */
#define PACK_ENTRY_HDR_SIZE         12
#define PACK_ENTRY_TYPE_FILE        0
#define PACK_ENTRY_TYPE_DIR         1

#define PACK_ENTRY_OFF_TYPE         0x00        /* uint8_t:  0=file, 1=dir */
#define PACK_ENTRY_OFF_FLAGS        0x01        /* uint8_t:  reserved (0) */
#define PACK_ENTRY_OFF_PATH_LEN     0x02        /* uint16_t: 1..255 */
#define PACK_ENTRY_OFF_FILE_TYPE    0x04        /* uint32_t: OAFS FourCC */
#define PACK_ENTRY_OFF_DATA_SIZE    0x08        /* uint32_t: file bytes (0 dir) */
#define PACK_ENTRY_OFF_PATH         0x0C        /* uint8[path_len]: rel path */

/* ----------------------------------------------------------------------------
 * Path Limits
 * ---------------------------------------------------------------------------- */
#define PACK_PATH_MAX_LEN           255         /* Matches PATH_MAX_LEN */
#define PACK_COMPONENT_MAX_LEN      47          /* Matches OAFS_NAME_MAX */

/* ----------------------------------------------------------------------------
 * Status Codes Returned in a0
 * ---------------------------------------------------------------------------- */
#define PACK_OK                     0
#define PACK_ERR_BAD_MAGIC          1
#define PACK_ERR_BAD_VERSION        2
#define PACK_ERR_BAD_METHOD         3
#define PACK_ERR_BAD_FLAGS          4
#define PACK_ERR_BAD_HDR_CRC        5
#define PACK_ERR_BAD_SIZE           6
#define PACK_ERR_BAD_ENTRY          7
#define PACK_ERR_BAD_PATH           8

#endif /* OASIS32_PACK_FORMAT_H */
