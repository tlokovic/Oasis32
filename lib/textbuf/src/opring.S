/*
 * ============================================================================
 * Oasis32 Text Buffer Library — Layer 2a: Opcode Split-Ring Deque (`opring.S`)
 * ============================================================================
 * Pure RV32IMAC_Zifencei implementation of the symmetric-bookend split-ring
 * deque (`opring_*`). Zero global state, zero malloc, zero BIOS/OS/gapbuf
 * dependencies.
 *
 * Ring Geometry (clockwise around [0..cap)):
 *   [ s0_far .. s0_near )  Side 0 (Undo): len = s0_len
 *   [ s0_near .. s1_near ) gap_now
 *   [ s1_near .. s1_far )  Side 1 (Redo): len = s1_len
 *   [ s1_far .. s0_far )   gap_far
 *
 * Empty-side normalization invariants:
 *   - If s0_len == 0 && s1_len == 0: s0_far = 0, s1_near = 0
 *   - If s0_len > 0  && s1_len == 0: s1_near = s0_far   (gap_far == 0)
 *   - If s0_len == 0 && s1_len > 0 : s0_far  = s1_far   (gap_far == 0)
 * ============================================================================
 */

#include "opring.h"

/* ============================================================================
 * Internal Byte-Wise Wrap-Safe Helpers
 *
 * Convention for _or_rd_* / _or_wr_*:
 *   a0 = base, a1 = cap, a2 = off (updated mod cap)
 *   Pure leaves: preserve a0-a1, s0-s11, sp, ra.
 * ============================================================================ */

/* _or_rd_u16(a0=base, a1=cap, a2=off) -> t0=u16, a2=(off+2)%cap */
.section .text._or_rd_u16, "ax", @progbits
.type   _or_rd_u16, @function
_or_rd_u16:
    add     t1, a0, a2
    lbu     t0, 0(t1)
    addi    a2, a2, 1
    bltu    a2, a1, 1f
    sub     a2, a2, a1
1:
    add     t1, a0, a2
    lbu     t2, 0(t1)
    slli    t2, t2, 8
    or      t0, t0, t2
    addi    a2, a2, 1
    bltu    a2, a1, 2f
    sub     a2, a2, a1
2:
    ret
.size   _or_rd_u16, . - _or_rd_u16


/* _or_rd_u32(a0=base, a1=cap, a2=off) -> t0=u32, a2=(off+4)%cap */
.section .text._or_rd_u32, "ax", @progbits
.type   _or_rd_u32, @function
_or_rd_u32:
    li      t0, 0
    li      t3, 0                           /* shift = 0, 8, 16, 24 */
    li      t4, 32
1:
    add     t1, a0, a2
    lbu     t2, 0(t1)
    sll     t2, t2, t3
    or      t0, t0, t2
    addi    a2, a2, 1
    bltu    a2, a1, 2f
    sub     a2, a2, a1
2:
    addi    t3, t3, 8
    bltu    t3, t4, 1b
    ret
.size   _or_rd_u32, . - _or_rd_u32


/* _or_wr_u16(a0=base, a1=cap, a2=off, a3=val) -> a2=(off+2)%cap */
.section .text._or_wr_u16, "ax", @progbits
.type   _or_wr_u16, @function
_or_wr_u16:
    add     t1, a0, a2
    sb      a3, 0(t1)
    addi    a2, a2, 1
    bltu    a2, a1, 1f
    sub     a2, a2, a1
1:
    srli    t2, a3, 8
    add     t1, a0, a2
    sb      t2, 0(t1)
    addi    a2, a2, 1
    bltu    a2, a1, 2f
    sub     a2, a2, a1
2:
    ret
.size   _or_wr_u16, . - _or_wr_u16


/* _or_wr_u32(a0=base, a1=cap, a2=off, a3=val) -> a2=(off+4)%cap */
.section .text._or_wr_u32, "ax", @progbits
.type   _or_wr_u32, @function
_or_wr_u32:
    mv      t0, a3
    li      t3, 4
1:
    add     t1, a0, a2
    sb      t0, 0(t1)
    srli    t0, t0, 8
    addi    a2, a2, 1
    bltu    a2, a1, 2f
    sub     a2, a2, a1
2:
    addi    t3, t3, -1
    bnez    t3, 1b
    ret
.size   _or_wr_u32, . - _or_wr_u32


/* ============================================================================
 * Internal: _or_rec_size_fwd(a0=base, a1=cap, a2=start_off)
 *   -> t0 = op, t1 = rec_size (preserves a0, a1, a2)
 * ============================================================================ */
.section .text._or_rec_size_fwd, "ax", @progbits
.type   _or_rec_size_fwd, @function
_or_rec_size_fwd:
    add     t3, a0, a2
    lbu     t0, 0(t3)
    li      t4, OPRING_OP_INS_BYTE
    bltu    t0, t4, .Lrsf_sz6               /* 1=CP, 2=DEL_BYTE -> 6 */
    beq     t0, t4, .Lrsf_sz7               /* 3=INS_BYTE -> 7 */
    li      t4, OPRING_OP_DEL_RANGE
    beq     t0, t4, .Lrsf_sz8               /* 4=DEL_RANGE -> 8 */
    /* 5=INS_RANGE: read u16 len at (start_off + 1) % cap */
    addi    t4, a2, 1
    bltu    t4, a1, 1f
    sub     t4, t4, a1
