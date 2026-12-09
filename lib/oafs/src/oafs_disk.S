/*
 * ============================================================================
 * OasisFS (`OAFS`) Volume & Disk Operations
 * ============================================================================
 * Implements:
 *   - oafs_disk_open
 *   - oafs_disk_format
 *   - oafs_disk_get_info
 *   - oafs_disk_set_label
 *   - oafs_disk_set_flags
 *   - oafs_disk_stat_space
 *
 * Calling Convention (RISC-V ILP32):
 *   - Validates caller `disk` pointer (non-NULL, 4-byte aligned) on entry.
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 *   - Zero library-owned global/.bss state.
 *
 * Reference: docs/Filesystem.md §4, §7.1, §9.1, §9.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs_internal.h"
#include "oafs_log.inc"

.section .text

/* ----------------------------------------------------------------------------
 * oafs_disk_open
 *
 * Reads `super_lba` into `disk->superblock`, validates all OasisFS v1
 * superblock invariants against `BIOS_DISK_CAPACITY`, and initializes (or
 * reclaims/switches) the caller's in-memory `disk` context
 * (`cached_lba = OAFS_NO_CACHED_LBA`, `super_lba`, `data_lba = super_lba + 1`).
 *
 * Arguments:
 *   a0 = disk      (out: 4-byte-aligned buffer of OAFS_DISK_SIZE B; may be an
 *                   existing `oafs_disk` to switch volumes)
 *   a1 = super_lba (LBA of volume superblock, >= 1 and < card_sectors)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_NOT_OAFS (-16),
 *        or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_disk_open, "ax", @progbits
.global oafs_disk_open
.type   oafs_disk_open, @function
oafs_disk_open:
    /* Validate `disk` pointer (non-NULL, 4-byte aligned) */
    beqz    a0, .Ldo_invalid
    andi    t0, a0, 3
    bnez    t0, .Ldo_invalid

    /* Always invalidate sector cache before/on failure when reclaiming `disk` */
    li      t0, OAFS_NO_CACHED_LBA
    sw      t0, OAFS_DISK_OFF_CACHED_LBA(a0)

    /* super_lba must be >= 1 so data_lba >= 2 never collides with null LBA 0 */
    beqz    a1, .Ldo_invalid

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)
    mv      s0, a0                              /* s0 = disk */
    mv      s1, a1                              /* s1 = super_lba */

    /* Query physical card capacity in sectors */
    li      a7, BIOS_DISK_CAPACITY
    ecall
    bltz    a0, .Ldo_done
    mv      s2, a1                              /* s2 = physical_card_sectors */
    bgeu    s1, s2, .Ldo_invalid_frame

    /* Read superblock directly into `disk->superblock` (offset 0x000) */
    mv      a0, s1
    mv      a1, s0
    li      a7, BIOS_DISK_READ
    ecall
    bltz    a0, .Ldo_done

    /* 1. Validate magic ("OAFS"), format version (1), and known flags */
    lw      t0, OAFS_SUPER_OFF_MAGIC(s0)
    li      t1, OAFS_MAGIC
    bne     t0, t1, .Ldo_not_oafs

    lw      t0, OAFS_SUPER_OFF_VERSION(s0)
    li      t1, OAFS_VERSION
    bne     t0, t1, .Ldo_not_oafs

    lw      t0, OAFS_SUPER_OFF_FLAGS(s0)
    andi    t0, t0, ~OAFS_SUPER_FLAG_VALID_MASK
    bnez    t0, .Ldo_not_oafs

    /* 2. Validate sector_count >= 2, no uint32_t wrap, end_lba <= card */
    lw      t0, OAFS_SUPER_OFF_SECTOR_COUNT(s0)
    li      t1, 2
    bltu    t0, t1, .Ldo_not_oafs
    add     t0, s1, t0                          /* t0 = end_lba */
    bltu    t0, s1, .Ldo_not_oafs
    bgtu    t0, s2, .Ldo_not_oafs

    /* 3. Validate first_unchained_lba: in [data_lba + 1, end_lba] */
    addi    t4, s1, 1                           /* t4 = data_lba */
    addi    t1, t4, 1                           /* t1 = data_lba + 1 */
    lw      t2, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    bltu    t2, t1, .Ldo_not_oafs
    bgtu    t2, t0, .Ldo_not_oafs

    /* 4. Validate root_dir_lba: in [data_lba, first_unchained_lba) */
    lw      t3, OAFS_SUPER_OFF_ROOT_DIR_LBA(s0)
    bltu    t3, t4, .Ldo_not_oafs
    bgeu    t3, t2, .Ldo_not_oafs

    /* 5. Validate free_list_lba: 0 OR in [data_lba, first_unchained_lba) */
    lw      t3, OAFS_SUPER_OFF_FREE_LIST_LBA(s0)
    beqz    t3, .Ldo_init_ctx
    bltu    t3, t4, .Ldo_not_oafs
    bgeu    t3, t2, .Ldo_not_oafs

