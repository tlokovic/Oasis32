/*
 * ============================================================================
 * Oasis32 `ed` Text Editor — Pure UI State Machines & Formatters (`ed_ui`)
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Every function sits in its own `.section .text.<name>` for `--gc-sections`.
 *
 * Exports:
 *   - ed_focus_feed(a0=state_ptr, a1=key_event) -> a0=ED_LCTRL_ACT_*, a1=event
 *   - ed_cmd_clear(a0=cmd)                      -> (void)
 *   - ed_cmd_insert(a0=cmd, a1=ch)              -> a0=changed (0/1)
 *   - ed_cmd_backspace(a0=cmd)                  -> a0=changed (0/1)
 *   - ed_cmd_delete(a0=cmd)                     -> a0=changed (0/1)
 *   - ed_cmd_render(a0=cmd, a1=out80)           -> a0=screen_cursor_col (2..79)
 *   - ed_cmd_parse(a0=cstr)                     -> a0=ED_CMD_ID_*, a1=arg_val_or_ptr
 *   - ed_format_status(a0=out80, a1=fname_cstr, a2=dirty,
 *                      a3=line_1based, a4=col_1based, a5=msg_cstr) -> (void)
 *   - ed_fmt_find_msg(a0=dst, a1=dist, a2=is_backward) -> (void)
 *   - ed_hist_init(a0=hist)                     -> (void)
 *   - ed_hist_reset(a0=hist)                    -> (void)
 *   - ed_hist_push(a0=hist, a1=cstr)            -> a0=pushed (0/1)
 *   - ed_hist_up(a0=hist, a1=cmd)               -> a0=changed (0/1)
 *   - ed_hist_down(a0=hist, a1=cmd)             -> a0=changed (0/1)
 *
 * Calling Convention (RISC-V ILP32):
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"
#include "ed_config.h"
#include "ed_ui.h"

/* ============================================================================
 * ed_focus_feed(a0=state_ptr, a1=key_event) -> a0=ED_LCTRL_ACT_*, a1=event
 * ============================================================================
 * Focus-toggle detector configured by `ED_KEY_FOCUS_TOGGLE` and
 * `ED_MOD_FOCUS_TOGGLE` in `ed_config.h`:
 *   - When `ED_MOD_FOCUS_TOGGLE != 0` (modifier key such as KEY_LCTRL):
 *     rollover-tolerant tap vs. enclosed-chord state machine.
 *   - When `ED_MOD_FOCUS_TOGGLE == 0` (non-modifier such as KEY_CAPSLOCK or
 *     KEY_ESC): toggles immediately on initial press and swallows repeats/ups.
 * ============================================================================ */
.section .text.ed_focus_feed, "ax", @progbits
.global ed_focus_feed
.type   ed_focus_feed, @function
ed_focus_feed:
    andi    t0, a1, KEY_EVENT_CODE_MASK     /* t0 = keycode */
    li      t1, KEY_EVENT_DOWN_BIT
    and     t1, a1, t1                      /* t1 != 0 iff press/repeat */

#if ED_MOD_FOCUS_TOGGLE == 0
    /* --- Non-modifier focus key (e.g. KEY_CAPSLOCK, KEY_ESC) --- */
    li      t5, ED_KEY_FOCUS_TOGGLE
    bne     t0, t5, .Lff_nm_pass
    beqz    t1, .Lff_nm_none                /* swallow release */
    li      t2, KEY_EVENT_REPEAT_BIT
    and     t2, a1, t2
    bnez    t2, .Lff_nm_none                /* swallow typematic repeat */
    li      a0, ED_LCTRL_ACT_TOGGLE
    li      a1, 0
    ret
.Lff_nm_none:
    li      a0, ED_LCTRL_ACT_NONE
    li      a1, 0
    ret
.Lff_nm_pass:
    li      a0, ED_LCTRL_ACT_PASS
    ret
#else
    /* --- Modifier focus key (e.g. KEY_LCTRL): rollover-tolerant tap --- */
    lw      t2, ED_LCTRL_OFF_STATE(a0)      /* 0:IDLE, 1:ARMED, 2:PENDING, 3:STRIP */

    beqz    t2, .Llcf_idle
    li      t3, 1
    beq     t2, t3, .Llcf_armed
    li      t3, 2
    beq     t2, t3, .Llcf_pending

    /* --- State 3: STRIPPING (already toggled on rollover; strip mod until up) --- */
    li      t5, ED_KEY_FOCUS_TOGGLE
    bne     t0, t5, .Llcf_strip_pass
    bnez    t1, .Llcf_none
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    j       .Llcf_none

.Llcf_strip_pass:
    li      t5, ~(ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT)
    and     a1, a1, t5
    li      a0, ED_LCTRL_ACT_PASS
    ret

    /* --- State 2: PENDING (buffered arrow key in pending_ev) --- */
