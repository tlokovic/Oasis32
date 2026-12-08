/*
 * ============================================================================
 * Oasis32 DOS File Tools (`oasis32_dos_tools`) — Tier 3 Script Integration Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Safety-gated behind Tier 2's LBA-0 self-boot signature check.
 *
 * For each `(name, script, expect)` case in `tbl_tier3_cases`:
 *   1. Formats a fresh 256-sector OAFS volume at `LBA 2048` and resets `cwd`
 *      to `"/"`.
 *   2. Executes each non-blank, non-`#` line of `script`:
 *        - Echoes `> <line>\n` into the guarded RAM capture buffer.
 *        - Splits on ASCII spaces/tabs (no quotes) and dispatches `ls`, `rm`,
 *          `mkdir`, `rmdir`, `cat`, `touch`, `cp`, `mv`, `cd`, or `pwd`
 *          through `test_abi_call` (enforcing ILP32 register/stack ABI).
 *        - If the handler returns non-zero, appends DOS's
 *          `Exited with non-zero error status <N>\n` and continues.
 *   3. Verifies buffer canaries and compares the captured transcript line-by-
 *      line against `expect` (ignoring `\r`). On mismatch, prints the 1-based
 *      line number, expected line, and actual line, then halts via `test_fail`.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "dos_tools.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"
#include "test_harness.h"

#define T3_TEST_SUPER_LBA       2048
#define T3_TEST_SECTORS         256
#define T3_CAP_BUF_SIZE         16384
#define T3_LINE_BUF_SIZE        256
#define T3_MAX_ARGS             16

/* ============================================================================
 * Public Entry Point: test_dos_tools_tier3()
 * ============================================================================ */
.section .text

.global test_dos_tools_tier3
.type   test_dos_tools_tier3, @function
test_dos_tools_tier3:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)                   /* table cursor */

    la      s0, tbl_tier3_cases
.Lt3_case_loop:
    lw      a0, 0(s0)                   /* case name */
    beqz    a0, .Lt3_done
    lw      a1, 4(s0)                   /* script ptr */
    lw      a2, 8(s0)                   /* expect ptr */
    call    t3_run_case
    addi    s0, s0, 12
    j       .Lt3_case_loop

.Lt3_done:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_dos_tools_tier3, . - test_dos_tools_tier3

/* ============================================================================
 * Internal: t3_run_case(a0 = name, a1 = script, a2 = expect)
 * ============================================================================ */
.type   t3_run_case, @function
t3_run_case:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* name */
    sw      s1, 20(sp)                  /* script cursor */
    sw      s2, 16(sp)                  /* expect */
    sw      s3, 12(sp)                  /* argc */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    /* Initialize guarded buffers */
    la      a0, tbl_t3_canaries
    call    test_canary_init_table

    /* Format a fresh 256-sector OAFS volume at LBA 2048 */
    la      a0, t3_disk
    li      a1, T3_TEST_SUPER_LBA
    li      a2, T3_TEST_SECTORS
    la      a3, str_t3_vol_label
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_t3_err_fmt

    /* Reset cwd = "/" and capture buffer = "" */
    la      t0, t3_cwd
    li      t1, '/'
    sb      t1, 0(t0)
    sb      zero, 1(t0)

    la      t0, t3_cap_len
    sw      zero, 0(t0)
    la      t0, t3_cap_buf
    sb      zero, 0(t0)

    /* Walk script line by line */
.Lrc_line_loop:
    lbu     t0, 0(s1)
    beqz    t0, .Lrc_verify

    /* Extract one line into t3_line_buf (stripping '\r') */
    mv      a0, s1
    la      a1, t3_line_buf
    li      a2, T3_LINE_BUF_SIZE
    call    t3_next_line
    mv      s1, a0                      /* advance script cursor */

    /* Skip blank or '#' comment lines */
    la      t0, t3_line_buf
