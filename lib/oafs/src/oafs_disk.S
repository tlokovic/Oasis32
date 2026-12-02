/*
 * ============================================================================
 * OasisFS (`OAFS`) Volume & Disk Operations (Stubs)
 * ============================================================================
 * Reference: docs/OasisFS.md §9.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs_internal.h"

.section .text

.global oafs_disk_open
.type   oafs_disk_open, @function
oafs_disk_open:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_disk_format
.type   oafs_disk_format, @function
oafs_disk_format:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_disk_get_info
.type   oafs_disk_get_info, @function
oafs_disk_get_info:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_disk_set_label
.type   oafs_disk_set_label, @function
oafs_disk_set_label:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_disk_stat_space
.type   oafs_disk_stat_space, @function
oafs_disk_stat_space:
    li      a0, ERR_UNSUPPORTED
    ret
