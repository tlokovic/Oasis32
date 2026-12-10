/*
 * ============================================================================
 * Oasis32 Path Library (`oasis32_path`) — Implementation
 * ============================================================================
 * Pure bare-metal RV32IMAC_Zifencei (ILP32) string library implementing:
 *   - path_is_absolute
 *   - path_validate
 *   - path_normalize
 *   - path_resolve
 *   - path_next_component
 *
 * Zero global state (.data / .bss) and zero SD / OAFS dependencies.
 *
 * Reference: docs/helpfiles/paths.txt, docs/helpfiles/paths-api.txt
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "path.h"

.section .text

/* ============================================================================
 * Public: path_is_absolute(a0 = path_cstr) -> a0 = 1 or 0
 *   Leaf function.
 * ============================================================================ */
.section .text.path_is_absolute, "ax", @progbits
.global path_is_absolute
.type   path_is_absolute, @function
path_is_absolute:
    beqz    a0, .Lnot_abs
    lbu     t0, 0(a0)
    li      t1, PATH_SEP
    bne     t0, t1, .Lnot_abs
    li      a0, 1
    ret
.Lnot_abs:
    li      a0, 0
    ret

/* ============================================================================
 * Public: path_validate(a0 = path_cstr) -> a0 = ERR_OK / < 0, a1 = is_abs
 *   Validates non-null, non-empty, printable ASCII (0x20..0x7E), and each
 *   '/'-delimited component <= PATH_COMPONENT_MAX (47) bytes. Leaf function.
 * ============================================================================ */
.section .text.path_validate, "ax", @progbits
.global path_validate
.type   path_validate, @function
path_validate:
    beqz    a0, .Lval_invalid
    lbu     t0, 0(a0)
    beqz    t0, .Lval_invalid           /* empty string */

    li      t1, PATH_SEP
    li      a1, 0
    bne     t0, t1, 1f
    li      a1, 1                       /* is_abs = 1 */
1:
    li      t2, 0                       /* comp_len = 0 */
    li      t3, 0x20                    /* min printable ASCII */
    li      t4, 0x7E                    /* max printable ASCII */
    li      t5, PATH_COMPONENT_MAX

.Lval_loop:
    lbu     t0, 0(a0)
    beqz    t0, .Lval_ok
    bltu    t0, t3, .Lval_invalid
    bgtu    t0, t4, .Lval_invalid
    beq     t0, t1, .Lval_sep

    addi    t2, t2, 1
    bgtu    t2, t5, .Lval_too_long
    addi    a0, a0, 1
    j       .Lval_loop

.Lval_sep:
    li      t2, 0
    addi    a0, a0, 1
    j       .Lval_loop

.Lval_ok:
    li      a0, ERR_OK
    ret

.Lval_invalid:
    li      a0, ERR_INVALID_ARG
    li      a1, 0
    ret

.Lval_too_long:
    li      a0, PATH_ERR_TOO_LONG
    li      a1, 0
    ret

/* ============================================================================
 * Internal: path_norm_feed(a0 = src, a1 = dst, a2 = max_len, a3 = is_abs,
 *                          a4 = cur_len, a5 = poppable_depth)
 *           -> a0 = new_cur_len (>= 0) or PATH_ERR_TOO_LONG,
 *              a1 = new_poppable_depth
 *   Streams components from validated `src` onto normalized output buffer
 *   `dst` (without writing trailing NUL). Safe when `src == dst`.
 *   Leaf function.
 * ============================================================================ */
path_norm_feed:
.Lnf_skip_sep:
    lbu     t2, 0(a0)
    beqz    t2, .Lnf_done
    li      t3, PATH_SEP
    bne     t2, t3, .Lnf_comp
    addi    a0, a0, 1
    j       .Lnf_skip_sep

.Lnf_comp:
    mv      t0, a0                      /* t0 = comp_start */
.Lnf_scan:
    lbu     t2, 0(a0)
    beqz    t2, .Lnf_comp_end
    beq     t2, t3, .Lnf_comp_end
    addi    a0, a0, 1
    j       .Lnf_scan

.Lnf_comp_end:
    sub     t1, a0, t0                  /* t1 = comp_len (1..47) */

    /* Check for "." (len == 1 && comp[0] == '.') */
    li      t4, 1
    bne     t1, t4, .Lnf_check_dotdot
    lbu     t4, 0(t0)
    li      t5, 0x2E                    /* '.' */
    beq     t4, t5, .Lnf_skip_sep       /* ignore "." */
    j       .Lnf_emit_regular