.Lrc_skip_ws:
    lbu     t1, 0(t0)
    li      t2, ' '
    beq     t1, t2, 1f
    li      t2, '\t'
    beq     t1, t2, 1f
    j       2f
1:
    addi    t0, t0, 1
    j       .Lrc_skip_ws
2:
    beqz    t1, .Lrc_line_loop
    li      t2, '#'
    beq     t1, t2, .Lrc_line_loop

    /* Echo "> <line>\n" into capture buffer */
    la      a0, str_t3_prompt
    call    t3_capture_puts
    la      a0, t3_line_buf
    call    t3_capture_puts
    la      a0, str_t3_nl
    call    t3_capture_puts

    /* Tokenize t3_line_buf into t3_tok_buf + t3_argv */
    la      a0, t3_line_buf
    la      a1, t3_tok_buf
    la      a2, t3_argv
    call    t3_split_ws
    mv      s3, a0                      /* argc */
    beqz    s3, .Lrc_line_loop

    /* Lookup argv[0] in command dispatch table */
    la      t0, t3_argv
    lw      a0, 0(t0)                   /* argv[0] */
    call    t3_lookup_cmd
    bnez    a0, .Lrc_dispatch

    /* Unknown command in test script -> fail immediately */
    la      a0, str_t3_err_cmd
    li      a1, 0
    li      a2, 1
    j       test_fail

.Lrc_dispatch:
    /* Call handler(t3_disk, t3_cwd, argc, t3_argv, &t3_tool_ops) via ABI check */
    mv      t6, a0
    la      a0, t3_disk
    la      a1, t3_cwd
    mv      a2, s3                      /* argc */
    la      a3, t3_argv
    la      a4, t3_tool_ops
    call    test_abi_call

    beqz    a0, .Lrc_line_loop

    /* Non-zero exit status: emit DOS's message and continue script */
    mv      s3, a0                      /* save exit status */
    la      a0, str_t3_exit_nz
    call    t3_capture_puts
    bgez    s3, .Lrc_exit_pos
    li      a0, '-'
    la      a1, t3_capture_puts
    call    dos_util_putc
    neg     s3, s3
.Lrc_exit_pos:
    mv      a0, s3
    la      a1, t3_capture_puts
    call    dos_util_print_u32
    la      a0, str_t3_nl
    call    t3_capture_puts
    j       .Lrc_line_loop

.Lrc_verify:
    /* Check buffer canaries before comparing transcript */
    la      a0, tbl_t3_canaries
    call    test_canary_check_table

    /* Compare captured transcript against golden expect */
    mv      a0, s0                      /* name */
    la      a1, t3_cap_buf              /* actual */
    mv      a2, s2                      /* expect */
    call    t3_compare_transcript

    /* Pass! */
    mv      a0, s0
    call    test_pass

    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size t3_run_case, . - t3_run_case

/* ============================================================================
 * Internal: t3_capture_puts(a0 = cstr) -> a0 = ERR_OK
 *   Appends `cstr` into `t3_cap_buf` (guarded, 16 KB). Fails fatally on overflow.
 * ============================================================================ */
.type   t3_capture_puts, @function
t3_capture_puts:
    la      t0, t3_cap_len
    lw      t1, 0(t0)                   /* cur_len */
    la      t2, t3_cap_buf
    add     t2, t2, t1                  /* dst */
    li      t3, T3_CAP_BUF_SIZE - 1

.Lcp_loop:
    lbu     t4, 0(a0)
    beqz    t4, .Lcp_done
    bgeu    t1, t3, .Lcp_overflow
    sb      t4, 0(t2)
    addi    a0, a0, 1
    addi    t2, t2, 1
    addi    t1, t1, 1
    j       .Lcp_loop

.Lcp_done:
    sb      zero, 0(t2)
    sw      t1, 0(t0)
    li      a0, ERR_OK
    ret