.Llcf_pending:
    lw      t3, ED_LCTRL_OFF_PENDING_EV(a0)
    andi    t4, t3, KEY_EVENT_CODE_MASK     /* t4 = pending keycode P */

    /* Case A: focus key released before P -> ROLLOVER (toggle + stripped P) */
    li      t5, ED_KEY_FOCUS_TOGGLE
    bne     t0, t5, .Llcf_pend_chk_p
    bnez    t1, .Llcf_none
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    li      t5, ~(ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT)
    and     a1, t3, t5
    li      a0, ED_LCTRL_ACT_TOGGLE_AND_EV
    ret

.Llcf_pend_chk_p:
    /* Case B: P released or repeated while focus key held -> ENCLOSED CHORD */
    bne     t0, t4, .Llcf_pend_other
    beqz    t1, .Llcf_pend_chord
    li      t5, KEY_EVENT_REPEAT_BIT
    and     t5, a1, t5
    bnez    t5, .Llcf_pend_chord
    j       .Llcf_none

.Llcf_pend_other:
    beqz    t1, .Llcf_none
.Llcf_pend_chord:
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    mv      a1, t3
    li      a0, ED_LCTRL_ACT_PASS
    ret

    /* --- State 1: ARMED (focus key pressed cleanly, no key pressed yet) --- */
.Llcf_armed:
    li      t5, ED_KEY_FOCUS_TOGGLE
    bne     t0, t5, .Llcf_armed_other
    bnez    t1, .Llcf_none
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    li      a0, ED_LCTRL_ACT_TOGGLE
    li      a1, 0
    ret

.Llcf_armed_other:
    beqz    t1, .Llcf_none
    /* Another modifier pressed (0xE0..0xE7): disarm */
    li      t5, KEY_LCTRL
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
    li      t3, 3
    sw      t3, ED_LCTRL_OFF_STATE(a0)
    li      t5, ~(ED_MOD_FOCUS_TOGGLE << KEY_EVENT_MOD_SHIFT)
    and     a1, a1, t5
    li      a0, ED_LCTRL_ACT_TOGGLE_AND_EV
    ret

.Llcf_disarm_pass:
    sw      zero, ED_LCTRL_OFF_STATE(a0)
    li      a0, ED_LCTRL_ACT_PASS
    ret

    /* --- State 0: IDLE --- */
.Llcf_idle:
    li      t5, ED_KEY_FOCUS_TOGGLE
    bne     t0, t5, .Llcf_pass
    beqz    t1, .Llcf_none
    srli    t3, a1, KEY_EVENT_MOD_SHIFT
    andi    t3, t3, (0xFF & ~ED_MOD_FOCUS_TOGGLE)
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
#endif
.size ed_focus_feed, . - ed_focus_feed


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
    /* Table-driven mnemonic lookup (`ed_cmd_table`: 12 B entries: name, id, kind)
     *   t2 = word_start, t3 = word_len, t6 = byte right after word, a0 = arg_p, t0 = *arg_p */
    la      t4, ed_cmd_table
.Lcp_tbl_loop:
    lw      t5, 0(t4)                       /* entry->name_ptr */
    beqz    t5, .Lcp_unknown

    /* Compare t2[0..t3-1] with NUL-terminated t5 */
    mv      a2, t2
    mv      a3, t3
.Lcp_cmp_loop:
    lbu     a4, 0(t5)
    beqz    a3, .Lcp_cmp_end
    lbu     a5, 0(a2)
    bne     a4, a5, .Lcp_tbl_next
    addi    t5, t5, 1
    addi    a2, a2, 1
    addi    a3, a3, -1
    j       .Lcp_cmp_loop

.Lcp_cmp_end:
    bnez    a4, .Lcp_tbl_next               /* table string longer than word */

    /* Matched! Load cmd_id (t4+4) and arg_kind (t4+8) */
    lw      t5, 4(t4)                       /* t5 = cmd_id */
    lw      t1, 8(t4)                       /* t1 = arg_kind: 0=NONE, 1=U32, 2=PAT, 3=REST, 4=OPT_REST */
    beqz    t1, .Lcp_arg_none
    li      t2, 1
    beq     t1, t2, .Lcp_arg_u32
    li      t2, 2
    beq     t1, t2, .Lcp_arg_pat
    li      t2, 3
    beq     t1, t2, .Lcp_arg_rest
    j       .Lcp_arg_opt_rest

.Lcp_tbl_next:
    addi    t4, t4, 12
    j       .Lcp_tbl_loop

/* --- Kind 0: Zero-argument command (reject trailing args) --- */
.Lcp_arg_none:
    bnez    t0, .Lcp_bad_arg
    mv      a0, t5
    ret

/* --- Kind 2: Raw pattern after single space/tab (`f <pat>`, `F <pat>`) --- */
.Lcp_arg_pat:
    lbu     t1, 0(t6)
    beqz    t1, .Lcp_bad_arg
    addi    a1, t6, 1
    lbu     t1, 0(a1)
    beqz    t1, .Lcp_bad_arg
    mv      a0, t5
    ret

