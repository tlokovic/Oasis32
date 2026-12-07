/*
 * ============================================================================
 * Oasis32 Serial Transfer Protocol (`OAXF`) Library — Public API Constants
 * ============================================================================
 * Pure #define header usable from both RISC-V .S assembly and .ld.S scripts.
 *
 * Callers treat `oaxf_session` as an opaque, 4-byte-aligned caller-allocated
 * blob of OAXF_SESSION_SIZE bytes.
 *
 * Calling Convention (RISC-V ILP32):
 *   - Inputs : a0-a2
 *   - Return : a0 (>= 0 on success, < 0 on error), secondary output in a1
 *   - Errors : Reuses ERR_OK (0) and ERR_INVALID_ARG (-2) from abi/bios_abi.h,
 *              plus OAXF_ERR_* below.
 *
 * Reference: docs/SerialTransfer.md §8
 * ============================================================================
 */

#ifndef OASIS32_LIB_OAXF_H
#define OASIS32_LIB_OAXF_H

/* ----------------------------------------------------------------------------
 * Opaque Session Context Size (4-byte aligned in Public RAM)
 * ---------------------------------------------------------------------------- */
#define OAXF_SESSION_SIZE           16

/* ----------------------------------------------------------------------------
 * Public Protocol Limits
 *   496 B max payload + 4 B header + 2 B CRC-16 = 502 B max wire packet
 *   (fits within a 512 B USB-serial RX buffer and matches OAFS_BLOCK_DATA_SIZE).
 * ---------------------------------------------------------------------------- */
#define OAXF_MAX_CHUNK              496

/* ----------------------------------------------------------------------------
 * OAXF-Specific Error Codes (BIOS ERR_* occupies -1..-6; -7..-15 reserved)
 * ---------------------------------------------------------------------------- */
#define OAXF_ERR_TIMEOUT            (-16)
#define OAXF_ERR_CANCELLED          (-17)
#define OAXF_ERR_RETRIES            (-18)
#define OAXF_ERR_PROTOCOL           (-19)

#endif /* OASIS32_LIB_OAXF_H */
