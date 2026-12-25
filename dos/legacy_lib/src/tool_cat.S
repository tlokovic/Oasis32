/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_cat` (Concatenate / Print Files)
 * ============================================================================
 * Signature:
 *   dos_tool_cat(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = ops_ptr)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   cat [-o <outfile> | -a <outfile>] <src> [src ...]
 *
 * Sources accept multi-segment `*` wildcards via `oasis32_glob` (fail-fast on
 * the first error or unmatched pattern). Sources are processed in argument
 * order; glob matches are processed in directory order.
 *
 * Console mode (no -o/-a): one streaming pass. Embedded NULs are printed as
 * spaces; a trailing '\n' is added if the last byte printed was not '\n'.
 *
 * File mode (-o / -a): two passes over the source list.
 *   Pass 0 (validate): every source must exist, be a regular file, and differ
 *     from the output path (normalized absolute path compare; OasisFS has no
 *     hard links). Nothing is written if validation fails.
 *   Open output: create if missing (FourCC = first source's type); `-o`
 *     truncates an existing file and sets its FourCC to the first source's;
 *     `-a` seeks to EOF and keeps the existing FourCC.
 *   Pass 1 (emit): stream raw bytes of each source into the output. A source
 *     equal to the output path here can only be a glob match on an output
 *     file that did not exist during Pass 0; it is skipped (the source set is
 *     snapshotted at validation time, as a shell expands globs before `>`).
 *
 * Reference: docs/helpfiles/cat.txt
 * ============================================================================
 */

#include "abi/devices.h"
#include "dos_abi.h"
#include "dos_tools.h"
#include "glob.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

#define CAT_MODE_CONSOLE        0
#define CAT_MODE_OVERWRITE      1
#define CAT_MODE_APPEND         2

#define CAT_PASS_VALIDATE       0
#define CAT_PASS_EMIT           1

/* Stack frame offsets (1792 B, 16-byte aligned) */
#define CAT_OFF_SRC_FILE        0       /* 16 B */
#define CAT_OFF_DST_DIR         16      /* 16 B */
#define CAT_OFF_DST_FILE        32      /* 16 B */
#define CAT_OFF_SRC_ABS         48      /* 256 B */
#define CAT_OFF_DST_ABS         304     /* 256 B */
#define CAT_OFF_LEAF            560     /* 48 B */
#define CAT_OFF_GLOB            608     /* GLOB_CTX_SIZE = 592 B */
#define CAT_OFF_IO              1200    /* DISK_SECTOR_SIZE + 4 = 516 B */
#define CAT_OFF_MATCHED         1716    /* 4 B: glob matches for current arg */
#define CAT_OFF_FIRST_TYPE      1720    /* 4 B: first source FourCC */
#define CAT_OFF_HAVE_TYPE       1724    /* 4 B: first_type captured (0/1) */
#define CAT_FRAME_SIZE          1792    /* saved regs at [1740..1791] */

.section .text.dos_tool_cat, "ax", @progbits
.global dos_tool_cat
.type   dos_tool_cat, @function
dos_tool_cat:
    addi    sp, sp, -CAT_FRAME_SIZE
    sw      ra, 1788(sp)
    sw      s0, 1784(sp)                /* disk */
    sw      s1, 1780(sp)                /* cwd */
    sw      s2, 1776(sp)                /* argc */
    sw      s3, 1772(sp)                /* argv */
    sw      s4, 1768(sp)                /* puts_fn */
    sw      s5, 1764(sp)                /* yield_fn */
    sw      s6, 1760(sp)                /* mode (CAT_MODE_*) */
    sw      s7, 1756(sp)                /* arg index i */
    sw      s8, 1752(sp)                /* first source arg index */
    sw      s9, 1748(sp)                /* pass (CAT_PASS_*) */
    sw      s10, 1744(sp)               /* in_glob (0 or 1) */
    sw      s11, 1740(sp)               /* last byte printed (console) */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)
    lw      s5, DOS_TOOL_OPS_OFF_YIELD(a4)

    li      s6, CAT_MODE_CONSOLE
    li      s8, 1
    li      s9, CAT_PASS_EMIT
    li      s11, 0
    sw      zero, CAT_OFF_HAVE_TYPE(sp)

    li      t0, 2
    bltu    s2, t0, .Lcat_usage

    /* Parse optional leading `-o <out>` / `-a <out>` */
    lw      t0, 4(s3)                   /* argv[1] */
    lbu     t1, 0(t0)
    li      t2, '-'
    bne     t1, t2, .Lcat_args_done
    lbu     t1, 1(t0)
    beqz    t1, .Lcat_usage             /* bare "-" */
    lbu     t2, 2(t0)
    bnez    t2, .Lcat_usage             /* flag must be exactly 2 chars */
    li      s6, CAT_MODE_OVERWRITE
    li      t2, 'o'
    beq     t1, t2, 1f
    li      s6, CAT_MODE_APPEND
    li      t2, 'a'
    bne     t1, t2, .Lcat_usage
1:
    li      t0, 4
    bltu    s2, t0, .Lcat_usage         /* need <outfile> and >= 1 source */
    li      s8, 3
    li      s9, CAT_PASS_VALIDATE

    /* Resolve output path into dst_abs */
    mv      a0, s1
    lw      a1, 8(s3)                   /* argv[2] */
    addi    a2, sp, CAT_OFF_DST_ABS
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcat_err

    /* Reject an output path that is an existing directory (incl. "/") */
    mv      a0, s0
    addi    a1, sp, CAT_OFF_DST_ABS
    addi    a2, sp, CAT_OFF_DST_FILE
    call    dos_util_open_path
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcat_args_done
    bltz    a0, .Lcat_err
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcat_is_dir

.Lcat_args_done:
    /* -------------------------------------------------------------------
     * Per-pass loop over argv[s8 .. argc-1]
     * ------------------------------------------------------------------- */
.Lcat_pass_start:
    mv      s7, s8

.Lcat_src_loop:
    bgeu    s7, s2, .Lcat_pass_done

    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a0, 0(t0)                   /* argv[i] */
    call    glob_has_wildcard
    bnez    a0, .Lcat_glob_start

    /* Literal source */
    li      s10, 0
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a1, 0(t0)
    mv      a0, s1
    addi    a2, sp, CAT_OFF_SRC_ABS
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcat_err
    j       .Lcat_have_src

.Lcat_glob_start:
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a3, 0(t0)                   /* raw pattern */
    addi    a0, sp, CAT_OFF_GLOB
    mv      a1, s0
    mv      a2, s1
    call    glob_open
    bltz    a0, .Lcat_err
    li      s10, 1
    sw      zero, CAT_OFF_MATCHED(sp)

.Lcat_glob_next:
    addi    a0, sp, CAT_OFF_GLOB
    addi    a1, sp, CAT_OFF_SRC_ABS
    li      a2, PATH_BUF_SIZE
    call    glob_next
    bltz    a0, .Lcat_err
    bnez    a0, .Lcat_glob_hit

    lw      t0, CAT_OFF_MATCHED(sp)
    beqz    t0, .Lcat_no_matches
    addi    s7, s7, 1
    j       .Lcat_src_loop

.Lcat_glob_hit:
    lw      t0, CAT_OFF_MATCHED(sp)
    addi    t0, t0, 1
    sw      t0, CAT_OFF_MATCHED(sp)

.Lcat_have_src:
    /* Self-aliasing check (file mode only; dst_abs unused in console mode) */
    beqz    s6, .Lcat_open_src
    addi    a0, sp, CAT_OFF_SRC_ABS
    addi    a1, sp, CAT_OFF_DST_ABS
    call    str_eq
    beqz    a0, .Lcat_open_src
    beqz    s9, .Lcat_alias             /* Pass 0: pre-existing alias -> error */
    j       .Lcat_next_src              /* Pass 1: newly created dst -> skip */

.Lcat_open_src:
    mv      a0, s0
    addi    a1, sp, CAT_OFF_SRC_ABS
    addi    a2, sp, CAT_OFF_SRC_FILE
    call    dos_util_open_path
    bltz    a0, .Lcat_err
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcat_is_dir

    bnez    s9, .Lcat_emit

    /* Pass 0: capture first source's FourCC */
    lw      t0, CAT_OFF_HAVE_TYPE(sp)
    bnez    t0, .Lcat_next_src
    sw      a2, CAT_OFF_FIRST_TYPE(sp)
    li      t0, 1
    sw      t0, CAT_OFF_HAVE_TYPE(sp)
    j       .Lcat_next_src

.Lcat_emit:
    beqz    s6, .Lcat_print_loop

    /* File mode: raw byte copy into dst_file */
    addi    a0, sp, CAT_OFF_SRC_FILE
    addi    a1, sp, CAT_OFF_DST_FILE
    mv      a2, s5
    call    dos_util_copy_file
    bltz    a0, .Lcat_err
    j       .Lcat_next_src

    /* Console mode: stream 512-byte chunks, replacing embedded NULs */
.Lcat_print_loop:
    addi    a0, sp, CAT_OFF_SRC_FILE
    addi    a1, sp, CAT_OFF_IO
    li      a2, DISK_SECTOR_SIZE
    call    oafs_file_read
    bltz    a0, .Lcat_err
    beqz    a0, .Lcat_next_src

    addi    t0, sp, CAT_OFF_IO
    add     t1, t0, a0
    sb      zero, 0(t1)
    lbu     s11, -1(t1)
    li      t2, 0x20                    /* ' ' */
.Lcat_san_loop:
    lbu     t3, 0(t0)
    bnez    t3, 1f
    sb      t2, 0(t0)
1:
    addi    t0, t0, 1
    bltu    t0, t1, .Lcat_san_loop

    addi    a0, sp, CAT_OFF_IO
    jalr    s4
    jalr    s5                          /* cooperative yield */
    j       .Lcat_print_loop

.Lcat_next_src:
    bnez    s10, .Lcat_glob_next
    addi    s7, s7, 1
    j       .Lcat_src_loop

.Lcat_pass_done:
    bnez    s9, .Lcat_finish

    /* -------------------------------------------------------------------
     * Validation passed: open/create the output, then run the emit pass
     * ------------------------------------------------------------------- */
    mv      a0, s0
    addi    a1, sp, CAT_OFF_DST_ABS
    addi    a2, sp, CAT_OFF_DST_DIR
    addi    a3, sp, CAT_OFF_LEAF
    call    dos_util_walk_to_parent
    bltz    a0, .Lcat_err

    addi    a0, sp, CAT_OFF_DST_DIR
    addi    a1, sp, CAT_OFF_DST_FILE
    addi    a2, sp, CAT_OFF_LEAF
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lcat_create_out
    bltz    a0, .Lcat_err

    li      t0, CAT_MODE_APPEND
    beq     s6, t0, .Lcat_seek_end

    /* -o on existing file: truncate and adopt first source's FourCC */
    addi    a0, sp, CAT_OFF_DST_FILE
    call    oafs_file_truncate
    bltz    a0, .Lcat_err
    addi    a0, sp, CAT_OFF_DST_DIR
    addi    a1, sp, CAT_OFF_LEAF
    lw      a2, CAT_OFF_FIRST_TYPE(sp)
    call    oafs_dir_set_type
    bltz    a0, .Lcat_err
    j       .Lcat_out_ready

.Lcat_seek_end:
    addi    a0, sp, CAT_OFF_DST_FILE
    li      a1, 0
    li      a2, OAFS_SEEK_END
    call    oafs_file_seek
    bltz    a0, .Lcat_err
    j       .Lcat_out_ready

.Lcat_create_out:
    addi    a0, sp, CAT_OFF_DST_DIR
    addi    a1, sp, CAT_OFF_DST_FILE
    addi    a2, sp, CAT_OFF_LEAF
    li      a3, 0
    lw      a4, CAT_OFF_FIRST_TYPE(sp)
    call    oafs_dir_create
    bltz    a0, .Lcat_err

.Lcat_out_ready:
    li      s9, CAT_PASS_EMIT
    j       .Lcat_pass_start

.Lcat_finish:
    bnez    s6, .Lcat_ok
    /* Console mode: ensure output ends with '\n' */
    beqz    s11, .Lcat_ok
    li      t0, 0x0A
    beq     s11, t0, .Lcat_ok
    li      a0, 0x0A
    mv      a1, s4
    call    dos_util_putc

.Lcat_ok:
    li      a0, 0
    j       .Lcat_ret

.Lcat_no_matches:
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a0, 0(t0)
    mv      a1, s4
    call    dos_util_print_no_matches
    li      a0, 1
    j       .Lcat_ret

.Lcat_usage:
    la      a0, str_cat_usage
    j       .Lcat_msg

.Lcat_is_dir:
    la      a0, str_cat_err_dir
    j       .Lcat_msg

.Lcat_alias:
    la      a0, str_cat_err_alias
.Lcat_msg:
    jalr    s4
    li      a0, 1
    j       .Lcat_ret

.Lcat_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lcat_ret:
    lw      s11, 1740(sp)
    lw      s10, 1744(sp)
    lw      s9, 1748(sp)
    lw      s8, 1752(sp)
    lw      s7, 1756(sp)
    lw      s6, 1760(sp)
    lw      s5, 1764(sp)
    lw      s4, 1768(sp)
    lw      s3, 1772(sp)
    lw      s2, 1776(sp)
    lw      s1, 1780(sp)
    lw      s0, 1784(sp)
    lw      ra, 1788(sp)
    addi    sp, sp, CAT_FRAME_SIZE
    ret
.size dos_tool_cat, . - dos_tool_cat

.section .rodata.dos_tool_cat, "a", @progbits
str_cat_usage:          .asciz "Usage: cat [-o|-a <outfile>] <path ...>\n"
str_cat_err_dir:        .asciz "Is a directory.\n"
str_cat_err_alias:      .asciz "Output file is also an input.\n"
