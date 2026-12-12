/*
 * ============================================================================
 * Oasis32 DOS File Tools (`oasis32_dos_tools`) — Tier 3 Script Integration Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Safety-gated behind Tier 2's LBA-0 self-boot signature check.
 *
 * Uses unified doctest-style `.script` files under `lib/dos/tests/`:
 *   - Lines starting with `>` run the command on the rest of the line.
 *   - Lines immediately following a command are its verbatim expected output
 *     (blank lines and `#` lines inside output are hard-matched 1:1).
 *   - Only after a command's captured output is fully matched (or before the
 *     first command) are zero or more blank lines and `#` comments skipped
 *     until the next `>` command or EOF.
 *   - Non-zero exit codes append DOS's `Exited with non-zero error status <N>`
 *     line to the command's captured output and continue running the script.
 *   - Output is buffered one command at a time (`T3_CAP_BUF_SIZE = 4096 B`)
 *     and every command is invoked via `test_abi_call` for ILP32 ABI checking.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "dos_abi.h"
#include "dos_tools.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"
#include "test_harness.h"

#define T3_TEST_SUPER_LBA       2048
#define T3_TEST_SECTORS         256
#define T3_CAP_BUF_SIZE         4096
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
    lw      a1, 4(s0)                   /* unified script ptr */
    call    t3_run_case
    addi    s0, s0, 8
    j       .Lt3_case_loop

.Lt3_done:
    call    t3_run_binary_streaming

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_dos_tools_tier3, . - test_dos_tools_tier3

/* ============================================================================
 * Internal: t3_run_binary_streaming()
 *   Tier 3.7: Binary & streaming edge cases that cannot be authored via
 *   ASCII `touch`:
 *     - `ls -l` 'x' executable indicator on a 32-byte "OAEX" file
 *     - `cat` embedded NUL-to-space sanitization ("A\0B\0C" -> "A B C\n")
 *     - `cat` >512 B multi-chunk streaming (600 B -> 601 B with trailing '\n')
 *     - `cat -o` raw multi-source output (NULs preserved, 605 B read back)
 * ============================================================================ */
.type   t3_run_binary_streaming, @function
t3_run_binary_streaming:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    /* [0..15] root_file, [16..31] tmp_file */

    la      a0, tbl_t3_canaries
    call    test_canary_init_table

    la      a0, t3_disk
    li      a1, T3_TEST_SUPER_LBA
    li      a2, T3_TEST_SECTORS
    la      a3, str_t3_vol_label
    TEST_CALL oafs_disk_format
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_t3_err_fmt

    la      t0, t3_cwd
    li      t1, '/'
    sb      t1, 0(t0)
    sb      zero, 1(t0)

    la      a0, t3_disk
    mv      a1, sp                      /* root_file */
    TEST_CALL oafs_file_open_root
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_t3_b_root

    /* 1. Create /prog with 32-byte "OAEX" magic header */
    mv      a0, sp
    addi    a1, sp, 16
    la      a2, str_t3_b_prog
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_t3_b_cr_prog

    la      a0, t3_cap_buf
    li      a1, 32
    call    test_memzero
    la      t0, t3_cap_buf
    li      t1, DOS_EXE_HEADER_MAGIC
    sw      t1, 0(t0)
    addi    a0, sp, 16
    la      a1, t3_cap_buf
    li      a2, 32
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 32, str_t3_b_wr_prog

    /* Run `ls -l /prog` and assert 'x' executable indicator */
    la      t0, t3_cap_len
    sw      zero, 0(t0)
    la      t0, t3_cap_buf
    sb      zero, 0(t0)
    la      t0, t3_argv
    la      t1, str_cmd_ls
    sw      t1, 0(t0)
    la      t1, str_t3_b_dashl
    sw      t1, 4(t0)
    la      t1, str_t3_b_sl_prog
    sw      t1, 8(t0)
    sw      zero, 12(t0)
    la      t6, dos_tool_ls
    la      a0, t3_disk
    la      a1, t3_cwd
    li      a2, 3
    la      a3, t3_argv
    la      a4, t3_tool_ops
    call    test_abi_call
    TEST_ASSERT_EQ_IMM a0, 0, str_t3_b_ls_rc
    la      a0, t3_cap_buf
    la      a1, str_t3_b_exp_ls
    la      a2, str_t3_b_ls_out
    call    test_assert_streq

    /* 2. Create /nul.bin with "A\0B\0C" (5 B) -> `cat` turns NULs to spaces */
    mv      a0, sp
    addi    a1, sp, 16
    la      a2, str_t3_b_nul
    li      a3, 0
    li      a4, OAFS_TYPE_BIN
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_t3_b_cr_nul
    addi    a0, sp, 16
    la      a1, bin_t3_nul_data
    li      a2, 5
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 5, str_t3_b_wr_nul

    la      t0, t3_cap_len
    sw      zero, 0(t0)
    la      t0, t3_cap_buf
    sb      zero, 0(t0)
    la      t0, t3_argv
    la      t1, str_cmd_cat
    sw      t1, 0(t0)
    la      t1, str_t3_b_sl_nul
    sw      t1, 4(t0)
    sw      zero, 8(t0)
    la      t6, dos_tool_cat
    la      a0, t3_disk
    la      a1, t3_cwd
    li      a2, 2
    la      a3, t3_argv
    la      a4, t3_tool_ops
    call    test_abi_call
    TEST_ASSERT_EQ_IMM a0, 0, str_t3_b_catn_rc
    la      a0, t3_cap_buf
    la      a1, str_t3_b_exp_nul
    la      a2, str_t3_b_catn_out
    call    test_assert_streq

    /* 3. Create /big.txt with 600 B (512*'A' + 87*'B' + 'Z') -> multi-chunk cat */
    mv      a0, sp
    addi    a1, sp, 16
    la      a2, str_t3_b_big
    li      a3, 0
    li      a4, OAFS_TYPE_TEXT
    TEST_CALL oafs_dir_create
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_t3_b_cr_big

    la      t0, t3_cap_buf
    li      t1, 0
    li      t2, 512
    li      t3, 'A'
