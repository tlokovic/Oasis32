/*
 * ============================================================================
 * Oasis32 2D Drawing Library — Tier 1 RAM Unit Tests (`draw_test.S`)
 * ============================================================================
 * Pure RAM-only unit tests (zero SD I/O) linked into `disks/test_suite`.
 * Uses a canary-guarded 38,400 B framebuffer and 2,048 B font table in `.bss`
 * and invokes every `oasis32_draw` routine via `TEST_CALL` (enforcing ILP32
 * `sp` and `s0`-`s11` preservation).
 * ============================================================================
 */

#include "draw.h"
#include "test_harness.h"

.section .text

/* ============================================================================
 * Helper: draw_test_clear_fb()
 *   Zeroes `draw_test_fb` (38,400 B = 9,600 words).
 * ============================================================================ */
draw_test_clear_fb:
    la      t0, draw_test_fb
    li      t1, DRAW_FB_SIZE
    add     t1, t0, t1
.Ldt_clr_loop:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Ldt_clr_loop
    ret

/* ============================================================================
 * Helper: draw_test_count_pixels() -> a0 = total set bits in draw_test_fb
 * ============================================================================ */
draw_test_count_pixels:
    la      t0, draw_test_fb
    li      t1, DRAW_FB_SIZE
    add     t1, t0, t1
    li      a0, 0
.Ldt_cnt_word:
    lw      t2, 0(t0)
    beqz    t2, .Ldt_cnt_next
.Ldt_cnt_bit:
    addi    t3, t2, -1
    and     t2, t2, t3                  /* clear lowest set bit */
    addi    a0, a0, 1
    bnez    t2, .Ldt_cnt_bit
.Ldt_cnt_next:
    addi    t0, t0, 4
    bltu    t0, t1, .Ldt_cnt_word
    ret

/* ============================================================================
 * Helper: draw_test_init_font()
 *   Populates `draw_test_font` with deterministic test glyphs:
 *     - 0x00: all 0x00 (solid black)
 *     - 0xDB: all 0xFF (solid white)
 *     - 0x05: even rows 0xAA, odd rows 0x55 (checkerboard)
 *     - 0x06: all rows 0xAA (vertical stripes, odd x set)
 * ============================================================================ */
draw_test_init_font:
    la      t0, draw_test_font
    li      t1, DRAW_FONT_SIZE
    add     t1, t0, t1
.Ldt_fclr:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Ldt_fclr

    /* Glyph 0xDB: 8 bytes of 0xFF */
    la      t0, draw_test_font
    addi    t0, t0, (0xDB * 8)
    li      t1, -1
    sw      t1, 0(t0)
    sw      t1, 4(t0)

    /* Glyph 0x05: checkerboard 0xAA, 0x55, ... */
    la      t0, draw_test_font
    addi    t0, t0, (0x05 * 8)
    li      t1, 0x55AA55AA
    sw      t1, 0(t0)
    sw      t1, 4(t0)

    /* Glyph 0x06: all 0xAA */
    la      t0, draw_test_font
    addi    t0, t0, (0x06 * 8)
    li      t1, 0xAAAAAAAA
    sw      t1, 0(t0)
    sw      t1, 4(t0)
    ret

/* ============================================================================
 * Public Test Entry: test_draw_unit()
 * ============================================================================ */
