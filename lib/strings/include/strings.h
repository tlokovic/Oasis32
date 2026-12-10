/*
 * ============================================================================
 * Oasis32 String & Command-Line Tokenization Library (`oasis32_strings`)
 * ============================================================================
 * Pure #define header usable from both RISC-V .S assembly and .ld.S scripts.
 *
 * Calling Convention (RISC-V ILP32, RV32IMAC_Zifencei):
 *   - Inputs : a0-a2
 *   - Return : a0 (>= 0 on success, < 0 on error), secondary output in a1
 *   - Zero global state (.data / .bss) and zero heap allocation.
 *   - Errors : Reuses ERR_OK (0), ERR_INVALID_ARG (-2), ERR_EMPTY (-3) from
 *              abi/bios_abi.h, plus STR_ERR_* below.
 *
 * Functions:
 *   str_len(a0=s) -> a0=len (0 if s==NULL)
 *   str_eq(a0=s1, a1=s2) -> a0=1 if equal, 0 otherwise
 *       NULL-safe: returns 1 iff both are NULL or both point to identical
 *       NUL-terminated byte sequences; returns 0 if only one is NULL.
 *   str_copy(a0=dst, a1=src, a2=dst_size) -> a0=len (>=0) or <0
 *       Returns ERR_INVALID_ARG if dst==NULL, src==NULL, or dst_size==0
 *       (leaving dst untouched). Returns STR_ERR_TOO_LONG if src length >=
 *       dst_size, truncating to the first dst_size-1 bytes with dst[dst_size-1]
 *       NUL-terminated.
 *   str_toupper(a0=s) -> a0=ERR_OK or ERR_INVALID_ARG
 *   str_tolower(a0=s) -> a0=ERR_OK or ERR_INVALID_ARG
 *   str_u32_to_dec(a0=val, a1=dst, a2=dst_size) -> a0=len (1..10) or <0
 *       Returns ERR_INVALID_ARG if dst==NULL or dst_size==0, or
 *       STR_ERR_TOO_LONG if formatted digits + NUL exceed dst_size. On either
 *       error dst is left untouched (formatted via a 16-byte stack scratch).
 *   str_tokenize_next(a0=cursor, a1=out_buf, a2=out_size)
 *       -> a0=next_cursor (>0 if more tokens, 0 if last token, <0 on error/empty)
 *          a1=token_len (>=0 on success, including 0 for empty quotes "")
 *       Supports double quotes ("...") with strict C-style escapes inside
 *       quotes (\\ \" \n \r \t \xHH, rejecting \x00); outside quotes, '\' is
 *       a literal character. Adjacent quoted and unquoted segments without
 *       intervening whitespace join into a single token (e.g., foo"bar" ->
 *       "foobar", "a""b" -> "ab").
 *       Returns ERR_EMPTY (-3) when only whitespace/NUL remains,
 *       STR_ERR_TOO_LONG (-16) if token >= out_size,
 *       STR_ERR_UNCLOSED_QUOTE (-17) on unterminated double quote,
 *       STR_ERR_TRAILING_ESC (-18) on trailing backslash inside quotes,
 *       STR_ERR_BAD_ESCAPE (-19) on invalid escape sequence or \x00.
 * ============================================================================
 */

#ifndef OASIS32_LIB_STRINGS_H
#define OASIS32_LIB_STRINGS_H

/* ----------------------------------------------------------------------------
 * String-Specific Error Codes (BIOS ERR_* occupies -1..-6; -7..-15 reserved)
 * ---------------------------------------------------------------------------- */
#define STR_ERR_TOO_LONG            (-16)
#define STR_ERR_UNCLOSED_QUOTE      (-17)
#define STR_ERR_TRAILING_ESC        (-18)
#define STR_ERR_BAD_ESCAPE          (-19)

#endif /* OASIS32_LIB_STRINGS_H */
