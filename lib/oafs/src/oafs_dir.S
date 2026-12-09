/*
 * ============================================================================
 * OasisFS (`OAFS`) Directory Navigation & Entry Manipulation
 * ============================================================================
 * Implements:
 *   Directory Navigation:
 *     - oafs_dir_rewind
 *     - oafs_dir_read
 *   Directory Entry Manipulation:
 *     - oafs_dir_open
 *     - oafs_dir_create
 *     - oafs_dir_delete
 *     - oafs_dir_rename
 *     - oafs_dir_set_type
 *
 * Layering:
 *   - All directory operations layer directly on `oafs_file_*` stream calls;
 *     64-byte entries straddling 496-byte block boundaries are handled
 *     transparently by `oafs_file_read` / `oafs_file_write`.
 *   - Tombstones (`OAFS_FLAG_USED == 0`) are strictly internal and hidden from
 *     `oafs_dir_read` callers.
 *   - All entry-manipulation functions rewind `dir_file` to offset 0 before
 *     scanning and rewind `dir_file` to offset 0 before returning.
 *
 * Calling Convention (RISC-V ILP32):
 *   - Validates caller handles and string arguments on entry.
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 *   - Zero library-owned global/.bss state.
 *
 * Reference: docs/Filesystem.md §6, §7.4, §9.2, §9.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs_internal.h"
#include "oafs_log.inc"

.section .text

/* ============================================================================
 * Internal Helper: _oafs_validate_dir_entry
 * ============================================================================
 * Classifies and validates a 64-byte on-disk directory entry slot.
 * Exported as an internal testable seam for Tier 1 unit tests.
 *
 * Arguments:
 *   a0 = entry_buf (4-byte-aligned pointer to 64-byte directory entry)
 * Returns:
 *   a0 = 0                     if tombstone (`OAFS_FLAG_USED == 0`)
 *        1                     if valid active entry (`USED == 1`, reserved
 *                              flag bits == 0, and `name[47] == 0`)
 *        OAFS_ERR_CORRUPT (-22) if active entry violates invariants
 * Clobbers:
 *   a0, t0, t1 (pure leaf)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_validate_dir_entry, "ax", @progbits
.global _oafs_validate_dir_entry
.type   _oafs_validate_dir_entry, @function
_oafs_validate_dir_entry:
    lw      t0, OAFS_ENTRY_OFF_FLAGS(a0)
    andi    t1, t0, OAFS_FLAG_USED
    beqz    t1, .Lvde_tombstone

    /* Active entry: reject reserved flag bits and unterminated 48-byte name */
    andi    t1, t0, ~(OAFS_FLAG_USED | OAFS_FLAG_DIR)
    bnez    t1, .Lvde_corrupt
    lbu     t1, (OAFS_ENTRY_OFF_NAME + OAFS_NAME_MAX_LEN)(a0)
    bnez    t1, .Lvde_corrupt

    li      a0, 1
    ret

.Lvde_tombstone:
    li      a0, 0
    ret

.Lvde_corrupt:
    li      a0, OAFS_ERR_CORRUPT
    ret
.size _oafs_validate_dir_entry, . - _oafs_validate_dir_entry

/* ============================================================================
 * Private Local Helper: .Ldir_find_entry
 * ============================================================================
 * Rewinds `dir_file` and scans 64-byte slots for an active (`USED`) entry
 * matching `name_cstr`. On match, leaves the full 64-byte entry in `entry_buf`
 * and returns its byte offset within `dir_file` in `a1`.
 *
 * Preconditions:
 *   - `dir_file` is a valid `oafs_file *`.
 *   - `name_cstr` has already been validated with `OAFS_STR_MODE_NAME`.
 *
 * Arguments:
 *   a0 = dir_file
 *   a1 = name_cstr
 *   a2 = entry_buf (64-byte scratch buffer)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_NOT_FOUND (-17), OAFS_ERR_CORRUPT (-22),
 *        or BIOS error (< 0)
 *   a1 = slot_offset (byte offset of matching entry when a0 == ERR_OK)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_dir_find_entry, "ax", @progbits
.type   .Ldir_find_entry, @function
.Ldir_find_entry:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                              /* s0 = dir_file */
    mv      s1, a1                              /* s1 = name_cstr */
    mv      s2, a2                              /* s2 = entry_buf */
    mv      s3, zero                            /* s3 = slot_offset */

    mv      a0, s0
    call    oafs_dir_rewind
    bltz    a0, .Lfe_done

.Lfe_loop:
    mv      a0, s0
    mv      a1, s2
    li      a2, OAFS_ENTRY_SIZE
    call    oafs_file_read
    bltz    a0, .Lfe_done
    beqz    a0, .Lfe_not_found
    li      t0, OAFS_ENTRY_SIZE
    bne     a0, t0, .Lfe_corrupt

    /* Classify/validate slot (0 = tombstone, 1 = active, <0 = corrupt) */
    mv      a0, s2
    call    _oafs_validate_dir_entry
    bltz    a0, .Lfe_corrupt
    beqz    a0, .Lfe_next

    addi    a0, s2, OAFS_ENTRY_OFF_NAME
    mv      a1, s1
    call    _oafs_streq
    bnez    a0, .Lfe_found

.Lfe_next:
    addi    s3, s3, OAFS_ENTRY_SIZE
    j       .Lfe_loop

.Lfe_found:
    mv      a1, s3                              /* a1 = slot_offset */
    li      a0, ERR_OK
    j       .Lfe_done

.Lfe_not_found:
    li      a0, OAFS_ERR_NOT_FOUND
    j       .Lfe_done

