/*
 * ============================================================================
 * Oasis32 Text Buffer Library — Layer 2a: Opcode Split-Ring Deque (`opring`)
 * ============================================================================
 * Pure, zero-malloc, opcode-bookend-aware split-ring deque with two symmetric
 * sides (`OPRING_SIDE_UNDO = 0`, `OPRING_SIDE_REDO = 1`).
 *
 * Agnostic to `gapbuf` and undo/redo business logic: owns circular wrap-around,
 * unaligned byte-wise u16/u32 access, symmetric bookend stepping from all four
 * ends, whole-batch far-end eviction, and circular arc-sliding (`gap_far` ->
 * `gap_now`).
 *
 * RULE: Pure #define integer/hex expressions and C-style comments only
 *       (safe for direct #include in `.S` assembly and `.ld.S` scripts).
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a4
 *   - Return : a0 (status/op/len), secondary outputs in a1-a3
 *   - Errors : Reuses ERR_OK (0), ERR_INVALID_ARG (-2) from abi/bios_abi.h,
 *              and TBUF_ERR_NO_SPACE (-16) from gapbuf.h.
 * ============================================================================
 */

#ifndef OASIS32_LIB_TEXTBUF_OPRING_H
#define OASIS32_LIB_TEXTBUF_OPRING_H

#include "gapbuf.h"

/* ----------------------------------------------------------------------------
 * Control Struct Layout (`opring_t`, 24 bytes, 4-byte aligned)
 * ---------------------------------------------------------------------------- */
#define OPRING_SIZE                 24
#define OPRING_OFF_BASE             0x00    /* uint32_t: pointer to ring slab */
#define OPRING_OFF_CAP              0x04    /* uint32_t: ring capacity (bytes) */
#define OPRING_OFF_S0_FAR           0x08    /* uint32_t: Side 0 far offset */
#define OPRING_OFF_S0_LEN           0x0C    /* uint32_t: Side 0 byte length */
#define OPRING_OFF_S1_NEAR          0x10    /* uint32_t: Side 1 near offset */
#define OPRING_OFF_S1_LEN           0x14    /* uint32_t: Side 1 byte length */

/* ----------------------------------------------------------------------------
 * Deque Sides
 * ---------------------------------------------------------------------------- */
#define OPRING_SIDE_UNDO            0       /* grows clockwise at s0_near */
#define OPRING_SIDE_REDO            1       /* grows counter-clockwise at s1_near */

/* ----------------------------------------------------------------------------
 * Symmetric-Bookend Opcodes (0 reserved as empty/invalid sentinel)
 * ----------------------------------------------------------------------------
 *   OP_CHECKPOINT (6 B)      : [1][cur_pos:u32][1]
 *   OP_DEL_BYTE   (6 B)      : [2][pos:u32][2]
 *   OP_INS_BYTE   (7 B)      : [3][pos:u32][byte:u8][3]
 *   OP_DEL_RANGE  (8 B)      : [4][pos:u32][len:u16][4]
 *   OP_INS_RANGE  (10+len B) : [5][len:u16][pos:u32][bytes:len][len:u16][5]
 * ---------------------------------------------------------------------------- */
#define OPRING_OP_NONE              0
#define OPRING_OP_CHECKPOINT        1
#define OPRING_OP_DEL_BYTE          2
#define OPRING_OP_INS_BYTE          3
#define OPRING_OP_DEL_RANGE         4
#define OPRING_OP_INS_RANGE         5

#define OPRING_SZ_CHECKPOINT        6
#define OPRING_SZ_DEL_BYTE          6
#define OPRING_SZ_INS_BYTE          7
#define OPRING_SZ_DEL_RANGE         8
#define OPRING_SZ_INS_RANGE_HDR     7       /* [5][len:u16][pos:u32] */
#define OPRING_SZ_INS_RANGE_OVERHEAD 10     /* hdr(7) + [len:u16][5](3) */

#endif /* OASIS32_LIB_TEXTBUF_OPRING_H */
