/*
 * ============================================================================
 * OasisFS (`OAFS`) Library-Wide Serial Debug Logging
 * ============================================================================
 * Implements:
 *   - Public : oafs_set_log_level
 *   - Private: _oafs_log0, _oafs_log1, _oafs_log2 (called via `oafs_log.inc`)
 *
 * Storage:
 *   - Uses a single 4-byte `.data` word (`_oafs_log_level`), initialized to
 *     `OAFS_DEFAULT_LOG_LEVEL` (default `OAFS_LOG_NONE = 0`).
 *   - Define `OAFS_DISABLE_LOGGING` at compile time to strip all logging code,
 *     strings, and `.data` storage; `oafs_set_log_level` remains as a no-op.
 *
 * Register Preservation:
 *   - `_oafs_log0`/`_oafs_log1`/`_oafs_log2` preserve `t0-t6`, `a4-a7`, and
 *     `s0-s11` (the caller macro saves/restores `a0-a3` and `ra`), making log
 *     sites completely transparent to surrounding assembly.
 *
 * Reference: docs/Filesystem.md §9.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "oafs_internal.h"

#ifdef OAFS_DISABLE_LOGGING

.section .text

.section .text.oafs_set_log_level, "ax", @progbits
.global oafs_set_log_level
.type   oafs_set_log_level, @function
oafs_set_log_level:
    li      t0, OAFS_LOG_IO
    bgtu    a0, t0, .Lsll_invalid
    li      a0, ERR_OK
    ret
.Lsll_invalid:
    li      a0, ERR_INVALID_ARG
    ret

#else /* !OAFS_DISABLE_LOGGING */

.section .data
.align 2
_oafs_log_level:
    .word   OAFS_DEFAULT_LOG_LEVEL

.section .rodata
.Llog_prefix:
    .asciz  "[OAFS] "
.Llog_hex_sep:
    .asciz  " 0x"
.Llog_crlf:
    .asciz  "\r\n"

.section .text

/* ----------------------------------------------------------------------------
 * oafs_set_log_level
 *
 * Sets the library-wide serial debug log verbosity level (0..3).
 *
 * Arguments:
 *   a0 = level (OAFS_LOG_NONE=0 .. OAFS_LOG_IO=3)
 * Returns:
 *   a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_set_log_level, "ax", @progbits
.global oafs_set_log_level
.type   oafs_set_log_level, @function
oafs_set_log_level:
    li      t0, OAFS_LOG_IO
    bgtu    a0, t0, .Lsll_invalid
    la      t1, _oafs_log_level
    sw      a0, 0(t1)
    li      a0, ERR_OK
    ret
.Lsll_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * _oafs_log0 / _oafs_log1 / _oafs_log2
 *
 * Internal entry points invoked by `OAFS_LOG0`/`OAFS_LOG1`/`OAFS_LOG2`.
 * Fast-path returns immediately (preserving `t0-t1`) when `level > active`.
 *
 * Arguments:
 *   a0 = level (1..3)
 *   a1 = msg   (NUL-terminated ASCII string)
 *   a2 = val1  (used by _oafs_log1, _oafs_log2)
 *   a3 = val2  (used by _oafs_log2)
 * Preserves:
 *   t0-t6, a4-a7, s0-s11, sp, gp, tp, ra
 * ---------------------------------------------------------------------------- */
.section .text._oafs_log, "ax", @progbits
.global _oafs_log0
.type   _oafs_log0, @function
_oafs_log0:
    addi    sp, sp, -16
    sw      t0, 0(sp)
    sw      t1, 4(sp)
    la      t0, _oafs_log_level
    lw      t1, 0(t0)
    bltu    t1, a0, .Llog_fast_skip
    li      t0, 0                               /* argc = 0 */
    j       .Llog_emit

.global _oafs_log1
.type   _oafs_log1, @function
_oafs_log1:
    addi    sp, sp, -16
    sw      t0, 0(sp)
    sw      t1, 4(sp)
    la      t0, _oafs_log_level
    lw      t1, 0(t0)
    bltu    t1, a0, .Llog_fast_skip
    li      t0, 1                               /* argc = 1 */
    j       .Llog_emit

.global _oafs_log2
.type   _oafs_log2, @function
_oafs_log2:
    addi    sp, sp, -16
    sw      t0, 0(sp)
    sw      t1, 4(sp)
    la      t0, _oafs_log_level
    lw      t1, 0(t0)
    bltu    t1, a0, .Llog_fast_skip
    li      t0, 2                               /* argc = 2 */
    j       .Llog_emit

.Llog_fast_skip:
    lw      t1, 4(sp)
    lw      t0, 0(sp)
    addi    sp, sp, 16
    ret


/* ----------------------------------------------------------------------------
 * .Llog_emit (internal slow path)
 *
 * Formats and writes `[OAFS] <msg>[ 0x<val1>[ 0x<val2>]]\r\n` over
 * `BIOS_SERIAL_WRITE`, preserving every caller temporary and saved register.
 * ---------------------------------------------------------------------------- */
.Llog_emit:
    /* Save remaining caller-saved temps (t2-t6, a4-a7), s0-s5, and ra (16 words = 64 B) */
    addi    sp, sp, -64
    sw      ra, 60(sp)
    sw      t2, 56(sp)
    sw      t3, 52(sp)
    sw      t4, 48(sp)
    sw      t5, 44(sp)
    sw      t6, 40(sp)
    sw      a4, 36(sp)
    sw      a5, 32(sp)
    sw      a6, 28(sp)
    sw      a7, 24(sp)
    sw      s0, 20(sp)
    sw      s1, 16(sp)
    sw      s2, 12(sp)
    sw      s3, 8(sp)
    sw      s4, 4(sp)
    sw      s5, 0(sp)

    mv      s0, a1                              /* s0 = msg */
    mv      s1, a2                              /* s1 = val1 */
    mv      s2, a3                              /* s2 = val2 */
    mv      s3, t0                              /* s3 = argc (0..2) */

    /* Print "[OAFS] " */
    la      a0, .Llog_prefix
    call    .Llog_puts

    /* Print message */
    mv      a0, s0
    call    .Llog_puts

    /* Optional val1 */
    beqz    s3, .Llog_endline
    la      a0, .Llog_hex_sep
    call    .Llog_puts
    mv      a0, s1
    call    .Llog_puthex32

    /* Optional val2 */
    li      t0, 2
    bltu    s3, t0, .Llog_endline
    la      a0, .Llog_hex_sep
    call    .Llog_puts
    mv      a0, s2
    call    .Llog_puthex32

.Llog_endline:
    la      a0, .Llog_crlf
    call    .Llog_puts

    /* Restore all saved registers and unwind both frames (64 + 16 = 80 B) */
    lw      s5, 0(sp)
    lw      s4, 4(sp)
    lw      s3, 8(sp)
    lw      s2, 12(sp)
    lw      s1, 16(sp)
    lw      s0, 20(sp)
    lw      a7, 24(sp)
    lw      a6, 28(sp)
    lw      a5, 32(sp)
    lw      a4, 36(sp)
    lw      t6, 40(sp)
    lw      t5, 44(sp)
    lw      t4, 48(sp)
    lw      t3, 52(sp)
    lw      t2, 56(sp)
    lw      ra, 60(sp)
    addi    sp, sp, 64

    lw      t1, 4(sp)
    lw      t0, 0(sp)
    addi    sp, sp, 16
    ret


/* ----------------------------------------------------------------------------
 * .Llog_puts (private helper, uses s4 across BIOS_SERIAL_WRITE ecall)
 *   a0 = NUL-terminated ASCII string
 * ---------------------------------------------------------------------------- */
.Llog_puts:
    mv      s4, a0
.Llp_loop:
    lbu     a0, 0(s4)
    beqz    a0, .Llp_done
    li      a7, BIOS_SERIAL_WRITE
    ecall
    addi    s4, s4, 1
    j       .Llp_loop
.Llp_done:
    ret


/* ----------------------------------------------------------------------------
 * .Llog_puthex32 (private helper, uses s4/s5 across BIOS_SERIAL_WRITE ecall)
 *   a0 = 32-bit value to print as 8 uppercase hex digits
 * ---------------------------------------------------------------------------- */
.Llog_puthex32:
    mv      s5, a0
    li      s4, 8
.Lph_loop:
    srli    a0, s5, 28
    li      t0, 10
    bltu    a0, t0, .Lph_digit
    addi    a0, a0, ('A' - 10)
    j       .Lph_emit
.Lph_digit:
    addi    a0, a0, '0'
.Lph_emit:
    li      a7, BIOS_SERIAL_WRITE
    ecall
    slli    s5, s5, 4
    addi    s4, s4, -1
    bnez    s4, .Lph_loop
    ret

#endif /* OAFS_DISABLE_LOGGING */
