/*
 * ============================================================================
 * OasisFS (`OAFS`) Directory Operations (Stubs)
 * ============================================================================
 * Reference: docs/OasisFS.md §9.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs_internal.h"

.section .text

.global oafs_dir_open_entry
.type   oafs_dir_open_entry, @function
oafs_dir_open_entry:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_dir_read_next
.type   oafs_dir_read_next, @function
oafs_dir_read_next:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_dir_create
.type   oafs_dir_create, @function
oafs_dir_create:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_dir_delete
.type   oafs_dir_delete, @function
oafs_dir_delete:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_dir_rename
.type   oafs_dir_rename, @function
oafs_dir_rename:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_dir_set_type
.type   oafs_dir_set_type, @function
oafs_dir_set_type:
    li      a0, ERR_UNSUPPORTED
    ret
