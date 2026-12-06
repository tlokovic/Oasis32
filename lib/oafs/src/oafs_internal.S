/*
 * ============================================================================
 * OasisFS (`OAFS`) Internal Helpers
 * ============================================================================
 * Private shared helpers for lib/oafs/src/ (`oafs_disk.S`, `oafs_file.S`,
 * `oafs_dir.S`). Not part of the public ABI.
 *
 * Preconditions:
 *   - Public API entry points validate caller pointers (non-NULL, 4-byte
 *     aligned) before calling into these helpers.
 *   - All functions obey the standard RISC-V ILP32 calling convention
 *     (preserve s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls).
 *   - Zero library-owned global/.bss state.
 *
 * Reference: docs/Filesystem.md §4-§7, §9.1-§9.2
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs_internal.h"
#include "oafs_log.inc"

.section .text

/* ============================================================================
 * 1. Sector Cache & Superblock I/O
 * ============================================================================ */

/* ----------------------------------------------------------------------------
 * _oafs_cache_read
 *
 * Ensures sector `lba` is resident in `disk->sector_buf`.
 *   - Fast path: if `disk->cached_lba == lba`, returns immediately with 0 I/O.
 *   - Slow path: reads `lba` via BIOS_SD_READ into `disk->sector_buf`. On
 *     error, invalidates `disk->cached_lba` (`OAFS_NO_CACHED_LBA`).
 *
 * Note: Never call this with `lba == disk->super_lba`; the superblock
 * lives in its own disjoint buffer at `disk + OAFS_DISK_OFF_SUPERBLOCK`.
 *
 * Arguments:
 *   a0 = disk (valid `oafs_disk *`)
 *   a1 = lba  (target 512-byte sector LBA)
 * Returns:
 *   a0 = ERR_OK (0) or BIOS error (< 0)
 *   a1 = &disk->sector_buf (valid when a0 == ERR_OK)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_cache_read, "ax", @progbits
.global _oafs_cache_read
.type   _oafs_cache_read, @function
_oafs_cache_read:
    lw      t0, OAFS_DISK_OFF_CACHED_LBA(a0)
    beq     t0, a1, .Lcr_hit

    /* Cache miss: preserve disk (s0) and lba (s1) across BIOS_SD_READ */
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0
    mv      s1, a1

    OAFS_LOG1 OAFS_LOG_IO, "cache_read MISS lba=", s1
    mv      a0, s1                              /* a0 = lba */
    addi    a1, s0, OAFS_DISK_OFF_SECTOR_BUF    /* a1 = &disk->sector_buf */
    li      a7, BIOS_SD_READ
    ecall
    bltz    a0, .Lcr_err

    sw      s1, OAFS_DISK_OFF_CACHED_LBA(s0)
    addi    a1, s0, OAFS_DISK_OFF_SECTOR_BUF
    j       .Lcr_done

.Lcr_err:
    OAFS_LOG2 OAFS_LOG_ERROR, "cache_read ERR lba/err=", s1, a0
    /* Invalidate cache tag so stale/partial buffer data is never reused */
    li      t0, OAFS_NO_CACHED_LBA
    sw      t0, OAFS_DISK_OFF_CACHED_LBA(s0)

.Lcr_done:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lcr_hit:
    OAFS_LOG1 OAFS_LOG_IO, "cache_read HIT lba=", a1
    addi    a1, a0, OAFS_DISK_OFF_SECTOR_BUF
    li      a0, ERR_OK
    ret


/* ----------------------------------------------------------------------------
 * _oafs_cache_flush
 *
 * Writes `disk->sector_buf` synchronously to `lba` via BIOS_SD_WRITE.
 *   - On success, sets `disk->cached_lba = lba` (so newly constructed blocks
 *     written directly into `sector_buf` remain cached).
 *   - On error, invalidates `disk->cached_lba` (`OAFS_NO_CACHED_LBA`).
 *
 * Arguments:
 *   a0 = disk (valid `oafs_disk *`)
 *   a1 = lba  (destination 512-byte sector LBA)
 * Returns:
 *   a0 = ERR_OK (0) or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_cache_flush, "ax", @progbits
.global _oafs_cache_flush
.type   _oafs_cache_flush, @function
_oafs_cache_flush:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0
    mv      s1, a1

    OAFS_LOG1 OAFS_LOG_IO, "cache_flush lba=", s1
    mv      a0, s1                              /* a0 = lba */
    addi    a1, s0, OAFS_DISK_OFF_SECTOR_BUF    /* a1 = &disk->sector_buf */
    li      a7, BIOS_SD_WRITE
    ecall
    bltz    a0, .Lcf_err

    sw      s1, OAFS_DISK_OFF_CACHED_LBA(s0)
    j       .Lcf_done