/* --- Kind 3: Non-empty rest-of-line after whitespace (`ed <file>`) --- */
.Lcp_arg_rest:
    beqz    t0, .Lcp_bad_arg
    mv      a1, a0
    mv      a0, t5
    ret

/* --- Kind 4: Optional rest-of-line after whitespace (`ls [dir]`) --- */
.Lcp_arg_opt_rest:
    beqz    t0, 1f
    mv      a1, a0
    mv      a0, t5
    ret
1:
    li      a1, 0
    mv      a0, t5
    ret

/* --- Kind 1: Positive unsigned 32-bit decimal (`gl <line>`) --- */
.Lcp_arg_u32:
    beqz    t0, .Lcp_bad_arg
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      t5, 8(sp)                       /* save cmd_id */
    call    _ed_parse_pos_u32               /* a0 = val (0 err), a1 = end_ptr */
    lw      t5, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    beqz    a0, .Lcp_bad_arg
    mv      t4, a0                          /* val */
    mv      a0, a1                          /* end_ptr */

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
    mv      a0, t5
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

.section .rodata.ed_cmd_table, "a", @progbits
.Lcm_save:       .asciz ED_CMD_STR_SAVE
.Lcm_revert:     .asciz ED_CMD_STR_REVERT
.Lcm_edit:       .asciz ED_CMD_STR_EDIT
.Lcm_ls:         .asciz ED_CMD_STR_LS
.Lcm_del_line:   .asciz ED_CMD_STR_DEL_LINE
.Lcm_goto_line:  .asciz ED_CMD_STR_GOTO_LINE
.Lcm_copy:       .asciz ED_CMD_STR_COPY
.Lcm_cut:        .asciz ED_CMD_STR_CUT
.Lcm_paste:      .asciz ED_CMD_STR_PASTE
.Lcm_find_ci:    .asciz ED_CMD_STR_FIND_CI
.Lcm_find_cs:    .asciz ED_CMD_STR_FIND_CS
.balign 4
ed_cmd_table:
    .word .Lcm_save,       ED_CMD_ID_SAVE,       0
    .word .Lcm_revert,     ED_CMD_ID_REVERT,     0
    .word .Lcm_edit,       ED_CMD_ID_EDIT,       3
    .word .Lcm_ls,         ED_CMD_ID_LS,         4
    .word .Lcm_del_line,   ED_CMD_ID_DEL_LINE,   0
    .word .Lcm_goto_line,  ED_CMD_ID_GOTO_LINE,  1
    .word .Lcm_copy,       ED_CMD_ID_COPY,       0
    .word .Lcm_cut,        ED_CMD_ID_CUT,        0
    .word .Lcm_paste,      ED_CMD_ID_PASTE,      0
    .word .Lcm_find_ci,    ED_CMD_ID_FIND_CI,    2
    .word .Lcm_find_cs,    ED_CMD_ID_FIND_CS,    2
    .word 0, 0, 0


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

    /* 4. Left side: " <fname><suffix>" in cols 1..(right_col - 2)
     *    s2 = ED_STATUS_CLEAN (0), ED_STATUS_DIRTY (1), ED_STATUS_READONLY (2) */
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

    /* Select suffix (a5 = ptr, s2 = len) */
    li      a5, 0
    beqz    s2, .Lefs_suf_ready
    li      t1, ED_STATUS_READONLY
    beq     s2, t1, .Lefs_suf_ro
    la      a5, .Lstr_st_dirty
    li      s2, 1
    j       .Lefs_suf_ready
.Lefs_suf_ro:
    la      a5, .Lstr_st_ro
    li      s2, 11

.Lefs_suf_ready:
    add     t5, t0, s2                      /* total_left = fname_len + suf_len */

    addi    t6, s0, 1                       /* dst = out80 + 1 */
    bleu    t5, t4, .Lefs_copy_full

    /* Left-truncate with "..." if max_left >= 3 + suf_len */
    addi    t1, s2, 3
    bltu    t4, t1, .Lefs_ret
    li      t1, '.'
    sb      t1, 0(t6)
    sb      t1, 1(t6)
    sb      t1, 2(t6)
    addi    t6, t6, 3
    addi    t4, t4, -3                      /* remaining slots for tail + suf */
    sub     t4, t4, s2                      /* slots for fname tail */
    sub     t1, t0, t4                      /* skip = fname_len - tail_len */
    add     s1, s1, t1
    mv      t0, t4

.Lefs_copy_full:
    /* Copy t0 bytes from s1 to t6 */
.Lefs_copy_fn:
    beqz    t0, .Lefs_copy_suf
    lbu     t1, 0(s1)
    sb      t1, 0(t6)
    addi    s1, s1, 1
    addi    t6, t6, 1
    addi    t0, t0, -1
    j       .Lefs_copy_fn