.Lfe_corrupt:
    li      a0, OAFS_ERR_CORRUPT

.Lfe_done:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret


/* ============================================================================
 * Directory Navigation
 * ============================================================================ */

/* ----------------------------------------------------------------------------
 * oafs_dir_rewind
 *
 * Resets `dir_file` to offset 0 so forward iteration via `oafs_dir_read`
 * begins at the first entry.
 *
 * Arguments:
 *   a0 = dir_file (valid `oafs_file *`)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22),
 *        or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_dir_rewind, "ax", @progbits
.global oafs_dir_rewind
.type   oafs_dir_rewind, @function
oafs_dir_rewind:
    mv      a1, zero
    li      a2, OAFS_SEEK_SET
    j       oafs_file_seek


/* ----------------------------------------------------------------------------
 * oafs_dir_read
 *
 * Reads forward from `dir_file->cursor`, skipping tombstones (`USED == 0`),
 * until the next active directory entry, advancing `dir_file->cursor` past it.
 *
 * Arguments:
 *   a0 = dir_file (valid `oafs_file *`)
 *   a1 = name_buf (48-byte destination buffer, or 0 to skip name copy)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_NOT_FOUND (-17) at EOF, ERR_INVALID_ARG (-2),
 *        OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 *   a1 = head_lba  (valid when a0 == ERR_OK)
 *   a2 = flags     (valid when a0 == ERR_OK)
 *   a3 = file_type (valid when a0 == ERR_OK)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_dir_read, "ax", @progbits
.global oafs_dir_read
.type   oafs_dir_read, @function
oafs_dir_read:
    /* Stack layout (80 B, 16-byte aligned):
     *   0..63 : 64-byte entry_buf
     *   64    : s1 (name_buf)
     *   68    : s0 (dir_file)
     *   72    : ra
     */
    addi    sp, sp, -80
    sw      ra, 72(sp)
    sw      s0, 68(sp)
    sw      s1, 64(sp)

    mv      s0, a0                              /* s0 = dir_file */
    mv      s1, a1                              /* s1 = name_buf */

.Ldr_loop:
    mv      a0, s0
    mv      a1, sp                              /* entry_buf */
    li      a2, OAFS_ENTRY_SIZE
    call    oafs_file_read
    bltz    a0, .Ldr_done
    beqz    a0, .Ldr_eof
    li      t0, OAFS_ENTRY_SIZE
    bne     a0, t0, .Ldr_corrupt

    /* Classify/validate slot (0 = tombstone, 1 = active, <0 = corrupt) */
    mv      a0, sp
    call    _oafs_validate_dir_entry
    bltz    a0, .Ldr_corrupt
    beqz    a0, .Ldr_loop

    /* Copy 48-byte NUL-terminated name if requested */
    beqz    s1, .Ldr_ret_ok
    mv      a0, s1
    addi    a1, sp, OAFS_ENTRY_OFF_NAME
    li      a2, OAFS_NAME_BUF_SIZE
    call    _oafs_memcpy

.Ldr_ret_ok:
    lw      a1, OAFS_ENTRY_OFF_HEAD_LBA(sp)
    lw      a2, OAFS_ENTRY_OFF_FLAGS(sp)
    lw      a3, OAFS_ENTRY_OFF_FILE_TYPE(sp)
    li      a0, ERR_OK
    j       .Ldr_done

.Ldr_eof:
    li      a0, OAFS_ERR_NOT_FOUND
    j       .Ldr_done

.Ldr_corrupt:
    li      a0, OAFS_ERR_CORRUPT

.Ldr_done:
    lw      s1, 64(sp)
    lw      s0, 68(sp)
    lw      ra, 72(sp)
    addi    sp, sp, 80
    ret


/* ============================================================================
 * Directory Entry Manipulation
 * ============================================================================ */

/* ----------------------------------------------------------------------------
 * oafs_dir_open
 *
 * Rewinds `dir_file`, locates active entry `name_cstr`, initializes `out_file`
 * at the entry's `head_lba` (works for both files and subdirectories), and
 * rewinds `dir_file` before returning.
 *
 * Arguments:
 *   a0 = dir_file  (valid `oafs_file *`)
 *   a1 = out_file  (out: uninitialized 4-byte-aligned OAFS_FILE_SIZE B)
 *   a2 = name_cstr (NUL-terminated ASCII filename)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_NOT_FOUND (-17), ERR_INVALID_ARG (-2),
 *        OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 *   a1 = flags     (valid when a0 == ERR_OK)
 *   a2 = file_type (valid when a0 == ERR_OK)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_dir_open, "ax", @progbits
.global oafs_dir_open
.type   oafs_dir_open, @function
oafs_dir_open:
    /* Validate pointers before mutating anything */
    beqz    a0, .Ldo_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldo_invalid_early
    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Ldo_invalid_early
    andi    t0, t1, 3
    bnez    t0, .Ldo_invalid_early
    beqz    a1, .Ldo_invalid_early
    andi    t0, a1, 3
    bnez    t0, .Ldo_invalid_early

    /* Stack layout (96 B, 16-byte aligned):
     *   0..63 : 64-byte entry_buf
     *   64..91: saved s0-s5, ra
     */
    addi    sp, sp, -96
    sw      ra, 92(sp)
    sw      s0, 88(sp)
    sw      s1, 84(sp)
    sw      s2, 80(sp)
    sw      s3, 76(sp)
    sw      s4, 72(sp)
    sw      s5, 68(sp)

    mv      s0, a0                              /* s0 = dir_file */
    mv      s1, a1                              /* s1 = out_file */
    mv      s2, a2                              /* s2 = name_cstr */

    /* Validate filename syntax */
    mv      a0, s2
    mv      a1, zero
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str
    bltz    a0, .Ldo_done

    /* Find active entry */
    mv      a0, s0
    mv      a1, s2
    mv      a2, sp
    call    .Ldir_find_entry
    mv      s3, a0                              /* s3 = status */
    bltz    s3, .Ldo_rewind_exit

    /* Open `out_file` at entry's `head_lba` */
    lw      s4, OAFS_ENTRY_OFF_FLAGS(sp)
    lw      s5, OAFS_ENTRY_OFF_FILE_TYPE(sp)
    lw      a0, OAFS_FILE_OFF_DISK(s0)
    mv      a1, s1
    lw      a2, OAFS_ENTRY_OFF_HEAD_LBA(sp)
    call    oafs_file_open_lba
    mv      s3, a0

