/*
 * ============================================================================
 * Oasis32 String & Command-Line Tokenization Library (`oasis32_strings`)
 * ============================================================================
 * Pure bare-metal RV32IMAC_Zifencei (ILP32) string library implementing:
 *   - str_len
 *   - str_eq
 *   - str_copy
 *   - str_toupper
 *   - str_tolower
 *   - str_u32_to_dec
 *   - str_tokenize_next (double quotes + backslash escaping)
 *
 * Zero global state (.data / .bss) and zero heap allocation.
 *
 * Reference: lib/strings/include/strings.h
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "strings.h"

.section .text

/* ============================================================================
 * Public: str_len(a0 = s) -> a0 = len (0 if s == NULL)
 *   Leaf function.
 * ============================================================================ */
.section .text.str_len, "ax", @progbits
.global str_len
.type   str_len, @function
str_len:
    beqz    a0, .Llen_zero
    mv      t0, a0
.Llen_loop:
    lbu     t1, 0(t0)
    beqz    t1, .Llen_done
    addi    t0, t0, 1
    j       .Llen_loop
.Llen_done:
    sub     a0, t0, a0
    ret
.Llen_zero:
    li      a0, 0
    ret

/* ============================================================================
 * Public: str_eq(a0 = s1, a1 = s2) -> a0 = 1 if equal, 0 otherwise
 *   Leaf function. If either pointer is NULL, returns 1 iff both are NULL.
 * ============================================================================ */
.section .text.str_eq, "ax", @progbits
.global str_eq
.type   str_eq, @function
str_eq:
    beq     a0, a1, .Leq_true
    beqz    a0, .Leq_false
    beqz    a1, .Leq_false
.Leq_loop:
    lbu     t0, 0(a0)
    lbu     t1, 0(a1)
    bne     t0, t1, .Leq_false
    beqz    t0, .Leq_true
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       .Leq_loop
.Leq_true:
    li      a0, 1
    ret
.Leq_false:
    li      a0, 0
    ret

/* ============================================================================
 * Public: str_copy(a0 = dst, a1 = src, a2 = dst_size) -> a0 = len or < 0
 *   Copies NUL-terminated `src` into `dst` (up to `dst_size - 1` bytes, always
 *   NUL-terminating when `dst != NULL && dst_size > 0`). Returns copied length
 *   on success, `ERR_INVALID_ARG` on bad pointers/zero size, or
 *   `STR_ERR_TOO_LONG` if `src` did not fit. Leaf function.
 * ============================================================================ */
.section .text.str_copy, "ax", @progbits
.global str_copy
.type   str_copy, @function
str_copy:
    beqz    a0, .Lcp_invalid
    beqz    a1, .Lcp_invalid
    beqz    a2, .Lcp_invalid

    addi    t0, a2, -1                  /* max_len = dst_size - 1 */
    li      t1, 0                       /* copied = 0 */
.Lcp_loop:
    lbu     t2, 0(a1)
    beqz    t2, .Lcp_done
    bgeu    t1, t0, .Lcp_too_long
    sb      t2, 0(a0)
    addi    a0, a0, 1
    addi    a1, a1, 1
    addi    t1, t1, 1
    j       .Lcp_loop

.Lcp_done:
    sb      zero, 0(a0)
    mv      a0, t1
    ret

.Lcp_too_long:
    sb      zero, 0(a0)
    li      a0, STR_ERR_TOO_LONG
    ret

.Lcp_invalid:
    li      a0, ERR_INVALID_ARG
    ret

/* ============================================================================
 * Public: str_toupper(a0 = s) -> a0 = ERR_OK or ERR_INVALID_ARG
 *   Converts ASCII 'a'..'z' to 'A'..'Z' in place. Leaf function.
 * ============================================================================ */
.section .text.str_toupper, "ax", @progbits
.global str_toupper
.type   str_toupper, @function
str_toupper:
    beqz    a0, .Lcase_invalid
    li      t1, 0x61                    /* 'a' */
    li      t2, 0x7A                    /* 'z' */
.Lup_loop:
    lbu     t0, 0(a0)
    beqz    t0, .Lcase_ok
    bltu    t0, t1, .Lup_next
    bgtu    t0, t2, .Lup_next
    addi    t0, t0, -0x20
    sb      t0, 0(a0)
.Lup_next:
    addi    a0, a0, 1
    j       .Lup_loop

/* ============================================================================
 * Public: str_tolower(a0 = s) -> a0 = ERR_OK or ERR_INVALID_ARG
 *   Converts ASCII 'A'..'Z' to 'a'..'z' in place. Leaf function.
 * ============================================================================ */
