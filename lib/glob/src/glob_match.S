/*
 * ============================================================================
 * Oasis32 Glob Library — Pure `*` Wildcard Matcher (`glob_match.S`)
 * ============================================================================
 * Zero `.data`/`.bss`, zero stack frames (pure leaf functions), per-function
 * `.text.<fn>` sections for `--gc-sections`.
 * ============================================================================
 */

#include "glob.h"

/* ============================================================================
 * Public: glob_has_wildcard(a0 = str) -> a0 = 1 if '*' present, else 0
 *   Pure leaf function. Returns 0 if `str == NULL`.
 * ============================================================================ */
.section .text.glob_has_wildcard, "ax", @progbits
.global glob_has_wildcard
.type   glob_has_wildcard, @function
glob_has_wildcard:
    beqz    a0, .Lghw_no
    li      t1, GLOB_WILDCARD_CHAR
.Lghw_loop:
    lbu     t0, 0(a0)
    beqz    t0, .Lghw_no
    beq     t0, t1, .Lghw_yes
    addi    a0, a0, 1
    j       .Lghw_loop
.Lghw_yes:
    li      a0, 1
    ret
.Lghw_no:
    li      a0, 0
    ret
.size glob_has_wildcard, . - glob_has_wildcard

/* ============================================================================
 * Public: glob_match(a0 = pat, a1 = str) -> a0 = 1 if match, else 0
 *   Iterative two-pointer `*` wildcard matcher (matches zero or more of any
 *   character). Pure leaf function, zero recursion. Returns 0 if either
 *   pointer is NULL.
 * ============================================================================ */
.section .text.glob_match, "ax", @progbits
.global glob_match
.type   glob_match, @function
glob_match:
    beqz    a0, .Lgm_no
    beqz    a1, .Lgm_no

    mv      t0, a0                      /* pat cursor */
    mv      t1, a1                      /* str cursor */
    li      t2, 0                       /* star_pat (0 = no '*' seen yet) */
    li      t3, 0                       /* star_str */
    li      t6, GLOB_WILDCARD_CHAR

.Lgm_loop:
    lbu     t4, 0(t0)                   /* pc */
    lbu     t5, 0(t1)                   /* sc */

    beq     t4, t6, .Lgm_star           /* pc == '*' */
    beqz    t5, .Lgm_str_end            /* sc == '\0' */
    beq     t4, t5, .Lgm_advance        /* pc == sc (both non-NUL) */

    /* Mismatch: backtrack to last '*' if any */
    beqz    t2, .Lgm_no
    addi    t3, t3, 1
    mv      t1, t3
    mv      t0, t2
    j       .Lgm_loop

.Lgm_star:
    addi    t0, t0, 1
    mv      t2, t0                      /* remember pat pos after '*' */
    mv      t3, t1                      /* remember str pos */
    j       .Lgm_loop

.Lgm_advance:
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       .Lgm_loop

.Lgm_str_end:
    /* Consume any trailing '*' in pattern */
    lbu     t4, 0(t0)
    bne     t4, t6, .Lgm_check_end
    addi    t0, t0, 1
    j       .Lgm_str_end

.Lgm_check_end:
    bnez    t4, .Lgm_no
    li      a0, 1
    ret

.Lgm_no:
    li      a0, 0
    ret
.size glob_match, . - glob_match
