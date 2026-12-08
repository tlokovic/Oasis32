/*
 * ============================================================================
 * Oasis32 Glob Library — Bounded-Depth OAFS Pull Iterator (`glob_walk.S`)
 * ============================================================================
 * Implements `glob_open` and `glob_next` over OasisFS (`oasis32_oafs`),
 * supporting multi-segment `*` wildcards up to `GLOB_MAX_WILDCARDS` (4).
 *
 * Key invariants:
 *   - Runs `path_resolve` upfront so `.` / `..` collapse syntactically.
 *   - Intermediate wildcard segments match directories only (`OAFS_FLAG_DIR`);
 *     leaf segments match both files and directories.
 *   - Each wildcard frame stores `(dir_head_lba, dir_cursor, pat_off, out_len)`
 *     (16 B) and re-opens + seeks on resume, making caller mutations (`rm`,
 *     `mv`) during iteration 100% safe.
 *   - Zero global `.data`/`.bss`; caller owns the 592-byte `glob_ctx`.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "glob.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

/* Internal `glob_ctx` layout (total 592 B = 0x250) */
#define GLOB_CTX_OFF_DISK       0x000
#define GLOB_CTX_OFF_DEPTH      0x004
#define GLOB_CTX_OFF_FLAGS      0x008
#define GLOB_CTX_OFF_RESERVED   0x00C
#define GLOB_CTX_OFF_FRAMES     0x010   /* 4 * 16 B = 64 B */
#define GLOB_CTX_OFF_PAT_BUF    0x050   /* 256 B */
#define GLOB_CTX_OFF_MAT_BUF    0x150   /* 256 B */

#define GLOB_FRAME_OFF_HEAD_LBA 0
#define GLOB_FRAME_OFF_CURSOR   4
#define GLOB_FRAME_OFF_PAT_OFF  8
#define GLOB_FRAME_OFF_OUT_LEN  12

#define GLOB_STATE_DONE         (1 << 0)
#define GLOB_STATE_LITERAL      (1 << 1)

/* ============================================================================
 * Internal Helper: _glob_read_seg(a0 = pat_ptr, a1 = seg_buf_48)
 *                  -> a0 = next_pat_ptr (0 if last segment), a1 = seg_len
 *   Copies characters up to '/' or NUL into `seg_buf_48` (NUL-terminated).
 *   Pure leaf function.
 * ============================================================================ */
.section .text._glob_read_seg, "ax", @progbits
.type   _glob_read_seg, @function
_glob_read_seg:
    li      t0, 0                       /* len */
    li      t1, PATH_COMPONENT_MAX
    li      t2, PATH_SEP
.Lgrs_loop:
    lbu     t3, 0(a0)
    beqz    t3, .Lgrs_end
    beq     t3, t2, .Lgrs_slash
    bgeu    t0, t1, .Lgrs_skip
    sb      t3, 0(a1)
    addi    a1, a1, 1
    addi    t0, t0, 1
.Lgrs_skip:
    addi    a0, a0, 1
    j       .Lgrs_loop
.Lgrs_slash:
    sb      zero, 0(a1)
    addi    a0, a0, 1                   /* ptr to next segment */
    mv      a1, t0
    ret
.Lgrs_end:
    sb      zero, 0(a1)
    li      a0, 0                       /* last segment */
    mv      a1, t0
    ret
.size _glob_read_seg, . - _glob_read_seg

/* ============================================================================
 * Internal Helper: _glob_append_seg(a0 = mat_buf, a1 = cur_len, a2 = name)
 *                  -> a0 = new_len (>= 0) or PATH_ERR_TOO_LONG (-16)
 *   Appends '/' + `name` + NUL at `mat_buf[cur_len]`, enforcing `PATH_MAX`.
 *   Pure leaf function.
 * ============================================================================ */
.section .text._glob_append_seg, "ax", @progbits
.type   _glob_append_seg, @function
_glob_append_seg:
    /* Measure name length -> t1 */
    mv      t0, a2
    li      t1, 0
