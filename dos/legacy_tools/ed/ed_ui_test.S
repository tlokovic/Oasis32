/*
 * ============================================================================
 * Oasis32 `ed` UI State Machines & Formatters — Tier 1 RAM-Only Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production binaries).
 * Tests `ed_lctrl_feed`, `ed_cmd_*`, `ed_cmd_parse`, and `ed_format_status`
 * via `TEST_CALL` (ILP32 `sp` + `s0`-`s11`) and `TEST_GUARDED_BUF` canaries.
 * ============================================================================
 */

#include "abi/bios_abi.h"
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

    la      a0, str_cmd_rev
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_REVERT, str_eu_p_rev

    la      a0, str_cmd_rev_extra
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_BAD_ARG, str_eu_p_rev_extra

    la      a0, str_cmd_ed_file
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_EDIT, str_eu_p_ed
    lbu     t0, 0(a1)
    TEST_ASSERT_EQ_IMM t0, 'f', str_eu_p_ed_arg0

    la      a0, str_cmd_ed_empty
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_BAD_ARG, str_eu_p_ed_empty

    la      a0, str_cmd_q_removed
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_UNKNOWN, str_eu_p_q_unk

    la      a0, str_cmd_qq_removed
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_UNKNOWN, str_eu_p_qq_unk

    la      a0, str_cmd_ls_bare
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_LS, str_eu_p_ls_bare
    TEST_ASSERT_EQ_IMM a1, 0, str_eu_p_ls_bare_a1

    la      a0, str_cmd_ls_dir
    TEST_CALL ed_cmd_parse
    TEST_ASSERT_EQ_IMM a0, ED_CMD_ID_LS, str_eu_p_ls_dir
    lbu     t0, 0(a1)
    TEST_ASSERT_EQ_IMM t0, '/', str_eu_p_ls_dir_a0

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

    /* 4E: Read-only mode (ED_STATUS_READONLY): all 80 cells written, includes "[READONLY]" */
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
.Leu_p_st4:
    add     t4, s0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_p_st4
    mv      a0, s0
    la      a1, str_fn_short
    li      a2, ED_STATUS_READONLY
    li      a3, 1
    li      a4, 1
    li      a5, 0
    TEST_CALL ed_format_status
    /* " notes.txt [READONLY]" -> '[' at col 11, 'R' at col 12, ']' at col 20 */
    lbu     t0, 11(s0)
    TEST_ASSERT_EQ_IMM t0, '[', str_eu_st_ro_lb
    lbu     t0, 12(s0)
    TEST_ASSERT_EQ_IMM t0, 'R', str_eu_st_ro_r
    lbu     t0, 20(s0)
    TEST_ASSERT_EQ_IMM t0, ']', str_eu_st_ro_rb
    li      t1, 0
    li      t2, ED_UI_COLS
    li      t3, 0xAA
.Leu_chk_st4:
    add     t4, s0, t1
    lbu     t0, 0(t4)
    beq     t0, t3, .Leu_st4_poison
    addi    t1, t1, 1
    bltu    t1, t2, .Leu_chk_st4
    j       .Leu_st4_ok
.Leu_st4_poison:
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_st_ro_poison
.Leu_st4_ok:

    /* Verify output buffer canaries untouched */
    mv      a0, s0
    li      a1, ED_UI_COLS
    la      a2, str_eu_canary
    call    test_canary_check

    /* ------------------------------------------------------------------------
     * 5. Command-bar history (`ed_hist_*`): non-wrapping Up/Down, draft,
     *    dedup, ring wrap-around (> 16 entries), 77-char clamp, and canaries
     * ------------------------------------------------------------------------ */
    la      s2, ed_ui_ut_hist
    mv      a0, s2
    li      a1, ED_HIST_SIZE
    call    test_canary_init

    mv      a0, s2
    TEST_CALL ed_hist_init

    /* Empty history: Up and Down are no-ops */
    mv      a0, s1
    TEST_CALL ed_cmd_clear
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_up
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_h_emp_up
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_down
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_h_emp_dn

    /* Skip empty / whitespace-only; keep typos; skip consecutive dup only */
    mv      a0, s2
    la      a1, str_h_empty
    TEST_CALL ed_hist_push
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_h_p_emp

    mv      a0, s2
    la      a1, str_cmd_empty
    TEST_CALL ed_hist_push
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_h_p_ws

    mv      a0, s2
    la      a1, str_h_c1
    TEST_CALL ed_hist_push
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_p1

    mv      a0, s2
    la      a1, str_h_c1
    TEST_CALL ed_hist_push
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_h_p1_dup

    mv      a0, s2
    la      a1, str_h_bad
    TEST_CALL ed_hist_push
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_p2_bad

    mv      a0, s2
    la      a1, str_h_c1
    TEST_CALL ed_hist_push
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_p3_nondup

    /* Seed live draft "f draft" with cursor in middle (cur = 2) */
    mv      a0, s1
    TEST_CALL ed_cmd_clear
    la      t0, str_h_draft
