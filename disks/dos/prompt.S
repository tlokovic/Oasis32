/*
 * ============================================================================
 * Oasis32 DOS — Command Prompt Pane & 16-Entry History (Rows 58..59)
 * ============================================================================
 * Manages the 2-row command prompt area (`160` cells), a configurable prompt
 * prefix string (default `"> "`, may be empty `""`), a 127-character insert-
 * mode edit buffer, hardware cursor placement, and a 16-entry circular command
 * history buffer with in-progress draft preservation.
 *
 * Reference: docs/DOS.md §5.1
 * ============================================================================
 */

#include "dos_defs.h"

.section .text

/* ============================================================================
 * Internal: dos_strcpy_len(a0 = dst, a1 = src) -> a0 = length copied
 *   Copies a NUL-terminated string (at most DOS_CMD_MAX_LEN chars) and writes
 *   the trailing NUL. Leaf function.
 * ============================================================================ */
dos_strcpy_len:
    li      t0, 0
    li      t1, DOS_CMD_MAX_LEN
.Lstrcpy_loop:
    bgeu    t0, t1, .Lstrcpy_nul
    lbu     t2, 0(a1)
    beqz    t2, .Lstrcpy_nul
    sb      t2, 0(a0)
    addi    a0, a0, 1
    addi    a1, a1, 1
    addi    t0, t0, 1
    j       .Lstrcpy_loop
.Lstrcpy_nul:
    sb      zero, 0(a0)
    mv      a0, t0
    ret

/* ============================================================================
 * Internal: dos_streq(a0 = s1, a1 = s2) -> a0 = 1 if equal, 0 if different
 *   Leaf function.
 * ============================================================================ */
dos_streq:
.Lstreq_loop:
    lbu     t0, 0(a0)
    lbu     t1, 0(a1)
    bne     t0, t1, .Lstreq_ne
    beqz    t0, .Lstreq_eq
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       .Lstreq_loop
.Lstreq_eq:
    li      a0, 1
    ret
.Lstreq_ne:
    li      a0, 0
    ret

/* ============================================================================
 * Public: dos_prompt_update_cursor()
 *   Positions the BIOS hardware cursor at `dos_prompt_prefix_len +
 *   dos_cmd_cursor` within rows 58..59.
 * ============================================================================ */
.global dos_prompt_update_cursor
.type   dos_prompt_update_cursor, @function
dos_prompt_update_cursor:
    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lcur_done

    la      t0, dos_prompt_prefix_len
    lw      t0, 0(t0)
    la      t1, dos_cmd_cursor
    lw      t1, 0(t1)
    add     t0, t0, t1                  /* cell = prefix_len + cursor */

    li      t2, DOS_PROMPT_CELLS - 1    /* clamp to 159 (row 59, col 79) */
    bleu    t0, t2, 1f
    mv      t0, t2
1:
    li      t2, DOS_COLS
    bltu    t0, t2, .Lcur_row0
    sub     a0, t0, t2                  /* col = cell - 80 */
    li      a1, DOS_PROMPT_ROW + 1      /* row = 59 */
    j       .Lcur_set
.Lcur_row0:
    mv      a0, t0                      /* col = cell */
    li      a1, DOS_PROMPT_ROW          /* row = 58 */
.Lcur_set:
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
.Lcur_done:
    ret

/* ============================================================================
 * Public: dos_prompt_render()
 *   Renders `<prompt_prefix><cmd_buf>` into `VIDEO_TEXT_BUF_BASE` rows 58..59
 *   (zero-filling trailing cells) and updates the hardware cursor position.
 * ============================================================================ */
.global dos_prompt_render
.type   dos_prompt_render, @function
dos_prompt_render:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lpr_ret

    li      t0, VIDEO_TEXT_BUF_BASE + (DOS_PROMPT_ROW * DOS_COLS)
    li      t1, 0                       /* cell index 0..159 */
    li      t2, DOS_PROMPT_CELLS

    /* 1. Copy configurable prompt prefix */
    la      t3, dos_prompt_prefix_ptr
    lw      t3, 0(t3)
    la      t4, dos_prompt_prefix_len
    lw      t4, 0(t4)
