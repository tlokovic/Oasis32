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