.Lcf_err:
    OAFS_LOG2 OAFS_LOG_ERROR, "cache_flush ERR lba/err=", s1, a0
    li      t0, OAFS_NO_CACHED_LBA
    sw      t0, OAFS_DISK_OFF_CACHED_LBA(s0)

.Lcf_done:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ----------------------------------------------------------------------------
 * _oafs_super_flush
 *
 * Writes the resident 512-byte superblock (`disk + OAFS_DISK_OFF_SUPERBLOCK`,
 * offset 0x000) synchronously to `disk->super_lba`. Never touches
 * `sector_buf` or `cached_lba`.
 *
 * Arguments:
 *   a0 = disk (valid `oafs_disk *`)
 * Returns:
 *   a0 = ERR_OK (0) or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_super_flush, "ax", @progbits
.global _oafs_super_flush
.type   _oafs_super_flush, @function
_oafs_super_flush:
    lw      t0, OAFS_SUPER_OFF_FREE_LIST_LBA(a0)
    lw      t1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(a0)
    OAFS_LOG2 OAFS_LOG_IO, "super_flush free/unchained=", t0, t1
    /* `superblock` sits at offset 0x000 of `disk`, so `a0` is `buf_ptr` */
    mv      a1, a0
    lw      a0, OAFS_DISK_OFF_SUPER_LBA(a1)
    li      a7, BIOS_SD_WRITE
    ecall
    bgez    a0, .Lsf_ret
    OAFS_LOG1 OAFS_LOG_ERROR, "super_flush ERR=", a0
.Lsf_ret:
    ret


/* ============================================================================
 * 2. Chained-Block Validation, Allocation & Reclamation
 * ============================================================================ */

/* ----------------------------------------------------------------------------
 * _oafs_read_block
 *
 * Reads an active file or directory block into `disk->sector_buf` and verifies
 * all OasisFS §5 active-block invariants:
 *   1. `data_lba <= lba < first_unchained_lba`
 *   2. `prev_lba == 0` (then `file_offset == 0`) OR `prev_lba` in valid range
 *   3. `bytes_used <= 496`
 *   4. If `next_lba != 0`: `next_lba` in valid range AND `bytes_used == 496`
 *   5. `file_offset % 496 == 0`
 *
 * Note: Free-list blocks ignore `file_offset` and `bytes_used`, so free-list
 * walks call `_oafs_cache_read` directly rather than `_oafs_read_block`.
 *
 * Arguments:
 *   a0 = disk (valid `oafs_disk *`)
 *   a1 = lba  (chained block LBA)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 *   a1 = &disk->sector_buf (valid when a0 == ERR_OK)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_read_block, "ax", @progbits
.global _oafs_read_block
.type   _oafs_read_block, @function
_oafs_read_block:
    /* Check LBA bounds before issuing any disk I/O */
    lw      t0, OAFS_DISK_OFF_DATA_LBA(a0)
    bltu    a1, t0, .Lrb_corrupt_early
    lw      t1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(a0)
    bgeu    a1, t1, .Lrb_corrupt_early

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    call    _oafs_cache_read
    bltz    a0, .Lrb_done

    /* Load header fields from `sector_buf` (a1) */
    lw      t0, OAFS_BLK_OFF_PREV_LBA(a1)       /* t0 = prev_lba */
    lw      t1, OAFS_BLK_OFF_NEXT_LBA(a1)       /* t1 = next_lba */
    lw      t2, OAFS_BLK_OFF_FILE_OFFSET(a1)    /* t2 = file_offset */
    lw      t3, OAFS_BLK_OFF_BYTES_USED(a1)     /* t3 = bytes_used */

    lw      t4, OAFS_DISK_OFF_DATA_LBA(s0)      /* t4 = data_lba */
    lw      t5, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    li      t6, OAFS_BLOCK_DATA_SIZE            /* t6 = 496 */

    /* Check prev_lba and head file_offset */
    beqz    t0, .Lrb_check_head_off
    bltu    t0, t4, .Lrb_corrupt
    bgeu    t0, t5, .Lrb_corrupt
    j       .Lrb_check_used