.Ldo_rewind_exit:
    mv      a0, s0
    call    oafs_dir_rewind
    bltz    s3, .Ldo_ret_err                    /* preserve primary error */
    bltz    a0, .Ldo_done                       /* propagate rewind error */
    mv      a1, s4                              /* a1 = flags */
    mv      a2, s5                              /* a2 = file_type */
    li      a0, ERR_OK
    j       .Ldo_done

.Ldo_ret_err:
    mv      a0, s3

.Ldo_done:
    lw      s5, 68(sp)
    lw      s4, 72(sp)
    lw      s3, 76(sp)
    lw      s2, 80(sp)
    lw      s1, 84(sp)
    lw      s0, 88(sp)
    lw      ra, 92(sp)
    addi    sp, sp, 96
    ret

.Ldo_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_dir_create
 *
 * Creates a new file or subdirectory in `dir_file` (docs/Filesystem.md §7.4):
 *   1. Validates `dir_file`, `out_file` (if non-NULL), `flags`, and `name_cstr`.
 *   2. Rewinds `dir_file` and scans all entries to verify name uniqueness
 *      (`OAFS_ERR_EXISTS`) and locate the first tombstone slot (if any).
 *   3. Allocates one new block via `_oafs_alloc_block` and flushes it as an
 *      empty head block BEFORE writing the directory entry.
 *   4. Writes the 64-byte entry into the first tombstone slot or at EOF. If
 *      the directory write fails, reclaims the newly allocated head block.
 *   5. Initializes `out_file` (if non-NULL) and rewinds `dir_file`.
 *
 * Arguments:
 *   a0 = dir_file  (valid `oafs_file *`)
 *   a1 = out_file  (out: uninitialized 4-byte-aligned OAFS_FILE_SIZE B, or 0)
 *   a2 = name_cstr (NUL-terminated ASCII filename, 1..47 chars, no '/')
 *   a3 = flags     (0 or OAFS_FLAG_DIR; OAFS_FLAG_USED is forced)
 *   a4 = file_type (advisory FourCC, or 0)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_EXISTS (-18), OAFS_ERR_NO_SPACE (-19),
 *        ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_dir_create, "ax", @progbits
.global oafs_dir_create
.type   oafs_dir_create, @function
oafs_dir_create:
    beqz    a0, .Ldc_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldc_invalid_early
    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Ldc_invalid_early
    andi    t0, t1, 3
    bnez    t0, .Ldc_invalid_early

    beqz    a1, .Ldc_check_flags
    andi    t0, a1, 3
    bnez    t0, .Ldc_invalid_early

.Ldc_check_flags:
    andi    t0, a3, ~OAFS_FLAG_CREATE_MASK
    bnez    t0, .Ldc_invalid_early

    /* Reject mutations on read-only volumes */
    lw      t0, OAFS_SUPER_OFF_FLAGS(t1)
    andi    t0, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t0, .Ldc_read_only

    /* Stack layout (112 B, 16-byte aligned):
     *   0..63  : 64-byte entry_buf
     *   64..103: saved s0-s8, ra
     */
    addi    sp, sp, -112
    sw      ra, 108(sp)
    sw      s0, 104(sp)
    sw      s1, 100(sp)
    sw      s2, 96(sp)
    sw      s3, 92(sp)
    sw      s4, 88(sp)
    sw      s5, 84(sp)
    sw      s6, 80(sp)
    sw      s7, 76(sp)
    sw      s8, 72(sp)

    mv      s0, a0                              /* s0 = dir_file */
    mv      s1, a1                              /* s1 = out_file (or 0) */
    mv      s2, a2                              /* s2 = name_cstr */
    ori     s3, a3, OAFS_FLAG_USED              /* s3 = flags | USED */
    mv      s4, a4                              /* s4 = file_type */

    /* Validate filename before touching disk */
    mv      a0, s2
    mv      a1, zero
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str
    bltz    a0, .Ldc_done

    /* Rewind and scan for uniqueness + first tombstone slot */
    mv      a0, s0
    call    oafs_dir_rewind
    mv      s8, a0
    bltz    s8, .Ldc_ret_err

    mv      s5, zero                            /* s5 = scan_offset */
    li      s6, -1                              /* s6 = first_tombstone (-1 = none) */

.Ldc_scan_loop:
    mv      a0, s0
    mv      a1, sp
    li      a2, OAFS_ENTRY_SIZE
    call    oafs_file_read
    mv      s8, a0
    bltz    s8, .Ldc_rewind_exit
    beqz    a0, .Ldc_scan_done                  /* reached EOF */
    li      t0, OAFS_ENTRY_SIZE
    bne     a0, t0, .Ldc_corrupt

    mv      a0, sp
    call    _oafs_validate_dir_entry
    bltz    a0, .Ldc_corrupt
    bnez    a0, .Ldc_check_dup

    /* Tombstone slot: remember the first one encountered */
    li      t1, -1
    bne     s6, t1, .Ldc_scan_next
    mv      s6, s5
    j       .Ldc_scan_next

.Ldc_check_dup:
    addi    a0, sp, OAFS_ENTRY_OFF_NAME
    mv      a1, s2
    call    _oafs_streq
    bnez    a0, .Ldc_exists

.Ldc_scan_next:
    addi    s5, s5, OAFS_ENTRY_SIZE
    j       .Ldc_scan_loop

.Ldc_scan_done:
    /* Choose target slot: first tombstone if any, else EOF (`s5`) */
    li      t0, -1
    bne     s6, t0, .Ldc_alloc
    mv      s6, s5                              /* s6 = target_slot_offset */

.Ldc_alloc:
    /* Allocate and initialize empty head block (`s7 = new_head_lba`) FIRST */
    lw      a0, OAFS_FILE_OFF_DISK(s0)
    call    _oafs_alloc_block
    mv      s8, a0
    bltz    s8, .Ldc_rewind_exit
    mv      s7, a1                              /* s7 = new_head_lba */

    lw      t0, OAFS_FILE_OFF_DISK(s0)
    addi    a0, t0, OAFS_DISK_OFF_SECTOR_BUF
    li      a1, DISK_SECTOR_SIZE
    call    _oafs_memzero

    /* Half-ring head invariant: 1-block file/dir points prev_lba -> self */
    lw      t0, OAFS_FILE_OFF_DISK(s0)
    addi    t0, t0, OAFS_DISK_OFF_SECTOR_BUF
    sw      s7, OAFS_BLK_OFF_PREV_LBA(t0)

    lw      a0, OAFS_FILE_OFF_DISK(s0)
    mv      a1, s7
    call    _oafs_cache_flush
    mv      s8, a0
    bltz    s8, .Ldc_rewind_exit

    /* Populate 64-byte directory entry in `sp` */
    mv      a0, sp
    li      a1, OAFS_ENTRY_SIZE
    call    _oafs_memzero

    sw      s3, OAFS_ENTRY_OFF_FLAGS(sp)
    sw      s7, OAFS_ENTRY_OFF_HEAD_LBA(sp)
    sw      s4, OAFS_ENTRY_OFF_FILE_TYPE(sp)
    /* reserved = 0 (already zeroed) */

    mv      a0, s2
    addi    a1, sp, OAFS_ENTRY_OFF_NAME
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str

    /* Seek to target slot and write the 64-byte entry */
    mv      a0, s0
    mv      a1, s6
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    mv      s8, a0
    bltz    s8, .Ldc_free_and_exit

    mv      a0, s0
    mv      a1, sp
    li      a2, OAFS_ENTRY_SIZE
    call    oafs_file_write
    bltz    a0, .Ldc_write_fail

    /* Initialize optional `out_file` handle pointing at `new_head_lba` */
    beqz    s1, .Ldc_ok
    lw      t0, OAFS_FILE_OFF_DISK(s0)
    sw      t0, OAFS_FILE_OFF_DISK(s1)
    sw      s7, OAFS_FILE_OFF_CUR_LBA(s1)
    sw      zero, OAFS_FILE_OFF_CURSOR(s1)
    sw      s7, OAFS_FILE_OFF_HEAD_LBA(s1)

.Ldc_ok:
    OAFS_LOG2 OAFS_LOG_OPS, "dir_create OK head/slot=", s7, s6
    li      s8, ERR_OK
    j       .Ldc_rewind_exit

.Ldc_write_fail:
    mv      s8, a0
.Ldc_free_and_exit:
    /* Reclaim newly allocated block so failed creates never leak storage */
    lw      a0, OAFS_FILE_OFF_DISK(s0)
    mv      a1, s7
    mv      a2, s7
    call    _oafs_free_chain
    j       .Ldc_rewind_exit

.Ldc_exists:
    li      s8, OAFS_ERR_EXISTS
    j       .Ldc_rewind_exit

.Ldc_corrupt:
    li      s8, OAFS_ERR_CORRUPT

.Ldc_rewind_exit:
    mv      a0, s0
    call    oafs_dir_rewind
    bltz    s8, .Ldc_ret_err
    bltz    a0, .Ldc_done
    li      a0, ERR_OK
    j       .Ldc_done

.Ldc_ret_err:
    mv      a0, s8

.Ldc_done:
    lw      s8, 72(sp)
    lw      s7, 76(sp)
    lw      s6, 80(sp)
    lw      s5, 84(sp)
    lw      s4, 88(sp)
    lw      s3, 92(sp)
    lw      s2, 96(sp)
    lw      s1, 100(sp)
    lw      s0, 104(sp)
    lw      ra, 108(sp)
    addi    sp, sp, 112
    ret

.Ldc_read_only:
    li      a0, OAFS_ERR_READ_ONLY
    ret