.Lt3_b_f1:
    add     t4, t0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Lt3_b_f1
    li      t2, 599
    li      t3, 'B'
.Lt3_b_f2:
    add     t4, t0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Lt3_b_f2
    li      t3, 'Z'
    add     t4, t0, t1
    sb      t3, 0(t4)

    addi    a0, sp, 16
    la      a1, t3_cap_buf
    li      a2, 600
    TEST_CALL oafs_file_write
    TEST_ASSERT_EQ_IMM a0, 600, str_t3_b_wr_big

    la      t0, t3_cap_len
    sw      zero, 0(t0)
    la      t0, t3_cap_buf
    sb      zero, 0(t0)
    la      t0, t3_argv
    la      t1, str_cmd_cat
    sw      t1, 0(t0)
    la      t1, str_t3_b_sl_big
    sw      t1, 4(t0)
    sw      zero, 8(t0)
    la      t6, dos_tool_cat
    la      a0, t3_disk
    la      a1, t3_cwd
    li      a2, 2
    la      a3, t3_argv
    la      a4, t3_tool_ops
    call    test_abi_call
    TEST_ASSERT_EQ_IMM a0, 0, str_t3_b_catb_rc
    la      t0, t3_cap_len
    lw      t0, 0(t0)
    TEST_ASSERT_EQ_IMM t0, 601, str_t3_b_catb_len
    la      t0, t3_cap_buf
    lbu     t1, 0(t0)
    TEST_ASSERT_EQ_IMM t1, 'A', str_t3_b_catb_0
    lbu     t1, 511(t0)
    TEST_ASSERT_EQ_IMM t1, 'A', str_t3_b_catb_511
    lbu     t1, 512(t0)
    TEST_ASSERT_EQ_IMM t1, 'B', str_t3_b_catb_512
    lbu     t1, 599(t0)
    TEST_ASSERT_EQ_IMM t1, 'Z', str_t3_b_catb_599
    lbu     t1, 600(t0)
    TEST_ASSERT_EQ_IMM t1, '\n', str_t3_b_catb_nl

    /* 4. `cat -o /cat2.bin /big.txt /nul.bin` -> raw 605 B (NULs preserved,
     *    multi-chunk source followed by a second source) */
    la      t0, t3_cap_len
    sw      zero, 0(t0)
    la      t0, t3_cap_buf
    sb      zero, 0(t0)
    la      t0, t3_argv
    la      t1, str_cmd_cat
    sw      t1, 0(t0)
    la      t1, str_t3_b_dasho
    sw      t1, 4(t0)
    la      t1, str_t3_b_sl_cat2
    sw      t1, 8(t0)
    la      t1, str_t3_b_sl_big
    sw      t1, 12(t0)
    la      t1, str_t3_b_sl_nul
    sw      t1, 16(t0)
    sw      zero, 20(t0)
    la      t6, dos_tool_cat
    la      a0, t3_disk
    la      a1, t3_cwd
    li      a2, 5
    la      a3, t3_argv
    la      a4, t3_tool_ops
    call    test_abi_call
    TEST_ASSERT_EQ_IMM a0, 0, str_t3_b_cato_rc
    la      t0, t3_cap_len
    lw      t0, 0(t0)
    TEST_ASSERT_EQ_IMM t0, 0, str_t3_b_cato_quiet

    /* Read /cat2.bin back raw into t3_cap_buf */
    la      a0, t3_disk
    la      a1, str_t3_b_sl_cat2
    addi    a2, sp, 16
    TEST_CALL dos_util_open_path
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_t3_b_cato_open
    li      s0, 0                       /* total bytes read */
