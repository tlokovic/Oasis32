/*
 * ============================================================================
 * Oasis32 `ed` Text Editor — Pure Viewport & Line-Navigation Core Constants
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Safe for `#include` in `.S` assembly and Tier 1 unit tests (`ed_view_test.S`).
 *
 * Operates strictly through the public `tbuf_*` API (`lib/textbuf/include/textbuf.h`)
 * with local viewport anchoring (`top_pos`) and `< 0` error propagation for
 * forward compatibility with a future disk-paged backing store.
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a4; preserves s0-s11, sp, gp, tp; 16-byte aligned sp.
 *
 * Functions (`ed_view.S`):
 *   ed_view_init(a0 = view, a1 = tbuf, a2 = rows, a3 = cols)
 *       -> a0 = ERR_OK / ERR_INVALID_ARG
 *   ed_line_start(a0 = tbuf, a1 = pos) -> a0 = line_start (or < 0)
 *   ed_line_end(a0 = tbuf, a1 = pos) -> a0 = line_end (or < 0), a1 = has_nl (0/1)
 *   ed_line_delete_range(a0 = tbuf, a1 = pos) -> a0 = start (or < 0), a1 = len
 *   ed_line_offset(a0 = tbuf, a1 = line_1based) -> a0 = line_start (or < 0)
 *   ed_pos_to_line_col(a0 = tbuf, a1 = pos)
 *       -> a0 = line_1based (or < 0), a1 = col_1based
 *   ed_view_set_cursor(a0 = view, a1 = pos) -> a0 = ERR_OK (or < 0)
 *   ed_view_restore(a0 = view, a1 = cur_pos, a2 = top_pos, a3 = view_col)
 *       -> a0 = ERR_OK (or < 0)
 *       Restores saved cursor/viewport offsets with clamping to `tbuf_len`,
 *       snaps `top_pos` to its logical line start, clears selection, and
 *       re-syncs `desired_col`. If either offset was clamped (file shrank),
 *       ensures the cursor is visible.
 *   ed_view_move_left(a0 = view) -> a0 = ERR_OK (or < 0)
 *   ed_view_move_right(a0 = view) -> a0 = ERR_OK (or < 0)
 *   ed_view_move_home(a0 = view) -> a0 = ERR_OK (or < 0)
 *   ed_view_move_end(a0 = view) -> a0 = ERR_OK (or < 0)
 *   ed_view_move_lines(a0 = view, a1 = delta) -> a0 = ERR_OK (or < 0)
 *   ed_view_scroll_lines(a0 = view, a1 = delta) -> a0 = ERR_OK (or < 0)
 *   ed_view_scroll_cols(a0 = view, a1 = delta) -> a0 = ERR_OK
 *   ed_view_ensure_visible(a0 = view) -> a0 = ERR_OK (or < 0)
 *   ed_view_cursor_screen(a0 = view)
 *       -> a0 = visible (0/1 or < 0), a1 = row, a2 = col
 *   ed_view_render_row(a0 = tbuf, a1 = line_start, a2 = view_col,
 *                      a3 = cols, a4 = out_or_NULL)
 *       -> a0 = next_line (or < 0), a1 = has_next (0/1)
 *       Dry-run mode: when `out == NULL`, writes nothing and still returns
 *       `(next_line, has_next)`.
 *   ed_view_sel_clear(a0 = view) -> (void)
 *   ed_view_sel_begin(a0 = view) -> (void)
 *   ed_view_sel_range(a0 = view) -> a0 = has_sel (0/1), a1 = start, a2 = end
 *   ed_view_render_row_sel(a0 = view, a1 = line_start,
 *                          a2 = out_chars_or_NULL, a3 = out_attr_or_NULL)
 *       -> a0 = next_line (or < 0), a1 = has_next (0/1)
 *       Dry-run modes: `out_chars == NULL` skips glyph output; `out_attr == NULL`
 *       skips attribute output (0 = normal, 1 = reverse); both NULL is a pure
 *       line-advance dry-run.
 *   ed_find_forward(a0 = tbuf, a1 = start_pos, a2 = pat, a3 = pat_len, a4 = ci)
 *       -> a0 = match_pos (>= 0), ERR_EMPTY (-3), or < 0
 *   ed_find_backward(a0 = tbuf, a1 = max_pos, a2 = pat, a3 = pat_len, a4 = ci)
 *       -> a0 = match_pos (>= 0), ERR_EMPTY (-3), or < 0
 * ============================================================================
 */

#ifndef OASIS32_ED_VIEW_H
#define OASIS32_ED_VIEW_H

/* Default fullscreen geometry (80x60 text mode: 58 edit rows + status + cmd) */
#define ED_VIEW_DEFAULT_ROWS    58
#define ED_VIEW_DEFAULT_COLS    80

/* Single-cell special-character glyphs (CP437, matching `page`) */
#define ED_GLYPH_TAB            0x1A    /* CP437 right arrow (26) */
#define ED_GLYPH_CR             0x19    /* CP437 down arrow (25) */
#define ED_GLYPH_NONPRINT       '?'     /* Other non-printable bytes */

/* Sentinel for inactive selection anchor */
#define ED_SEL_NONE             (-1)

/* ----------------------------------------------------------------------------
 * Viewport & Cursor Control Struct (`ed_view_t`, 32 bytes, 4-byte aligned)
 *
 * Invariants:
 *   - 0 <= cur_pos <= tbuf_len(tbuf)
 *   - top_pos is the byte offset of a logical line start (0 or preceded by '\n')
 *   - rows > 0, cols > 0
 *   - sel_anchor == ED_SEL_NONE when no selection is active
 * ---------------------------------------------------------------------------- */
#define ED_VIEW_OFF_TBUF        0x00    /* tbuf_t * */
#define ED_VIEW_OFF_TOP_POS     0x04    /* u32: byte offset of top visible line */
#define ED_VIEW_OFF_VIEW_COL    0x08    /* u32: horizontal scroll offset (0..) */
#define ED_VIEW_OFF_CUR_POS     0x0C    /* u32: logical byte offset of cursor */
#define ED_VIEW_OFF_DESIRED_COL 0x10    /* u32: preferred column for vertical moves */
#define ED_VIEW_OFF_ROWS        0x14    /* u32: viewport height in rows */
#define ED_VIEW_OFF_COLS        0x18    /* u32: viewport width in cols */
#define ED_VIEW_OFF_SEL_ANCHOR  0x1C    /* u32: selection anchor or ED_SEL_NONE */
#define ED_VIEW_SIZE            32

#endif /* OASIS32_ED_VIEW_H */
