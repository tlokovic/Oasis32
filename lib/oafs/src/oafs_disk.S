/*
 * ============================================================================
 * OasisFS (`OAFS`) Volume & Disk Operations
 * ============================================================================
 * Implements:
 *   - oafs_disk_open
 *   - oafs_disk_format
 *   - oafs_disk_get_info
 *   - oafs_disk_set_label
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
 * Reads LBA 2048 (`OAFS_SUPER_LBA`) into `disk->superblock`, validates all
 * OasisFS v1 superblock invariants against `BIOS_SD_CAPACITY`, and initializes
 * the caller's in-memory `disk` context (`cached_lba = OAFS_NO_CACHED_LBA`).
 *
 * Arguments:
 *   a0 = disk (out: uninitialized 4-byte-aligned buffer of OAFS_DISK_SIZE B)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_NOT_OAFS (-16),
 *        or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.global oafs_disk_open
.type   oafs_disk_open, @function
oafs_disk_open:
    /* Validate `disk` pointer (non-NULL, 4-byte aligned) */
    beqz    a0, .Ldo_invalid
    andi    t0, a0, 3
    bnez    t0, .Ldo_invalid

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    mv      s0, a0                              /* s0 = disk */

    /* Query physical card capacity in sectors */
    li      a7, BIOS_SD_CAPACITY
    ecall
    bltz    a0, .Ldo_done
    mv      s1, a1                              /* s1 = physical_card_sectors */

    /* Read superblock directly into `disk->superblock` (offset 0x000) */
    li      a0, OAFS_SUPER_LBA
    mv      a1, s0
    li      a7, BIOS_SD_READ
    ecall
    bltz    a0, .Ldo_done

    /* 1. Validate magic ("OAFS") and format version (1) */
    lw      t0, OAFS_SUPER_OFF_MAGIC(s0)
    li      t1, OAFS_MAGIC
    bne     t0, t1, .Ldo_not_oafs

    lw      t0, OAFS_SUPER_OFF_VERSION(s0)
    li      t1, OAFS_VERSION
    bne     t0, t1, .Ldo_not_oafs

    /* 2. Validate total_sectors: > OAFS_DATA_LBA (i.e. >= 2050) and <= card */
    lw      t0, OAFS_SUPER_OFF_TOTAL_SECTORS(s0)
    li      t1, OAFS_DATA_LBA + 1
    bltu    t0, t1, .Ldo_not_oafs
    bgtu    t0, s1, .Ldo_not_oafs

    /* 3. Validate first_unchained_lba: in [2050, total_sectors] */
    lw      t2, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)
    bltu    t2, t1, .Ldo_not_oafs
    bgtu    t2, t0, .Ldo_not_oafs

    /* 4. Validate root_dir_lba: in [2049, first_unchained_lba) */
    lw      t3, OAFS_SUPER_OFF_ROOT_DIR_LBA(s0)
    li      t4, OAFS_DATA_LBA
    bltu    t3, t4, .Ldo_not_oafs
    bgeu    t3, t2, .Ldo_not_oafs

    /* 5. Validate free_list_lba: 0 OR in [2049, first_unchained_lba) */
    lw      t3, OAFS_SUPER_OFF_FREE_LIST_LBA(s0)
    beqz    t3, .Ldo_init_ctx
    bltu    t3, t4, .Ldo_not_oafs
    bgeu    t3, t2, .Ldo_not_oafs

.Ldo_init_ctx:
    /* Initialize cache tag and reserved padding words */
    li      t0, OAFS_NO_CACHED_LBA
    sw      t0, OAFS_DISK_OFF_CACHED_LBA(s0)
    sw      zero, OAFS_DISK_OFF_RESERVED(s0)
    sw      zero, (OAFS_DISK_OFF_RESERVED + 4)(s0)
    sw      zero, (OAFS_DISK_OFF_RESERVED + 8)(s0)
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

.Ldo_done:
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
 * Performs an O(1) OasisFS v1 format (docs/Filesystem.md §7.1):
 *   1. Validates `disk`, `label_cstr`, and `total_sectors` against card size.
 *   2. Writes a single empty root directory block at LBA 2049 (`OAFS_DATA_LBA`).
 *   3. Writes a fresh v1 superblock at LBA 2048 (`root_dir_lba = 2049`,
 *      `free_list_lba = 0`, `first_unchained_lba = 2050`).
 *   4. Leaves the caller's in-memory `disk` context initialized and ready.
 *
 * Arguments:
 *   a0 = disk          (out: uninitialized 4-byte-aligned OAFS_DISK_SIZE B)
 *   a1 = total_sectors (0 = full card capacity, else in [2050, card_sectors])
 *   a2 = label_cstr    (0 = empty label, else 0..31 printable ASCII + NUL)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.global oafs_disk_format
