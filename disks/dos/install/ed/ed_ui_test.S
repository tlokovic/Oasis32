/*
 * ============================================================================
 * Oasis32 `ed` UI State Machines & Formatters — Tier 1 RAM-Only Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production binaries).
 * Tests `ed_lctrl_feed`, `ed_cmd_*`, `ed_cmd_parse`, and `ed_format_status`
 * via `TEST_CALL` (ILP32 `sp` + `s0`-`s11`) and `TEST_GUARDED_BUF` canaries.
 * ============================================================================
 */

#include "abi/devices.h"
#include "abi/keycodes.h"
#include "ed_config.h"
#include "ed_ui.h"
#include "test_harness.h"

.section .text

.global test_ed_ui_unit
.type   test_ed_ui_unit, @function
test_ed_ui_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    la      s0, ed_ui_ut_out80
    mv      a0, s0
    li      a1, ED_UI_COLS
    call    test_canary_init

    la      s1, ed_ui_ut_cmd
    la      s2, ed_ui_ut_lctrl

    /* ------------------------------------------------------------------------
     * 1. Focus-toggle detector (`ed_focus_feed`) — adapts to ed_config.h
     * ------------------------------------------------------------------------ */
    sw      zero, ED_LCTRL_OFF_STATE(s2)
    sw      zero, ED_LCTRL_OFF_PENDING_EV(s2)

#if ED_MOD_FOCUS_TOGGLE == 0
    /* Non-modifier focus key: press -> TOGGLE, repeat/up -> NONE, other -> PASS */
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | ED_KEY_FOCUS_TOGGLE)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_TOGGLE, str_eu_tap_dn

    mv      a0, s2
    li      a1, (KEY_EVENT_REPEAT_BIT | KEY_EVENT_DOWN_BIT | ED_KEY_FOCUS_TOGGLE)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_NONE, str_eu_tap_up

    mv      a0, s2
    li      a1, ED_KEY_FOCUS_TOGGLE
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_NONE, str_eu_tap_up2

    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | KEY_D)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_PASS, str_eu_rctrl
#else
    /* 1a. Clean tap: focus down -> NONE, focus up -> TOGGLE */
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | ED_KEY_FOCUS_TOGGLE)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_NONE, str_eu_tap_dn

    mv      a0, s2
    li      a1, ED_KEY_FOCUS_TOGGLE
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_TOGGLE, str_eu_tap_up

    /* Second release without press -> NONE */
    mv      a0, s2
    li      a1, ED_KEY_FOCUS_TOGGLE
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_NONE, str_eu_tap_up2

    /* 1b. Multi-key rollover (focus down -> 'd' down -> 'l' down -> focus up):
     *     'd' immediately toggles + strips mod; 'l' strips mod; focus up -> NONE! */
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | ED_KEY_FOCUS_TOGGLE)
    TEST_CALL ed_focus_feed
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | KEY_D)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_TOGGLE_AND_EV, str_eu_roll_d_dn
    TEST_ASSERT_EQ_IMM a1, (KEY_EVENT_DOWN_BIT | KEY_D), str_eu_roll_d_ev
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | KEY_L)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_PASS, str_eu_roll_l_dn
    TEST_ASSERT_EQ_IMM a1, (KEY_EVENT_DOWN_BIT | KEY_L), str_eu_roll_l_ev
    mv      a0, s2
    li      a1, ED_KEY_FOCUS_TOGGLE
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_NONE, str_eu_roll_ctrl_up
    mv      a0, s2
    li      a1, KEY_D
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_PASS, str_eu_roll_d_up

    /* 1c. Enclosed chord (focus down -> UP down -> UP up -> focus up) */
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | ED_KEY_FOCUS_TOGGLE)
    TEST_CALL ed_focus_feed
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | KEY_UP)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_NONE, str_eu_chord_up_dn
    mv      a0, s2
    li      a1, ((ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | KEY_UP)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_PASS, str_eu_chord_up_up
    TEST_ASSERT_EQ_IMM a1, (KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | KEY_UP), str_eu_chord_up_ev
    mv      a0, s2
    li      a1, ED_KEY_FOCUS_TOGGLE
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_NONE, str_eu_chord_ctrl_up

    /* 1d. Held chord repeat */
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | ED_KEY_FOCUS_TOGGLE)
    TEST_CALL ed_focus_feed
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | KEY_DOWN)
    TEST_CALL ed_focus_feed
    mv      a0, s2
    li      a1, (KEY_EVENT_REPEAT_BIT | KEY_EVENT_DOWN_BIT | (ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT) | KEY_DOWN)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_PASS, str_eu_rep_pass
    mv      a0, s2
    li      a1, ED_KEY_FOCUS_TOGGLE
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_NONE, str_eu_rep_ctrl_up

    /* 1e. Shift held when focus key pressed -> does not arm */
    mv      a0, s2
    li      a1, (KEY_EVENT_DOWN_BIT | ((KEY_MOD_LSHIFT | ED_MOD_FOCUS_TOGGLE) << KEY_EVENT_MOD_SHIFT) | ED_KEY_FOCUS_TOGGLE)
    TEST_CALL ed_focus_feed
    mv      a0, s2
    li      a1, ((KEY_MOD_LSHIFT << KEY_EVENT_MOD_SHIFT) | ED_KEY_FOCUS_TOGGLE)
    TEST_CALL ed_focus_feed
    TEST_ASSERT_EQ_IMM a0, ED_LCTRL_ACT_NONE, str_eu_shift_ctrl
