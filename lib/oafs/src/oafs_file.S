/*
 * ============================================================================
 * OasisFS (`OAFS`) Block-Chained File Stream Operations
 * ============================================================================
 * Implements:
 *   - oafs_file_open_root
 *   - oafs_file_open_lba
 *   - oafs_file_read
 *   - oafs_file_write
 *   - oafs_file_seek
 *   - oafs_file_tell
 *   - oafs_file_stat
 *   - oafs_file_truncate
 *
 * Calling Convention (RISC-V ILP32):
 *   - Validates caller `disk` / `file` pointers (non-NULL, 4-byte aligned).
 *   - Maintains the Canonical Cursor Invariant (docs/Filesystem.md §9.2):
 *       * Non-tail block (`next_lba != 0`): `file_offset <= cursor < file_offset + 496`
 *       * Tail block (`next_lba == 0`):     `file_offset <= cursor <= file_offset + bytes_used`
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 *   - Zero library-owned global/.bss state.
 *
 * Reference: docs/Filesystem.md §5, §7.4, §9.2, §9.5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "oafs_internal.h"
#include "oafs_log.inc"

.section .text

/* ----------------------------------------------------------------------------
 * oafs_file_open_root
 *
 * Initializes `file` pointing at `disk->superblock.root_dir_lba` with
 * `cursor = 0` (delegating to `oafs_file_open_lba`).
 *
 * Arguments:
 *   a0 = disk (valid `oafs_disk *`)
 *   a1 = file (out: uninitialized 4-byte-aligned OAFS_FILE_SIZE B)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22),
 *        or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_file_open_root, "ax", @progbits
.global oafs_file_open_root
.type   oafs_file_open_root, @function
oafs_file_open_root:
    beqz    a0, .Lfor_invalid
    andi    t0, a0, 3
    bnez    t0, .Lfor_invalid

    lw      a2, OAFS_SUPER_OFF_ROOT_DIR_LBA(a0)
    j       oafs_file_open_lba

.Lfor_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_file_open_lba
 *
 * Validates `head_lba` as a well-formed chain head (`prev_lba == 0`,
 * `file_offset == 0`, and active-block header invariants) and initializes
 * `file` at `cursor = 0`.
 *
 * Arguments:
 *   a0 = disk     (valid `oafs_disk *`)
 *   a1 = file     (out: uninitialized 4-byte-aligned OAFS_FILE_SIZE B)
 *   a2 = head_lba (head block LBA of target file or directory)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22),
 *        or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_file_open_lba, "ax", @progbits
.global oafs_file_open_lba
.type   oafs_file_open_lba, @function
oafs_file_open_lba:
    /* Validate `disk` and `file` pointers (non-NULL, 4-byte aligned) */
    beqz    a0, .Lfol_invalid
    andi    t0, a0, 3
    bnez    t0, .Lfol_invalid
    beqz    a1, .Lfol_invalid
    andi    t0, a1, 3
    bnez    t0, .Lfol_invalid

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                              /* s0 = disk */
    mv      s1, a1                              /* s1 = file */
    mv      s2, a2                              /* s2 = head_lba */

    /* Read and validate block invariants */
    mv      a0, s0
    mv      a1, s2
    call    _oafs_read_block
    bltz    a0, .Lfol_done

    /* Head block must have file_offset == 0 (prev_lba holds half-ring tail_lba) */
    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)
    bnez    t0, .Lfol_corrupt

    /* Populate `file` handle */
    sw      s0, OAFS_FILE_OFF_DISK(s1)
    sw      s2, OAFS_FILE_OFF_CUR_LBA(s1)
    sw      zero, OAFS_FILE_OFF_CURSOR(s1)
    sw      s2, OAFS_FILE_OFF_HEAD_LBA(s1)
    li      a0, ERR_OK
    j       .Lfol_done

.Lfol_corrupt:
    OAFS_LOG1 OAFS_LOG_ERROR, "file_open_lba CORRUPT lba=", s2
    li      a0, OAFS_ERR_CORRUPT

.Lfol_done:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lfol_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_file_tell
 *
 * Zero-I/O accessor returning the current logical cursor and block LBA.
 *
 * Arguments:
 *   a0 = file (valid `oafs_file *`)
 * Returns:
 *   a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 *   a1 = cursor
 *   a2 = cur_lba
 * ---------------------------------------------------------------------------- */
.section .text.oafs_file_tell, "ax", @progbits
.global oafs_file_tell
.type   oafs_file_tell, @function
oafs_file_tell:
    beqz    a0, .Lftell_invalid
    andi    t0, a0, 3
    bnez    t0, .Lftell_invalid

    lw      a1, OAFS_FILE_OFF_CURSOR(a0)
    lw      a2, OAFS_FILE_OFF_CUR_LBA(a0)
    li      a0, ERR_OK
    ret

