/*
 * ============================================================================
 * Oasis32 `ed` Text Editor — Pure UI State Machines & Formatters (`ed_ui`)
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Every function sits in its own `.section .text.<name>` for `--gc-sections`.
 *
 * Exports:
 *   - ed_lctrl_feed(a0=state_ptr, a1=key_event) -> a0=ED_LCTRL_ACT_*, a1=event
 *   - ed_cmd_clear(a0=cmd)                      -> (void)
 *   - ed_cmd_insert(a0=cmd, a1=ch)              -> a0=changed (0/1)
 *   - ed_cmd_backspace(a0=cmd)                  -> a0=changed (0/1)
 *   - ed_cmd_delete(a0=cmd)                     -> a0=changed (0/1)
 *   - ed_cmd_render(a0=cmd, a1=out80)           -> a0=screen_cursor_col (2..79)
 *   - ed_cmd_parse(a0=cstr)                     -> a0=ED_CMD_ID_*, a1=arg_val_or_ptr
 *   - ed_format_status(a0=out80, a1=fname_cstr, a2=dirty,
 *                      a3=line_1based, a4=col_1based, a5=msg_cstr) -> (void)
 *   - ed_fmt_find_msg(a0=dst, a1=dist, a2=is_backward) -> (void)
 *
 * Calling Convention (RISC-V ILP32):
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 * ============================================================================
 */

#include "abi/devices.h"
#include "abi/keycodes.h"
#include "ed_ui.h"

/* ============================================================================
 * ed_lctrl_feed(a0=state_ptr, a1=key_event) -> a0=ED_LCTRL_ACT_*, a1=event
 * ============================================================================
 * Rollover-tolerant Left-Ctrl tap vs. enclosed-chord detector:
 *   - Clean tap (LCTRL down -> LCTRL up): returns ACT_TOGGLE.
 *   - Non-arrow key while ARMED (e.g. LCTRL down -> 'd' down -> 'l' down ->
 *     LCTRL up): since `ed` has no Ctrl+<letter> chords, immediately toggles
 *     focus, strips LCTRL from 'd' and any subsequent keys until LCTRL lifts
 *     (state 3 = STRIPPING), and swallows the LCTRL release.
 *   - Arrow key while ARMED (KEY_RIGHT..KEY_UP, 0x4F..0x52): buffers in
 *     PENDING so enclosed Ctrl+Arrow chords and held repeats work normally,
 *     while LCTRL releasing before the arrow treats it as tap + arrow.
 * ============================================================================ */
.section .text.ed_lctrl_feed, "ax", @progbits
.global ed_lctrl_feed
.type   ed_lctrl_feed, @function
ed_lctrl_feed:
    andi    t0, a1, KEY_EVENT_CODE_MASK     /* t0 = keycode */
    li      t1, KEY_EVENT_DOWN_BIT
    and     t1, a1, t1                      /* t1 != 0 iff press/repeat */
    lw      t2, ED_LCTRL_OFF_STATE(a0)      /* 0:IDLE, 1:ARMED, 2:PENDING, 3:STRIP */

    beqz    t2, .Llcf_idle
    li      t3, 1
    beq     t2, t3, .Llcf_armed
    li      t3, 2
    beq     t2, t3, .Llcf_pending

    /* --- State 3: STRIPPING (already toggled on rollover; strip LCTRL until release) --- */
    li      t5, KEY_LCTRL
    bne     t0, t5, .Llcf_strip_pass
    bnez    t1, .Llcf_none
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    j       .Llcf_none

.Llcf_strip_pass:
    li      t5, ~(KEY_MOD_LCTRL << KEY_EVENT_MOD_SHIFT)
    and     a1, a1, t5
    li      a0, ED_LCTRL_ACT_PASS
    ret

    /* --- State 2: PENDING (buffered arrow key in pending_ev) --- */
.Llcf_pending:
    lw      t3, ED_LCTRL_OFF_PENDING_EV(a0)
    andi    t4, t3, KEY_EVENT_CODE_MASK     /* t4 = pending keycode P */

    /* Case A: LCTRL released before P -> ROLLOVER (toggle + stripped P) */
    li      t5, KEY_LCTRL
    bne     t0, t5, .Llcf_pend_chk_p
    bnez    t1, .Llcf_none                  /* ignore spurious LCTRL down */
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    li      t5, ~(KEY_MOD_LCTRL << KEY_EVENT_MOD_SHIFT)
    and     a1, t3, t5
    li      a0, ED_LCTRL_ACT_TOGGLE_AND_EV
    ret