.Lpr_prefix:
    beqz    t4, .Lpr_cmd_start
    bgeu    t1, t2, .Lpr_zero_tail
    lbu     t5, 0(t3)
    sb      t5, 0(t0)
    addi    t3, t3, 1
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t4, t4, -1
    j       .Lpr_prefix

    /* 2. Copy current command buffer */
.Lpr_cmd_start:
    la      t3, dos_cmd_buf
    la      t4, dos_cmd_len
    lw      t4, 0(t4)
.Lpr_cmd:
    beqz    t4, .Lpr_zero_tail
    bgeu    t1, t2, .Lpr_cursor
    lbu     t5, 0(t3)
    sb      t5, 0(t0)
    addi    t3, t3, 1
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t4, t4, -1
    j       .Lpr_cmd

    /* 3. Zero-fill remaining cells in rows 58..59 */
.Lpr_zero_tail:
    bgeu    t1, t2, .Lpr_cursor
    sb      zero, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       .Lpr_zero_tail

.Lpr_cursor:
    call    dos_prompt_update_cursor

.Lpr_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_prompt_set_prefix(a0 = cstr_ptr)
 *   Sets the prompt prefix string (may point to an empty string `""`) and
 *   caches its length (clamped to `DOS_PROMPT_PREFIX_MAX` = 32).
 * ============================================================================ */
.global dos_prompt_set_prefix
.type   dos_prompt_set_prefix, @function
dos_prompt_set_prefix:
    la      t0, dos_prompt_prefix_ptr
    sw      a0, 0(t0)

    li      t1, 0
    li      t2, DOS_PROMPT_PREFIX_MAX
.Lset_pfx_len:
    bgeu    t1, t2, .Lset_pfx_store
    lbu     t3, 0(a0)
    beqz    t3, .Lset_pfx_store
    addi    a0, a0, 1
    addi    t1, t1, 1
    j       .Lset_pfx_len
.Lset_pfx_store:
    la      t0, dos_prompt_prefix_len
    sw      t1, 0(t0)
    ret

/* ============================================================================
 * Public: dos_prompt_get_prefix() -> a0 = ptr, a1 = len
 * ============================================================================ */
.global dos_prompt_get_prefix
.type   dos_prompt_get_prefix, @function
dos_prompt_get_prefix:
    la      t0, dos_prompt_prefix_ptr
    lw      a0, 0(t0)
    la      t1, dos_prompt_prefix_len
    lw      a1, 0(t1)
    ret

/* ============================================================================
 * Public: dos_prompt_init()
 *   Initializes prompt prefix to default `"> "`, clears edit buffer, and
 *   resets history state.
 * ============================================================================ */
.global dos_prompt_init
.type   dos_prompt_init, @function
dos_prompt_init:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      a0, str_default_prompt
    call    dos_prompt_set_prefix

    la      t0, dos_cmd_buf
    sb      zero, 0(t0)
    la      t0, dos_cmd_len
    sw      zero, 0(t0)
    la      t0, dos_cmd_cursor
    sw      zero, 0(t0)

    la      t0, dos_hist_count
    sw      zero, 0(t0)
    la      t0, dos_hist_head
    sw      zero, 0(t0)
    li      t1, -1
    la      t0, dos_hist_pos
    sw      t1, 0(t0)
    la      t0, dos_draft_buf
    sb      zero, 0(t0)

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_prompt_insert(a0 = ascii_ch)
 *   Inserts one character at `dos_cmd_cursor` (insert mode) if len < 127.
 * ============================================================================ */
.global dos_prompt_insert
.type   dos_prompt_insert, @function
dos_prompt_insert:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_cmd_len
    lw      t1, 0(t0)
    li      t2, DOS_CMD_MAX_LEN
    bgeu    t1, t2, .Lins_done

    la      t3, dos_cmd_cursor
    lw      t4, 0(t3)                   /* cursor */
    la      t5, dos_cmd_buf

    /* Shift buf[cursor .. len] right by 1 (including trailing NUL) */
    mv      t6, t1                      /* i = len */
.Lins_shift:
    bltu    t6, t4, .Lins_put
    add     a1, t5, t6
    lbu     a2, 0(a1)
    sb      a2, 1(a1)
    beqz    t6, .Lins_put               /* avoid unsigned underflow if cursor==0 */
    addi    t6, t6, -1
    j       .Lins_shift

