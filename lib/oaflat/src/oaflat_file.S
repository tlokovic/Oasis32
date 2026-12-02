/*
 * ============================================================================
 * OAFLAT File Lifecycle, Directory Ordering & Metadata Operations (Stubs)
 * ============================================================================
 * Reference: docs/OasisFlatFS.md §10.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oaflat_internal.h"

.section .text

.global oaflat_file_create
.type   oaflat_file_create, @function
oaflat_file_create:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_create_at
.type   oaflat_file_create_at, @function
oaflat_file_create_at:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_open_by_name
.type   oaflat_file_open_by_name, @function
oaflat_file_open_by_name:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_open_by_index
.type   oaflat_file_open_by_index, @function
oaflat_file_open_by_index:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_delete
.type   oaflat_file_delete, @function
oaflat_file_delete:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_rename
.type   oaflat_file_rename, @function
oaflat_file_rename:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_move
.type   oaflat_file_move, @function
oaflat_file_move:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_swap
.type   oaflat_file_swap, @function
oaflat_file_swap:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_stat
.type   oaflat_file_stat, @function
oaflat_file_stat:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_get_meta
.type   oaflat_file_get_meta, @function
oaflat_file_get_meta:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_set_attr
.type   oaflat_file_set_attr, @function
oaflat_file_set_attr:
    li      a0, ERR_UNSUPPORTED
    ret