.Lefs_copy_suf:
    beqz    s2, .Lefs_ret
    lbu     t1, 0(a5)
    sb      t1, 0(t6)
    addi    a5, a5, 1
    addi    t6, t6, 1
    addi    s2, s2, -1
    j       .Lefs_copy_suf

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

.section .rodata.ed_format_status, "a", @progbits
.Lstr_st_dirty:     .asciz "*"
.Lstr_st_ro:        .asciz " [READONLY]"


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


/* ============================================================================
 * Internal: _ed_hist_load_cstr(a0=cmd, a1=src) -> a0=1
 * ============================================================================
 * Copies NUL-terminated `src` (clamped to ED_CMD_MAX_LEN) into `cmd->buf`,
 * updates `cmd->len` and `cmd->cur` to the copied length, and returns 1.
 * Pure leaf; tail-called by `ed_hist_up` and `ed_hist_down`.
 * ============================================================================ */
.section .text._ed_hist_load_cstr, "ax", @progbits
.type   _ed_hist_load_cstr, @function
_ed_hist_load_cstr:
    addi    t0, a0, ED_CMD_OFF_BUF          /* t0 = dst */
    li      t1, 0                           /* t1 = len */
    li      t2, ED_CMD_MAX_LEN
1:
    bgeu    t1, t2, 2f
    lbu     t3, 0(a1)
    beqz    t3, 2f
    sb      t3, 0(t0)
    addi    t0, t0, 1
    addi    a1, a1, 1
    addi    t1, t1, 1
    j       1b
2:
    sb      zero, 0(t0)
    sw      t1, ED_CMD_OFF_LEN(a0)
    sw      t1, ED_CMD_OFF_CUR(a0)
    li      a0, 1
    ret
.size _ed_hist_load_cstr, . - _ed_hist_load_cstr


/* ============================================================================
 * ed_hist_init(a0=hist) -> (void)
 * ============================================================================ */
.section .text.ed_hist_init, "ax", @progbits
.global ed_hist_init
.type   ed_hist_init, @function
ed_hist_init:
    sw      zero, ED_HIST_OFF_COUNT(a0)
    sw      zero, ED_HIST_OFF_HEAD(a0)
    li      t0, -1
    sw      t0, ED_HIST_OFF_POS(a0)
    sb      zero, ED_HIST_OFF_DRAFT(a0)
    ret
.size ed_hist_init, . - ed_hist_init


/* ============================================================================
 * ed_hist_reset(a0=hist) -> (void)
 * ============================================================================ */
.section .text.ed_hist_reset, "ax", @progbits
.global ed_hist_reset
.type   ed_hist_reset, @function
ed_hist_reset:
    li      t0, -1
    sw      t0, ED_HIST_OFF_POS(a0)
    ret
.size ed_hist_reset, . - ed_hist_reset


/* ============================================================================
 * ed_hist_push(a0=hist, a1=cstr) -> a0=pushed (0/1)
 * ============================================================================
 * Always resets browsing position to live (-1). Skips empty/whitespace-only
 * strings and consecutive exact duplicates; otherwise appends into the
 * internal ring buffer (clamped to ED_CMD_MAX_LEN) and returns 1.
 * ============================================================================ */
.section .text.ed_hist_push, "ax", @progbits
.global ed_hist_push
.type   ed_hist_push, @function
ed_hist_push:
    li      t0, -1
    sw      t0, ED_HIST_OFF_POS(a0)

    /* Skip empty or whitespace-only command */
    mv      t0, a1
1:
    lbu     t1, 0(t0)
    beqz    t1, .Lehp_skip
    li      t2, ' '
    beq     t1, t2, 2f
    li      t2, '\t'
    bne     t1, t2, .Lehp_nonempty
2:
    addi    t0, t0, 1
    j       1b

.Lehp_nonempty:
    /* Skip consecutive exact duplicate */
    lw      t0, ED_HIST_OFF_COUNT(a0)
    beqz    t0, .Lehp_write
    lw      t1, ED_HIST_OFF_HEAD(a0)
    addi    t1, t1, -1
    andi    t1, t1, ED_CMD_HIST_MASK
    li      t2, ED_CMD_HIST_SLOT_SIZE
    mul     t1, t1, t2
    addi    t2, a0, ED_HIST_OFF_SLOTS
    add     t2, t2, t1                      /* t2 = most recent slot */
    mv      t3, a1
.Lehp_cmp:
    lbu     t4, 0(t2)
    lbu     t5, 0(t3)
    bne     t4, t5, .Lehp_write
    beqz    t4, .Lehp_skip                  /* identical */
    addi    t2, t2, 1
    addi    t3, t3, 1
    j       .Lehp_cmp

.Lehp_write:
    lw      t1, ED_HIST_OFF_HEAD(a0)
    li      t2, ED_CMD_HIST_SLOT_SIZE
    mul     t3, t1, t2
    addi    t2, a0, ED_HIST_OFF_SLOTS
    add     t2, t2, t3                      /* t2 = dst slot */
    mv      t3, a1                          /* t3 = src */
    li      t4, 0
    li      t5, ED_CMD_MAX_LEN