.Lins_put:
    add     a1, t5, t4
    sb      a0, 0(a1)
    addi    t1, t1, 1
    sw      t1, 0(t0)                   /* len++ */
    addi    t4, t4, 1
    sw      t4, 0(t3)                   /* cursor++ */
    call    dos_prompt_render

.Lins_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_prompt_backspace()
 *   Deletes the character immediately to the left of `dos_cmd_cursor`.
 * ============================================================================ */
.global dos_prompt_backspace
.type   dos_prompt_backspace, @function
dos_prompt_backspace:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_cmd_cursor
    lw      t1, 0(t0)
    beqz    t1, .Lbs_done

    la      t2, dos_cmd_len
    lw      t3, 0(t2)
    la      t4, dos_cmd_buf

    /* Shift buf[cursor .. len] left by 1 (including trailing NUL) */
    mv      t5, t1                      /* i = cursor */
.Lbs_shift:
    bgtu    t5, t3, .Lbs_upd
    add     a0, t4, t5
    lbu     a1, 0(a0)
    sb      a1, -1(a0)
    addi    t5, t5, 1
    j       .Lbs_shift

.Lbs_upd:
    addi    t1, t1, -1
    sw      t1, 0(t0)                   /* cursor-- */
    addi    t3, t3, -1
    sw      t3, 0(t2)                   /* len-- */
    call    dos_prompt_render

.Lbs_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_prompt_delete()
 *   Deletes the character under `dos_cmd_cursor`.
 * ============================================================================ */
.global dos_prompt_delete
.type   dos_prompt_delete, @function
dos_prompt_delete:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_cmd_cursor
    lw      t1, 0(t0)
    la      t2, dos_cmd_len
    lw      t3, 0(t2)
    bgeu    t1, t3, .Ldel_done

    la      t4, dos_cmd_buf
    addi    t5, t1, 1                   /* i = cursor + 1 */
.Ldel_shift:
    bgtu    t5, t3, .Ldel_upd
    add     a0, t4, t5
    lbu     a1, 0(a0)
    sb      a1, -1(a0)
    addi    t5, t5, 1
    j       .Ldel_shift

.Ldel_upd:
    addi    t3, t3, -1
    sw      t3, 0(t2)                   /* len-- */
    call    dos_prompt_render

.Ldel_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: Cursor Movement — Left / Right / Home / End
 * ============================================================================ */
.global dos_prompt_left
.type   dos_prompt_left, @function
dos_prompt_left:
    la      t0, dos_cmd_cursor
    lw      t1, 0(t0)
    beqz    t1, 1f
    addi    t1, t1, -1
    sw      t1, 0(t0)
    j       dos_prompt_update_cursor
1:
    ret

.global dos_prompt_right
.type   dos_prompt_right, @function
dos_prompt_right:
    la      t0, dos_cmd_cursor
    lw      t1, 0(t0)
    la      t2, dos_cmd_len
    lw      t3, 0(t2)
    bgeu    t1, t3, 1f
    addi    t1, t1, 1
    sw      t1, 0(t0)
    j       dos_prompt_update_cursor
1:
    ret

.global dos_prompt_home
.type   dos_prompt_home, @function
dos_prompt_home:
    la      t0, dos_cmd_cursor
    lw      t1, 0(t0)
    beqz    t1, 1f
    sw      zero, 0(t0)
    j       dos_prompt_update_cursor
1:
    ret

.global dos_prompt_end
.type   dos_prompt_end, @function
dos_prompt_end:
    la      t0, dos_cmd_cursor
    lw      t1, 0(t0)
    la      t2, dos_cmd_len
    lw      t3, 0(t2)
    beq     t1, t3, 1f
    sw      t3, 0(t0)
    j       dos_prompt_update_cursor
1:
    ret

/* ============================================================================
 * Public: dos_prompt_clear()
 *   Clears the current command line (Esc or post-Enter) and exits history
 *   browsing mode.
 * ============================================================================ */
