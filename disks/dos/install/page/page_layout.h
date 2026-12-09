/*
 * ============================================================================
 * Oasis32 `page` Utility — Pure Layout, Wrapping & Status-Bar Constants
 * ============================================================================
 * Zero hardware/BIOS/OAFS dependencies; safe for `#include` in both
 * `page_layout.S`, `page.S`, and Tier 1 unit tests (`page_layout_test.S`).
 * ============================================================================
 */

#ifndef OASIS32_PAGE_LAYOUT_H
#define OASIS32_PAGE_LAYOUT_H

#define PAGE_COLS               80
#define PAGE_VIEW_ROWS          59

/* Wrapping modes */
#define PAGE_MODE_TRUNCATE      0   /* Default: horizontal scroll, no wrap */
#define PAGE_MODE_WRAP          1   /* --wrap: hard-wrap at column 80 */
#define PAGE_MODE_WORDWRAP      2   /* --wordwrap: wrap on whitespace at col 80 */

/* Configurable special-character display glyphs (CP437).
 * Note: '\n' (0x0A) acts as a line break only (no visible glyph). */
#define PAGE_GLYPH_TAB          0x1A    /* CP437 right arrow (26) */
#define PAGE_GLYPH_CR           0x19    /* CP437 down arrow (25) */
#define PAGE_GLYPH_NONPRINT     '?'     /* Other non-printable bytes */

#endif /* OASIS32_PAGE_LAYOUT_H */