.Lnf_check_dotdot:
    /* Check for ".." (len == 2 && comp[0] == '.' && comp[1] == '.') */
    li      t4, 2
    bne     t1, t4, .Lnf_emit_regular
    lbu     t4, 0(t0)
    li      t5, 0x2E                    /* '.' */
    bne     t4, t5, .Lnf_emit_regular
    lbu     t4, 1(t0)
    bne     t4, t5, .Lnf_emit_regular

    /* Component is ".." */
    bnez    a5, .Lnf_pop                /* poppable_depth > 0 -> pop */
    bnez    a3, .Lnf_skip_sep           /* absolute at root -> clamp at '/' */

    /* Relative with poppable_depth == 0 -> emit literal ".." (depth stays 0) */
    li      t4, 0                       /* need_sep = (cur_len > 0) */
    beqz    a4, 1f
    li      t4, 1
1:
    add     t5, a4, t4
    addi    t5, t5, 2                   /* needed = cur_len + need_sep + 2 */
    bgtu    t5, a2, .Lnf_too_long
    beqz    t4, 2f
    add     t6, a1, a4
    sb      t3, 0(t6)                   /* '/' */
    addi    a4, a4, 1
2:
    add     t6, a1, a4
    li      t5, 0x2E                    /* '.' */
    sb      t5, 0(t6)
    sb      t5, 1(t6)
    addi    a4, a4, 2
    j       .Lnf_skip_sep

.Lnf_pop:
    /* Pop last component from dst: scan back until '/' or cur_len == 0 */
    addi    a5, a5, -1                  /* poppable_depth-- */
.Lnf_pop_loop:
    beqz    a4, .Lnf_skip_sep
    addi    t4, a4, -1
    add     t5, a1, t4
    lbu     t6, 0(t5)
    beq     t6, t3, .Lnf_pop_slash
    mv      a4, t4
    j       .Lnf_pop_loop

.Lnf_pop_slash:
    /* Found '/' at index t4 (= a4 - 1). Keep dst[0]='/' if absolute & t4==0 */
    beqz    a3, .Lnf_pop_drop_slash
    beqz    t4, .Lnf_skip_sep           /* absolute root '/': keep cur_len = 1 */
.Lnf_pop_drop_slash:
    mv      a4, t4                      /* drop '/' before popped component */
    j       .Lnf_skip_sep

.Lnf_emit_regular:
    /* need_sep = (is_abs ? (cur_len > 1) : (cur_len > 0)) */
    li      t4, 0
    beqz    a3, .Lnf_rel_sep
    li      t5, 1
    bleu    a4, t5, .Lnf_check_cap
    li      t4, 1
    j       .Lnf_check_cap
.Lnf_rel_sep:
    beqz    a4, .Lnf_check_cap
    li      t4, 1

.Lnf_check_cap:
    add     t5, a4, t4
    add     t5, t5, t1                  /* needed = cur_len + need_sep + comp_len */
    bgtu    t5, a2, .Lnf_too_long

    beqz    t4, .Lnf_copy_start
    add     t6, a1, a4
    sb      t3, 0(t6)                   /* emit '/' */
    addi    a4, a4, 1

.Lnf_copy_start:
    add     t6, a1, a4                  /* write ptr */
    mv      t5, t1                      /* remaining bytes */
.Lnf_copy_loop:
    lbu     t2, 0(t0)
    sb      t2, 0(t6)
    addi    t0, t0, 1
    addi    t6, t6, 1
    addi    t5, t5, -1
    bnez    t5, .Lnf_copy_loop

    add     a4, a4, t1                  /* cur_len += comp_len */
    addi    a5, a5, 1                   /* poppable_depth++ */
    j       .Lnf_skip_sep

.Lnf_done:
    mv      a0, a4
    mv      a1, a5
    ret

.Lnf_too_long:
    li      a0, PATH_ERR_TOO_LONG
    li      a1, 0
    ret

/* ============================================================================
 * Public: path_normalize(a0 = src_cstr, a1 = dst_buf, a2 = dst_size)
 *         -> a0 = out_len (>= 0) or < 0
 *   Safe for in-place use (`src_cstr == dst_buf`).
 * ============================================================================ */
