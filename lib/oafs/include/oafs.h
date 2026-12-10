/*
 * ============================================================================
 * Oasis32 OasisFS (`OAFS`) Filesystem Library — Public API Constants
 * ============================================================================
 * Pure #define header usable from both RISC-V .S assembly and .ld.S scripts.
 *
 * Callers treat `oafs_disk` and `oafs_file` as opaque, 4-byte-aligned
 * caller-allocated blobs of OAFS_DISK_SIZE and OAFS_FILE_SIZE bytes.
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a5
 *   - Return : a0 (>= 0 on success, < 0 on error), secondary outputs in a1-a4
 *   - Errors : Reuses ERR_OK (0), ERR_INVALID_ARG (-2), ERR_IO (-5),
 *              ERR_NO_DEVICE (-6) from abi/bios_abi.h, plus OAFS_ERR_* below.
 *
 * Reference: docs/helpfiles/oafs-format.txt, docs/helpfiles/oafs-api.txt
 * ============================================================================
 */

#ifndef OASIS32_LIB_OAFS_H
#define OASIS32_LIB_OAFS_H

/* ----------------------------------------------------------------------------
 * Opaque Runtime Context Sizes (4-byte aligned in Public RAM)
 * ---------------------------------------------------------------------------- */
#define OAFS_DISK_SIZE              1040
#define OAFS_FILE_SIZE              16

/* ----------------------------------------------------------------------------
 * Public On-Disk Format & Geometry Constants (`help oafs-format` §6)
 * ---------------------------------------------------------------------------- */
#define OAFS_MAGIC                  0x5346414F  /* "OAFS" (little-endian) */
#define OAFS_VERSION                1
#define OAFS_BLOCK_HEADER_SIZE      16
#define OAFS_BLOCK_DATA_SIZE        496         /* 512 - OAFS_BLOCK_HEADER_SIZE */
#define OAFS_ENTRY_SIZE             64

/* ----------------------------------------------------------------------------
 * Public Volume & Directory Limits
 * ---------------------------------------------------------------------------- */
#define OAFS_NAME_MAX_LEN           47
#define OAFS_NAME_BUF_SIZE          48
#define OAFS_LABEL_MAX_LEN          31
#define OAFS_LABEL_BUF_SIZE         32

/* ----------------------------------------------------------------------------
 * Seek Origin (`whence`) Constants for `oafs_file_seek`
 * ---------------------------------------------------------------------------- */
#define OAFS_SEEK_SET               0
#define OAFS_SEEK_CUR               1
#define OAFS_SEEK_END               2

/* ----------------------------------------------------------------------------
 * Superblock Volume Flags Bitmask
 * ---------------------------------------------------------------------------- */
#define OAFS_SUPER_FLAG_READONLY    (1 << 0)
#define OAFS_SUPER_FLAG_VALID_MASK  (OAFS_SUPER_FLAG_READONLY)

/* ----------------------------------------------------------------------------
 * Directory Entry Flags Bitmask
 * ---------------------------------------------------------------------------- */
#define OAFS_FLAG_USED              (1 << 0)
#define OAFS_FLAG_DIR               (1 << 1)
#define OAFS_FLAG_CREATE_MASK       (OAFS_FLAG_DIR)

/* ----------------------------------------------------------------------------
 * Common Advisory FourCC File Type Tags (little-endian ASCII)
 * ---------------------------------------------------------------------------- */
#define OAFS_TYPE_NONE              0x00000000
#define OAFS_TYPE_OA32              0x3233414F  /* "OA32" */
#define OAFS_TYPE_TEXT              0x54584554  /* "TEXT" */
#define OAFS_TYPE_BIN               0x204E4942  /* "BIN " */

/* ----------------------------------------------------------------------------
 * OAFS-Specific Error Codes (BIOS ERR_* occupies -1..-6; -7..-15 reserved)
 * ---------------------------------------------------------------------------- */
#define OAFS_ERR_NOT_OAFS           (-16)
#define OAFS_ERR_NOT_FOUND          (-17)
#define OAFS_ERR_EXISTS             (-18)
#define OAFS_ERR_NO_SPACE           (-19)
#define OAFS_ERR_NOT_EMPTY          (-20)
#define OAFS_ERR_CLAMPED            (-21)
#define OAFS_ERR_CORRUPT            (-22)
#define OAFS_ERR_READ_ONLY          (-23)

/* ----------------------------------------------------------------------------
 * Serial Debug Logging Levels (see `oafs_set_log_level`)
 * ----------------------------------------------------------------------------
 * Logging is compiled in by default so flipping `OAFS_DEFAULT_LOG_LEVEL`
 * never shifts binary layout. Define `OAFS_DISABLE_LOGGING` at compile time
 * to strip all logging code, strings, and the 4-byte `.data` level word.
 * ---------------------------------------------------------------------------- */
#define OAFS_LOG_NONE               0   /* Silent */
#define OAFS_LOG_ERROR              1   /* Invariant violations, I/O & alloc errors */
#define OAFS_LOG_OPS                2   /* High-level ops & block alloc/free events */
#define OAFS_LOG_IO                 3   /* Sector cache HIT/MISS, flush, super flush */

#ifndef OAFS_DEFAULT_LOG_LEVEL
#define OAFS_DEFAULT_LOG_LEVEL      OAFS_LOG_NONE
#endif

#endif /* OASIS32_LIB_OAFS_H */