.Llcf_pend_chk_p:
    /* Case B: P released or repeated while LCTRL still held -> ENCLOSED CHORD */
    bne     t0, t4, .Llcf_pend_other
    beqz    t1, .Llcf_pend_chord            /* P released while LCTRL held */
    li      t5, KEY_EVENT_REPEAT_BIT
    and     t5, a1, t5
    bnez    t5, .Llcf_pend_chord            /* P repeating while LCTRL held */
    j       .Llcf_none

.Llcf_pend_other:
    /* Release of an older key != P and != LCTRL: stay PENDING */
    beqz    t1, .Llcf_none
    /* Another key went down while LCTRL + P both held: flush P as chord */
.Llcf_pend_chord:
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    mv      a1, t3
    li      a0, ED_LCTRL_ACT_PASS
    ret

    /* --- State 1: ARMED (LCTRL pressed cleanly, no key pressed yet) --- */
.Llcf_armed:
    li      t5, KEY_LCTRL
    bne     t0, t5, .Llcf_armed_other
    bnez    t1, .Llcf_none
    /* Clean tap: LCTRL released with no intervening key */
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    li      a0, ED_LCTRL_ACT_TOGGLE
    li      a1, 0
    ret

.Llcf_armed_other:
    /* Release of a key pressed BEFORE LCTRL: stay ARMED */
    beqz    t1, .Llcf_none
    /* Another modifier pressed (e.g. Shift for Ctrl+Shift+Arrow): disarm */
    bgeu    t0, t5, .Llcf_disarm_pass
    /* Arrow keys (KEY_RIGHT=0x4F .. KEY_UP=0x52) are chordable -> PENDING */
    li      t3, KEY_RIGHT
    bltu    t0, t3, .Llcf_immediate_roll
    li      t3, KEY_UP
    bgtu    t0, t3, .Llcf_immediate_roll
    li      t3, 2
    sw      t3, ED_LCTRL_OFF_STATE(a0)
    sw      a1, ED_LCTRL_OFF_PENDING_EV(a0)
    j       .Llcf_none

.Llcf_immediate_roll:
    /* Non-arrow key: toggle immediately, strip LCTRL, enter STRIPPING */
    li      t3, 3
    sw      t3, ED_LCTRL_OFF_STATE(a0)
    li      t5, ~(KEY_MOD_LCTRL << KEY_EVENT_MOD_SHIFT)
    and     a1, a1, t5
    li      a0, ED_LCTRL_ACT_TOGGLE_AND_EV
    ret

.Llcf_disarm_pass:
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    li      a0, ED_LCTRL_ACT_PASS
    ret

    /* --- State 0: IDLE --- */
.Llcf_idle:
    li      t5, KEY_LCTRL
    bne     t0, t5, .Llcf_pass
    beqz    t1, .Llcf_none                  /* LCTRL release while idle */
    /* Arm only if no other modifier is held */
    srli    t3, a1, KEY_EVENT_MOD_SHIFT
    andi    t3, t3, (0xFF & ~KEY_MOD_LCTRL)
    bnez    t3, .Llcf_none
    li      t3, 1
    sw      t3, ED_LCTRL_OFF_STATE(a0)
.Llcf_none:
    li      a0, ED_LCTRL_ACT_NONE
    li      a1, 0
    ret

.Llcf_pass:
    li      a0, ED_LCTRL_ACT_PASS
    ret
.size ed_lctrl_feed, . - ed_lctrl_feed


/* ============================================================================
 * ed_cmd_clear(a0=cmd) -> (void)
 * ============================================================================ */
.section .text.ed_cmd_clear, "ax", @progbits
.global ed_cmd_clear
.type   ed_cmd_clear, @function
ed_cmd_clear:
    sw      zero, ED_CMD_OFF_LEN(a0)
    sw      zero, ED_CMD_OFF_CUR(a0)
    sb      zero, ED_CMD_OFF_BUF(a0)
    ret