.Leu_h_seed:
    lbu     t1, 0(t0)
    beqz    t1, .Leu_h_seed_done
    addi    sp, sp, -16
    sw      t0, 0(sp)
    mv      a0, s1
    mv      a1, t1
    TEST_CALL ed_cmd_insert
    lw      t0, 0(sp)
    addi    sp, sp, 16
    addi    t0, t0, 1
    j       .Leu_h_seed
.Leu_h_seed_done:
    li      t0, 2
    sw      t0, ED_CMD_OFF_CUR(s1)

    /* Up 3x: "gl 10" -> "badcmd ???" -> "gl 10", then 4th Up clamps (0) */
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_up
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_u1
    addi    a0, s1, ED_CMD_OFF_BUF
    la      a1, str_h_c1
    la      a2, str_eu_h_u1_str
    call    test_assert_streq
    lw      t0, ED_CMD_OFF_CUR(s1)
    TEST_ASSERT_EQ_IMM t0, 5, str_eu_h_u1_cur

    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_up
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_u2
    addi    a0, s1, ED_CMD_OFF_BUF
    la      a1, str_h_bad
    la      a2, str_eu_h_u2_str
    call    test_assert_streq

    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_up
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_u3
    addi    a0, s1, ED_CMD_OFF_BUF
    la      a1, str_h_c1
    la      a2, str_eu_h_u3_str
    call    test_assert_streq

    /* Clamps at oldest (no wrap) */
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_up
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_h_u4_clamp

    /* Down 3x: "badcmd ???" -> "gl 10" -> restored draft "f draft", 4th clamps */
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_down
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_d1
    addi    a0, s1, ED_CMD_OFF_BUF
    la      a1, str_h_bad
    la      a2, str_eu_h_d1_str
    call    test_assert_streq

    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_down
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_d2
    addi    a0, s1, ED_CMD_OFF_BUF
    la      a1, str_h_c1
    la      a2, str_eu_h_d2_str
    call    test_assert_streq

    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_down
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_d3
    addi    a0, s1, ED_CMD_OFF_BUF
    la      a1, str_h_draft
    la      a2, str_eu_h_d3_str
    call    test_assert_streq
    lw      t0, ED_CMD_OFF_CUR(s1)
    TEST_ASSERT_EQ_IMM t0, 7, str_eu_h_d3_cur

    /* Clamps at live draft (no wrap) */
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_down
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_h_d4_clamp

    /* ed_hist_reset exits browsing back to live */
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_up
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_rst_u
    mv      a0, s2
    TEST_CALL ed_hist_reset
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_down
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_h_rst_dn

    /* Ring wrap-around: push 20 distinct entries ("c00".."c19"), verify 16 survive
     * ("c19".."c04") and Up clamps at "c04" without wrapping */
    mv      a0, s2
    TEST_CALL ed_hist_init
    addi    sp, sp, -16
    li      t1, 0
.Leu_h_wrap_push:
    li      t2, 20
    bgeu    t1, t2, .Leu_h_wrap_chk
    li      t0, 'c'
    sb      t0, 0(sp)
    li      t3, 10
    divu    t4, t1, t3
    remu    t5, t1, t3
    addi    t4, t4, '0'
    addi    t5, t5, '0'
    sb      t4, 1(sp)
    sb      t5, 2(sp)
    sb      zero, 3(sp)
    sw      t1, 8(sp)
    mv      a0, s2
    mv      a1, sp
    TEST_CALL ed_hist_push
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_wp_ok
    lw      t1, 8(sp)
    addi    t1, t1, 1
    j       .Leu_h_wrap_push

.Leu_h_wrap_chk:
    mv      a0, s1
    TEST_CALL ed_cmd_clear
    li      t1, 19                          /* expected index: 19 down to 4 */
.Leu_h_wrap_up:
    li      t2, 4
    bltu    t1, t2, .Leu_h_wrap_clamp
    sw      t1, 8(sp)
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_up
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_wu_ok
    lw      t1, 8(sp)
    li      t3, 10
    divu    t4, t1, t3
    remu    t5, t1, t3
    addi    t4, t4, '0'
    addi    t5, t5, '0'
    lbu     t0, ED_CMD_OFF_BUF + 1(s1)
    TEST_ASSERT_EQ t0, t4, str_eu_h_wu_tens
    lbu     t0, ED_CMD_OFF_BUF + 2(s1)
    TEST_ASSERT_EQ t0, t5, str_eu_h_wu_ones
    addi    t1, t1, -1
    j       .Leu_h_wrap_up

.Leu_h_wrap_clamp:
    addi    sp, sp, 16
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_up
    TEST_ASSERT_EQ_IMM a0, 0, str_eu_h_wu_clamp

    /* Overlong (> 77-char) push clamps cleanly to ED_CMD_MAX_LEN = 77 */
    mv      a0, s2
    la      a1, str_fn_long
    TEST_CALL ed_hist_push
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_long_p
    mv      a0, s2
    mv      a1, s1
    TEST_CALL ed_hist_up
    TEST_ASSERT_EQ_IMM a0, 1, str_eu_h_long_u
    lw      t0, ED_CMD_OFF_LEN(s1)
    TEST_ASSERT_EQ_IMM t0, ED_CMD_MAX_LEN, str_eu_h_long_len
    lw      t0, ED_CMD_OFF_CUR(s1)
    TEST_ASSERT_EQ_IMM t0, ED_CMD_MAX_LEN, str_eu_h_long_cur

    mv      a0, s2
    li      a1, ED_HIST_SIZE
    la      a2, str_eu_h_canary
    call    test_canary_check

    /* ------------------------------------------------------------------------
     * 6. CLI argument parser (`ed_parse_args`)
     * ------------------------------------------------------------------------ */
    la      s2, ed_ui_ut_opts

    /* 6a. Plain `ed foo.txt` */
    li      a0, 2
    la      a1, argv_plain
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_eu_pa_plain_rc
    lw      t0, ED_OPTS_OFF_FNAME(s2)
    la      t1, str_arg_foo
    TEST_ASSERT_EQ t0, t1, str_eu_pa_plain_fn
    lw      t0, ED_OPTS_OFF_READONLY(s2)
    TEST_ASSERT_EQ_IMM t0, 0, str_eu_pa_plain_ro
    lw      t0, ED_OPTS_OFF_GOTOLINE(s2)
    TEST_ASSERT_EQ_IMM t0, 0, str_eu_pa_plain_gl

    /* 6b. `ed --readonly --gotoline 42 foo.txt` */
    li      a0, 5
    la      a1, argv_ro_gl
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_eu_pa_rogl_rc
    lw      t0, ED_OPTS_OFF_FNAME(s2)
    la      t1, str_arg_foo
    TEST_ASSERT_EQ t0, t1, str_eu_pa_rogl_fn
    lw      t0, ED_OPTS_OFF_READONLY(s2)
    TEST_ASSERT_EQ_IMM t0, 1, str_eu_pa_rogl_ro
    lw      t0, ED_OPTS_OFF_GOTOLINE(s2)
    TEST_ASSERT_EQ_IMM t0, 42, str_eu_pa_rogl_gl

    /* 6c. `ed --gotoline 4294967295 --readonly foo.txt` (UINT32_MAX, reversed) */
    li      a0, 5
    la      a1, argv_gl_ro_max
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_eu_pa_max_rc
    lw      t0, ED_OPTS_OFF_READONLY(s2)
    TEST_ASSERT_EQ_IMM t0, 1, str_eu_pa_max_ro
    lw      t0, ED_OPTS_OFF_GOTOLINE(s2)
    TEST_ASSERT_EQ_IMM t0, -1, str_eu_pa_max_gl

    /* 6d. `ed foo.txt --gotoline 7` (flag after filename) */
    li      a0, 4
    la      a1, argv_file_first
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_eu_pa_ff_rc
    lw      t0, ED_OPTS_OFF_GOTOLINE(s2)
    TEST_ASSERT_EQ_IMM t0, 7, str_eu_pa_ff_gl

    /* 6e. Optional [path]: `ed` and `ed --readonly` open CWD browser */
    li      a0, 1
    la      a1, argv_plain
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_eu_pa_noarg
    lw      t0, ED_OPTS_OFF_FNAME(s2)
    TEST_ASSERT_EQ_IMM t0, 0, str_eu_pa_plain_ro

    li      a0, 2
    la      a1, argv_ro_only
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_eu_pa_ro_only
    lw      t0, ED_OPTS_OFF_FNAME(s2)
    TEST_ASSERT_EQ_IMM t0, 0, str_eu_pa_plain_gl
    lw      t0, ED_OPTS_OFF_READONLY(s2)
    TEST_ASSERT_EQ_IMM t0, 1, str_eu_pa_rogl_ro

    /* 6f. Error cases */

    li      a0, 2
    la      a1, argv_gl_miss
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_eu_pa_gl_miss

    li      a0, 3
    la      a1, argv_gl_nofile
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_eu_pa_gl_nof

    li      a0, 4
    la      a1, argv_gl_zero
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_eu_pa_gl_zero

    li      a0, 4
    la      a1, argv_gl_bad
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_eu_pa_gl_bad

    li      a0, 4
    la      a1, argv_gl_ovf
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_eu_pa_gl_ovf

    li      a0, 3
    la      a1, argv_two_files
    mv      a2, s2
    TEST_CALL ed_parse_args
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_eu_pa_two_f

    /* ------------------------------------------------------------------------
     * 7. File-switch command formatter (`ed_format_switch_cmd`)
     * ------------------------------------------------------------------------ */
    la      a0, ed_ui_ut_swcmd
    li      a1, ED_SWITCH_CMD_BUF_CAP
    call    test_canary_init

    /* Normal (rw) */
    la      a0, ed_ui_ut_swcmd
    li      a1, ED_SWITCH_CMD_BUF_CAP
    la      a2, str_sw_p_norm
    li      a3, 0
    TEST_CALL ed_format_switch_cmd
    TEST_ASSERT_EQ_IMM a0, 20, str_eu_sw_norm_len
    la      a0, ed_ui_ut_swcmd
    la      a1, str_sw_exp_norm
    la      a2, str_eu_sw_norm_str
    call    test_assert_streq

    /* Readonly + escaping '"' and '\' */
    la      a0, ed_ui_ut_swcmd
    li      a1, ED_SWITCH_CMD_BUF_CAP
    la      a2, str_sw_p_esc
    li      a3, 1
    TEST_CALL ed_format_switch_cmd
    TEST_ASSERT_EQ_IMM a0, 25, str_eu_sw_ro_len
    la      a0, ed_ui_ut_swcmd
    la      a1, str_sw_exp_ro
    la      a2, str_eu_sw_ro_str
    call    test_assert_streq

    /* Empty path -> ERR_INVALID_ARG */
    la      a0, ed_ui_ut_swcmd
    li      a1, ED_SWITCH_CMD_BUF_CAP
    la      a2, str_h_empty
    li      a3, 0
    TEST_CALL ed_format_switch_cmd
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_eu_sw_empty

    /* Small dst_cap overflow -> ERR_INVALID_ARG */
    la      a0, ed_ui_ut_swcmd
    li      a1, 10
    la      a2, str_sw_p_norm
    li      a3, 0
    TEST_CALL ed_format_switch_cmd
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_eu_sw_cap_ovf

    la      a0, ed_ui_ut_swcmd
    li      a1, ED_SWITCH_CMD_BUF_CAP
    la      a2, str_eu_sw_canary
    call    test_canary_check

    /* ------------------------------------------------------------------------
     * 8. Modal `ls` row & bar formatters (`ed_ls_format_row`, `ed_ls_format_bar`)
     * ------------------------------------------------------------------------ */
    /* 8A: Regular file with size 12345 (right-aligned ending at col 78) */
    mv      a0, s0
    la      a1, str_fn_short                /* "notes.txt" */
    li      a2, 0
    li      a3, 12345
    TEST_CALL ed_ls_format_row
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_lsr_f0
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, 'n', str_eu_lsr_f1
    lbu     t0, 74(s0)
    TEST_ASSERT_EQ_IMM t0, '1', str_eu_lsr_fs0
    lbu     t0, 78(s0)
    TEST_ASSERT_EQ_IMM t0, '5', str_eu_lsr_fs4
    lbu     t0, 79(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_lsr_f79

    /* 8B: Directory gets trailing '/' and no size digits */
    mv      a0, s0
    la      a1, str_ls_dir_sub              /* "sub" */
    li      a2, 1
    li      a3, 999
    TEST_CALL ed_ls_format_row
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, 's', str_eu_lsr_d1
    lbu     t0, 4(s0)
    TEST_ASSERT_EQ_IMM t0, '/', str_eu_lsr_dsl
    lbu     t0, 78(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_lsr_d78

    /* 8C: Bar formatter — short path, long path truncation, transient message */
    mv      a0, s0
    la      a1, str_sw_p_norm               /* "/dir/notes.txt" */
    li      a2, 0
    TEST_CALL ed_ls_format_bar
    lbu     t0, 0(s0)
    TEST_ASSERT_EQ_IMM t0, ' ', str_eu_lsb_p0
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, '/', str_eu_lsb_p1

    mv      a0, s0
    la      a1, str_fn_long                 /* > 78 chars */
    li      a2, 0
    TEST_CALL ed_ls_format_bar
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, '.', str_eu_lsb_d1
    lbu     t0, 3(s0)
    TEST_ASSERT_EQ_IMM t0, '.', str_eu_lsb_d3

    mv      a0, s0
    la      a1, str_sw_p_norm
    la      a2, str_msg_saved               /* "Saved" */
    TEST_CALL ed_ls_format_bar
    lbu     t0, 1(s0)
    TEST_ASSERT_EQ_IMM t0, 'S', str_eu_lsb_m1
    lbu     t0, 5(s0)
    TEST_ASSERT_EQ_IMM t0, 'd', str_eu_lsb_m5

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
str_cmd_rev:        .asciz " " ED_CMD_STR_REVERT " "
str_cmd_rev_extra:  .asciz ED_CMD_STR_REVERT " x"
str_cmd_ed_file:    .asciz " " ED_CMD_STR_EDIT "   foo/bar.txt  "
str_cmd_ed_empty:   .asciz ED_CMD_STR_EDIT "   "
str_cmd_q_removed:  .asciz "q"
str_cmd_qq_removed: .asciz "qq"
str_cmd_ls_bare:    .asciz "  " ED_CMD_STR_LS "  "
str_cmd_ls_dir:     .asciz ED_CMD_STR_LS "  /dos/bin "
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

str_eu_pass:        .asciz "Tier 1 (ed/ed_ui): L-Ctrl tap, cmdbar, parser, status, hist"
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
str_eu_p_rev:       .asciz "ed_ui: parse rev"
str_eu_p_rev_extra: .asciz "ed_ui: parse rev extra"
str_eu_p_ed:        .asciz "ed_ui: parse ed"
str_eu_p_ed_arg0:   .asciz "ed_ui: parse ed arg0"
str_eu_p_ed_empty:  .asciz "ed_ui: parse ed empty"
str_eu_p_q_unk:     .asciz "ed_ui: parse q unknown"
str_eu_p_qq_unk:    .asciz "ed_ui: parse qq unknown"
str_eu_p_ls_bare:   .asciz "ed_ui: parse ls bare"
str_eu_p_ls_bare_a1:.asciz "ed_ui: parse ls bare a1"
str_eu_p_ls_dir:    .asciz "ed_ui: parse ls dir"
str_eu_p_ls_dir_a0: .asciz "ed_ui: parse ls dir a0"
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
str_eu_st_ro_lb:        .asciz "ed_ui: status ro ["
str_eu_st_ro_r:         .asciz "ed_ui: status ro R"
str_eu_st_ro_rb:        .asciz "ed_ui: status ro ]"
str_eu_st_ro_poison:    .asciz "ed_ui: status ro poison"
str_eu_canary:      .asciz "ed_ui: out80 canaries"
str_h_empty:        .asciz ""
str_h_c1:           .asciz "gl 10"
str_h_bad:          .asciz "badcmd ???"
str_h_draft:        .asciz "f draft"
str_eu_h_emp_up:    .asciz "ed_ui: hist empty up"
str_eu_h_emp_dn:    .asciz "ed_ui: hist empty down"
str_eu_h_p_emp:     .asciz "ed_ui: hist skip empty"
str_eu_h_p_ws:      .asciz "ed_ui: hist skip ws"
str_eu_h_p1:        .asciz "ed_ui: hist push 1"
str_eu_h_p1_dup:    .asciz "ed_ui: hist skip dup"
str_eu_h_p2_bad:    .asciz "ed_ui: hist push bad"
str_eu_h_p3_nondup: .asciz "ed_ui: hist push nondup"
str_eu_h_u1:        .asciz "ed_ui: hist up 1"
str_eu_h_u1_str:    .asciz "ed_ui: hist up 1 str"
str_eu_h_u1_cur:    .asciz "ed_ui: hist up 1 cur"
str_eu_h_u2:        .asciz "ed_ui: hist up 2"
str_eu_h_u2_str:    .asciz "ed_ui: hist up 2 str"
str_eu_h_u3:        .asciz "ed_ui: hist up 3"
str_eu_h_u3_str:    .asciz "ed_ui: hist up 3 str"
str_eu_h_u4_clamp:  .asciz "ed_ui: hist up clamp"
str_eu_h_d1:        .asciz "ed_ui: hist down 1"
str_eu_h_d1_str:    .asciz "ed_ui: hist down 1 str"
str_eu_h_d2:        .asciz "ed_ui: hist down 2"
str_eu_h_d2_str:    .asciz "ed_ui: hist down 2 str"
str_eu_h_d3:        .asciz "ed_ui: hist down 3"
str_eu_h_d3_str:    .asciz "ed_ui: hist down 3 str"
str_eu_h_d3_cur:    .asciz "ed_ui: hist down 3 cur"
str_eu_h_d4_clamp:  .asciz "ed_ui: hist down clamp"
str_eu_h_rst_u:     .asciz "ed_ui: hist reset up"
str_eu_h_rst_dn:    .asciz "ed_ui: hist reset down"
str_eu_h_wp_ok:     .asciz "ed_ui: hist wrap push"
str_eu_h_wu_ok:     .asciz "ed_ui: hist wrap up"
str_eu_h_wu_tens:   .asciz "ed_ui: hist wrap tens"
str_eu_h_wu_ones:   .asciz "ed_ui: hist wrap ones"
str_eu_h_wu_clamp:  .asciz "ed_ui: hist wrap clamp"
str_eu_h_long_p:    .asciz "ed_ui: hist long push"
str_eu_h_long_u:    .asciz "ed_ui: hist long up"
str_eu_h_long_len:  .asciz "ed_ui: hist long len"
str_eu_h_long_cur:  .asciz "ed_ui: hist long cur"
str_eu_h_canary:    .asciz "ed_ui: hist canaries"

str_arg_ed:         .asciz "ed"
str_arg_ro:         .asciz "--readonly"
str_arg_gl:         .asciz "--gotoline"
str_arg_foo:        .asciz "foo.txt"
str_arg_bar:        .asciz "bar.txt"
str_arg_42:         .asciz "42"
str_arg_7:          .asciz "7"
str_arg_0:          .asciz "0"
str_arg_12x:        .asciz "12x"
str_arg_max:        .asciz "4294967295"
str_arg_ovf:        .asciz "4294967296"

.balign 4
argv_plain:         .word str_arg_ed, str_arg_foo
argv_ro_gl:         .word str_arg_ed, str_arg_ro, str_arg_gl, str_arg_42, str_arg_foo
argv_gl_ro_max:     .word str_arg_ed, str_arg_gl, str_arg_max, str_arg_ro, str_arg_foo
argv_file_first:    .word str_arg_ed, str_arg_foo, str_arg_gl, str_arg_7
argv_ro_only:       .word str_arg_ed, str_arg_ro
argv_gl_miss:       .word str_arg_ed, str_arg_gl
argv_gl_nofile:     .word str_arg_ed, str_arg_gl, str_arg_42
argv_gl_zero:       .word str_arg_ed, str_arg_gl, str_arg_0, str_arg_foo
argv_gl_bad:        .word str_arg_ed, str_arg_gl, str_arg_12x, str_arg_foo
argv_gl_ovf:        .word str_arg_ed, str_arg_gl, str_arg_ovf, str_arg_foo
argv_two_files:     .word str_arg_ed, str_arg_foo, str_arg_bar

str_eu_pa_plain_rc: .asciz "ed_ui: pa plain rc"
str_eu_pa_plain_fn: .asciz "ed_ui: pa plain fn"
str_eu_pa_plain_ro: .asciz "ed_ui: pa plain ro"
str_eu_pa_plain_gl: .asciz "ed_ui: pa plain gl"
str_eu_pa_rogl_rc:  .asciz "ed_ui: pa ro+gl rc"
str_eu_pa_rogl_fn:  .asciz "ed_ui: pa ro+gl fn"
str_eu_pa_rogl_ro:  .asciz "ed_ui: pa ro+gl ro"
str_eu_pa_rogl_gl:  .asciz "ed_ui: pa ro+gl gl"
str_eu_pa_max_rc:   .asciz "ed_ui: pa max rc"
str_eu_pa_max_ro:   .asciz "ed_ui: pa max ro"
str_eu_pa_max_gl:   .asciz "ed_ui: pa max gl"
str_eu_pa_ff_rc:    .asciz "ed_ui: pa file-first rc"
str_eu_pa_ff_gl:    .asciz "ed_ui: pa file-first gl"
str_eu_pa_noarg:    .asciz "ed_ui: pa no args"
str_eu_pa_ro_only:  .asciz "ed_ui: pa ro only"
str_eu_pa_gl_miss:  .asciz "ed_ui: pa gl missing"
str_eu_pa_gl_nof:   .asciz "ed_ui: pa gl no file"
str_eu_pa_gl_zero:  .asciz "ed_ui: pa gl 0"
str_eu_pa_gl_bad:   .asciz "ed_ui: pa gl bad"
str_eu_pa_gl_ovf:   .asciz "ed_ui: pa gl overflow"
str_eu_pa_two_f:    .asciz "ed_ui: pa two files"

str_sw_p_norm:      .asciz "/dir/notes.txt"
str_sw_exp_norm:    .asciz "ed \"/dir/notes.txt\"\n"
str_sw_p_esc:       .asciz "/a\"b\\c"
str_sw_exp_ro:      .asciz "ed --readonly \"/a\\\"b\\\\c\"\n"
str_eu_sw_norm_len: .asciz "ed_ui: sw norm len"
str_eu_sw_norm_str: .asciz "ed_ui: sw norm str"
str_eu_sw_ro_len:   .asciz "ed_ui: sw ro len"
str_eu_sw_ro_str:   .asciz "ed_ui: sw ro str"
str_eu_sw_empty:    .asciz "ed_ui: sw empty"
str_eu_sw_cap_ovf:  .asciz "ed_ui: sw cap ovf"
str_eu_sw_canary:   .asciz "ed_ui: sw canaries"

str_ls_dir_sub:     .asciz "sub"
str_eu_lsr_f0:      .asciz "ed_ui: ls_row f col0"
str_eu_lsr_f1:      .asciz "ed_ui: ls_row f col1"
str_eu_lsr_fs0:     .asciz "ed_ui: ls_row f sz0"
str_eu_lsr_fs4:     .asciz "ed_ui: ls_row f sz4"
str_eu_lsr_f79:     .asciz "ed_ui: ls_row f col79"
str_eu_lsr_d1:      .asciz "ed_ui: ls_row d col1"
str_eu_lsr_dsl:     .asciz "ed_ui: ls_row d slash"
str_eu_lsr_d78:     .asciz "ed_ui: ls_row d col78"
str_eu_lsb_p0:      .asciz "ed_ui: ls_bar p0"
str_eu_lsb_p1:      .asciz "ed_ui: ls_bar p1"
str_eu_lsb_d1:      .asciz "ed_ui: ls_bar dot1"
str_eu_lsb_d3:      .asciz "ed_ui: ls_bar dot3"
str_eu_lsb_m1:      .asciz "ed_ui: ls_bar msg1"
str_eu_lsb_m5:      .asciz "ed_ui: ls_bar msg5"


/* ============================================================================
 * BSS Scratch Buffers
 * ============================================================================ */
.section .bss
.balign 4
ed_ui_ut_lctrl:     .space ED_LCTRL_SIZE
.balign 4
ed_ui_ut_cmd:       .space ED_CMD_SIZE
.balign 4
ed_ui_ut_opts:      .space ED_OPTS_SIZE

TEST_GUARDED_BUF ed_ui_ut_out80, ED_UI_COLS
TEST_GUARDED_BUF ed_ui_ut_fmsg, ED_FIND_MSG_BUF_SIZE
TEST_GUARDED_BUF ed_ui_ut_hist, ED_HIST_SIZE
TEST_GUARDED_BUF ed_ui_ut_swcmd, ED_SWITCH_CMD_BUF_CAP