.global test_draw_unit
.type   test_draw_unit, @function
test_draw_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    /* Initialize buffer canaries and draw_ctx */
    la      a0, draw_test_fb
    li      a1, DRAW_FB_SIZE
    call    test_canary_init
    la      a0, draw_test_font
    li      a1, DRAW_FONT_SIZE
    call    test_canary_init

    call    draw_test_init_font

    la      s0, draw_test_ctx
    la      t0, draw_test_fb
    sw      t0, DRAW_CTX_OFF_FB(s0)
    la      t0, draw_test_font
    sw      t0, DRAW_CTX_OFF_FONT(s0)

    /* ------------------------------------------------------------------------
     * 1. draw_isqrt exact vectors
     * ------------------------------------------------------------------------ */
    li      a0, 0
    TEST_CALL draw_isqrt
    TEST_ASSERT_EQ_IMM a0, 0, lbl_isqrt_0

    li      a0, 1
    TEST_CALL draw_isqrt
    TEST_ASSERT_EQ_IMM a0, 1, lbl_isqrt_1

    li      a0, 3
    TEST_CALL draw_isqrt
    TEST_ASSERT_EQ_IMM a0, 1, lbl_isqrt_3

    li      a0, 4
    TEST_CALL draw_isqrt
    TEST_ASSERT_EQ_IMM a0, 2, lbl_isqrt_4

    li      a0, 15
    TEST_CALL draw_isqrt
    TEST_ASSERT_EQ_IMM a0, 3, lbl_isqrt_15

    li      a0, 16
    TEST_CALL draw_isqrt
    TEST_ASSERT_EQ_IMM a0, 4, lbl_isqrt_16

    li      a0, 0xFFFE0000              /* 65535^2 - 1 */
    TEST_CALL draw_isqrt
    TEST_ASSERT_EQ_IMM a0, 65534, lbl_isqrt_maxm1

    li      a0, 0xFFFE0001              /* 65535^2 */
    TEST_CALL draw_isqrt
    TEST_ASSERT_EQ_IMM a0, 65535, lbl_isqrt_maxsq

    li      a0, 0xFFFFFFFF
    TEST_CALL draw_isqrt
    TEST_ASSERT_EQ_IMM a0, 65535, lbl_isqrt_max

    /* ------------------------------------------------------------------------
     * 2. draw_pixel / draw_get_pixel (corners, LSB-left bit order, clipping)
     * ------------------------------------------------------------------------ */
    call    draw_test_clear_fb

    /* Set (0,0) with truthy non-1 value (42) and (3,0), (639,479) */
    mv      a0, s0; li a1, 0;   li a2, 0;   li a3, 42
    TEST_CALL draw_pixel
    mv      a0, s0; li a1, 3;   li a2, 0;   li a3, 1
    TEST_CALL draw_pixel
    mv      a0, s0; li a1, 639; li a2, 479; li a3, 1
    TEST_CALL draw_pixel

    /* Verify LSB-left byte 0 == (1<<0)|(1<<3) == 0x09 */
    la      t0, draw_test_fb
    lbu     t1, 0(t0)
    TEST_ASSERT_EQ_IMM t1, 0x09, lbl_pix_lsb

    mv      a0, s0; li a1, 639; li a2, 479
    TEST_CALL draw_get_pixel
    TEST_ASSERT_EQ_IMM a0, 1, lbl_pix_br

    /* Clear (0,0) and verify (3,0) remains set */
    mv      a0, s0; li a1, 0;   li a2, 0;   li a3, 0
    TEST_CALL draw_pixel
    mv      a0, s0; li a1, 0;   li a2, 0
    TEST_CALL draw_get_pixel
    TEST_ASSERT_EQ_IMM a0, 0, lbl_pix_clr0
    mv      a0, s0; li a1, 3;   li a2, 0
    TEST_CALL draw_get_pixel
    TEST_ASSERT_EQ_IMM a0, 1, lbl_pix_clr3

    /* Out-of-bounds writes clip silently; get returns 0 */
    mv      a0, s0; li a1, -1;    li a2, 0;   li a3, 1
    TEST_CALL draw_pixel
    mv      a0, s0; li a1, 640;   li a2, 0;   li a3, 1
    TEST_CALL draw_pixel
    mv      a0, s0; li a1, 0;     li a2, -1;  li a3, 1
    TEST_CALL draw_pixel
    mv      a0, s0; li a1, 0;     li a2, 480; li a3, 1
    TEST_CALL draw_pixel

    mv      a0, s0; li a1, -1;    li a2, 0
    TEST_CALL draw_get_pixel
    TEST_ASSERT_EQ_IMM a0, 0, lbl_pix_oob1
    mv      a0, s0; li a1, 640;   li a2, 0
    TEST_CALL draw_get_pixel
    TEST_ASSERT_EQ_IMM a0, 0, lbl_pix_oob2

    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 2, lbl_pix_cnt

    /* ------------------------------------------------------------------------
     * 3. draw_hline (word boundaries, interior blast, clipping, patterns)
     * ------------------------------------------------------------------------ */
    call    draw_test_clear_fb

    /* Single-word span [3, 7) on y=0 */
    mv      a0, s0; li a1, 3; li a2, 7; li a3, 0; li a4, DRAW_GLYPH_WHITE
    TEST_CALL draw_hline
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 4, lbl_hl_single

    /* Two-word straddling span [28, 36) on y=1 */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 28; li a2, 36; li a3, 1; li a4, DRAW_GLYPH_WHITE
    TEST_CALL draw_hline
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 8, lbl_hl_straddle

    /* Multi-word interior-blast span [5, 100) on y=2 (95 px) */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 5; li a2, 100; li a3, 2; li a4, DRAW_GLYPH_WHITE
    TEST_CALL draw_hline
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 95, lbl_hl_multi
    mv      a0, s0; li a1, 4; li a2, 2
    TEST_CALL draw_get_pixel
    TEST_ASSERT_EQ_IMM a0, 0, lbl_hl_multi_l
    mv      a0, s0; li a1, 100; li a2, 2
    TEST_CALL draw_get_pixel
    TEST_ASSERT_EQ_IMM a0, 0, lbl_hl_multi_r

    /* Opaque overwrite with black (0x00) on [20, 40) leaves 75 px */
    mv      a0, s0; li a1, 20; li a2, 40; li a3, 2; li a4, DRAW_GLYPH_BLACK
    TEST_CALL draw_hline
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 75, lbl_hl_opaque

    /* Clipping & reversed/empty spans */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, -50; li a2, 10;  li a3, 0;   li a4, DRAW_GLYPH_WHITE
    TEST_CALL draw_hline
    mv      a0, s0; li a1, 630; li a2, 700; li a3, 479; li a4, DRAW_GLYPH_WHITE
    TEST_CALL draw_hline
    mv      a0, s0; li a1, 20;  li a2, 20;  li a3, 5;   li a4, DRAW_GLYPH_WHITE
    TEST_CALL draw_hline
    mv      a0, s0; li a1, 30;  li a2, 10;  li a3, 5;   li a4, DRAW_GLYPH_WHITE
    TEST_CALL draw_hline
    mv      a0, s0; li a1, 0;   li a2, 640; li a3, -1;  li a4, DRAW_GLYPH_WHITE
    TEST_CALL draw_hline
    mv      a0, s0; li a1, 0;   li a2, 640; li a3, 480; li a4, DRAW_GLYPH_WHITE
    TEST_CALL draw_hline
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 20, lbl_hl_clip

    /* Pattern glyph 0x05 + & 0xFF masking (0x105 -> 0x05) */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 0; li a2, 8; li a3, 0; li a4, 0x105
    TEST_CALL draw_hline
    mv      a0, s0; li a1, 0; li a2, 8; li a3, 1; li a4, 0x05
    TEST_CALL draw_hline
    la      t0, draw_test_fb
    lbu     t1, 0(t0)
    TEST_ASSERT_EQ_IMM t1, 0xAA, lbl_hl_pat0
    lbu     t1, DRAW_STRIDE_BYTES(t0)
    TEST_ASSERT_EQ_IMM t1, 0x55, lbl_hl_pat1

    /* ------------------------------------------------------------------------
     * 4. draw_rectfill (normal, clipped, empty)
     * ------------------------------------------------------------------------ */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 10; li a2, 20; li a3, 30; li a4, 15; li a5, DRAW_GLYPH_WHITE
    TEST_CALL draw_rectfill
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 450, lbl_rect_norm

    /* Negative & bottom-right clipped rects */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, -5;  li a2, -3;  li a3, 12; li a4, 8;  li a5, DRAW_GLYPH_WHITE
    TEST_CALL draw_rectfill
    mv      a0, s0; li a1, 635; li a2, 475; li a3, 20; li a4, 20; li a5, DRAW_GLYPH_WHITE
    TEST_CALL draw_rectfill
    /* Zero/negative w/h no-ops */
    mv      a0, s0; li a1, 100; li a2, 100; li a3, 0;  li a4, 10; li a5, DRAW_GLYPH_WHITE
    TEST_CALL draw_rectfill
    mv      a0, s0; li a1, 100; li a2, 100; li a3, 10; li a4, -4; li a5, DRAW_GLYPH_WHITE
    TEST_CALL draw_rectfill
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 60, lbl_rect_clip    /* 7*5 + 5*5 = 60 */

    /* ------------------------------------------------------------------------
     * 5. draw_trifill (shared-edge zero-gap & zero-overlap, degenerate, clip)
     * ------------------------------------------------------------------------ */
    /* 5a. Rectangle [10,50) x [10,40) split along diagonal (10,10)-(50,40) */
    call    draw_test_clear_fb
    mv      a0, s0
    li      a1, 10; li a2, 10; li a3, 50; li a4, 10; li a5, 50; li a6, 40
    li      a7, DRAW_GLYPH_WHITE
    TEST_CALL draw_trifill
    call    draw_test_count_pixels
    mv      s1, a0                              /* n1 */

    call    draw_test_clear_fb
    mv      a0, s0
    li      a1, 10; li a2, 10; li a3, 50; li a4, 40; li a5, 10; li a6, 40
    li      a7, DRAW_GLYPH_WHITE
    TEST_CALL draw_trifill
    call    draw_test_count_pixels
    mv      s2, a0                              /* n2 */

    /* Draw T1 on top of T2 -> union must equal exact 40*30 = 1200 */
    mv      a0, s0
    li      a1, 10; li a2, 10; li a3, 50; li a4, 10; li a5, 50; li a6, 40
    li      a7, DRAW_GLYPH_WHITE
    TEST_CALL draw_trifill
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 1200, lbl_tri_rect_union

    /* n1 + n2 == 1200 proves zero overlap on diagonal */
    add     t0, s1, s2
    TEST_ASSERT_EQ_IMM t0, 1200, lbl_tri_rect_sum

    /* 5b. Tilted shared edge (80,25)-(35,70) with reversed vertex order */
    call    draw_test_clear_fb
    mv      a0, s0
    li      a1, 20; li a2, 10; li a3, 80; li a4, 25; li a5, 35; li a6, 70
    li      a7, DRAW_GLYPH_WHITE
    TEST_CALL draw_trifill
    call    draw_test_count_pixels
    mv      s1, a0                              /* n1 */

    call    draw_test_clear_fb
    mv      a0, s0
    li      a1, 35; li a2, 70; li a3, 80; li a4, 25; li a5, 95; li a6, 60
    li      a7, DRAW_GLYPH_WHITE
    TEST_CALL draw_trifill
    call    draw_test_count_pixels
    mv      s2, a0                              /* n2 */

    /* Draw T1 on top of T2 -> n1 + n2 == n_union (zero overlap) */
    mv      a0, s0
    li      a1, 20; li a2, 10; li a3, 80; li a4, 25; li a5, 35; li a6, 70
    li      a7, DRAW_GLYPH_WHITE
    TEST_CALL draw_trifill
    call    draw_test_count_pixels
    add     t0, s1, s2
    TEST_ASSERT_EQ a0, t0, lbl_tri_tilted_ovlp

    /* Verify single contiguous run of 1s on scanlines y = 25..59 (zero gaps) */
    li      s1, 25