.Lt3_b_rd:
    addi    a0, sp, 16
    la      a1, t3_cap_buf
    add     a1, a1, s0
    li      a2, 512
    TEST_CALL oafs_file_read
    blez    a0, .Lt3_b_rd_done
    add     s0, s0, a0
    li      t0, T3_CAP_BUF_SIZE - 512
    bltu    s0, t0, .Lt3_b_rd
.Lt3_b_rd_done:
    TEST_ASSERT_EQ_IMM s0, 605, str_t3_b_cato_len
    la      t0, t3_cap_buf
    lbu     t1, 599(t0)
    TEST_ASSERT_EQ_IMM t1, 'Z', str_t3_b_cato_599
    lbu     t1, 600(t0)
    TEST_ASSERT_EQ_IMM t1, 'A', str_t3_b_cato_600
    lbu     t1, 601(t0)
    TEST_ASSERT_EQ_IMM t1, 0x00, str_t3_b_cato_601
    lbu     t1, 603(t0)
    TEST_ASSERT_EQ_IMM t1, 0x00, str_t3_b_cato_603
    lbu     t1, 604(t0)
    TEST_ASSERT_EQ_IMM t1, 'C', str_t3_b_cato_604

    la      a0, tbl_t3_canaries
    call    test_canary_check_table

    la      a0, str_case_07
    call    test_pass

    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size t3_run_binary_streaming, . - t3_run_binary_streaming

/* ============================================================================
 * Internal: t3_run_case(a0 = name, a1 = script)
 * ============================================================================ */
.type   t3_run_case, @function
t3_run_case:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* name */
    sw      s1, 20(sp)                  /* script cursor */
    sw      s2, 16(sp)                  /* 1-based script line_num */
    sw      s3, 12(sp)                  /* argc / actual output cursor */

    mv      s0, a0
    mv      s1, a1
    li      s2, 0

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

    /* Reset cwd = "/" */
    la      t0, t3_cwd
    li      t1, '/'
    sb      t1, 0(t0)
    sb      zero, 1(t0)

    /* ------------------------------------------------------------------------
     * Inter-command loop: skip blank / '#' lines until next '>' command or EOF
     * ------------------------------------------------------------------------ */
.Lrc_find_cmd:
    mv      a0, s1
    la      a1, t3_line_buf
    li      a2, T3_LINE_BUF_SIZE
    call    t3_next_script_line
    beqz    a1, .Lrc_done               /* reached EOF cleanly */
    mv      s1, a0
    addi    s2, s2, 1                   /* 1-based line number */

    /* Command line starts with '>' at column 0 */
    la      t0, t3_line_buf
    lbu     t1, 0(t0)
    li      t2, '>'
    beq     t1, t2, .Lrc_exec_cmd

    /* Otherwise allow blank lines or '#' comment lines between commands */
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
    beqz    t1, .Lrc_find_cmd           /* blank line */
    li      t2, '#'
    beq     t1, t2, .Lrc_find_cmd       /* comment line */

    /* Unexpected non-command line after previous command output ended */
    mv      a0, s0                      /* name */
    mv      a1, s2                      /* line_num */
    la      a2, t3_line_buf             /* expected */
    la      a3, str_t3_no_more_out      /* actual */
    j       t3_fail_mismatch

    /* ------------------------------------------------------------------------
     * Execute command (`t3_line_buf + 1`), capturing output into `t3_cap_buf`
     * ------------------------------------------------------------------------ */