.Lcp_overflow:
    la      a0, str_t3_err_cap_ovf
    mv      a1, t1
    mv      a2, t3
    j       test_fail
.size t3_capture_puts, . - t3_capture_puts

/* ============================================================================
 * Internal: t3_noop_yield()
 *   No-op `yield_fn` callback for Tier 3 script tests.
 * ============================================================================ */
.type   t3_noop_yield, @function
t3_noop_yield:
    ret
.size t3_noop_yield, . - t3_noop_yield

/* ============================================================================
 * Internal: t3_noop_set_busy(a0 = label_or_0) -> a0 = ERR_OK
 *   No-op `set_busy_fn` callback for Tier 3 script tests.
 * ============================================================================ */
.type   t3_noop_set_busy, @function
t3_noop_set_busy:
    li      a0, ERR_OK
    ret
.size t3_noop_set_busy, . - t3_noop_set_busy

/* ============================================================================
 * Internal: t3_next_line(a0 = cursor, a1 = dst, a2 = dst_size)
 *           -> a0 = next_cursor, a1 = had_line (1 if cursor was not at NUL)
 *   Copies characters up to '\n' or NUL into `dst` (stripping '\r') and
 *   NUL-terminates. Advances `cursor` past '\n' if present.
 * ============================================================================ */
.type   t3_next_line, @function
t3_next_line:
    lbu     t0, 0(a0)
    beqz    t0, .Lnl_eof

    addi    t1, a2, -1                  /* max chars */
    li      t2, 0                       /* count */
    li      t3, '\n'
    li      t4, '\r'

.Lnl_loop:
    lbu     t0, 0(a0)
    beqz    t0, .Lnl_end
    beq     t0, t3, .Lnl_skip_lf
    beq     t0, t4, .Lnl_skip_cr
    bgeu    t2, t1, .Lnl_skip_cr        /* clamp if line >= dst_size */
    sb      t0, 0(a1)
    addi    a1, a1, 1
    addi    t2, t2, 1
.Lnl_skip_cr:
    addi    a0, a0, 1
    j       .Lnl_loop

.Lnl_skip_lf:
    addi    a0, a0, 1                   /* consume '\n' */
.Lnl_end:
    sb      zero, 0(a1)
    li      a1, 1
    ret

.Lnl_eof:
    sb      zero, 0(a1)
    li      a1, 0
    ret
.size t3_next_line, . - t3_next_line

/* ============================================================================
 * Internal: t3_split_ws(a0 = line, a1 = tok_buf, a2 = argv_out) -> a0 = argc
 *   Simple whitespace splitter (space and tab only, no quote handling).
 * ============================================================================ */
.type   t3_split_ws, @function
t3_split_ws:
    li      t0, 0                       /* argc */
    li      t1, T3_MAX_ARGS - 1         /* max args (leave room for NULL) */
    li      t4, ' '
    li      t5, '\t'

.Lsw_skip:
    lbu     t2, 0(a0)
    beqz    t2, .Lsw_done
    beq     t2, t4, 1f
    beq     t2, t5, 1f
    j       .Lsw_tok
1:
    addi    a0, a0, 1
    j       .Lsw_skip

.Lsw_tok:
    bgeu    t0, t1, .Lsw_done
    slli    t3, t0, 2
    add     t3, a2, t3
    sw      a1, 0(t3)                   /* argv[argc] = tok_buf cursor */
    addi    t0, t0, 1

.Lsw_copy:
    lbu     t2, 0(a0)
    beqz    t2, .Lsw_end_tok
    beq     t2, t4, .Lsw_end_tok
    beq     t2, t5, .Lsw_end_tok
    sb      t2, 0(a1)
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       .Lsw_copy

.Lsw_end_tok:
    sb      zero, 0(a1)
    addi    a1, a1, 1
    j       .Lsw_skip

.Lsw_done:
    slli    t3, t0, 2
    add     t3, a2, t3
    sw      zero, 0(t3)                 /* argv[argc] = NULL */
    mv      a0, t0
    ret