.global dos_prompt_clear
.type   dos_prompt_clear, @function
dos_prompt_clear:
    la      t0, dos_cmd_buf
    sb      zero, 0(t0)
    la      t0, dos_cmd_len
    sw      zero, 0(t0)
    la      t0, dos_cmd_cursor
    sw      zero, 0(t0)
    li      t1, -1
    la      t0, dos_hist_pos
    sw      t1, 0(t0)
    j       dos_prompt_render

/* ============================================================================
 * Internal: dos_prompt_load_hist_slot(a0 = age 0..count-1)
 *   Copies history entry at `age` (0 = newest) into `dos_cmd_buf` and moves
 *   cursor to end of line.
 * ============================================================================ */
dos_prompt_load_hist_slot:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_hist_head
    lw      t0, 0(t0)
    addi    t0, t0, -1
    sub     t0, t0, a0
    andi    t0, t0, DOS_HIST_MASK       /* slot = (head - 1 - age) & 15 */
    slli    t0, t0, 7                   /* slot * 128 */
    la      a1, dos_hist_buf
    add     a1, a1, t0
    la      a0, dos_cmd_buf
    call    dos_strcpy_len              /* a0 = len */

    la      t0, dos_cmd_len
    sw      a0, 0(t0)
    la      t0, dos_cmd_cursor
    sw      a0, 0(t0)
    call    dos_prompt_render

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_prompt_hist_up()
 *   Navigates to an older history entry, preserving the current in-progress
 *   draft when entering history browsing from live edit (`dos_hist_pos == -1`).
 * ============================================================================ */
.global dos_prompt_hist_up
.type   dos_prompt_hist_up, @function
dos_prompt_hist_up:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_resp_mode
    lw      t0, 0(t0)
    bnez    t0, .Lhup_done              /* disabled in response-input mode */

    la      t0, dos_hist_count
    lw      t1, 0(t0)
    beqz    t1, .Lhup_done

    la      t2, dos_hist_pos
    lw      t3, 0(t2)
    bgez    t3, .Lhup_older

    /* Transition -1 -> 0: save in-progress draft first */
    la      a0, dos_draft_buf
    la      a1, dos_cmd_buf
    call    dos_strcpy_len
    la      t2, dos_hist_pos
    sw      zero, 0(t2)
    li      a0, 0
    call    dos_prompt_load_hist_slot
    j       .Lhup_done

.Lhup_older:
    addi    t3, t3, 1
    bgeu    t3, t1, .Lhup_done          /* already at oldest entry */
    sw      t3, 0(t2)
    mv      a0, t3
    call    dos_prompt_load_hist_slot

.Lhup_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_prompt_hist_down()
 *   Navigates to a newer history entry, restoring the saved draft when
 *   stepping past the newest entry (`dos_hist_pos == 0 -> -1`).
 * ============================================================================ */
.global dos_prompt_hist_down
.type   dos_prompt_hist_down, @function
dos_prompt_hist_down:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_resp_mode
    lw      t0, 0(t0)
    bnez    t0, .Lhdown_done            /* disabled in response-input mode */

    la      t0, dos_hist_pos
    lw      t1, 0(t0)
    bltz    t1, .Lhdown_done            /* not browsing history */

    beqz    t1, .Lhdown_restore_draft

    addi    t1, t1, -1
    sw      t1, 0(t0)
    mv      a0, t1
    call    dos_prompt_load_hist_slot
    j       .Lhdown_done

.Lhdown_restore_draft:
    li      t1, -1
    sw      t1, 0(t0)
    la      a0, dos_cmd_buf
    la      a1, dos_draft_buf
    call    dos_strcpy_len              /* a0 = draft len */
    la      t0, dos_cmd_len
    sw      a0, 0(t0)
    la      t0, dos_cmd_cursor
    sw      a0, 0(t0)
    call    dos_prompt_render

.Lhdown_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_prompt_hist_push(a0 = cstr_ptr)
 *   Appends a non-empty command to the 16-entry circular history buffer,
 *   skipping consecutive duplicates.
 * ============================================================================ */