.size ed_cmd_clear, . - ed_cmd_clear


/* ============================================================================
 * ed_cmd_insert(a0=cmd, a1=ch) -> a0=changed (0/1)
 * ============================================================================ */
.section .text.ed_cmd_insert, "ax", @progbits
.global ed_cmd_insert
.type   ed_cmd_insert, @function
ed_cmd_insert:
    lw      t0, ED_CMD_OFF_LEN(a0)
    li      t1, ED_CMD_MAX_LEN
    bgeu    t0, t1, .Lci_full

    lw      t2, ED_CMD_OFF_CUR(a0)          /* t2 = cur */
    addi    t3, a0, ED_CMD_OFF_BUF          /* t3 = buf */

    /* Shift buf[cur..len] right by 1 (including NUL terminator) */
    mv      t4, t0                          /* i = len down to cur */
.Lci_shift:
    add     t5, t3, t4
    lbu     t6, 0(t5)
    sb      t6, 1(t5)
    beq     t4, t2, .Lci_store
    addi    t4, t4, -1
    j       .Lci_shift

.Lci_store:
    add     t5, t3, t2
    sb      a1, 0(t5)
    addi    t0, t0, 1
    addi    t2, t2, 1
    sw      t0, ED_CMD_OFF_LEN(a0)
    sw      t2, ED_CMD_OFF_CUR(a0)
    li      a0, 1
    ret

.Lci_full:
    li      a0, 0
    ret
.size ed_cmd_insert, . - ed_cmd_insert


/* ============================================================================
 * ed_cmd_backspace(a0=cmd) -> a0=changed (0/1)
 * ============================================================================ */
.section .text.ed_cmd_backspace, "ax", @progbits
.global ed_cmd_backspace
.type   ed_cmd_backspace, @function
ed_cmd_backspace:
    lw      t2, ED_CMD_OFF_CUR(a0)
    beqz    t2, .Lcb_noop

    lw      t0, ED_CMD_OFF_LEN(a0)
    addi    t3, a0, ED_CMD_OFF_BUF
    mv      t4, t2                          /* i = cur .. len */
.Lcb_shift:
    add     t5, t3, t4
    lbu     t6, 0(t5)
    sb      t6, -1(t5)
    beq     t4, t0, .Lcb_done
    addi    t4, t4, 1
    j       .Lcb_shift

.Lcb_done:
    addi    t0, t0, -1
    addi    t2, t2, -1
    sw      t0, ED_CMD_OFF_LEN(a0)
    sw      t2, ED_CMD_OFF_CUR(a0)
    li      a0, 1
    ret

.Lcb_noop:
    li      a0, 0
    ret
.size ed_cmd_backspace, . - ed_cmd_backspace


/* ============================================================================
 * ed_cmd_delete(a0=cmd) -> a0=changed (0/1)
 * ============================================================================ */
.section .text.ed_cmd_delete, "ax", @progbits
.global ed_cmd_delete
.type   ed_cmd_delete, @function
ed_cmd_delete:
    lw      t0, ED_CMD_OFF_LEN(a0)
    lw      t2, ED_CMD_OFF_CUR(a0)
    bgeu    t2, t0, .Lcd_noop

    addi    t3, a0, ED_CMD_OFF_BUF
    addi    t4, t2, 1                       /* i = cur + 1 .. len */
.Lcd_shift:
    add     t5, t3, t4
    lbu     t6, 0(t5)
    sb      t6, -1(t5)
    beq     t4, t0, .Lcd_done
    addi    t4, t4, 1
    j       .Lcd_shift

.Lcd_done:
    addi    t0, t0, -1
    sw      t0, ED_CMD_OFF_LEN(a0)
    li      a0, 1
    ret

.Lcd_noop:
    li      a0, 0
    ret
.size ed_cmd_delete, . - ed_cmd_delete


/* ============================================================================
 * ed_cmd_render(a0=cmd, a1=out80) -> a0=screen_cursor_col (2..79)
 * ============================================================================ */
