/*
 * ============================================================================
 * Oasis32 Text Buffer Library — Layer 1: Raw Gap Buffer (`gapbuf.S`)
 * ============================================================================
 * Pure RV32IMAC_Zifencei implementation of the `gapbuf_*` backing text store.
 * Zero global state, zero malloc, zero BIOS/OS dependencies. Each public
 * function lives in its own `.section .text.<name>` for `--gc-sections`.
 *
 * Invariants:
 *   0 <= gap_start <= gap_end <= cap
 *   gap_len = gap_end - gap_start
 *   doc_len = cap - gap_len
 * ============================================================================
 */

#include "gapbuf.h"

/* ============================================================================
 * Internal Helper: _gapbuf_move_gap(a0 = gb, a1 = target_pos)
 *
 * Moves the gap so that `gap_start == target_pos` and
 * `gap_end == target_pos + gap_len`, preserving logical document contents.
 *
 * Precondition: 0 <= target_pos <= doc_len.
 * Pure leaf: preserves a0-a3, s0-s11, sp, ra; clobbers t0-t6.
 * ============================================================================ */
.section .text._gapbuf_move_gap, "ax", @progbits
.type   _gapbuf_move_gap, @function
_gapbuf_move_gap:
    lw      t0, GAPBUF_OFF_BASE(a0)
    lw      t1, GAPBUF_OFF_GAP_START(a0)
    lw      t2, GAPBUF_OFF_GAP_END(a0)
    beq     a1, t1, .Lmg_done

    sub     t3, t2, t1                      /* t3 = gap_len */
    beqz    t3, .Lmg_zero_gap               /* 0-byte gap: O(1) reposition */

    bltu    a1, t1, .Lmg_left

    /* Move gap RIGHT (a1 > gap_start):
     * Copy [gap_end, gap_end + (a1 - gap_start)) -> [gap_start, a1) low-to-high */
    add     t4, t0, t2                      /* t4 = src = base + gap_end */
    add     t5, t0, t1                      /* t5 = dst = base + gap_start */
    add     t6, t0, a1                      /* t6 = dst_end = base + target_pos */
.Lmg_right_loop:
    lbu     t0, 0(t4)
    sb      t0, 0(t5)
    addi    t4, t4, 1
    addi    t5, t5, 1
    bltu    t5, t6, .Lmg_right_loop
    j       .Lmg_store

.Lmg_left:
    /* Move gap LEFT (a1 < gap_start):
     * Copy [target_pos, gap_start) -> [target_pos + gap_len, gap_end) high-to-low */
    add     t4, t0, t1                      /* t4 = src_end = base + gap_start */
    add     t5, t0, t2                      /* t5 = dst_end = base + gap_end */
    add     t6, t0, a1                      /* t6 = src_start = base + target_pos */
.Lmg_left_loop:
    addi    t4, t4, -1
    addi    t5, t5, -1
    lbu     t0, 0(t4)
    sb      t0, 0(t5)
    bgtu    t4, t6, .Lmg_left_loop

.Lmg_store:
    add     t2, a1, t3                      /* new gap_end = target_pos + gap_len */
    sw      a1, GAPBUF_OFF_GAP_START(a0)
    sw      t2, GAPBUF_OFF_GAP_END(a0)
.Lmg_done:
    ret

.Lmg_zero_gap:
    sw      a1, GAPBUF_OFF_GAP_START(a0)
    sw      a1, GAPBUF_OFF_GAP_END(a0)
    ret
.size   _gapbuf_move_gap, . - _gapbuf_move_gap


/* ============================================================================
 * gapbuf_init(a0 = gb, a1 = mem, a2 = cap) -> a0 = ERR_OK / ERR_INVALID_ARG
 * ============================================================================ */
.section .text.gapbuf_init, "ax", @progbits
.global gapbuf_init
.type   gapbuf_init, @function
gapbuf_init:
    beqz    a0, .Linit_inval
    beqz    a2, .Linit_ok                   /* cap == 0 allowed even if mem == 0 */
    beqz    a1, .Linit_inval
.Linit_ok:
    sw      a1, GAPBUF_OFF_BASE(a0)
    sw      a2, GAPBUF_OFF_CAP(a0)
    sw      zero, GAPBUF_OFF_GAP_START(a0)
    sw      a2, GAPBUF_OFF_GAP_END(a0)
    li      a0, ERR_OK
    ret
