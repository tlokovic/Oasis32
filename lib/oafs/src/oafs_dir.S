/*
 * ============================================================================
 * OasisFS (`OAFS`) Directory Navigation & Entry Manipulation (Stubs)
 * ============================================================================
 * Reference: docs/OasisFS.md §9.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs_internal.h"

.section .text

/* ----------------------------------------------------------------------------
 * Directory Navigation
 * ---------------------------------------------------------------------------- */

.global oafs_dir_rewind
.type   oafs_dir_rewind, @function
oafs_dir_rewind:
    li      a0, ERR_UNSUPPORTED
    ret

.global oafs_dir_read
.type   oafs_dir_read, @function
oafs_dir_read:
    li      a0, ERR_UNSUPPORTED
    ret

/* ----------------------------------------------------------------------------
 * Directory Entry Manipulation
 * ---------------------------------------------------------------------------- */

.global oafs_dir_open
.type   oafs_dir_open, @function
oafs_dir_open:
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