.Ldo_init_ctx:
    /* Initialize runtime context geometry and cache tag */
    li      t0, OAFS_NO_CACHED_LBA
    sw      t0, OAFS_DISK_OFF_CACHED_LBA(s0)
    sw      s1, OAFS_DISK_OFF_SUPER_LBA(s0)
    sw      t4, OAFS_DISK_OFF_DATA_LBA(s0)
    sw      zero, OAFS_DISK_OFF_RESERVED(s0)
    lw      t0, OAFS_SUPER_OFF_ROOT_DIR_LBA(s0)
    lw      t1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    OAFS_LOG2 OAFS_LOG_OPS, "disk_open OK root/unchained=", t0, t1
    li      a0, ERR_OK
    j       .Ldo_done

.Ldo_not_oafs:
    lw      t0, OAFS_SUPER_OFF_MAGIC(s0)
    lw      t1, OAFS_SUPER_OFF_VERSION(s0)
    OAFS_LOG2 OAFS_LOG_ERROR, "disk_open NOT_OAFS magic/ver=", t0, t1
    li      a0, OAFS_ERR_NOT_OAFS
    j       .Ldo_done

.Ldo_invalid_frame:
    li      a0, ERR_INVALID_ARG

.Ldo_done:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Ldo_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_disk_format
 *
 * Performs an O(1) position-agnostic OasisFS v1 format (docs/Filesystem.md):
 *   1. Validates `disk`, `super_lba`, `sector_count`, and `label_cstr`.
 *   2. Writes a single empty root directory block at `data_lba = super_lba + 1`.
 *   3. Writes a fresh v1 superblock at `super_lba` (`root_dir_lba = data_lba`,
 *      `free_list_lba = 0`, `first_unchained_lba = data_lba + 1`, `flags = 0`).
 *   4. Leaves the caller's in-memory `disk` context initialized and ready.
 *
 * Arguments:
 *   a0 = disk         (out: 4-byte-aligned OAFS_DISK_SIZE B; may reclaim)
 *   a1 = super_lba    (LBA of volume superblock, >= 1 and < card_sectors)
 *   a2 = sector_count (0 = card_sectors - super_lba, else >= 2 and within card)
 *   a3 = label_cstr   (0 = empty label, else 0..31 printable ASCII + NUL)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_disk_format, "ax", @progbits
.global oafs_disk_format
.type   oafs_disk_format, @function
oafs_disk_format:
    /* Validate `disk` pointer (non-NULL, 4-byte aligned) */
    beqz    a0, .Ldf_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldf_invalid_early

    /* Always invalidate sector cache before/on failure when reclaiming `disk` */
    li      t0, OAFS_NO_CACHED_LBA
    sw      t0, OAFS_DISK_OFF_CACHED_LBA(a0)

    beqz    a1, .Ldf_invalid_early

    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)

    mv      s0, a0                              /* s0 = disk */
    mv      s1, a1                              /* s1 = super_lba */
    mv      s2, a2                              /* s2 = requested sector_count */
    mv      s3, a3                              /* s3 = label_cstr */

    /* Validate label before touching media */
    mv      a0, s3
    mv      a1, zero                            /* validate only */
    li      a2, OAFS_LABEL_BUF_SIZE
    li      a3, OAFS_STR_MODE_LABEL
    call    _oafs_validate_copy_str
    bltz    a0, .Ldf_done

    /* Query physical card capacity */
    li      a7, BIOS_DISK_CAPACITY
    ecall
    bltz    a0, .Ldf_done                       /* a1 = physical_card_sectors */

    bgeu    s1, a1, .Ldf_invalid
    sub     t0, a1, s1                          /* t0 = max_sectors = card - super_lba */

    /* Resolve `sector_count`: 0 means use remainder of card */
    bnez    s2, .Ldf_check_sectors
    mv      s2, t0