.Linit_inval:
    li      a0, ERR_INVALID_ARG
    ret
.size   gapbuf_init, . - gapbuf_init


/* ============================================================================
 * gapbuf_clear(a0 = gb) -> void
 * ============================================================================ */
.section .text.gapbuf_clear, "ax", @progbits
.global gapbuf_clear
.type   gapbuf_clear, @function
gapbuf_clear:
    lw      t0, GAPBUF_OFF_CAP(a0)
    sw      zero, GAPBUF_OFF_GAP_START(a0)
    sw      t0, GAPBUF_OFF_GAP_END(a0)
    ret
.size   gapbuf_clear, . - gapbuf_clear


/* ============================================================================
 * gapbuf_len(a0 = gb) -> a0 = doc_len
 * ============================================================================ */
.section .text.gapbuf_len, "ax", @progbits
.global gapbuf_len
.type   gapbuf_len, @function
gapbuf_len:
    lw      t0, GAPBUF_OFF_CAP(a0)
    lw      t1, GAPBUF_OFF_GAP_START(a0)
    lw      t2, GAPBUF_OFF_GAP_END(a0)
    sub     t3, t2, t1                      /* gap_len */
    sub     a0, t0, t3                      /* doc_len = cap - gap_len */
    ret
.size   gapbuf_len, . - gapbuf_len


/* ============================================================================
 * gapbuf_free(a0 = gb) -> a0 = free_bytes
 * ============================================================================ */
.section .text.gapbuf_free, "ax", @progbits
.global gapbuf_free
.type   gapbuf_free, @function
gapbuf_free:
    lw      t0, GAPBUF_OFF_GAP_START(a0)
    lw      t1, GAPBUF_OFF_GAP_END(a0)
    sub     a0, t1, t0                      /* gap_end - gap_start */
    ret
.size   gapbuf_free, . - gapbuf_free


/* ============================================================================
 * gapbuf_byte_at(a0 = gb, a1 = pos) -> a0 = byte (0..255) or ERR_INVALID_ARG
 * ============================================================================ */
.section .text.gapbuf_byte_at, "ax", @progbits
.global gapbuf_byte_at
.type   gapbuf_byte_at, @function
gapbuf_byte_at:
    lw      t0, GAPBUF_OFF_BASE(a0)
    lw      t1, GAPBUF_OFF_CAP(a0)
    lw      t2, GAPBUF_OFF_GAP_START(a0)
    lw      t3, GAPBUF_OFF_GAP_END(a0)
    sub     t4, t3, t2                      /* t4 = gap_len */
    sub     t5, t1, t4                      /* t5 = doc_len */
    bgeu    a1, t5, .Lba_inval

    bltu    a1, t2, .Lba_load
    add     a1, a1, t4                      /* skip over gap */
.Lba_load:
    add     t0, t0, a1
    lbu     a0, 0(t0)
    ret
.Lba_inval:
    li      a0, ERR_INVALID_ARG
    ret
.size   gapbuf_byte_at, . - gapbuf_byte_at


/* ============================================================================
 * gapbuf_peek_chunk(a0 = gb, a1 = pos) -> a0 = len (0 EOF, <0 err), a1 = ptr
 * ============================================================================ */
.section .text.gapbuf_peek_chunk, "ax", @progbits
.global gapbuf_peek_chunk
.type   gapbuf_peek_chunk, @function
gapbuf_peek_chunk:
    lw      t0, GAPBUF_OFF_BASE(a0)
    lw      t1, GAPBUF_OFF_CAP(a0)
    lw      t2, GAPBUF_OFF_GAP_START(a0)
    lw      t3, GAPBUF_OFF_GAP_END(a0)
    sub     t4, t3, t2                      /* t4 = gap_len */
    sub     t5, t1, t4                      /* t5 = doc_len */
    bgtu    a1, t5, .Lpk_inval
    beq     a1, t5, .Lpk_eof

    bltu    a1, t2, .Lpk_prefix

    /* Suffix chunk: [pos + gap_len, cap) -> len = doc_len - pos */
    sub     a0, t5, a1
    add     t6, a1, t4
    add     a1, t0, t6
    ret

.Lpk_prefix:
    /* Prefix chunk: [pos, gap_start) -> len = gap_start - pos */
    sub     a0, t2, a1
    add     a1, t0, a1
    ret

.Lpk_eof:
    li      a0, 0
    li      a1, 0
    ret

.Lpk_inval:
    li      a0, ERR_INVALID_ARG
    li      a1, 0
    ret
.size   gapbuf_peek_chunk, . - gapbuf_peek_chunk


/* ============================================================================
 * gapbuf_read(a0 = gb, a1 = pos, a2 = dst, a3 = len)
 *   -> a0 = bytes_read (clamped at EOF) or ERR_INVALID_ARG
 * ============================================================================ */
.section .text.gapbuf_read, "ax", @progbits
.global gapbuf_read
.type   gapbuf_read, @function
gapbuf_read:
    lw      t0, GAPBUF_OFF_BASE(a0)
    lw      t1, GAPBUF_OFF_CAP(a0)
    lw      t2, GAPBUF_OFF_GAP_START(a0)
    lw      t3, GAPBUF_OFF_GAP_END(a0)
    sub     t4, t3, t2                      /* t4 = gap_len */
    sub     t5, t1, t4                      /* t5 = doc_len */
    bgtu    a1, t5, .Lrd_inval

    /* Clamp len to avail = doc_len - pos (overflow-safe) */
    sub     t6, t5, a1                      /* t6 = avail */
    bleu    a3, t6, .Lrd_clamped
    mv      a3, t6
.Lrd_clamped:
    mv      a0, a3                          /* return value = total bytes_read */
    beqz    a3, .Lrd_done
    beqz    a2, .Lrd_inval                  /* non-zero read into NULL dst */

    /* Part 1: copy prefix bytes if pos < gap_start */
    bgeu    a1, t2, .Lrd_suffix
    sub     t5, t2, a1                      /* t5 = prefix_avail = gap_start - pos */
    bleu    t5, a3, .Lrd_p1_copy
    mv      t5, a3                          /* n1 = min(prefix_avail, remaining) */
.Lrd_p1_copy:
    add     t1, t0, a1                      /* t1 = src = base + pos */
    add     a1, a1, t5                      /* advance logical pos */
    sub     a3, a3, t5                      /* remaining -= n1 */
.Lrd_p1_loop:
    lbu     t6, 0(t1)
    sb      t6, 0(a2)
    addi    t1, t1, 1
    addi    a2, a2, 1
    addi    t5, t5, -1
    bnez    t5, .Lrd_p1_loop

    beqz    a3, .Lrd_done

.Lrd_suffix:
    /* Part 2: copy remaining a3 bytes from suffix at base + pos + gap_len */
    add     t1, a1, t4
    add     t1, t0, t1                      /* t1 = src = base + pos + gap_len */
.Lrd_p2_loop:
    lbu     t6, 0(t1)
    sb      t6, 0(a2)
    addi    t1, t1, 1
    addi    a2, a2, 1
    addi    a3, a3, -1
    bnez    a3, .Lrd_p2_loop

.Lrd_done:
    ret

.Lrd_inval:
    li      a0, ERR_INVALID_ARG
    ret
.size   gapbuf_read, . - gapbuf_read


/* ============================================================================
 * gapbuf_insert_byte(a0 = gb, a1 = pos, a2 = byte)
 *   -> a0 = ERR_OK / ERR_INVALID_ARG / TBUF_ERR_NO_SPACE
 * ============================================================================ */
.section .text.gapbuf_insert_byte, "ax", @progbits
.global gapbuf_insert_byte
.type   gapbuf_insert_byte, @function
gapbuf_insert_byte:
    lw      t1, GAPBUF_OFF_CAP(a0)
    lw      t2, GAPBUF_OFF_GAP_START(a0)
    lw      t3, GAPBUF_OFF_GAP_END(a0)
    sub     t4, t3, t2                      /* t4 = gap_len */
    sub     t5, t1, t4                      /* t5 = doc_len */
    bgtu    a1, t5, .Lib_inval
    beqz    t4, .Lib_nospc

    beq     a1, t2, .Lib_write              /* fast path: gap already at pos */
    addi    sp, sp, -16
    sw      ra, 12(sp)
    call    _gapbuf_move_gap                /* preserves a0-a2 */
    lw      ra, 12(sp)
    addi    sp, sp, 16

.Lib_write:
    lw      t0, GAPBUF_OFF_BASE(a0)
    add     t6, t0, a1
    sb      a2, 0(t6)
    addi    t2, a1, 1
    sw      t2, GAPBUF_OFF_GAP_START(a0)
    li      a0, ERR_OK
    ret

