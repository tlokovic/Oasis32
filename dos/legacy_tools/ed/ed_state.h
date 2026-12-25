/*
 * ============================================================================
 * Oasis32 `ed` Text Editor — Pure LRU View-State Cache (`ed_state`)
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Safe for `#include` in `.S` assembly and Tier 1 unit tests (`ed_state_test.S`).
 *
 * Manages an in-memory / on-disk fixed-format LRU table for `/tmp/ed_state`:
 *   Header (16 bytes, 4-byte aligned):
 *     0x00 : magic    (u32: 0x54534445, ASCII "EDST" little-endian)
 *     0x04 : version  (u32: ED_STATE_VERSION = 1)
 *     0x08 : count    (u32: 0..ED_STATE_MAX_ENTRIES)
 *     0x0C : reserved (u32: 0)
 *   Entries (count entries, MRU at index 0 .. LRU at index count-1):
 *     0x00 : cur_pos  (u32: logical byte offset of cursor)
 *     0x04 : top_pos  (u32: byte offset of top visible line)
 *     0x08 : view_col (u32: horizontal scroll offset)
 *     0x0C : path     (char[PATH_BUF_SIZE]: NUL-terminated canonical path)
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a4; preserves s0-s11, sp, gp, tp; 16-byte aligned sp.
 *
 * Functions (`ed_state.S`):
 *   ed_state_init(a0 = table) -> (void)
 *       Initializes header with magic/version and count = 0.
 *   ed_state_serialized_size(a0 = table) -> a0 = byte_count
 *       Returns exact byte size to write to disk (header + count * entry_size).
 *   ed_state_validate(a0 = table, a1 = bytes_read)
 *       -> a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 *       Validates header magic/version/count, exact byte length, and that
 *       every entry path is non-empty and NUL-terminated within PATH_BUF_SIZE.
 *   ed_state_get(a0 = table, a1 = path_cstr)
 *       -> a0 = found (1/0), a1 = cur_pos, a2 = top_pos, a3 = view_col
 *       Looks up `path_cstr` in `table`. On miss returns (0, 0, 0, 0).
 *   ed_state_put(a0 = table, a1 = path_cstr, a2 = cur_pos, a3 = top_pos,
 *                a4 = view_col) -> a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 *       Inserts or updates `path_cstr` as MRU (index 0), shifting older
 *       entries down and evicting the LRU entry when full.
 * ============================================================================
 */

#ifndef OASIS32_ED_STATE_H
#define OASIS32_ED_STATE_H

#include "path.h"

#define ED_STATE_MAGIC              0x54534445  /* ASCII "EDST" little-endian */
#define ED_STATE_VERSION            1
#define ED_STATE_MAX_ENTRIES        16

/* Header offsets (16 bytes) */
#define ED_STATE_HDR_OFF_MAGIC      0x00
#define ED_STATE_HDR_OFF_VERSION    0x04
#define ED_STATE_HDR_OFF_COUNT      0x08
#define ED_STATE_HDR_OFF_RESERVED   0x0C
#define ED_STATE_HDR_SIZE           16

/* Entry offsets (268 bytes, 4-byte aligned) */
#define ED_STATE_ENT_OFF_CUR_POS    0x00
#define ED_STATE_ENT_OFF_TOP_POS    0x04
#define ED_STATE_ENT_OFF_VIEW_COL   0x08
#define ED_STATE_ENT_OFF_PATH       0x0C
#define ED_STATE_ENTRY_SIZE         (12 + PATH_BUF_SIZE)    /* 268 */

/* Full table size (4,304 bytes) */
#define ED_STATE_OFF_ENTRIES        ED_STATE_HDR_SIZE
#define ED_STATE_TABLE_SIZE         (ED_STATE_HDR_SIZE + (ED_STATE_MAX_ENTRIES * ED_STATE_ENTRY_SIZE))

#endif /* OASIS32_ED_STATE_H */
