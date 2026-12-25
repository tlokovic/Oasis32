/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_mv` (Move / Rename Entries)
 * ============================================================================
 * Signature:
 *   dos_tool_mv(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = ops_ptr)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   mv <src ...> <dst>
 *
 * Supports multi-segment `*` wildcards on source arguments via `oasis32_glob`
 * (mutation-safe O(1) moves; fail-fast on first error or unmatched wildcard;
 * multi-match glob requires `<dst>` to be an existing directory before moving).
 *
 * Reference: docs/helpfiles/mv.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "dos_tools.h"
#include "glob.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

.section .text.dos_tool_mv, "ax", @progbits
.global dos_tool_mv
.type   dos_tool_mv, @function
dos_tool_mv:
    /* Stack layout (1584 B, 16-byte aligned):
     *   [   0..  15] tmp_file      (16 B)
     *   [  16..  31] src_dir       (16 B)
     *   [  32..  47] dst_dir       (16 B)
     *   [  48.. 303] src_abs       (256 B)
     *   [ 304.. 559] dst_base_abs  (256 B)
     *   [ 560.. 815] dst_abs       (256 B)
     *   [ 816.. 863] src_leaf      (48 B)
     *   [ 864.. 911] dst_leaf      (48 B)
     *   [ 912..1503] glob_ctx      (GLOB_CTX_SIZE = 592 B)
     *   [1504..1507] in_glob       (4 B)
     *   [1508..1511] matched_count (4 B)
     *   [1520..1583] saved regs    (ra, s0..s9 = 11 words)
     */
    addi    sp, sp, -1584
    sw      ra, 1580(sp)
    sw      s0, 1576(sp)                /* disk */
    sw      s1, 1572(sp)                /* cwd */
    sw      s2, 1568(sp)                /* argc */
    sw      s3, 1564(sp)                /* argv */
    sw      s4, 1560(sp)                /* puts_fn */
    sw      s5, 1556(sp)                /* src_flags */
    sw      s6, 1552(sp)                /* dst_base_is_dir (0 or 1) */
    sw      s7, 1548(sp)                /* arg index i (1 .. argc-2) */
    sw      s8, 1544(sp)                /* dst_idx = argc - 1 */
    sw      s9, 1540(sp)                /* yield_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)
    lw      s9, DOS_TOOL_OPS_OFF_YIELD(a4)

    li      t0, 3
    bltu    s2, t0, .Lmv_usage

    /* Reject leading unknown '-' flags */
    lw      t0, 4(s3)
    lbu     t0, 0(t0)
    li      t1, '-'
    beq     t0, t1, .Lmv_usage

    addi    s8, s2, -1                  /* dst_idx = argc - 1 */

    /* Resolve destination (argv[argc - 1]) into dst_base_abs */
    slli    t0, s8, 2
    add     t0, s3, t0
    lw      a1, 0(t0)
    mv      a0, s1
    addi    a2, sp, 304                 /* dst_base_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmv_err

    /* Probe dst_base_abs to determine if it is an existing directory */
    li      s6, 0
    mv      a0, s0
    addi    a1, sp, 304
    mv      a2, sp
    call    dos_util_open_path
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lmv_chk_multi
    bltz    a0, .Lmv_err
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lmv_chk_multi
    li      s6, 1

.Lmv_chk_multi:
    li      t0, 3
    beq     s2, t0, .Lmv_loop_init
    beqz    s6, .Lmv_dst_not_dir

.Lmv_loop_init:
    li      s7, 1                       /* i = 1 */

.Lmv_src_loop:
    bgeu    s7, s8, .Lmv_ok

    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a0, 0(t0)                   /* argv[i] */
    call    glob_has_wildcard
    bnez    a0, .Lmv_glob_start

    /* Literal source argument */
    sw      zero, 1504(sp)              /* in_glob = 0 */
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a1, 0(t0)
    mv      a0, s1
    addi    a2, sp, 48                  /* src_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmv_err
    j       .Lmv_move_resolved

.Lmv_glob_start:
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a3, 0(t0)                   /* raw pattern */
    addi    a0, sp, 912                 /* glob_ctx */
    mv      a1, s0
    mv      a2, s1
    call    glob_open
    bltz    a0, .Lmv_err

    /* If dst is NOT a directory, peek to ensure exactly 1 match before moving */
    bnez    s6, .Lmv_glob_stream

    addi    a0, sp, 912
    addi    a1, sp, 48                  /* src_abs = match 1 */
    li      a2, PATH_BUF_SIZE
    call    glob_next
    bltz    a0, .Lmv_err
    beqz    a0, .Lmv_no_matches

    addi    a0, sp, 912
    addi    a1, sp, 560                 /* scratch = match 2? */
    li      a2, PATH_BUF_SIZE
    call    glob_next
    bltz    a0, .Lmv_err
    bnez    a0, .Lmv_dst_not_dir        /* 2+ matches require dir dst */

    sw      zero, 1504(sp)              /* single match ready in src_abs */
    j       .Lmv_move_resolved

.Lmv_glob_stream:
    li      t0, 1
    sw      t0, 1504(sp)                /* in_glob = 1 */
    sw      zero, 1508(sp)              /* matched_count = 0 */

.Lmv_glob_next:
    addi    a0, sp, 912
    addi    a1, sp, 48                  /* src_abs */
    li      a2, PATH_BUF_SIZE
    call    glob_next
    bltz    a0, .Lmv_err
    bnez    a0, .Lmv_glob_hit

    lw      t0, 1508(sp)
    beqz    t0, .Lmv_no_matches
    addi    s7, s7, 1
    j       .Lmv_src_loop

.Lmv_glob_hit:
    lw      t0, 1508(sp)
    addi    t0, t0, 1
    sw      t0, 1508(sp)

.Lmv_move_resolved:
    /* Walk to src parent (also rejects src_abs == "/") */
    mv      a0, s0
    addi    a1, sp, 48
    addi    a2, sp, 16                  /* src_dir */
    addi    a3, sp, 816                 /* src_leaf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lmv_err

    /* Verify src exists and record src_flags */
    addi    a0, sp, 16
    mv      a1, sp
    addi    a2, sp, 816
    call    oafs_dir_open
    bltz    a0, .Lmv_err
    mv      s5, a1                      /* src_flags */

    /* Self-move check #1: src_abs == dst_base_abs -> silent no-op */
    addi    a0, sp, 48
    addi    a1, sp, 304
    call    str_eq
    bnez    a0, .Lmv_next_src

    /* Compute final dst_abs */
    beqz    s6, .Lmv_dst_exact

    addi    a0, sp, 304
    addi    a1, sp, 816
    addi    a2, sp, 560                 /* dst_abs */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmv_err

    /* Self-move check #2 (e.g. `mv /d/f /d` -> dst_abs == /d/f) */
    addi    a0, sp, 48
    addi    a1, sp, 560
    call    str_eq
    bnez    a0, .Lmv_next_src
    j       .Lmv_guards

.Lmv_dst_exact:
    addi    a0, sp, 560
    addi    a1, sp, 304
    li      a2, PATH_BUF_SIZE
    call    str_copy
    bltz    a0, .Lmv_err

.Lmv_guards:
    andi    t0, s5, OAFS_FLAG_DIR
    beqz    t0, .Lmv_walk_dst

    addi    a0, sp, 48
    mv      a1, s1                      /* cwd */
    call    dos_util_path_is_same_or_ancestor
    bnez    a0, .Lmv_is_cwd

    addi    a0, sp, 48
    addi    a1, sp, 560
    call    dos_util_path_is_same_or_ancestor
    bnez    a0, .Lmv_into_self

.Lmv_walk_dst:
    mv      a0, s0
    addi    a1, sp, 560
    addi    a2, sp, 32                  /* dst_dir */
    addi    a3, sp, 864                 /* dst_leaf */
    call    dos_util_walk_to_parent
    bltz    a0, .Lmv_err

    addi    a0, sp, 32
    mv      a1, sp
    addi    a2, sp, 864
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lmv_do_move
    bltz    a0, .Lmv_err

    andi    t0, s5, OAFS_FLAG_DIR
    bnez    t0, .Lmv_exists
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lmv_is_dir

    addi    a0, sp, 32
    addi    a1, sp, 864
    call    oafs_dir_delete
    bltz    a0, .Lmv_err

.Lmv_do_move:
    addi    a0, sp, 16
    addi    a1, sp, 816
    addi    a2, sp, 32
    addi    a3, sp, 864
    call    oafs_dir_move
    bltz    a0, .Lmv_err

.Lmv_next_src:
    jalr    s9                          /* cooperative yield */
    lw      t0, 1504(sp)
    bnez    t0, .Lmv_glob_next
    addi    s7, s7, 1
    j       .Lmv_src_loop

.Lmv_no_matches:
    slli    t0, s7, 2
    add     t0, s3, t0
    lw      a0, 0(t0)
    mv      a1, s4
    call    dos_util_print_no_matches
    li      a0, 1
    j       .Lmv_ret

.Lmv_ok:
    li      a0, 0
    j       .Lmv_ret

.Lmv_usage:
    la      a0, str_mv_usage
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_dst_not_dir:
    la      a0, str_mv_err_dst_dir
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_is_dir:
    la      a0, str_mv_err_dir
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_is_cwd:
    la      a0, str_mv_err_cwd
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_into_self:
    la      a0, str_mv_err_self_dir
    jalr    s4
    li      a0, 1
    j       .Lmv_ret

.Lmv_exists:
    li      a0, OAFS_ERR_EXISTS
.Lmv_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Lmv_ret:
    lw      s9, 1540(sp)
    lw      s8, 1544(sp)
    lw      s7, 1548(sp)
    lw      s6, 1552(sp)
    lw      s5, 1556(sp)
    lw      s4, 1560(sp)
    lw      s3, 1564(sp)
    lw      s2, 1568(sp)
    lw      s1, 1572(sp)
    lw      s0, 1576(sp)
    lw      ra, 1580(sp)
    addi    sp, sp, 1584
    ret
.size dos_tool_mv, . - dos_tool_mv

.section .rodata.dos_tool_mv, "a", @progbits
str_mv_usage:           .asciz "Usage: mv <src ...> <dst>\n"
str_mv_err_dst_dir:     .asciz "Destination must be a directory.\n"
str_mv_err_dir:         .asciz "Is a directory.\n"
str_mv_err_cwd:         .asciz "Cannot move current directory.\n"
str_mv_err_self_dir:    .asciz "Cannot move a directory into itself.\n"