.Lrc_exec_cmd:
    la      t0, t3_cap_len
    sw      zero, 0(t0)
    la      t0, t3_cap_buf
    sb      zero, 0(t0)

    la      a0, t3_line_buf + 1
    la      a1, t3_tok_buf
    la      a2, t3_argv
    call    t3_split_ws
    mv      s3, a0                      /* argc */
    beqz    s3, .Lrc_find_cmd

    la      t0, t3_argv
    lw      a0, 0(t0)                   /* argv[0] */
    call    t3_lookup_cmd
    bnez    a0, .Lrc_dispatch

    la      a0, str_t3_err_cmd
    mv      a1, s2
    li      a2, 0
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

    beqz    a0, .Lrc_verify_cmd

    /* Non-zero exit status: emit DOS's message into capture buffer */
    mv      s3, a0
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

    /* ------------------------------------------------------------------------
     * Strict line-by-line verification of this command's captured output
     * ------------------------------------------------------------------------ */
.Lrc_verify_cmd:
    la      s3, t3_cap_buf              /* actual output cursor */

.Lrc_match_loop:
    mv      a0, s3
    la      a1, t3_act_line
    li      a2, T3_LINE_BUF_SIZE
    call    t3_next_actual_line
    beqz    a1, .Lrc_find_cmd           /* all actual output lines matched! */
    mv      s3, a0

    /* Every non-empty tool output line must end with '\n' (catch missing trailing LF) */
    bnez    a2, 1f
    mv      a0, s0
    mv      a1, s2
    la      a2, str_t3_exp_nl
    la      a3, t3_act_line
    j       t3_fail_mismatch
1:
    /* Read next script line verbatim (hard-matches blank & '#' lines) */
    mv      a0, s1
    la      a1, t3_exp_line
    li      a2, T3_LINE_BUF_SIZE
    call    t3_next_script_line
    beqz    a1, .Lrc_exp_eof
    mv      s1, a0
    addi    s2, s2, 1

    la      a0, t3_act_line
    la      a1, t3_exp_line
    call    str_eq
    bnez    a0, .Lrc_match_loop

    mv      a0, s0                      /* name */
    mv      a1, s2                      /* line_num */
    la      a2, t3_exp_line             /* expected */
    la      a3, t3_act_line             /* actual */
    j       t3_fail_mismatch

.Lrc_exp_eof:
    addi    s2, s2, 1
    mv      a0, s0
    mv      a1, s2
    la      a2, str_t3_eof
    la      a3, t3_act_line
    j       t3_fail_mismatch

.Lrc_done:
    la      a0, tbl_t3_canaries
    call    test_canary_check_table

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
 * Internal: t3_fail_mismatch(a0 = name, a1 = line_num, a2 = exp, a3 = got)
 *   Prints detailed decimal line-number mismatch diagnostics and halts via
 *   `test_fail`. Does not return.
 * ============================================================================ */
.type   t3_fail_mismatch, @function
t3_fail_mismatch:
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3

    la      a0, str_t3_mm_hdr
    call    test_puts
    mv      a0, s0
    call    test_puts
    la      a0, str_t3_mm_line
    call    test_puts
    mv      a0, s1
    la      a1, test_puts
    call    dos_util_print_u32
    la      a0, str_t3_mm_exp
    call    test_puts
    mv      a0, s2
    call    test_puts
    la      a0, str_t3_mm_got
    call    test_puts
    mv      a0, s3
    call    test_puts
    la      a0, str_t3_nl
    call    test_puts

    mv      a0, s0
    mv      a1, s1
    li      a2, 0
    j       test_fail
.size t3_fail_mismatch, . - t3_fail_mismatch

/* ============================================================================
 * Internal: t3_capture_puts(a0 = cstr) -> a0 = ERR_OK
 *   Appends `cstr` into `t3_cap_buf` (guarded, 4 KB). Fails fatally on overflow.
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
 * Internal: t3_noop_yield() / t3_noop_set_busy(a0) -> ERR_OK
 * ============================================================================ */
.type   t3_noop_yield, @function
t3_noop_yield:
    ret
.size t3_noop_yield, . - t3_noop_yield

.type   t3_noop_set_busy, @function
t3_noop_set_busy:
    li      a0, ERR_OK
    ret
.size t3_noop_set_busy, . - t3_noop_set_busy

/* ============================================================================
 * Internal: t3_next_script_line(a0 = cursor, a1 = dst, a2 = dst_size)
 *           -> a0 = next_cursor, a1 = had_line (1 if cursor was not at NUL)
 *   Reads one line from an embedded `.script` file (stripping '\r' for CRLF
 *   compatibility). Fails fatally if line length >= dst_size (no silent clamp).
 * ============================================================================ */