.size t3_split_ws, . - t3_split_ws

/* ============================================================================
 * Internal: t3_lookup_cmd(a0 = cmd_name) -> a0 = fn_ptr or 0
 * ============================================================================ */
.type   t3_lookup_cmd, @function
t3_lookup_cmd:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0
    la      s1, tbl_t3_cmds
.Llc_loop:
    lw      a1, 0(s1)
    beqz    a1, .Llc_not_found
    mv      a0, s0
    call    str_eq
    bnez    a0, .Llc_found
    addi    s1, s1, 8
    j       .Llc_loop

.Llc_found:
    lw      a0, 4(s1)
    j       .Llc_ret

.Llc_not_found:
    li      a0, 0

.Llc_ret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size t3_lookup_cmd, . - t3_lookup_cmd

/* ============================================================================
 * Internal: t3_compare_transcript(a0 = name, a1 = actual, a2 = expect)
 *   Compares `actual` and `expect` line by line (ignoring '\r'). On mismatch,
 *   prints the failing line number plus expected vs actual line and halts via
 *   `test_fail`.
 * ============================================================================ */
.type   t3_compare_transcript, @function
t3_compare_transcript:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* name */
    sw      s1, 20(sp)                  /* actual cursor */
    sw      s2, 16(sp)                  /* expect cursor */
    sw      s3, 12(sp)                  /* 1-based line_num */
    sw      s4, 8(sp)                   /* actual had_line */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    li      s3, 1

.Lct_loop:
    mv      a0, s1
    la      a1, t3_act_line
    li      a2, T3_LINE_BUF_SIZE
    call    t3_next_line
    mv      s1, a0
    mv      s4, a1                      /* actual had_line */

    mv      a0, s2
    la      a1, t3_exp_line
    li      a2, T3_LINE_BUF_SIZE
    call    t3_next_line
    mv      s2, a0                      /* expect cursor */
    mv      t0, a1                      /* expect had_line */

    bne     s4, t0, .Lct_mismatch       /* one ended before the other */
    beqz    s4, .Lct_ok                 /* both reached EOF together */

    la      a0, t3_act_line
    la      a1, t3_exp_line
    call    str_eq
    beqz    a0, .Lct_mismatch

    addi    s3, s3, 1
    j       .Lct_loop

.Lct_mismatch:
    la      a0, str_t3_mm_hdr
    call    test_puts
    mv      a0, s0
    call    test_puts
    la      a0, str_t3_mm_line
    call    test_puts
    mv      a0, s3
    la      a1, test_puts
    call    dos_util_print_u32
    la      a0, str_t3_mm_exp
    call    test_puts
    la      a0, t3_exp_line
    call    test_puts
    la      a0, str_t3_mm_got
    call    test_puts
    la      a0, t3_act_line
    call    test_puts
    la      a0, str_t3_nl
    call    test_puts

    mv      a0, s0
    mv      a1, s3
    li      a2, 0
    j       test_fail

.Lct_ok:
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size t3_compare_transcript, . - t3_compare_transcript

/* ============================================================================
 * Runner-Local Built-In: t3_cmd_pwd(disk, cwd, argc, argv, puts_fn)
 * ============================================================================ */
.type   t3_cmd_pwd, @function
t3_cmd_pwd:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a1                      /* cwd */
    lw      s1, DOS_TOOL_OPS_OFF_PUTS(a4)

    li      t0, 1
    bne     a2, t0, .Lpwd_usage

    mv      a0, s0
    jalr    s1
    li      a0, 0x0A
    mv      a1, s1
    call    dos_util_putc
    li      a0, 0
    j       .Lpwd_ret

.Lpwd_usage:
    la      a0, str_t3_usage_pwd
    jalr    s1
    li      a0, 1

.Lpwd_ret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size t3_cmd_pwd, . - t3_cmd_pwd

