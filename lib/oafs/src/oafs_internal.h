/*
 * ============================================================================
 * Oasis32 OasisFS (`OAFS`) Library — Private On-Disk & Context Offsets
 * ============================================================================
 * Internal to lib/oafs/src/ only. Not exposed to library consumers.
 *
 * Reference: docs/Filesystem.md §3-§6, §8, §9.1-§9.2
 * ============================================================================
 */

#ifndef OASIS32_LIB_OAFS_INTERNAL_H
#define OASIS32_LIB_OAFS_INTERNAL_H

#include "oafs.h"

/* ----------------------------------------------------------------------------
 * On-Disk Layout Constants
 * ---------------------------------------------------------------------------- */
#define OAFS_MAGIC                  0x5346414F  /* "OAFS" (little-endian) */
#define OAFS_VERSION                1
#define OAFS_BLOCK_HEADER_SIZE      16
#define OAFS_BLOCK_DATA_SIZE        496
#define OAFS_ENTRY_SIZE             64

/* ----------------------------------------------------------------------------
 * Superblock Field Offsets (at `disk->super_lba`, 512 bytes)
 * ---------------------------------------------------------------------------- */
#define OAFS_SUPER_OFF_MAGIC                0x00
#define OAFS_SUPER_OFF_VERSION              0x04
#define OAFS_SUPER_OFF_FLAGS                0x08
#define OAFS_SUPER_OFF_SECTOR_COUNT         0x0C
#define OAFS_SUPER_OFF_ROOT_DIR_LBA         0x10
#define OAFS_SUPER_OFF_FREE_LIST_LBA        0x14
#define OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA  0x18
#define OAFS_SUPER_OFF_VOLUME_LABEL         0x1C
#define OAFS_SUPER_OFF_RESERVED             0x3C

/* ----------------------------------------------------------------------------
 * Chained Block Header Offsets (at `disk->data_lba`+, 512 bytes)
 * ---------------------------------------------------------------------------- */
#define OAFS_BLK_OFF_PREV_LBA       0x00
#define OAFS_BLK_OFF_NEXT_LBA       0x04
#define OAFS_BLK_OFF_FILE_OFFSET    0x08
#define OAFS_BLK_OFF_BYTES_USED     0x0C
#define OAFS_BLK_OFF_DATA           0x10

/* ----------------------------------------------------------------------------
 * Directory Entry Field Offsets (64 bytes, stored in directory file stream)
 * ---------------------------------------------------------------------------- */
#define OAFS_ENTRY_OFF_FLAGS        0x00
#define OAFS_ENTRY_OFF_HEAD_LBA     0x04
#define OAFS_ENTRY_OFF_FILE_TYPE    0x08
#define OAFS_ENTRY_OFF_RESERVED     0x0C
#define OAFS_ENTRY_OFF_NAME         0x10

/* ----------------------------------------------------------------------------
 * Private `oafs_disk` Runtime Context Offsets (1,040 bytes)
 * ----------------------------------------------------------------------------
 * `superblock` sits at +0x000 so `OAFS_SUPER_OFF_*` offsets apply directly to
 * an `oafs_disk *` base pointer.
 * ---------------------------------------------------------------------------- */
#define OAFS_DISK_OFF_SUPERBLOCK            0x000
#define OAFS_DISK_OFF_SECTOR_BUF            0x200
#define OAFS_DISK_OFF_CACHED_LBA            0x400
#define OAFS_DISK_OFF_SUPER_LBA             0x404
#define OAFS_DISK_OFF_DATA_LBA              0x408
#define OAFS_DISK_OFF_RESERVED              0x40C
#define OAFS_NO_CACHED_LBA                  0xFFFFFFFF

/* ----------------------------------------------------------------------------
 * Private `oafs_file` Runtime Context Offsets (16 bytes)
 * ---------------------------------------------------------------------------- */
#define OAFS_FILE_OFF_DISK          0x00
#define OAFS_FILE_OFF_CUR_LBA       0x04
#define OAFS_FILE_OFF_CURSOR        0x08
#define OAFS_FILE_OFF_HEAD_LBA      0x0C

/* ----------------------------------------------------------------------------
 * Internal String Validation Modes (`_oafs_validate_copy_str`)
 * ---------------------------------------------------------------------------- */
#define OAFS_STR_MODE_LABEL         0   /* 0..31 printable ASCII; '/' and NULL allowed */
#define OAFS_STR_MODE_NAME          1   /* 1..47 printable ASCII; '/' and NULL forbidden */

#endif /* OASIS32_LIB_OAFS_INTERNAL_H */
