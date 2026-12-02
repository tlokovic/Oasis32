/*
 * ============================================================================
 * OAFLAT File Data I/O Operations (Stubs)
 * ============================================================================
 * Reference: docs/OasisFlatFS.md §10.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oaflat_internal.h"

.section .text

.global oaflat_file_read
.type   oaflat_file_read, @function
oaflat_file_read:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_write
.type   oaflat_file_write, @function
oaflat_file_write:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaflat_file_truncate
.type   oaflat_file_truncate, @function
oaflat_file_truncate:
    li      a0, ERR_UNSUPPORTED
    ret