.Ldt_gap_row:
    li      s2, 20                              /* x */
    li      s3, 0                               /* state: 0=before, 1=in, 2=after */
.Ldt_gap_col:
    mv      a0, s0; mv a1, s2; mv a2, s1
    call    draw_get_pixel
    beqz    a0, .Ldt_gap_zero
    /* pixel == 1: must not be in state 2 (after) */
    li      t0, 2
    bne     s3, t0, .Ldt_gap_set1
    la      a0, lbl_tri_tilted_gap
    mv      a1, s1
    mv      a2, s2
    j       test_fail
.Ldt_gap_set1:
    li      s3, 1
    j       .Ldt_gap_nextx
.Ldt_gap_zero:
    li      t0, 1
    bne     s3, t0, .Ldt_gap_nextx
    li      s3, 2
.Ldt_gap_nextx:
    addi    s2, s2, 1
    li      t0, 100
    blt     s2, t0, .Ldt_gap_col
    addi    s1, s1, 1
    li      t0, 60
    blt     s1, t0, .Ldt_gap_row

    /* 5c. Degenerate zero-height & off-screen clipped triangle */
    call    draw_test_clear_fb
    mv      a0, s0
    li      a1, 10; li a2, 20; li a3, 50; li a4, 20; li a5, 30; li a6, 20
    li      a7, DRAW_GLYPH_WHITE
    TEST_CALL draw_trifill
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 0, lbl_tri_degen

    mv      a0, s0
    li      a1, -20; li a2, -20; li a3, 10; li a4, -20; li a5, -20; li a6, 10
    li      a7, DRAW_GLYPH_WHITE
    TEST_CALL draw_trifill                      /* must not fault or corrupt canaries */

    /* ------------------------------------------------------------------------
     * 6. draw_line (width<=0, thin Bresenham + pattern + clip, wide lines)
     * ------------------------------------------------------------------------ */
    /* 6a. width <= 0 no-op */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 0; li a2, 0; li a3, 50; li a4, 50; li a5, 0; li a6, DRAW_GLYPH_WHITE
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 0, lbl_line_w0

    /* 6b. Thin horizontal (10,5)->(20,5) = 11 px */
    mv      a0, s0; li a1, 10; li a2, 5; li a3, 20; li a4, 5; li a5, 1; li a6, DRAW_GLYPH_WHITE
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 11, lbl_line_thin_h

    /* 6c. Thin diagonal (10,10)->(20,20) = 11 px */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 10; li a2, 10; li a3, 20; li a4, 20; li a5, 1; li a6, DRAW_GLYPH_WHITE
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 11, lbl_line_thin_d

    /* 6d. Thin patterned line with glyph 0x06 (0xAA) on (0,0)->(7,0) */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 0; li a2, 0; li a3, 7; li a4, 0; li a5, 1; li a6, 0x06
    TEST_CALL draw_line
    la      t0, draw_test_fb
    lbu     t1, 0(t0)
    TEST_ASSERT_EQ_IMM t1, 0xAA, lbl_line_thin_pat

    /* 6e. Thin clipped line (-10,10)->(10,10) = 11 px */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, -10; li a2, 10; li a3, 10; li a4, 10; li a5, 1; li a6, DRAW_GLYPH_WHITE
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 11, lbl_line_thin_clip

    /* 6f. Zero-length wide line (50,50)->(50,50), width=5 -> 25 px */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 50; li a2, 50; li a3, 50; li a4, 50; li a5, 5; li a6, DRAW_GLYPH_WHITE
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 25, lbl_line_wide_zero

    /* 6g. Wide horizontal (10,20)->(30,20), width=3 -> 60 px */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 10; li a2, 20; li a3, 30; li a4, 20; li a5, 3; li a6, DRAW_GLYPH_WHITE
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 60, lbl_line_wide_h3

    /* 6h. Wide vertical (20,10)->(20,30), width=3 -> 60 px */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 20; li a2, 10; li a3, 20; li a4, 30; li a5, 3; li a6, DRAW_GLYPH_WHITE
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 60, lbl_line_wide_v3

    /* 6i. Wide diagonal (10,10)->(40,40), width=5: centerline (k,k) solid */
    call    draw_test_clear_fb
    mv      a0, s0; li a1, 10; li a2, 10; li a3, 40; li a4, 40; li a5, 5; li a6, DRAW_GLYPH_WHITE
    TEST_CALL draw_line
    li      s1, 12
.Ldt_wdiag_chk:
    mv      a0, s0; mv a1, s1; mv a2, s1
    call    draw_get_pixel
    TEST_ASSERT_EQ_IMM a0, 1, lbl_line_wide_diag
    addi    s1, s1, 1
    li      t0, 39
    blt     s1, t0, .Ldt_wdiag_chk

    /* ------------------------------------------------------------------------
     * 7. Blend modes: DRAW_BLEND_OR & DRAW_BLEND_XOR (hline, thin & wide line)
     * ------------------------------------------------------------------------ */
    /* 7a. draw_hline OR: checkerboard (0x05) over solid white (80 px) keeps 80;
     *     black (0x00) OR over white keeps 80. */
    call    draw_test_clear_fb
    li      t0, DRAW_BLEND_OPAQUE
    sw      t0, DRAW_CTX_OFF_BLEND(s0)
    mv      a0, s0
    li      a1, 10
    li      a2, 90
    li      a3, 12
    li      a4, 0xDB
    TEST_CALL draw_hline

    li      t0, DRAW_BLEND_OR
    sw      t0, DRAW_CTX_OFF_BLEND(s0)
    mv      a0, s0
    li      a1, 10
    li      a2, 90
    li      a3, 12
    li      a4, 0x05
    TEST_CALL draw_hline
    mv      a0, s0
    li      a1, 10
    li      a2, 90
    li      a3, 12
    li      a4, 0x00
    TEST_CALL draw_hline
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 80, lbl_blend_or_hl

    /* 7b. draw_hline XOR: checkerboard over 80 white px leaves 40;
     *     second XOR with checkerboard restores 80; XOR with 0xDB clears to 0. */
    li      t0, DRAW_BLEND_XOR
    sw      t0, DRAW_CTX_OFF_BLEND(s0)
    mv      a0, s0
    li      a1, 10
    li      a2, 90
    li      a3, 12
    li      a4, 0x05
    TEST_CALL draw_hline
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 40, lbl_blend_xor_hl1

    mv      a0, s0
    li      a1, 10
    li      a2, 90
    li      a3, 12
    li      a4, 0x05
    TEST_CALL draw_hline
    mv      a0, s0
    li      a1, 10
    li      a2, 90
    li      a3, 12
    li      a4, 0xDB
    TEST_CALL draw_hline
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 0, lbl_blend_xor_hl2

    /* 7c. Thin draw_line OR & XOR:
     *     OR with 0x05 on empty fb sets half of 20 px = 10;
     *     XOR with 0xDB twice over 20-px line cancels back to 10 (restores). */
    call    draw_test_clear_fb
    li      t0, DRAW_BLEND_OR
    sw      t0, DRAW_CTX_OFF_BLEND(s0)
    mv      a0, s0
    li      a1, 10
    li      a2, 20
    li      a3, 29
    li      a4, 20
    li      a5, 1
    li      a6, 0x05
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 10, lbl_blend_or_thin

    li      t0, DRAW_BLEND_XOR
    sw      t0, DRAW_CTX_OFF_BLEND(s0)
    mv      a0, s0
    li      a1, 10
    li      a2, 20
    li      a3, 29
    li      a4, 20
    li      a5, 1
    li      a6, 0xDB
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 10, lbl_blend_xor_thin1

    mv      a0, s0
    li      a1, 10
    li      a2, 20
    li      a3, 29
    li      a4, 20
    li      a5, 1
    li      a6, 0xDB
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 10, lbl_blend_xor_thin2

    /* 7d. Wide diagonal draw_line XOR (2 triangles): draw twice -> 0 pixels */
    call    draw_test_clear_fb
    li      t0, DRAW_BLEND_XOR
    sw      t0, DRAW_CTX_OFF_BLEND(s0)
    mv      a0, s0
    li      a1, 20
    li      a2, 20
    li      a3, 60
    li      a4, 50
    li      a5, 4
    li      a6, 0xDB
    TEST_CALL draw_line
    mv      a0, s0
    li      a1, 20
    li      a2, 20
    li      a3, 60
    li      a4, 50
    li      a5, 4
    li      a6, 0xDB
    TEST_CALL draw_line
    call    draw_test_count_pixels
    TEST_ASSERT_EQ_IMM a0, 0, lbl_blend_xor_wide

    li      t0, DRAW_BLEND_OPAQUE
    sw      t0, DRAW_CTX_OFF_BLEND(s0)

    /* ------------------------------------------------------------------------
     * 8. Verify buffer canaries (zero out-of-bounds writes)
     * ------------------------------------------------------------------------ */
    la      a0, draw_test_fb
    li      a1, DRAW_FB_SIZE
    la      a2, lbl_canary_fb
    call    test_canary_check

    la      a0, draw_test_font
    li      a1, DRAW_FONT_SIZE
    la      a2, lbl_canary_font
    call    test_canary_check

    la      a0, str_draw_pass
    call    test_pass

    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_draw_unit, . - test_draw_unit