.global dos_prompt_hist_push
.type   dos_prompt_hist_push, @function
dos_prompt_hist_push:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    /* Skip empty string */
    lbu     t0, 0(s0)
    beqz    t0, .Lhpush_done

    /* Skip if identical to most recent entry */
    la      t0, dos_hist_count
    lw      t1, 0(t0)
    beqz    t1, .Lhpush_write
    la      t2, dos_hist_head
    lw      t2, 0(t2)
    addi    t2, t2, -1
    andi    t2, t2, DOS_HIST_MASK
    slli    t2, t2, 7
    la      a1, dos_hist_buf
    add     a1, a1, t2
    mv      a0, s0
    call    dos_streq
    bnez    a0, .Lhpush_done

.Lhpush_write:
    la      t2, dos_hist_head
    lw      t3, 0(t2)
    slli    t4, t3, 7
    la      a0, dos_hist_buf
    add     a0, a0, t4
    mv      a1, s0
    call    dos_strcpy_len

    la      t2, dos_hist_head
    lw      t3, 0(t2)
    addi    t3, t3, 1
    andi    t3, t3, DOS_HIST_MASK
    sw      t3, 0(t2)

    la      t0, dos_hist_count
    lw      t1, 0(t0)
    li      t4, DOS_HIST_ENTRIES
    bgeu    t1, t4, .Lhpush_done
    addi    t1, t1, 1
    sw      t1, 0(t0)

.Lhpush_done:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_prompt_take_cmd(a0 = dst_buf) -> a0 = len (0 if empty)
 *   If `dos_cmd_len > 0`, copies the current command into `dst_buf`, pushes
 *   it to history, clears the prompt, and returns its length. If empty, does
 *   nothing and returns 0.
 * ============================================================================ */
.global dos_prompt_take_cmd
.type   dos_prompt_take_cmd, @function
dos_prompt_take_cmd:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    mv      s0, a0

    la      t0, dos_cmd_len
    lw      t1, 0(t0)
    beqz    t1, .Ltake_empty

    mv      a0, s0
    la      a1, dos_cmd_buf
    call    dos_strcpy_len
    mv      s1, a0                      /* save len */

    mv      a0, s0
    call    dos_prompt_hist_push
    call    dos_prompt_clear

    mv      a0, s1
    j       .Ltake_done

.Ltake_empty:
    li      a0, 0
.Ltake_done:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_set_response_enabled(a0 = enabled, a1 = prompt_cstr) -> ERR_OK
 *   Enables or disables interactive response-input mode (`docs/DOS.md §5.1`):
 *     - Enabling saves the user's in-progress shell type-ahead line & prompt
 *       prefix, optionally sets a custom prompt prefix (`a1 != 0`), clears
 *       the edit pane, and enables Enter (with empty Enter allowed & no
 *       shell history pollution).
 *     - Disabling restores the saved prompt prefix & type-ahead line.
 * ============================================================================ */
.global dos_set_response_enabled
.type   dos_set_response_enabled, @function
dos_set_response_enabled:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a1

    beqz    a0, .Lsre_disable

    /* Enable response-input mode */
    la      t0, dos_resp_mode
    lw      t1, 0(t0)
    bnez    t1, .Lsre_set_pfx           /* already in response mode */

    /* Save current shell type-ahead state */
    la      t2, dos_prompt_prefix_ptr
    lw      t2, 0(t2)
    la      t3, dos_resp_saved_prefix_ptr
    sw      t2, 0(t3)

    la      a0, dos_resp_saved_cmd_buf
    la      a1, dos_cmd_buf
    call    dos_strcpy_len

    la      t2, dos_cmd_len
    lw      t2, 0(t2)
    la      t3, dos_resp_saved_cmd_len
    sw      t2, 0(t3)

    la      t2, dos_cmd_cursor
    lw      t2, 0(t2)
    la      t3, dos_resp_saved_cmd_cursor
    sw      t2, 0(t3)

    la      t2, dos_hist_pos
    lw      t2, 0(t2)
    la      t3, dos_resp_saved_hist_pos
    sw      t2, 0(t3)

    li      t1, 1
    la      t0, dos_resp_mode
    sw      t1, 0(t0)
    la      t0, dos_resp_pending_ready
    sw      zero, 0(t0)

.Lsre_set_pfx:
    beqz    s0, .Lsre_clear_edit
    /* Copy caller's custom prefix into resident buffer (<= 32 chars + NUL) */
    la      t0, dos_resp_prefix_buf
    mv      t1, s0
    li      t2, 0
    li      t3, DOS_PROMPT_PREFIX_MAX