.Lftell_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_file_stat
 *
 * Computes total logical file length and total block count in O(1) via the
 * half-ring tail pointer (`head.prev_lba = tail_lba`), without modifying
 * `file->cursor` or `file->cur_lba`.
 *
 * Arguments:
 *   a0 = file (valid `oafs_file *`)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22),
 *        or BIOS error (< 0)
 *   a1 = size_bytes  (tail.file_offset + tail.bytes_used)
 *   a2 = block_count (tail.file_offset / 496 + 1)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_file_stat, "ax", @progbits
.global oafs_file_stat
.type   oafs_file_stat, @function
oafs_file_stat:
    beqz    a0, .Lfst_invalid
    andi    t0, a0, 3
    bnez    t0, .Lfst_invalid

    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Lfst_invalid
    andi    t0, t1, 3
    bnez    t0, .Lfst_invalid

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, t1                              /* s0 = disk */
    lw      s1, OAFS_FILE_OFF_HEAD_LBA(a0)      /* s1 = head_lba */

    /* Read head block and follow half-ring tail pointer `head.prev_lba` */
    mv      a0, s0
    mv      a1, s1
    call    _oafs_read_block
    bltz    a0, .Lfst_done

    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)
    bnez    t0, .Lfst_corrupt
    lw      t1, OAFS_BLK_OFF_PREV_LBA(a1)       /* t1 = tail_lba */

    beq     t1, s1, .Lfst_found_tail            /* 1-block file: head == tail */
    mv      a0, s0
    mv      a1, t1
    call    _oafs_read_block
    bltz    a0, .Lfst_done

.Lfst_found_tail:
    lw      t0, OAFS_BLK_OFF_NEXT_LBA(a1)
    bnez    t0, .Lfst_corrupt                   /* tail must have next_lba == 0 */

    lw      t1, OAFS_BLK_OFF_FILE_OFFSET(a1)
    lw      t2, OAFS_BLK_OFF_BYTES_USED(a1)
    add     a1, t1, t2                          /* a1 = size_bytes */
    bltu    a1, t1, .Lfst_corrupt               /* guard uint32_t overflow */

    li      t3, OAFS_BLOCK_DATA_SIZE
    divu    a2, t1, t3
    addi    a2, a2, 1                           /* a2 = block_count */
    li      a0, ERR_OK
    j       .Lfst_done

.Lfst_corrupt:
    li      a0, OAFS_ERR_CORRUPT

.Lfst_done:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lfst_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_file_read
 *
 * Reads up to `len` bytes (`len <= 0x7FFF_FFFF`) from `file->cursor` into
 * `dst_ptr`, stopping at EOF and advancing `file->cursor` and `file->cur_lba`
 * while preserving the Canonical Cursor Invariant.
 *
 * Arguments:
 *   a0 = file    (valid `oafs_file *`)
 *   a1 = dst_ptr (destination buffer; must be non-NULL when len > 0)
 *   a2 = len     (byte count, 0 .. 0x7FFF_FFFF)
 * Returns:
 *   a0 = bytes_read (>= 0; 0 at EOF), ERR_INVALID_ARG (-2),
 *        OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_file_read, "ax", @progbits
.global oafs_file_read
.type   oafs_file_read, @function
oafs_file_read:
    /* Validate `file`, `disk`, `len`, and `dst_ptr` */
    beqz    a0, .Lfr_invalid
    andi    t0, a0, 3
    bnez    t0, .Lfr_invalid

    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Lfr_invalid
    andi    t0, t1, 3
    bnez    t0, .Lfr_invalid

    bltz    a2, .Lfr_invalid                    /* len > 0x7FFF_FFFF */
    beqz    a2, .Lfr_zero
    beqz    a1, .Lfr_invalid                    /* NULL dst_ptr with len > 0 */

    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)
    sw      s6, 0(sp)

    mv      s0, a0                              /* s0 = file */
    mv      s1, t1                              /* s1 = disk */
    mv      s2, a1                              /* s2 = dst_ptr */
    mv      s3, a2                              /* s3 = remaining */
    mv      s4, zero                            /* s4 = total_read */

    /* Cycle guard for multi-block traversal */
    lw      s5, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s1)
    lw      t0, OAFS_DISK_OFF_DATA_LBA(s1)
    bltu    s5, t0, .Lfr_corrupt
    sub     s5, s5, t0                          /* s5 = hop_budget */

