/*
 * ============================================================================
 * Oasis32 DOS — Public OS ABI & DOS Executable Constants
 * ============================================================================
 * Shared definitions for Oasis32 DOS resident syscalls (`a7 >= 0x0100`),
 * Transient Program Area (DOS executable) memory bounds, executable header
 * format (magic `"OAEX"`), and fixed SD card volume boundaries.
 *
 * RULE: Pure #define integer/hex expressions and C-style comments only
 *       (safe for direct #include in `.S` assembly and `.ld.S` linker scripts).
 *
 * Reference: docs/helpfiles/dos-abi.txt, docs/helpfiles/exe-format.txt
 * ============================================================================
 */

#ifndef OASIS32_DOS_ABI_H
#define OASIS32_DOS_ABI_H

#include "abi/memory_map.h"
#include "abi/bios_abi.h"

/* ----------------------------------------------------------------------------
 * Transient Program Area (DOS Executable Memory Window)
 *   Resident Oasis32 DOS occupies 64 KB at [0x2000_0000, 0x2000_FFFF].
 *   Hosted DOS executables load at DOS_EXE_RAM_BASE (0x2001_0000) and share
 *   the downward-growing user stack at USER_STACK_TOP (0x2007_2000).
 * ---------------------------------------------------------------------------- */
#define DOS_EXE_RAM_BASE            0x20010000
#define DOS_EXE_RAM_SIZE            (USER_STACK_TOP - DOS_EXE_RAM_BASE) /* 392 KB */

/* ----------------------------------------------------------------------------
 * DOS Executable Binary Header (32 bytes, structurally identical to boot header)
 * ---------------------------------------------------------------------------- */
#define DOS_EXE_HEADER_MAGIC        0x5845414F  /* ASCII "OAEX" little-endian */
#define DOS_EXE_HEADER_SIZE         32
#define DOS_EXE_HEADER_OFF_MAGIC    0x00        /* uint32_t: DOS_EXE_HEADER_MAGIC */
#define DOS_EXE_HEADER_OFF_LOAD_ADDR  0x04      /* uint32_t: >= DOS_EXE_RAM_BASE */
#define DOS_EXE_HEADER_OFF_ENTRY_ADDR 0x08      /* uint32_t: 2-byte aligned */
#define DOS_EXE_HEADER_OFF_PAYLOAD_SZ 0x0C      /* uint32_t: payload bytes */
#define DOS_EXE_HEADER_OFF_CRC32    0x10        /* uint32_t: IEEE 802.3 CRC-32 */
#define DOS_EXE_HEADER_OFF_RESERVED 0x14        /* 12 bytes: reserved (zero) */
#define DOS_EXE_HEADER_OFF_PAYLOAD  0x20        /* start of raw payload bytes */

/* ----------------------------------------------------------------------------
 * Fixed SD Card User Volume Start LBA
 * ---------------------------------------------------------------------------- */
#define DOS_USER_FS_SUPER_LBA       65536       /* User OasisFS volume (32 MiB) */

/* ----------------------------------------------------------------------------
 * Resident OS Syscall IDs (`a7 >= OS_SVC_BASE = 0x0100`, 16-ID blocks)
 * ---------------------------------------------------------------------------- */
#define DOS_BLK_SYS                 0x0100
#define DOS_BLK_CONSOLE             0x0110
#define DOS_BLK_RESPONSE            0x0120
#define DOS_BLK_CWD                 0x0130

/* System / Cooperative Servicing */
#define DOS_SYS_YIELD               0x0100      /* () -> ERR_OK */
#define DOS_SYS_VERSION             0x0101      /* () -> (maj<<16)|(min<<8)|pat */

/* Console & Split-Pane UI */
#define DOS_CONSOLE_PUTS            0x0110      /* (a0=cstr) -> ERR_OK / < 0 */
#define DOS_SET_GUI_ENABLED         0x0111      /* (a0=0|1) -> ERR_OK */
#define DOS_CONSOLE_CLEAR           0x0112      /* () -> ERR_OK */
#define DOS_UI_SET_BUSY_PROMPT      0x0113      /* (a0=label_cstr|0) -> ERR_OK / < 0 */
#define DOS_GET_GUI_ENABLED         0x0114      /* () -> 0|1 */

/* Interactive Response Input (Command Pane) */
#define DOS_RESPONSE_SET_ENABLED    0x0120      /* (a0=0|1, a1=prompt_cstr|0) -> ERR_OK / < 0 */
#define DOS_RESPONSE_READ           0x0121      /* (a0=dst, a1=size) -> len / < 0 */
#define DOS_RESPONSE_TRY_READ       0x0122      /* (a0=dst, a1=size) -> len / ERR_EMPTY / < 0 */

/* Current Working Directory */
#define DOS_GET_CWD                 0x0130      /* (a0=dst, a1=size) -> len / < 0 */
#define DOS_SET_CWD                 0x0131      /* (a0=path_cstr) -> ERR_OK / < 0 */

/* ----------------------------------------------------------------------------
 * Standard File Paths (Command Queue, Error Log & Clipboard)
 * ---------------------------------------------------------------------------- */
#define DOS_CMDQUEUE_PATH           "/tmp/cmdqueue"
#define DOS_ERROR_LOG_PATH          "/tmp/error"
#define DOS_CLIPBOARD_PATH          "/tmp/clipboard"

#endif /* OASIS32_DOS_ABI_H */
