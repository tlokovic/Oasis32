/*
 * ============================================================================
 * Oasis32 Text Buffer Library — Layer 2b: Undo-Managed Text Buffer (`textbuf`)
 * ============================================================================
 * Public API for an undo-managed, zero-malloc text edit buffer built strictly
 * on top of Layer 1 (`gapbuf`) and Layer 2a (`opring`).
 *
 * Undo-managed arena: the logical byte sequence (`0..doc_len`) only.
 * Cursor/selection/viewport live outside the arena; checkpoints capture
 * cursor position as metadata and `tbuf_undo`/`tbuf_redo` return `out_curspos`.
 *
 * RULE: Pure #define integer/hex expressions and C-style comments only
 *       (safe for direct #include in `.S` assembly and `.ld.S` scripts).
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a4
 *   - Return : a0 (status/len/byte), secondary output in a1 (`out_curspos`/`ptr`)
 *   - Errors : ERR_OK (0), ERR_INVALID_ARG (-2), ERR_IO (-5), TBUF_ERR_NO_SPACE (-16)
 * ============================================================================
 */

#ifndef OASIS32_LIB_TEXTBUF_TEXTBUF_H
#define OASIS32_LIB_TEXTBUF_TEXTBUF_H

#include "gapbuf.h"
#include "opring.h"

/* ----------------------------------------------------------------------------
 * Control Struct Layout (`tbuf_t`, 40 bytes, 4-byte aligned)
 *   Embedding `gapbuf_t` at offset 0 allows read-only queries (`tbuf_len`,
 *   `tbuf_free`, `tbuf_byte_at`, `tbuf_read`, `tbuf_peek_chunk`) to tail-jump
 *   directly to `gapbuf_*` with zero overhead.
 * ---------------------------------------------------------------------------- */
#define TBUF_OFF_GAPBUF             0x00    /* gapbuf_t (16 bytes) */
#define TBUF_OFF_OPRING             0x10    /* opring_t (24 bytes) */
#define TBUF_SIZE                   (GAPBUF_SIZE + OPRING_SIZE) /* 40 bytes */

/* Return status for tbuf_undo / tbuf_redo when no complete batch is available */
#define TBUF_UNDO_EMPTY             1

#endif /* OASIS32_LIB_TEXTBUF_TEXTBUF_H */