.Lehp_copy:
    bgeu    t4, t5, .Lehp_nul
    lbu     t6, 0(t3)
    beqz    t6, .Lehp_nul
    sb      t6, 0(t2)
    addi    t2, t2, 1
    addi    t3, t3, 1
    addi    t4, t4, 1
    j       .Lehp_copy
.Lehp_nul:
    sb      zero, 0(t2)

    addi    t1, t1, 1
    andi    t1, t1, ED_CMD_HIST_MASK
    sw      t1, ED_HIST_OFF_HEAD(a0)

    lw      t0, ED_HIST_OFF_COUNT(a0)
    li      t2, ED_CMD_HIST_ENTRIES
    bgeu    t0, t2, .Lehp_ok
    addi    t0, t0, 1
    sw      t0, ED_HIST_OFF_COUNT(a0)
.Lehp_ok:
    li      a0, 1
    ret

.Lehp_skip:
    li      a0, 0
    ret
.size ed_hist_push, . - ed_hist_push


/* ============================================================================
 * ed_hist_up(a0=hist, a1=cmd) -> a0=changed (0/1)
 * ============================================================================
 * Steps toward older history entries without wrapping (clamps at oldest).
 * Saves `cmd->buf` into `hist->draft` when transitioning from live (-1 -> 0).
 * ============================================================================ */
.section .text.ed_hist_up, "ax", @progbits
.global ed_hist_up
.type   ed_hist_up, @function
ed_hist_up:
    lw      t0, ED_HIST_OFF_COUNT(a0)
    beqz    t0, .Lehu_noop

    lw      t1, ED_HIST_OFF_POS(a0)
    bgez    t1, .Lehu_older

    /* Transition -1 -> 0: save live cmd buffer into hist->draft */
    addi    t2, a0, ED_HIST_OFF_DRAFT       /* dst */
    addi    t3, a1, ED_CMD_OFF_BUF          /* src */
    li      t4, 0
    li      t5, ED_CMD_MAX_LEN
1:
    bgeu    t4, t5, 2f
    lbu     t6, 0(t3)
    beqz    t6, 2f
    sb      t6, 0(t2)
    addi    t2, t2, 1
    addi    t3, t3, 1
    addi    t4, t4, 1
    j       1b
2:
    sb      zero, 0(t2)
    li      t1, 0
    sw      zero, ED_HIST_OFF_POS(a0)
    j       .Lehu_load

.Lehu_older:
    addi    t1, t1, 1
    bgeu    t1, t0, .Lehu_noop              /* already at oldest (no wrap) */
    sw      t1, ED_HIST_OFF_POS(a0)

.Lehu_load:
    lw      t2, ED_HIST_OFF_HEAD(a0)
    addi    t2, t2, -1
    sub     t2, t2, t1
    andi    t2, t2, ED_CMD_HIST_MASK
    li      t3, ED_CMD_HIST_SLOT_SIZE
    mul     t2, t2, t3
    addi    t3, a0, ED_HIST_OFF_SLOTS
    add     t3, t3, t2                      /* t3 = slot_ptr */
    mv      a0, a1                          /* a0 = cmd */
    mv      a1, t3                          /* a1 = slot_ptr */
    j       _ed_hist_load_cstr

.Lehu_noop:
    li      a0, 0
    ret
.size ed_hist_up, . - ed_hist_up


/* ============================================================================
 * ed_hist_down(a0=hist, a1=cmd) -> a0=changed (0/1)
 * ============================================================================
 * Steps toward newer history entries without wrapping; stepping past newest
 * (0 -> -1) restores `hist->draft`.
 * ============================================================================ */
.section .text.ed_hist_down, "ax", @progbits
.global ed_hist_down
.type   ed_hist_down, @function
ed_hist_down:
    lw      t1, ED_HIST_OFF_POS(a0)
    bltz    t1, .Lehd_noop                  /* already live (no wrap) */
    beqz    t1, .Lehd_draft

    addi    t1, t1, -1
    sw      t1, ED_HIST_OFF_POS(a0)

    lw      t2, ED_HIST_OFF_HEAD(a0)
    addi    t2, t2, -1
    sub     t2, t2, t1
    andi    t2, t2, ED_CMD_HIST_MASK
    li      t3, ED_CMD_HIST_SLOT_SIZE
    mul     t2, t2, t3
    addi    t3, a0, ED_HIST_OFF_SLOTS
    add     t3, t3, t2
    mv      a0, a1                          /* a0 = cmd */
    mv      a1, t3                          /* a1 = slot_ptr */
    j       _ed_hist_load_cstr

.Lehd_draft:
    li      t1, -1
    sw      t1, ED_HIST_OFF_POS(a0)
    addi    t2, a0, ED_HIST_OFF_DRAFT
    mv      a0, a1                          /* a0 = cmd */
    mv      a1, t2                          /* a1 = draft_ptr */
    j       _ed_hist_load_cstr

