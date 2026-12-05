/*
 * ============================================================================
 * Oasis32 DOS — Public OS ABI & "OAEX" Executable Constants
 * ============================================================================
 * Shared definitions for Oasis32 DOS resident syscalls (`a7 >= 0x0100`),
 * Transient Program Area ("OAEX") memory bounds, executable header format,
 * and fixed SD card volume boundaries.
 *
 * RULE: Pure #define integer/hex expressions and C-style comments only
 *       (safe for direct #include in `.S` assembly and `.ld.S` linker scripts).
 *
 * Reference: docs/DOS.md §2, §4.2, §6
 * ============================================================================
 */

#ifndef OASIS32_DOS_ABI_H
#define OASIS32_DOS_ABI_H

#include "abi/memory_map.h"
#include "abi/bios_abi.h"

/* ----------------------------------------------------------------------------
 * Transient Program Area ("OAEX" Executable Memory Window)
 *   Resident Oasis32 DOS occupies 64 KB at [0x2000_0000, 0x2000_FFFF].
 *   Hosted "OAEX" executables load at OAEX_RAM_BASE (0x2001_0000) and share
 *   the downward-growing user stack at USER_STACK_TOP (0x2007_2000).
 * ---------------------------------------------------------------------------- */
#define OAEX_RAM_BASE               0x20010000
#define OAEX_RAM_SIZE               (USER_STACK_TOP - OAEX_RAM_BASE) /* 392 KB */

/* ----------------------------------------------------------------------------
 * "OAEX" Executable Binary Header (32 bytes, structurally identical to "OA32")
 * ---------------------------------------------------------------------------- */
#define OAEX_HEADER_MAGIC           0x5845414F  /* ASCII "OAEX" little-endian */
#define OAEX_HEADER_SIZE            32
#define OAEX_HEADER_OFF_MAGIC       0x00        /* uint32_t: OAEX_HEADER_MAGIC */
#define OAEX_HEADER_OFF_LOAD_ADDR   0x04        /* uint32_t: >= OAEX_RAM_BASE */
#define OAEX_HEADER_OFF_ENTRY_ADDR  0x08        /* uint32_t: 2-byte aligned */
#define OAEX_HEADER_OFF_PAYLOAD_SZ  0x0C        /* uint32_t: payload bytes */
#define OAEX_HEADER_OFF_CRC32       0x10        /* uint32_t: IEEE 802.3 CRC-32 */
#define OAEX_HEADER_OFF_RESERVED    0x14        /* 12 bytes: reserved (zero) */
#define OAEX_HEADER_OFF_PAYLOAD     0x20        /* start of raw payload bytes */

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

/* Console & Split-Pane UI */
#define DOS_CONSOLE_PUTS            0x0110      /* (a0=cstr) -> ERR_OK / < 0 */
#define DOS_SET_GUI_ENABLED         0x0111      /* (a0=0|1) -> ERR_OK */

/* Interactive Response Input (Command Pane) */
#define DOS_RESPONSE_SET_ENABLED    0x0120      /* (a0=0|1, a1=prompt_cstr|0) -> ERR_OK / < 0 */
#define DOS_RESPONSE_READ           0x0121      /* (a0=dst, a1=size) -> len / < 0 */
#define DOS_RESPONSE_TRY_READ       0x0122      /* (a0=dst, a1=size) -> len / ERR_EMPTY / < 0 */

/* Current Working Directory */
#define DOS_GET_CWD                 0x0130      /* (a0=dst, a1=size) -> len / < 0 */
#define DOS_SET_CWD                 0x0131      /* (a0=path_cstr) -> ERR_OK / < 0 */

#endif /* OASIS32_DOS_ABI_H */
