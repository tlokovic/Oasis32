/*
 * ============================================================================
 * Oasis32 `ed` Text Editor — Pure UI State Machines & Formatters (`ed_ui`)
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Safe for `#include` in `.S` assembly and Tier 1 unit tests (`ed_ui_test.S`).
 * ============================================================================
 */

#ifndef OASIS32_ED_UI_H
#define OASIS32_ED_UI_H

#define ED_UI_COLS              80

/* Rollover-tolerant Left-Ctrl tap state (`ed_lctrl_t`, 8 bytes, 4-byte aligned) */
#define ED_LCTRL_OFF_STATE      0x00    /* 0=IDLE, 1=ARMED, 2=PENDING, 3=STRIPPING */
#define ED_LCTRL_OFF_PENDING_EV 0x04    /* Buffered arrow key_event while PENDING */
#define ED_LCTRL_SIZE           8

/* Actions returned by `ed_lctrl_feed(state_ptr, key_event)` in a0 */
#define ED_LCTRL_ACT_NONE           0   /* Event consumed / buffered */
#define ED_LCTRL_ACT_PASS           1   /* Dispatch event in a1 normally */
#define ED_LCTRL_ACT_TOGGLE         2   /* Toggle focus (clean tap) */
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
#define ED_CMD_ID_QUIT          4       /* q */
#define ED_CMD_ID_QUIT_FORCE    5       /* qq */
#define ED_CMD_ID_DEL_LINE      6       /* dl */
#define ED_CMD_ID_GOTO_LINE     7       /* gl <line_1based> */
#define ED_CMD_ID_COPY          8       /* c */
#define ED_CMD_ID_CUT           9       /* x */
#define ED_CMD_ID_PASTE         10      /* v */
#define ED_CMD_ID_FIND_CI       11      /* f <pattern> (case-insensitive) */
#define ED_CMD_ID_FIND_CS       12      /* F <pattern> (case-sensitive) */

#define ED_FIND_MSG_BUF_SIZE    48      /* "Found match <u32> chars backward\0" */

#endif /* OASIS32_ED_UI_H */