.type   t3_next_script_line, @function
t3_next_script_line:
    lbu     t0, 0(a0)
    beqz    t0, .Lnsl_eof

    addi    t1, a2, -1                  /* max chars */
    li      t2, 0                       /* count */
    li      t3, '\n'
    li      t4, '\r'

.Lnsl_loop:
    lbu     t0, 0(a0)
    beqz    t0, .Lnsl_end
    beq     t0, t3, .Lnsl_skip_lf
    beq     t0, t4, .Lnsl_skip_cr
    bgeu    t2, t1, .Lnsl_too_long
    sb      t0, 0(a1)
    addi    a1, a1, 1
    addi    t2, t2, 1
.Lnsl_skip_cr:
    addi    a0, a0, 1
    j       .Lnsl_loop

.Lnsl_skip_lf:
    addi    a0, a0, 1                   /* consume '\n' */
.Lnsl_end:
    sb      zero, 0(a1)
    li      a1, 1
    ret

.Lnsl_eof:
    sb      zero, 0(a1)
    li      a1, 0
    ret

.Lnsl_too_long:
    la      a0, str_t3_err_line_long
    mv      a1, t2
    mv      a2, t1
    j       test_fail
.size t3_next_script_line, . - t3_next_script_line

/* ============================================================================
 * Internal: t3_next_actual_line(a0 = cursor, a1 = dst, a2 = dst_size)
 *           -> a0 = next_cursor, a1 = had_line, a2 = had_nl (1 if '\n' seen)
 *   Reads one line from captured tool output (`t3_cap_buf`). Preserves '\r'
 *   verbatim (catches stray CR), distinguishes missing trailing '\n' (`a2=0`),
 *   and fails fatally if line length >= dst_size (no silent truncation).
 * ============================================================================ */
.type   t3_next_actual_line, @function
t3_next_actual_line:
    lbu     t0, 0(a0)
    beqz    t0, .Lnal_eof

    addi    t1, a2, -1                  /* max chars */
    li      t2, 0                       /* count */
    li      t3, '\n'

.Lnal_loop:
    lbu     t0, 0(a0)
    beqz    t0, .Lnal_no_nl
    beq     t0, t3, .Lnal_got_nl
    bgeu    t2, t1, .Lnal_too_long
    sb      t0, 0(a1)
    addi    a1, a1, 1
    addi    t2, t2, 1
    addi    a0, a0, 1
    j       .Lnal_loop

.Lnal_got_nl:
    addi    a0, a0, 1                   /* consume '\n' */
    sb      zero, 0(a1)
    li      a1, 1
    li      a2, 1
    ret

.Lnal_no_nl:
    sb      zero, 0(a1)
    li      a1, 1
    li      a2, 0
    ret

.Lnal_eof:
    sb      zero, 0(a1)
    li      a1, 0
    li      a2, 0
    ret

.Lnal_too_long:
    la      a0, str_t3_err_line_long
    mv      a1, t2
    mv      a2, t1
    j       test_fail
