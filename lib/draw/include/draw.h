/*
 * ============================================================================
 * Oasis32 2D Framebuffer Drawing Library (`oasis32_draw`)
 * ============================================================================
 * Pure #define header usable from both RISC-V `.S` assembly and `.ld.S` scripts.
 *
 * Pure RV32IMAC user-space static library for 1bpp 640x480 graphics with
 * screen-aligned 8x8 glyph fill patterns. Zero BIOS/DOS dependencies and zero
 * `.data`/`.bss`.
 *
 * All public functions take a 4-byte-aligned 12-byte caller-owned `draw_ctx`
 * pointer in `a0`:
 *   +0x00  fb_base    (4-byte aligned, 38,400 B, 640x480 1bpp LSB-left)
 *   +0x04  font_base  (2,048 B, 256 x 8 B glyph-major, LSB-left)
 *   +0x08  blend      (DRAW_BLEND_OPAQUE=0, DRAW_BLEND_OR=1, DRAW_BLEND_XOR=2)
 *
 * `draw_pixel` is always opaque (explicit `on = 0|1`); `draw_hline`,
 * `draw_rectfill`, `draw_trifill`, and `draw_line` honor `ctx->blend`.
 *
 * Documented safe signed coordinate range: [DRAW_COORD_MIN, DRAW_COORD_MAX]
 * ([-16384, 16383]). All coordinates clip silently to [0..639] x [0..479].
 * Pattern `glyph` arguments are masked with `& 0xFF`.
 *
 * Calling Convention (RISC-V ILP32):
 *   - draw_pixel(a0=ctx, a1=x, a2=y, a3=on)
 *   - draw_get_pixel(a0=ctx, a1=x, a2=y) -> a0 = 0 or 1
 *   - draw_hline(a0=ctx, a1=x0, a2=x1, a3=y, a4=glyph)           [x0, x1)
 *   - draw_rectfill(a0=ctx, a1=x, a2=y, a3=w, a4=h, a5=glyph)
 *   - draw_trifill(a0=ctx, a1=x1, a2=y1, a3=x2, a4=y2, a5=x3, a6=y3, a7=glyph)
 *   - draw_line(a0=ctx, a1=x1, a2=y1, a3=x2, a4=y2, a5=width, a6=glyph)
 *   - draw_isqrt(a0=n) -> a0 = floor(sqrt((uint32_t)n))
 *
 * Reference: docs/helpfiles/draw-api.txt
 * ============================================================================
 */

#ifndef OASIS32_LIB_DRAW_H
#define OASIS32_LIB_DRAW_H

/* ----------------------------------------------------------------------------
 * Drawing Context Layout (`draw_ctx`, 12 bytes, 4-byte aligned)
 * ---------------------------------------------------------------------------- */
#define DRAW_CTX_OFF_FB             0       /* uint32_t fb_base (4-byte aligned) */
#define DRAW_CTX_OFF_FONT           4       /* uint32_t font_base (2,048 B) */
#define DRAW_CTX_OFF_BLEND          8       /* uint32_t blend (DRAW_BLEND_*) */
#define DRAW_CTX_SIZE               12

/* ----------------------------------------------------------------------------
 * Blend Modes (stored in `draw_ctx + DRAW_CTX_OFF_BLEND`)
 *   Values match SPRITE_BLEND_* (0=OPAQUE, 1=OR, 2=XOR); unknown values fall
 *   back to DRAW_BLEND_OPAQUE.
 * ---------------------------------------------------------------------------- */
#define DRAW_BLEND_OPAQUE           0       /* dst = pat (overwrite) */
#define DRAW_BLEND_OR               1       /* dst = dst | pat */
#define DRAW_BLEND_XOR              2       /* dst = dst ^ pat */

/* ----------------------------------------------------------------------------
 * Framebuffer & Font Geometry Constants
 * ---------------------------------------------------------------------------- */
#define DRAW_WIDTH                  640
#define DRAW_HEIGHT                 480
#define DRAW_STRIDE_BYTES           80      /* 640 / 8 */
#define DRAW_STRIDE_WORDS           20      /* 640 / 32 */
#define DRAW_FB_SIZE                38400   /* 480 * 80 B */
#define DRAW_FONT_SIZE              2048    /* 256 * 8 B */

/* ----------------------------------------------------------------------------
 * Safe Signed Coordinate Range (guarantees overflow-free 32-bit math)
 * ---------------------------------------------------------------------------- */
#define DRAW_COORD_MIN              (-16384)
#define DRAW_COORD_MAX              16383

/* ----------------------------------------------------------------------------
 * Common CP437 Pattern Glyph Indices (when using default FONT_RAM)
 * ---------------------------------------------------------------------------- */
#define DRAW_GLYPH_BLACK            0x00    /* all-0s (solid black) */
#define DRAW_GLYPH_WHITE            0xDB    /* all-1s (solid white) */
#define DRAW_GLYPH_DITHER25         0xB0    /* 25% light shade */
#define DRAW_GLYPH_DITHER50         0xB1    /* 50% medium shade */
#define DRAW_GLYPH_DITHER75         0xB2    /* 75% dark shade */

#endif /* OASIS32_LIB_DRAW_H */