/* ============================================================================
 * Runner-Local Built-In: t3_cmd_cd(disk, cwd, argc, argv, puts_fn)
 * ============================================================================ */
.type   t3_cmd_cd, @function
t3_cmd_cd:
    /* Stack: [0..15] tmp_file, [16..271] tmp_path, [272..303] saved regs */
    addi    sp, sp, -304
    sw      ra, 300(sp)
    sw      s0, 296(sp)                 /* disk */
    sw      s1, 292(sp)                 /* cwd */
    sw      s2, 288(sp)                 /* argc */
    sw      s3, 284(sp)                 /* argv */
    sw      s4, 280(sp)                 /* puts_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)

    li      t0, 2
    bgtu    s2, t0, .Lcd_usage

    li      t0, 1
    bne     s2, t0, .Lcd_with_arg
    li      t0, '/'
    sb      t0, 0(s1)
    sb      zero, 1(s1)
    li      a0, 0
    j       .Lcd_ret

.Lcd_with_arg:
    mv      a0, s1                      /* cwd */
    lw      a1, 4(s3)                   /* argv[1] */
    addi    a2, sp, 16                  /* tmp_path */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcd_err

    mv      a0, s0                      /* disk */
    addi    a1, sp, 16                  /* tmp_path */
    mv      a2, sp                      /* tmp_file */
    call    dos_util_open_path
    bltz    a0, .Lcd_err

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lcd_not_dir

    mv      a0, s1                      /* cwd */
    addi    a1, sp, 16                  /* tmp_path */
    li      a2, PATH_BUF_SIZE
    call    str_copy
    li      a0, 0
    j       .Lcd_ret

.Lcd_usage:
    la      a0, str_t3_usage_cd
    jalr    s4
    li      a0, 1
    j       .Lcd_ret

.Lcd_not_dir:
    la      a0, str_t3_err_not_dir
    jalr    s4
    li      a0, 1
    j       .Lcd_ret

.Lcd_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lcd_ret:
    lw      s4, 280(sp)
    lw      s3, 284(sp)
    lw      s2, 288(sp)
    lw      s1, 292(sp)
    lw      s0, 296(sp)
    lw      ra, 300(sp)
    addi    sp, sp, 304
    ret
.size t3_cmd_cd, . - t3_cmd_cd

/* ============================================================================
 * Dispatch Table, Test Case Table & Embedded Plain-Text Scripts
 * ============================================================================ */
.section .rodata

.balign 4
t3_tool_ops:
    .word   t3_capture_puts
    .word   t3_noop_yield
    .word   t3_noop_set_busy

.balign 4
tbl_t3_cmds:
    .word   str_cmd_ls,    dos_tool_ls
    .word   str_cmd_rm,    dos_tool_rm
    .word   str_cmd_mkdir, dos_tool_mkdir
    .word   str_cmd_rmdir, dos_tool_rmdir
    .word   str_cmd_cat,   dos_tool_cat
    .word   str_cmd_touch, dos_tool_touch
    .word   str_cmd_cp,    dos_tool_cp
    .word   str_cmd_mv,    dos_tool_mv
    .word   str_cmd_cd,    t3_cmd_cd
    .word   str_cmd_pwd,   t3_cmd_pwd
    .word   0,             0

.balign 4
tbl_tier3_cases:
    .word   str_case_01, script_01_basic,     expect_01_basic
    .word   str_case_02, script_02_cp_mv,     expect_02_cp_mv
    .word   str_case_03, script_03_errors,    expect_03_errors
    .word   str_case_04, script_04_rec_multi, expect_04_rec_multi
    .word   0,           0,                   0

.balign 4
tbl_t3_canaries:
    .word   t3_cap_buf,  T3_CAP_BUF_SIZE,  str_can_cap
    .word   t3_cwd,      PATH_BUF_SIZE,    str_can_cwd
    .word   t3_line_buf, T3_LINE_BUF_SIZE, str_can_line
    .word   t3_tok_buf,  T3_LINE_BUF_SIZE, str_can_tok
    .word   0,           0,                0