.Lfr_loop:
    beqz    s3, .Lfr_ok

    lw      a1, OAFS_FILE_OFF_CUR_LBA(s0)
    mv      a0, s1
    call    _oafs_read_block
    bltz    a0, .Lfr_done

    /* Verify Canonical Cursor Invariant against `sector_buf` (a1) */
    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)    /* t0 = file_offset */
    lw      t1, OAFS_BLK_OFF_BYTES_USED(a1)     /* t1 = bytes_used */
    lw      t2, OAFS_BLK_OFF_NEXT_LBA(a1)       /* t2 = next_lba */
    lw      t3, OAFS_FILE_OFF_CURSOR(s0)        /* t3 = cursor */

    bltu    t3, t0, .Lfr_corrupt
    sub     t4, t3, t0                          /* t4 = in_blk = cursor - file_offset */
    bgtu    t4, t1, .Lfr_corrupt
    beqz    t2, .Lfr_avail
    li      t5, OAFS_BLOCK_DATA_SIZE
    bgeu    t4, t5, .Lfr_corrupt                /* non-tail must have in_blk < 496 */

.Lfr_avail:
    sub     s6, t1, t4                          /* s6 = avail = bytes_used - in_blk */
    beqz    s6, .Lfr_ok                         /* reached EOF */

    /* chunk = min(avail, remaining) */
    bleu    s6, s3, .Lfr_do_copy
    mv      s6, s3

.Lfr_do_copy:
    /* Copy `chunk` (s6) bytes from `sector_buf + 16 + in_blk` to `dst_ptr` */
    mv      a0, s2
    addi    a1, a1, OAFS_BLK_OFF_DATA
    add     a1, a1, t4
    mv      a2, s6
    call    _oafs_memcpy

    /* Advance pointers, counters, and cursor */
    add     s2, s2, s6
    sub     s3, s3, s6
    add     s4, s4, s6

    lw      t3, OAFS_FILE_OFF_CURSOR(s0)
    add     t3, t3, s6
    sw      t3, OAFS_FILE_OFF_CURSOR(s0)

    /* If we hit the end of a non-tail block, advance cur_lba to next_lba */
    addi    t0, s1, OAFS_DISK_OFF_SECTOR_BUF
    lw      t1, OAFS_BLK_OFF_FILE_OFFSET(t0)
    lw      t2, OAFS_BLK_OFF_NEXT_LBA(t0)
    beqz    t2, .Lfr_loop                       /* tail block: stay on tail */

    sub     t4, t3, t1                          /* new in_blk */
    li      t5, OAFS_BLOCK_DATA_SIZE
    bltu    t4, t5, .Lfr_loop

    beqz    s5, .Lfr_corrupt                    /* cycle guard */
    addi    s5, s5, -1
    sw      t2, OAFS_FILE_OFF_CUR_LBA(s0)
    j       .Lfr_loop

.Lfr_ok:
    mv      a0, s4
    j       .Lfr_done

.Lfr_corrupt:
    lw      t0, OAFS_FILE_OFF_CUR_LBA(s0)
    lw      t1, OAFS_FILE_OFF_CURSOR(s0)
    OAFS_LOG2 OAFS_LOG_ERROR, "file_read CORRUPT lba/cur=", t0, t1
    li      a0, OAFS_ERR_CORRUPT

.Lfr_done:
    lw      s6, 0(sp)
    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

.Lfr_zero:
    li      a0, 0
    ret

.Lfr_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_file_write
 *
 * Writes `len` bytes (`len <= 0x7FFF_FFFF`) from `src_ptr` at `file->cursor`,
 * overwriting existing bytes and allocating/chaining new blocks as needed.
 * Every modified block is flushed synchronously (write-through).
 *
 * Crash-safe append order (docs/Filesystem.md §7.4):
 *   1. Allocate `new_lba` via `_oafs_alloc_block`.
 *   2. Initialize and flush `new_lba` (`prev_lba = old_tail`, `next_lba = 0`,
 *      `file_offset = old_off + 496`, `bytes_used = 0`).
 *   3. Re-read `old_tail`, link `old_tail.next_lba = new_lba`, and flush.
 *   4. Advance `file->cur_lba = new_lba` and continue writing.
 *
 * Arguments:
 *   a0 = file    (valid `oafs_file *`)
 *   a1 = src_ptr (source buffer; must be non-NULL when len > 0)
 *   a2 = len     (byte count, 0 .. 0x7FFF_FFFF)
 * Returns:
 *   a0 = bytes_written (== len), ERR_INVALID_ARG (-2), OAFS_ERR_NO_SPACE (-19),
 *        OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_file_write, "ax", @progbits