1:
    add     t3, a0, t4
    lbu     t1, 0(t3)                       /* len_lo */
    addi    t4, t4, 1
    bltu    t4, a1, 2f
    sub     t4, t4, a1
2:
    add     t3, a0, t4
    lbu     t5, 0(t3)                       /* len_hi */
    slli    t5, t5, 8
    or      t1, t1, t5
    addi    t1, t1, OPRING_SZ_INS_RANGE_OVERHEAD
    ret
.Lrsf_sz6:
    li      t1, 6
    ret
.Lrsf_sz7:
    li      t1, 7
    ret
.Lrsf_sz8:
    li      t1, 8
    ret
.size   _or_rec_size_fwd, . - _or_rec_size_fwd


/* ============================================================================
 * Internal: _or_rec_size_bwd(a0=base, a1=cap, a2=end_off)
 *   -> t0 = op, t1 = rec_size, t2 = start_off (preserves a0, a1, a2)
 * ============================================================================ */
.section .text._or_rec_size_bwd, "ax", @progbits
.type   _or_rec_size_bwd, @function
_or_rec_size_bwd:
    /* last_off = (end_off - 1) mod cap */
    bnez    a2, 1f
    addi    t4, a1, -1
    j       2f
1:
    addi    t4, a2, -1
2:
    add     t3, a0, t4
    lbu     t0, 0(t3)
    li      t5, OPRING_OP_INS_BYTE
    bltu    t0, t5, .Lrsb_sz6
    beq     t0, t5, .Lrsb_sz7
    li      t5, OPRING_OP_DEL_RANGE
    beq     t0, t5, .Lrsb_sz8
    /* 5=INS_RANGE: len_hi at (end_off - 2) mod cap, len_lo at (end_off - 3) mod cap */
    bnez    t4, 3f
    addi    t4, a1, -1
    j       4f
3:
    addi    t4, t4, -1
4:
    add     t3, a0, t4
    lbu     t5, 0(t3)                       /* len_hi */
    bnez    t4, 5f
    addi    t4, a1, -1
    j       6f
5:
    addi    t4, t4, -1
6:
    add     t3, a0, t4
    lbu     t1, 0(t3)                       /* len_lo */
    slli    t5, t5, 8
    or      t1, t1, t5
    addi    t1, t1, OPRING_SZ_INS_RANGE_OVERHEAD
    j       .Lrsb_calc_start
.Lrsb_sz6:
    li      t1, 6
    j       .Lrsb_calc_start
.Lrsb_sz7:
    li      t1, 7
    j       .Lrsb_calc_start
.Lrsb_sz8:
    li      t1, 8
.Lrsb_calc_start:
    /* start_off = (end_off - rec_size) mod cap (rec_size <= cap) */
    bgeu    a2, t1, 7f
    add     t2, a2, a1
    sub     t2, t2, t1
    ret
7:
    sub     t2, a2, t1
    ret
.size   _or_rec_size_bwd, . - _or_rec_size_bwd


/* ============================================================================
 * Internal: _or_ensure_space(a0 = r, a1 = needed) -> a0 = ERR_OK / TBUF_ERR_NO_SPACE
 *
 * Checks total_free >= needed; if gap_now < needed, slides the shorter arc
 * around the ring to close gap_far so all free space sits in gap_now.
 * Preserves s0-s11; clobbers a0, t0-t6.
 * ============================================================================ */
.section .text._or_ensure_space, "ax", @progbits
.type   _or_ensure_space, @function
_or_ensure_space:
    lw      t0, OPRING_OFF_CAP(a0)
    lw      t1, OPRING_OFF_S0_LEN(a0)
    lw      t2, OPRING_OFF_S1_LEN(a0)
    add     t3, t1, t2                      /* used */
    sub     t3, t0, t3                      /* t3 = total_free */
    bgtu    a1, t3, .Les_nospc

    /* If either side is empty, gap_far == 0 so gap_now == total_free >= needed */
    beqz    t1, .Les_ok
    beqz    t2, .Les_ok

    /* Both sides non-empty: compute gap_now = (s1_near - s0_near) mod cap */
    lw      t4, OPRING_OFF_S0_FAR(a0)
    add     t5, t4, t1                      /* s0_far + s0_len */
    bltu    t5, t0, 1f
    sub     t5, t5, t0                      /* t5 = s0_near */
1:
    lw      t6, OPRING_OFF_S1_NEAR(a0)
    bgeu    t6, t5, 2f
    add     t6, t6, t0
2:
    sub     t6, t6, t5                      /* t6 = gap_now */
    bgeu    t6, a1, .Les_ok

    /* Need to coalesce gap_far = total_free - gap_now into gap_now */
    sub     t3, t3, t6                      /* t3 = gap_far (> 0) */
    lw      t5, OPRING_OFF_BASE(a0)

    bgtu    t1, t2, .Les_slide_s1

    /* Slide Side 0 counter-clockwise by gap_far (copy clockwise, i = 0..s0_len-1) */
    /* new_s0_far = (s0_far - gap_far) mod cap */
    bgeu    t4, t3, 3f
    add     t6, t4, t0
    sub     t6, t6, t3
    j       4f
3:
    sub     t6, t4, t3                      /* t6 = dst = new_s0_far */
4:
    sw      t6, OPRING_OFF_S0_FAR(a0)
    /* Loop: t4 = src, t6 = dst, t1 = remaining count, t0 = cap, t5 = base */
.Les_s0_loop:
    add     t2, t5, t4
    lbu     t3, 0(t2)
    add     t2, t5, t6
    sb      t3, 0(t2)
    addi    t4, t4, 1
    bltu    t4, t0, 5f
    sub     t4, t4, t0
5:
    addi    t6, t6, 1
    bltu    t6, t0, 6f
    sub     t6, t6, t0
6:
    addi    t1, t1, -1
    bnez    t1, .Les_s0_loop
    j       .Les_ok

.Les_slide_s1:
    /* Slide Side 1 clockwise by gap_far (copy counter-clockwise from far end) */
    /* new_s1_near = (s1_near + gap_far) mod cap */
    lw      t4, OPRING_OFF_S1_NEAR(a0)
    add     t6, t4, t3
    bltu    t6, t0, 7f
    sub     t6, t6, t0                      /* t6 = new_s1_near */
7:
    sw      t6, OPRING_OFF_S1_NEAR(a0)

    /* Start at exclusive far ends: src = (old_s1_near + s1_len) % cap,
     * dst = (new_s1_near + s1_len) % cap, decrement before each byte */
    add     t4, t4, t2
    bltu    t4, t0, 8f
    sub     t4, t4, t0                      /* t4 = src_end */
8:
    add     t6, t6, t2
    bltu    t6, t0, 9f
    sub     t6, t6, t0                      /* t6 = dst_end */
9:
.Les_s1_loop:
    bnez    t4, 10f
    addi    t4, t0, -1
    j       11f
10:
    addi    t4, t4, -1
11:
    bnez    t6, 12f
    addi    t6, t0, -1
    j       13f
12:
    addi    t6, t6, -1
13:
    add     t1, t5, t4
    lbu     t3, 0(t1)
    add     t1, t5, t6
    sb      t3, 0(t1)
    addi    t2, t2, -1
    bnez    t2, .Les_s1_loop

.Les_ok:
    li      a0, ERR_OK
    ret
.Les_nospc:
    li      a0, TBUF_ERR_NO_SPACE
    ret
.size   _or_ensure_space, . - _or_ensure_space


/* ============================================================================
 * opring_init(a0 = r, a1 = mem, a2 = cap) -> a0 = ERR_OK / ERR_INVALID_ARG
 * ============================================================================ */
.section .text.opring_init, "ax", @progbits
.global opring_init
.type   opring_init, @function
opring_init:
    beqz    a0, .Lori_inval
    beqz    a2, .Lori_ok
    beqz    a1, .Lori_inval
.Lori_ok:
    sw      a1, OPRING_OFF_BASE(a0)
    sw      a2, OPRING_OFF_CAP(a0)
    sw      zero, OPRING_OFF_S0_FAR(a0)
    sw      zero, OPRING_OFF_S0_LEN(a0)
    sw      zero, OPRING_OFF_S1_NEAR(a0)
    sw      zero, OPRING_OFF_S1_LEN(a0)
    li      a0, ERR_OK
    ret
.Lori_inval:
    li      a0, ERR_INVALID_ARG
    ret
.size   opring_init, . - opring_init


/* ============================================================================
 * opring_clear(a0 = r) -> void
 * ============================================================================ */
.section .text.opring_clear, "ax", @progbits
.global opring_clear
.type   opring_clear, @function
opring_clear:
    sw      zero, OPRING_OFF_S0_FAR(a0)
    sw      zero, OPRING_OFF_S0_LEN(a0)
    sw      zero, OPRING_OFF_S1_NEAR(a0)
    sw      zero, OPRING_OFF_S1_LEN(a0)
    ret
.size   opring_clear, . - opring_clear


/* ============================================================================
 * opring_clear_side(a0 = r, a1 = side) -> void
 * ============================================================================ */
.section .text.opring_clear_side, "ax", @progbits
.global opring_clear_side
.type   opring_clear_side, @function
opring_clear_side:
    bnez    a1, .Lcs_s1
    /* Clear Side 0 */
    sw      zero, OPRING_OFF_S0_LEN(a0)
    lw      t0, OPRING_OFF_S1_LEN(a0)
    beqz    t0, .Lcs_both_empty
    lw      t1, OPRING_OFF_S1_NEAR(a0)
    lw      t2, OPRING_OFF_CAP(a0)
    add     t1, t1, t0
    bltu    t1, t2, 1f
    sub     t1, t1, t2
1:
    sw      t1, OPRING_OFF_S0_FAR(a0)
    ret
.Lcs_s1:
    /* Clear Side 1 */
    sw      zero, OPRING_OFF_S1_LEN(a0)
    lw      t0, OPRING_OFF_S0_LEN(a0)
    beqz    t0, .Lcs_both_empty
    lw      t1, OPRING_OFF_S0_FAR(a0)
    sw      t1, OPRING_OFF_S1_NEAR(a0)
    ret
.Lcs_both_empty:
    sw      zero, OPRING_OFF_S0_FAR(a0)
    sw      zero, OPRING_OFF_S1_NEAR(a0)
    ret
.size   opring_clear_side, . - opring_clear_side


/* ============================================================================
 * opring_side_len(a0 = r, a1 = side) -> a0 = bytes
 * ============================================================================ */
.section .text.opring_side_len, "ax", @progbits
.global opring_side_len
.type   opring_side_len, @function
opring_side_len:
    bnez    a1, 1f
    lw      a0, OPRING_OFF_S0_LEN(a0)
    ret
1:
    lw      a0, OPRING_OFF_S1_LEN(a0)
    ret
.size   opring_side_len, . - opring_side_len


/* ============================================================================
 * opring_free(a0 = r) -> a0 = total_free_bytes
 * ============================================================================ */
.section .text.opring_free, "ax", @progbits
.global opring_free
.type   opring_free, @function
opring_free:
    lw      t0, OPRING_OFF_CAP(a0)
    lw      t1, OPRING_OFF_S0_LEN(a0)
    lw      t2, OPRING_OFF_S1_LEN(a0)
    sub     a0, t0, t1
    sub     a0, a0, t2
    ret
.size   opring_free, . - opring_free


/* ============================================================================
 * opring_write_bytes(a0 = r, a1 = ring_off, a2 = src, a3 = len)
 *   -> a0 = next_ring_off
 * ============================================================================ */
.section .text.opring_write_bytes, "ax", @progbits
.global opring_write_bytes
.type   opring_write_bytes, @function
opring_write_bytes:
    beqz    a3, .Lwb_done
    lw      t0, OPRING_OFF_BASE(a0)
    lw      t1, OPRING_OFF_CAP(a0)
.Lwb_loop:
    lbu     t2, 0(a2)
    add     t3, t0, a1
    sb      t2, 0(t3)
    addi    a2, a2, 1
    addi    a1, a1, 1
    bltu    a1, t1, 1f
    sub     a1, a1, t1
1:
    addi    a3, a3, -1
    bnez    a3, .Lwb_loop
.Lwb_done:
    mv      a0, a1
    ret
.size   opring_write_bytes, . - opring_write_bytes


/* ============================================================================
 * opring_read_bytes(a0 = r, a1 = ring_off, a2 = dst, a3 = len)
 *   -> a0 = next_ring_off
 * ============================================================================ */
.section .text.opring_read_bytes, "ax", @progbits
.global opring_read_bytes
.type   opring_read_bytes, @function
opring_read_bytes:
    beqz    a3, .Lrb_done
    lw      t0, OPRING_OFF_BASE(a0)
    lw      t1, OPRING_OFF_CAP(a0)
.Lrb_loop:
    add     t3, t0, a1
    lbu     t2, 0(t3)
    sb      t2, 0(a2)
    addi    a2, a2, 1
    addi    a1, a1, 1
    bltu    a1, t1, 1f
    sub     a1, a1, t1
1:
    addi    a3, a3, -1
    bnez    a3, .Lrb_loop
.Lrb_done:
    mv      a0, a1
    ret
.size   opring_read_bytes, . - opring_read_bytes


/* ============================================================================
 * opring_evict_far_batch(a0 = r, a1 = side) -> a0 = bytes_evicted (0 if empty)
 *
 * Evicts the furthest whole batch from `side`'s far end: steps over the first
 * instruction, then continues stepping until the next instruction is
 * OP_CHECKPOINT or `side` becomes empty.
 * ============================================================================ */
.section .text.opring_evict_far_batch, "ax", @progbits
.global opring_evict_far_batch
.type   opring_evict_far_batch, @function
opring_evict_far_batch:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                          /* s0 = r */
    mv      s1, a1                          /* s1 = side */
    lw      a0, OPRING_OFF_BASE(s0)         /* a0 = base */
    lw      a1, OPRING_OFF_CAP(s0)          /* a1 = cap */
    li      s2, 0                           /* s2 = evicted */

    beqz    a1, .Lef_ret
    bnez    s1, .Lef_s1

    /* ---- Side 0 (evict clockwise from s0_far) ---- */
    lw      s3, OPRING_OFF_S0_LEN(s0)
    beqz    s3, .Lef_ret
    lw      a2, OPRING_OFF_S0_FAR(s0)       /* a2 = cur_off */
.Lef_s0_loop:
    call    _or_rec_size_fwd                /* t0 = op, t1 = rec_size */
    add     s2, s2, t1                      /* evicted += rec_size */
    add     a2, a2, t1
    bltu    a2, a1, 1f
    sub     a2, a2, a1
1:
    bgeu    s2, s3, .Lef_s0_empty           /* evicted entire side */
    /* Stop if next instruction is OP_CHECKPOINT */
    add     t2, a0, a2
    lbu     t2, 0(t2)
    li      t3, OPRING_OP_CHECKPOINT
    bne     t2, t3, .Lef_s0_loop

    sub     s3, s3, s2
    sw      a2, OPRING_OFF_S0_FAR(s0)
    sw      s3, OPRING_OFF_S0_LEN(s0)
    /* If Side 1 is empty, keep s1_near synced to s0_far */
    lw      t0, OPRING_OFF_S1_LEN(s0)
    bnez    t0, .Lef_ret
    sw      a2, OPRING_OFF_S1_NEAR(s0)
    j       .Lef_ret