/* ============================================================================
 * BSS & Read-Only Test Labels
 * ============================================================================ */
.section .bss
    .balign 4
draw_test_ctx:
    .space  DRAW_CTX_SIZE

TEST_GUARDED_BUF draw_test_fb,   DRAW_FB_SIZE
TEST_GUARDED_BUF draw_test_font, DRAW_FONT_SIZE

.section .rodata
str_draw_pass:      .asciz "Tier 1: oasis32_draw unit tests"
lbl_isqrt_0:        .asciz "draw_isqrt(0)"
lbl_isqrt_1:        .asciz "draw_isqrt(1)"
lbl_isqrt_3:        .asciz "draw_isqrt(3)"
lbl_isqrt_4:        .asciz "draw_isqrt(4)"
lbl_isqrt_15:       .asciz "draw_isqrt(15)"
lbl_isqrt_16:       .asciz "draw_isqrt(16)"
lbl_isqrt_maxm1:    .asciz "draw_isqrt(max-1)"
lbl_isqrt_maxsq:    .asciz "draw_isqrt(maxsq)"
lbl_isqrt_max:      .asciz "draw_isqrt(max)"
lbl_pix_lsb:        .asciz "draw_pixel_lsb"
lbl_pix_br:         .asciz "draw_pixel_br"
lbl_pix_clr0:       .asciz "draw_pixel_clr0"
lbl_pix_clr3:       .asciz "draw_pixel_clr3"
lbl_pix_oob1:       .asciz "draw_pixel_oob1"
lbl_pix_oob2:       .asciz "draw_pixel_oob2"
lbl_pix_cnt:        .asciz "draw_pixel_cnt"
lbl_hl_single:      .asciz "draw_hline_single"
lbl_hl_straddle:    .asciz "draw_hline_straddle"
lbl_hl_multi:       .asciz "draw_hline_multi"
lbl_hl_multi_l:     .asciz "draw_hline_multi_l"
lbl_hl_multi_r:     .asciz "draw_hline_multi_r"
lbl_hl_opaque:      .asciz "draw_hline_opaque"
lbl_hl_clip:        .asciz "draw_hline_clip"
lbl_hl_pat0:        .asciz "draw_hline_pat0"
lbl_hl_pat1:        .asciz "draw_hline_pat1"
lbl_rect_norm:      .asciz "draw_rect_norm"
lbl_rect_clip:      .asciz "draw_rect_clip"
lbl_tri_rect_union: .asciz "draw_tri_rect_union"
lbl_tri_rect_sum:   .asciz "draw_tri_rect_sum"
lbl_tri_tilted_ovlp:.asciz "draw_tri_tilted_ovlp"
lbl_tri_tilted_gap: .asciz "draw_tri_tilted_gap"
lbl_tri_degen:      .asciz "draw_tri_degen"
lbl_line_w0:        .asciz "draw_line_w0"
lbl_line_thin_h:    .asciz "draw_line_thin_h"
lbl_line_thin_d:    .asciz "draw_line_thin_d"
lbl_line_thin_pat:  .asciz "draw_line_thin_pat"
lbl_line_thin_clip: .asciz "draw_line_thin_clip"
lbl_line_wide_zero: .asciz "draw_line_wide_zero"
lbl_line_wide_h3:   .asciz "draw_line_wide_h3"
lbl_line_wide_v3:   .asciz "draw_line_wide_v3"
lbl_line_wide_diag: .asciz "draw_line_wide_diag"
lbl_blend_or_hl:    .asciz "draw_blend_or_hl"
lbl_blend_xor_hl1:  .asciz "draw_blend_xor_hl1"
lbl_blend_xor_hl2:  .asciz "draw_blend_xor_hl2"
lbl_blend_or_thin:  .asciz "draw_blend_or_thin"
lbl_blend_xor_thin1:.asciz "draw_blend_xor_thin1"
lbl_blend_xor_thin2:.asciz "draw_blend_xor_thin2"
lbl_blend_xor_wide: .asciz "draw_blend_xor_wide"
lbl_canary_fb:      .asciz "draw_canary_fb"
lbl_canary_font:    .asciz "draw_canary_font"