1:
    bgeu    t2, t3, 2f
    lbu     t4, 0(t1)
    beqz    t4, 2f
    sb      t4, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t2, t2, 1
    j       1b
2:
    sb      zero, 0(t0)
    la      a0, dos_resp_prefix_buf
    call    dos_prompt_set_prefix

.Lsre_clear_edit:
    call    dos_prompt_clear
    li      a0, ERR_OK
    j       .Lsre_ret

.Lsre_disable:
    la      t0, dos_resp_mode
    lw      t1, 0(t0)
    beqz    t1, .Lsre_ok

    sw      zero, 0(t0)
    la      t0, dos_resp_pending_ready
    sw      zero, 0(t0)

    /* Restore saved shell prompt prefix and type-ahead line */
    la      t0, dos_resp_saved_prefix_ptr
    lw      a0, 0(t0)
    call    dos_prompt_set_prefix

    la      a0, dos_cmd_buf
    la      a1, dos_resp_saved_cmd_buf
    call    dos_strcpy_len

    la      t0, dos_resp_saved_cmd_len
    lw      t0, 0(t0)
    la      t1, dos_cmd_len
    sw      t0, 0(t1)

    la      t0, dos_resp_saved_cmd_cursor
    lw      t0, 0(t0)
    la      t1, dos_cmd_cursor
    sw      t0, 0(t1)

    la      t0, dos_resp_saved_hist_pos
    lw      t0, 0(t0)
    la      t1, dos_hist_pos
    sw      t0, 0(t1)

    call    dos_prompt_render

.Lsre_ok:
    li      a0, ERR_OK

.Lsre_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Internal: dos_prompt_latch_response()
 *   Called by `dos_poll_ui` when Enter is pressed in response-input mode.
 *   Latches `dos_cmd_buf` (even if empty!) into the 1-line pending buffer
 *   without pushing to shell history, and clears the edit pane.
 * ============================================================================ */
.global dos_prompt_latch_response
.type   dos_prompt_latch_response, @function
dos_prompt_latch_response:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_resp_pending_ready
    lw      t1, 0(t0)
    bnez    t1, .Llatch_done            /* already latched; wait for consumer */

    la      a0, dos_resp_pending_buf
    la      a1, dos_cmd_buf
    call    dos_strcpy_len
    la      t0, dos_resp_pending_len
    sw      a0, 0(t0)
    li      t1, 1
    la      t0, dos_resp_pending_ready
    sw      t1, 0(t0)

    call    dos_prompt_clear

.Llatch_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_try_read_response(a0 = dst_buf, a1 = dst_size)
 *         -> a0 = len (>= 0), ERR_EMPTY (-3), or ERR_INVALID_ARG (-2)
 *   Non-blocking: services UI once, then consumes the pending response if one
 *   is latched.
 * ============================================================================ */
.global dos_try_read_response
.type   dos_try_read_response, @function
dos_try_read_response:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    beqz    a0, .Ltrr_invalid
    beqz    a1, .Ltrr_invalid
    la      t0, dos_resp_mode
    lw      t0, 0(t0)
    beqz    t0, .Ltrr_invalid

    mv      s0, a0
    mv      s1, a1

    li      a0, 0
    call    dos_poll_ui

    la      t0, dos_resp_pending_ready
    lw      t1, 0(t0)
    beqz    t1, .Ltrr_empty

    /* Check dst_size >= pending_len + 1 before consuming latch */
    la      t2, dos_resp_pending_len
    lw      t2, 0(t2)
    addi    t3, t2, 1
    bltu    s1, t3, .Ltrr_invalid

    sw      zero, 0(t0)                 /* consume latch */

    mv      a0, s0
    la      a1, dos_resp_pending_buf
    mv      a2, s1
    call    str_copy
    j       .Ltrr_ret

.Ltrr_empty:
    li      a0, ERR_EMPTY
    j       .Ltrr_ret

.Ltrr_invalid:
    li      a0, ERR_INVALID_ARG