.Lef_s0_empty:
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    call    opring_clear_side
    j       .Lef_ret

    /* ---- Side 1 (evict counter-clockwise from s1_far) ---- */
.Lef_s1:
    lw      s3, OPRING_OFF_S1_LEN(s0)
    beqz    s3, .Lef_ret
    lw      a2, OPRING_OFF_S1_NEAR(s0)
    add     a2, a2, s3
    bltu    a2, a1, 2f
    sub     a2, a2, a1                      /* a2 = s1_far (exclusive) */
2:
.Lef_s1_loop:
    call    _or_rec_size_bwd                /* t0 = op, t1 = rec_size, t2 = start_off */
    add     s2, s2, t1
    mv      a2, t2                          /* new end_off = start_off */
    bgeu    s2, s3, .Lef_s1_empty
    /* Stop if next instruction (ending at a2) has footer OP_CHECKPOINT */
    bnez    a2, 3f
    addi    t4, a1, -1
    j       4f
3:
    addi    t4, a2, -1
4:
    add     t4, a0, t4
    lbu     t4, 0(t4)
    li      t3, OPRING_OP_CHECKPOINT
    bne     t4, t3, .Lef_s1_loop

    sub     s3, s3, s2
    sw      s3, OPRING_OFF_S1_LEN(s0)
    /* If Side 0 is empty, keep s0_far synced to new s1_far (= a2) */
    lw      t0, OPRING_OFF_S0_LEN(s0)
    bnez    t0, .Lef_ret
    sw      a2, OPRING_OFF_S0_FAR(s0)
    j       .Lef_ret

.Lef_s1_empty:
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    call    opring_clear_side

.Lef_ret:
    mv      a0, s2
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   opring_evict_far_batch, . - opring_evict_far_batch


/* ============================================================================
 * opring_has_multi_batches(a0 = r, a1 = side) -> a0 = 1 if >= 2 batches, else 0
 *
 * Walks past the single furthest batch on `side` without mutating the ring;
 * returns 1 as soon as a second OP_CHECKPOINT boundary is encountered.
 * ============================================================================ */
.section .text.opring_has_multi_batches, "ax", @progbits
.global opring_has_multi_batches
.type   opring_has_multi_batches, @function
opring_has_multi_batches:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                          /* s0 = r */
    mv      s1, a1                          /* s1 = side */
    lw      a0, OPRING_OFF_BASE(s0)
    lw      a1, OPRING_OFF_CAP(s0)
    li      s2, 0                           /* s2 = walked */
    beqz    a1, .Lhmb_no
    bnez    s1, .Lhmb_s1

    /* Side 0: walk clockwise from s0_far */
    lw      s3, OPRING_OFF_S0_LEN(s0)
    beqz    s3, .Lhmb_no
    lw      a2, OPRING_OFF_S0_FAR(s0)
.Lhmb_s0_loop:
    call    _or_rec_size_fwd
    add     s2, s2, t1
    bgeu    s2, s3, .Lhmb_no
    add     a2, a2, t1
    bltu    a2, a1, 1f
    sub     a2, a2, a1
1:
    add     t2, a0, a2
    lbu     t2, 0(t2)
    li      t3, OPRING_OP_CHECKPOINT
    bne     t2, t3, .Lhmb_s0_loop
    j       .Lhmb_yes

.Lhmb_s1:
    /* Side 1: walk counter-clockwise from s1_far */
    lw      s3, OPRING_OFF_S1_LEN(s0)
    beqz    s3, .Lhmb_no
    lw      a2, OPRING_OFF_S1_NEAR(s0)
    add     a2, a2, s3
    bltu    a2, a1, 2f
    sub     a2, a2, a1
2:
.Lhmb_s1_loop:
    call    _or_rec_size_bwd
    add     s2, s2, t1
    bgeu    s2, s3, .Lhmb_no
    mv      a2, t2
    bnez    a2, 3f
    addi    t4, a1, -1
    j       4f
3:
    addi    t4, a2, -1
4:
    add     t4, a0, t4
    lbu     t4, 0(t4)
    li      t3, OPRING_OP_CHECKPOINT
    bne     t4, t3, .Lhmb_s1_loop

.Lhmb_yes:
    li      a0, 1
    j       .Lhmb_ret
.Lhmb_no:
    li      a0, 0
.Lhmb_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   opring_has_multi_batches, . - opring_has_multi_batches


/* ============================================================================
 * Internal: _or_decode_at(a0=base, a1=cap, a2=start_off, t0=op)
 *   -> a0=op, a1=pos, a2=val_or_len, a3=payload_off
 * ============================================================================ */
.section .text._or_decode_at, "ax", @progbits
.type   _or_decode_at, @function
_or_decode_at:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    mv      s0, t0                          /* s0 = op */
    /* Advance past leading opcode byte: a2 = (start_off + 1) % cap */
    addi    a2, a2, 1
    bltu    a2, a1, 1f
    sub     a2, a2, a1
1:
    li      t1, OPRING_OP_INS_RANGE
    beq     s0, t1, .Lda_ins_range

    /* Fixed-size ops: [op][pos:u32]... */
    call    _or_rd_u32                      /* t0 = pos, a2 advanced by 4 */
    mv      s1, t0                          /* s1 = pos */
    li      s2, 0                           /* default val_or_len = 0 */
    li      t1, OPRING_OP_INS_BYTE
    beq     s0, t1, .Lda_ins_byte
    li      t1, OPRING_OP_DEL_RANGE
    beq     s0, t1, .Lda_del_range
    li      a3, 0
    j       .Lda_done

.Lda_ins_byte:
    add     t2, a0, a2
    lbu     s2, 0(t2)
    li      a3, 0
    j       .Lda_done

.Lda_del_range:
    call    _or_rd_u16                      /* t0 = len16 */
    mv      s2, t0
    li      a3, 0
    j       .Lda_done

.Lda_ins_range:
    /* [5][len:u16][pos:u32][bytes:len]... */
    call    _or_rd_u16                      /* t0 = len16, a2 advanced by 2 */
    mv      s2, t0
    call    _or_rd_u32                      /* t0 = pos32, a2 advanced by 4 -> payload_off */
    mv      s1, t0
    mv      a3, a2                          /* a3 = payload_off */

.Lda_done:
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   _or_decode_at, . - _or_decode_at


/* ============================================================================
 * opring_peek_near(a0 = r, a1 = side)
 *   -> a0 = op (0 if empty), a1 = pos, a2 = val_or_len, a3 = payload_off
 * ============================================================================ */
.section .text.opring_peek_near, "ax", @progbits
.global opring_peek_near
.type   opring_peek_near, @function
opring_peek_near:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    mv      t6, a0                          /* t6 = r */
    lw      a0, OPRING_OFF_BASE(t6)
    lw      t5, OPRING_OFF_CAP(t6)
    beqz    t5, .Lpn_empty
    bnez    a1, .Lpn_s1

    /* Side 0: near end is s0_near = (s0_far + s0_len) % cap */
    lw      t3, OPRING_OFF_S0_LEN(t6)
    beqz    t3, .Lpn_empty
    lw      a2, OPRING_OFF_S0_FAR(t6)
    add     a2, a2, t3
    bltu    a2, t5, 1f
    sub     a2, a2, t5
1:
    mv      a1, t5
    call    _or_rec_size_bwd                /* t0 = op, t1 = rec_size, t2 = start_off */
    mv      a2, t2
    call    _or_decode_at
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lpn_s1:
    /* Side 1: near end is s1_near */
    lw      t3, OPRING_OFF_S1_LEN(t6)
    beqz    t3, .Lpn_empty
    lw      a2, OPRING_OFF_S1_NEAR(t6)
    mv      a1, t5
    call    _or_rec_size_fwd                /* t0 = op, t1 = rec_size */
    call    _or_decode_at
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lpn_empty:
    li      a0, OPRING_OP_NONE
    li      a1, 0
    li      a2, 0
    li      a3, 0
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size   opring_peek_near, . - opring_peek_near


/* ============================================================================
 * opring_update_near_cp(a0 = r, a1 = side, a2 = cur_pos)
 *   -> a0 = ERR_OK / ERR_INVALID_ARG
 *
 * Updates `cur_pos` in place if the near-end record on `side` is OP_CHECKPOINT.
 * ============================================================================ */
.section .text.opring_update_near_cp, "ax", @progbits
.global opring_update_near_cp
.type   opring_update_near_cp, @function
opring_update_near_cp:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    mv      t6, a0                          /* t6 = r */
    mv      a3, a2                          /* a3 = cur_pos */
    lw      a0, OPRING_OFF_BASE(t6)
    lw      t5, OPRING_OFF_CAP(t6)
    beqz    t5, .Lunc_inval
    bnez    a1, .Lunc_s1

    /* Side 0 */
    lw      t3, OPRING_OFF_S0_LEN(t6)
    beqz    t3, .Lunc_inval
    lw      a2, OPRING_OFF_S0_FAR(t6)
    add     a2, a2, t3
    bltu    a2, t5, 1f
    sub     a2, a2, t5
1:
    mv      a1, t5
    call    _or_rec_size_bwd                /* t0 = op, t2 = start_off */
    li      t3, OPRING_OP_CHECKPOINT
    bne     t0, t3, .Lunc_inval
    mv      a2, t2
    j       .Lunc_write

.Lunc_s1:
    lw      t3, OPRING_OFF_S1_LEN(t6)
    beqz    t3, .Lunc_inval
    lw      a2, OPRING_OFF_S1_NEAR(t6)
    add     t4, a0, a2
    lbu     t0, 0(t4)
    li      t3, OPRING_OP_CHECKPOINT
    bne     t0, t3, .Lunc_inval
    mv      a1, t5

.Lunc_write:
    addi    a2, a2, 1
    bltu    a2, a1, 2f
    sub     a2, a2, a1
2:
    call    _or_wr_u32
    li      a0, ERR_OK
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lunc_inval:
    li      a0, ERR_INVALID_ARG
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size   opring_update_near_cp, . - opring_update_near_cp


/* ============================================================================
 * opring_push_fixed(a0 = r, a1 = side, a2 = op, a3 = pos, a4 = val)
 *   -> a0 = ERR_OK / ERR_INVALID_ARG / TBUF_ERR_NO_SPACE
 * ============================================================================ */
.section .text.opring_push_fixed, "ax", @progbits
.global opring_push_fixed
.type   opring_push_fixed, @function
opring_push_fixed:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)

    mv      s0, a0                          /* s0 = r */
    mv      s1, a1                          /* s1 = side */
    mv      s2, a2                          /* s2 = op */
    mv      s3, a3                          /* s3 = pos */
    mv      s4, a4                          /* s4 = val */

    /* Validate op in 1..4 and compute rec_size -> s5 */
    beqz    s2, .Lpf_inval
    li      t0, OPRING_OP_DEL_BYTE
    bleu    s2, t0, .Lpf_sz6
    li      t0, OPRING_OP_INS_BYTE
    beq     s2, t0, .Lpf_sz7
    li      t0, OPRING_OP_DEL_RANGE
    bne     s2, t0, .Lpf_inval
    /* Validate len16 <= 0xFFFF */
    srli    t0, s4, 16
    bnez    t0, .Lpf_inval
    li      s5, 8
    j       .Lpf_reserve
.Lpf_sz6:
    li      s5, 6
    j       .Lpf_reserve
.Lpf_sz7:
    li      s5, 7

.Lpf_reserve:
    mv      a0, s0
    mv      a1, s5
    call    _or_ensure_space
    bltz    a0, .Lpf_ret

    lw      a0, OPRING_OFF_BASE(s0)
    lw      a1, OPRING_OFF_CAP(s0)

    bnez    s1, .Lpf_s1
    /* Side 0: start_off = (s0_far + s0_len) % cap, s0_len += rec_size */
    lw      t0, OPRING_OFF_S0_FAR(s0)
    lw      t1, OPRING_OFF_S0_LEN(s0)
    add     a2, t0, t1
    bltu    a2, a1, 1f
    sub     a2, a2, a1
1:
    add     t1, t1, s5
    sw      t1, OPRING_OFF_S0_LEN(s0)
    j       .Lpf_write

.Lpf_s1:
    /* Side 1: start_off = (s1_near - rec_size) % cap, s1_near = start_off, s1_len += rec_size */
    lw      t0, OPRING_OFF_S1_NEAR(s0)
    bgeu    t0, s5, 2f
    add     a2, t0, a1
    sub     a2, a2, s5
    j       3f
2:
    sub     a2, t0, s5
3:
    lw      t1, OPRING_OFF_S1_LEN(s0)
    add     t1, t1, s5
    sw      a2, OPRING_OFF_S1_NEAR(s0)
    sw      t1, OPRING_OFF_S1_LEN(s0)

.Lpf_write:
    /* Leading opcode byte */
    add     t0, a0, a2
    sb      s2, 0(t0)
    addi    a2, a2, 1
    bltu    a2, a1, 4f
    sub     a2, a2, a1
4:
    /* pos: u32 */
    mv      a3, s3
    call    _or_wr_u32

    /* Optional operand */
    li      t0, OPRING_OP_INS_BYTE
    beq     s2, t0, .Lpf_wr_byte
    li      t0, OPRING_OP_DEL_RANGE
    beq     s2, t0, .Lpf_wr_len16
    j       .Lpf_wr_footer

.Lpf_wr_byte:
    add     t0, a0, a2
    sb      s4, 0(t0)
    addi    a2, a2, 1
    bltu    a2, a1, .Lpf_wr_footer
    sub     a2, a2, a1
    j       .Lpf_wr_footer

.Lpf_wr_len16:
    mv      a3, s4
    call    _or_wr_u16

.Lpf_wr_footer:
    add     t0, a0, a2
    sb      s2, 0(t0)
    li      a0, ERR_OK
    j       .Lpf_ret

.Lpf_inval:
    li      a0, ERR_INVALID_ARG

.Lpf_ret:
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size   opring_push_fixed, . - opring_push_fixed


/* ============================================================================
 * opring_push_ins_range_reserve(a0 = r, a1 = side, a2 = pos, a3 = len)
 *   -> a0 = ERR_OK / ERR_INVALID_ARG / TBUF_ERR_NO_SPACE, a1 = payload_off
 * ============================================================================ */
.section .text.opring_push_ins_range_reserve, "ax", @progbits
.global opring_push_ins_range_reserve
.type   opring_push_ins_range_reserve, @function
opring_push_ins_range_reserve:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)

    mv      s0, a0                          /* s0 = r */
    mv      s1, a1                          /* s1 = side */
    mv      s2, a2                          /* s2 = pos */
    mv      s3, a3                          /* s3 = len */

    srli    t0, s3, 16
    bnez    t0, .Lpir_inval
    addi    s4, s3, OPRING_SZ_INS_RANGE_OVERHEAD /* s4 = rec_size = len + 10 */

    mv      a0, s0
    mv      a1, s4
    call    _or_ensure_space
    bltz    a0, .Lpir_err

    lw      a0, OPRING_OFF_BASE(s0)
    lw      a1, OPRING_OFF_CAP(s0)

    bnez    s1, .Lpir_s1
    /* Side 0 */
    lw      t0, OPRING_OFF_S0_FAR(s0)
    lw      t1, OPRING_OFF_S0_LEN(s0)
    add     a2, t0, t1
    bltu    a2, a1, 1f
    sub     a2, a2, a1
1:
    add     t1, t1, s4
    sw      t1, OPRING_OFF_S0_LEN(s0)
    j       .Lpir_write

.Lpir_s1:
    /* Side 1 */
    lw      t0, OPRING_OFF_S1_NEAR(s0)
    bgeu    t0, s4, 2f
    add     a2, t0, a1
    sub     a2, a2, s4
    j       3f
2:
    sub     a2, t0, s4
3:
    lw      t1, OPRING_OFF_S1_LEN(s0)
    add     t1, t1, s4
    sw      a2, OPRING_OFF_S1_NEAR(s0)
    sw      t1, OPRING_OFF_S1_LEN(s0)

.Lpir_write:
    /* Header: [5][len:u16][pos:u32] */
    li      t0, OPRING_OP_INS_RANGE
    add     t1, a0, a2
    sb      t0, 0(t1)
    addi    a2, a2, 1
    bltu    a2, a1, 4f
    sub     a2, a2, a1
4:
    mv      a3, s3
    call    _or_wr_u16
    mv      a3, s2
    call    _or_wr_u32
    mv      s5, a2                          /* s5 = payload_off */

    /* Footer at (payload_off + len) % cap: [len:u16][5] */
    add     a2, s5, s3
    bltu    a2, a1, 5f
    sub     a2, a2, a1
5:
    mv      a3, s3
    call    _or_wr_u16
    li      t0, OPRING_OP_INS_RANGE
    add     t1, a0, a2
    sb      t0, 0(t1)

    li      a0, ERR_OK
    mv      a1, s5
    j       .Lpir_ret

.Lpir_inval:
    li      a0, ERR_INVALID_ARG
.Lpir_err:
    li      a1, 0

.Lpir_ret:
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size   opring_push_ins_range_reserve, . - opring_push_ins_range_reserve


/* ============================================================================
 * opring_pop_near(a0 = r, a1 = side)
 *   -> a0 = op (0 if empty), a1 = pos, a2 = val_or_len
 * ============================================================================ */
.section .text.opring_pop_near, "ax", @progbits
.global opring_pop_near
.type   opring_pop_near, @function
opring_pop_near:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                          /* s0 = r */
    mv      s1, a1                          /* s1 = side */
    lw      a0, OPRING_OFF_BASE(s0)
    lw      a1, OPRING_OFF_CAP(s0)
    beqz    a1, .Lpop_empty
    bnez    s1, .Lpop_s1

    /* Side 0 */
    lw      s2, OPRING_OFF_S0_LEN(s0)
    beqz    s2, .Lpop_empty
    lw      a2, OPRING_OFF_S0_FAR(s0)
    add     a2, a2, s2
    bltu    a2, a1, 1f
    sub     a2, a2, a1                      /* a2 = s0_near */
1:
    call    _or_rec_size_bwd                /* t0 = op, t1 = rec_size, t2 = start_off */
    mv      s3, t1                          /* s3 = rec_size */
    mv      a2, t2
    call    _or_decode_at                   /* a0=op, a1=pos, a2=val_or_len */

    sub     s2, s2, s3
    sw      s2, OPRING_OFF_S0_LEN(s0)
    bnez    s2, .Lpop_ret
    /* Side 0 became empty: normalize s0_far */
    mv      s1, a0
    mv      s2, a1
    mv      s3, a2
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    call    opring_clear_side
    mv      a0, s1
    mv      a1, s2
    mv      a2, s3
    j       .Lpop_ret

.Lpop_s1:
    /* Side 1 */
    lw      s2, OPRING_OFF_S1_LEN(s0)
    beqz    s2, .Lpop_empty
    lw      a2, OPRING_OFF_S1_NEAR(s0)
    call    _or_rec_size_fwd                /* t0 = op, t1 = rec_size */
    mv      s3, t1                          /* s3 = rec_size */
    call    _or_decode_at                   /* a0=op, a1=pos, a2=val_or_len */

    lw      t3, OPRING_OFF_S1_NEAR(s0)
    lw      t4, OPRING_OFF_CAP(s0)
    add     t3, t3, s3
    bltu    t3, t4, 2f
    sub     t3, t3, t4
2:
    sub     s2, s2, s3
    sw      t3, OPRING_OFF_S1_NEAR(s0)
    sw      s2, OPRING_OFF_S1_LEN(s0)
    bnez    s2, .Lpop_ret
    /* Side 1 became empty: normalize s1_near */
    mv      s1, a0
    mv      s2, a1
    mv      s3, a2
    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    call    opring_clear_side
    mv      a0, s1
    mv      a1, s2
    mv      a2, s3
    j       .Lpop_ret

.Lpop_empty:
    li      a0, OPRING_OP_NONE
    li      a1, 0
    li      a2, 0

.Lpop_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   opring_pop_near, . - opring_pop_near