.Ldc_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_dir_delete
 *
 * Deletes active entry `name_cstr` from `dir_file` (docs/Filesystem.md §7.4):
 *   1. Rewinds `dir_file` and locates `name_cstr`.
 *   2. If `OAFS_FLAG_DIR` is set, opens a temporary handle on the subdirectory
 *      and verifies it has zero active entries (`OAFS_ERR_NOT_EMPTY`).
 *   3. Zeroes the 64-byte slot (`USED = 0`) BEFORE splicing the target's block
 *      chain onto `free_list_lba`.
 *   4. Rewinds `dir_file` before returning.
 *
 * Arguments:
 *   a0 = dir_file  (valid `oafs_file *`)
 *   a1 = name_cstr (NUL-terminated ASCII filename)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_NOT_FOUND (-17), OAFS_ERR_NOT_EMPTY (-20),
 *        ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_dir_delete, "ax", @progbits
.global oafs_dir_delete
.type   oafs_dir_delete, @function
oafs_dir_delete:
    beqz    a0, .Ldd_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldd_invalid_early
    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Ldd_invalid_early
    andi    t0, t1, 3
    bnez    t0, .Ldd_invalid_early

    /* Reject mutations on read-only volumes */
    lw      t0, OAFS_SUPER_OFF_FLAGS(t1)
    andi    t0, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t0, .Ldd_read_only

    /* Stack layout (112 B, 16-byte aligned):
     *   0..63  : 64-byte entry_buf
     *   64..79 : 16-byte temporary `oafs_file` (for subdir emptiness check)
     *   84..108: saved s0-s5, ra
     */
    addi    sp, sp, -112
    sw      ra, 108(sp)
    sw      s0, 104(sp)
    sw      s1, 100(sp)
    sw      s2, 96(sp)
    sw      s3, 92(sp)
    sw      s4, 88(sp)
    sw      s5, 84(sp)

    mv      s0, a0                              /* s0 = dir_file */
    mv      s1, a1                              /* s1 = name_cstr */

    /* Validate filename */
    mv      a0, s1
    mv      a1, zero
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str
    bltz    a0, .Ldd_done

    /* Find active entry */
    mv      a0, s0
    mv      a1, s1
    mv      a2, sp
    call    .Ldir_find_entry
    mv      s5, a0                              /* s5 = status */
    bltz    s5, .Ldd_rewind_exit

    mv      s2, a1                              /* s2 = slot_offset */
    lw      s3, OAFS_ENTRY_OFF_HEAD_LBA(sp)     /* s3 = target_head_lba */
    lw      s4, OAFS_ENTRY_OFF_FLAGS(sp)        /* s4 = target_flags */

    /* If deleting a subdirectory, verify it contains zero active entries */
    andi    t0, s4, OAFS_FLAG_DIR
    beqz    t0, .Ldd_clear_slot

    lw      a0, OAFS_FILE_OFF_DISK(s0)
    addi    a1, sp, 64                          /* temp sub_file */
    mv      a2, s3
    call    oafs_file_open_lba
    mv      s5, a0
    bltz    s5, .Ldd_rewind_exit

    addi    a0, sp, 64
    mv      a1, zero                            /* skip name copy */
    call    oafs_dir_read
    bgez    a0, .Ldd_not_empty                  /* found an active child! */
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Ldd_sub_err                /* propagate I/O or corrupt error */

.Ldd_clear_slot:
    OAFS_LOG2 OAFS_LOG_OPS, "dir_delete head/slot=", s3, s2
    /* Mark directory slot unused (zero all 64 B) BEFORE freeing target chain */
    mv      a0, s0
    mv      a1, s2
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    mv      s5, a0
    bltz    s5, .Ldd_rewind_exit

    mv      a0, sp
    li      a1, OAFS_ENTRY_SIZE
    call    _oafs_memzero

    mv      a0, s0
    mv      a1, sp
    li      a2, OAFS_ENTRY_SIZE
    call    oafs_file_write
    mv      s5, a0
    bltz    s5, .Ldd_rewind_exit

    /* Splice target's block chain onto `free_list_lba` in O(1) via `head.prev_lba` */
    lw      a0, OAFS_FILE_OFF_DISK(s0)
    mv      a1, s3
    call    _oafs_read_block
    mv      s5, a0
    bltz    s5, .Ldd_rewind_exit
    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)
    bnez    t0, .Ldd_corrupt
    lw      a2, OAFS_BLK_OFF_PREV_LBA(a1)       /* tail_lba */

    lw      a0, OAFS_FILE_OFF_DISK(s0)
    mv      a1, s3
    call    _oafs_free_chain
    mv      s5, a0
    j       .Ldd_rewind_exit

.Ldd_corrupt:
    li      s5, OAFS_ERR_CORRUPT
    j       .Ldd_rewind_exit

.Ldd_not_empty:
    li      s5, OAFS_ERR_NOT_EMPTY
    j       .Ldd_rewind_exit

.Ldd_sub_err:
    mv      s5, a0

.Ldd_rewind_exit:
    mv      a0, s0
    call    oafs_dir_rewind
    bltz    s5, .Ldd_ret_err
    bltz    a0, .Ldd_done
    li      a0, ERR_OK
    j       .Ldd_done

.Ldd_ret_err:
    mv      a0, s5

.Ldd_done:
    lw      s5, 84(sp)
    lw      s4, 88(sp)
    lw      s3, 92(sp)
    lw      s2, 96(sp)
    lw      s1, 100(sp)
    lw      s0, 104(sp)
    lw      ra, 108(sp)
    addi    sp, sp, 112
    ret

.Ldd_read_only:
    li      a0, OAFS_ERR_READ_ONLY
    ret

