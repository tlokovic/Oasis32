/*
 * ============================================================================
 * Oasis32 OAFLAT Filesystem Library — Public API Constants
 * ============================================================================
 * Pure #define header usable from both RISC-V .S assembly and .ld.S scripts.
 *
 * Callers treat `oaflat_disk` and `oaflat_file` as opaque, 4-byte-aligned
 * caller-allocated blobs of OAFLAT_DISK_SIZE and OAFLAT_FILE_SIZE bytes.
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a6
 *   - Return : a0 (>= 0 on success, < 0 on error), secondary outputs in a1-a4
 *   - Errors : Reuses ERR_OK (0), ERR_INVALID_ARG (-2), ERR_IO (-5),
 *              ERR_NO_DEVICE (-6) from abi/bios_abi.h, plus OAFLAT_ERR_* below.
 *
 * Reference: docs/OasisFlatFS.md §10
 * ============================================================================
 */

#ifndef OASIS32_LIB_OAFLAT_H
#define OASIS32_LIB_OAFLAT_H

/* ----------------------------------------------------------------------------
 * Opaque Runtime Context Sizes (4-byte aligned in Public RAM)
 * ---------------------------------------------------------------------------- */
#define OAFLAT_DISK_SIZE            528
#define OAFLAT_FILE_SIZE            24

/* ----------------------------------------------------------------------------
 * Public Volume & File Limits / Sentinels
 * ---------------------------------------------------------------------------- */
#define OAFLAT_MAX_ENTRIES          512
#define OAFLAT_NAME_MAX_LEN         39
#define OAFLAT_NAME_BUF_SIZE        40
#define OAFLAT_LABEL_MAX_LEN        31
#define OAFLAT_LABEL_BUF_SIZE       32
#define OAFLAT_MAX_FILE_SECTORS     0x007FFFFF
#define OAFLAT_NO_BOOT_ENTRY        0xFFFFFFFF

/* ----------------------------------------------------------------------------
 * Directory Entry Flags Bitmask
 * ---------------------------------------------------------------------------- */
#define OAFLAT_FLAG_USED            (1 << 0)
#define OAFLAT_FLAG_EXEC            (1 << 1)
#define OAFLAT_FLAG_READONLY        (1 << 2)
#define OAFLAT_FLAG_USER_MASK       (OAFLAT_FLAG_EXEC | OAFLAT_FLAG_READONLY)

/* ----------------------------------------------------------------------------
 * Common Advisory FourCC File Type Tags (little-endian ASCII)
 * ---------------------------------------------------------------------------- */
#define OAFLAT_TYPE_NONE            0x00000000
#define OAFLAT_TYPE_OA32            0x3233414F  /* "OA32" */
#define OAFLAT_TYPE_TEXT            0x54584554  /* "TEXT" */
#define OAFLAT_TYPE_BIN             0x204E4942  /* "BIN " */

/* ----------------------------------------------------------------------------
 * OAFLAT-Specific Error Codes (BIOS ERR_* occupies -1..-6; -7..-15 reserved)
 * ---------------------------------------------------------------------------- */
#define OAFLAT_ERR_NOT_OAFLAT       (-16)
#define OAFLAT_ERR_NOT_FOUND        (-17)
#define OAFLAT_ERR_EXISTS           (-18)
#define OAFLAT_ERR_DIR_FULL         (-19)
#define OAFLAT_ERR_NO_SPACE         (-20)
#define OAFLAT_ERR_CAPACITY         (-21)
#define OAFLAT_ERR_READONLY         (-22)
#define OAFLAT_ERR_CORRUPT          (-23)

#endif /* OASIS32_LIB_OAFLAT_H */
