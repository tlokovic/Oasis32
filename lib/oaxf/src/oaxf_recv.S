/*
 * ============================================================================
 * Oasis32 Serial Transfer Protocol (`OAXF`) — Receive Operations (Stubs)
 * ============================================================================
 * Reference: docs/SerialTransfer.md §8.4
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "oaxf_internal.h"

.section .text

.global oaxf_recv_begin
.type   oaxf_recv_begin, @function
oaxf_recv_begin:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaxf_recv_chunk
.type   oaxf_recv_chunk, @function
oaxf_recv_chunk:
    li      a0, ERR_UNSUPPORTED
    ret

.global oaxf_recv_cancel
.type   oaxf_recv_cancel, @function
oaxf_recv_cancel:
    li      a0, ERR_UNSUPPORTED
    ret