.Lehd_noop:
    li      a0, 0
    ret
.size ed_hist_down, . - ed_hist_down


/* ============================================================================
 * _ed_parse_pos_u32(a0=cstr) -> a0=val (>=1, or 0 on error), a1=end_ptr
 * ============================================================================
 * Parses a positive unsigned 32-bit decimal integer (`1..4294967295`) starting
 * at `cstr`. Returns 0 on empty/non-digit start, value 0, or u32 overflow.
 * Pure leaf; preserves s0-s11.
 * ============================================================================ */
.section .text._ed_parse_pos_u32, "ax", @progbits
.type   _ed_parse_pos_u32, @function
_ed_parse_pos_u32:
    li      t4, 0                           /* val = 0 */
    li      t3, 0                           /* digit_count = 0 */
    li      t6, 10
.Lppu_digits:
    lbu     t0, 0(a0)
    li      t1, '0'
    bltu    t0, t1, .Lppu_done
    li      t1, '9'
    bgtu    t0, t1, .Lppu_done
    sub     t0, t0, t1
    addi    t0, t0, 9                       /* digit = ch - '0' */
    li      t1, 429496729
    bgtu    t4, t1, .Lppu_err
    mul     t1, t4, t6
    add     t2, t1, t0
    bltu    t2, t1, .Lppu_err
    mv      t4, t2
    addi    t3, t3, 1
    addi    a0, a0, 1
    j       .Lppu_digits

.Lppu_done:
    beqz    t3, .Lppu_err
    beqz    t4, .Lppu_err
    mv      a1, a0
    mv      a0, t4
    ret

.Lppu_err:
    mv      a1, a0
    li      a0, 0
    ret
.size _ed_parse_pos_u32, . - _ed_parse_pos_u32


/* ============================================================================
 * ed_parse_args(a0=argc, a1=argv, a2=opts) -> a0=ERR_OK / ERR_INVALID_ARG
 * ============================================================================
 * Parses `ed [--readonly] [--gotoline <line>] <file>` (flags in any order).
 * Zeroes `opts` first; requires exactly one `<file>` argument and a positive
 * decimal u32 (`>= 1`) after `--gotoline`.
 * ============================================================================ */
.section .text.ed_parse_args, "ax", @progbits
.global ed_parse_args
.type   ed_parse_args, @function
ed_parse_args:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                          /* s0 = argc */
    mv      s1, a1                          /* s1 = argv */
    mv      s2, a2                          /* s2 = opts */

    sw      zero, ED_OPTS_OFF_FNAME(s2)
    sw      zero, ED_OPTS_OFF_READONLY(s2)
    sw      zero, ED_OPTS_OFF_GOTOLINE(s2)

    li      s3, 1                           /* s3 = i */
.Lpa_loop:
    bge     s3, s0, .Lpa_done
    slli    t0, s3, 2
    add     t0, s1, t0
    lw      a0, 0(t0)                       /* a0 = argv[i] */

    la      a1, .Lpa_str_readonly
    call    str_eq
    beqz    a0, .Lpa_chk_gotoline
    li      t0, 1
    sw      t0, ED_OPTS_OFF_READONLY(s2)
    addi    s3, s3, 1
    j       .Lpa_loop

.Lpa_chk_gotoline:
    slli    t0, s3, 2
    add     t0, s1, t0
    lw      a0, 0(t0)
    la      a1, .Lpa_str_gotoline
    call    str_eq
    beqz    a0, .Lpa_positional

    addi    s3, s3, 1
    bge     s3, s0, .Lpa_err                /* missing <line> */
    slli    t0, s3, 2
    add     t0, s1, t0
    lw      a0, 0(t0)                       /* argv[i] = <line> */
    call    _ed_parse_pos_u32               /* a0 = val (0 err), a1 = end_ptr */
    beqz    a0, .Lpa_err
    lbu     t0, 0(a1)
    bnez    t0, .Lpa_err                    /* trailing non-digits */
    sw      a0, ED_OPTS_OFF_GOTOLINE(s2)
    addi    s3, s3, 1
    j       .Lpa_loop

.Lpa_positional:
    lw      t0, ED_OPTS_OFF_FNAME(s2)
    bnez    t0, .Lpa_err                    /* extra positional arg */
    slli    t0, s3, 2
    add     t0, s1, t0
    lw      t1, 0(t0)
    sw      t1, ED_OPTS_OFF_FNAME(s2)
    addi    s3, s3, 1
    j       .Lpa_loop

.Lpa_done:
    lw      t0, ED_OPTS_OFF_FNAME(s2)
    bnez    t0, .Lpa_ok
    lw      t1, ED_OPTS_OFF_GOTOLINE(s2)
    bnez    t1, .Lpa_err                    /* --gotoline requires a file */
