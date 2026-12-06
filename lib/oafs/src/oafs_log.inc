/*
 * ============================================================================
 * OasisFS (`OAFS`) Internal Serial Debug Logging Macros
 * ============================================================================
 * Provides register-preserving 1-line logging macros for lib/oafs/src/*.S:
 *   - OAFS_LOG0 level, "msg"
 *   - OAFS_LOG1 level, "msg", reg1
 *   - OAFS_LOG2 level, "msg", reg1, reg2
 *
 * Guarantees:
 *   - Preserves ALL caller registers (a0-a7, t0-t6, s0-s11, ra, sp, gp, tp).
 *   - `reg1` and `reg2` may be any GPR except `sp` (including a0-a3, t0-t6,
 *     s0-s11, or zero); they are captured onto the stack before any register
 *     is modified.
 *   - When `OAFS_DISABLE_LOGGING` is defined, every macro expands to nothing
 *     (zero instructions, zero `.rodata` strings).
 * ============================================================================
 */

#ifndef OASIS32_LIB_OAFS_LOG_INC
#define OASIS32_LIB_OAFS_LOG_INC

#include "oafs_internal.h"

#ifdef OAFS_DISABLE_LOGGING

.macro OAFS_LOG0 level, msg
.endm

.macro OAFS_LOG1 level, msg, reg1
.endm

.macro OAFS_LOG2 level, msg, reg1, reg2
.endm

#else /* !OAFS_DISABLE_LOGGING */

.macro OAFS_LOG0 level, msg
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      a0, 8(sp)
    sw      a1, 4(sp)
    li      a0, \level
    la      a1, .Loafs_log_str_\@
    call    _oafs_log0
    lw      a1, 4(sp)
    lw      a0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    .pushsection .rodata.oafs_log.\@, "a", @progbits
.Loafs_log_str_\@:
    .asciz  "\msg"
    .popsection
.endm

.macro OAFS_LOG1 level, msg, reg1
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      a0, 24(sp)
    sw      a1, 20(sp)
    sw      a2, 16(sp)
    sw      \reg1, 8(sp)
    li      a0, \level
    la      a1, .Loafs_log_str_\@
    lw      a2, 8(sp)
    call    _oafs_log1
    lw      a2, 16(sp)
    lw      a1, 20(sp)
    lw      a0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    .pushsection .rodata.oafs_log.\@, "a", @progbits
.Loafs_log_str_\@:
    .asciz  "\msg"
    .popsection
.endm

.macro OAFS_LOG2 level, msg, reg1, reg2
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      a0, 24(sp)
    sw      a1, 20(sp)
    sw      a2, 16(sp)
    sw      a3, 12(sp)
    sw      \reg1, 4(sp)
    sw      \reg2, 8(sp)
    li      a0, \level
    la      a1, .Loafs_log_str_\@
    lw      a2, 4(sp)
    lw      a3, 8(sp)
    call    _oafs_log2
    lw      a3, 12(sp)
    lw      a2, 16(sp)
    lw      a1, 20(sp)
    lw      a0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    .pushsection .rodata.oafs_log.\@, "a", @progbits
.Loafs_log_str_\@:
    .asciz  "\msg"
    .popsection
.endm

#endif /* OAFS_DISABLE_LOGGING */

#endif /* OASIS32_LIB_OAFS_LOG_INC */
