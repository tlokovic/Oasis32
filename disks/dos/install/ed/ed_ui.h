/*
 * ============================================================================
 * Oasis32 `ed` Text Editor — Pure UI State Machines & Formatters (`ed_ui`)
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Safe for `#include` in `.S` assembly and Tier 1 unit tests (`ed_ui_test.S`).
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a5; preserves s0-s11, sp, gp, tp; 16-byte aligned sp.
 *
 * Functions (`ed_ui.S`):
 *   ed_focus_feed(a0 = state_ptr, a1 = key_event)
 *       -> a0 = ED_LCTRL_ACT_*, a1 = key_event (valid for PASS / TOGGLE_AND_EV)
 *   ed_cmd_clear(a0 = cmd) -> (void)
 *   ed_cmd_insert(a0 = cmd, a1 = ch) -> a0 = changed (0/1)
 *   ed_cmd_backspace(a0 = cmd) -> a0 = changed (0/1)
 *   ed_cmd_delete(a0 = cmd) -> a0 = changed (0/1)
 *   ed_cmd_render(a0 = cmd, a1 = out80) -> a0 = screen_cursor_col (2..79)
 *       Writes exactly 80 bytes ("> " + cmd text + space padding) to `out80`.
 *   ed_cmd_parse(a0 = cstr) -> a0 = ED_CMD_ID_*, a1 = arg_val_or_ptr
 *       For GOTO_LINE: a1 = 1-based line number.
 *       For FIND_CI / FIND_CS: a1 = pointer to non-empty pattern inside `cstr`.
 *       For EDIT: a1 = pointer to first non-whitespace char of `<file>` in `cstr`.
 *       For LS: a1 = 0 (bare `ls`) or pointer to first non-whitespace char of `<dir>`.
 *   ed_format_switch_cmd(a0 = dst, a1 = dst_cap, a2 = path_cstr, a3 = readonly)
 *       -> a0 = total_len (> 0, incl. '\n', NUL-terminated) or ERR_INVALID_ARG
 *       Formats `ed [--readonly] "<escaped_path>"\n` enforcing the 127-char
 *       `/sys/cmdqueue` line limit (excluding '\n') and `dst_cap` (incl. NUL).
 *   ed_ls_format_row(a0 = out80, a1 = name_cstr, a2 = is_dir, a3 = size_u32)
 *       -> (void)
 *       Writes exactly 80 space-padded bytes: `" <name>/"` for directories, or
 *       `" <name>"` left-aligned with decimal `size_u32` right-aligned at col 78.
 *   ed_ls_format_bar(a0 = out80, a1 = dir_path_cstr, a2 = msg_cstr_or_0)
 *       -> (void)
 *       Writes exactly 80 space-padded bytes for row 58: `" <msg>"` if `msg != 0`,
 *       else `" <dir_path>"` (left-truncated with `"..."` if > 78 chars).
 *   ed_format_status(a0 = out80, a1 = fname_cstr, a2 = status_mode,
 *                    a3 = line_1based, a4 = col_1based, a5 = msg_cstr_or_0)
 *       -> (void)
 *       Writes exactly 80 bytes to `out80` (`status_mode` is ED_STATUS_*).
 *       When `msg_cstr_or_0 != 0`, displays the transient status message
 *       instead of the filename/mode banner; exact column padding is an
 *       internal layout detail.
 *   ed_fmt_find_msg(a0 = dst, a1 = dist, a2 = is_backward) -> (void)
 *       Writes NUL-terminated find-match message into `dst` (size >=
 *       ED_FIND_MSG_BUF_SIZE).
 *   ed_hist_init(a0 = hist) -> (void)
 *   ed_hist_reset(a0 = hist) -> (void)
 *   ed_hist_push(a0 = hist, a1 = cstr) -> a0 = pushed (0/1)
 *   ed_hist_up(a0 = hist, a1 = cmd) -> a0 = changed (0/1)
 *   ed_hist_down(a0 = hist, a1 = cmd) -> a0 = changed (0/1)
 *   ed_parse_args(a0 = argc, a1 = argv, a2 = opts)
 *       -> a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 *       Parses `ed [--readonly] [--gotoline <line>] [path]` (flags in any
 *       order; `<line>` must be a decimal integer >= 1 and requires `[path]`).
 * ============================================================================
 */

#ifndef OASIS32_ED_UI_H
#define OASIS32_ED_UI_H

#include "ed_config.h"

#define ED_UI_COLS              80

/* Focus-toggle detector state (`ed_focus_t`, 8 bytes, 4-byte aligned) */
#define ED_LCTRL_OFF_STATE      0x00    /* 0=IDLE, 1=ARMED, 2=PENDING, 3=STRIPPING */
#define ED_LCTRL_OFF_PENDING_EV 0x04    /* Buffered arrow key_event while PENDING */
#define ED_LCTRL_SIZE           8

