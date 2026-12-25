/*
 * ============================================================================
 * Oasis32 `ed` Text Editor — Centralized Keybindings & Command Mnemonics
 * ============================================================================
 * Single source of truth for compile-time keybindings, modifier masks, and
 * command-bar mnemonics. Edit this file and rebuild to experiment with
 * alternate keys (including non-modifier focus keys like KEY_CAPSLOCK or
 * KEY_ESC) or command names of any length.
 *
 * RULE: Pure #define expressions / string literals and C-style comments only
 *       (safe for `#include` in `.S` assembly and Tier 1 unit tests).
 * ============================================================================
 */

#ifndef OASIS32_ED_CONFIG_H
#define OASIS32_ED_CONFIG_H

#include "abi/devices.h"
#include "abi/keycodes.h"

/* ----------------------------------------------------------------------------
 * Command-Bar Focus Key (enters command bar from edit viewport; no-op in cmd)
 *
 * Examples to try:
 *   1) Caps Lock (default, non-modifier immediate press; BIOS ignores CapsLock):
 *        #define ED_KEY_FOCUS_TOGGLE     KEY_CAPSLOCK
 *        #define ED_MOD_FOCUS_TOGGLE     0
 *   2) Left Ctrl (rollover-tolerant modifier tap):
 *        #define ED_KEY_FOCUS_TOGGLE     KEY_LCTRL
 *        #define ED_MOD_FOCUS_TOGGLE     KEY_MOD_LCTRL
 * ---------------------------------------------------------------------------- */
#define ED_KEY_FOCUS_TOGGLE         KEY_CAPSLOCK
#define ED_MOD_FOCUS_TOGGLE         0

/* Immediate quit shortcut from edit viewport (set KEY_NONE to disable);
 * in the command bar, KEY_ESC exits the command bar back to the edit viewport. */
#define ED_KEY_QUIT_SHORTCUT        KEY_ESC

/* ----------------------------------------------------------------------------
 * Edit-Window Modifier Chords
 * ---------------------------------------------------------------------------- */
/* Selection modifier (held with navigation keys) */
#define ED_MOD_SELECT               (KEY_MOD_LSHIFT | KEY_MOD_RSHIFT)

/* Manual viewport scroll (without moving logical cursor) */
#define ED_MOD_SCROLL               (KEY_MOD_LCTRL | KEY_MOD_RCTRL)
#define ED_MOD_SCROLL_FAST          (KEY_MOD_LSHIFT | KEY_MOD_RSHIFT)
#define ED_KEY_SCROLL_UP            KEY_UP
#define ED_KEY_SCROLL_DOWN          KEY_DOWN
#define ED_KEY_SCROLL_LEFT          KEY_LEFT
#define ED_KEY_SCROLL_RIGHT         KEY_RIGHT
#define ED_SCROLL_FAST_STEP         8

/* Edit-window Ctrl chords (inactive in command bar) */
#define ED_MOD_CTRL_ACTION          (KEY_MOD_LCTRL | KEY_MOD_RCTRL)
#define ED_KEY_SAVE                 KEY_S
#define ED_KEY_COPY                 KEY_C
#define ED_KEY_CUT                  KEY_X
#define ED_KEY_PASTE                KEY_V
#define ED_KEY_UNDO_CTRL            KEY_Z
#define ED_KEY_REDO_CTRL            KEY_Y
#define ED_KEY_LS                   KEY_L

/* Undo / Redo & Search Match Navigation */
#define ED_MOD_ALT_ACTION           (KEY_MOD_LALT | KEY_MOD_RALT)
#define ED_KEY_UNDO                 KEY_LEFT
#define ED_KEY_REDO                 KEY_RIGHT
#define ED_KEY_FIND_PREV            KEY_UP
#define ED_KEY_FIND_NEXT            KEY_DOWN

/* ----------------------------------------------------------------------------
 * Command-Bar Mnemonics (arbitrary-length ASCII strings, case-sensitive)
 * ---------------------------------------------------------------------------- */
#define ED_CMD_STR_SAVE             "s"
#define ED_CMD_STR_REVERT           "rev"
#define ED_CMD_STR_EDIT             "ed"
#define ED_CMD_STR_LS               "ls"
#define ED_CMD_STR_DEL_LINE         "dl"
#define ED_CMD_STR_GOTO_LINE        "gl"
#define ED_CMD_STR_COPY             "c"
#define ED_CMD_STR_CUT              "x"
#define ED_CMD_STR_PASTE            "v"
#define ED_CMD_STR_FIND_CI          "f"
#define ED_CMD_STR_FIND_CS          "F"

/* ----------------------------------------------------------------------------
 * RAM Budget & Behavior Knobs
 * ---------------------------------------------------------------------------- */
#define ED_TEXT_CAP                 262144      /* 256 KB text slab */
#define ED_HIST_CAP                 65536       /*  64 KB undo/redo ring */
#define ED_IO_BUF_SIZE              512         /* File / clipboard chunk buffer */
#define ED_PAGE_STEP                29          /* Half of 58-row viewport */
#define ED_CMD_HIST_ENTRIES         16          /* Command history depth (power of 2) */
#define ED_LS_MAX_ENTRIES           128         /* Modal `ls` browser entry cap */
#define ED_CURSOR_BLINK_FRAMES      20
#define ED_CMD_ENTER_RETURNS_FOCUS  1

#endif /* OASIS32_ED_CONFIG_H */