.Ldf_check_sectors:
    li      t1, 2                               /* minimum 2 sectors (super + root) */
    bltu    s2, t1, .Ldf_invalid
    bgtu    s2, t0, .Ldf_invalid

    addi    s4, s1, 1                           /* s4 = data_lba = super_lba + 1 */

    /* Step 1: Zero `sector_buf` (empty root dir block) and set half-ring prev_lba -> self */
    addi    a0, s0, OAFS_DISK_OFF_SECTOR_BUF
    li      a1, DISK_SECTOR_SIZE
    call    _oafs_memzero

    addi    t0, s0, OAFS_DISK_OFF_SECTOR_BUF
    sw      s4, OAFS_BLK_OFF_PREV_LBA(t0)

    mv      a0, s0
    mv      a1, s4
    call    _oafs_cache_flush                   /* also sets cached_lba = data_lba */
    bltz    a0, .Ldf_done

    /* Step 2: Populate fresh superblock at `disk + 0x000` */
    mv      a0, s0
    li      a1, DISK_SECTOR_SIZE
    call    _oafs_memzero

    li      t0, OAFS_MAGIC
    sw      t0, OAFS_SUPER_OFF_MAGIC(s0)
    li      t0, OAFS_VERSION
    sw      t0, OAFS_SUPER_OFF_VERSION(s0)
    /* flags = 0 (already zeroed) */
    sw      s2, OAFS_SUPER_OFF_SECTOR_COUNT(s0)
    sw      s4, OAFS_SUPER_OFF_ROOT_DIR_LBA(s0)
    /* free_list_lba = 0 (already zeroed) */
    addi    t0, s4, 1
    sw      t0, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)

    /* Copy validated label into superblock (already validated above) */
    mv      a0, s3
    addi    a1, s0, OAFS_SUPER_OFF_VOLUME_LABEL
    li      a2, OAFS_LABEL_BUF_SIZE
    li      a3, OAFS_STR_MODE_LABEL
    call    _oafs_validate_copy_str

    /* Store runtime geometry before flushing superblock */
    sw      s1, OAFS_DISK_OFF_SUPER_LBA(s0)
    sw      s4, OAFS_DISK_OFF_DATA_LBA(s0)
    sw      zero, OAFS_DISK_OFF_RESERVED(s0)

    /* Flush superblock to `super_lba` last (commits the volume) */
    OAFS_LOG2 OAFS_LOG_OPS, "disk_format super/count=", s1, s2
    mv      a0, s0
    call    _oafs_super_flush
    j       .Ldf_done

.Ldf_invalid:
    li      a0, ERR_INVALID_ARG

.Ldf_done:
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

.Ldf_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_disk_get_info
 *
 * Zero-I/O accessor returning volume metadata from `disk->superblock`.
 * If `label_buf` is non-NULL, copies the 32-byte NUL-terminated volume label
 * directly from `disk->superblock`.
 *
 * Arguments:
 *   a0 = disk      (valid `oafs_disk *`)
 *   a1 = label_buf (32-byte destination buffer, or 0 to skip)
 * Returns:
 *   a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 *   a1 = sector_count
 *   a2 = root_dir_lba
 *   a3 = free_list_lba
 *   a4 = first_unchained_lba
 *   a5 = flags (OAFS_SUPER_FLAG_*)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_disk_get_info, "ax", @progbits
.global oafs_disk_get_info
.type   oafs_disk_get_info, @function
oafs_disk_get_info:
    beqz    a0, .Ldgi_invalid
    andi    t0, a0, 3
    bnez    t0, .Ldgi_invalid

    /* Copy 32-byte volume_label if caller supplied a buffer */
    beqz    a1, .Ldgi_load_fields
    addi    t0, a0, OAFS_SUPER_OFF_VOLUME_LABEL
    li      t1, OAFS_LABEL_BUF_SIZE