.global oafs_file_write
.type   oafs_file_write, @function
oafs_file_write:
    beqz    a0, .Lfw_invalid
    andi    t0, a0, 3
    bnez    t0, .Lfw_invalid

    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Lfw_invalid
    andi    t0, t1, 3
    bnez    t0, .Lfw_invalid

    bltz    a2, .Lfw_invalid                    /* len > 0x7FFF_FFFF */
    beqz    a2, .Lfw_check_ro_zero
    beqz    a1, .Lfw_invalid                    /* NULL src_ptr with len > 0 */

    /* Reject mutations on read-only volumes */
    lw      t0, OAFS_SUPER_OFF_FLAGS(t1)
    andi    t0, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t0, .Lfw_read_only

    /* Reject writes that would wrap the 32-bit unsigned cursor */
    lw      t2, OAFS_FILE_OFF_CURSOR(a0)
    add     t3, t2, a2
    bltu    t3, t2, .Lfw_invalid

    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)
    sw      s6, 16(sp)
    sw      s7, 12(sp)
    sw      s8,  8(sp)

    mv      s0, a0                              /* s0 = file */
    mv      s1, t1                              /* s1 = disk */
    mv      s2, a1                              /* s2 = src_ptr */
    mv      s3, a2                              /* s3 = remaining */
    mv      s4, zero                            /* s4 = total_written */
    mv      s8, zero                            /* s8 = new_tail_lba (0 = none) */

.Lfw_loop:
    beqz    s3, .Lfw_ok

    lw      s5, OAFS_FILE_OFF_CUR_LBA(s0)       /* s5 = cur_lba */
    mv      a0, s1
    mv      a1, s5
    call    _oafs_read_block
    bltz    a0, .Lfw_done

    /* Verify Canonical Cursor Invariant */
    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)    /* t0 = file_offset */
    lw      t1, OAFS_BLK_OFF_BYTES_USED(a1)     /* t1 = bytes_used */
    lw      t2, OAFS_BLK_OFF_NEXT_LBA(a1)       /* t2 = next_lba */
    lw      t3, OAFS_FILE_OFF_CURSOR(s0)        /* t3 = cursor */

    bltu    t3, t0, .Lfw_corrupt
    sub     t4, t3, t0                          /* t4 = in_blk */
    bgtu    t4, t1, .Lfw_corrupt

    li      t5, OAFS_BLOCK_DATA_SIZE            /* t5 = 496 */
    bne     t4, t5, .Lfw_have_room

    /* in_blk == 496: valid only on a full tail block (next_lba == 0) */
    bnez    t2, .Lfw_corrupt

    /* --- Append a new tail block (`s6 = new_lba`, `s7 = new_file_offset`) --- */
    add     s7, t0, t5                          /* new_file_offset = old_off + 496 */
    bltu    s7, t0, .Lfw_no_space               /* guard uint32_t overflow */

    mv      a0, s1
    call    _oafs_alloc_block
    bltz    a0, .Lfw_done
    mv      s6, a1                              /* s6 = new_lba */
    OAFS_LOG2 OAFS_LOG_OPS, "file_write append old/new=", s5, s6

    /* Initialize and flush `new_lba` BEFORE linking `old_tail.next_lba` */
    addi    a0, s1, OAFS_DISK_OFF_SECTOR_BUF
    li      a1, DISK_SECTOR_SIZE
    call    _oafs_memzero

    addi    t0, s1, OAFS_DISK_OFF_SECTOR_BUF
    sw      s5, OAFS_BLK_OFF_PREV_LBA(t0)       /* prev_lba = old_tail */
    /* next_lba = 0, bytes_used = 0 (already zeroed) */
    sw      s7, OAFS_BLK_OFF_FILE_OFFSET(t0)

    mv      a0, s1
    mv      a1, s6
    call    _oafs_cache_flush
    bltz    a0, .Lfw_done

    /* Re-read `old_tail` (`s5`), link `next_lba = new_lba`, and flush */
    mv      a0, s1
    mv      a1, s5
    call    _oafs_cache_read
    bltz    a0, .Lfw_done

    sw      s6, OAFS_BLK_OFF_NEXT_LBA(a1)
    mv      a0, s1
    mv      a1, s5
    call    _oafs_cache_flush
    bltz    a0, .Lfw_done

    /* Advance `file->cur_lba` to `new_lba`, record `new_tail_lba` in `s8`, and re-enter loop */
    mv      s8, s6
    sw      s6, OAFS_FILE_OFF_CUR_LBA(s0)
    j       .Lfw_loop

.Lfw_have_room:
    /* room = 496 - in_blk (> 0); chunk = min(room, remaining) */
    sub     s6, t5, t4                          /* s6 = room */
    bleu    s6, s3, .Lfw_do_write
    mv      s6, s3                              /* s6 = chunk */

