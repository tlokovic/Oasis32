/*
 * ============================================================================
 * Oasis32 DOS — Entry Point & Interactive Shell Loop (boot image)
 * ============================================================================
 * Initializes the 80x60 split-pane UI, mounts the OasisFS volume on the SD
 * card (if present and formatted), polls hot-swap status at 60 Hz while idle
 * at the prompt, and dispatches entered commands via `dos_cmd_exec`.
 *
 * Reference: docs/DOS.md §5, §7, §8 (Milestone 2b)
 * ============================================================================
 */

#include "dos_defs.h"
#include "dos_util.h"

/* ============================================================================
 * Entry Point (.text.entry -> USER_RAM_BASE)
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    j       dos_main

/* ============================================================================
 * Main Shell Loop
 * ============================================================================ */
.section .text

dos_main:
    /* 0. Switch to private DOS OS stack inside the 64 KB resident window
     *    (`sp = DOS_EXE_RAM_BASE = 0x2001_0000`, growing downward) */
    li      sp, DOS_EXE_RAM_BASE

    /* 1. Zero `.bss` (`[__bss_start, __bss_end)`) per ProgrammersReference §3.3 */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    /* 2. Initialize split-pane UI, register OS ecall dispatcher, mount disk */
    call    dos_ui_init

    la      a0, dos_ecall_handler
    li      a7, BIOS_SYS_SET_OS_ECALL_HANDLER
    ecall

    call    dos_disk_init
    call    dos_print_banner

    /* 3. Interactive 60 Hz shell loop */
.Lmain_loop:
    call    dos_disk_poll

    la      a0, dos_cmd_submit_buf
    call    dos_poll_ui
    bnez    a0, .Lmain_exec

    /* Idle pacing at 60 Hz VSYNC */
    li      a7, BIOS_VIDEO_WAIT_VSYNC
    ecall
    j       .Lmain_loop

.Lmain_exec:
    /* Split interactive semicolon-separated commands eagerly into `/tmp/cmdqueue` */
    la      a0, dos_cmd_submit_buf
    la      a1, dos_cmd_split_buf
    li      a2, DOS_CMD_BUF_SIZE
    call    dos_cmdq_split_semi
    beqz    a0, .Lmain_exec_single      /* DOS_CMDQ_SPLIT_SINGLE (0) */

    li      t0, DOS_CMDQ_SPLIT_MULTI
    bne     a0, t0, .Lmain_loop         /* empty/ws-only around ';' -> quiet no-op */

    la      a0, dos_cmd_split_buf
    /* a1 already holds out_len */
    call    dos_cmdq_write
    bnez    a0, .Lmain_loop
    j       .Lmain_drain                /* a0 == 0: pop and run queued steps */

.Lmain_exec_single:
    la      a0, dos_cmd_submit_buf
    call    dos_cmd_exec

    /* Drain `/tmp/cmdqueue` after command completes (abort on non-zero or Esc) */
.Lmain_drain:
    bnez    a0, .Lmain_drain_abort

    la      a0, dos_cmd_submit_buf
    call    dos_cmdq_pop
    blez    a0, .Lmain_loop

    call    dos_cmdq_check_esc
    bnez    a0, .Lmain_drain_esc

    la      a0, dos_cmd_submit_buf
    call    dos_cmd_exec
    j       .Lmain_drain

.Lmain_drain_esc:
    la      a0, str_cmdq_aborted
    call    dos_console_puts
.Lmain_drain_abort:
    call    dos_cmdq_clear
    j       .Lmain_loop

.section .rodata
str_cmdq_aborted:
    .asciz  "Command queue aborted (Esc).\n"

/* ============================================================================
 * BSS State
 * ============================================================================ */
.section .bss
.balign 4
dos_cmd_submit_buf:
    .space  DOS_CMD_BUF_SIZE
dos_cmd_split_buf:
    .space  DOS_CMD_BUF_SIZE