.section .text.str_tolower, "ax", @progbits
.global str_tolower
.type   str_tolower, @function
str_tolower:
    beqz    a0, .Lcase_invalid
    li      t1, 0x41                    /* 'A' */
    li      t2, 0x5A                    /* 'Z' */
.Llo_loop:
    lbu     t0, 0(a0)
    beqz    t0, .Lcase_ok
    bltu    t0, t1, .Llo_next
    bgtu    t0, t2, .Llo_next
    addi    t0, t0, 0x20
    sb      t0, 0(a0)
.Llo_next:
    addi    a0, a0, 1
    j       .Llo_loop

.Lcase_ok:
    li      a0, ERR_OK
    ret
.Lcase_invalid:
    li      a0, ERR_INVALID_ARG
    ret

/* ============================================================================
 * Public: str_u32_to_dec(a0 = value, a1 = dst, a2 = dst_size) -> a0 = len / <0
 *   Formats unsigned 32-bit `value` in base 10 ("0".."4294967295") into `dst`.
 *   Uses a 16-byte stack scratch buffer for digit reversal.
 * ============================================================================ */
.section .text.str_u32_to_dec, "ax", @progbits
.global str_u32_to_dec
.type   str_u32_to_dec, @function
str_u32_to_dec:
    beqz    a1, .Ldec_invalid
    beqz    a2, .Ldec_invalid

    addi    sp, sp, -16                 /* 16-byte scratch (max 10 digits) */
    li      t0, 0                       /* digit count */
    li      t1, 10

    bnez    a0, .Ldec_extract
    li      t2, 0x30                    /* '0' */
    sb      t2, 0(sp)
    li      t0, 1
    j       .Ldec_check_fit

.Ldec_extract:
    remu    t2, a0, t1
    divu    a0, a0, t1
    addi    t2, t2, 0x30                /* '0' + rem */
    add     t3, sp, t0
    sb      t2, 0(t3)
    addi    t0, t0, 1
    bnez    a0, .Ldec_extract

.Ldec_check_fit:
    bgeu    t0, a2, .Ldec_too_long      /* need count + 1 <= dst_size */

    /* Copy reversed digits from scratch[count-1 .. 0] into dst */
    mv      t4, t0                      /* remaining = count */
    mv      t5, a1                      /* dst write ptr */
.Ldec_rev:
    addi    t4, t4, -1
    add     t3, sp, t4
    lbu     t2, 0(t3)
    sb      t2, 0(t5)
    addi    t5, t5, 1
    bnez    t4, .Ldec_rev

    sb      zero, 0(t5)
    mv      a0, t0
    addi    sp, sp, 16
    ret

.Ldec_too_long:
    addi    sp, sp, 16
    li      a0, STR_ERR_TOO_LONG
    ret

.Ldec_invalid:
    li      a0, ERR_INVALID_ARG
    ret

/* ============================================================================
 * Public: str_tokenize_next(a0 = cursor, a1 = out_buf, a2 = out_size)
 *         -> a0 = next_cursor (>0 more, 0 last, <0 error/empty),
 *            a1 = token_len (>=0 on success)
 *   Parses the next shell-style token with double-quote ("...") grouping and
 *   backslash (\X) escaping. Leaf function.
 * ============================================================================ */
.section .text.str_tokenize_next, "ax", @progbits
.global str_tokenize_next
.type   str_tokenize_next, @function
str_tokenize_next:
    beqz    a0, .Ltok_invalid
    beqz    a1, .Ltok_invalid
    beqz    a2, .Ltok_invalid

    li      t3, 0x20                    /* ' ' */
    li      t4, 0x09                    /* '\t' */

    /* 1. Skip leading whitespace */
.Ltok_skip_lead:
    lbu     t0, 0(a0)
    beqz    t0, .Ltok_empty
    beq     t0, t3, 1f
    beq     t0, t4, 1f
    j       .Ltok_start
1:
    addi    a0, a0, 1
    j       .Ltok_skip_lead

.Ltok_empty:
    sb      zero, 0(a1)
    li      a0, ERR_EMPTY
    li      a1, 0
    ret

    /* 2. Scan token */
.Ltok_start:
    addi    t1, a2, -1                  /* t1 = max_len (out_size - 1) */
    li      t2, 0                       /* t2 = out_len */
    li      t5, 0                       /* t5 = in_quote (0 or 1) */