.Ltrr_ret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_read_response(a0 = dst_buf, a1 = dst_size) -> a0 = len or < 0
 *   Blocking: paces at 60 Hz VSYNC while polling UI until a response is
 *   submitted via Enter.
 * ============================================================================ */
.global dos_read_response
.type   dos_read_response, @function
dos_read_response:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    mv      s0, a0
    mv      s1, a1

.Lrr_loop:
    mv      a0, s0
    mv      a1, s1
    call    dos_try_read_response
    li      t0, ERR_EMPTY
    bne     a0, t0, .Lrr_done
    li      a7, BIOS_VIDEO_WAIT_VSYNC
    ecall
    j       .Lrr_loop

.Lrr_done:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_busy_enter(a0 = default_label_cstr_or_0)
 *   Enters busy-spinner prompt mode (`<label> <spinner> `) before launching a
 *   DOS executable. Copies `default_label_cstr` (clamped to DOS_BUSY_LABEL_MAX,
 *   or "busy" if NULL/empty) into `dos_busy_default_label`, resets the spinner
 *   timer, and renders the prompt.
 * ============================================================================ */
.global dos_busy_enter
.type   dos_busy_enter, @function
dos_busy_enter:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* Copy default label into dos_busy_default_label */
    bnez    a0, 1f
    la      a0, str_busy_fallback
1:
    lbu     t0, 0(a0)
    bnez    t0, 2f
    la      a0, str_busy_fallback
2:
    la      t0, dos_busy_default_label
    li      t1, 0
    li      t2, DOS_BUSY_LABEL_MAX
3:
    bgeu    t1, t2, 4f
    lbu     t3, 0(a0)
    beqz    t3, 4f
    sb      t3, 0(t0)
    addi    a0, a0, 1
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       3b
4:
    sb      zero, 0(t0)

    /* Initialize busy state and spinner timestamp */
    li      t0, 1
    la      t1, dos_busy_active
    sw      t0, 0(t1)
    la      t1, dos_busy_spin_idx
    sw      zero, 0(t1)

    li      a7, BIOS_TIME_US
    ecall
    la      t1, dos_busy_last_us
    sw      a0, 0(t1)

    /* Format & render initial busy prompt using default label */
    li      a0, 0
    call    dos_busy_set_label

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_busy_exit()
 *   Exits busy-spinner mode on executable return and restores the idle `> `
 *   shell prompt.
 * ============================================================================ */
.global dos_busy_exit
.type   dos_busy_exit, @function
dos_busy_exit:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_busy_active
    sw      zero, 0(t0)

    la      a0, str_default_prompt
    call    dos_prompt_set_prefix
    call    dos_prompt_render

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_busy_set_label(a0 = label_cstr_or_0) -> a0 = ERR_OK
 *   Formats `dos_busy_prefix_buf` as `<label> <spinner> ` (reverting to
 *   `dos_busy_default_label` if `label` is NULL or empty). If busy mode is
 *   active and response mode is inactive, updates and re-renders the prompt.
 * ============================================================================ */
.global dos_busy_set_label
.type   dos_busy_set_label, @function
dos_busy_set_label:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    beqz    a0, .Lbsl_use_default
    lbu     t0, 0(a0)
    bnez    t0, .Lbsl_copy
.Lbsl_use_default:
    la      a0, dos_busy_default_label

.Lbsl_copy:
    la      t0, dos_busy_prefix_buf
    li      t1, 0
    li      t2, DOS_BUSY_LABEL_MAX
1:
    bgeu    t1, t2, 2f
    lbu     t3, 0(a0)
    beqz    t3, 2f
    sb      t3, 0(t0)
    addi    a0, a0, 1
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       1b
2:
    /* Append " <spinner> \0" and record spinner column (t1 + 1) */
    li      t3, ' '
    sb      t3, 0(t0)

    la      t4, dos_busy_spin_idx
    lw      t4, 0(t4)
    andi    t4, t4, 3
    la      t5, str_busy_spinner
    add     t5, t5, t4
    lbu     t5, 0(t5)
    sb      t5, 1(t0)

    sb      t3, 2(t0)
    sb      zero, 3(t0)

    addi    t1, t1, 1
    la      t4, dos_busy_spin_pos
    sw      t1, 0(t4)

    /* Apply immediately if busy mode is active and response mode is off */
    la      t0, dos_busy_active
    lw      t0, 0(t0)
    beqz    t0, .Lbsl_done
    la      t0, dos_resp_mode
    lw      t0, 0(t0)
    bnez    t0, .Lbsl_done

    la      a0, dos_busy_prefix_buf
    call    dos_prompt_set_prefix
    call    dos_prompt_render