1:
    lbu     t2, 0(t0)
    beqz    t2, 2f
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       1b
2:
    addi    t2, a1, 1                   /* cur_len + 1 ('/') */
    add     t2, t2, t1                  /* new_len = cur_len + 1 + name_len */
    li      t3, PATH_MAX
    bgtu    t2, t3, .Lgas_too_long

    add     t0, a0, a1
    li      t3, PATH_SEP
    sb      t3, 0(t0)
    addi    t0, t0, 1
    mv      t4, a2
3:
    lbu     t3, 0(t4)
    sb      t3, 0(t0)
    beqz    t3, 4f
    addi    t4, t4, 1
    addi    t0, t0, 1
    j       3b
4:
    mv      a0, t2
    ret
.Lgas_too_long:
    li      a0, PATH_ERR_TOO_LONG
    ret
.size _glob_append_seg, . - _glob_append_seg

/* ============================================================================
 * Public: glob_open(a0 = ctx, a1 = disk, a2 = cwd, a3 = raw_pattern)
 *         -> a0 = ERR_OK (0) or < 0
 * ============================================================================ */
.section .text.glob_open, "ax", @progbits
.global glob_open
.type   glob_open, @function
glob_open:
    /* Validate pointers */
    beqz    a0, .Lgo_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Lgo_invalid_early
    beqz    a1, .Lgo_invalid_early
    beqz    a2, .Lgo_invalid_early
    beqz    a3, .Lgo_invalid_early

    /* Stack layout (128 B, 16-byte aligned):
     *   [  0.. 15] cur_dir  (16 B)
     *   [ 16.. 31] tmp_file (16 B)
     *   [ 32.. 79] seg_buf  (48 B)
     *   [ 80..127] saved regs (ra, s0..s5)
     */
    addi    sp, sp, -128
    sw      ra, 124(sp)
    sw      s0, 120(sp)                 /* ctx */
    sw      s1, 116(sp)                 /* disk */
    sw      s2, 112(sp)                 /* pat_cur */
    sw      s3, 108(sp)                 /* next_pat */
    sw      s4, 104(sp)                 /* mat_len */
    sw      s5, 100(sp)                 /* pat_buf base */

    mv      s0, a0
    mv      s1, a1

    /* Resolve raw_pattern against cwd into ctx->pat_buf */
    addi    s5, s0, GLOB_CTX_OFF_PAT_BUF
    mv      a0, a2                      /* cwd */
    mv      a1, a3                      /* raw_pattern */
    mv      a2, s5                      /* dst = pat_buf */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lgo_ret

    /* Initialize header fields */
    sw      s1, GLOB_CTX_OFF_DISK(s0)
    sw      zero, GLOB_CTX_OFF_DEPTH(s0)
    sw      zero, GLOB_CTX_OFF_FLAGS(s0)
    sw      zero, GLOB_CTX_OFF_RESERVED(s0)

    /* Count wildcard segments in pat_buf */
    addi    t0, s5, 1                   /* skip leading '/' */
    li      t1, 0                       /* wc_count */
    li      t2, 0                       /* seg_has_wc */
    li      t3, PATH_SEP
    li      t4, GLOB_WILDCARD_CHAR
.Lgo_cnt_loop:
    lbu     t5, 0(t0)
    beqz    t5, .Lgo_cnt_end
    beq     t5, t3, .Lgo_cnt_sep
    bne     t5, t4, 1f
    li      t2, 1
1:
    addi    t0, t0, 1
    j       .Lgo_cnt_loop
.Lgo_cnt_sep:
    add     t1, t1, t2
    li      t2, 0
    addi    t0, t0, 1
    j       .Lgo_cnt_loop
.Lgo_cnt_end:
    add     t1, t1, t2

    li      t0, GLOB_MAX_WILDCARDS
    bgtu    t1, t0, .Lgo_too_many

    /* Literal path (0 wildcards) */
    bnez    t1, .Lgo_has_wc
    li      t0, GLOB_STATE_LITERAL
    sw      t0, GLOB_CTX_OFF_FLAGS(s0)
    li      a0, ERR_OK
    j       .Lgo_ret

.Lgo_has_wc:
    /* Open root directory and walk leading non-wildcard prefix */
    mv      a0, s1
    mv      a1, sp                      /* cur_dir */
    call    oafs_file_open_root
    bltz    a0, .Lgo_ret

    li      s4, 0                       /* mat_len = 0 */
    addi    t0, s0, GLOB_CTX_OFF_MAT_BUF
    sb      zero, 0(t0)
    addi    s2, s5, 1                   /* pat_cur = pat_buf + 1 */