.section .text.path_normalize, "ax", @progbits
.global path_normalize
.type   path_normalize, @function
path_normalize:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* src_cstr */
    sw      s1, 20(sp)                  /* dst_buf */
    sw      s2, 16(sp)                  /* max_len */
    sw      s3, 12(sp)                  /* is_abs */

    beqz    a1, .Lnorm_invalid
    beqz    a2, .Lnorm_invalid

    mv      s0, a0
    mv      s1, a1
    addi    s2, a2, -1                  /* dst_size - 1 */
    li      t0, PATH_MAX
    bleu    s2, t0, 1f
    mv      s2, t0                      /* max_len = min(dst_size - 1, PATH_MAX) */
1:
    mv      a0, s0
    call    path_validate
    bltz    a0, .Lnorm_ret
    mv      s3, a1                      /* s3 = is_abs */

    beqz    s3, .Lnorm_rel_init
    /* Absolute: seed dst[0] = '/' (requires max_len >= 1) */
    beqz    s2, .Lnorm_too_long
    li      t0, PATH_SEP
    sb      t0, 0(s1)
    li      a4, 1                       /* cur_len = 1 */
    j       .Lnorm_feed

.Lnorm_rel_init:
    li      a4, 0                       /* cur_len = 0 */

.Lnorm_feed:
    mv      a0, s0                      /* src */
    mv      a1, s1                      /* dst */
    mv      a2, s2                      /* max_len */
    mv      a3, s3                      /* is_abs */
    li      a5, 0                       /* poppable_depth = 0 */
    call    path_norm_feed
    bltz    a0, .Lnorm_ret

    /* Relative empty collapse -> "." */
    bnez    s3, .Lnorm_nul
    bnez    a0, .Lnorm_nul
    beqz    s2, .Lnorm_too_long
    li      t0, 0x2E                    /* '.' */
    sb      t0, 0(s1)
    li      a0, 1

.Lnorm_nul:
    add     t0, s1, a0
    sb      zero, 0(t0)
    j       .Lnorm_ret

.Lnorm_invalid:
    li      a0, ERR_INVALID_ARG
    j       .Lnorm_ret

.Lnorm_too_long:
    li      a0, PATH_ERR_TOO_LONG

.Lnorm_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Public: path_resolve(a0 = base_abs, a1 = path, a2 = dst_buf, a3 = dst_size)
 *         -> a0 = out_len (>= 0) or < 0
 *   Resolves `path` (relative or absolute) against absolute `base_abs` and
 *   writes the normalized absolute path into `dst_buf`. Supports exact
 *   in-place aliasing (`dst_buf == base_abs` and/or `dst_buf == path`);
 *   partial overlap is unsupported. For relative `path`, uses a 256-byte
 *   stack workspace so `dst_buf` is untouched on error and exact-fit
 *   `dst_size` succeeds even when `base_abs` is longer than the result.
 * ============================================================================ */
.section .text.path_resolve, "ax", @progbits
.global path_resolve
.type   path_resolve, @function
path_resolve:
    addi    sp, sp, -304                /* 256 B scratch at 0(sp) + 48 B frame */
    sw      ra, 300(sp)
    sw      s0, 296(sp)                 /* base_abs */
    sw      s1, 292(sp)                 /* path */
    sw      s2, 288(sp)                 /* dst_buf */
    sw      s3, 284(sp)                 /* dst_size */

    beqz    a2, .Lres_invalid
    beqz    a3, .Lres_invalid

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3

    /* 1. Validate base_abs (must be valid AND absolute) */
    mv      a0, s0
    call    path_validate
    bltz    a0, .Lres_ret
    beqz    a1, .Lres_invalid           /* base_abs must be absolute */

    /* 2. Validate path (relative or absolute) */
    mv      a0, s1
    call    path_validate
    bltz    a0, .Lres_ret

    /* 3. If path is absolute, ignore base_abs and normalize path directly */
    beqz    a1, .Lres_relative
    mv      a0, s1
    mv      a1, s2
    mv      a2, s3
    call    path_normalize
    j       .Lres_ret

    /* 4. Relative path: normalize base_abs then path into 256-byte scratch */