.Ldd_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_dir_rename
 *
 * Renames active entry `old_name_cstr` to `new_name_cstr` in `dir_file`.
 * Scans the entire directory in one pass to locate `old_name_cstr` and verify
 * `new_name_cstr` uniqueness (`OAFS_ERR_EXISTS`; renaming to the same name is
 * a no-op once existence is confirmed). Rewinds `dir_file` before returning.
 *
 * Arguments:
 *   a0 = dir_file      (valid `oafs_file *`)
 *   a1 = old_name_cstr (NUL-terminated ASCII filename)
 *   a2 = new_name_cstr (NUL-terminated ASCII filename)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_NOT_FOUND (-17), OAFS_ERR_EXISTS (-18),
 *        ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_dir_rename, "ax", @progbits
.global oafs_dir_rename
.type   oafs_dir_rename, @function
oafs_dir_rename:
    beqz    a0, .Ldrn_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldrn_invalid_early
    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Ldrn_invalid_early
    andi    t0, t1, 3
    bnez    t0, .Ldrn_invalid_early

    /* Reject mutations on read-only volumes */
    lw      t0, OAFS_SUPER_OFF_FLAGS(t1)
    andi    t0, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t0, .Ldrn_read_only

    /* Stack layout (112 B, 16-byte aligned):
     *   0..63  : 64-byte entry_buf (also reused as 48-byte new_name buffer)
     *   64..103: saved s0-s6, ra
     */
    addi    sp, sp, -112
    sw      ra, 108(sp)
    sw      s0, 104(sp)
    sw      s1, 100(sp)
    sw      s2, 96(sp)
    sw      s3, 92(sp)
    sw      s4, 88(sp)
    sw      s5, 84(sp)
    sw      s6, 80(sp)

    mv      s0, a0                              /* s0 = dir_file */
    mv      s1, a1                              /* s1 = old_name_cstr */
    mv      s2, a2                              /* s2 = new_name_cstr */

    /* Validate both names */
    mv      a0, s1
    mv      a1, zero
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str
    bltz    a0, .Ldrn_done

    mv      a0, s2
    mv      a1, zero
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str
    bltz    a0, .Ldrn_done

    /* Rewind and scan full directory in one pass */
    mv      a0, s0
    call    oafs_dir_rewind
    mv      s6, a0
    bltz    s6, .Ldrn_ret_err

    mv      s3, zero                            /* s3 = scan_offset */
    li      s4, -1                              /* s4 = old_slot_offset (-1 = absent) */
    mv      s5, zero                            /* s5 = new_name_exists (0/1) */

.Ldrn_scan_loop:
    mv      a0, s0
    mv      a1, sp
    li      a2, OAFS_ENTRY_SIZE
    call    oafs_file_read
    mv      s6, a0
    bltz    s6, .Ldrn_rewind_exit
    beqz    a0, .Ldrn_scan_done
    li      t0, OAFS_ENTRY_SIZE
    bne     a0, t0, .Ldrn_corrupt

    mv      a0, sp
    call    _oafs_validate_dir_entry
    bltz    a0, .Ldrn_corrupt
    beqz    a0, .Ldrn_scan_next

    addi    a0, sp, OAFS_ENTRY_OFF_NAME
    mv      a1, s1
    call    _oafs_streq
    beqz    a0, .Ldrn_check_new
    mv      s4, s3                              /* found old_name at s3 */

.Ldrn_check_new:
    addi    a0, sp, OAFS_ENTRY_OFF_NAME
    mv      a1, s2
    call    _oafs_streq
    beqz    a0, .Ldrn_scan_next
    li      s5, 1                               /* new_name already exists */

.Ldrn_scan_next:
    addi    s3, s3, OAFS_ENTRY_SIZE
    j       .Ldrn_scan_loop

.Ldrn_scan_done:
    li      t0, -1
    beq     s4, t0, .Ldrn_not_found

    /* Renaming to the exact same name is a no-op */
    mv      a0, s1
    mv      a1, s2
    call    _oafs_streq
    bnez    a0, .Ldrn_ok

    bnez    s5, .Ldrn_exists

    /* Prepare zero-padded 48-byte new name in `sp` and overwrite name field */
    mv      a0, s2
    mv      a1, sp
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str

    mv      a0, s0
    addi    a1, s4, OAFS_ENTRY_OFF_NAME
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    mv      s6, a0
    bltz    s6, .Ldrn_rewind_exit

    mv      a0, s0
    mv      a1, sp
    li      a2, OAFS_NAME_BUF_SIZE
    call    oafs_file_write
    mv      s6, a0
    bltz    s6, .Ldrn_rewind_exit

.Ldrn_ok:
    li      s6, ERR_OK
    j       .Ldrn_rewind_exit

.Ldrn_not_found:
    li      s6, OAFS_ERR_NOT_FOUND
    j       .Ldrn_rewind_exit

.Ldrn_exists:
    li      s6, OAFS_ERR_EXISTS
    j       .Ldrn_rewind_exit

.Ldrn_corrupt:
    li      s6, OAFS_ERR_CORRUPT

.Ldrn_rewind_exit:
    mv      a0, s0
    call    oafs_dir_rewind
    bltz    s6, .Ldrn_ret_err
    bltz    a0, .Ldrn_done
    li      a0, ERR_OK
    j       .Ldrn_done

.Ldrn_ret_err:
    mv      a0, s6

.Ldrn_done:
    lw      s6, 80(sp)
    lw      s5, 84(sp)
    lw      s4, 88(sp)
    lw      s3, 92(sp)
    lw      s2, 96(sp)
    lw      s1, 100(sp)
    lw      s0, 104(sp)
    lw      ra, 108(sp)
    addi    sp, sp, 112
    ret

.Ldrn_read_only:
    li      a0, OAFS_ERR_READ_ONLY
    ret