str_cmd_ls:             .asciz "ls"
str_cmd_rm:             .asciz "rm"
str_cmd_mkdir:          .asciz "mkdir"
str_cmd_rmdir:          .asciz "rmdir"
str_cmd_cat:            .asciz "cat"
str_cmd_touch:          .asciz "touch"
str_cmd_cp:             .asciz "cp"
str_cmd_mv:             .asciz "mv"
str_cmd_cd:             .asciz "cd"
str_cmd_pwd:            .asciz "pwd"

str_case_01:            .asciz "Tier 3.1: basic files, dirs, touch, cat, ls, cd/pwd, rm/rmdir"
str_case_02:            .asciz "Tier 3.2: cp & mv (same-dir, into-dir, cross-dir, overwrite)"
str_case_03:            .asciz "Tier 3.3: error paths, guards, and non-zero exit statuses"
str_case_04:            .asciz "Tier 3.4: recursive rm -r, cp, O(1) mv, multi-arg fail-fast"

str_t3_vol_label:       .asciz "T3TEST"
str_t3_prompt:          .asciz "> "
str_t3_nl:              .asciz "\n"
str_t3_exit_nz:         .asciz "Exited with non-zero error status "
str_t3_usage_pwd:       .asciz "Usage: pwd\n"
str_t3_usage_cd:        .asciz "Usage: cd [path]\n"
str_t3_err_not_dir:     .asciz "Not a directory.\n"
str_t3_err_fmt:         .asciz "Tier 3: oafs_disk_format failed"
str_t3_err_cmd:         .asciz "Tier 3: unknown command in script"
str_t3_err_cap_ovf:     .asciz "Tier 3: capture buffer overflow"

str_t3_mm_hdr:          .asciz "\n[FAIL] Tier 3 transcript mismatch in "
str_t3_mm_line:         .asciz " at line "
str_t3_mm_exp:          .asciz "\n  exp: "
str_t3_mm_got:          .asciz "\n  got: "

str_can_cap:            .asciz "t3_cap_buf canary"
str_can_cwd:            .asciz "t3_cwd canary"
str_can_line:           .asciz "t3_line_buf canary"
str_can_tok:            .asciz "t3_tok_buf canary"

script_01_basic:
    .incbin "tests/01_basic.script"
    .byte   0
expect_01_basic:
    .incbin "tests/01_basic.expect"
    .byte   0

script_02_cp_mv:
    .incbin "tests/02_cp_mv.script"
    .byte   0
expect_02_cp_mv:
    .incbin "tests/02_cp_mv.expect"
    .byte   0

script_03_errors:
    .incbin "tests/03_errors.script"
    .byte   0
expect_03_errors:
    .incbin "tests/03_errors.expect"
    .byte   0

script_04_rec_multi:
    .incbin "tests/04_recursive_multi.script"
    .byte   0
expect_04_rec_multi:
    .incbin "tests/04_recursive_multi.expect"
    .byte   0

/* ============================================================================
 * BSS Buffers
 * ============================================================================ */
.section .bss
.balign 4
t3_disk:                .space OAFS_DISK_SIZE
t3_cap_len:             .space 4
t3_argv:                .space T3_MAX_ARGS * 4
t3_act_line:            .space T3_LINE_BUF_SIZE
t3_exp_line:            .space T3_LINE_BUF_SIZE

TEST_GUARDED_BUF t3_cap_buf,  T3_CAP_BUF_SIZE
TEST_GUARDED_BUF t3_cwd,      PATH_BUF_SIZE
TEST_GUARDED_BUF t3_line_buf, T3_LINE_BUF_SIZE
TEST_GUARDED_BUF t3_tok_buf,  T3_LINE_BUF_SIZE
