/*
 * ============================================================================
 * OAFLAT Volume & Disk Operations (Stubs)
 * ============================================================================
 * Reference: docs/OasisFlatFS.md §10.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oaflat_internal.h"

.section .text

.global oaflat_disk_open
.type   oaflat_disk_open, @function
oaflat_disk_open:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_disk_format
.type   oaflat_disk_format, @function
oaflat_disk_format:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_disk_get_info
.type   oaflat_disk_get_info, @function
oaflat_disk_get_info:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_disk_set_boot_entry
.type   oaflat_disk_set_boot_entry, @function
oaflat_disk_set_boot_entry:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_disk_set_label
.type   oaflat_disk_set_label, @function
oaflat_disk_set_label:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_disk_stat_space
.type   oaflat_disk_stat_space, @function
oaflat_disk_stat_space:
    li      a0, ERR_UNSUPPORTED
    ret