.Lbsl_done:
    li      a0, ERR_OK
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_busy_tick()
 *   Advances the rotating busy spinner (`|`, `/`, `-`, `\`) every
 *   `DOS_BUSY_SPIN_INTERVAL_US` (125 ms) while an executable is running with
 *   DOS UI enabled and response mode inactive. Leaf-fast when idle.
 * ============================================================================ */
.global dos_busy_tick
.type   dos_busy_tick, @function
dos_busy_tick:
    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lbt_ret
    la      t0, dos_busy_active
    lw      t0, 0(t0)
    beqz    t0, .Lbt_ret
    la      t0, dos_resp_mode
    lw      t0, 0(t0)
    bnez    t0, .Lbt_ret

    li      a7, BIOS_TIME_US
    ecall
    la      t0, dos_busy_last_us
    lw      t1, 0(t0)
    sub     t2, a0, t1                  /* unsigned wrap-safe elapsed us */
    li      t3, DOS_BUSY_SPIN_INTERVAL_US
    bltu    t2, t3, .Lbt_ret

    sw      a0, 0(t0)                   /* update last_us */

    la      t0, dos_busy_spin_idx
    lw      t1, 0(t0)
    addi    t1, t1, 1
    andi    t1, t1, 3
    sw      t1, 0(t0)

    la      t2, str_busy_spinner
    add     t2, t2, t1
    lbu     t2, 0(t2)                   /* new spinner ASCII char */

    la      t3, dos_busy_spin_pos
    lw      t3, 0(t3)
    la      t4, dos_busy_prefix_buf
    add     t4, t4, t3
    sb      t2, 0(t4)

    li      t4, VIDEO_TEXT_BUF_BASE + (DOS_PROMPT_ROW * DOS_COLS)
    add     t4, t4, t3
    sb      t2, 0(t4)

.Lbt_ret:
    ret

/* ============================================================================
 * Read-Only Defaults & State
 * ============================================================================ */
.section .rodata
str_default_prompt:
    .asciz  "> "
str_busy_spinner:
    .ascii  "|/-\\"
str_busy_fallback:
    .asciz  "busy"

.section .bss
.balign 4
dos_prompt_prefix_ptr:
    .word   0
dos_prompt_prefix_len:
    .word   0
dos_cmd_len:
    .word   0
dos_cmd_cursor:
    .word   0
dos_hist_count:
    .word   0
dos_hist_head:
    .word   0
dos_hist_pos:
    .word   0
.global dos_resp_mode
dos_resp_mode:
    .word   0
dos_resp_saved_prefix_ptr:
    .word   0
dos_resp_saved_cmd_len:
    .word   0
dos_resp_saved_cmd_cursor:
    .word   0
dos_resp_saved_hist_pos:
    .word   0
.global dos_resp_pending_ready
dos_resp_pending_ready:
    .word   0
dos_resp_pending_len:
    .word   0
dos_cmd_buf:
    .space  DOS_CMD_BUF_SIZE
dos_draft_buf:
    .space  DOS_CMD_BUF_SIZE
dos_resp_saved_cmd_buf:
    .space  DOS_CMD_BUF_SIZE
dos_resp_pending_buf:
    .space  DOS_CMD_BUF_SIZE
dos_resp_prefix_buf:
    .space  DOS_PROMPT_PREFIX_MAX + 4
.balign 4
dos_busy_active:
    .word   0
dos_busy_spin_idx:
    .word   0
dos_busy_spin_pos:
    .word   0
dos_busy_last_us:
    .word   0
dos_busy_default_label:
    .space  DOS_BUSY_LABEL_MAX + 4
dos_busy_prefix_buf:
    .space  DOS_PROMPT_PREFIX_MAX + 4
dos_hist_buf:
    .space  DOS_HIST_SIZE