/* Actions returned by `ed_focus_feed(state_ptr, key_event)` in a0 */
#define ED_LCTRL_ACT_NONE           0   /* Event consumed / buffered */
#define ED_LCTRL_ACT_PASS           1   /* Dispatch event in a1 normally */
#define ED_LCTRL_ACT_TOGGLE         2   /* Toggle focus */
#define ED_LCTRL_ACT_TOGGLE_AND_EV  3   /* Rollover: toggle focus, then dispatch a1 */

/* 1-row command bar: "> " (cols 0..1) + up to 77 chars (cols 2..78),
 * leaving col 79 valid for the hardware cursor at cur == 77. */
#define ED_CMD_PREFIX_LEN       2
#define ED_CMD_MAX_LEN          77

#define ED_CMD_OFF_LEN          0x00    /* u32: current length (0..77) */
#define ED_CMD_OFF_CUR          0x04    /* u32: cursor index (0..len) */
#define ED_CMD_OFF_BUF          0x08    /* char[80]: NUL-terminated buffer */
#define ED_CMD_SIZE             88

/* Command IDs returned by `ed_cmd_parse` */
#define ED_CMD_ID_EMPTY         0
#define ED_CMD_ID_UNKNOWN       1
#define ED_CMD_ID_BAD_ARG       2
#define ED_CMD_ID_SAVE          3       /* s */
#define ED_CMD_ID_REVERT        4       /* rev */
#define ED_CMD_ID_EDIT          5       /* ed <file> */
#define ED_CMD_ID_DEL_LINE      6       /* dl */
#define ED_CMD_ID_GOTO_LINE     7       /* gl <line_1based> */
#define ED_CMD_ID_COPY          8       /* c */
#define ED_CMD_ID_CUT           9       /* x */
#define ED_CMD_ID_PASTE         10      /* v */
#define ED_CMD_ID_FIND_CI       11      /* f <pattern> (case-insensitive) */
#define ED_CMD_ID_FIND_CS       12      /* F <pattern> (case-sensitive) */
#define ED_CMD_ID_LS            13      /* ls [dir] */

#define ED_FIND_MSG_BUF_SIZE    48      /* "Found match <u32> chars backward\0" */
#define ED_SWITCH_CMD_MAX_LEN   127     /* DOS `/sys/cmdqueue` line limit excl. '\n' */
#define ED_SWITCH_CMD_BUF_CAP   130     /* 127 + '\n' + '\0' + 1 pad */

/* Status-bar mode passed in a2 to `ed_format_status` */
#define ED_STATUS_CLEAN         0       /* No suffix */
#define ED_STATUS_DIRTY         1       /* "*" suffix */
#define ED_STATUS_READONLY      2       /* " [READONLY]" suffix */

/* Command-bar history (`ed_hist_t`, 4-byte aligned, internal ring buffer with
 * non-wrapping Up/Down navigation and saved live draft). */
#define ED_CMD_HIST_SLOT_SIZE   80      /* 77 chars + NUL + 2 pad */
#define ED_CMD_HIST_MASK        (ED_CMD_HIST_ENTRIES - 1)

#define ED_HIST_OFF_COUNT       0x00    /* u32: stored entries (0..ED_CMD_HIST_ENTRIES) */
#define ED_HIST_OFF_HEAD        0x04    /* u32: next write slot (0..ED_CMD_HIST_ENTRIES-1) */
#define ED_HIST_OFF_POS         0x08    /* s32: -1 = live draft, 0 = newest, count-1 = oldest */
#define ED_HIST_OFF_DRAFT       0x0C    /* char[80]: saved live draft */
#define ED_HIST_OFF_SLOTS       (ED_HIST_OFF_DRAFT + ED_CMD_HIST_SLOT_SIZE)
#define ED_HIST_SIZE            (ED_HIST_OFF_SLOTS + (ED_CMD_HIST_ENTRIES * ED_CMD_HIST_SLOT_SIZE))

/* Parsed CLI options (`ed_cli_opts_t`, 12 bytes, 4-byte aligned) */
#define ED_OPTS_OFF_FNAME       0x00    /* const char *: [path] (0 = CWD browser) */
#define ED_OPTS_OFF_READONLY    0x04    /* u32: 0 or 1 */
#define ED_OPTS_OFF_GOTOLINE    0x08    /* u32: 0 = unset, else 1-based >= 1 */
#define ED_OPTS_SIZE            12

#endif /* OASIS32_ED_UI_H */