.section .text.ed_cmd_render, "ax", @progbits
.global ed_cmd_render
.type   ed_cmd_render, @function
ed_cmd_render:
    li      t0, '>'
    sb      t0, 0(a1)
    li      t0, ' '
    sb      t0, 1(a1)

    lw      t1, ED_CMD_OFF_LEN(a0)
    addi    t2, a0, ED_CMD_OFF_BUF
    addi    t3, a1, ED_CMD_PREFIX_LEN       /* dst */
    li      t4, 0
.Lcr_copy:
    bgeu    t4, t1, .Lcr_pad
    lbu     t5, 0(t2)
    sb      t5, 0(t3)
    addi    t2, t2, 1
    addi    t3, t3, 1
    addi    t4, t4, 1
    j       .Lcr_copy

.Lcr_pad:
    addi    t6, a1, ED_UI_COLS
.Lcr_pad_loop:
    bgeu    t3, t6, .Lcr_done
    sb      t0, 0(t3)                       /* t0 = ' ' */
    addi    t3, t3, 1
    j       .Lcr_pad_loop

.Lcr_done:
    lw      a0, ED_CMD_OFF_CUR(a0)
    addi    a0, a0, ED_CMD_PREFIX_LEN
    ret
.size ed_cmd_render, . - ed_cmd_render


/* ============================================================================
 * ed_cmd_parse(a0=cstr) -> a0=ED_CMD_ID_*, a1=arg_val
 * ============================================================================ */
.section .text.ed_cmd_parse, "ax", @progbits
.global ed_cmd_parse
.type   ed_cmd_parse, @function
ed_cmd_parse:
    li      a1, 0

    /* 1. Skip leading spaces/tabs */
.Lcp_skip_lead:
    lbu     t0, 0(a0)
    beqz    t0, .Lcp_empty
    li      t1, ' '
    beq     t0, t1, .Lcp_skip_lead_next
    li      t1, '\t'
    bne     t0, t1, .Lcp_word_start
.Lcp_skip_lead_next:
    addi    a0, a0, 1
    j       .Lcp_skip_lead

.Lcp_word_start:
    mv      t2, a0                          /* t2 = word_start */
.Lcp_word_scan:
    lbu     t0, 0(a0)
    beqz    t0, .Lcp_word_end
    li      t1, ' '
    beq     t0, t1, .Lcp_word_end
    li      t1, '\t'
    beq     t0, t1, .Lcp_word_end
    addi    a0, a0, 1
    j       .Lcp_word_scan

.Lcp_word_end:
    sub     t3, a0, t2                      /* t3 = word_len */
    mv      t6, a0                          /* t6 = byte right after word (for f/F) */

    /* Skip whitespace after command word to arg_p (a0) */
.Lcp_skip_mid:
    lbu     t0, 0(a0)
    li      t1, ' '
    beq     t0, t1, .Lcp_skip_mid_next
    li      t1, '\t'
    bne     t0, t1, .Lcp_dispatch
.Lcp_skip_mid_next:
    addi    a0, a0, 1
    j       .Lcp_skip_mid

.Lcp_dispatch:
    /* Dispatch by word_len */
    li      t1, 1
    beq     t3, t1, .Lcp_len1
    li      t1, 2
    beq     t3, t1, .Lcp_len2
    j       .Lcp_unknown

.Lcp_len1:
    lbu     t4, 0(t2)
    li      t1, 's'
    beq     t4, t1, .Lcp_save
    li      t1, 'q'
    beq     t4, t1, .Lcp_quit
    li      t1, 'c'
    beq     t4, t1, .Lcp_copy
    li      t1, 'x'
    beq     t4, t1, .Lcp_cut
    li      t1, 'v'
    beq     t4, t1, .Lcp_paste
    li      t1, 'f'
    beq     t4, t1, .Lcp_find_ci
    li      t1, 'F'
    beq     t4, t1, .Lcp_find_cs
    j       .Lcp_unknown

.Lcp_len2:
    lbu     t4, 0(t2)
    lbu     t5, 1(t2)
    li      t1, 'q'
    bne     t4, t1, .Lcp_chk_dl
    beq     t5, t1, .Lcp_quit_force
    j       .Lcp_unknown

.Lcp_chk_dl:
    li      t1, 'd'
    bne     t4, t1, .Lcp_chk_gl
    li      t1, 'l'
    beq     t5, t1, .Lcp_del_line
    j       .Lcp_unknown