.Lgo_prefix_loop:
    mv      a0, s2
    addi    a1, sp, 32                  /* seg_buf */
    call    _glob_read_seg
    mv      s3, a0                      /* next_pat */

    addi    a0, sp, 32                  /* seg_buf */
    call    glob_has_wildcard
    bnez    a0, .Lgo_push_root_wc       /* reached first wildcard segment */

    /* Descend leading literal directory segment */
    mv      a0, sp                      /* cur_dir */
    addi    a1, sp, 16                  /* tmp_file */
    addi    a2, sp, 32                  /* seg_buf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lgo_empty_ok
    bltz    a0, .Lgo_ret

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lgo_empty_ok           /* intermediate is file -> 0 matches */

    /* Copy tmp_file -> cur_dir (16 B) */
    lw      t0, 16(sp)
    lw      t1, 20(sp)
    lw      t2, 24(sp)
    lw      t3, 28(sp)
    sw      t0, 0(sp)
    sw      t1, 4(sp)
    sw      t2, 8(sp)
    sw      t3, 12(sp)

    addi    a0, s0, GLOB_CTX_OFF_MAT_BUF
    mv      a1, s4
    addi    a2, sp, 32                  /* seg_buf */
    call    _glob_append_seg
    bltz    a0, .Lgo_ret
    mv      s4, a0                      /* updated mat_len */

    mv      s2, s3                      /* advance pat_cur */
    j       .Lgo_prefix_loop

.Lgo_push_root_wc:
    /* Push frame 0 at ctx->frames[0] */
    mv      a0, sp                      /* cur_dir (at cursor 0 -> cur_lba == head_lba) */
    call    oafs_file_tell
    bltz    a0, .Lgo_ret

    addi    t0, s0, GLOB_CTX_OFF_FRAMES
    sw      a2, GLOB_FRAME_OFF_HEAD_LBA(t0)
    sw      zero, GLOB_FRAME_OFF_CURSOR(t0)
    sub     t1, s2, s5                  /* pat_off = pat_cur - pat_buf */
    sw      t1, GLOB_FRAME_OFF_PAT_OFF(t0)
    sw      s4, GLOB_FRAME_OFF_OUT_LEN(t0)

    li      t0, 1
    sw      t0, GLOB_CTX_OFF_DEPTH(s0)
    li      a0, ERR_OK
    j       .Lgo_ret

.Lgo_empty_ok:
    li      t0, GLOB_STATE_DONE
    sw      t0, GLOB_CTX_OFF_FLAGS(s0)
    li      a0, ERR_OK
    j       .Lgo_ret

.Lgo_too_many:
    li      a0, GLOB_ERR_TOO_MANY_WILDCARDS

.Lgo_ret:
    lw      s5, 100(sp)
    lw      s4, 104(sp)
    lw      s3, 108(sp)
    lw      s2, 112(sp)
    lw      s1, 116(sp)
    lw      s0, 120(sp)
    lw      ra, 124(sp)
    addi    sp, sp, 128
    ret

.Lgo_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret
.size glob_open, . - glob_open

/* ============================================================================
 * Public: glob_next(a0 = ctx, a1 = out_path, a2 = out_size)
 *         -> a0 = 1 (match), 0 (done), or < 0 (error)
 *            a1 = flags (OAFS_FLAG_*), a2 = file_type, a3 = head_lba
 * ============================================================================ */