.Ldgi_copy_loop:
    lbu     t2, 0(t0)
    sb      t2, 0(a1)
    addi    t0, t0, 1
    addi    a1, a1, 1
    addi    t1, t1, -1
    bnez    t1, .Ldgi_copy_loop

.Ldgi_load_fields:
    lw      a1, OAFS_SUPER_OFF_SECTOR_COUNT(a0)
    lw      a2, OAFS_SUPER_OFF_ROOT_DIR_LBA(a0)
    lw      a3, OAFS_SUPER_OFF_FREE_LIST_LBA(a0)
    lw      a4, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(a0)
    lw      a5, OAFS_SUPER_OFF_FLAGS(a0)
    li      a0, ERR_OK
    ret

.Ldgi_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_disk_set_label
 *
 * Validates `label_cstr` (0..31 printable ASCII chars, or NULL to clear),
 * updates `disk->superblock.volume_label` (zero-padded to 32 bytes), and
 * flushes the superblock synchronously to `disk->super_lba`. Rolls back the
 * in-memory label on superblock write failure.
 *
 * Arguments:
 *   a0 = disk       (valid `oafs_disk *`)
 *   a1 = label_cstr (NUL-terminated ASCII string, or 0 to clear)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_READ_ONLY (-23),
 *        or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_disk_set_label, "ax", @progbits
.global oafs_disk_set_label
.type   oafs_disk_set_label, @function
oafs_disk_set_label:
    beqz    a0, .Ldsl_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldsl_invalid_early

    lw      t0, OAFS_SUPER_OFF_FLAGS(a0)
    andi    t0, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t0, .Ldsl_read_only

    /* Stack layout (48 B, 16-byte aligned):
     *   0..31 : saved old 32-byte volume_label (for rollback on I/O error)
     *   32    : s1
     *   36    : s0
     *   40    : ra
     */
    addi    sp, sp, -48
    sw      ra, 40(sp)
    sw      s0, 36(sp)
    sw      s1, 32(sp)

    mv      s0, a0                              /* s0 = disk */
    mv      s1, a1                              /* s1 = label_cstr */

    /* Validate label before mutating `disk->superblock` */
    mv      a0, s1
    mv      a1, zero
    li      a2, OAFS_LABEL_BUF_SIZE
    li      a3, OAFS_STR_MODE_LABEL
    call    _oafs_validate_copy_str
    bltz    a0, .Ldsl_done

    /* Save existing label on stack for rollback */
    mv      a0, sp
    addi    a1, s0, OAFS_SUPER_OFF_VOLUME_LABEL
    li      a2, OAFS_LABEL_BUF_SIZE
    call    _oafs_memcpy

    /* Write new zero-padded label into resident superblock */
    mv      a0, s1
    addi    a1, s0, OAFS_SUPER_OFF_VOLUME_LABEL
    li      a2, OAFS_LABEL_BUF_SIZE
    li      a3, OAFS_STR_MODE_LABEL
    call    _oafs_validate_copy_str

    /* Flush superblock to `disk->super_lba` */
    mv      a0, s0
    call    _oafs_super_flush
    bgez    a0, .Ldsl_done

    /* Flush failed: roll back resident superblock label */
    mv      s1, a0                              /* preserve error code */
    addi    a0, s0, OAFS_SUPER_OFF_VOLUME_LABEL
    mv      a1, sp
    li      a2, OAFS_LABEL_BUF_SIZE
    call    _oafs_memcpy
    mv      a0, s1

.Ldsl_done:
    lw      s1, 32(sp)
    lw      s0, 36(sp)
    lw      ra, 40(sp)
    addi    sp, sp, 48
    ret

.Ldsl_read_only:
    li      a0, OAFS_ERR_READ_ONLY
    ret

.Ldsl_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_disk_set_flags
 *
 * Updates `disk->superblock.flags` (validating that no reserved bits are set)
 * and flushes the superblock synchronously to `disk->super_lba`.
 * One-way seal semantics: if `OAFS_SUPER_FLAG_READONLY` is already set on the
 * volume, fails immediately with `OAFS_ERR_READ_ONLY`.
 *
 * Arguments:
 *   a0 = disk  (valid `oafs_disk *`)
 *   a1 = flags (bitmask of `OAFS_SUPER_FLAG_*`)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_READ_ONLY (-23),
 *        or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_disk_set_flags, "ax", @progbits
