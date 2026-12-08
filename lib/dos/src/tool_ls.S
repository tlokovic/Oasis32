/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_ls` (List Directory Entries)
 * ============================================================================
 * Signature:
 *   dos_tool_ls(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = ops_ptr)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   ls [-l] [path]
 *
 * Supports multi-segment `*` wildcards via `oasis32_glob`: prints each matched
 * entry directly (without descending into matched directories) and fails with
 * `No matches found for '<pattern>'` if a wildcard matches 0 entries.
 *
 * Reference: docs/helpfiles/ls.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "dos_tools.h"
#include "glob.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

.section .text.dos_tool_ls, "ax", @progbits
.global dos_tool_ls
.type   dos_tool_ls, @function
dos_tool_ls:
    /* Stack layout (976 B, 16-byte aligned):
     *   [  0.. 15] file_ctx  (OAFS_FILE_SIZE = 16 B)
     *   [ 16.. 31] child_ctx (OAFS_FILE_SIZE = 16 B)
     *   [ 32..287] path_buf  (PATH_BUF_SIZE = 256 B)
     *   [288..335] name_buf  (PATH_COMPONENT_BUF_SIZE = 48 B)
     *   [336..927] glob_ctx  (GLOB_CTX_SIZE = 592 B)
     *   [928..975] saved regs (ra, s0..s10 = 12 words = 48 B)
     */
    addi    sp, sp, -976
    sw      ra, 972(sp)
    sw      s0, 968(sp)                 /* disk */
    sw      s1, 964(sp)                 /* cwd */
    sw      s2, 960(sp)                 /* argc / raw pattern (glob mode) */
    sw      s3, 956(sp)                 /* argv */
    sw      s4, 952(sp)                 /* puts_fn */
    sw      s5, 948(sp)                 /* long_mode (0 or 1) */
    sw      s6, 944(sp)                 /* path_arg / entry head_lba */
    sw      s7, 940(sp)                 /* entry flags */
    sw      s8, 936(sp)                 /* yield_fn */
    sw      s9, 932(sp)                 /* matched_count (glob mode) */
    sw      s10, 928(sp)                /* show_full_path (glob mode) */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)
    lw      s8, DOS_TOOL_OPS_OFF_YIELD(a4)

    li      s5, 0                       /* long_mode = 0 */
    la      s6, str_ls_dot              /* default path = "." */

    li      t0, 1
    beq     s2, t0, .Lls_open
    li      t0, 3
    bgtu    s2, t0, .Lls_usage

    /* Inspect argv[1] */
    lw      s6, 4(s3)
    mv      a0, s6
    la      a1, str_ls_flag_l
    call    str_eq
    bnez    a0, .Lls_opt_l

    /* argv[1] is not "-l": reject argc == 3 or unknown "-*" flag */
    li      t0, 2
    bne     s2, t0, .Lls_usage
    lbu     t0, 0(s6)
    li      t1, '-'
    beq     t0, t1, .Lls_usage
    j       .Lls_open

.Lls_opt_l:
    li      s5, 1                       /* long_mode = 1 */
    la      s6, str_ls_dot
    li      t0, 3
    bne     s2, t0, .Lls_open
    lw      s6, 8(s3)                   /* argv[2] */

.Lls_open:
    /* Check whether path_arg contains '*' wildcard */
    mv      a0, s6
    call    glob_has_wildcard
    bnez    a0, .Lls_glob

    /* --------------------------------------------------------------------
     * Literal path mode (0 wildcards)
     * -------------------------------------------------------------------- */
    mv      a0, s1                      /* cwd */
    mv      a1, s6                      /* raw path */
    addi    a2, sp, 32                  /* path_buf */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lls_err

    mv      a0, s0                      /* disk */
    addi    a1, sp, 32                  /* path_buf */
    mv      a2, sp                      /* file_ctx */
    call    dos_util_open_path
    bltz    a0, .Lls_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lls_dir

    /* Regular file: find basename in path_buf */
    addi    a0, sp, 32
    call    dos_util_path_basename
    bnez    s5, .Lls_print_file_long
    jalr    s4
    li      a0, 0x0A
    mv      a1, s4
    call    dos_util_putc
    j       .Lls_ok

.Lls_print_file_long:
    li      a1, 0                       /* regular file flags */
    mv      a2, sp                      /* file_ctx */
    mv      a3, s4                      /* puts_fn */
    call    ls_print_long_entry
    bltz    a0, .Lls_err
    j       .Lls_ok

.Lls_dir:
    mv      a0, sp                      /* file_ctx */
    call    oafs_dir_rewind
    bltz    a0, .Lls_err

.Lls_read_loop:
    jalr    s8                          /* cooperative yield */
    mv      a0, sp                      /* file_ctx */
    addi    a1, sp, 288                 /* name_buf */
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lls_ok
    bltz    a0, .Lls_err

    mv      s6, a1                      /* save entry head_lba */
    mv      s7, a2                      /* save entry flags */
    bnez    s5, .Lls_dir_long

    addi    a0, sp, 288                 /* name_buf */
    jalr    s4
    andi    t0, s7, OAFS_FLAG_DIR
    beqz    t0, 2f
    li      a0, PATH_SEP                /* trailing '/' for directories */
    mv      a1, s4
    call    dos_util_putc
2:
    li      a0, 0x0A
    mv      a1, s4
    call    dos_util_putc
    j       .Lls_read_loop

.Lls_dir_long:
    andi    t0, s7, OAFS_FLAG_DIR
    bnez    t0, .Lls_dir_long_print

    /* Regular file entry: open head_lba into child_ctx for magic + O(1) stat */
    mv      a0, s0                      /* disk */
    addi    a1, sp, 16                  /* child_ctx */
    mv      a2, s6                      /* head_lba */
    call    oafs_file_open_lba
    bltz    a0, .Lls_err

.Lls_dir_long_print:
    addi    a0, sp, 288                 /* name_buf */
    mv      a1, s7                      /* flags */
    addi    a2, sp, 16                  /* child_ctx */
    mv      a3, s4                      /* puts_fn */
    call    ls_print_long_entry
    bltz    a0, .Lls_err
    j       .Lls_read_loop

    /* --------------------------------------------------------------------
     * Wildcard glob mode: print each matched entry directly (no descent)
     * -------------------------------------------------------------------- */
.Lls_glob:
    mv      s2, s6                      /* s2 = raw pattern for error msg */
    li      s9, 0                       /* matched_count = 0 */

    /* Show full path if raw pattern contains '/', else basename */
    li      s10, 0
    mv      t0, s2
    li      t1, PATH_SEP
1:
    lbu     t2, 0(t0)
    beqz    t2, 2f
    bne     t2, t1, 3f
    li      s10, 1
    j       2f
3:
    addi    t0, t0, 1
    j       1b
2:
    addi    a0, sp, 336                 /* glob_ctx */
    mv      a1, s0                      /* disk */
    mv      a2, s1                      /* cwd */
    mv      a3, s2                      /* raw pattern */
    call    glob_open
    bltz    a0, .Lls_err

.Lls_glob_loop:
    jalr    s8                          /* cooperative yield */
    addi    a0, sp, 336                 /* glob_ctx */
    addi    a1, sp, 32                  /* path_buf */
    li      a2, PATH_BUF_SIZE
    call    glob_next
    bltz    a0, .Lls_err
    beqz    a0, .Lls_glob_done

    addi    s9, s9, 1
    mv      s7, a1                      /* entry_flags */
    mv      s6, a3                      /* entry_head_lba */

    /* Choose display string: full path_buf (s10 != 0) or basename (s10 == 0) */
    addi    a0, sp, 32
    bnez    s10, .Lls_glob_disp_ready
    call    dos_util_path_basename

.Lls_glob_disp_ready:
    bnez    s5, .Lls_glob_long

    jalr    s4
    andi    t0, s7, OAFS_FLAG_DIR
    beqz    t0, 4f
    li      a0, PATH_SEP
    mv      a1, s4
    call    dos_util_putc
4:
    li      a0, 0x0A
    mv      a1, s4
    call    dos_util_putc
    j       .Lls_glob_loop

.Lls_glob_long:
    mv      s3, a0                      /* save disp_name across open_lba */
    andi    t0, s7, OAFS_FLAG_DIR
    bnez    t0, .Lls_glob_long_print

    mv      a0, s0                      /* disk */
    addi    a1, sp, 16                  /* child_ctx */
    mv      a2, s6                      /* head_lba */
    call    oafs_file_open_lba
    bltz    a0, .Lls_err

.Lls_glob_long_print:
    mv      a0, s3                      /* disp_name */
    mv      a1, s7                      /* flags */
    addi    a2, sp, 16                  /* child_ctx */
    mv      a3, s4                      /* puts_fn */
    call    ls_print_long_entry
    bltz    a0, .Lls_err
    j       .Lls_glob_loop

.Lls_glob_done:
    bnez    s9, .Lls_ok
    mv      a0, s2                      /* raw pattern */
    mv      a1, s4                      /* puts_fn */
    call    dos_util_print_no_matches
    li      a0, 1
    j       .Lls_ret

.Lls_ok:
    li      a0, 0
    j       .Lls_ret

.Lls_usage:
    la      a0, str_ls_usage
    jalr    s4
    li      a0, 1
    j       .Lls_ret

.Lls_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lls_ret:
    lw      s10, 928(sp)
    lw      s9, 932(sp)
    lw      s8, 936(sp)
    lw      s7, 940(sp)
    lw      s6, 944(sp)
    lw      s5, 948(sp)
    lw      s4, 952(sp)
    lw      s3, 956(sp)
    lw      s2, 960(sp)
    lw      s1, 964(sp)
    lw      s0, 968(sp)
    lw      ra, 972(sp)
    addi    sp, sp, 976
    ret
.size dos_tool_ls, . - dos_tool_ls

/* ============================================================================
 * Internal Helper: ls_print_long_entry(a0 = name, a1 = flags,
 *                                      a2 = file_or_0, a3 = puts_fn)
 *   Prints one long-format `ls -l` row:
 *     `<type> <10-char right-aligned size>  <name>[/]\n`
 * ============================================================================ */
.section .text.ls_print_long_entry, "ax", @progbits
.type   ls_print_long_entry, @function
ls_print_long_entry:
    /* Stack: [0..15] dec_buf (16 B), [16..47] saved regs (ra, s0..s4) */
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* name_cstr */
    sw      s1, 36(sp)                  /* flags / pad count */
    sw      s2, 32(sp)                  /* file handle */
    sw      s3, 28(sp)                  /* type char ('-', 'x') */
    sw      s4, 24(sp)                  /* puts_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s4, a3

    andi    t0, s1, OAFS_FLAG_DIR
    beqz    t0, .Llsle_file

    /* Directory row: "d          -  <name>/\n" (no extra SD read) */
    la      a0, str_ls_long_dir
    jalr    s4
    mv      a0, s0
    jalr    s4
    la      a0, str_ls_slash_nl
    jalr    s4
    li      a0, ERR_OK
    j       .Llsle_ret

.Llsle_file:
    li      s3, '-'

    /* Scan basename (after last '/', if any) for '.' */
    mv      t0, s0
    mv      t3, s0                      /* basename start */
    li      t1, PATH_SEP
1:
    lbu     t2, 0(t0)
    beqz    t2, 2f
    bne     t2, t1, 3f
    addi    t3, t0, 1
3:
    addi    t0, t0, 1
    j       1b
2:
    mv      t0, t3
    li      t1, '.'
.Llsle_dot_scan:
    lbu     t2, 0(t0)
    beqz    t2, .Llsle_check_magic
    beq     t2, t1, .Llsle_stat         /* has extension -> keep '-' */
    addi    t0, t0, 1
    j       .Llsle_dot_scan

.Llsle_check_magic:
    mv      a0, s2
    mv      a1, sp                      /* dec_buf */
    li      a2, 4
    call    oafs_file_read
    bltz    a0, .Llsle_ret
    li      t0, 4
    bne     a0, t0, .Llsle_stat
    lw      t1, 0(sp)
    li      t2, DOS_EXE_HEADER_MAGIC
    bne     t1, t2, .Llsle_stat
    li      s3, 'x'

.Llsle_stat:
    mv      a0, s2
    call    oafs_file_stat
    bltz    a0, .Llsle_ret

    /* Format byte size into dec_buf -> a0 = dec_len (1..10) */
    mv      a0, a1
    mv      a1, sp                      /* dec_buf */
    li      a2, 16
    call    str_u32_to_dec
    li      t0, 11
    sub     s1, t0, a0                  /* pad spaces = 11 - dec_len (1..10) */

    mv      a0, s3                      /* '-' or 'x' */
    mv      a1, s4
    call    dos_util_putc

.Llsle_pad:
    blez    s1, .Llsle_size
    li      a0, ' '
    mv      a1, s4
    call    dos_util_putc
    addi    s1, s1, -1
    j       .Llsle_pad

.Llsle_size:
    mv      a0, sp                      /* dec_buf */
    jalr    s4
    la      a0, str_ls_two_sp
    jalr    s4
    mv      a0, s0
    jalr    s4
    li      a0, 0x0A
    mv      a1, s4
    call    dos_util_putc
    li      a0, ERR_OK

.Llsle_ret:
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size ls_print_long_entry, . - ls_print_long_entry

.section .rodata.dos_tool_ls, "a", @progbits
str_ls_dot:             .asciz "."
str_ls_flag_l:          .asciz "-l"
str_ls_usage:           .asciz "Usage: ls [-l] [path]\n"
str_ls_long_dir:        .asciz "d          -  "
str_ls_two_sp:          .asciz "  "
str_ls_slash_nl:        .asciz "/\n"
