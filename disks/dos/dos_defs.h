/*
 * ============================================================================
 * Oasis32 DOS — Internal Implementation Constants
 * ============================================================================
 * Private geometry, buffer sizes, and key-modifier masks for `disks/dos`.
 * Shared OS syscall / "OAEX" ABI definitions will live under `lib/dos/` once
 * Milestone 5 introduces the resident OS syscall interface.
 *
 * RULE: Pure #define integer/hex expressions and C-style comments only.
 *
 * Reference: docs/DOS.md §5 & §8
 * ============================================================================
 */

#ifndef OASIS32_DOS_DEFS_H
#define OASIS32_DOS_DEFS_H

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"

/* ----------------------------------------------------------------------------
 * Split-Pane Display Geometry (80x60 Text Overlay)
 *   Rows  0..56 : Console Output Pane (57 rows)
 *   Row   57    : Separator / Title Bar (1 row)
 *   Rows 58..59 : Command Prompt Pane (2 rows = 160 cells)
 * ---------------------------------------------------------------------------- */
#define DOS_COLS                    VIDEO_TEXT_COLS     /* 80 */
#define DOS_CONSOLE_ROWS            57                  /* rows 0..56 */
#define DOS_SEP_ROW                 57                  /* row 57 */
#define DOS_PROMPT_ROW              58                  /* rows 58..59 */
#define DOS_PROMPT_ROWS             2
#define DOS_PROMPT_CELLS            (DOS_PROMPT_ROWS * DOS_COLS) /* 160 */

/* ----------------------------------------------------------------------------
 * Console Scrollback Ring Buffer (200 pre-wrapped 80-col visual rows)
 * ---------------------------------------------------------------------------- */
#define DOS_SCROLLBACK_ROWS         200
#define DOS_SCROLLBACK_SIZE         (DOS_SCROLLBACK_ROWS * DOS_COLS) /* 16,000 B */
#define DOS_PAGE_SCROLL_LINES       28                  /* half of 57-row pane */

/* ----------------------------------------------------------------------------
 * Command Prompt & History Buffers
 *   Max command length: 127 chars + NUL = 128 bytes.
 *   Max prompt prefix length: 32 chars (32 + 127 = 159 < 160 cells, so the
 *   hardware edit cursor always stays within rows 58..59).
 * ---------------------------------------------------------------------------- */
#define DOS_CMD_MAX_LEN             127
#define DOS_CMD_BUF_SIZE            128
#define DOS_PROMPT_PREFIX_MAX       32
#define DOS_HIST_ENTRIES            16                  /* power of 2 */
#define DOS_HIST_MASK               (DOS_HIST_ENTRIES - 1)
#define DOS_HIST_SIZE               (DOS_HIST_ENTRIES * DOS_CMD_BUF_SIZE) /* 2,048 B */

/* ----------------------------------------------------------------------------
 * UI Visual Defaults
 * ---------------------------------------------------------------------------- */
#define DOS_SEP_FILL_CHAR           0x20                /* ASCII space (reverse video) */
#define DOS_SEP_CWD_COL             1                   /* CWD starts at col 1 */
#define DOS_SEP_TITLE_END_COL       78                  /* Title ends at col 78 (incl.) */
#define DOS_SEP_GAP_COLS            2                   /* Min spaces between CWD & title */
#define DOS_CURSOR_BLINK_FRAMES     30                  /* 0.5 s @ 60 Hz */

/* ----------------------------------------------------------------------------
 * Disk Partition Map & Transient Program Area (docs/DOS.md §2 & §3.1)
 * ---------------------------------------------------------------------------- */
#define DOS_OAEX_RAM_BASE           0x20010000  /* 64 KB resident DOS window */
#define DOS_RECOVERY_FS_SUPER_LBA   128         /* Recovery OAFS volume (64 KB) */
#define DOS_USER_FS_SUPER_LBA       65536       /* User OAFS volume (32 MiB) */
#define DOS_RECOVERY_FS_MAX_SECTORS (DOS_USER_FS_SUPER_LBA - DOS_RECOVERY_FS_SUPER_LBA)

/* ----------------------------------------------------------------------------
 * Disk Lifecycle States (docs/DOS.md §7.2)
 * ---------------------------------------------------------------------------- */
#define DOS_DISK_NONE               0   /* No SD card seated (<no disk>) */
#define DOS_DISK_MOUNTED            1   /* Valid OasisFS mounted (live CWD) */
#define DOS_DISK_UNFORMATTED        2   /* Card ready, no OAFS (<unformatted>) */
#define DOS_DISK_ERROR              3   /* Init/open I/O error (<disk error>) */
#define DOS_DISK_UNMOUNTED          4   /* Swapped while OAEX ran (<unmounted>) */

/* ----------------------------------------------------------------------------
 * Command Line Tokenization Limits
 * ---------------------------------------------------------------------------- */
#define DOS_MAX_ARGS                8
#define DOS_ARG_BUF_SIZE            128

/* ----------------------------------------------------------------------------
 * Keyboard Modifier Masks
 * ---------------------------------------------------------------------------- */
#define DOS_MOD_CTRL_MASK           (KEY_MOD_LCTRL | KEY_MOD_RCTRL)
#define DOS_MOD_ALT_GUI_MASK        (KEY_MOD_LALT | KEY_MOD_RALT | KEY_MOD_LGUI | KEY_MOD_RGUI)
#define DOS_MOD_NON_SHIFT_MASK      (DOS_MOD_CTRL_MASK | DOS_MOD_ALT_GUI_MASK)

#endif /* OASIS32_DOS_DEFS_H */
