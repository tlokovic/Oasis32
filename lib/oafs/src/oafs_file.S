/*
 * ============================================================================
 * OasisFS (`OAFS`) Block-Chained File Stream Operations (Stubs)
 * ============================================================================
 * Reference: docs/OasisFS.md §9.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs_internal.h"

.section .text

.global oafs_file_open_root
.type   oafs_file_open_root, @function
oafs_file_open_root:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_file_open_lba
.type   oafs_file_open_lba, @function
oafs_file_open_lba:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_file_read
.type   oafs_file_read, @function
oafs_file_read:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_file_write
.type   oafs_file_write, @function
oafs_file_write:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_file_seek
.type   oafs_file_seek, @function
oafs_file_seek:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_file_tell
.type   oafs_file_tell, @function
oafs_file_tell:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_file_stat
.type   oafs_file_stat, @function
oafs_file_stat:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_file_truncate
.type   oafs_file_truncate, @function
oafs_file_truncate:
    li      a0, ERR_UNSUPPORTED
    ret