.Lfw_do_write:
    /* Save `new_end = in_blk + chunk` in `s7` */
    add     s7, t4, s6

    /* Copy `chunk` bytes from `src_ptr` into `sector_buf + 16 + in_blk` */
    addi    a0, a1, OAFS_BLK_OFF_DATA
    add     a0, a0, t4
    mv      a1, s2
    mv      a2, s6
    call    _oafs_memcpy

    /* Grow `bytes_used` if `new_end > old bytes_used` */
    addi    t0, s1, OAFS_DISK_OFF_SECTOR_BUF
    lw      t1, OAFS_BLK_OFF_BYTES_USED(t0)
    bleu    s7, t1, .Lfw_flush_blk
    sw      s7, OAFS_BLK_OFF_BYTES_USED(t0)

.Lfw_flush_blk:
    mv      a0, s1
    mv      a1, s5
    call    _oafs_cache_flush
    bltz    a0, .Lfw_done

    /* Advance pointers, counters, and cursor */
    add     s2, s2, s6
    sub     s3, s3, s6
    add     s4, s4, s6

    lw      t3, OAFS_FILE_OFF_CURSOR(s0)
    add     t3, t3, s6
    sw      t3, OAFS_FILE_OFF_CURSOR(s0)

    /* Canonical cursor: if `new_end == 496` and `next_lba != 0`, step forward */
    li      t5, OAFS_BLOCK_DATA_SIZE
    bltu    s7, t5, .Lfw_loop

    addi    t0, s1, OAFS_DISK_OFF_SECTOR_BUF
    lw      t2, OAFS_BLK_OFF_NEXT_LBA(t0)
    beqz    t2, .Lfw_loop                       /* stay on tail unless more bytes remain */

    sw      t2, OAFS_FILE_OFF_CUR_LBA(s0)
    j       .Lfw_loop

.Lfw_ok:
    mv      a0, s4
    j       .Lfw_done

.Lfw_no_space:
    li      a0, OAFS_ERR_NO_SPACE
    j       .Lfw_done

.Lfw_corrupt:
    lw      t0, OAFS_FILE_OFF_CUR_LBA(s0)
    lw      t1, OAFS_FILE_OFF_CURSOR(s0)
    OAFS_LOG2 OAFS_LOG_ERROR, "file_write CORRUPT lba/cur=", t0, t1
    li      a0, OAFS_ERR_CORRUPT

.Lfw_done:
    /* Amortized half-ring update: if 1+ blocks were appended, update head.prev_lba once */
    beqz    s8, .Lfw_epilogue
    mv      s4, a0                              /* preserve return status / bytes_written */
    lw      s5, OAFS_FILE_OFF_HEAD_LBA(s0)
    mv      a0, s1
    mv      a1, s5
    call    _oafs_cache_read
    bltz    a0, .Lfw_head_err
    sw      s8, OAFS_BLK_OFF_PREV_LBA(a1)
    mv      a0, s1
    mv      a1, s5
    call    _oafs_cache_flush
    bltz    a0, .Lfw_head_err
    mv      a0, s4
    j       .Lfw_epilogue

.Lfw_head_err:
    /* Preserve earlier error (e.g. NO_SPACE) if one already occurred */
    bgez    s4, .Lfw_epilogue
    mv      a0, s4

.Lfw_epilogue:
    lw      s8,  8(sp)
    lw      s7, 12(sp)
    lw      s6, 16(sp)
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret

.Lfw_check_ro_zero:
    lw      t0, OAFS_SUPER_OFF_FLAGS(t1)
    andi    t0, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t0, .Lfw_read_only
.Lfw_zero:
    li      a0, 0
    ret

.Lfw_read_only:
    li      a0, OAFS_ERR_READ_ONLY
    ret

.Lfw_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_file_seek
 *
 * Moves `file->cursor` relative to start (`OAFS_SEEK_SET = 0`), current
 * position (`OAFS_SEEK_CUR = 1`), or EOF (`OAFS_SEEK_END = 2`).
 *
 * Soft-fail clamping (docs/Filesystem.md §9.5):
 *   - If the requested position is `< 0`, clamps to `0` and returns
 *     `OAFS_ERR_CLAMPED` with `a1 = 0`.
 *   - If the requested position is `> EOF`, clamps to `EOF` and returns
 *     `OAFS_ERR_CLAMPED` with `a1 = EOF`.
 *   - Always leaves `(cur_lba, cursor)` satisfying the Canonical Cursor Invariant.
 *
 * Arguments:
 *   a0 = file   (valid `oafs_file *`)
 *   a1 = offset (signed int32_t byte offset)
 *   a2 = whence (OAFS_SEEK_SET=0, OAFS_SEEK_CUR=1, OAFS_SEEK_END=2)
 * Returns:
 *   a0 = ERR_OK (0), OAFS_ERR_CLAMPED (-21), ERR_INVALID_ARG (-2),
 *        OAFS_ERR_CORRUPT (-22), or BIOS error (< 0)
 *   a1 = new_cursor (valid on ERR_OK and OAFS_ERR_CLAMPED)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_file_seek, "ax", @progbits