.global oafs_disk_set_flags
.type   oafs_disk_set_flags, @function
oafs_disk_set_flags:
    beqz    a0, .Ldsf_invalid
    andi    t0, a0, 3
    bnez    t0, .Ldsf_invalid

    andi    t0, a1, ~OAFS_SUPER_FLAG_VALID_MASK
    bnez    t0, .Ldsf_invalid

    lw      t0, OAFS_SUPER_OFF_FLAGS(a0)
    andi    t1, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t1, .Ldsf_read_only

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                              /* s0 = disk */
    mv      s1, t0                              /* s1 = old flags */
    sw      a1, OAFS_SUPER_OFF_FLAGS(s0)

    mv      a0, s0
    call    _oafs_super_flush
    bgez    a0, .Ldsf_done

    /* Flush failed: roll back in-memory flags */
    sw      s1, OAFS_SUPER_OFF_FLAGS(s0)

.Ldsf_done:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Ldsf_read_only:
    li      a0, OAFS_ERR_READ_ONLY
    ret

.Ldsf_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_disk_stat_space
 *
 * Walks `free_list_lba` (with a hop cap of `first_unchained_lba - data_lba` to
 * guard against corrupt cycles) to count recycled free blocks, and combines
 * that with `end_lba - first_unchained_lba` (untamed frontier blocks).
 *
 * Arguments:
 *   a0 = disk (valid `oafs_disk *`)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22),
 *        or BIOS error (< 0)
 *   a1 = total_free_blocks (unchained_blocks + free_list_blocks)
 *   a2 = unchained_blocks
 *   a3 = free_list_blocks
 * ---------------------------------------------------------------------------- */
.section .text.oafs_disk_stat_space, "ax", @progbits
.global oafs_disk_stat_space
.type   oafs_disk_stat_space, @function
oafs_disk_stat_space:
    beqz    a0, .Ldss_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldss_invalid_early

    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                              /* s0 = disk */
    lw      s1, OAFS_SUPER_OFF_FREE_LIST_LBA(s0)/* s1 = cur_lba */
    mv      s2, zero                            /* s2 = free_list_blocks */

    /* Cycle guard: free list cannot exceed total chained blocks */
    lw      s3, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    lw      t0, OAFS_DISK_OFF_DATA_LBA(s0)
    bltu    s3, t0, .Ldss_corrupt
    sub     s3, s3, t0                          /* s3 = max_hops */

.Ldss_walk:
    beqz    s1, .Ldss_compute
    bgeu    s2, s3, .Ldss_corrupt               /* cycle detected */

    lw      t0, OAFS_DISK_OFF_DATA_LBA(s0)
    bltu    s1, t0, .Ldss_corrupt
    lw      t1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    bgeu    s1, t1, .Ldss_corrupt

    mv      a0, s0
    mv      a1, s1
    call    _oafs_cache_read
    bltz    a0, .Ldss_done

    lw      s1, OAFS_BLK_OFF_NEXT_LBA(a1)
    addi    s2, s2, 1
    j       .Ldss_walk

.Ldss_compute:
    lw      t0, OAFS_DISK_OFF_SUPER_LBA(s0)
    lw      t2, OAFS_SUPER_OFF_SECTOR_COUNT(s0)
    add     t0, t0, t2                          /* t0 = end_lba */
    lw      t1, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    bgtu    t1, t0, .Ldss_corrupt

    sub     a2, t0, t1                          /* a2 = unchained_blocks */
    mv      a3, s2                              /* a3 = free_list_blocks */
    add     a1, a2, a3                          /* a1 = total_free_blocks */
    li      a0, ERR_OK
    j       .Ldss_done

.Ldss_corrupt:
    OAFS_LOG1 OAFS_LOG_ERROR, "disk_stat_space CORRUPT lba=", s1
    li      a0, OAFS_ERR_CORRUPT

.Ldss_done:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

.Ldss_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret
