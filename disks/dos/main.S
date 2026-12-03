/*
 * ============================================================================
 * Oasis32 DOS — Entry Point & Milestone 1 Interactive Loop (`dos.oa32`)
 * ============================================================================
 * Milestone 1 (GUI Proof of Concept):
 *   - Initializes the 80x60 split-pane UI (rows 0..56 console with 200-row
 *     scrollback, row 57 separator bar, rows 58..59 prompt with 16-entry
 *     history and draft preservation).
 *   - On non-empty command entry, echoes `<prompt><cmd>\n` followed by a
 *     random number (1..30) of lines of random printable ASCII characters
 *     (1..100 chars per line, exercising both line wrapping and scrollback).
 *   - Pressing Enter on an empty line is a no-op.
 *
 * Reference: docs/DOS.md §5 & §8
 * ============================================================================
 */

#include "dos_defs.h"

#define DOS_DUMMY_MIN_LINES         1
#define DOS_DUMMY_LINE_RANGE        30      /* 1..30 lines */
#define DOS_DUMMY_MIN_CHARS         1
#define DOS_DUMMY_CHAR_RANGE        100     /* 1..100 chars (tests >80 wrap) */
#define DOS_ASCII_PRINT_BASE        0x20    /* ' ' */
#define DOS_ASCII_PRINT_COUNT       95      /* 0x20..0x7E inclusive */
#define DOS_PRNG_FALLBACK_SEED      0xACE1CAFE

/* ============================================================================
 * Entry Point (.text.entry -> USER_RAM_BASE)
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    j       dos_main

/* ============================================================================
 * Main Program & Milestone 1 Dummy Command Handler
 * ============================================================================ */
.section .text

dos_main:
    /* 1. Zero `.bss` (`[__bss_start, __bss_end)`) per ProgrammersReference §3.3 */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    /* 2. Seed 32-bit xorshift PRNG from monotonic microsecond timer */
    li      a7, BIOS_TIME_US
    ecall
    bnez    a0, 1f
    li      a0, DOS_PRNG_FALLBACK_SEED
1:
    la      t0, dos_prng_state
    sw      a0, 0(t0)

    /* 3. Initialize split-pane UI */
    call    dos_ui_init

    /* 4. Interactive command loop */
.Lmain_loop:
    la      a0, dos_cmd_submit_buf
    call    dos_poll_ui
    bnez    a0, .Lmain_exec

    /* Idle pacing at 60 Hz VSYNC */
    li      a7, BIOS_VIDEO_WAIT_VSYNC
    ecall
    j       .Lmain_loop

.Lmain_exec:
    la      a0, dos_cmd_submit_buf
    call    dos_exec_dummy
    j       .Lmain_loop

/* ============================================================================
 * Internal: dos_prng_next() -> a0 = pseudo-random uint32_t (xorshift32)
 *   Leaf function.
 * ============================================================================ */
dos_prng_next:
    la      t0, dos_prng_state
    lw      a0, 0(t0)
    slli    t1, a0, 13
    xor     a0, a0, t1
    srli    t1, a0, 17
    xor     a0, a0, t1
    slli    t1, a0, 5
    xor     a0, a0, t1
    sw      a0, 0(t0)
    ret

/* ============================================================================
 * Internal: dos_exec_dummy(a0 = cmd_cstr)
 *   Milestone 1 placeholder command handler:
 *     1. Prints `<prompt_prefix><cmd>\n` to the console pane.
 *     2. Prints 1..30 lines of 1..100 random printable ASCII chars (`0x20..0x7E`).
 * ============================================================================ */
dos_exec_dummy:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* cmd_cstr */
    sw      s1, 20(sp)                  /* remaining line count */
    sw      s2, 16(sp)                  /* current line length */
    sw      s3, 12(sp)                  /* buffer write pointer */
    mv      s0, a0

    /* Echo `<prompt_prefix><cmd>\n` */
    call    dos_prompt_get_prefix       /* a0 = prefix_ptr, a1 = prefix_len */
    beqz    a1, 1f
    call    dos_console_puts
1:
    mv      a0, s0
    call    dos_console_puts
    li      a0, 0x0A                    /* '\n' */
    call    dos_console_putc

    /* Pick random line count: 1..30 */
    call    dos_prng_next
    li      t0, DOS_DUMMY_LINE_RANGE
    remu    s1, a0, t0
    addi    s1, s1, DOS_DUMMY_MIN_LINES

.Ldummy_line_loop:
    beqz    s1, .Ldummy_done

    /* Pick random line length: 1..100 */
    call    dos_prng_next
    li      t0, DOS_DUMMY_CHAR_RANGE
    remu    s2, a0, t0
    addi    s2, s2, DOS_DUMMY_MIN_CHARS

    la      s3, dos_dummy_line_buf
.Ldummy_char_loop:
    beqz    s2, .Ldummy_line_emit
    call    dos_prng_next
    li      t0, DOS_ASCII_PRINT_COUNT
    remu    t1, a0, t0
    addi    t1, t1, DOS_ASCII_PRINT_BASE
    sb      t1, 0(s3)
    addi    s3, s3, 1
    addi    s2, s2, -1
    j       .Ldummy_char_loop

.Ldummy_line_emit:
    li      t0, 0x0A                    /* '\n' */
    sb      t0, 0(s3)
    sb      zero, 1(s3)
    la      a0, dos_dummy_line_buf
    call    dos_console_puts

    addi    s1, s1, -1
    j       .Ldummy_line_loop

.Ldummy_done:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * BSS State
 * ============================================================================ */
.section .bss
.balign 4
dos_prng_state:
    .word   0
dos_cmd_submit_buf:
    .space  DOS_CMD_BUF_SIZE
dos_dummy_line_buf:
    .space  DOS_CMD_BUF_SIZE