#endif

    /* ------------------------------------------------------------------------
     * 2. 1-row command-bar editor (`ed_cmd_*`)
     * ------------------------------------------------------------------------ */
    mv      a0, s1
    TEST_CALL ed_cmd_clear

    /* Insert 'g', '5' -> "g5", move cursor to 1, insert 'l', ' ' -> "gl 5" */
    mv      a0, s1
    li      a1, 'g'
    TEST_CALL ed_cmd_insert
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_ins1
    mv      a0, s1
    li      a1, '5'
    TEST_CALL ed_cmd_insert
    li      t0, 1
    sw      t0, ED_CMD_OFF_CUR(s1)
    mv      a0, s1
    li      a1, 'l'
    TEST_CALL ed_cmd_insert
    mv      a0, s1
    li      a1, ' '
    TEST_CALL ed_cmd_insert

    /* Backspace removes ' ' -> "gl5", delete removes '5' -> "gl" */
    mv      a0, s1
    TEST_CALL ed_cmd_backspace
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_bs
    mv      a0, s1
    TEST_CALL ed_cmd_delete
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_del
    lw      t0, ED_CMD_OFF_LEN(s1)
    TEST_ASSERT_EQ_IMM t0, 2, str_eu_len2

    /* Render into out80: "> gl   ..." and cursor col = 2 + 2 = 4 */
    mv      a0, s1
    mv      a1, s0
    TEST_CALL ed_cmd_render
    TEST_ASSERT_EQ_IMM a0, 4, str_eu_ren_col
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, '>', str_eu_ren_0
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_ren_1
    lbu     t0, 2(s0)
    TEST_ASSERT_EQ_IMM t0, 'g', str_eu_ren_2
    lbu     t0, 3(s0)
    TEST_ASSERT_EQ_IMM t0, 'l', str_eu_ren_3
    lbu     t0, 4(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_ren_4
    lbu     t0, 79(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_ren_79

    /* Fill to ED_CMD_MAX_LEN (77) and verify 78th insert returns 0 */
    mv      a0, s1
    TEST_CALL ed_cmd_clear
    li      t1, 0
.Leu_fill77:
    li      t2, ED_CMD_MAX_LEN
    bgeu    t1, t2, .Leu_fill77_done
    addi    sp, sp, -16
    sw      t1, 0(sp)
    mv      a0, s1
    li      a1, 'a'
    TEST_CALL ed_cmd_insert
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_fill_ok
    lw      t1, 0(sp)
    addi    sp, sp, 16
    addi    t1, t1, 1
    j       .Leu_fill77
.Leu_fill77_done:
    mv      a0, s1
    li      a1, 'b'
    TEST_CALL ed_cmd_insert
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_fill_full
    mv      a0, s1
    mv      a1, s0
    TEST_CALL ed_cmd_render
    TEST_ASSERT_EQ_IMM a0, 79, str_eu_fill_col79

    /* ------------------------------------------------------------------------
     * 3. Command parser (`ed_cmd_parse`)
     * ------------------------------------------------------------------------ */
    la      a0, str_cmd_empty
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_EMPTY, str_eu_p_empty

    la      a0, str_cmd_s
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_SAVE, str_eu_p_s

    la      a0, str_cmd_q
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_QUIT, str_eu_p_q

    la      a0, str_cmd_qq
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_QUIT_FORCE, str_eu_p_qq

    la      a0, str_cmd_dl
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_DEL_LINE, str_eu_p_dl

    la      a0, str_cmd_c
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_COPY, str_eu_p_c

    la      a0, str_cmd_x
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_CUT, str_eu_p_x

    la      a0, str_cmd_v
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_PASTE, str_eu_p_v

    la      a0, str_cmd_f_ci
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_FIND_CI, str_eu_p_f_ci
    lbu     t0, 0(a1)
    TEST_ASSERT_EQ_IMM t0, 'h', str_eu_p_f_c0

    la      a0, str_cmd_f_cs
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_FIND_CS, str_eu_p_f_cs
    lbu     t0, 0(a1)
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_p_f_sp

    la      a0, str_cmd_f_empty
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_BAD_ARG, str_eu_p_f_empty

    /* Test ed_fmt_find_msg (forward & backward) with poisoned buffer */
    la      a0, ed_ui_ut_fmsg
    li      a1, ED_FIND_MSG_BUF_SIZE
    call    test_canary_init
    la      t0, ed_ui_ut_fmsg
    li      t1, 0
    li      t2, ED_FIND_MSG_BUF_SIZE
    li      t3, 0xAA
.Leu_p_fm1:
    add     t4, t0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_p_fm1
    la      a0, ed_ui_ut_fmsg
    li      a1, 42
    li      a2, 0
    TEST_CALL ed_fmt_find_msg
    la      a0, ed_ui_ut_fmsg
    la      a1, str_exp_fm_fwd
    la      a2, str_eu_fm_fwd
    call    test_assert_streq

    la      t0, ed_ui_ut_fmsg
    li      t1, 0
    li      t2, ED_FIND_MSG_BUF_SIZE
    li      t3, 0xAA
.Leu_p_fm2:
    add     t4, t0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_p_fm2
    la      a0, ed_ui_ut_fmsg
    li      a1, 7
    li      a2, 1
    TEST_CALL ed_fmt_find_msg
    la      a0, ed_ui_ut_fmsg
    la      a1, str_exp_fm_bwd
    la      a2, str_eu_fm_bwd
    call    test_assert_streq
    la      a0, ed_ui_ut_fmsg
    li      a1, ED_FIND_MSG_BUF_SIZE
    la      a2, str_eu_fm_canary
    call    test_canary_check

    la      a0, str_cmd_gl55
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_GOTO_LINE, str_eu_p_gl55
    TEST_ASSERT_EQ_IMM a1, 55, str_eu_p_gl55_v

    la      a0, str_cmd_gl0
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_BAD_ARG, str_eu_p_gl0

    la      a0, str_cmd_gl_bad
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_BAD_ARG, str_eu_p_gl_bad

    la      a0, str_cmd_s_extra
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_BAD_ARG, str_eu_p_s_extra

    la      a0, str_cmd_unk
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_UNKNOWN, str_eu_p_unk

    /* ------------------------------------------------------------------------
     * 4. 80-byte status-bar formatter (`ed_format_status`) — poisoned buffer &
     *    semantic invariants (avoids freezing exact column spacing)
     * ------------------------------------------------------------------------ */
    /* 4A: Clean file (dirty == 0): all 80 cells written, no '*' anywhere */
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
.Leu_p_st0:
    add     t4, s0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_p_st0
    mv      a0, s0
    la      a1, str_fn_short
    li      a2, 0                           /* clean */
    li      a3, 12
    li      a4, 34
    li      a5, 0
    TEST_CALL ed_format_status
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
    li      t5, '*'
.Leu_chk_st0:
    add     t4, s0, t1
    lbu     t0, 0(t4)
    beq     t0, t3, .Leu_st0_poison
    beq     t0, t5, .Leu_st0_star
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_chk_st0
    j       .Leu_st0_ok
.Leu_st0_poison:
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_st_clean_poison
.Leu_st0_star:
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_st_clean_nostar
.Leu_st0_ok:

    /* 4B: Dirty file (dirty == 1): all 80 cells written, includes '*' */
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
.Leu_p_st1:
    add     t4, s0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_p_st1
    mv      a0, s0
    la      a1, str_fn_short
    li      a2, 1                           /* dirty */
    li      a3, 12
    li      a4, 34
    li      a5, 0                           /* no transient msg */
    TEST_CALL ed_format_status
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
    li      t5, '*'
    li      t6, 0                           /* found_star */
.Leu_chk_st1:
    add     t4, s0, t1
    lbu     t0, 0(t4)
    beq     t0, t3, .Leu_st1_poison
    bne     t0, t5, 1f
    li      t6, 1
1:
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_chk_st1
    j       .Leu_st1_done
.Leu_st1_poison:
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_st_dirty_poison
.Leu_st1_done:
    TEST_ASSERT_EQ_IMM t6, 1, str_eu_st_star

    /* 4C: Long filename left-truncation with "..." fits 80 cols, no 0xAA */
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
.Leu_p_st2:
    add     t4, s0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_p_st2
    mv      a0, s0
    la      a1, str_fn_long
    li      a2, 1
    li      a3, 1
    li      a4, 1
    li      a5, 0
    TEST_CALL ed_format_status
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, '.', str_eu_st_dot1
    lbu     t0, 2(s0)
    TEST_ASSERT_EQ_IMM t0, '.', str_eu_st_dot2
    lbu     t0, 3(s0)
    TEST_ASSERT_EQ_IMM t0, '.', str_eu_st_dot3
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
.Leu_chk_st2:
    add     t4, s0, t1
    lbu     t0, 0(t4)
    beq     t0, t3, .Leu_st2_poison
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_chk_st2
    j       .Leu_st2_ok
.Leu_st2_poison:
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_st_trunc_poison
.Leu_st2_ok:

    /* 4D: Transient feedback message mode: all 80 cells written, starts " Saved " */
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
.Leu_p_st3:
    add     t4, s0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_p_st3
    mv      a0, s0
    la      a1, str_fn_short
    li      a2, 1
    li      a3, 1
    li      a4, 1
    la      a5, str_msg_saved
    TEST_CALL ed_format_status
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, 'S', str_eu_st_m1
    lbu     t0, 5(s0)
    TEST_ASSERT_EQ_IMM t0, 'd', str_eu_st_m5
    lbu     t0, 6(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_st_m6
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
.Leu_chk_st3:
    add     t4, s0, t1
    lbu     t0, 0(t4)
    beq     t0, t3, .Leu_st3_poison
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_chk_st3
    j       .Leu_st3_ok
.Leu_st3_poison:
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_st_msg_poison
.Leu_st3_ok:

    /* Verify output buffer canaries untouched */
    mv      a0, s0
    li      a1, ED_UI_COLS
    la      a2, str_eu_canary
    call    test_canary_check

    la      a0, str_eu_pass
    call    test_pass

    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_ed_ui_unit, . - test_ed_ui_unit


/* ============================================================================
 * Read-Only Test Data & Labels
 * ============================================================================ */
.section .rodata

str_cmd_empty:      .asciz "   \t  "
str_cmd_s:          .asciz "  " ED_CMD_STR_SAVE "  "
str_cmd_q:          .asciz ED_CMD_STR_QUIT
str_cmd_qq:         .asciz ED_CMD_STR_QUIT_FORCE
str_cmd_dl:         .asciz ED_CMD_STR_DEL_LINE
str_cmd_c:          .asciz ED_CMD_STR_COPY
str_cmd_x:          .asciz ED_CMD_STR_CUT
str_cmd_v:          .asciz ED_CMD_STR_PASTE
str_cmd_f_ci:       .asciz ED_CMD_STR_FIND_CI " hello world"
str_cmd_f_cs:       .asciz ED_CMD_STR_FIND_CS "  lead"
str_cmd_f_empty:    .asciz ED_CMD_STR_FIND_CI " "
str_cmd_gl55:       .asciz " " ED_CMD_STR_GOTO_LINE "   55  "
str_cmd_gl0:        .asciz ED_CMD_STR_GOTO_LINE " 0"
str_cmd_gl_bad:     .asciz ED_CMD_STR_GOTO_LINE " 12x"
str_cmd_s_extra:    .asciz ED_CMD_STR_SAVE " foo"
str_cmd_unk:        .asciz "xyz"

str_fn_short:       .asciz "notes.txt"
str_fn_long:        .asciz "/very/long/directory/path/that/definitely/exceeds/the/left/status/bar/width/file.txt"
str_msg_saved:      .asciz "Saved"
str_exp_fm_fwd:     .asciz "Found match 42 chars forward"
str_exp_fm_bwd:     .asciz "Found match 7 chars backward"

str_eu_pass:        .asciz "Tier 1 (ed/ed_ui): L-Ctrl tap, cmdbar, parser, status bar"
str_eu_tap_dn:      .asciz "ed_ui: lctrl tap dn"
str_eu_tap_up:      .asciz "ed_ui: lctrl tap up"
str_eu_tap_up2:     .asciz "ed_ui: lctrl tap up2"
str_eu_roll_d_dn:   .asciz "ed_ui: rollover d dn"
str_eu_roll_d_ev:   .asciz "ed_ui: rollover d ev"
str_eu_roll_l_dn:   .asciz "ed_ui: rollover l dn"
str_eu_roll_l_ev:   .asciz "ed_ui: rollover l ev"
str_eu_roll_ctrl_up:.asciz "ed_ui: rollover ctrl up"
str_eu_roll_d_up:   .asciz "ed_ui: rollover d up"
str_eu_chord_up_dn: .asciz "ed_ui: chord up dn"
str_eu_chord_up_up: .asciz "ed_ui: chord up up"
str_eu_chord_up_ev: .asciz "ed_ui: chord up ev"
str_eu_chord_ctrl_up:.asciz "ed_ui: chord ctrl up"
str_eu_rep_pass:    .asciz "ed_ui: repeat chord pass"
str_eu_rep_ctrl_up: .asciz "ed_ui: repeat ctrl up"
str_eu_shift_ctrl:  .asciz "ed_ui: shift+ctrl"
str_eu_rctrl:       .asciz "ed_ui: rctrl ignored"
str_eu_ins1:        .asciz "ed_ui: cmd insert"
str_eu_bs:          .asciz "ed_ui: cmd backspace"
str_eu_del:         .asciz "ed_ui: cmd delete"
str_eu_len2:        .asciz "ed_ui: cmd len 2"
str_eu_ren_col:     .asciz "ed_ui: cmd render col"
str_eu_ren_0:       .asciz "ed_ui: cmd render >"
str_eu_ren_1:       .asciz "ed_ui: cmd render sp"
str_eu_ren_2:       .asciz "ed_ui: cmd render g"
str_eu_ren_3:       .asciz "ed_ui: cmd render l"
str_eu_ren_4:       .asciz "ed_ui: cmd render pad"
str_eu_ren_79:      .asciz "ed_ui: cmd render 79"
str_eu_fill_ok:     .asciz "ed_ui: cmd fill 77"
str_eu_fill_full:   .asciz "ed_ui: cmd full reject"
str_eu_fill_col79:  .asciz "ed_ui: cmd col 79"
str_eu_p_empty:     .asciz "ed_ui: parse empty"
str_eu_p_s:         .asciz "ed_ui: parse s"
str_eu_p_q:         .asciz "ed_ui: parse q"
str_eu_p_qq:        .asciz "ed_ui: parse qq"
str_eu_p_dl:        .asciz "ed_ui: parse dl"
str_eu_p_c:         .asciz "ed_ui: parse c"
str_eu_p_x:         .asciz "ed_ui: parse x"
str_eu_p_v:         .asciz "ed_ui: parse v"
str_eu_p_f_ci:      .asciz "ed_ui: parse f ci"
str_eu_p_f_c0:      .asciz "ed_ui: parse f pat0"
str_eu_p_f_cs:      .asciz "ed_ui: parse F cs"
str_eu_p_f_sp:      .asciz "ed_ui: parse F lead sp"
str_eu_p_f_empty:   .asciz "ed_ui: parse f empty"
str_eu_fm_0:        .asciz "ed_ui: find_msg F"
str_eu_fm_4:        .asciz "ed_ui: find_msg 4"
str_eu_fm_2:        .asciz "ed_ui: find_msg 2"
str_eu_fm_fwd:      .asciz "ed_ui: find_msg fwd"
str_eu_fm_bwd:      .asciz "ed_ui: find_msg bwd"
str_eu_fm_canary:   .asciz "ed_ui: find_msg canaries"
str_eu_p_gl55:      .asciz "ed_ui: parse gl 55"
str_eu_p_gl55_v:    .asciz "ed_ui: parse gl 55 val"
str_eu_p_gl0:       .asciz "ed_ui: parse gl 0"
str_eu_p_gl_bad:    .asciz "ed_ui: parse gl bad"
str_eu_p_s_extra:   .asciz "ed_ui: parse s extra"
str_eu_p_unk:       .asciz "ed_ui: parse unknown"
str_eu_st_0:        .asciz "ed_ui: status col 0"
str_eu_st_1:        .asciz "ed_ui: status col 1"
str_eu_st_star:         .asciz "ed_ui: status dirty *"
str_eu_st_clean_poison: .asciz "ed_ui: status clean poison"
str_eu_st_clean_nostar: .asciz "ed_ui: status clean no *"
str_eu_st_dirty_poison: .asciz "ed_ui: status dirty poison"
str_eu_st_dot1:         .asciz "ed_ui: status trunc .[1]"
str_eu_st_dot2:         .asciz "ed_ui: status trunc .[2]"
str_eu_st_dot3:         .asciz "ed_ui: status trunc .[3]"
str_eu_st_trunc_poison: .asciz "ed_ui: status trunc poison"
str_eu_st_m1:           .asciz "ed_ui: status msg S"
str_eu_st_m5:           .asciz "ed_ui: status msg d"
str_eu_st_m6:           .asciz "ed_ui: status msg pad"
str_eu_st_msg_poison:   .asciz "ed_ui: status msg poison"
str_eu_canary:      .asciz "ed_ui: out80 canaries"


/* ============================================================================
 * BSS Scratch Buffers
 * ============================================================================ */
.section .bss
.balign 4
ed_ui_ut_lctrl:     .space ED_LCTRL_SIZE
.balign 4
ed_ui_ut_cmd:       .space ED_CMD_SIZE

TEST_GUARDED_BUF ed_ui_ut_out80, ED_UI_COLS
TEST_GUARDED_BUF ed_ui_ut_fmsg, ED_FIND_MSG_BUF_SIZE
