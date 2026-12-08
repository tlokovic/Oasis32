/*
 * ============================================================================
 * Oasis32 Multi-Segment `*` Wildcard Globbing Library (`oasis32_glob`)
 * ============================================================================
 * Pure #define header usable from both RISC-V `.S` assembly and `.ld.S` scripts.
 *
 * Callers treat `glob_ctx` as an opaque, 4-byte-aligned caller-allocated blob
 * of `GLOB_CTX_SIZE` (592) bytes (zero `.data`/`.bss` in `oasis32_glob`).
 *
 * Calling Convention (RISC-V ILP32):
 *   - glob_has_wildcard(a0 = str) -> a0 = 1 if '*' present, else 0
 *   - glob_match(a0 = pat, a1 = str) -> a0 = 1 if match, else 0
 *   - glob_open(a0 = ctx, a1 = disk, a2 = cwd, a3 = raw_pattern)
 *       -> a0 = ERR_OK (0) or < 0
 *   - glob_next(a0 = ctx, a1 = out_path, a2 = out_size)
 *       -> a0 = 1 (match yielded), 0 (done), or < 0 (error)
 *          a1 = flags (OAFS_FLAG_*), a2 = file_type (FourCC), a3 = head_lba
 *
 * Reference: docs/helpfiles/glob-api.txt
 * ============================================================================
 */

#ifndef OASIS32_LIB_GLOB_H
#define OASIS32_LIB_GLOB_H

/* ----------------------------------------------------------------------------
 * Bounded Wildcard Depth & Opaque Context Geometry
 * ---------------------------------------------------------------------------- */
#define GLOB_WILDCARD_CHAR          0x2A    /* '*' */
#define GLOB_MAX_WILDCARDS          4       /* max wildcard segments per pattern */
#define GLOB_FRAME_SIZE             16      /* head_lba, cursor, pat_off, out_len */
#define GLOB_CTX_SIZE               592     /* 16-byte aligned (0x250 B) */

/* ----------------------------------------------------------------------------
 * Glob-Specific Error Codes (BIOS ERR_* occupies -1..-6; -7..-15 reserved)
 * ---------------------------------------------------------------------------- */
#define GLOB_ERR_TOO_MANY_WILDCARDS (-16)

#endif /* OASIS32_LIB_GLOB_H */