.type   oafs_disk_format, @function
oafs_disk_format:
    /* Validate `disk` pointer (non-NULL, 4-byte aligned) */
    beqz    a0, .Ldf_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldf_invalid_early

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                              /* s0 = disk */
    mv      s1, a1                              /* s1 = requested total_sectors */
    mv      s2, a2                              /* s2 = label_cstr */

    /* Validate label before touching media */
    mv      a0, s2
    mv      a1, zero                            /* validate only */
    li      a2, OAFS_LABEL_BUF_SIZE
    li      a3, OAFS_STR_MODE_LABEL
    call    _oafs_validate_copy_str
    bltz    a0, .Ldf_done

    /* Query physical card capacity */
    li      a7, BIOS_SD_CAPACITY
    ecall
    bltz    a0, .Ldf_done                       /* a1 = physical_card_sectors */

    /* Resolve `total_sectors`: 0 means use full card capacity */
    bnez    s1, .Ldf_check_sectors
    mv      s1, a1

.Ldf_check_sectors:
    li      t0, OAFS_DATA_LBA + 1               /* minimum 2050 sectors */
    bltu    s1, t0, .Ldf_invalid
    bgtu    s1, a1, .Ldf_invalid

    /* Step 1: Zero `sector_buf` (empty root dir block) and flush to LBA 2049 */
    addi    a0, s0, OAFS_DISK_OFF_SECTOR_BUF
    li      a1, SD_SECTOR_SIZE
    call    _oafs_memzero

    mv      a0, s0
    li      a1, OAFS_DATA_LBA
    call    _oafs_cache_flush                   /* also sets cached_lba = 2049 */
    bltz    a0, .Ldf_done

    /* Step 2: Populate fresh superblock at `disk + 0x000` */
    mv      a0, s0
    li      a1, SD_SECTOR_SIZE
    call    _oafs_memzero

    li      t0, OAFS_MAGIC
    sw      t0, OAFS_SUPER_OFF_MAGIC(s0)
    li      t0, OAFS_VERSION
    sw      t0, OAFS_SUPER_OFF_VERSION(s0)
    /* flags = 0 (already zeroed) */
    sw      s1, OAFS_SUPER_OFF_TOTAL_SECTORS(s0)
    li      t0, OAFS_DATA_LBA
    sw      t0, OAFS_SUPER_OFF_ROOT_DIR_LBA(s0)
    /* free_list_lba = 0 (already zeroed) */
    li      t0, OAFS_DATA_LBA + 1
    sw      t0, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s0)

    /* Copy validated label into superblock (already validated above) */
    mv      a0, s2
    addi    a1, s0, OAFS_SUPER_OFF_VOLUME_LABEL
    li      a2, OAFS_LABEL_BUF_SIZE
    li      a3, OAFS_STR_MODE_LABEL
    call    _oafs_validate_copy_str

    /* Zero `disk->reserved[0..2]` */
    sw      zero, OAFS_DISK_OFF_RESERVED(s0)
    sw      zero, (OAFS_DISK_OFF_RESERVED + 4)(s0)
    sw      zero, (OAFS_DISK_OFF_RESERVED + 8)(s0)

    /* Flush superblock to LBA 2048 last (commits the volume) */
    OAFS_LOG1 OAFS_LOG_OPS, "disk_format total_sectors=", s1
    mv      a0, s0
    call    _oafs_super_flush
    j       .Ldf_done

.Ldf_invalid:
    li      a0, ERR_INVALID_ARG

.Ldf_done:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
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
 *   a1 = total_sectors
 *   a2 = root_dir_lba
 *   a3 = free_list_lba
 *   a4 = first_unchained_lba
 * ---------------------------------------------------------------------------- */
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
    lw      a1, OAFS_SUPER_OFF_TOTAL_SECTORS(a0)
    lw      a2, OAFS_SUPER_OFF_ROOT_DIR_LBA(a0)
    lw      a3, OAFS_SUPER_OFF_FREE_LIST_LBA(a0)
    lw      a4, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(a0)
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
 * flushes the superblock synchronously to LBA 2048. Rolls back the in-memory
 * label on superblock write failure.
 *
 * Arguments:
 *   a0 = disk       (valid `oafs_disk *`)
 *   a1 = label_cstr (NUL-terminated ASCII string, or 0 to clear)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.global oafs_disk_set_label
.type   oafs_disk_set_label, @function
oafs_disk_set_label:
    beqz    a0, .Ldsl_invalid_early
    andi    t0, a0, 3
    bnez    t0, .Ldsl_invalid_early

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

    /* Flush superblock to LBA 2048 */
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

.Ldsl_invalid_early:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_disk_stat_space
 *
 * Walks `free_list_lba` (with a hop cap of `first_unchained_lba - 2049` to
 * guard against corrupt cycles) to count recycled free blocks, and combines
 * that with `total_sectors - first_unchained_lba` (untamed frontier blocks).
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
    li      t0, OAFS_DATA_LBA
    bltu    s3, t0, .Ldss_corrupt
    sub     s3, s3, t0                          /* s3 = max_hops */

.Ldss_walk:
    beqz    s1, .Ldss_compute
    bgeu    s2, s3, .Ldss_corrupt               /* cycle detected */

    li      t0, OAFS_DATA_LBA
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
    lw      t0, OAFS_SUPER_OFF_TOTAL_SECTORS(s0)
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