.section .text.glob_next, "ax", @progbits
.global glob_next
.type   glob_next, @function
glob_next:
    beqz    a0, .Lgn_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Lgn_invalid_early
    beqz    a1, .Lgn_invalid_early
    beqz    a2, .Lgn_invalid_early

    /* Stack layout (240 B, 16-byte aligned):
     *   [  0.. 15] cur_dir     (16 B)
     *   [ 16.. 31] child_dir   (16 B)
     *   [ 32.. 47] tmp_file    (16 B)
     *   [ 48.. 95] pat_seg_buf (48 B)
     *   [ 96..143] name_buf    (48 B)
     *   [144..191] lit_seg_buf (48 B)
     *   [192..239] saved regs  (ra, s0..s10 = 12 words = 48 B)
     */
    addi    sp, sp, -240
    sw      ra, 236(sp)
    sw      s0, 232(sp)                 /* ctx */
    sw      s1, 228(sp)                 /* out_path */
    sw      s2, 224(sp)                 /* out_size */
    sw      s3, 220(sp)                 /* disk */
    sw      s4, 216(sp)                 /* frame_ptr */
    sw      s5, 212(sp)                 /* next_pat_ptr (0 if leaf) / lit cur */
    sw      s6, 208(sp)                 /* entry_head_lba */
    sw      s7, 204(sp)                 /* entry_flags */
    sw      s8, 200(sp)                 /* entry_type */
    sw      s9, 196(sp)                 /* cur_mat_len */
    sw      s10, 192(sp)                /* lit_next_pat */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    lw      s3, GLOB_CTX_OFF_DISK(s0)

    lw      t0, GLOB_CTX_OFF_FLAGS(s0)
    andi    t1, t0, GLOB_STATE_DONE
    bnez    t1, .Lgn_done

    andi    t1, t0, GLOB_STATE_LITERAL
    bnez    t1, .Lgn_literal

    /* ------------------------------------------------------------------------
     * Wildcard backtracking loop
     * ------------------------------------------------------------------------ */
.Lgn_top:
    lw      t0, GLOB_CTX_OFF_DEPTH(s0)
    beqz    t0, .Lgn_mark_done

    /* frame_ptr = ctx->frames + (depth - 1) * 16 */
    addi    t0, t0, -1
    slli    t0, t0, 4
    addi    s4, s0, GLOB_CTX_OFF_FRAMES
    add     s4, s4, t0

    /* Re-open frame's directory and seek to saved cursor (mutation-safe!) */
    mv      a0, s3
    mv      a1, sp                      /* cur_dir */
    lw      a2, GLOB_FRAME_OFF_HEAD_LBA(s4)
    call    oafs_file_open_lba
    bltz    a0, .Lgn_err

    mv      a0, sp                      /* cur_dir */
    lw      a1, GLOB_FRAME_OFF_CURSOR(s4)
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    li      t0, OAFS_ERR_CLAMPED
    beq     a0, t0, 1f
    bltz    a0, .Lgn_err
1:
    /* Extract this frame's wildcard segment pattern */
    addi    t0, s0, GLOB_CTX_OFF_PAT_BUF
    lw      t1, GLOB_FRAME_OFF_PAT_OFF(s4)
    add     a0, t0, t1
    addi    a1, sp, 48                  /* pat_seg_buf */
    call    _glob_read_seg
    mv      s5, a0                      /* next_pat_ptr (0 if leaf) */

.Lgn_read:
    mv      a0, sp                      /* cur_dir */
    addi    a1, sp, 96                  /* name_buf */
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lgn_pop
    bltz    a0, .Lgn_err

    mv      s6, a1                      /* entry_head_lba */
    mv      s7, a2                      /* entry_flags */
    mv      s8, a3                      /* entry_type */

    /* Save updated dir cursor immediately */
    mv      a0, sp                      /* cur_dir */
    call    oafs_file_tell
    bltz    a0, .Lgn_err
    sw      a1, GLOB_FRAME_OFF_CURSOR(s4)

    /* Match entry name against frame's wildcard segment */
    addi    a0, sp, 48                  /* pat_seg_buf */
    addi    a1, sp, 96                  /* name_buf */
    call    glob_match
    beqz    a0, .Lgn_read

    /* Append matched name to mat_buf at frame->out_len */
    addi    a0, s0, GLOB_CTX_OFF_MAT_BUF
    lw      a1, GLOB_FRAME_OFF_OUT_LEN(s4)
    addi    a2, sp, 96                  /* name_buf */
    call    _glob_append_seg
    bltz    a0, .Lgn_err
    mv      s9, a0                      /* cur_mat_len */

    /* Leaf wildcard -> yield match! */
    beqz    s5, .Lgn_yield_mat

    /* Intermediate wildcard -> must be a directory */
    andi    t0, s7, OAFS_FLAG_DIR
    beqz    t0, .Lgn_read

    /* Open matched subdirectory into child_dir */
    mv      a0, s3
    addi    a1, sp, 16                  /* child_dir */
    mv      a2, s6                      /* entry_head_lba */
    call    oafs_file_open_lba
    bltz    a0, .Lgn_err

    /* Walk any consecutive literal segments starting at s5 */
    mv      t6, s5                      /* save frame's next_pat_ptr in s5? No: use s5 carefully! */
    /* Note: if branch fails and returns to .Lgn_read, we must preserve frame's
     * next_pat_ptr! Recompute or keep lit_cur in a dedicated register?
     * Even simpler: keep frame's next_pat_ptr in s5 and lit_cur in s6! */
    mv      s6, s5                      /* s6 = lit_pat_cur */

.Lgn_lit_walk:
    mv      a0, s6
    addi    a1, sp, 144                 /* lit_seg_buf */
    call    _glob_read_seg
    mv      s10, a0                     /* s10 = seg_next (0 if final) */

    addi    a0, sp, 144                 /* lit_seg_buf */
    call    glob_has_wildcard
    bnez    a0, .Lgn_push_child         /* hit next wildcard segment */

    /* Open literal segment inside child_dir */
    addi    a0, sp, 16                  /* child_dir */
    addi    a1, sp, 32                  /* tmp_file */
    addi    a2, sp, 144                 /* lit_seg_buf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lgn_read           /* branch dead; resume cur_dir */
    bltz    a0, .Lgn_err

    mv      s7, a1                      /* lit_flags */
    mv      s8, a2                      /* lit_type */

    addi    a0, s0, GLOB_CTX_OFF_MAT_BUF
    mv      a1, s9                      /* cur_mat_len */
    addi    a2, sp, 144                 /* lit_seg_buf */
    call    _glob_append_seg
    bltz    a0, .Lgn_err
    mv      s9, a0

    /* Final literal segment -> yield match! */
    bnez    s10, .Lgn_lit_descend
    addi    a0, sp, 32                  /* tmp_file */
    call    oafs_file_tell
    bltz    a0, .Lgn_err
    mv      s6, a2                      /* lit_head_lba */
    j       .Lgn_yield_mat

.Lgn_lit_descend:
    andi    t0, s7, OAFS_FLAG_DIR
    beqz    t0, .Lgn_read               /* intermediate literal is file -> skip */

    /* Copy tmp_file -> child_dir (16 B) */
    lw      t0, 32(sp)
    lw      t1, 36(sp)
    lw      t2, 40(sp)
    lw      t3, 44(sp)
    sw      t0, 16(sp)
    sw      t1, 20(sp)
    sw      t2, 24(sp)
    sw      t3, 28(sp)

    mv      s6, s10                     /* advance lit_pat_cur */
    j       .Lgn_lit_walk

.Lgn_push_child:
    /* Push new wildcard frame at ctx->depth */
    addi    a0, sp, 16                  /* child_dir (cursor 0 -> cur_lba == head_lba) */
    call    oafs_file_tell
    bltz    a0, .Lgn_err

    lw      t0, GLOB_CTX_OFF_DEPTH(s0)
    slli    t1, t0, 4
    addi    t2, s0, GLOB_CTX_OFF_FRAMES
    add     t2, t2, t1                  /* new_frame ptr */

    sw      a2, GLOB_FRAME_OFF_HEAD_LBA(t2)
    sw      zero, GLOB_FRAME_OFF_CURSOR(t2)
    addi    t3, s0, GLOB_CTX_OFF_PAT_BUF
    sub     t3, s6, t3                  /* pat_off = lit_pat_cur - pat_buf */
    sw      t3, GLOB_FRAME_OFF_PAT_OFF(t2)
    sw      s9, GLOB_FRAME_OFF_OUT_LEN(t2)

    addi    t0, t0, 1
    sw      t0, GLOB_CTX_OFF_DEPTH(s0)
    j       .Lgn_top

.Lgn_pop:
    lw      t0, GLOB_CTX_OFF_DEPTH(s0)
    addi    t0, t0, -1
    sw      t0, GLOB_CTX_OFF_DEPTH(s0)
    j       .Lgn_top

    /* ------------------------------------------------------------------------
     * Literal path fast path (0 wildcards)
     * ------------------------------------------------------------------------ */
.Lgn_literal:
    ori     t0, t0, GLOB_STATE_DONE
    sw      t0, GLOB_CTX_OFF_FLAGS(s0)

    mv      a0, s3
    addi    a1, sp, 16                  /* child_dir */
    call    oafs_file_open_root
    bltz    a0, .Lgn_err

    addi    s6, s0, GLOB_CTX_OFF_PAT_BUF + 1
    lbu     t0, 0(s6)
    bnez    t0, .Lgn_lit_only_loop

    /* Pattern is "/" */
    addi    a0, sp, 16
    call    oafs_file_tell
    bltz    a0, .Lgn_err
    mv      s6, a2                      /* root_head_lba */
    li      s7, OAFS_FLAG_USED | OAFS_FLAG_DIR
    li      s8, OAFS_TYPE_NONE
    j       .Lgn_yield_pat

.Lgn_lit_only_loop:
    mv      a0, s6
    addi    a1, sp, 144                 /* lit_seg_buf */
    call    _glob_read_seg
    mv      s10, a0                     /* seg_next */

    addi    a0, sp, 16                  /* child_dir */
    addi    a1, sp, 32                  /* tmp_file */
    addi    a2, sp, 144                 /* lit_seg_buf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lgn_done
    bltz    a0, .Lgn_err

    mv      s7, a1                      /* flags */
    mv      s8, a2                      /* file_type */

    bnez    s10, .Lgn_lit_only_next
    addi    a0, sp, 32                  /* tmp_file */
    call    oafs_file_tell
    bltz    a0, .Lgn_err
    mv      s6, a2                      /* head_lba */
    j       .Lgn_yield_pat

.Lgn_lit_only_next:
    andi    t0, s7, OAFS_FLAG_DIR
    beqz    t0, .Lgn_done               /* intermediate is file -> not found */

    lw      t0, 32(sp)
    lw      t1, 36(sp)
    lw      t2, 40(sp)
    lw      t3, 44(sp)
    sw      t0, 16(sp)
    sw      t1, 20(sp)
    sw      t2, 24(sp)
    sw      t3, 28(sp)
    mv      s6, s10
    j       .Lgn_lit_only_loop

    /* ------------------------------------------------------------------------
     * Yield helpers & exits
     * ------------------------------------------------------------------------ */
.Lgn_yield_pat:
    mv      a0, s1
    addi    a1, s0, GLOB_CTX_OFF_PAT_BUF
    mv      a2, s2
    call    str_copy
    bltz    a0, .Lgn_too_long
    j       .Lgn_yield_ok

.Lgn_yield_mat:
    mv      a0, s1
    addi    a1, s0, GLOB_CTX_OFF_MAT_BUF
    mv      a2, s2
    call    str_copy
    bltz    a0, .Lgn_too_long

.Lgn_yield_ok:
    li      a0, 1
    mv      a1, s7                      /* flags */
    mv      a2, s8                      /* file_type */
    mv      a3, s6                      /* head_lba */
    j       .Lgn_ret

.Lgn_too_long:
    li      a0, PATH_ERR_TOO_LONG
    j       .Lgn_err

.Lgn_mark_done:
    lw      t0, GLOB_CTX_OFF_FLAGS(s0)
    ori     t0, t0, GLOB_STATE_DONE
    sw      t0, GLOB_CTX_OFF_FLAGS(s0)
.Lgn_done:
    li      a0, 0
    li      a1, 0
    li      a2, 0
    li      a3, 0
    j       .Lgn_ret

.Lgn_err:
    li      a1, 0
    li      a2, 0
    li      a3, 0

.Lgn_ret:
    lw      s10, 192(sp)
    lw      s9, 196(sp)
    lw      s8, 200(sp)
    lw      s7, 204(sp)
    lw      s6, 208(sp)
    lw      s5, 212(sp)
    lw      s4, 216(sp)
    lw      s3, 220(sp)
    lw      s2, 224(sp)
    lw      s1, 228(sp)
    lw      s0, 232(sp)
    lw      ra, 236(sp)
    addi    sp, sp, 240
    ret

.Lgn_invalid_early:
    li      a0, ERR_INVALID_ARG
    li      a1, 0
    li      a2, 0
    li      a3, 0
    ret
.size glob_next, . - glob_next
