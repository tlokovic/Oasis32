/*
 * ============================================================================
 * Oasis32 `page` Layout & Status-Bar Core — Tier 1 Pure RAM-Only Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production binaries).
 * Tests `page_render_row`, `page_prev_row`, and `page_format_status` via
 * `TEST_CALL` (ILP32 `sp` + `s0`-`s11` enforcement) and `TEST_GUARDED_BUF`.
 * ============================================================================
 */

#include "page_layout.h"
#include "test_harness.h"

.section .text

.global test_page_layout_unit
.type   test_page_layout_unit, @function
test_page_layout_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)

    la      s0, pl_ut_out80
    mv      a0, s0
    li      a1, PAGE_COLS
    call    test_canary_init

    la      s1, pl_ut_text
    mv      a0, s1
    li      a1, 160
    call    test_canary_init

    /* ------------------------------------------------------------------------
     * 1. Empty buffer (buf_len = 0) -> returns 0, space-fills 80 bytes
     * ------------------------------------------------------------------------ */
    mv      a0, s1
    li      a1, 0
    li      a2, 0
    li      a3, PAGE_MODE_TRUNCATE
    li      a4, 0
    mv      a5, s0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 0, str_pl_empty_ret
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_empty_b0
    lbu     t0, 79(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_empty_b79

    /* ------------------------------------------------------------------------
     * 2. Truncate mode + glyph mapping: "A\tB\r\x01\x7F\nNext" (len 11)
     * ------------------------------------------------------------------------ */
    la      a0, str_pl_glyphs
    li      a1, 11
    li      a2, 0
    li      a3, PAGE_MODE_TRUNCATE
    li      a4, 0
    mv      a5, s0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 7, str_pl_glyph_next
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, 'A', str_pl_glyph_0
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, PAGE_GLYPH_TAB, str_pl_glyph_1
    lbu     t0, 2(s0)
    TEST_ASSERT_EQ_IMM t0, 'B', str_pl_glyph_2
    lbu     t0, 3(s0)
    TEST_ASSERT_EQ_IMM t0, PAGE_GLYPH_CR, str_pl_glyph_3
    lbu     t0, 4(s0)
    TEST_ASSERT_EQ_IMM t0, PAGE_GLYPH_NONPRINT, str_pl_glyph_4
    lbu     t0, 5(s0)
    TEST_ASSERT_EQ_IMM t0, PAGE_GLYPH_NONPRINT, str_pl_glyph_5
    lbu     t0, 6(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_glyph_6

    /* ------------------------------------------------------------------------
     * 3. Truncate mode + hscroll = 2 and hscroll = 100 (past EOL)
     * ------------------------------------------------------------------------ */
    la      a0, str_pl_abcdef
    li      a1, 7
    li      a2, 0
    li      a3, PAGE_MODE_TRUNCATE
    li      a4, 2
    mv      a5, s0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 7, str_pl_hs2_next
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, 'c', str_pl_hs2_b0
    lbu     t0, 3(s0)
    TEST_ASSERT_EQ_IMM t0, 'f', str_pl_hs2_b3
    lbu     t0, 4(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_hs2_b4

    la      a0, str_pl_abcdef
    li      a1, 7
    li      a2, 0
    li      a3, PAGE_MODE_TRUNCATE
    li      a4, 100
    mv      a5, s0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 7, str_pl_hs100_next
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_hs100_b0

    /* ------------------------------------------------------------------------
     * 4. Hard wrap (--wrap): exact 80 'A's + '\n' + 'Z' (len 82)
     *    Must consume '\n' at col 80 (next = 81) so no blank row appears!
     * ------------------------------------------------------------------------ */
    li      t0, 0
    li      t1, 80
    li      t2, 'A'
.Lpl_fill_80a:
    bgeu    t0, t1, .Lpl_fill_80a_done
    add     t3, s1, t0
    sb      t2, 0(t3)
    addi    t0, t0, 1
    j       .Lpl_fill_80a
.Lpl_fill_80a_done:
    li      t2, '\n'
    sb      t2, 80(s1)
    li      t2, 'Z'
    sb      t2, 81(s1)

    mv      a0, s1
    li      a1, 82
    li      a2, 0
    li      a3, PAGE_MODE_WRAP
    li      a4, 0
    mv      a5, s0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 81, str_pl_wrap80_next
    lbu     t0, 79(s0)
    TEST_ASSERT_EQ_IMM t0, 'A', str_pl_wrap80_b79

    mv      a0, s1
    li      a1, 82
    li      a2, 81
    li      a3, PAGE_MODE_WRAP
    li      a4, 0
    mv      a5, s0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 82, str_pl_wrap80_r2_next
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, 'Z', str_pl_wrap80_r2_b0

    /* ------------------------------------------------------------------------
     * 5. Hard wrap (--wrap): 100 'A's + '\n' + 'Z' (len 102) + page_prev_row
     * ------------------------------------------------------------------------ */
    li      t0, 80
    li      t1, 100
    li      t2, 'A'
.Lpl_fill_100a:
    bgeu    t0, t1, .Lpl_fill_100a_done
    add     t3, s1, t0
    sb      t2, 0(t3)
    addi    t0, t0, 1
    j       .Lpl_fill_100a
.Lpl_fill_100a_done:
    li      t2, '\n'
    sb      t2, 100(s1)
    li      t2, 'Z'
    sb      t2, 101(s1)

    /* Break-only (out_row80 = NULL) */
    mv      a0, s1
    li      a1, 102
    li      a2, 0
    li      a3, PAGE_MODE_WRAP
    li      a4, 0
    li      a5, 0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 80, str_pl_wrap100_r0

    mv      a0, s1
    li      a1, 102
    li      a2, 80
    li      a3, PAGE_MODE_WRAP
    li      a4, 0
    li      a5, 0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 101, str_pl_wrap100_r1

    /* Backward: prev(101) == 80, prev(80) == 0, prev(0) == 0 */
    mv      a0, s1
    li      a1, 102
    li      a2, 101
    li      a3, PAGE_MODE_WRAP
    TEST_CALL page_prev_row
    TEST_ASSERT_EQ_IMM a0, 80, str_pl_prev_wrap_101

    mv      a0, s1
    li      a1, 102
    li      a2, 80
    li      a3, PAGE_MODE_WRAP
    TEST_CALL page_prev_row
    TEST_ASSERT_EQ_IMM a0, 0, str_pl_prev_wrap_80

    mv      a0, s1
    li      a1, 102
    li      a2, 0
    li      a3, PAGE_MODE_WRAP
    TEST_CALL page_prev_row
    TEST_ASSERT_EQ_IMM a0, 0, str_pl_prev_zero

    /* ------------------------------------------------------------------------
     * 6. Word wrap (--wordwrap):
     *    6a) 75 'a's + ' ' (col 75) + "hello world\nZ" (len 89)
     *        Row 0 breaks after col 75 -> next = 76; Row 1 -> next = 88.
     *        prev(88) == 76, prev(76) == 0.
     * ------------------------------------------------------------------------ */
    li      t0, 0
    li      t1, 75
    li      t2, 'a'
.Lpl_fill_75a:
    bgeu    t0, t1, .Lpl_fill_75a_done
    add     t3, s1, t0
    sb      t2, 0(t3)
    addi    t0, t0, 1
    j       .Lpl_fill_75a
.Lpl_fill_75a_done:
    li      t2, ' '
    sb      t2, 75(s1)
    la      t4, str_pl_hello_world_z        /* "hello world\nZ" (13 bytes) */
    li      t0, 0
    li      t1, 13
.Lpl_cp_hw:
    bgeu    t0, t1, .Lpl_cp_hw_done
    add     t3, t4, t0
    lbu     t2, 0(t3)
    addi    t3, s1, 76
    add     t3, t3, t0
    sb      t2, 0(t3)
    addi    t0, t0, 1
    j       .Lpl_cp_hw
.Lpl_cp_hw_done:

    mv      a0, s1
    li      a1, 89
    li      a2, 0
    li      a3, PAGE_MODE_WORDWRAP
    li      a4, 0
    mv      a5, s0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 76, str_pl_ww_r0_next
    lbu     t0, 74(s0)
    TEST_ASSERT_EQ_IMM t0, 'a', str_pl_ww_r0_b74
    lbu     t0, 75(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_ww_r0_b75

    mv      a0, s1
    li      a1, 89
    li      a2, 76
    li      a3, PAGE_MODE_WORDWRAP
    li      a4, 0
    mv      a5, s0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 88, str_pl_ww_r1_next
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, 'h', str_pl_ww_r1_b0

    mv      a0, s1
    li      a1, 89
    li      a2, 88
    li      a3, PAGE_MODE_WORDWRAP
    TEST_CALL page_prev_row
    TEST_ASSERT_EQ_IMM a0, 76, str_pl_prev_ww_88

    mv      a0, s1
    li      a1, 89
    li      a2, 76
    li      a3, PAGE_MODE_WORDWRAP
    TEST_CALL page_prev_row
    TEST_ASSERT_EQ_IMM a0, 0, str_pl_prev_ww_76

    /*    6b) Exact 80-char word + ' ' + "tail" (len 85): consumes col-80 space */
    li      t0, 0
    li      t1, 80
    li      t2, 'x'
.Lpl_fill_80x:
    bgeu    t0, t1, .Lpl_fill_80x_done
    add     t3, s1, t0
    sb      t2, 0(t3)
    addi    t0, t0, 1
    j       .Lpl_fill_80x
.Lpl_fill_80x_done:
    li      t2, ' '
    sb      t2, 80(s1)
    li      t2, 't'
    sb      t2, 81(s1)
    li      t2, 'a'
    sb      t2, 82(s1)
    li      t2, 'i'
    sb      t2, 83(s1)
    li      t2, 'l'
    sb      t2, 84(s1)

    mv      a0, s1
    li      a1, 85
    li      a2, 0
    li      a3, PAGE_MODE_WORDWRAP
    li      a4, 0
    li      a5, 0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 81, str_pl_ww_sp80

    /*    6c) 90-char unbroken word -> hard-wrap fallback at 80 */
    li      t0, 80
    li      t1, 90
    li      t2, 'w'
.Lpl_fill_90w:
    bgeu    t0, t1, .Lpl_fill_90w_done
    add     t3, s1, t0
    sb      t2, 0(t3)
    addi    t0, t0, 1
    j       .Lpl_fill_90w
.Lpl_fill_90w_done:

    mv      a0, s1
    li      a1, 90
    li      a2, 0
    li      a3, PAGE_MODE_WORDWRAP
    li      a4, 0
    li      a5, 0
    TEST_CALL page_render_row
    TEST_ASSERT_EQ_IMM a0, 80, str_pl_ww_hard

    /* ------------------------------------------------------------------------
     * 7. page_prev_row on consecutive empty lines: "a\n\nb" (len 4)
     * ------------------------------------------------------------------------ */
    la      a0, str_pl_empty_lines
    li      a1, 4
    li      a2, 3
    li      a3, PAGE_MODE_TRUNCATE
    TEST_CALL page_prev_row
    TEST_ASSERT_EQ_IMM a0, 2, str_pl_prev_el_3

    la      a0, str_pl_empty_lines
    li      a1, 4
    li      a2, 2
    li      a3, PAGE_MODE_TRUNCATE
    TEST_CALL page_prev_row
    TEST_ASSERT_EQ_IMM a0, 0, str_pl_prev_el_2

    /* ------------------------------------------------------------------------
     * 8. page_format_status:
     *    8a) 0-byte file -> "0 of 0, 100%"
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, str_pl_fname_short
    li      a2, 0
    li      a3, 0
    TEST_CALL page_format_status
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_st0_lead
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, 'r', str_pl_st0_fn0
    /* "0 of 0, 100%" (12 bytes) sits at cols 67..78; col 79 = ' ' */
    lbu     t0, 67(s0)
    TEST_ASSERT_EQ_IMM t0, '0', str_pl_st0_s0
    lbu     t0, 75(s0)
    TEST_ASSERT_EQ_IMM t0, '1', str_pl_st0_p1
    lbu     t0, 78(s0)
    TEST_ASSERT_EQ_IMM t0, '%', str_pl_st0_pct
    lbu     t0, 79(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_st0_trail

    /*    8b) Overflow-safe large file: 100,000,000 of 400,000,000 -> 25% */
    mv      a0, s0
    la      a1, str_pl_fname_short
    li      a2, 100000000
    li      a3, 400000000
    TEST_CALL page_format_status
    /* "100000000 of 400000000, 25%" = 27 bytes -> cols 52..78 */
    lbu     t0, 76(s0)
    TEST_ASSERT_EQ_IMM t0, '2', str_pl_stbig_p2
    lbu     t0, 77(s0)
    TEST_ASSERT_EQ_IMM t0, '5', str_pl_stbig_p5
    lbu     t0, 78(s0)
    TEST_ASSERT_EQ_IMM t0, '%', str_pl_stbig_pct

    /*    8c) Long filename -> left-truncated with "..." at cols 1..3 */
    mv      a0, s0
    la      a1, str_pl_fname_long
    li      a2, 500
    li      a3, 2000
    TEST_CALL page_format_status
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, '.', str_pl_stlong_d1
    lbu     t0, 2(s0)
    TEST_ASSERT_EQ_IMM t0, '.', str_pl_stlong_d2
    lbu     t0, 3(s0)
    TEST_ASSERT_EQ_IMM t0, '.', str_pl_stlong_d3
    /* "500 of 2000, 25%" = 16 bytes -> cols 63..78; max_name = 60 -> cols 1..60 */
    lbu     t0, 60(s0)
    TEST_ASSERT_EQ_IMM t0, 't', str_pl_stlong_end
    lbu     t0, 61(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_stlong_gap1
    lbu     t0, 62(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_pl_stlong_gap2

    /* Verify buffer canaries remained intact */
    mv      a0, s0
    li      a1, PAGE_COLS
    la      a2, str_pl_canary80
    call    test_canary_check

    mv      a0, s1
    li      a1, 160
    la      a2, str_pl_canary_txt
    call    test_canary_check

    la      a0, str_pl_pass
    call    test_pass

    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_page_layout_unit, . - test_page_layout_unit


/* ============================================================================
 * .rodata — Test Fixtures & Labels
 * ============================================================================ */
.section .rodata

str_pl_glyphs:          .ascii  "A\tB\r\x01\x7F\nNext"
str_pl_abcdef:          .ascii  "abcdef\n"
str_pl_hello_world_z:   .ascii  "hello world\nZ"
str_pl_empty_lines:     .ascii  "a\n\nb"
str_pl_fname_short:     .asciz  "readme.txt"
str_pl_fname_long:      .asciz  "/very/deeply/nested/directory/structure/with/a/really/long/path/target_file.txt"

str_pl_empty_ret:       .asciz  "page_layout: empty ret"
str_pl_empty_b0:        .asciz  "page_layout: empty b0"
str_pl_empty_b79:       .asciz  "page_layout: empty b79"
str_pl_glyph_next:      .asciz  "page_layout: glyph next"
str_pl_glyph_0:         .asciz  "page_layout: glyph 0"
str_pl_glyph_1:         .asciz  "page_layout: glyph tab"
str_pl_glyph_2:         .asciz  "page_layout: glyph 2"
str_pl_glyph_3:         .asciz  "page_layout: glyph cr"
str_pl_glyph_4:         .asciz  "page_layout: glyph ctrl"
str_pl_glyph_5:         .asciz  "page_layout: glyph del"
str_pl_glyph_6:         .asciz  "page_layout: glyph pad"
str_pl_hs2_next:        .asciz  "page_layout: hscroll2 next"
str_pl_hs2_b0:          .asciz  "page_layout: hscroll2 b0"
str_pl_hs2_b3:          .asciz  "page_layout: hscroll2 b3"
str_pl_hs2_b4:          .asciz  "page_layout: hscroll2 b4"
str_pl_hs100_next:      .asciz  "page_layout: hscroll100 next"
str_pl_hs100_b0:        .asciz  "page_layout: hscroll100 b0"
str_pl_wrap80_next:     .asciz  "page_layout: wrap80 next"
str_pl_wrap80_b79:      .asciz  "page_layout: wrap80 b79"
str_pl_wrap80_r2_next:  .asciz  "page_layout: wrap80 r2 next"
str_pl_wrap80_r2_b0:    .asciz  "page_layout: wrap80 r2 b0"
str_pl_wrap100_r0:      .asciz  "page_layout: wrap100 r0"
str_pl_wrap100_r1:      .asciz  "page_layout: wrap100 r1"
str_pl_prev_wrap_101:   .asciz  "page_layout: prev wrap 101"
str_pl_prev_wrap_80:    .asciz  "page_layout: prev wrap 80"
str_pl_prev_zero:       .asciz  "page_layout: prev zero"
str_pl_ww_r0_next:      .asciz  "page_layout: ww r0 next"
str_pl_ww_r0_b74:       .asciz  "page_layout: ww r0 b74"
str_pl_ww_r0_b75:       .asciz  "page_layout: ww r0 b75"
str_pl_ww_r1_next:      .asciz  "page_layout: ww r1 next"
str_pl_ww_r1_b0:        .asciz  "page_layout: ww r1 b0"
str_pl_prev_ww_88:      .asciz  "page_layout: prev ww 88"
str_pl_prev_ww_76:      .asciz  "page_layout: prev ww 76"
str_pl_ww_sp80:         .asciz  "page_layout: ww sp80"
str_pl_ww_hard:         .asciz  "page_layout: ww hard"
str_pl_prev_el_3:       .asciz  "page_layout: prev empty 3"
str_pl_prev_el_2:       .asciz  "page_layout: prev empty 2"
str_pl_st0_lead:        .asciz  "page_layout: st0 lead"
str_pl_st0_fn0:         .asciz  "page_layout: st0 fn0"
str_pl_st0_s0:          .asciz  "page_layout: st0 s0"
str_pl_st0_p1:          .asciz  "page_layout: st0 p1"
str_pl_st0_pct:         .asciz  "page_layout: st0 pct"
str_pl_st0_trail:       .asciz  "page_layout: st0 trail"
str_pl_stbig_p2:        .asciz  "page_layout: stbig p2"
str_pl_stbig_p5:        .asciz  "page_layout: stbig p5"
str_pl_stbig_pct:       .asciz  "page_layout: stbig pct"
str_pl_stlong_d1:       .asciz  "page_layout: stlong d1"
str_pl_stlong_d2:       .asciz  "page_layout: stlong d2"
str_pl_stlong_d3:       .asciz  "page_layout: stlong d3"
str_pl_stlong_end:      .asciz  "page_layout: stlong end"
str_pl_stlong_gap1:     .asciz  "page_layout: stlong gap1"
str_pl_stlong_gap2:     .asciz  "page_layout: stlong gap2"
str_pl_canary80:        .asciz  "page_layout: canary out80"
str_pl_canary_txt:      .asciz  "page_layout: canary text"
str_pl_pass:            .asciz  "Tier 1 (page_layout): render, wrap, prev_row, status"


/* ============================================================================
 * .bss — Guarded Scratch Buffers
 * ============================================================================ */
.section .bss
    TEST_GUARDED_BUF pl_ut_out80, PAGE_COLS
    TEST_GUARDED_BUF pl_ut_text, 160