.global oafs_file_seek
.type   oafs_file_seek, @function
oafs_file_seek:
    beqz    a0, .Lfk_invalid
    andi    t0, a0, 3
    bnez    t0, .Lfk_invalid

    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Lfk_invalid
    andi    t0, t1, 3
    bnez    t0, .Lfk_invalid

    li      t0, OAFS_SEEK_END
    bgtu    a2, t0, .Lfk_invalid                /* whence must be 0, 1, or 2 */

    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)
    sw      s6, 16(sp)
    sw      s7, 12(sp)

    mv      s0, a0                              /* s0 = file */
    mv      s1, t1                              /* s1 = disk */
    mv      s2, a1                              /* s2 = signed offset */
    mv      s3, a2                              /* s3 = whence */
    lw      s4, OAFS_FILE_OFF_CUR_LBA(s0)       /* s4 = cur_lba */
    mv      s6, zero                            /* s6 = clamped flag (0/1) */
    mv      s7, zero                            /* s7 = force_eof flag (0/1) */

    /* Cycle guard: hop budget = first_unchained_lba - data_lba */
    lw      s5, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s1)
    lw      t0, OAFS_DISK_OFF_DATA_LBA(s1)
    bltu    s5, t0, .Lfk_corrupt
    sub     s5, s5, t0                          /* s5 = hop_budget */

    /* Load and validate starting block */
    mv      a0, s1
    mv      a1, s4
    call    _oafs_read_block
    bltz    a0, .Lfk_done

    /* Dispatch by `whence` to compute unsigned target `s2` (reusing s2) */
    beqz    s3, .Lfk_whence_set
    li      t0, OAFS_SEEK_CUR
    beq     s3, t0, .Lfk_whence_cur

    /* --- OAFS_SEEK_END: jump to tail in O(1) via `head.prev_lba` --- */
    lw      s4, OAFS_FILE_OFF_HEAD_LBA(s0)
    mv      a0, s1
    mv      a1, s4
    call    _oafs_read_block
    bltz    a0, .Lfk_done

    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)
    bnez    t0, .Lfk_corrupt
    lw      t1, OAFS_BLK_OFF_PREV_LBA(a1)       /* t1 = tail_lba */
    beq     t1, s4, .Lfk_end_check_tail

    mv      s4, t1
    mv      a0, s1
    mv      a1, s4
    call    _oafs_read_block
    bltz    a0, .Lfk_done

.Lfk_end_check_tail:
    lw      t0, OAFS_BLK_OFF_NEXT_LBA(a1)
    bnez    t0, .Lfk_corrupt

.Lfk_at_end:
    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)
    lw      t1, OAFS_BLK_OFF_BYTES_USED(a1)
    add     t2, t0, t1                          /* t2 = eof */
    bltu    t2, t0, .Lfk_corrupt

    /* Reset hop budget for subsequent backward walk if needed */
    lw      s5, OAFS_SUPER_OFF_FIRST_UNCHAINED_LBA(s1)
    lw      t0, OAFS_DISK_OFF_DATA_LBA(s1)
    sub     s5, s5, t0

    bgtz    s2, .Lfk_end_clamp_eof              /* offset > 0 -> clamp to EOF */
    beqz    s2, .Lfk_end_exact                  /* offset == 0 -> exact EOF */

    /* offset < 0: mag = -offset (unsigned) */
    sub     t3, zero, s2
    bgtu    t3, t2, .Lfk_clamp_zero             /* |offset| > eof -> clamp to 0 */
    sub     s2, t2, t3                          /* target = eof - |offset| */
    j       .Lfk_seek_loop

.Lfk_end_clamp_eof:
    li      s6, 1                               /* clamped = 1 */
.Lfk_end_exact:
    mv      s2, t2                              /* target = eof */
    j       .Lfk_commit

    /* --- OAFS_SEEK_SET --- */
.Lfk_whence_set:
    bltz    s2, .Lfk_clamp_zero
    j       .Lfk_seek_loop

    /* --- OAFS_SEEK_CUR --- */
.Lfk_whence_cur:
    lw      t2, OAFS_FILE_OFF_CURSOR(s0)        /* t2 = current cursor */
    bltz    s2, .Lfk_cur_neg
    add     t3, t2, s2
    bltu    t3, t2, .Lfk_cur_overflow           /* uint32_t wrap -> clamp to EOF */
    mv      s2, t3                              /* target = cursor + offset */
    j       .Lfk_seek_loop