.Lcp_chk_gl:
    li      t1, 'g'
    bne     t4, t1, .Lcp_unknown
    li      t1, 'l'
    beq     t5, t1, .Lcp_goto_line
    j       .Lcp_unknown

/* --- Zero-argument commands (reject trailing args) --- */
.Lcp_save:
    bnez    t0, .Lcp_bad_arg
    li      a0, ED_CMD_ID_SAVE
    ret
.Lcp_quit:
    bnez    t0, .Lcp_bad_arg
    li      a0, ED_CMD_ID_QUIT
    ret
.Lcp_quit_force:
    bnez    t0, .Lcp_bad_arg
    li      a0, ED_CMD_ID_QUIT_FORCE
    ret
.Lcp_del_line:
    bnez    t0, .Lcp_bad_arg
    li      a0, ED_CMD_ID_DEL_LINE
    ret
.Lcp_copy:
    bnez    t0, .Lcp_bad_arg
    li      a0, ED_CMD_ID_COPY
    ret
.Lcp_cut:
    bnez    t0, .Lcp_bad_arg
    li      a0, ED_CMD_ID_CUT
    ret
.Lcp_paste:
    bnez    t0, .Lcp_bad_arg
    li      a0, ED_CMD_ID_PASTE
    ret

/* --- `f <pattern>` / `F <pattern>` (pattern starts after single space/tab) --- */
.Lcp_find_ci:
    li      t4, ED_CMD_ID_FIND_CI
    j       .Lcp_find_common
.Lcp_find_cs:
    li      t4, ED_CMD_ID_FIND_CS
.Lcp_find_common:
    lbu     t1, 0(t6)
    beqz    t1, .Lcp_bad_arg                /* no separator after f/F */
    addi    a1, t6, 1                       /* pattern starts after 1 space/tab */
    lbu     t1, 0(a1)
    beqz    t1, .Lcp_bad_arg                /* empty pattern */
    mv      a0, t4
    ret

/* --- `gl <positive decimal line number>` --- */
.Lcp_goto_line:
    beqz    t0, .Lcp_bad_arg                /* missing arg */
    li      t4, 0                           /* val = 0 */
    li      t5, 0                           /* digit_count = 0 */
    li      t6, 10
.Lcp_gl_digits:
    lbu     t0, 0(a0)
    li      t1, '0'
    bltu    t0, t1, .Lcp_gl_end_digits
    li      t1, '9'
    bgtu    t0, t1, .Lcp_gl_end_digits
    sub     t0, t0, t1
    addi    t0, t0, 9                       /* digit = ch - '0' */
    /* Overflow guard: val <= 429496729 (0x19999999) */
    li      t1, 429496729
    bgtu    t4, t1, .Lcp_bad_arg
    mul     t1, t4, t6
    add     t2, t1, t0
    bltu    t2, t1, .Lcp_bad_arg            /* addition wrap */
    mv      t4, t2
    addi    t5, t5, 1
    addi    a0, a0, 1
    j       .Lcp_gl_digits

.Lcp_gl_end_digits:
    beqz    t5, .Lcp_bad_arg                /* no digits */
    beqz    t4, .Lcp_bad_arg                /* line 0 is invalid */

    /* Skip trailing whitespace; reject any extra tokens */
.Lcp_gl_trail:
    lbu     t0, 0(a0)
    beqz    t0, .Lcp_gl_ok
    li      t1, ' '
    beq     t0, t1, .Lcp_gl_trail_next
    li      t1, '\t'
    bne     t0, t1, .Lcp_bad_arg
.Lcp_gl_trail_next:
    addi    a0, a0, 1
    j       .Lcp_gl_trail

.Lcp_gl_ok:
    li      a0, ED_CMD_ID_GOTO_LINE
    mv      a1, t4
    ret

.Lcp_empty:
    li      a0, ED_CMD_ID_EMPTY
    ret
.Lcp_unknown:
    li      a0, ED_CMD_ID_UNKNOWN
    ret
.Lcp_bad_arg:
    li      a0, ED_CMD_ID_BAD_ARG
    ret
.size ed_cmd_parse, . - ed_cmd_parse


