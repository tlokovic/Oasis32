/*
 * ============================================================================
 * Oasis32 `ed` Viewport & Line-Navigation Core — Tier 1 RAM-Only Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production binaries).
 * Tests all exported `ed_line_*` and `ed_view_*` functions via `TEST_CALL`
 * (ILP32 `sp` + `s0`-`s11` enforcement) and `TEST_GUARDED_BUF` canaries.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "textbuf.h"
#include "ed_view.h"
#include "test_harness.h"

#define ED_UT_TEXT_CAP      256
#define ED_UT_HIST_CAP      128
#define ED_UT_OUT_CAP       16

.section .text

.global test_ed_view_unit
.type   test_ed_view_unit, @function
test_ed_view_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    la      s0, ed_ut_tbuf
    la      s1, ed_ut_view
    la      s2, ed_ut_out

    /* Initialize output buffer canaries */
    mv      a0, s2
    li      a1, ED_UT_OUT_CAP
    call    test_canary_init
    la      a0, ed_ut_attr
    li      a1, ED_UT_OUT_CAP
    call    test_canary_init

    /* Initialize tbuf */
    mv      a0, s0
    la      a1, ed_ut_text_mem
    li      a2, ED_UT_TEXT_CAP
    la      a3, ed_ut_hist_mem
    li      a4, ED_UT_HIST_CAP
    call    tbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_tbuf_init

    /* ------------------------------------------------------------------------
     * 1. ed_view_init argument validation & initial state
     * ------------------------------------------------------------------------ */
    li      a0, 0
    mv      a1, s0
    li      a2, 58
    li      a3, 80
    TEST_CALL ed_view_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_ev_init_null_v

    mv      a0, s1
    li      a1, 0
    li      a2, 58
    li      a3, 80
    TEST_CALL ed_view_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_ev_init_null_tb

    mv      a0, s1
    mv      a1, s0
    li      a2, 0
    li      a3, 80
    TEST_CALL ed_view_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_ev_init_zero_r

    mv      a0, s1
    mv      a1, s0
    li      a2, 58
    li      a3, 0
    TEST_CALL ed_view_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_ev_init_zero_c

    mv      a0, s1
    mv      a1, s0
    li      a2, 3
    li      a3, 5
    TEST_CALL ed_view_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_init_ok
    lw      t0, ED_VIEW_OFF_TBUF(s1)
    TEST_ASSERT_EQ t0, s0, str_ev_init_tbuf
    lw      t0, ED_VIEW_OFF_ROWS(s1)
    TEST_ASSERT_EQ_IMM t0, 3, str_ev_init_rows
    lw      t0, ED_VIEW_OFF_COLS(s1)
    TEST_ASSERT_EQ_IMM t0, 5, str_ev_init_cols
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_init_cur
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_init_top
    lw      t0, ED_VIEW_OFF_VIEW_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_init_vcol
    lw      t0, ED_VIEW_OFF_DESIRED_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_init_dcol
    lw      t0, ED_VIEW_OFF_SEL_ANCHOR(s1)
    TEST_ASSERT_EQ_IMM t0, ED_SEL_NONE, str_ev_init_sel

    /* ------------------------------------------------------------------------
     * 2. Empty document edge cases (doc_len == 0)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, 0
    TEST_CALL ed_line_start
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_empty_ls

    mv      a0, s0
    li      a1, 1
    TEST_CALL ed_line_start
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_ev_empty_ls_oob

    mv      a0, s0
    li      a1, 0
    TEST_CALL ed_line_end
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_empty_le
    TEST_ASSERT_EQ_IMM a1, 0, str_ev_empty_le_nl

    mv      a0, s0
    li      a1, 0
    TEST_CALL ed_line_delete_range
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_empty_del_s
    TEST_ASSERT_EQ_IMM a1, 0, str_ev_empty_del_l

    mv      a0, s1
    TEST_CALL ed_view_move_left
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_empty_ml
    mv      a0, s1
    TEST_CALL ed_view_move_right
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_empty_mr
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_empty_cur

    mv      a0, s1
    TEST_CALL ed_view_cursor_screen
    TEST_ASSERT_EQ_IMM a0, 1, str_ev_empty_vis
    TEST_ASSERT_EQ_IMM a1, 0, str_ev_empty_row
    TEST_ASSERT_EQ_IMM a2, 0, str_ev_empty_col

    mv      a0, s0
    li      a1, 0
    li      a2, 0
    li      a3, 8
    mv      a4, s2
    TEST_CALL ed_view_render_row
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_empty_rr_next
    TEST_ASSERT_EQ_IMM a1, 0, str_ev_empty_rr_has
    lbu     t0, 0(s2)
    TEST_ASSERT_EQ_IMM t0, ' ', str_ev_empty_rr_b0
    lbu     t0, 7(s2)
    TEST_ASSERT_EQ_IMM t0, ' ', str_ev_empty_rr_b7

    /* ------------------------------------------------------------------------
     * 3. Multi-line doc with trailing '\n' + gap moved into middle of line 2
     *    Doc: "alpha\nb\ncharlie\n" (len 16)
     *      Line 0: [0..5)  '\n' at 5
     *      Line 1: [6..7)  '\n' at 7
     *      Line 2: [8..15) '\n' at 15
     *      Line 3: [16..16) (trailing empty line, no '\n')
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, str_ev_doc1
    li      a2, 16
    call    tbuf_load_append
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_load1

    /* Force gap into middle of "charlie" (offset 11) via insert+delete */
    mv      a0, s0
    li      a1, 11
    li      a2, 'X'
    call    tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_gap_ins
    mv      a0, s0
    li      a1, 11
    li      a2, 1
    call    tbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_gap_del

    /* Line start/end/delete_range across all 4 lines */
    mv      a0, s0
    li      a1, 3                           /* 'h' in "alpha" */
    TEST_CALL ed_line_start
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_d1_ls0

    mv      a0, s0
    li      a1, 5                           /* '\n' at end of line 0 */
    TEST_CALL ed_line_start
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_d1_ls0_nl

    mv      a0, s0
    li      a1, 12                          /* 'l' in "charlie" (past gap) */
    TEST_CALL ed_line_start
    TEST_ASSERT_EQ_IMM a0, 8, str_ev_d1_ls2

    mv      a0, s0
    li      a1, 8                           /* start of "charlie" (crosses gap) */
    TEST_CALL ed_line_end
    TEST_ASSERT_EQ_IMM a0, 15, str_ev_d1_le2
    TEST_ASSERT_EQ_IMM a1, 1, str_ev_d1_le2_nl

    mv      a0, s0
    li      a1, 16                          /* trailing empty line */
    TEST_CALL ed_line_start
    TEST_ASSERT_EQ_IMM a0, 16, str_ev_d1_ls3
    mv      a0, s0
    li      a1, 16
    TEST_CALL ed_line_end
    TEST_ASSERT_EQ_IMM a0, 16, str_ev_d1_le3
    TEST_ASSERT_EQ_IMM a1, 0, str_ev_d1_le3_nl

    mv      a0, s0
    li      a1, 10                          /* mid "charlie\n" */
    TEST_CALL ed_line_delete_range
    TEST_ASSERT_EQ_IMM a0, 8, str_ev_d1_del2_s
    TEST_ASSERT_EQ_IMM a1, 8, str_ev_d1_del2_l

    mv      a0, s0
    li      a1, 16                          /* trailing empty line */
    TEST_CALL ed_line_delete_range
    TEST_ASSERT_EQ_IMM a0, 16, str_ev_d1_del3_s
    TEST_ASSERT_EQ_IMM a1, 0, str_ev_d1_del3_l

    /* ------------------------------------------------------------------------
     * 4. Cursor movement & desired_col preservation across short/empty lines
     * ------------------------------------------------------------------------ */
    mv      a0, s1
    li      a1, 4                           /* col 4 on "alpha\n" */
    TEST_CALL ed_view_set_cursor
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_sc4
    lw      t0, ED_VIEW_OFF_DESIRED_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 4, str_ev_dcol4

    /* Down to "b\n": cur_pos clamps to 7 (col 1), desired_col stays 4 */
    mv      a0, s1
    li      a1, 1
    TEST_CALL ed_view_move_lines
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_dn1
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 7, str_ev_dn1_cur
    lw      t0, ED_VIEW_OFF_DESIRED_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 4, str_ev_dn1_dc

    /* Down to "charlie\n": restores col 4 -> cur_pos = 8 + 4 = 12 */
    mv      a0, s1
    li      a1, 1
    TEST_CALL ed_view_move_lines
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 12, str_ev_dn2_cur

    /* Down to trailing empty line: cur_pos = 16, desired_col stays 4 */
    mv      a0, s1
    li      a1, 1
    TEST_CALL ed_view_move_lines
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 16, str_ev_dn3_cur

    /* Down past EOF clamps at 16 */
    mv      a0, s1
    li      a1, 5
    TEST_CALL ed_view_move_lines
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 16, str_ev_dn4_cur

    /* Up 100 lines clamps to line 0, col 4 */
    mv      a0, s1
    li      a1, -100
    TEST_CALL ed_view_move_lines
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 4, str_ev_up100_cur

    /* Home / End / Left / Right across '\n' */
    mv      a0, s1
    TEST_CALL ed_view_move_end
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 5, str_ev_end0
    mv      a0, s1
    TEST_CALL ed_view_move_right            /* crosses '\n' to line 1 col 0 */
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 6, str_ev_right_nl
    lw      t0, ED_VIEW_OFF_DESIRED_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_right_dc
    mv      a0, s1
    TEST_CALL ed_view_move_left             /* crosses back to line 0 col 5 */
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 5, str_ev_left_nl
    lw      t0, ED_VIEW_OFF_DESIRED_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 5, str_ev_left_dc
    mv      a0, s1
    TEST_CALL ed_view_move_home
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_home0

    /* ------------------------------------------------------------------------
     * 5. Viewport scrolling (Ctrl+Arrows), cursor_screen & ensure_visible
     *    Doc: "0123456789\nL1\nL2\nL3\nL4\nL5" (len 25, 6 lines, no trailing '\n')
     *      L0=0, L1=11, L2=14, L3=17, L4=20, L5=23; viewport = 3 rows x 5 cols
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, ed_ut_text_mem
    li      a2, ED_UT_TEXT_CAP
    la      a3, ed_ut_hist_mem
    li      a4, ED_UT_HIST_CAP
    call    tbuf_init
    mv      a0, s0
    la      a1, str_ev_doc2
    li      a2, 25
    call    tbuf_load_append
    mv      a0, s1
    mv      a1, s0
    li      a2, 3
    li      a3, 5
    TEST_CALL ed_view_init

    /* Verify delete_range on last line without trailing '\n' ("L5" at 23..25) */
    mv      a0, s0
    li      a1, 24
    TEST_CALL ed_line_delete_range
    TEST_ASSERT_EQ_IMM a0, 23, str_ev_d2_del_s
    TEST_ASSERT_EQ_IMM a1, 2, str_ev_d2_del_l

    /* Scroll down 2 rows without moving cursor (cur_pos stays 0 -> off-screen) */
    mv      a0, s1
    li      a1, 2
    TEST_CALL ed_view_scroll_lines
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 14, str_ev_scr_dn2
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_scr_cur0
    mv      a0, s1
    TEST_CALL ed_view_cursor_screen
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_scr_off_above

    /* Scroll down past end clamps to L5 (23), scroll up clamps to 0 */
    mv      a0, s1
    li      a1, 100
    TEST_CALL ed_view_scroll_lines
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 23, str_ev_scr_dn_max
    mv      a0, s1
    li      a1, -100
    TEST_CALL ed_view_scroll_lines
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_scr_up_min

    /* Horizontal scroll without moving cursor */
    mv      a0, s1
    li      a1, 6
    TEST_CALL ed_view_scroll_cols
    lw      t0, ED_VIEW_OFF_VIEW_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 6, str_ev_scol_r6
    mv      a0, s1
    TEST_CALL ed_view_cursor_screen
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_scol_off_left
    mv      a0, s1
    li      a1, -20
    TEST_CALL ed_view_scroll_cols
    lw      t0, ED_VIEW_OFF_VIEW_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_scol_clamp0

    /* cursor_screen right of viewport (col 7 with view_col=0, cols=5) -> 0 */
    mv      a0, s1
    li      a1, 7                           /* col 7 on L0 */
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_cursor_screen
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_cs_right

    /* ensure_visible horizontal right & left clamping (cols = 5) */
    mv      a0, s1
    TEST_CALL ed_view_ensure_visible
    lw      t0, ED_VIEW_OFF_VIEW_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 3, str_ev_ev_vcol3
    mv      a0, s1
    TEST_CALL ed_view_cursor_screen
    TEST_ASSERT_EQ_IMM a0, 1, str_ev_ev_vis1
    TEST_ASSERT_EQ_IMM a1, 0, str_ev_ev_row0
    TEST_ASSERT_EQ_IMM a2, 4, str_ev_ev_col4

    mv      a0, s1
    li      a1, 1                           /* col 1 < view_col 3 -> snaps to 1 */
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_ensure_visible
    lw      t0, ED_VIEW_OFF_VIEW_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 1, str_ev_ev_vcol1

    /* cursor_screen below viewport (L5 with top=L0, rows=3) -> 0 */
    mv      a0, s1
    li      a1, 24                          /* '5' on L5 (col 1) */
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_cursor_screen
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_cs_below

    /* ensure_visible vertical jump below viewport (L5 -> bottom row 2, top=L3) */
    mv      a0, s1
    TEST_CALL ed_view_ensure_visible
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 17, str_ev_ev_top_l3
    mv      a0, s1
    TEST_CALL ed_view_cursor_screen
    TEST_ASSERT_EQ_IMM a0, 1, str_ev_ev_l5_vis
    TEST_ASSERT_EQ_IMM a1, 2, str_ev_ev_l5_row
    TEST_ASSERT_EQ_IMM a2, 0, str_ev_ev_l5_col

    /* ensure_visible scroll-up (top=L3=17, cursor jumps to L0=0 -> top=0) */
    mv      a0, s1
    li      a1, 0
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_ensure_visible
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_ev_scroll_up

    /* ensure_visible re-sanitizes in-range mid-line top_pos (top_pos=3 -> L0=0) */
    li      t0, 3                           /* mid-line on L0 ("0123456789\n") */
    sw      t0, ED_VIEW_OFF_TOP_POS(s1)
    mv      a0, s1
    li      a1, 12                          /* L1 col 1 (within 3 rows of L0) */
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_ensure_visible
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_ev_san_mid

    /* ensure_visible re-sanitizes out-of-range top_pos (999 -> L1=11) */
    li      t0, 999
    sw      t0, ED_VIEW_OFF_TOP_POS(s1)
    mv      a0, s1
    li      a1, 12                          /* L1 col 1 */
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_ensure_visible
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 11, str_ev_ev_san_top

    /* ------------------------------------------------------------------------
     * 6. ed_view_render_row: glyph mapping, hscroll, out==NULL, canaries
     *    Doc: "A\tB\r\x01\x7F\nNext" (len 11)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, ed_ut_text_mem
    li      a2, ED_UT_TEXT_CAP
    la      a3, ed_ut_hist_mem
    li      a4, ED_UT_HIST_CAP
    call    tbuf_init
    mv      a0, s0
    la      a1, str_ev_glyphs
    li      a2, 11
    call    tbuf_load_append

    /* Move gap to offset 3 to test cross-gap rendering */
    mv      a0, s0
    li      a1, 3
    li      a2, 'Z'
    call    tbuf_insert_byte
    mv      a0, s0
    li      a1, 3
    li      a2, 1
    call    tbuf_delete

    mv      a0, s0
    li      a1, 0                           /* line_start */
    li      a2, 0                           /* view_col */
    li      a3, 8                           /* cols */
    mv      a4, s2                          /* out */
    TEST_CALL ed_view_render_row
    TEST_ASSERT_EQ_IMM a0, 7, str_ev_rr_next
    TEST_ASSERT_EQ_IMM a1, 1, str_ev_rr_has
    lbu     t0, 0(s2)
    TEST_ASSERT_EQ_IMM t0, 'A', str_ev_rr_g0
    lbu     t0, 1(s2)
    TEST_ASSERT_EQ_IMM t0, ED_GLYPH_TAB, str_ev_rr_g1
    lbu     t0, 2(s2)
    TEST_ASSERT_EQ_IMM t0, 'B', str_ev_rr_g2
    lbu     t0, 3(s2)
    TEST_ASSERT_EQ_IMM t0, ED_GLYPH_CR, str_ev_rr_g3
    lbu     t0, 4(s2)
    TEST_ASSERT_EQ_IMM t0, ED_GLYPH_NONPRINT, str_ev_rr_g4
    lbu     t0, 5(s2)
    TEST_ASSERT_EQ_IMM t0, ED_GLYPH_NONPRINT, str_ev_rr_g5
    lbu     t0, 6(s2)
    TEST_ASSERT_EQ_IMM t0, ' ', str_ev_rr_g6
    lbu     t0, 7(s2)
    TEST_ASSERT_EQ_IMM t0, ' ', str_ev_rr_g7

    /* hscroll = 2, cols = 4 -> 'B', CR, '?', '?' */
    mv      a0, s0
    li      a1, 0
    li      a2, 2
    li      a3, 4
    mv      a4, s2
    TEST_CALL ed_view_render_row
    lbu     t0, 0(s2)
    TEST_ASSERT_EQ_IMM t0, 'B', str_ev_rr_hs0
    lbu     t0, 1(s2)
    TEST_ASSERT_EQ_IMM t0, ED_GLYPH_CR, str_ev_rr_hs1
    lbu     t0, 3(s2)
    TEST_ASSERT_EQ_IMM t0, ED_GLYPH_NONPRINT, str_ev_rr_hs3

    /* hscroll past EOL -> all spaces */
    mv      a0, s0
    li      a1, 0
    li      a2, 50
    li      a3, 4
    mv      a4, s2
    TEST_CALL ed_view_render_row
    lbu     t0, 0(s2)
    TEST_ASSERT_EQ_IMM t0, ' ', str_ev_rr_past0

    /* out == NULL -> returns next_line_start, has_next without writing */
    mv      a0, s0
    li      a1, 7                           /* "Next" (no '\n') */
    li      a2, 0
    li      a3, 8
    li      a4, 0
    TEST_CALL ed_view_render_row
    TEST_ASSERT_EQ_IMM a0, 11, str_ev_rr_null_next
    TEST_ASSERT_EQ_IMM a1, 0, str_ev_rr_null_has

    /* ------------------------------------------------------------------------
     * 7. ed_line_offset & ed_pos_to_line_col (across gap + trailing '\n')
     *    Doc: "alpha\nb\ncharlie\n" (16 B: L1=0, L2=6, L3=8, L4=16)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, ed_ut_text_mem
    li      a2, ED_UT_TEXT_CAP
    la      a3, ed_ut_hist_mem
    li      a4, ED_UT_HIST_CAP
    call    tbuf_init
    mv      a0, s0
    la      a1, str_ev_doc1
    li      a2, 16
    call    tbuf_load_append
    /* Put gap at offset 7 */
    mv      a0, s0
    li      a1, 7
    li      a2, '!'
    call    tbuf_insert_byte
    mv      a0, s0
    li      a1, 7
    li      a2, 1
    call    tbuf_delete

    mv      a0, s0
    li      a1, 1
    TEST_CALL ed_line_offset
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_lo1

    mv      a0, s0
    li      a1, 2
    TEST_CALL ed_line_offset
    TEST_ASSERT_EQ_IMM a0, 6, str_ev_lo2

    mv      a0, s0
    li      a1, 3
    TEST_CALL ed_line_offset
    TEST_ASSERT_EQ_IMM a0, 8, str_ev_lo3

    mv      a0, s0
    li      a1, 4
    TEST_CALL ed_line_offset
    TEST_ASSERT_EQ_IMM a0, 16, str_ev_lo4

    mv      a0, s0
    li      a1, 99
    TEST_CALL ed_line_offset
    TEST_ASSERT_EQ_IMM a0, 16, str_ev_lo99

    mv      a0, s0
    li      a1, 0
    TEST_CALL ed_pos_to_line_col
    TEST_ASSERT_EQ_IMM a0, 1, str_ev_plc0_l
    TEST_ASSERT_EQ_IMM a1, 1, str_ev_plc0_c

    mv      a0, s0
    li      a1, 11                          /* 'r' in "charlie" (L3, col 4) */
    TEST_CALL ed_pos_to_line_col
    TEST_ASSERT_EQ_IMM a0, 3, str_ev_plc11_l
    TEST_ASSERT_EQ_IMM a1, 4, str_ev_plc11_c

    mv      a0, s0
    li      a1, 16                          /* trailing empty line (L4, col 1) */
    TEST_CALL ed_pos_to_line_col
    TEST_ASSERT_EQ_IMM a0, 4, str_ev_plc16_l
    TEST_ASSERT_EQ_IMM a1, 1, str_ev_plc16_c

    mv      a0, s0
    li      a1, 17                          /* OOB */
    TEST_CALL ed_pos_to_line_col
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_ev_plc_oob

    /* ------------------------------------------------------------------------
     * 8. Selection helpers & ed_view_render_row_sel (forward, backward, hscroll)
     *    Doc: "alpha\nb\ncharlie\n" (L0=[0..6), L1=[6..8), L2=[8..16))
     * ------------------------------------------------------------------------ */
    mv      a0, s1
    mv      a1, s0
    li      a2, 4
    li      a3, 8
    TEST_CALL ed_view_init

    /* Initially no selection */
    mv      a0, s1
    TEST_CALL ed_view_sel_range
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_sel_none

    /* Anchor at 2 ('p'), move cur to 7 ('\n' of L1) -> forward [2, 7) */
    mv      a0, s1
    li      a1, 2
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_sel_begin
    /* Zero-width (anchor == cur) -> has_sel == 0 */
    mv      a0, s1
    TEST_CALL ed_view_sel_range
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_sel_zero

    mv      a0, s1
    li      a1, 7
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_sel_range
    TEST_ASSERT_EQ_IMM a0, 1, str_ev_sel_fwd_has
    TEST_ASSERT_EQ_IMM a1, 2, str_ev_sel_fwd_s
    TEST_ASSERT_EQ_IMM a2, 7, str_ev_sel_fwd_e

    /* Render L0 ("alpha\n", [0..6)) with sel [2, 7): verify glyphs, a1 (has_next), & attrs */
    mv      a0, s1
    li      a1, 0
    mv      a2, s2
    la      a3, ed_ut_attr
    TEST_CALL ed_view_render_row_sel
    TEST_ASSERT_EQ_IMM a0, 6, str_ev_sel_r0_next
    TEST_ASSERT_EQ_IMM a1, 1, str_ev_sel_r0_has
    lbu     t0, 0(s2)
    TEST_ASSERT_EQ_IMM t0, 'a', str_ev_sel_g0
    lbu     t0, 4(s2)
    TEST_ASSERT_EQ_IMM t0, 'a', str_ev_sel_g4
    lbu     t0, 5(s2)
    TEST_ASSERT_EQ_IMM t0, ' ', str_ev_sel_g5
    la      t1, ed_ut_attr
    lbu     t0, 1(t1)
    TEST_ASSERT_EQ_IMM t0, TEXT_ATTR_NORMAL, str_ev_sel_a1
    lbu     t0, 2(t1)
    TEST_ASSERT_EQ_IMM t0, TEXT_ATTR_REVERSE, str_ev_sel_a2
    lbu     t0, 5(t1)
    TEST_ASSERT_EQ_IMM t0, TEXT_ATTR_REVERSE, str_ev_sel_a5_nl
    lbu     t0, 6(t1)
    TEST_ASSERT_EQ_IMM t0, TEXT_ATTR_NORMAL, str_ev_sel_a6

    /* Backward selection: anchor=7, cur=1 -> [1, 7) + render with view_col=2 */
    mv      a0, s1
    TEST_CALL ed_view_sel_clear
    mv      a0, s1
    li      a1, 7
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_sel_begin
    mv      a0, s1
    li      a1, 1
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_sel_range
    TEST_ASSERT_EQ_IMM a0, 1, str_ev_sel_bwd_has
    TEST_ASSERT_EQ_IMM a1, 1, str_ev_sel_bwd_s
    TEST_ASSERT_EQ_IMM a2, 7, str_ev_sel_bwd_e

    /* Render L0 ("alpha\n") with backward sel [1, 7) and view_col = 2:
     * visible cols 0..2 are 'p','h','a' (offsets 2,3,4), col 3 is '\n' (offset 5) -> REVERSE;
     * col 4 (past '\n') -> NORMAL. */
    li      t0, 2
    sw      t0, ED_VIEW_OFF_VIEW_COL(s1)
    mv      a0, s1
    li      a1, 0
    mv      a2, s2
    la      a3, ed_ut_attr
    TEST_CALL ed_view_render_row_sel
    TEST_ASSERT_EQ_IMM a0, 6, str_ev_sel_hs_next
    TEST_ASSERT_EQ_IMM a1, 1, str_ev_sel_hs_has
    lbu     t0, 0(s2)
    TEST_ASSERT_EQ_IMM t0, 'p', str_ev_sel_hs_g0
    lbu     t0, 2(s2)
    TEST_ASSERT_EQ_IMM t0, 'a', str_ev_sel_hs_g2
    la      t1, ed_ut_attr
    lbu     t0, 0(t1)
    TEST_ASSERT_EQ_IMM t0, TEXT_ATTR_REVERSE, str_ev_sel_hs_a0
    lbu     t0, 3(t1)
    TEST_ASSERT_EQ_IMM t0, TEXT_ATTR_REVERSE, str_ev_sel_hs_a3
    lbu     t0, 4(t1)
    TEST_ASSERT_EQ_IMM t0, TEXT_ATTR_NORMAL, str_ev_sel_hs_a4
    sw      zero, ED_VIEW_OFF_VIEW_COL(s1)

    /* Clear selection -> all attrs TEXT_ATTR_NORMAL */
    mv      a0, s1
    TEST_CALL ed_view_sel_clear
    mv      a0, s1
    li      a1, 0
    mv      a2, s2
    la      a3, ed_ut_attr
    TEST_CALL ed_view_render_row_sel
    la      t1, ed_ut_attr
    lbu     t0, 2(t1)
    TEST_ASSERT_EQ_IMM t0, TEXT_ATTR_NORMAL, str_ev_sel_clr_a2

    /* ------------------------------------------------------------------------
     * 9. ed_find_forward & ed_find_backward (CI, CS, cross-gap, EOF, empty)
     *    Doc: "alpha\nb\ncharlie\n" (gap is at offset 7; "charlie" at 8..15)
     * ------------------------------------------------------------------------ */
    /* Case-insensitive forward: "HARL" matches "harl" at 9 */
    mv      a0, s0
    li      a1, 0
    la      a2, str_ev_pat_harl
    li      a3, 4
    li      a4, 1                           /* case-insensitive */
    TEST_CALL ed_find_forward
    TEST_ASSERT_EQ_IMM a0, 9, str_ev_ff_ci

    /* Case-sensitive forward: "HARL" not found */
    mv      a0, s0
    li      a1, 0
    la      a2, str_ev_pat_harl
    li      a3, 4
    li      a4, 0                           /* case-sensitive */
    TEST_CALL ed_find_forward
    TEST_ASSERT_EQ_IMM a0, ERR_EMPTY, str_ev_ff_cs_miss

    /* Cross-gap forward: "b\nch" spans gap at offset 7 -> matches at 6 */
    mv      a0, s0
    li      a1, 0
    la      a2, str_ev_pat_gap
    li      a3, 4
    li      a4, 0
    TEST_CALL ed_find_forward
    TEST_ASSERT_EQ_IMM a0, 6, str_ev_ff_gap

    /* Backward search: "A" (CI) from max_pos=15 finds 'a' in "charlie" at 10,
     * then from max_pos=9 finds 'a' at 4, then from max_pos=3 finds 'a' at 0 */
    mv      a0, s0
    li      a1, 15
    la      a2, str_ev_pat_a
    li      a3, 1
    li      a4, 1
    TEST_CALL ed_find_backward
    TEST_ASSERT_EQ_IMM a0, 10, str_ev_fb_10

    mv      a0, s0
    li      a1, 9
    la      a2, str_ev_pat_a
    li      a3, 1
    li      a4, 1
    TEST_CALL ed_find_backward
    TEST_ASSERT_EQ_IMM a0, 4, str_ev_fb_4

    mv      a0, s0
    li      a1, 3
    la      a2, str_ev_pat_a
    li      a3, 1
    li      a4, 1
    TEST_CALL ed_find_backward
    TEST_ASSERT_EQ_IMM a0, 0, str_ev_fb_0

    /* Cross-gap backward: "b\nch" from max_pos=15 -> matches at 6 */
    mv      a0, s0
    li      a1, 15
    la      a2, str_ev_pat_gap
    li      a3, 4
    li      a4, 0
    TEST_CALL ed_find_backward
    TEST_ASSERT_EQ_IMM a0, 6, str_ev_fb_gap

    /* Empty pattern -> ERR_INVALID_ARG; backward miss & invalid arg */
    mv      a0, s0
    li      a1, 0
    la      a2, str_ev_pat_a
    li      a3, 0
    li      a4, 1
    TEST_CALL ed_find_forward
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_ev_ff_inv

    mv      a0, s0
    li      a1, 15
    la      a2, str_ev_pat_harl
    li      a3, 4
    li      a4, 0                           /* case-sensitive miss */
    TEST_CALL ed_find_backward
    TEST_ASSERT_EQ_IMM a0, ERR_EMPTY, str_ev_fb_miss

    mv      a0, s0
    li      a1, 15
    la      a2, str_ev_pat_a
    li      a3, 0
    li      a4, 1
    TEST_CALL ed_find_backward
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_ev_fb_inv

    /* ------------------------------------------------------------------------
     * 10. ed_view_restore: validation, snapping, clamping, selection clear
     * ------------------------------------------------------------------------ */
    li      a0, 0
    li      a1, 0
    li      a2, 0
    li      a3, 0
    TEST_CALL ed_view_restore
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_ev_rst_null

    /* doc1 = "alpha\nb\ncharlie\n" (16 bytes: L0=0..5, L1=6..7, L2=8..15, L3=16)
     * Anchor a selection first to verify restore clears it. */
    mv      a0, s1
    li      a1, 2
    TEST_CALL ed_view_set_cursor
    mv      a0, s1
    TEST_CALL ed_view_sel_begin

    /* Restore cur_pos=11 ('r' on L2, col 3), mid-line top_pos=7 (snaps to L1=6), view_col=2 */
    mv      a0, s1
    li      a1, 11
    li      a2, 7
    li      a3, 2
    TEST_CALL ed_view_restore
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_rst_ok
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 11, str_ev_rst_cur
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 6, str_ev_rst_top_snap
    lw      t0, ED_VIEW_OFF_VIEW_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 2, str_ev_rst_vcol
    lw      t0, ED_VIEW_OFF_DESIRED_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 3, str_ev_rst_dcol
    lw      t0, ED_VIEW_OFF_SEL_ANCHOR(s1)
    TEST_ASSERT_EQ_IMM t0, ED_SEL_NONE, str_ev_rst_sel_clr

    /* Clamping when saved offsets exceed doc_len (file shrank): cur=999, top=888, vcol=50 */
    mv      a0, s1
    li      a1, 999
    li      a2, 888
    li      a3, 50
    TEST_CALL ed_view_restore
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_rst_clamp_ok
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 16, str_ev_rst_clamp_cur
    mv      a0, s1
    TEST_CALL ed_view_cursor_screen
    TEST_ASSERT_EQ_IMM a0, 1, str_ev_rst_clamp_vis

    /* Empty document restore clamps to (0, 0) and stays visible */
    mv      a0, s0
    la      a1, ed_ut_text_mem
    li      a2, ED_UT_TEXT_CAP
    la      a3, ed_ut_hist_mem
    li      a4, ED_UT_HIST_CAP
    call    tbuf_init
    mv      a0, s1
    li      a1, 100
    li      a2, 50
    li      a3, 10
    TEST_CALL ed_view_restore
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_ev_rst_empty_ok
    lw      t0, ED_VIEW_OFF_CUR_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_rst_empty_cur
    lw      t0, ED_VIEW_OFF_TOP_POS(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_rst_empty_top
    lw      t0, ED_VIEW_OFF_VIEW_COL(s1)
    TEST_ASSERT_EQ_IMM t0, 0, str_ev_rst_empty_vcol

    /* Verify output & attr buffer canaries untouched */
    la      a0, ed_ut_attr
    li      a1, ED_UT_OUT_CAP
    la      a2, str_ev_canary_attr
    call    test_canary_check
    mv      a0, s2
    li      a1, ED_UT_OUT_CAP
    la      a2, str_ev_canary_out
    call    test_canary_check

    la      a0, str_ev_pass
    call    test_pass

    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_ed_view_unit, . - test_ed_view_unit


/* ============================================================================
 * Read-Only Test Data & Labels
 * ============================================================================ */
.section .rodata

str_ev_doc1:
    .ascii  "alpha\nb\ncharlie\n"           /* 16 bytes */
str_ev_doc2:
    .ascii  "0123456789\nL1\nL2\nL3\nL4\nL5" /* 25 bytes */
str_ev_glyphs:
    .byte   'A', '\t', 'B', '\r', 0x01, 0x7F, '\n', 'N', 'e', 'x', 't'

str_ev_pass:         .asciz "Tier 1 (ed/ed_view): lines, nav, scroll, render, canaries"
str_ev_tbuf_init:    .asciz "ed_view: tbuf_init"
str_ev_init_null_v:  .asciz "ed_view: init null view"
str_ev_init_null_tb: .asciz "ed_view: init null tbuf"
str_ev_init_zero_r:  .asciz "ed_view: init zero rows"
str_ev_init_zero_c:  .asciz "ed_view: init zero cols"
str_ev_init_ok:      .asciz "ed_view: init ok"
str_ev_init_tbuf:    .asciz "ed_view: init tbuf"
str_ev_init_rows:    .asciz "ed_view: init rows"
str_ev_init_cols:    .asciz "ed_view: init cols"
str_ev_init_cur:     .asciz "ed_view: init cur==0"
str_ev_init_top:     .asciz "ed_view: init top==0"
str_ev_init_vcol:    .asciz "ed_view: init vcol==0"
str_ev_init_dcol:    .asciz "ed_view: init dcol==0"
str_ev_init_sel:     .asciz "ed_view: init sel==0"
str_ev_cs_right:     .asciz "ed_view: cs right of view"
str_ev_cs_below:     .asciz "ed_view: cs below view"
str_ev_ev_scroll_up: .asciz "ed_view: ensure_vis scroll up"
str_ev_ev_san_mid:   .asciz "ed_view: sanitize mid-line top"
str_ev_sel_r0_has:   .asciz "ed_view: sel r0 has_next"
str_ev_sel_g0:       .asciz "ed_view: sel glyph[0]"
str_ev_sel_g4:       .asciz "ed_view: sel glyph[4]"
str_ev_sel_g5:       .asciz "ed_view: sel glyph[5]"
str_ev_sel_hs_next:  .asciz "ed_view: sel hscroll next"
str_ev_sel_hs_has:   .asciz "ed_view: sel hscroll has"
str_ev_sel_hs_g0:    .asciz "ed_view: sel hscroll g0"
str_ev_sel_hs_g2:    .asciz "ed_view: sel hscroll g2"
str_ev_sel_hs_a0:    .asciz "ed_view: sel hscroll a0"
str_ev_sel_hs_a3:    .asciz "ed_view: sel hscroll a3"
str_ev_sel_hs_a4:    .asciz "ed_view: sel hscroll a4"
str_ev_fb_miss:      .asciz "ed_view: find_bwd miss"
str_ev_fb_inv:       .asciz "ed_view: find_bwd invalid"
str_ev_empty_ls:     .asciz "ed_view: empty line_start"
str_ev_empty_ls_oob: .asciz "ed_view: empty line_start oob"
str_ev_empty_le:     .asciz "ed_view: empty line_end"
str_ev_empty_le_nl:  .asciz "ed_view: empty line_end has_nl"
str_ev_empty_del_s:  .asciz "ed_view: empty del start"
str_ev_empty_del_l:  .asciz "ed_view: empty del len"
str_ev_empty_ml:     .asciz "ed_view: empty move_left"
str_ev_empty_mr:     .asciz "ed_view: empty move_right"
str_ev_empty_cur:    .asciz "ed_view: empty cur_pos"
str_ev_empty_vis:    .asciz "ed_view: empty cursor vis"
str_ev_empty_row:    .asciz "ed_view: empty cursor row"
str_ev_empty_col:    .asciz "ed_view: empty cursor col"
str_ev_empty_rr_next:.asciz "ed_view: empty render next"
str_ev_empty_rr_has: .asciz "ed_view: empty render has_next"
str_ev_empty_rr_b0:  .asciz "ed_view: empty render b0"
str_ev_empty_rr_b7:  .asciz "ed_view: empty render b7"
str_ev_load1:        .asciz "ed_view: load doc1"
str_ev_gap_ins:      .asciz "ed_view: gap ins"
str_ev_gap_del:      .asciz "ed_view: gap del"
str_ev_d1_ls0:       .asciz "ed_view: d1 ls0"
str_ev_d1_ls0_nl:    .asciz "ed_view: d1 ls0 on nl"
str_ev_d1_ls2:       .asciz "ed_view: d1 ls2"
str_ev_d1_le2:       .asciz "ed_view: d1 le2"
str_ev_d1_le2_nl:    .asciz "ed_view: d1 le2 has_nl"
str_ev_d1_ls3:       .asciz "ed_view: d1 ls3 trailing"
str_ev_d1_le3:       .asciz "ed_view: d1 le3 trailing"
str_ev_d1_le3_nl:    .asciz "ed_view: d1 le3 has_nl"
str_ev_d1_del2_s:    .asciz "ed_view: d1 del2 start"
str_ev_d1_del2_l:    .asciz "ed_view: d1 del2 len"
str_ev_d1_del3_s:    .asciz "ed_view: d1 del3 start"
str_ev_d1_del3_l:    .asciz "ed_view: d1 del3 len"
str_ev_sc4:          .asciz "ed_view: set_cursor 4"
str_ev_dcol4:        .asciz "ed_view: desired_col 4"
str_ev_dn1:          .asciz "ed_view: move_lines +1"
str_ev_dn1_cur:      .asciz "ed_view: dn1 cur_pos"
str_ev_dn1_dc:       .asciz "ed_view: dn1 desired_col"
str_ev_dn2_cur:      .asciz "ed_view: dn2 cur_pos"
str_ev_dn3_cur:      .asciz "ed_view: dn3 cur_pos"
str_ev_dn4_cur:      .asciz "ed_view: dn4 clamp"
str_ev_up100_cur:    .asciz "ed_view: up100 clamp"
str_ev_end0:         .asciz "ed_view: move_end"
str_ev_right_nl:     .asciz "ed_view: right across nl"
str_ev_right_dc:     .asciz "ed_view: right dc"
str_ev_left_nl:      .asciz "ed_view: left across nl"
str_ev_left_dc:      .asciz "ed_view: left dc"
str_ev_home0:        .asciz "ed_view: move_home"
str_ev_d2_del_s:     .asciz "ed_view: d2 del last start"
str_ev_d2_del_l:     .asciz "ed_view: d2 del last len"
str_ev_scr_dn2:      .asciz "ed_view: scroll_lines +2"
str_ev_scr_cur0:     .asciz "ed_view: scroll keeps cur_pos"
str_ev_scr_off_above:.asciz "ed_view: cursor off-screen above"
str_ev_scr_dn_max:   .asciz "ed_view: scroll_lines clamp max"
str_ev_scr_up_min:   .asciz "ed_view: scroll_lines clamp min"
str_ev_scol_r6:      .asciz "ed_view: scroll_cols +6"
str_ev_scol_off_left:.asciz "ed_view: cursor off-screen left"
str_ev_scol_clamp0:  .asciz "ed_view: scroll_cols clamp 0"
str_ev_ev_vcol3:     .asciz "ed_view: ensure_visible vcol 3"
str_ev_ev_vis1:      .asciz "ed_view: ensure_visible vis"
str_ev_ev_row0:      .asciz "ed_view: ensure_visible row 0"
str_ev_ev_col4:      .asciz "ed_view: ensure_visible col 4"
str_ev_ev_vcol1:     .asciz "ed_view: ensure_visible vcol 1"
str_ev_ev_top_l3:    .asciz "ed_view: ensure_visible top L3"
str_ev_ev_l5_vis:    .asciz "ed_view: ensure_visible L5 vis"
str_ev_ev_l5_row:    .asciz "ed_view: ensure_visible L5 row 2"
str_ev_ev_l5_col:    .asciz "ed_view: ensure_visible L5 col 0"
str_ev_ev_san_top:   .asciz "ed_view: ensure_visible sanitize top"
str_ev_rr_next:      .asciz "ed_view: render next"
str_ev_rr_has:       .asciz "ed_view: render has_next"
str_ev_rr_g0:        .asciz "ed_view: render g0"
str_ev_rr_g1:        .asciz "ed_view: render g1 TAB"
str_ev_rr_g2:        .asciz "ed_view: render g2"
str_ev_rr_g3:        .asciz "ed_view: render g3 CR"
str_ev_rr_g4:        .asciz "ed_view: render g4 0x01"
str_ev_rr_g5:        .asciz "ed_view: render g5 0x7F"
str_ev_rr_g6:        .asciz "ed_view: render g6 pad"
str_ev_rr_g7:        .asciz "ed_view: render g7 pad"
str_ev_rr_hs0:       .asciz "ed_view: render hs2 b0"
str_ev_rr_hs1:       .asciz "ed_view: render hs2 b1"
str_ev_rr_hs3:       .asciz "ed_view: render hs2 b3"
str_ev_rr_past0:     .asciz "ed_view: render past EOL"
str_ev_rr_null_next: .asciz "ed_view: render null next"
str_ev_rr_null_has:  .asciz "ed_view: render null has_next"
str_ev_canary_out:   .asciz "ed_view: out buffer canaries"
str_ev_lo1:          .asciz "ed_view: line_offset 1"
str_ev_lo2:          .asciz "ed_view: line_offset 2"
str_ev_lo3:          .asciz "ed_view: line_offset 3"
str_ev_lo4:          .asciz "ed_view: line_offset 4"
str_ev_lo99:         .asciz "ed_view: line_offset clamp 99"
str_ev_plc0_l:       .asciz "ed_view: pos_to_lc 0 line"
str_ev_plc0_c:       .asciz "ed_view: pos_to_lc 0 col"
str_ev_plc11_l:      .asciz "ed_view: pos_to_lc 11 line"
str_ev_plc11_c:      .asciz "ed_view: pos_to_lc 11 col"
str_ev_plc16_l:      .asciz "ed_view: pos_to_lc 16 line"
str_ev_plc16_c:      .asciz "ed_view: pos_to_lc 16 col"
str_ev_plc_oob:      .asciz "ed_view: pos_to_lc oob"
str_ev_sel_none:     .asciz "ed_view: sel none"
str_ev_sel_zero:     .asciz "ed_view: sel zero-width"
str_ev_sel_fwd_has:  .asciz "ed_view: sel fwd has"
str_ev_sel_fwd_s:    .asciz "ed_view: sel fwd start"
str_ev_sel_fwd_e:    .asciz "ed_view: sel fwd end"
str_ev_sel_r0_next:  .asciz "ed_view: sel r0 next"
str_ev_sel_a1:       .asciz "ed_view: sel attr[1]=0"
str_ev_sel_a2:       .asciz "ed_view: sel attr[2]=1"
str_ev_sel_a5_nl:    .asciz "ed_view: sel attr[5]=1 (nl)"
str_ev_sel_a6:       .asciz "ed_view: sel attr[6]=0"
str_ev_sel_bwd_has:  .asciz "ed_view: sel bwd has"
str_ev_sel_bwd_s:    .asciz "ed_view: sel bwd start"
str_ev_sel_bwd_e:    .asciz "ed_view: sel bwd end"
str_ev_sel_clr_a2:   .asciz "ed_view: sel clear attr"
str_ev_canary_attr:  .asciz "ed_view: attr buffer canaries"
str_ev_pat_harl:     .ascii "HARL"
str_ev_pat_gap:      .ascii "b\nch"
str_ev_pat_a:        .ascii "A"
str_ev_ff_ci:        .asciz "ed_view: find_fwd CI"
str_ev_ff_cs_miss:   .asciz "ed_view: find_fwd CS miss"
str_ev_ff_gap:       .asciz "ed_view: find_fwd cross-gap"
str_ev_fb_10:        .asciz "ed_view: find_bwd 10"
str_ev_fb_4:         .asciz "ed_view: find_bwd 4"
str_ev_fb_0:         .asciz "ed_view: find_bwd 0"
str_ev_fb_gap:       .asciz "ed_view: find_bwd cross-gap"
str_ev_ff_inv:       .asciz "ed_view: find_fwd len=0"
str_ev_rst_null:     .asciz "ed_view: restore null"
str_ev_rst_ok:       .asciz "ed_view: restore ok"
str_ev_rst_cur:      .asciz "ed_view: restore cur"
str_ev_rst_top_snap: .asciz "ed_view: restore top snap"
str_ev_rst_vcol:     .asciz "ed_view: restore vcol"
str_ev_rst_dcol:     .asciz "ed_view: restore dcol"
str_ev_rst_sel_clr:  .asciz "ed_view: restore sel clear"
str_ev_rst_clamp_ok: .asciz "ed_view: restore clamp ok"
str_ev_rst_clamp_cur:.asciz "ed_view: restore clamp cur"
str_ev_rst_clamp_vis:.asciz "ed_view: restore clamp vis"
str_ev_rst_empty_ok: .asciz "ed_view: restore empty ok"
str_ev_rst_empty_cur:.asciz "ed_view: restore empty cur"
str_ev_rst_empty_top:.asciz "ed_view: restore empty top"
str_ev_rst_empty_vcol:.asciz "ed_view: restore empty vcol"


/* ============================================================================
 * BSS Scratch Buffers
 * ============================================================================ */
.section .bss
.balign 4
ed_ut_tbuf:
    .space  TBUF_SIZE
.balign 4
ed_ut_view:
    .space  ED_VIEW_SIZE
.balign 4
ed_ut_text_mem:
    .space  ED_UT_TEXT_CAP
.balign 4
ed_ut_hist_mem:
    .space  ED_UT_HIST_CAP

TEST_GUARDED_BUF ed_ut_out, ED_UT_OUT_CAP
TEST_GUARDED_BUF ed_ut_attr, ED_UT_OUT_CAP