.Lfk_cur_neg:
    sub     t3, zero, s2                        /* mag = -offset (unsigned) */
    bgtu    t3, t2, .Lfk_clamp_zero
    sub     s2, t2, t3                          /* target = cursor - mag */
    j       .Lfk_seek_loop

.Lfk_cur_overflow:
    li      s6, 1                               /* clamped = 1 */
    li      s7, 1                               /* force_eof = 1 */
    j       .Lfk_seek_loop

.Lfk_clamp_zero:
    li      s6, 1                               /* clamped = 1 */
    mv      s2, zero                            /* target = 0 */

    /* --- Walk `s4` (cur_lba, resident in sector_buf) toward `s2` (target) --- */
.Lfk_seek_loop:
    addi    a1, s1, OAFS_DISK_OFF_SECTOR_BUF
    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)    /* t0 = file_offset */
    lw      t1, OAFS_BLK_OFF_BYTES_USED(a1)     /* t1 = bytes_used */
    lw      t2, OAFS_BLK_OFF_NEXT_LBA(a1)       /* t2 = next_lba */
    lw      t3, OAFS_BLK_OFF_PREV_LBA(a1)       /* t3 = prev_lba */

    /* If force_eof is set, keep advancing until next_lba == 0 */
    bnez    s7, .Lfk_try_fwd

    /* Walk backward if target < file_offset */
    bgeu    s2, t0, .Lfk_check_fwd
    beqz    t3, .Lfk_corrupt                    /* file_offset > 0 yet prev_lba == 0 */
    beqz    s5, .Lfk_corrupt
    addi    s5, s5, -1
    mv      s4, t3
    mv      a0, s1
    mv      a1, s4
    call    _oafs_read_block
    bltz    a0, .Lfk_done
    j       .Lfk_seek_loop

.Lfk_check_fwd:
    /* Walk forward if next_lba != 0 and target >= file_offset + 496 */
    li      t4, OAFS_BLOCK_DATA_SIZE
    add     t5, t0, t4                          /* t5 = block_cap_end */
    bltu    t5, t0, .Lfk_corrupt
    bltu    s2, t5, .Lfk_landed

.Lfk_try_fwd:
    beqz    t2, .Lfk_landed                     /* at tail block */
    beqz    s5, .Lfk_corrupt
    addi    s5, s5, -1
    mv      s4, t2
    mv      a0, s1
    mv      a1, s4
    call    _oafs_read_block
    bltz    a0, .Lfk_done
    j       .Lfk_seek_loop

.Lfk_landed:
    /* Clamp target to `file_offset + bytes_used` if past EOF or force_eof */
    add     t4, t0, t1                          /* t4 = block_end */
    bltu    t4, t0, .Lfk_corrupt
    bnez    s7, .Lfk_clamp_end
    bleu    s2, t4, .Lfk_commit

.Lfk_clamp_end:
    mv      s2, t4
    li      s6, 1

.Lfk_commit:
    sw      s4, OAFS_FILE_OFF_CUR_LBA(s0)
    sw      s2, OAFS_FILE_OFF_CURSOR(s0)
    mv      a1, s2                              /* a1 = new_cursor */
    beqz    s6, .Lfk_ok
    OAFS_LOG2 OAFS_LOG_OPS, "file_seek CLAMPED lba/cur=", s4, s2
    li      a0, OAFS_ERR_CLAMPED
    j       .Lfk_done

.Lfk_ok:
    li      a0, ERR_OK
    j       .Lfk_done

.Lfk_corrupt:
    OAFS_LOG2 OAFS_LOG_ERROR, "file_seek CORRUPT lba/tgt=", s4, s2
    li      a0, OAFS_ERR_CORRUPT

.Lfk_done:
    lw      s7, 12(sp)
    lw      s6, 16(sp)
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret

.Lfk_invalid:
    li      a0, ERR_INVALID_ARG
    ret


/* ----------------------------------------------------------------------------
 * oafs_file_truncate
 *
 * Truncates the file at `file->cursor`:
 *   1. Sets `cur_block.bytes_used = cursor - cur_block.file_offset` and
 *      `cur_block.next_lba = 0`, flushing `cur_lba` FIRST (crash-safe detach).
 *   2. If `old_next_lba != 0`, splices the detached trailing chain onto
 *      `free_list_lba` via `_oafs_free_chain`.
 *
 * Arguments:
 *   a0 = file (valid `oafs_file *`)
 * Returns:
 *   a0 = ERR_OK (0), ERR_INVALID_ARG (-2), OAFS_ERR_CORRUPT (-22),
 *        or BIOS error (< 0)
 * ---------------------------------------------------------------------------- */