/* ============================================================================
 * ed_format_status(a0=out80, a1=fname_cstr, a2=dirty,
 *                  a3=line_1based, a4=col_1based, a5=msg_cstr) -> (void)
 * ============================================================================
 * Formats exactly 80 bytes into `out80` (space-padded, no NUL written past
 * byte 79). If `msg_cstr != 0`, displays transient feedback `" <msg>"`.
 * Otherwise displays `" <fname>[*]"` on the left (left-truncated with `"..."`
 * if needed) and `"Ln <line>, Col <col> "` right-aligned on the right.
 * ============================================================================ */
.section .text.ed_format_status, "ax", @progbits
.global ed_format_status
.type   ed_format_status, @function
ed_format_status:
    addi    sp, sp, -64
    sw      ra, 60(sp)
    sw      s0, 56(sp)
    sw      s1, 52(sp)
    sw      s2, 48(sp)
    sw      s3, 44(sp)
    sw      s4, 40(sp)
    /* Local 36-byte right-side scratch buffer at 0(sp)..35(sp) */

    mv      s0, a0                          /* s0 = out80 */
    mv      s1, a1                          /* s1 = fname_cstr */
    mv      s2, a2                          /* s2 = dirty */
    mv      s3, a3                          /* s3 = line */
    mv      s4, a4                          /* s4 = col */

    /* 1. Space-fill out80[0..79] */
    mv      t0, s0
    addi    t1, s0, ED_UI_COLS
    li      t2, ' '
.Lefs_fill:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    bltu    t0, t1, .Lefs_fill

    /* 2. Transient message mode? */
    beqz    a5, .Lefs_normal
    addi    t0, s0, 1                       /* start at col 1 */
    addi    t1, s0, ED_UI_COLS              /* exclusive end (col 80) */
.Lefs_msg_loop:
    bgeu    t0, t1, .Lefs_ret
    lbu     t2, 0(a5)
    beqz    t2, .Lefs_ret
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    a5, a5, 1
    j       .Lefs_msg_loop

    /* 3. Normal mode: build "Ln <line>, Col <col>" in 0(sp) */
.Lefs_normal:
    mv      t0, sp                          /* dst cursor */
    li      t1, 'L'
    sb      t1, 0(t0)
    li      t1, 'n'
    sb      t1, 1(t0)
    li      t1, ' '
    sb      t1, 2(t0)
    addi    a0, t0, 3
    mv      a1, s3
    call    _ed_fmt_u32                     /* returns next dst ptr in a0 */

    li      t1, ','
    sb      t1, 0(a0)
    li      t1, ' '
    sb      t1, 1(a0)
    li      t1, 'C'
    sb      t1, 2(a0)
    li      t1, 'o'
    sb      t1, 3(a0)
    li      t1, 'l'
    sb      t1, 4(a0)
    li      t1, ' '
    sb      t1, 5(a0)
    addi    a0, a0, 6
    mv      a1, s4
    call    _ed_fmt_u32                     /* a0 = end ptr */

    sub     t2, a0, sp                      /* t2 = right_len */
    /* Right-align ending at col 79 (leaving 1 space at col 79 -> start = 79 - right_len) */
    li      t3, ED_UI_COLS - 1
    sub     t3, t3, t2                      /* t3 = right_col */
    add     t4, s0, t3                      /* dst in out80 */
    mv      t5, sp                          /* src */
.Lefs_copy_right:
    bgeu    t5, a0, .Lefs_left
    lbu     t6, 0(t5)
    sb      t6, 0(t4)
    addi    t5, t5, 1
    addi    t4, t4, 1
    j       .Lefs_copy_right

    /* 4. Left side: " <fname>[*]" in cols 1..(right_col - 2) */
.Lefs_left:
    beqz    s1, .Lefs_ret
    /* Compute fname length */
    mv      t0, s1
.Lefs_flen:
    lbu     t1, 0(t0)
    beqz    t1, .Lefs_flen_done
    addi    t0, t0, 1
    j       .Lefs_flen