.Lpa_ok:
    li      a0, ERR_OK
    j       .Lpa_ret

.Lpa_err:
    li      a0, ERR_INVALID_ARG

.Lpa_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size ed_parse_args, . - ed_parse_args

.section .rodata.ed_parse_args, "a", @progbits
.Lpa_str_readonly:  .asciz "--readonly"
.Lpa_str_gotoline:  .asciz "--gotoline"


/* ============================================================================
 * ed_format_switch_cmd(a0=dst, a1=dst_cap, a2=path_cstr, a3=readonly)
 *   -> a0=total_len (>0, incl. '\n', NUL-terminated) or ERR_INVALID_ARG (-2)
 * ============================================================================
 * Formats `ed "<escaped_path>"\n` (or `ed --readonly "<escaped_path>"\n` when
 * `readonly != 0`) into `dst`, escaping `\` -> `\\` and `"` -> `\"` and
 * rejecting control bytes (< 0x20 or >= 0x7F). Enforces both `dst_cap` (incl.
 * NUL) and the 127-char `/sys/cmdqueue` line limit (excl. '\n'). Pure leaf.
 * ============================================================================ */
.section .text.ed_format_switch_cmd, "ax", @progbits
.global ed_format_switch_cmd
.type   ed_format_switch_cmd, @function
ed_format_switch_cmd:
    beqz    a0, .Lfsc_err
    beqz    a2, .Lfsc_err
    lbu     t0, 0(a2)
    beqz    t0, .Lfsc_err

    /* max_cmd_bytes (excl. '\n' and NUL) = min(ED_SWITCH_CMD_MAX_LEN, dst_cap - 2) */
    li      t0, 2
    bltu    a1, t0, .Lfsc_err
    addi    t1, a1, -2
    li      t0, ED_SWITCH_CMD_MAX_LEN
    bleu    t1, t0, 1f
    mv      t1, t0
1:
    add     t2, a0, t1                      /* t2 = exclusive limit for cmd bytes (excl. '\n') */

    /* Select prefix: "ed \"" or "ed --readonly \"" */
    la      t3, .Lfsc_pfx
    beqz    a3, 2f
    la      t3, .Lfsc_pfx_ro
2:
    mv      t4, a0                          /* t4 = out cursor */
.Lfsc_cpy_pfx:
    lbu     t5, 0(t3)
    beqz    t5, .Lfsc_path_loop
    bgeu    t4, t2, .Lfsc_err
    sb      t5, 0(t4)
    addi    t3, t3, 1
    addi    t4, t4, 1
    j       .Lfsc_cpy_pfx

.Lfsc_path_loop:
    lbu     t5, 0(a2)
    beqz    t5, .Lfsc_close
    li      t0, 0x20
    bltu    t5, t0, .Lfsc_err               /* reject control chars */
    li      t0, 0x7F
    bgeu    t5, t0, .Lfsc_err               /* reject DEL / non-ASCII */

    li      t0, '"'
    beq     t5, t0, .Lfsc_esc
    li      t0, '\\'
    bne     t5, t0, .Lfsc_lit

.Lfsc_esc:
    /* Need 2 bytes for '\\' + ch, plus 1 byte later for closing '"' -> t4 + 2 <= t2 */
    addi    t6, t4, 2
    bgtu    t6, t2, .Lfsc_err
    li      t0, '\\'
    sb      t0, 0(t4)
    sb      t5, 1(t4)
    addi    t4, t4, 2
    addi    a2, a2, 1
    j       .Lfsc_path_loop

.Lfsc_lit:
    bgeu    t4, t2, .Lfsc_err
    sb      t5, 0(t4)
    addi    t4, t4, 1
    addi    a2, a2, 1
    j       .Lfsc_path_loop

.Lfsc_close:
    bgeu    t4, t2, .Lfsc_err               /* need 1 byte for closing '"' within limit */
    li      t0, '"'
    sb      t0, 0(t4)
    li      t0, '\n'
    sb      t0, 1(t4)
    sb      zero, 2(t4)
    addi    t4, t4, 2
    sub     a0, t4, a0                      /* total_len incl. '\n' */
    ret

.Lfsc_err:
    li      a0, ERR_INVALID_ARG
    ret
.size ed_format_switch_cmd, . - ed_format_switch_cmd

.section .rodata.ed_format_switch_cmd, "a", @progbits
.Lfsc_pfx:          .asciz "ed \""
.Lfsc_pfx_ro:       .asciz "ed --readonly \""


/* ============================================================================
 * ed_ls_format_row(a0=out80, a1=name_cstr, a2=is_dir, a3=size_u32) -> (void)
 * ============================================================================
 * Formats exactly 80 space-padded bytes into `out80` (no NUL past byte 79):
 *   - Leading space at col 0, `name_cstr` starting at col 1 (capped at 64 chars).
 *   - If `is_dir != 0`: appends `'/'` immediately after name.
 *   - If `is_dir == 0`: formats decimal `size_u32` right-aligned ending at col 78
 *     (leaving a trailing space at col 79).
 * ============================================================================ */