.section .text.oafs_file_truncate, "ax", @progbits
.global oafs_file_truncate
.type   oafs_file_truncate, @function
oafs_file_truncate:
    beqz    a0, .Lftr_invalid
    andi    t0, a0, 3
    bnez    t0, .Lftr_invalid

    lw      t1, OAFS_FILE_OFF_DISK(a0)
    beqz    t1, .Lftr_invalid
    andi    t0, t1, 3
    bnez    t0, .Lftr_invalid

    /* Reject mutations on read-only volumes */
    lw      t0, OAFS_SUPER_OFF_FLAGS(t1)
    andi    t0, t0, OAFS_SUPER_FLAG_READONLY
    bnez    t0, .Lftr_read_only

    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4,  8(sp)
    sw      s5,  4(sp)

    mv      s0, a0                              /* s0 = file */
    mv      s1, t1                              /* s1 = disk */
    lw      s2, OAFS_FILE_OFF_CUR_LBA(s0)       /* s2 = cur_lba */

    mv      a0, s1
    mv      a1, s2
    call    _oafs_read_block
    bltz    a0, .Lftr_done

    /* Verify Canonical Cursor Invariant */
    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)
    lw      t1, OAFS_BLK_OFF_BYTES_USED(a1)
    lw      s3, OAFS_BLK_OFF_NEXT_LBA(a1)       /* s3 = old_next_lba */
    lw      t3, OAFS_FILE_OFF_CURSOR(s0)

    bltu    t3, t0, .Lftr_corrupt
    sub     t4, t3, t0                          /* t4 = new_used */
    bgtu    t4, t1, .Lftr_corrupt
    beqz    s3, .Lftr_check_noop
    li      t5, OAFS_BLOCK_DATA_SIZE
    bgeu    t4, t5, .Lftr_corrupt

.Lftr_check_noop:
    /* Already at exact EOF: nothing to write or free */
    bnez    s3, .Lftr_detach
    beq     t4, t1, .Lftr_ok

.Lftr_detach:
    OAFS_LOG2 OAFS_LOG_OPS, "file_truncate lba/used=", s2, t4
    /* Detach tail on disk BEFORE returning detached chain to free_list_lba */
    sw      t4, OAFS_BLK_OFF_BYTES_USED(a1)
    sw      zero, OAFS_BLK_OFF_NEXT_LBA(a1)

    /* If truncating back to 1 block (cur_lba == head_lba), also update head.prev_lba = self */
    lw      s5, OAFS_FILE_OFF_HEAD_LBA(s0)
    bne     s2, s5, .Lftr_flush_cur
    lw      s4, OAFS_BLK_OFF_PREV_LBA(a1)       /* s4 = old tail_lba */
    sw      s2, OAFS_BLK_OFF_PREV_LBA(a1)       /* head.prev_lba = self */

.Lftr_flush_cur:
    mv      a0, s1
    mv      a1, s2
    call    _oafs_cache_flush
    bltz    a0, .Lftr_done

    /* Reclaim detached trailing blocks in O(1) if any */
    beqz    s3, .Lftr_ok

    beq     s2, s5, .Lftr_free_tail             /* s4 already holds old tail_lba */
    mv      a0, s1
    mv      a1, s5
    call    _oafs_read_block
    bltz    a0, .Lftr_done
    lw      t0, OAFS_BLK_OFF_FILE_OFFSET(a1)
    bnez    t0, .Lftr_corrupt
    lw      s4, OAFS_BLK_OFF_PREV_LBA(a1)       /* s4 = old tail_lba */
    sw      s2, OAFS_BLK_OFF_PREV_LBA(a1)       /* head.prev_lba = new tail (cur_lba) */
    mv      a0, s1
    mv      a1, s5
    call    _oafs_cache_flush
    bltz    a0, .Lftr_done

.Lftr_free_tail:
    mv      a0, s1
    mv      a1, s3                              /* first_lba = old_next_lba */
    mv      a2, s4                              /* tail_lba  = old tail_lba */
    call    _oafs_free_chain
    j       .Lftr_done

.Lftr_ok:
    li      a0, ERR_OK
    j       .Lftr_done

.Lftr_corrupt:
    lw      t0, OAFS_FILE_OFF_CURSOR(s0)
    OAFS_LOG2 OAFS_LOG_ERROR, "file_truncate CORRUPT lba/cur=", s2, t0
    li      a0, OAFS_ERR_CORRUPT

.Lftr_done:
    lw      s5,  4(sp)
    lw      s4,  8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

.Lftr_read_only:
    li      a0, OAFS_ERR_READ_ONLY
    ret

.Lftr_invalid:
    li      a0, ERR_INVALID_ARG
    ret