.Ltok_loop:
    lbu     t0, 0(a0)
    beqz    t0, .Ltok_end_scan

    bnez    t5, .Ltok_in_quote

    /* Outside quotes (no backslash escaping; use "..." for spaces/escapes) */
    beq     t0, t3, .Ltok_end_scan      /* ' ' ends token */
    beq     t0, t4, .Ltok_end_scan      /* '\t' ends token */
    li      t6, 0x22                    /* '"' */
    beq     t0, t6, .Ltok_open_quote
    j       .Ltok_emit

.Ltok_open_quote:
    li      t5, 1
    addi    a0, a0, 1
    j       .Ltok_loop

.Ltok_in_quote:
    li      t6, 0x22                    /* '"' */
    beq     t0, t6, .Ltok_close_quote
    li      t6, 0x5C                    /* '\' */
    beq     t0, t6, .Ltok_escape
    j       .Ltok_emit

.Ltok_close_quote:
    li      t5, 0
    addi    a0, a0, 1
    j       .Ltok_loop

.Ltok_escape:
    /* Strict C-style & \xHH escapes inside quotes only */
    addi    a0, a0, 1
    lbu     t0, 0(a0)
    beqz    t0, .Ltok_trailing_esc
    li      t6, 0x5C                    /* '\\' -> '\' */
    beq     t0, t6, .Ltok_emit
    li      t6, 0x22                    /* '\"' -> '"' */
    beq     t0, t6, .Ltok_emit
    li      t6, 'n'
    beq     t0, t6, .Ltok_esc_n
    li      t6, 'r'
    beq     t0, t6, .Ltok_esc_r
    li      t6, 't'
    beq     t0, t6, .Ltok_esc_t
    li      t6, 'x'
    beq     t0, t6, .Ltok_esc_hex
    j       .Ltok_bad_escape

.Ltok_esc_n:
    li      t0, 0x0A
    j       .Ltok_emit
.Ltok_esc_r:
    li      t0, 0x0D
    j       .Ltok_emit
.Ltok_esc_t:
    li      t0, 0x09
    j       .Ltok_emit

.Ltok_esc_hex:
    li      a3, 0                       /* accumulated byte */
    li      a5, 2                       /* strictly 2 hex digits */
.Ltok_hex_loop:
    addi    a0, a0, 1
    lbu     t0, 0(a0)
    beqz    t0, .Ltok_bad_escape
    addi    t6, t0, -'0'
    li      a4, 10
    bltu    t6, a4, .Ltok_hex_got
    addi    t6, t0, -'A'
    li      a4, 6
    bltu    t6, a4, .Ltok_hex_af
    addi    t6, t0, -'a'
    bltu    t6, a4, .Ltok_hex_af
    j       .Ltok_bad_escape
.Ltok_hex_af:
    addi    t6, t6, 10
.Ltok_hex_got:
    slli    a3, a3, 4
    or      a3, a3, t6
    addi    a5, a5, -1
    bnez    a5, .Ltok_hex_loop
    beqz    a3, .Ltok_bad_escape        /* reject \x00 (NUL) */
    mv      t0, a3

.Ltok_emit:
    bgeu    t2, t1, .Ltok_too_long
    add     t6, a1, t2
    sb      t0, 0(t6)
    addi    t2, t2, 1
    addi    a0, a0, 1
    j       .Ltok_loop

    /* 3. Finalize token */
.Ltok_end_scan:
    bnez    t5, .Ltok_unclosed_quote
    add     t6, a1, t2
    sb      zero, 0(t6)

    /* Skip trailing whitespace so we know whether another token follows */
.Ltok_skip_trail:
    lbu     t0, 0(a0)
    beqz    t0, .Ltok_last
    beq     t0, t3, 2f
    beq     t0, t4, 2f
    mv      a1, t2                      /* more tokens follow: a0 = next_cursor */
    ret
2:
    addi    a0, a0, 1
    j       .Ltok_skip_trail

.Ltok_last:
    li      a0, 0                       /* no more tokens */
    mv      a1, t2
    ret

.Ltok_invalid:
    li      a0, ERR_INVALID_ARG
    li      a1, 0
    ret

.Ltok_too_long:
    li      a0, STR_ERR_TOO_LONG
    li      a1, 0
    ret

.Ltok_unclosed_quote:
    li      a0, STR_ERR_UNCLOSED_QUOTE
    li      a1, 0
    ret

.Ltok_trailing_esc:
    li      a0, STR_ERR_TRAILING_ESC
    li      a1, 0
    ret

.Ltok_bad_escape:
    li      a0, STR_ERR_BAD_ESCAPE
    li      a1, 0
    ret
