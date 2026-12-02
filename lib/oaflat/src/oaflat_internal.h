/*
 * ============================================================================
 * Oasis32 OAFLAT Filesystem Library — Private On-Disk & Context Offsets
 * ============================================================================
 * Internal to lib/oaflat/src/ only. Not exposed to library consumers.
 *
 * Reference: docs/OasisFlatFS.md §3-§6, §9, §10.1-§10.2
 * ============================================================================
 */

#ifndef OASIS32_LIB_OAFLAT_INTERNAL_H
#define OASIS32_LIB_OAFLAT_INTERNAL_H

#include "oaflat.h"

/* ----------------------------------------------------------------------------
 * On-Disk Volume Geometry & Magic Constants
 * ---------------------------------------------------------------------------- */
#define OAFLAT_SUPER_LBA            2048
#define OAFLAT_MAGIC                0x4C46414F  /* "OAFL" (little-endian) */
#define OAFLAT_VERSION              1
#define OAFLAT_DIR_LBA              2049
#define OAFLAT_DIR_SECTORS          64
#define OAFLAT_DATA_LBA             2113
#define OAFLAT_ENTRY_SIZE           64
#define OAFLAT_ENTRIES_PER_SECTOR   8

/* ----------------------------------------------------------------------------
 * On-Disk Superblock Field Offsets (LBA 2048, 512 bytes)
 * ---------------------------------------------------------------------------- */
#define OAFLAT_SUPER_OFF_MAGIC          0x00
#define OAFLAT_SUPER_OFF_VERSION        0x04
#define OAFLAT_SUPER_OFF_FLAGS          0x08
#define OAFLAT_SUPER_OFF_TOTAL_SECTORS  0x0C
#define OAFLAT_SUPER_OFF_BOOT_ENTRY     0x10
#define OAFLAT_SUPER_OFF_VOLUME_LABEL   0x14
#define OAFLAT_SUPER_OFF_RESERVED       0x34

/* ----------------------------------------------------------------------------
 * On-Disk Directory Entry Field Offsets (64 bytes, 8 per sector)
 * ---------------------------------------------------------------------------- */
#define OAFLAT_ENTRY_OFF_FLAGS          0x00
#define OAFLAT_ENTRY_OFF_START_LBA      0x04
#define OAFLAT_ENTRY_OFF_SECTOR_COUNT   0x08
#define OAFLAT_ENTRY_OFF_SIZE_BYTES     0x0C
#define OAFLAT_ENTRY_OFF_FILE_TYPE      0x10
#define OAFLAT_ENTRY_OFF_RESERVED       0x14
#define OAFLAT_ENTRY_OFF_NAME           0x18

/* ----------------------------------------------------------------------------
 * Private `oaflat_disk` Runtime Context Offsets (528 bytes)
 * ---------------------------------------------------------------------------- */
#define OAFLAT_DISK_OFF_TOTAL_SECTORS   0x00
#define OAFLAT_DISK_OFF_BOOT_ENTRY      0x04
#define OAFLAT_DISK_OFF_CACHED_LBA      0x08
#define OAFLAT_DISK_OFF_RESERVED        0x0C
#define OAFLAT_DISK_OFF_SECTOR_BUF      0x10
#define OAFLAT_NO_CACHED_LBA            0xFFFFFFFF

/* ----------------------------------------------------------------------------
 * Private `oaflat_file` Runtime Context Offsets (24 bytes)
 * ---------------------------------------------------------------------------- */
#define OAFLAT_FILE_OFF_DISK            0x00
#define OAFLAT_FILE_OFF_ENTRY_INDEX     0x04
#define OAFLAT_FILE_OFF_FLAGS           0x08
#define OAFLAT_FILE_OFF_START_LBA       0x0C
#define OAFLAT_FILE_OFF_SECTOR_COUNT    0x10
#define OAFLAT_FILE_OFF_SIZE_BYTES      0x14

#endif /* OASIS32_LIB_OAFLAT_INTERNAL_H */
