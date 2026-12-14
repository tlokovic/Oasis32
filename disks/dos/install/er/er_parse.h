/*
 * ============================================================================
 * Oasis32 `er` Error Browser — Pure Line Indexing, Location Parser & Formatter
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Safe for `#include` in `.S` assembly and Tier 1 unit tests (`er_parse_test.S`).
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a4; preserves s0-s11, sp, gp, tp; 16-byte aligned sp.
 *
 * Functions (`er_parse.S`):
 *   er_index_lines(a0 = buf, a1 = buf_len, a2 = line_tbl, a3 = max_lines)
 *       -> a0 = line_count (0..max_lines)
 *       Splits `buf[0..buf_len)` on '\n' (stripping a single trailing '\r'
 *       per line). A trailing '\n' at EOF does not produce an extra empty line.
 *
 *   er_parse_loc(a0 = line_ptr, a1 = line_len)
 *       -> a0 = line_num (>= 1, or 0 if no match),
 *          a1 = path_ptr (0 if no match),
 *          a2 = path_len (0 if no match)
 *       Matches end-of-line `at <file>:<line>`: `at` at start of line or
 *       preceded by space/tab, one or more spaces/tabs, non-empty `<file>`,
 *       `:`, and a positive unsigned 32-bit decimal integer (`1..4294967295`)
 *       ending at `line_ptr + line_len`. Uses the last matching `at` before
 *       the final `:<line>`.
 *
 *   er_format_ed_cmd(a0 = dst, a1 = dst_cap, a2 = path_ptr, a3 = path_len,
 *                    a4 = line_num)
 *       -> a0 = total_len (> 0, includes trailing '\n', NUL-terminated)
 *               or ERR_INVALID_ARG (-2)
 *       Formats `ed --gotoline <line_num> "<escaped_path>"\n` enforcing the
 *       127-char DOS `/tmp/cmdqueue` line limit and `dst_cap` (including NUL).
 * ============================================================================
 */

#ifndef OASIS32_ER_PARSE_H
#define OASIS32_ER_PARSE_H

/* Line index table entry (`er_line_t`, 8 bytes, 4-byte aligned) */
#define ER_LINE_OFF_OFF         0x00    /* u32: byte offset from file buffer */
#define ER_LINE_OFF_LEN         0x04    /* u32: line length (excl. \r and \n) */
#define ER_LINE_SIZE            8

/* Maximum command length (excluding '\n') accepted by DOS `/tmp/cmdqueue` */
#define ER_CMD_MAX_LEN          127

#endif /* OASIS32_ER_PARSE_H */