.Lefs_flen_done:
    sub     t0, t0, s1                      /* t0 = fname_len */

    /* max_left = right_col - 3 (1 leading space + 2 gap spaces) */
    addi    t4, t3, -3
    blez    t4, .Lefs_ret                   /* defensive */

    snez    s2, s2                          /* normalize dirty to 0/1 */
    add     t5, t0, s2                      /* total_left = fname_len + dirty */

    addi    t6, s0, 1                       /* dst = out80 + 1 */
    bleu    t5, t4, .Lefs_copy_full

    /* Left-truncate with "..." if max_left >= 4 */
    li      t1, 4
    bltu    t4, t1, .Lefs_ret
    li      t1, '.'
    sb      t1, 0(t6)
    sb      t1, 1(t6)
    sb      t1, 2(t6)
    addi    t6, t6, 3
    addi    t4, t4, -3                      /* remaining slots for tail + dirty */
    sub     t4, t4, s2                      /* slots for fname tail */
    sub     t1, t0, t4                      /* skip = fname_len - tail_len */
    add     s1, s1, t1
    mv      t0, t4

.Lefs_copy_full:
    /* Copy t0 bytes from s1 to t6 */
.Lefs_copy_fn:
    beqz    t0, .Lefs_star
    lbu     t1, 0(s1)
    sb      t1, 0(t6)
    addi    s1, s1, 1
    addi    t6, t6, 1
    addi    t0, t0, -1
    j       .Lefs_copy_fn

.Lefs_star:
    beqz    s2, .Lefs_ret
    li      t1, '*'
    sb      t1, 0(t6)

.Lefs_ret:
    lw      s4, 40(sp)
    lw      s3, 44(sp)
    lw      s2, 48(sp)
    lw      s1, 52(sp)
    lw      s0, 56(sp)
    lw      ra, 60(sp)
    addi    sp, sp, 64
    ret
.size ed_format_status, . - ed_format_status


/* ============================================================================
 * _ed_fmt_u32(a0=dst, a1=val) -> a0=next_dst
 * ============================================================================
 * Internal leaf helper: formats unsigned 32-bit `val` in decimal (no NUL).
 * ============================================================================ */
.section .text._ed_fmt_u32, "ax", @progbits
.type   _ed_fmt_u32, @function
_ed_fmt_u32:
    addi    sp, sp, -16
    li      t0, 10
    mv      t1, sp                          /* temp digit stack */
.Lfu_div:
    remu    t2, a1, t0
    divu    a1, a1, t0
    addi    t2, t2, '0'
    sb      t2, 0(t1)
    addi    t1, t1, 1
    bnez    a1, .Lfu_div

.Lfu_emit:
    addi    t1, t1, -1
    lbu     t2, 0(t1)
    sb      t2, 0(a0)
    addi    a0, a0, 1
    bne     t1, sp, .Lfu_emit

    addi    sp, sp, 16
    ret
.size _ed_fmt_u32, . - _ed_fmt_u32


/* ============================================================================
 * ed_fmt_find_msg(a0=dst, a1=dist, a2=is_backward) -> (void)
 * ============================================================================
 * Formats "Found match <dist> chars forward" or "... backward" (NUL-terminated)
 * into `dst` (caller provides >= ED_FIND_MSG_BUF_SIZE = 48 bytes).
 * ============================================================================ */
.section .text.ed_fmt_find_msg, "ax", @progbits
.global ed_fmt_find_msg
.type   ed_fmt_find_msg, @function
ed_fmt_find_msg:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a1                          /* s0 = dist */
    mv      s1, a2                          /* s1 = is_backward */

    la      t0, .Lstr_fm_prefix
1:
    lbu     t1, 0(t0)
    beqz    t1, 2f
    sb      t1, 0(a0)
    addi    t0, t0, 1
    addi    a0, a0, 1
    j       1b
2:
    mv      a1, s0
    call    _ed_fmt_u32                     /* returns next dst in a0 */

    la      t0, .Lstr_fm_fwd
    beqz    s1, 3f
    la      t0, .Lstr_fm_bwd
3:
    lbu     t1, 0(t0)
    sb      t1, 0(a0)
    addi    t0, t0, 1
    addi    a0, a0, 1
    bnez    t1, 3b

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size ed_fmt_find_msg, . - ed_fmt_find_msg

.section .rodata.ed_fmt_find_msg, "a", @progbits
.Lstr_fm_prefix:    .asciz "Found match "
.Lstr_fm_fwd:       .asciz " chars forward"
.Lstr_fm_bwd:       .asciz " chars backward"