.Ldrn_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_dir_set_type
 *
 * Updates the advisory 4-byte `file_type` FourCC on active entry `name_cstr`
 * in `dir_file`, rewinding `dir_file` before scanning and before returning.
 *
 * Arguments:
 *   a0 = dir_file  (valid `oafs_file *`)
 *   a1 = name_cstr (NUL-terminated ASCII filename)
 *   a2 = file_type (new 4-byte little-endian FourCC)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_NOT_FOUND (-17), ERR_INVALID_ARG (-2),
 *        OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_dir_set_type, "ax", @progbits
.global oafs_dir_set_type
.type   oafs_dir_set_type, @function
oafs_dir_set_type:
    beqz    a0, .Ldst_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldst_invalid_early
    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Ldst_invalid_early
    andi    t0, t1, 3
    bnez    t0, .Ldst_invalid_early

    /* Reject mutations on read-only volumes */
    lw      t0, OAFS_SUPER_OFF_FLAGS(t1)
    andi    t0, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t0, .Ldst_read_only

    /* Stack layout (96 B, 16-byte aligned):
     *   0..63 : 64-byte entry_buf
     *   64..91: saved s0-s3, ra
     */
    addi    sp, sp, -96
    sw      ra, 92(sp)
    sw      s0, 88(sp)
    sw      s1, 84(sp)
    sw      s2, 80(sp)
    sw      s3, 76(sp)

    mv      s0, a0                              /* s0 = dir_file */
    mv      s1, a1                              /* s1 = name_cstr */
    mv      s2, a2                              /* s2 = file_type */

    /* Validate filename */
    mv      a0, s1
    mv      a1, zero
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str
    bltz    a0, .Ldst_done

    /* Locate active entry */
    mv      a0, s0
    mv      a1, s1
    mv      a2, sp
    call    .Ldir_find_entry
    mv      s3, a0                              /* s3 = status */
    bltz    s3, .Ldst_rewind_exit

    /* Seek to entry's `file_type` field (+8) and write 4 bytes */
    mv      a0, s0
    addi    a1, a1, OAFS_ENTRY_OFF_FILE_TYPE
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    mv      s3, a0
    bltz    s3, .Ldst_rewind_exit

    sw      s2, 0(sp)
    mv      a0, s0
    mv      a1, sp
    li      a2, 4
    call    oafs_file_write
    mv      s3, a0
    bltz    s3, .Ldst_rewind_exit

    li      s3, ERR_OK

.Ldst_rewind_exit:
    mv      a0, s0
    call    oafs_dir_rewind
    bltz    s3, .Ldst_ret_err
    bltz    a0, .Ldst_done
    li      a0, ERR_OK
    j       .Ldst_done

.Ldst_ret_err:
    mv      a0, s3

.Ldst_done:
    lw      s3, 76(sp)
    lw      s2, 80(sp)
    lw      s1, 84(sp)
    lw      s0, 88(sp)
    lw      ra, 92(sp)
    addi    sp, sp, 96
    ret

.Ldst_read_only:
    li      a0, OAFS_ERR_READ_ONLY
    ret

.Ldst_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_dir_move
 *
 * Moves active entry `old_name_cstr` from `src_dir` to `dst_dir` under
 * `new_name_cstr` in O(1) without copying data blocks (re-links `head_lba`,
 * `flags`, and `file_type`). If `src_dir` and `dst_dir` refer to the same
 * directory (`head_lba`), delegates directly to `oafs_dir_rename`.
 *
 * Crash-safe write order: inserts the new entry into `dst_dir` first (reusing
 * a tombstone or appending a block), then tombstones `src_dir`'s slot so
 * `OAFS_ERR_NO_SPACE` leaves `src_dir` untouched. Rewinds both handles.
 *
 * Arguments:
 *   a0 = src_dir       (valid `oafs_file *`)
 *   a1 = old_name_cstr (NUL-terminated ASCII filename)
 *   a2 = dst_dir       (valid `oafs_file *` on the same `oafs_disk`)
 *   a3 = new_name_cstr (NUL-terminated ASCII filename)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_NOT_FOUND (-17), OAFS_ERR_EXISTS (-18),
 *        OAFS_ERR_NO_SPACE (-19), OAFS_ERR_READ_ONLY (-23),
 *        ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_dir_move, "ax", @progbits
.global oafs_dir_move
.type   oafs_dir_move, @function
oafs_dir_move:
    beqz    a0, .Ldmv_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldmv_invalid_early
    beqz    a2, .Ldmv_invalid_early
    andi    t0, a2, 3
    bnez    t0, .Ldmv_invalid_early

    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Ldmv_invalid_early
    andi    t0, t1, 3
    bnez    t0, .Ldmv_invalid_early
    lw      t2, OAFS_FILE_OFF_DISK(a2)
    bne     t1, t2, .Ldmv_invalid_early         /* must be on same volume */

    /* Reject mutations on read-only volumes */
    lw      t0, OAFS_SUPER_OFF_FLAGS(t1)
    andi    t0, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t0, .Ldmv_read_only

    /* Same directory? Delegate directly to oafs_dir_rename */
    lw      t0, OAFS_FILE_OFF_HEAD_LBA(a0)
    lw      t1, OAFS_FILE_OFF_HEAD_LBA(a2)
    bne     t0, t1, .Ldmv_cross
    mv      a2, a3
    tail    oafs_dir_rename