.Lrb_check_head_off:
    bnez    t2, .Lrb_corrupt                    /* head block must start at 0 */

.Lrb_check_used:
    bgtu    t3, t6, .Lrb_corrupt                /* bytes_used must be <= 496 */

    /* Check next_lba and strictly-full interior invariant */
    beqz    t1, .Lrb_check_off_mod
    bltu    t1, t4, .Lrb_corrupt
    bgeu    t1, t5, .Lrb_corrupt
    bne     t3, t6, .Lrb_corrupt                /* non-tail must have 496 used */

.Lrb_check_off_mod:
    remu    t4, t2, t6                          /* file_offset % 496 == 0 */
    bnez    t4, .Lrb_corrupt

    li      a0, ERR_OK
    j       .Lrb_done

.Lrb_corrupt:
    lw      t0, OAFS_DISK_OFF_CACHED_LBA(s0)
    OAFS_LOG2 OAFS_LOG_ERROR, "read_block CORRUPT lba/used=", t0, t3
    li      a0, OAFS_ERR_CORRUPT

.Lrb_done:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lrb_corrupt_early:
    OAFS_LOG1 OAFS_LOG_ERROR, "read_block OOB lba=", a1
    li      a0, OAFS_ERR_CORRUPT
    ret


/* ----------------------------------------------------------------------------
 * _oafs_alloc_block
 *
 * Allocates one 512-byte block LBA according to OasisFS §7.2:
 *   1. If `free_list_lba != 0`: pops the head block `B`, clears `B.next_lba`'s
 *      `prev_lba = 0` (if non-zero), updates `superblock.free_list_lba`, and
 *      flushes the superblock.
 *   2. Else if `first_unchained_lba < super_lba + sector_count`: claims `B =
 *      first_unchained_lba`, increments `first_unchained_lba`, and flushes the
 *      superblock.
 *   3. Else returns `OAFS_ERR_NO_SPACE`.
 *
 * On superblock write failure, rolls back the mutated superblock word in RAM.
 * Callers are responsible for initializing and flushing the returned block `B`.
 *
 * Arguments:
 *   a0 = disk (valid `oafs_disk *`)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_NO_SPACE (-19), OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 *   a1 = new_lba (valid when a0 == ERR_OK)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_alloc_block, "ax", @progbits
.global _oafs_alloc_block
.type   _oafs_alloc_block, @function
_oafs_alloc_block:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                              /* s0 = disk */
    lw      s1, OAFS_SUPER_OFF_FREE_LIST_LBA(s0)
    beqz    s1, .Lab_unchained

    /* --- Path 1: Pop head block `s1` from `free_list_lba` --- */
    lw      t0, OAFS_DISK_OFF_DATA_LBA(s0)
    bltu    s1, t0, .Lab_corrupt
    lw      t1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    bgeu    s1, t1, .Lab_corrupt

    mv      a0, s0
    mv      a1, s1
    call    _oafs_cache_read
    bltz    a0, .Lab_done

    lw      s2, OAFS_BLK_OFF_NEXT_LBA(a1)       /* s2 = N = B.next_lba */
    beqz    s2, .Lab_update_free_head

    /* Validate N and clear N.prev_lba = 0 so N becomes a clean list head */
    lw      t0, OAFS_DISK_OFF_DATA_LBA(s0)
    bltu    s2, t0, .Lab_corrupt
    lw      t1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    bgeu    s2, t1, .Lab_corrupt

    mv      a0, s0
    mv      a1, s2
    call    _oafs_cache_read
    bltz    a0, .Lab_done

    sw      zero, OAFS_BLK_OFF_PREV_LBA(a1)
    mv      a0, s0
    mv      a1, s2
    call    _oafs_cache_flush
    bltz    a0, .Lab_done

.Lab_update_free_head:
    OAFS_LOG2 OAFS_LOG_OPS, "alloc_block free lba/next=", s1, s2
    sw      s2, OAFS_SUPER_OFF_FREE_LIST_LBA(s0)
    mv      a0, s0
    call    _oafs_super_flush
    bgez    a0, .Lab_ok

    /* Roll back in-memory superblock on write failure */
    sw      s1, OAFS_SUPER_OFF_FREE_LIST_LBA(s0)
    j       .Lab_done

    /* --- Path 2: Claim next sector from the unchained frontier --- */