.size t3_next_actual_line, . - t3_next_actual_line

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
 * Runner-Local Built-In: t3_cmd_pwd(disk, cwd, argc, argv, ops_ptr)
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
 * Runner-Local Built-In: t3_cmd_cd(disk, cwd, argc, argv, ops_ptr)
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
 * Dispatch Table, Test Case Table & Embedded Unified `.script` Files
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
    .word   str_case_01, script_01_basic
    .word   str_case_02, script_02_cp_mv
    .word   str_case_03, script_03_errors
    .word   str_case_04, script_04_rec_multi
    .word   str_case_05, script_05_glob
    .word   str_case_06, script_06_cat
    .word   0,           0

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
str_case_05:            .asciz "Tier 3.5: multi-segment '*' wildcard globbing (ls, rm, cp, mv)"
str_case_06:            .asciz "Tier 3.6: multi-arg cat, -o / -a file output, wildcards, guards"
str_case_07:            .asciz "Tier 3.7: ls -l 'x' OAEX, cat NUL-to-space, >512B, raw cat -o"
str_t3_b_dasho:         .asciz "-o"
str_t3_b_sl_cat2:       .asciz "/cat2.bin"
str_t3_b_cato_rc:       .asciz "T3.7 cat -o /cat2.bin rc"
str_t3_b_cato_quiet:    .asciz "T3.7 cat -o prints nothing"
str_t3_b_cato_open:     .asciz "T3.7 open /cat2.bin"
str_t3_b_cato_len:      .asciz "T3.7 /cat2.bin len==605"
str_t3_b_cato_599:      .asciz "T3.7 /cat2.bin [599]=='Z'"
str_t3_b_cato_600:      .asciz "T3.7 /cat2.bin [600]=='A'"
str_t3_b_cato_601:      .asciz "T3.7 /cat2.bin [601]==NUL"
str_t3_b_cato_603:      .asciz "T3.7 /cat2.bin [603]==NUL"
str_t3_b_cato_604:      .asciz "T3.7 /cat2.bin [604]=='C'"
str_t3_b_prog:          .asciz "prog"
str_t3_b_sl_prog:       .asciz "/prog"
str_t3_b_dashl:         .asciz "-l"
str_t3_b_exp_ls:        .asciz "x         32  prog\n"
str_t3_b_nul:           .asciz "nul.bin"
str_t3_b_sl_nul:        .asciz "/nul.bin"
bin_t3_nul_data:        .byte  'A', 0x00, 'B', 0x00, 'C'
str_t3_b_exp_nul:       .asciz "A B C\n"
str_t3_b_big:           .asciz "big.txt"
str_t3_b_sl_big:        .asciz "/big.txt"
str_t3_b_root:          .asciz "T3.7 open root"
str_t3_b_cr_prog:       .asciz "T3.7 create prog"
str_t3_b_wr_prog:       .asciz "T3.7 write prog"
str_t3_b_ls_rc:         .asciz "T3.7 ls -l /prog rc"
str_t3_b_ls_out:        .asciz "T3.7 ls -l /prog 'x'"
str_t3_b_cr_nul:        .asciz "T3.7 create nul.bin"
str_t3_b_wr_nul:        .asciz "T3.7 write nul.bin"
str_t3_b_catn_rc:       .asciz "T3.7 cat /nul.bin rc"
str_t3_b_catn_out:      .asciz "T3.7 cat /nul.bin out"
str_t3_b_cr_big:        .asciz "T3.7 create big.txt"
str_t3_b_wr_big:        .asciz "T3.7 write big.txt"
str_t3_b_catb_rc:       .asciz "T3.7 cat /big.txt rc"
str_t3_b_catb_len:      .asciz "T3.7 cat /big.txt len==601"
str_t3_b_catb_0:        .asciz "T3.7 cat /big.txt [0]"
str_t3_b_catb_511:      .asciz "T3.7 cat /big.txt [511]"
str_t3_b_catb_512:      .asciz "T3.7 cat /big.txt [512]"
str_t3_b_catb_599:      .asciz "T3.7 cat /big.txt [599]"
str_t3_b_catb_nl:       .asciz "T3.7 cat /big.txt [600]==nl"

str_t3_vol_label:       .asciz "T3TEST"
str_t3_nl:              .asciz "\n"
str_t3_exit_nz:         .asciz "Exited with non-zero error status "
str_t3_usage_pwd:       .asciz "Usage: pwd\n"
str_t3_usage_cd:        .asciz "Usage: cd [path]\n"
str_t3_err_not_dir:     .asciz "Not a directory.\n"
str_t3_err_fmt:         .asciz "Tier 3: oafs_disk_format failed"
str_t3_err_cmd:         .asciz "Tier 3: unknown command in script"
str_t3_err_cap_ovf:     .asciz "Tier 3: capture buffer overflow"
str_t3_err_line_long:   .asciz "Tier 3: line exceeds T3_LINE_BUF_SIZE"
str_t3_exp_nl:          .asciz "<trailing newline>"

str_t3_mm_hdr:          .asciz "\n[FAIL] Tier 3 transcript mismatch in "
str_t3_mm_line:         .asciz " at line "
str_t3_mm_exp:          .asciz "\n  exp: "
str_t3_mm_got:          .asciz "\n  got: "
str_t3_no_more_out:     .asciz "<no more output>"
str_t3_eof:             .asciz "<EOF>"

str_can_cap:            .asciz "t3_cap_buf canary"
str_can_cwd:            .asciz "t3_cwd canary"
str_can_line:           .asciz "t3_line_buf canary"
str_can_tok:            .asciz "t3_tok_buf canary"

script_01_basic:
    .incbin "tests/01_basic.script"
    .byte   0

script_02_cp_mv:
    .incbin "tests/02_cp_mv.script"
    .byte   0

script_03_errors:
    .incbin "tests/03_errors.script"
    .byte   0

script_04_rec_multi:
    .incbin "tests/04_recursive_multi.script"
    .byte   0

script_05_glob:
    .incbin "tests/05_glob.script"
    .byte   0

script_06_cat:
    .incbin "tests/06_cat.script"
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