.Ldmv_cross:
    /* Stack layout (176 B, 16-byte aligned):
     *   0..63   : src_entry (64 B, reused for writing into dst_dir)
     *   64..127 : scan_entry (64 B, reused as 4-byte zero buf for tombstone)
     *   128..175: saved ra, s0..s7
     */
    addi    sp, sp, -176
    sw      ra, 172(sp)
    sw      s0, 168(sp)                         /* src_dir */
    sw      s1, 164(sp)                         /* old_name_cstr */
    sw      s2, 160(sp)                         /* dst_dir */
    sw      s3, 156(sp)                         /* new_name_cstr */
    sw      s4, 152(sp)                         /* src_slot_offset */
    sw      s5, 148(sp)                         /* dst scan_offset */
    sw      s6, 144(sp)                         /* dst target_slot_offset */
    sw      s7, 140(sp)                         /* status */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3

    /* Validate both names */
    mv      a0, s1
    mv      a1, zero
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str
    bltz    a0, .Ldmv_done

    mv      a0, s3
    mv      a1, zero
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str
    bltz    a0, .Ldmv_done

    /* 1. Locate active entry in src_dir -> src_entry at sp */
    mv      a0, s0
    mv      a1, s1
    mv      a2, sp
    call    .Ldir_find_entry
    mv      s7, a0
    bltz    s7, .Ldmv_rewind_exit
    mv      s4, a1                              /* s4 = src_slot_offset */

    /* Reject moving a directory directly into itself */
    lw      t0, OAFS_ENTRY_OFF_HEAD_LBA(sp)
    lw      t1, OAFS_FILE_OFF_HEAD_LBA(s2)
    beq     t0, t1, .Ldmv_invalid_arg

    /* 2. Scan dst_dir for duplicate new_name and first tombstone slot */
    mv      a0, s2
    call    oafs_dir_rewind
    mv      s7, a0
    bltz    s7, .Ldmv_rewind_exit

    mv      s5, zero                            /* s5 = scan_offset */
    li      s6, -1                              /* s6 = first_tombstone */

.Ldmv_scan_loop:
    mv      a0, s2
    addi    a1, sp, 64                          /* scan_entry */
    li      a2, OAFS_ENTRY_SIZE
    call    oafs_file_read
    mv      s7, a0
    bltz    s7, .Ldmv_rewind_exit
    beqz    a0, .Ldmv_scan_done
    li      t0, OAFS_ENTRY_SIZE
    bne     a0, t0, .Ldmv_corrupt

    addi    a0, sp, 64                          /* scan_entry */
    call    _oafs_validate_dir_entry
    bltz    a0, .Ldmv_corrupt
    bnez    a0, .Ldmv_check_dup

    li      t1, -1
    bne     s6, t1, .Ldmv_scan_next
    mv      s6, s5
    j       .Ldmv_scan_next

.Ldmv_check_dup:
    addi    a0, sp, (64 + OAFS_ENTRY_OFF_NAME)
    mv      a1, s3
    call    _oafs_streq
    bnez    a0, .Ldmv_exists

.Ldmv_scan_next:
    addi    s5, s5, OAFS_ENTRY_SIZE
    j       .Ldmv_scan_loop

.Ldmv_scan_done:
    li      t0, -1
    bne     s6, t0, .Ldmv_write_dst
    mv      s6, s5                              /* append at EOF */

.Ldmv_write_dst:
    /* Overwrite name field in src_entry with zero-padded new_name */
    mv      a0, s3
    addi    a1, sp, OAFS_ENTRY_OFF_NAME
    li      a2, OAFS_NAME_BUF_SIZE
    li      a3, OAFS_STR_MODE_NAME
    call    _oafs_validate_copy_str

    /* Crash-safe step 1: write entry into dst_dir FIRST */
    mv      a0, s2
    mv      a1, s6
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    mv      s7, a0
    bltz    s7, .Ldmv_rewind_exit

    mv      a0, s2
    mv      a1, sp
    li      a2, OAFS_ENTRY_SIZE
    call    oafs_file_write
    mv      s7, a0
    bltz    s7, .Ldmv_rewind_exit

    /* Crash-safe step 2: tombstone old slot in src_dir (zero flags word) */
    mv      a0, s0
    mv      a1, s4
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    mv      s7, a0
    bltz    s7, .Ldmv_rewind_exit

    sw      zero, 64(sp)
    mv      a0, s0
    addi    a1, sp, 64
    li      a2, 4
    call    oafs_file_write
    mv      s7, a0
    bltz    s7, .Ldmv_rewind_exit

    li      s7, ERR_OK
    j       .Ldmv_rewind_exit

.Ldmv_exists:
    li      s7, OAFS_ERR_EXISTS
    j       .Ldmv_rewind_exit

.Ldmv_corrupt:
    li      s7, OAFS_ERR_CORRUPT
    j       .Ldmv_rewind_exit

.Ldmv_invalid_arg:
    li      s7, ERR_INVALID_ARG

.Ldmv_rewind_exit:
    mv      a0, s0
    call    oafs_dir_rewind
    mv      a0, s2
    call    oafs_dir_rewind
    mv      a0, s7

.Ldmv_done:
    lw      s7, 140(sp)
    lw      s6, 144(sp)
    lw      s5, 148(sp)
    lw      s4, 152(sp)
    lw      s3, 156(sp)
    lw      s2, 160(sp)
    lw      s1, 164(sp)
    lw      s0, 168(sp)
    lw      ra, 172(sp)
    addi    sp, sp, 176
    ret

.Ldmv_read_only:
    li      a0, OAFS_ERR_READ_ONLY
    ret

.Ldmv_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret
.size oafs_dir_move, . - oafs_dir_move
