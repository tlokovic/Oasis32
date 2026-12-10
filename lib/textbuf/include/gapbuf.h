/*
 * ============================================================================
 * Oasis32 Text Buffer Library — Layer 1: Raw Gap Buffer (`gapbuf`)
 * ============================================================================
 * Pure, zero-malloc, logical-byte-offset text store with zero knowledge of
 * undo/redo. Callers allocate a 4-byte-aligned `GAPBUF_SIZE`-byte control
 * struct and a caller-owned byte slab.
 *
 * RULE: Pure #define integer/hex expressions and C-style comments only
 *       (safe for direct #include in `.S` assembly and `.ld.S` scripts).
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a3
 *   - Return : a0 (>= 0 on success, < 0 on error), secondary output in a1
 *   - Errors : Reuses ERR_OK (0), ERR_INVALID_ARG (-2), ERR_IO (-5) from
 *              abi/bios_abi.h, plus TBUF_ERR_NO_SPACE (-16) below.
 * ============================================================================
 */

#ifndef OASIS32_LIB_TEXTBUF_GAPBUF_H
#define OASIS32_LIB_TEXTBUF_GAPBUF_H

#include "abi/bios_abi.h"

/* ----------------------------------------------------------------------------
 * Control Struct Layout (`gapbuf_t`, 16 bytes, 4-byte aligned)
 * ---------------------------------------------------------------------------- */
#define GAPBUF_SIZE                 16
#define GAPBUF_OFF_BASE             0x00    /* uint32_t: pointer to byte slab */
#define GAPBUF_OFF_CAP              0x04    /* uint32_t: slab capacity (bytes) */
#define GAPBUF_OFF_GAP_START        0x08    /* uint32_t: offset of gap start */
#define GAPBUF_OFF_GAP_END          0x0C    /* uint32_t: offset of gap end */

/* ----------------------------------------------------------------------------
 * Library-Specific Error Codes (BIOS ERR_* occupies -1..-6; -7..-15 reserved)
 * ---------------------------------------------------------------------------- */
#define TBUF_ERR_NO_SPACE           (-16)

#endif /* OASIS32_LIB_TEXTBUF_GAPBUF_H */