.Lab_unchained:
    lw      s1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    lw      t0, OAFS_DISK_OFF_SUPER_LBA(s0)
    lw      t1, OAFS_SUPER_OFF_SECTOR_COUNT(s0)
    add     t0, t0, t1                          /* t0 = end_lba */
    bgeu    s1, t0, .Lab_no_space

    addi    s2, s1, 1
    OAFS_LOG2 OAFS_LOG_OPS, "alloc_block frontier lba/next=", s1, s2
    sw      s2, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    mv      a0, s0
    call    _oafs_super_flush
    bgez    a0, .Lab_ok

    /* Roll back in-memory superblock on write failure */
    sw      s1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    j       .Lab_done

.Lab_ok:
    mv      a1, s1                              /* a1 = allocated LBA */
    li      a0, ERR_OK
    j       .Lab_done

.Lab_no_space:
    OAFS_LOG0 OAFS_LOG_ERROR, "alloc_block NO_SPACE"
    li      a0, OAFS_ERR_NO_SPACE
    j       .Lab_done

.Lab_corrupt:
    OAFS_LOG1 OAFS_LOG_ERROR, "alloc_block CORRUPT lba=", s1
    li      a0, OAFS_ERR_CORRUPT

.Lab_done:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret


/* ----------------------------------------------------------------------------
 * _oafs_free_chain
 *
 * Splices an entire block chain starting at `head_lba` onto the front of
 * `superblock.free_list_lba` (OasisFS §7.3):
 *   1. Walks from `head_lba` to tail `T` (`T.next_lba == 0`), capping hops at
 *      `first_unchained_lba - data_lba` to guard against corrupt cycles.
 *   2. Sets `T.next_lba = old_free` (and `T.prev_lba = 0` if `head_lba == T`),
 *      then flushes `T`.
 *   3. If `old_free != 0`, sets `old_free.prev_lba = T` and flushes `old_free`.
 *   4. If `head_lba != T`, ensures `head_lba.prev_lba = 0` (needed when
 *      detaching a trailing chain during `oafs_file_truncate`) and flushes.
 *   5. Updates `superblock.free_list_lba = head_lba` and flushes superblock
 *      (rolling back in-memory superblock on flush error).
 *
 * Arguments:
 *   a0 = disk     (valid `oafs_disk *`)
 *   a1 = head_lba (first block of chain to reclaim)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_free_chain, "ax", @progbits
.global _oafs_free_chain
.type   _oafs_free_chain, @function
_oafs_free_chain:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)

    mv      s0, a0                              /* s0 = disk */
    mv      s1, a1                              /* s1 = head_lba */
    mv      s2, a1                              /* s2 = cur_lba (walks to tail T) */

    /* Cycle guard: chain cannot exceed total chained blocks on volume */
    lw      s3, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    lw      t0, OAFS_DISK_OFF_DATA_LBA(s0)
    bltu    s3, t0, .Lfc_corrupt
    sub     s3, s3, t0                          /* s3 = remaining hop budget */

.Lfc_walk:
    beqz    s3, .Lfc_corrupt                    /* cycle detected */
    lw      t0, OAFS_DISK_OFF_DATA_LBA(s0)
    bltu    s2, t0, .Lfc_corrupt
    lw      t1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    bgeu    s2, t1, .Lfc_corrupt

    mv      a0, s0
    mv      a1, s2
    call    _oafs_cache_read
    bltz    a0, .Lfc_done

    lw      t0, OAFS_BLK_OFF_NEXT_LBA(a1)
    beqz    t0, .Lfc_found_tail                 /* s2 = tail T; a1 = &sector_buf(T) */

    mv      s2, t0
    addi    s3, s3, -1
    j       .Lfc_walk

.Lfc_found_tail:
    OAFS_LOG2 OAFS_LOG_OPS, "free_chain head/tail=", s1, s2
    /* Link tail T -> old_free (s4) while T is already resident in sector_buf */
    lw      s4, OAFS_SUPER_OFF_FREE_LIST_LBA(s0)
    sw      s4, OAFS_BLK_OFF_NEXT_LBA(a1)
    bne     s1, s2, .Lfc_flush_tail
    sw      zero, OAFS_BLK_OFF_PREV_LBA(a1)     /* 1-block chain: clear prev_lba */