.section .text.ed_ls_format_row, "ax", @progbits
.global ed_ls_format_row
.type   ed_ls_format_row, @function
ed_ls_format_row:
    addi    sp, sp, -48                     /* 0..15: dec scratch, 16..47: saved regs */
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)

    mv      s0, a0                          /* s0 = out80 */
    mv      s1, a2                          /* s1 = is_dir */
    mv      s2, a3                          /* s2 = size_u32 */

    /* 1. Space-fill out80[0..79] */
    mv      t0, s0
    addi    t1, s0, ED_UI_COLS
    li      t2, ' '
.Llfr_fill:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    bltu    t0, t1, .Llfr_fill

    /* 2. Copy name starting at col 1 (max 64 bytes so size never overlaps) */
    beqz    a1, .Llfr_size
    addi    t0, s0, 1
    addi    t1, s0, 65
.Llfr_name:
    bgeu    t0, t1, .Llfr_name_done
    lbu     t2, 0(a1)
    beqz    t2, .Llfr_name_done
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    a1, a1, 1
    j       .Llfr_name

.Llfr_name_done:
    beqz    s1, .Llfr_size
    li      t2, '/'
    sb      t2, 0(t0)
    j       .Llfr_ret

    /* 3. Regular file: right-align decimal size ending at col 78 (start = 79 - len) */
.Llfr_size:
    mv      a0, sp
    mv      a1, s2
    call    _ed_fmt_u32                     /* a0 = end ptr in 0(sp).. */
    sub     t0, a0, sp                      /* t0 = dec_len */
    li      t1, ED_UI_COLS - 1
    sub     t1, t1, t0                      /* t1 = start_col (79 - dec_len) */
    add     t2, s0, t1                      /* dst */
    mv      t3, sp                          /* src */
.Llfr_cpy_sz:
    bgeu    t3, a0, .Llfr_ret
    lbu     t4, 0(t3)
    sb      t4, 0(t2)
    addi    t3, t3, 1
    addi    t2, t2, 1
    j       .Llfr_cpy_sz

.Llfr_ret:
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size ed_ls_format_row, . - ed_ls_format_row


/* ============================================================================
 * ed_ls_format_bar(a0=out80, a1=dir_path_cstr, a2=msg_cstr_or_0) -> (void)
 * ============================================================================
 * Formats row 58 (reverse-video bar) for the modal `ls` browser:
 *   - If `msg_cstr_or_0 != 0`: displays `" <msg>"` (truncated at col 79).
 *   - Else: displays `" <dir_path>"` in cols 1..78, left-truncating with `"..."`
 *     if `strlen(dir_path) > 78`.
 * Pure leaf.
 * ============================================================================ */
.section .text.ed_ls_format_bar, "ax", @progbits
.global ed_ls_format_bar
.type   ed_ls_format_bar, @function
ed_ls_format_bar:
    /* 1. Space-fill out80[0..79] */
    mv      t0, a0
    addi    t1, a0, ED_UI_COLS
    li      t2, ' '
.Llfb_fill:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    bltu    t0, t1, .Llfb_fill

    /* 2. Transient message mode? */
    beqz    a2, .Llfb_path
    addi    t0, a0, 1
    addi    t1, a0, ED_UI_COLS
.Llfb_msg:
    bgeu    t0, t1, .Llfb_ret
    lbu     t2, 0(a2)
    beqz    t2, .Llfb_ret
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    a2, a2, 1
    j       .Llfb_msg

    /* 3. Directory path mode (max 78 cols: cols 1..78) */
.Llfb_path:
    beqz    a1, .Llfb_ret
    mv      t0, a1
.Llfb_plen:
    lbu     t1, 0(t0)
    beqz    t1, .Llfb_plen_done
    addi    t0, t0, 1
    j       .Llfb_plen
.Llfb_plen_done:
    sub     t0, t0, a1                      /* t0 = path_len */
    addi    t2, a0, 1                       /* t2 = dst */
    li      t3, ED_UI_COLS - 2              /* 78 */
    bleu    t0, t3, .Llfb_cpy

    /* Left-truncate: "..." + last 75 chars */
    li      t1, '.'
    sb      t1, 0(t2)
    sb      t1, 1(t2)
    sb      t1, 2(t2)
    addi    t2, t2, 3
    addi    t4, t3, -3                      /* 75 */
    sub     t5, t0, t4                      /* skip = path_len - 75 */
    add     a1, a1, t5
    mv      t0, t4

.Llfb_cpy:
    beqz    t0, .Llfb_ret
    lbu     t1, 0(a1)
    sb      t1, 0(t2)
    addi    a1, a1, 1
    addi    t2, t2, 1
    addi    t0, t0, -1
    j       .Llfb_cpy

.Llfb_ret:
    ret
.size ed_ls_format_bar, . - ed_ls_format_bar