.Lres_relative:
    li      t0, PATH_SEP
    sb      t0, 0(sp)

    mv      a0, s0                      /* src = base_abs */
    mv      a1, sp                      /* dst = scratch */
    li      a2, PATH_MAX                /* max_len = 255 */
    li      a3, 1                       /* is_abs = 1 */
    li      a4, 1                       /* cur_len = 1 */
    li      a5, 0                       /* depth = 0 */
    call    path_norm_feed
    bltz    a0, .Lres_ret

    mv      a4, a0                      /* cur_len from base_abs */
    mv      a5, a1                      /* depth from base_abs */
    mv      a0, s1                      /* src = path */
    mv      a1, sp                      /* dst = scratch */
    li      a2, PATH_MAX                /* max_len = 255 */
    li      a3, 1                       /* is_abs = 1 */
    call    path_norm_feed
    bltz    a0, .Lres_ret

    /* 5. Verify final_len fits in dst_size (final_len + 1 <= dst_size) */
    bgeu    a0, s3, .Lres_too_long

    /* 6. Copy scratch[0..final_len-1] -> dst_buf and write trailing NUL */
    mv      t0, sp
    mv      t1, s2
    mv      t2, a0
.Lres_copy:
    beqz    t2, .Lres_nul
    lbu     t3, 0(t0)
    sb      t3, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t2, t2, -1
    j       .Lres_copy

.Lres_nul:
    sb      zero, 0(t1)
    j       .Lres_ret

.Lres_invalid:
    li      a0, ERR_INVALID_ARG
    j       .Lres_ret

.Lres_too_long:
    li      a0, PATH_ERR_TOO_LONG

.Lres_ret:
    lw      s3, 284(sp)
    lw      s2, 288(sp)
    lw      s1, 292(sp)
    lw      s0, 296(sp)
    lw      ra, 300(sp)
    addi    sp, sp, 304
    ret

/* ============================================================================
 * Public: path_next_component(a0 = cursor, a1 = name_dst, a2 = name_dst_size)
 *         -> a0 = next_cursor (> 0, 0, or < 0), a1 = comp_len (>= 0)
 *   Skips leading '/', copies the next component into `name_dst` (NUL-
 *   terminated), skips trailing '/', and returns the pointer to the remaining
 *   path (or 0 if no more components follow). Leaf function.
 * ============================================================================ */
.section .text.path_next_component, "ax", @progbits
.global path_next_component
.type   path_next_component, @function
path_next_component:
    beqz    a0, .Lnc_invalid
    beqz    a1, .Lnc_invalid
    beqz    a2, .Lnc_invalid

    li      t0, PATH_SEP
.Lnc_skip_lead:
    lbu     t1, 0(a0)
    beqz    t1, .Lnc_empty
    bne     t1, t0, .Lnc_start
    addi    a0, a0, 1
    j       .Lnc_skip_lead

.Lnc_empty:
    sb      zero, 0(a1)
    li      a0, 0
    li      a1, 0
    ret

.Lnc_start:
    mv      t2, a0                      /* t2 = comp_start */
.Lnc_scan:
    lbu     t1, 0(a0)
    beqz    t1, .Lnc_measured
    beq     t1, t0, .Lnc_measured
    addi    a0, a0, 1
    j       .Lnc_scan

.Lnc_measured:
    sub     t3, a0, t2                  /* t3 = comp_len */
    li      t4, PATH_COMPONENT_MAX
    bgtu    t3, t4, .Lnc_too_long
    bgeu    t3, a2, .Lnc_too_long       /* need comp_len + 1 <= name_dst_size */

    /* Copy comp_len bytes to name_dst and NUL-terminate */
    mv      t4, a1
    mv      t5, t3
.Lnc_copy:
    lbu     t6, 0(t2)
    sb      t6, 0(t4)
    addi    t2, t2, 1
    addi    t4, t4, 1
    addi    t5, t5, -1
    bnez    t5, .Lnc_copy
    sb      zero, 0(t4)

    /* Skip any trailing '/' after this component to detect end-of-path */
.Lnc_skip_trail:
    lbu     t1, 0(a0)
    beqz    t1, .Lnc_last
    bne     t1, t0, .Lnc_more
    addi    a0, a0, 1
    j       .Lnc_skip_trail

.Lnc_last:
    li      a0, 0
    mv      a1, t3
    ret

.Lnc_more:
    mv      a1, t3
    ret

.Lnc_invalid:
    li      a0, ERR_INVALID_ARG
    li      a1, 0
    ret

.Lnc_too_long:
    li      a0, PATH_ERR_TOO_LONG
    li      a1, 0
    ret