.Lfc_flush_tail:
    mv      a0, s0
    mv      a1, s2
    call    _oafs_cache_flush
    bltz    a0, .Lfc_done

    /* Back-link old_free.prev_lba = T if free list was non-empty */
    beqz    s4, .Lfc_fix_head
    lw      t0, OAFS_DISK_OFF_DATA_LBA(s0)
    bltu    s4, t0, .Lfc_corrupt
    lw      t1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    bgeu    s4, t1, .Lfc_corrupt

    mv      a0, s0
    mv      a1, s4
    call    _oafs_cache_read
    bltz    a0, .Lfc_done

    sw      s2, OAFS_BLK_OFF_PREV_LBA(a1)
    mv      a0, s0
    mv      a1, s4
    call    _oafs_cache_flush
    bltz    a0, .Lfc_done

.Lfc_fix_head:
    /* For multi-block chains, ensure head_lba.prev_lba == 0 (e.g. truncate) */
    beq     s1, s2, .Lfc_update_super
    mv      a0, s0
    mv      a1, s1
    call    _oafs_cache_read
    bltz    a0, .Lfc_done

    lw      t0, OAFS_BLK_OFF_PREV_LBA(a1)
    beqz    t0, .Lfc_update_super
    sw      zero, OAFS_BLK_OFF_PREV_LBA(a1)
    mv      a0, s0
    mv      a1, s1
    call    _oafs_cache_flush
    bltz    a0, .Lfc_done

.Lfc_update_super:
    sw      s1, OAFS_SUPER_OFF_FREE_LIST_LBA(s0)
    mv      a0, s0
    call    _oafs_super_flush
    bgez    a0, .Lfc_done

    /* Roll back in-memory superblock on write failure */
    sw      s4, OAFS_SUPER_OFF_FREE_LIST_LBA(s0)
    j       .Lfc_done

.Lfc_corrupt:
    OAFS_LOG2 OAFS_LOG_ERROR, "free_chain CORRUPT head/cur=", s1, s2
    li      a0, OAFS_ERR_CORRUPT

.Lfc_done:
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret


/* ============================================================================
 * 3. String Validation & Byte Utilities (Leaf Functions)
 * ============================================================================ */

/* ----------------------------------------------------------------------------
 * _oafs_validate_copy_str
 *
 * Validates a NUL-terminated ASCII string and optionally copies it into
 * `dst_buf` with full trailing zero-padding (leaving `dst_buf` untouched if
 * validation fails).
 *
 * Modes:
 *   OAFS_STR_MODE_LABEL (0): 0..buf_size-1 printable ASCII (0x20..0x7E);
 *                            '/' allowed; `src_cstr == 0` treated as empty.
 *   OAFS_STR_MODE_NAME  (1): 1..buf_size-1 printable ASCII (0x20..0x7E);
 *                            '/' (0x2F) and `src_cstr == 0` forbidden.
 *
 * Arguments:
 *   a0 = src_cstr (NUL-terminated ASCII string, or 0 in LABEL mode)
 *   a1 = dst_buf  (destination buffer of `buf_size` bytes, or 0 to validate only)
 *   a2 = buf_size (total buffer capacity including NUL, e.g. 32 or 48)
 *   a3 = mode     (OAFS_STR_MODE_LABEL or OAFS_STR_MODE_NAME)
 * Returns:
 *   a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_validate_copy_str, "ax", @progbits
.global _oafs_validate_copy_str
.type   _oafs_validate_copy_str, @function
_oafs_validate_copy_str:
    beqz    a2, .Lvcs_invalid

    /* Handle NULL source pointer */
    bnez    a0, .Lvcs_scan_init
    bnez    a3, .Lvcs_invalid                   /* NAME mode forbids NULL */
    beqz    a1, .Lvcs_ok                        /* LABEL + NULL src + NULL dst */
    mv      t0, zero                            /* len = 0; jump to zero-pad */
    j       .Lvcs_pad_loop

