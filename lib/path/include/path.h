/*
 * ============================================================================
 * Oasis32 Path Library (`oasis32_path`) — Public API Constants
 * ============================================================================
 * Pure #define header usable from both RISC-V .S assembly and .ld.S scripts.
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a3
 *   - Return : a0 (>= 0 on success, < 0 on error), secondary output in a1
 *   - Errors : Reuses ERR_OK (0) and ERR_INVALID_ARG (-2) from abi/bios_abi.h,
 *              plus PATH_ERR_* below.
 *   - Aliasing:
 *       path_normalize : supports exact in-place use (src_cstr == dst_buf).
 *       path_resolve   : supports exact in-place use (dst_buf == base_abs_cstr
 *                        and/or dst_buf == path_cstr); partial overlap is
 *                        unsupported.
 *
 * Reference: docs/helpfiles/paths.txt, docs/helpfiles/paths-api.txt
 * ============================================================================
 */

#ifndef OASIS32_LIB_PATH_H
#define OASIS32_LIB_PATH_H

/* ----------------------------------------------------------------------------
 * Path Geometry & Limits (aligned with OasisFS v1 `OAFS_NAME_MAX_LEN`)
 * ---------------------------------------------------------------------------- */
#define PATH_SEP                    0x2F    /* '/' */
#define PATH_MAX                    255     /* max canonical path len excl. NUL */
#define PATH_BUF_SIZE               256     /* PATH_MAX + 1 */
#define PATH_COMPONENT_MAX          47      /* max single component len excl. NUL */
#define PATH_COMPONENT_BUF_SIZE     48      /* PATH_COMPONENT_MAX + 1 */

/* ----------------------------------------------------------------------------
 * Path-Specific Error Codes (BIOS ERR_* occupies -1..-6; -7..-15 reserved)
 * ---------------------------------------------------------------------------- */
#define PATH_ERR_TOO_LONG           (-16)

#endif /* OASIS32_LIB_PATH_H */
