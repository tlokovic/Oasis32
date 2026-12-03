/*
 * ============================================================================
 * Oasis32 Serial Transfer Protocol (`OAXF`) — Send Operations (Stubs)
 * ============================================================================
 * Reference: docs/SerialTransfer.md §8.4
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "oaxf_internal.h"

.section .text

.global oaxf_send_begin
.type   oaxf_send_begin, @function
oaxf_send_begin:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaxf_send_chunk
.type   oaxf_send_chunk, @function
oaxf_send_chunk:
    li      a0, ERR_UNSUPPORTED
    ret