.Lvcs_scan_init:
    /* Pass 1: validate length and character set without mutating dst_buf */
    mv      t0, zero                            /* t0 = len */
    addi    t1, a2, -1                          /* t1 = max_len = buf_size - 1 */
    li      t3, 0x20                            /* min printable ASCII */
    li      t4, 0x7E                            /* max printable ASCII */
    li      t5, 0x2F                            /* '/' */

.Lvcs_scan_loop:
    add     t6, a0, t0
    lbu     t2, 0(t6)
    beqz    t2, .Lvcs_scan_done

    bgeu    t0, t1, .Lvcs_invalid               /* exceeds max_len */
    bltu    t2, t3, .Lvcs_invalid               /* < 0x20 */
    bgtu    t2, t4, .Lvcs_invalid               /* > 0x7E */
    beqz    a3, .Lvcs_scan_next                 /* LABEL mode allows '/' */
    beq     t2, t5, .Lvcs_invalid               /* NAME mode forbids '/' */

.Lvcs_scan_next:
    addi    t0, t0, 1
    j       .Lvcs_scan_loop

.Lvcs_scan_done:
    beqz    a3, .Lvcs_copy_check
    beqz    t0, .Lvcs_invalid                   /* NAME mode forbids empty */

.Lvcs_copy_check:
    beqz    a1, .Lvcs_ok                        /* validate-only mode */

    /* Pass 2: copy `t0` bytes and zero-pad [t0 .. buf_size-1] */
    mv      t1, zero
.Lvcs_copy_loop:
    beq     t1, t0, .Lvcs_pad_loop
    add     t2, a0, t1
    lbu     t3, 0(t2)
    add     t2, a1, t1
    sb      t3, 0(t2)
    addi    t1, t1, 1
    j       .Lvcs_copy_loop

.Lvcs_pad_loop:
    beq     t0, a2, .Lvcs_ok
    add     t2, a1, t0
    sb      zero, 0(t2)
    addi    t0, t0, 1
    j       .Lvcs_pad_loop

.Lvcs_ok:
    li      a0, ERR_OK
    ret

.Lvcs_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * _oafs_streq
 *
 * Case-sensitive NUL-terminated ASCII string equality comparison.
 *
 * Arguments:
 *   a0 = s1 (non-NULL NUL-terminated string)
 *   a1 = s2 (non-NULL NUL-terminated string)
 * Returns:
 *   a0 = 1 if equal, 0 if different
 * ---------------------------------------------------------------------------- */
.section .text._oafs_streq, "ax", @progbits
.global _oafs_streq
.type   _oafs_streq, @function
_oafs_streq:
.Lse_loop:
    lbu     t0, 0(a0)
    lbu     t1, 0(a1)
    bne     t0, t1, .Lse_neq
    beqz    t0, .Lse_eq
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       .Lse_loop

.Lse_eq:
    li      a0, 1
    ret

.Lse_neq:
    li      a0, 0
    ret


/* ----------------------------------------------------------------------------
 * _oafs_memzero
 *
 * Zero-fills `len` bytes starting at `dst`.
 *
 * Arguments:
 *   a0 = dst (destination pointer)
 *   a1 = len (byte count)
 * Returns:
 *   (none; clobbers a0, a1)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_memzero, "ax", @progbits
.global _oafs_memzero
.type   _oafs_memzero, @function
_oafs_memzero:
    beqz    a1, .Lmz_done
.Lmz_loop:
    sb      zero, 0(a0)
    addi    a0, a0, 1
    addi    a1, a1, -1
    bnez    a1, .Lmz_loop
.Lmz_done:
    ret


/* ----------------------------------------------------------------------------
 * _oafs_memcpy
 *
 * Copies `len` bytes from `src` to `dst` (non-overlapping).
 *
 * Arguments:
 *   a0 = dst (destination pointer)
 *   a1 = src (source pointer)
 *   a2 = len (byte count)
 * Returns:
 *   (none; clobbers a0, a1, a2, t0)
 * ---------------------------------------------------------------------------- */
.section .text._oafs_memcpy, "ax", @progbits
.global _oafs_memcpy
.type   _oafs_memcpy, @function
_oafs_memcpy:
    beqz    a2, .Lmc_done
.Lmc_loop:
    lbu     t0, 0(a1)
    sb      t0, 0(a0)
    addi    a0, a0, 1
    addi    a1, a1, 1
    addi    a2, a2, -1
    bnez    a2, .Lmc_loop
.Lmc_done:
    ret