.Lib_inval:
    li      a0, ERR_INVALID_ARG
    ret
.Lib_nospc:
    li      a0, TBUF_ERR_NO_SPACE
    ret
.size   gapbuf_insert_byte, . - gapbuf_insert_byte


/* ============================================================================
 * gapbuf_insert(a0 = gb, a1 = pos, a2 = src, a3 = len)
 *   -> a0 = ERR_OK / ERR_INVALID_ARG / TBUF_ERR_NO_SPACE
 * ============================================================================ */
.section .text.gapbuf_insert, "ax", @progbits
.global gapbuf_insert
.type   gapbuf_insert, @function
gapbuf_insert:
    lw      t1, GAPBUF_OFF_CAP(a0)
    lw      t2, GAPBUF_OFF_GAP_START(a0)
    lw      t3, GAPBUF_OFF_GAP_END(a0)
    sub     t4, t3, t2                      /* t4 = gap_len */
    sub     t5, t1, t4                      /* t5 = doc_len */
    bgtu    a1, t5, .Lins_inval
    beqz    a3, .Lins_ok
    beqz    a2, .Lins_inval
    bgtu    a3, t4, .Lins_nospc

    beq     a1, t2, .Lins_copy              /* fast path: gap already at pos */
    addi    sp, sp, -16
    sw      ra, 12(sp)
    call    _gapbuf_move_gap                /* preserves a0-a3 */
    lw      ra, 12(sp)
    addi    sp, sp, 16

.Lins_copy:
    lw      t0, GAPBUF_OFF_BASE(a0)
    add     t1, t0, a1                      /* t1 = dst = base + pos */
    add     t2, a1, a3                      /* new gap_start = pos + len */
.Lins_loop:
    lbu     t6, 0(a2)
    sb      t6, 0(t1)
    addi    a2, a2, 1
    addi    t1, t1, 1
    addi    a3, a3, -1
    bnez    a3, .Lins_loop

    sw      t2, GAPBUF_OFF_GAP_START(a0)
.Lins_ok:
    li      a0, ERR_OK
    ret

.Lins_inval:
    li      a0, ERR_INVALID_ARG
    ret
.Lins_nospc:
    li      a0, TBUF_ERR_NO_SPACE
    ret
.size   gapbuf_insert, . - gapbuf_insert


/* ============================================================================
 * gapbuf_delete(a0 = gb, a1 = pos, a2 = len)
 *   -> a0 = ERR_OK / ERR_INVALID_ARG
 * ============================================================================ */
.section .text.gapbuf_delete, "ax", @progbits
.global gapbuf_delete
.type   gapbuf_delete, @function
gapbuf_delete:
    lw      t1, GAPBUF_OFF_CAP(a0)
    lw      t2, GAPBUF_OFF_GAP_START(a0)
    lw      t3, GAPBUF_OFF_GAP_END(a0)
    sub     t4, t3, t2                      /* t4 = gap_len */
    sub     t5, t1, t4                      /* t5 = doc_len */
    bgtu    a1, t5, .Ldel_inval
    sub     t6, t5, a1                      /* avail = doc_len - pos */
    bgtu    a2, t6, .Ldel_inval
    beqz    a2, .Ldel_ok

    /* Fast path 1: forward Delete at gap (pos == gap_start) */
    beq     a1, t2, .Ldel_expand_right

    /* Fast path 2: Backspace ending at gap (pos + len == gap_start) */
    add     t0, a1, a2
    beq     t0, t2, .Ldel_expand_left

    /* General path: move gap to pos, then expand gap_end */
    addi    sp, sp, -16
    sw      ra, 12(sp)
    call    _gapbuf_move_gap                /* preserves a0-a2 */
    lw      ra, 12(sp)
    addi    sp, sp, 16
    lw      t3, GAPBUF_OFF_GAP_END(a0)

.Ldel_expand_right:
    add     t3, t3, a2
    sw      t3, GAPBUF_OFF_GAP_END(a0)
.Ldel_ok:
    li      a0, ERR_OK
    ret

.Ldel_expand_left:
    sw      a1, GAPBUF_OFF_GAP_START(a0)
    li      a0, ERR_OK
    ret

.Ldel_inval:
    li      a0, ERR_INVALID_ARG
    ret
.size   gapbuf_delete, . - gapbuf_delete
