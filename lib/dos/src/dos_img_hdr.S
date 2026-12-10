/*
 * ============================================================================
 * Oasis32 DOS — Unified Boot Image & DOS Executable Header Validator
 * ============================================================================
 * Pure leaf routine validating 32-byte little-endian headers for both:
 *   - Boot images      (is_exe == 0, magic "OA32", file_size >= 32 + payload)
 *   - DOS executables  (is_exe != 0, magic "OAEX", file_size == 32 + payload)
 *
 * Uses strictly overflow-free unsigned subtraction (`file_size - 32` and
 * `USER_STACK_TOP - load_addr`) so no 32-bit `payload_size` or `load_addr`
 * can wrap around.
 *
 * Reference: docs/helpfiles/boot-format.txt, docs/helpfiles/exe-format.txt
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/boot_header.h"
#include "dos_abi.h"
#include "dos_util.h"

/* ----------------------------------------------------------------------------
 * dos_validate_img_header(a0 = hdr_ptr, a1 = file_size, a2 = is_exe)
 *
 * Arguments:
 *   a0 = hdr_ptr   (4-byte-aligned pointer to 32-byte header buffer)
 *   a1 = file_size (total on-disk file size in bytes)
 *   a2 = is_exe    (0 = boot image "OA32", non-zero = DOS executable "OAEX")
 *
 * Returns:
 *   a0 = DOS_IMG_HDR_OK (0), DOS_IMG_HDR_BAD_MAGIC (1),
 *        DOS_IMG_HDR_BAD_SIZE (2), DOS_IMG_HDR_BAD_RANGE (3),
 *        or DOS_IMG_HDR_BAD_ENTRY (4)
 *   When a0 == DOS_IMG_HDR_OK:
 *     a1 = load_addr
 *     a2 = entry_addr
 *     a3 = payload_size
 *     a4 = crc32
 *
 * Pure leaf: clobbers a0-a4, t0-t5; preserves sp, ra, s0-s11.
 * ---------------------------------------------------------------------------- */
.section .text.dos_validate_img_header, "ax", @progbits
.global dos_validate_img_header
.type   dos_validate_img_header, @function
dos_validate_img_header:
    /* 1. Validate magic ("OA32" for boot image, "OAEX" for DOS executable) */
    lw      t0, BOOT_HEADER_OFF_MAGIC(a0)
    li      t1, BOOT_HEADER_MAGIC
    beqz    a2, 1f
    li      t1, DOS_EXE_HEADER_MAGIC
1:
    bne     t0, t1, .Lvih_bad_magic

    /* Load remaining header fields (offsets are identical for boot & exe) */
    lw      t1, BOOT_HEADER_OFF_LOAD_ADDR(a0)   /* t1 = load_addr */
    lw      t2, BOOT_HEADER_OFF_ENTRY_ADDR(a0)  /* t2 = entry_addr */
    lw      t3, BOOT_HEADER_OFF_PAYLOAD_SZ(a0)  /* t3 = payload_size */
    lw      t4, BOOT_HEADER_OFF_CRC32(a0)       /* t4 = crc32 */

    /* 2. Validate payload_size > 0 and overflow-free file_size vs payload_size */
    beqz    t3, .Lvih_bad_size
    li      t0, BOOT_HEADER_SIZE
    bleu    a1, t0, .Lvih_bad_size
    addi    t0, a1, -BOOT_HEADER_SIZE           /* avail_payload = file_size - 32 (>= 1) */
    bnez    a2, 2f
    bgtu    t3, t0, .Lvih_bad_size              /* boot image: payload <= avail (bundles ok) */
    j       3f
2:
    bne     t3, t0, .Lvih_bad_size              /* DOS exe: exact file_size == 32 + payload */

    /* 3. Validate [load_addr, load_addr + payload_size) in [min_base, USER_STACK_TOP) */
3:
    li      t5, USER_RAM_BASE
    beqz    a2, 4f
    li      t5, DOS_EXE_RAM_BASE
4:
    bltu    t1, t5, .Lvih_bad_range
    li      t0, USER_STACK_TOP
    bgeu    t1, t0, .Lvih_bad_range
    sub     t0, t0, t1                          /* max allowed payload_size (>= 1) */
    bgtu    t3, t0, .Lvih_bad_range

    /* 4. Validate entry_addr alignment and range */
    andi    t0, t2, 1
    bnez    t0, .Lvih_bad_entry
    bnez    a2, 5f

    /* Boot image: entry_addr in [USER_RAM_BASE, USER_STACK_TOP) */
    bltu    t2, t5, .Lvih_bad_entry
    li      t0, USER_STACK_TOP
    bgeu    t2, t0, .Lvih_bad_entry
    j       .Lvih_ok

5:
    /* DOS exe: entry_addr in [load_addr, load_addr + payload_size) */
    bltu    t2, t1, .Lvih_bad_entry
    add     t0, t1, t3                          /* load_end (no wrap, verified in step 3) */
    bgeu    t2, t0, .Lvih_bad_entry

.Lvih_ok:
    mv      a1, t1
    mv      a2, t2
    mv      a3, t3
    mv      a4, t4
    li      a0, DOS_IMG_HDR_OK
    ret

.Lvih_bad_magic:
    li      a0, DOS_IMG_HDR_BAD_MAGIC
    ret

.Lvih_bad_size:
    li      a0, DOS_IMG_HDR_BAD_SIZE
    ret

.Lvih_bad_range:
    li      a0, DOS_IMG_HDR_BAD_RANGE
    ret

.Lvih_bad_entry:
    li      a0, DOS_IMG_HDR_BAD_ENTRY
    ret
.size dos_validate_img_header, . - dos_validate_img_header
