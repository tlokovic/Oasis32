/*
 * ============================================================================
 * Oasis32 Text Buffer Library — Layer 2b: Undo-Managed Glue (`textbuf.S`)
 * ============================================================================
 * Thin orchestration layer wiring Layer 1 (`gapbuf_*`) and Layer 2a
 * (`opring_*`) strictly through their public APIs. Zero global state, zero
 * malloc, zero BIOS/OS dependencies.
 * ============================================================================
 */

#include "textbuf.h"

/* ============================================================================
 * Internal Helper: _tbuf_do_push_fixed(a0 = r, a1 = op, a2 = pos, a3 = val)
 *
 * Pushes a fixed-size record onto Side 0 (Undo) in Doing mode, evicting
 * older whole batches from Undo's far end as needed. If the single record
 * exceeds `cap` (or only 1 batch remains and still doesn't fit), clears Undo.
 * ============================================================================ */
.section .text._tbuf_do_push_fixed, "ax", @progbits
.type   _tbuf_do_push_fixed, @function
_tbuf_do_push_fixed:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                          /* s0 = r */
    mv      s1, a1                          /* s1 = op */
    mv      s2, a2                          /* s2 = pos */
    mv      s3, a3                          /* s3 = val */

.Ldpf_try:
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    mv      a2, s1
    mv      a3, s2
    mv      a4, s3
    call    opring_push_fixed
    beqz    a0, .Ldpf_done

    /* Out of space: evict furthest batch if more than 1 batch exists */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    call    opring_has_multi_batches
    beqz    a0, .Ldpf_clear                 /* single batch too big for ring */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    call    opring_evict_far_batch
    bnez    a0, .Ldpf_try

.Ldpf_clear:
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    call    opring_clear_side

.Ldpf_done:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   _tbuf_do_push_fixed, . - _tbuf_do_push_fixed


/* ============================================================================
 * Internal Helper: _tbuf_prepare_do(a0 = r, a1 = fallback_pos)
 *
 * Clears Redo and ensures Undo starts with a leading OP_CHECKPOINT if empty.
 * ============================================================================ */
.section .text._tbuf_prepare_do, "ax", @progbits
.type   _tbuf_prepare_do, @function
_tbuf_prepare_do:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                          /* s0 = r */
    mv      s1, a1                          /* s1 = fallback_pos */

    mv      a0, s0
    li      a1, OPRING_SIDE_REDO
    call    opring_clear_side

    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    call    opring_side_len
    bnez    a0, .Lpd_done

    /* Undo is empty: push implicit leading OP_CHECKPOINT(fallback_pos) */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    li      a2, OPRING_OP_CHECKPOINT
    mv      a3, s1
    li      a4, 0
    call    opring_push_fixed               /* ignores TBUF_ERR_NO_SPACE if cap < 6 */

.Lpd_done:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size   _tbuf_prepare_do, . - _tbuf_prepare_do


/* ============================================================================
 * Internal Helper: _tbuf_stream_gb_to_ring(a0=gb, a1=r, a2=pos, a3=len, a4=ring_off)
 *
 * Zero-copy streams `len` bytes from `gapbuf` starting at logical `pos`
 * into `opring` starting at `ring_off` using `gapbuf_peek_chunk`.
 * ============================================================================ */
.section .text._tbuf_stream_gb_to_ring, "ax", @progbits
.type   _tbuf_stream_gb_to_ring, @function
_tbuf_stream_gb_to_ring:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)

    mv      s0, a0                          /* s0 = gb */
    mv      s1, a1                          /* s1 = r */
    mv      s2, a2                          /* s2 = pos */
    mv      s3, a3                          /* s3 = remaining */
    mv      s4, a4                          /* s4 = ring_off */

.Lsgr_loop:
    beqz    s3, .Lsgr_done
    mv      a0, s0
    mv      a1, s2
    call    gapbuf_peek_chunk               /* a0 = chunk_len, a1 = ptr */
    bleu    a0, s3, 1f
    mv      a0, s3                          /* n = min(chunk_len, remaining) */
1:
    mv      t0, a0                          /* save n? use a3 */
    mv      a3, a0                          /* len */
    mv      a2, a1                          /* src = ptr */
    mv      a1, s4                          /* ring_off */
    mv      a0, s1                          /* r */
    add     s2, s2, a3
    sub     s3, s3, a3
    call    opring_write_bytes              /* a0 = next_ring_off */
    mv      s4, a0
    j       .Lsgr_loop

.Lsgr_done:
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   _tbuf_stream_gb_to_ring, . - _tbuf_stream_gb_to_ring


/* ============================================================================
 * Internal Helper: _tbuf_flip_evict(a0 = r, a1 = src_side, a2 = dst_side)
 *   -> a0 = 1 if a non-active older batch was evicted, 0 if none available
 * ============================================================================ */
.section .text._tbuf_flip_evict, "ax", @progbits
.type   _tbuf_flip_evict, @function
_tbuf_flip_evict:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                          /* r */
    mv      s1, a1                          /* src_side */
    mv      s2, a2                          /* dst_side */

    /* Prefer evicting an older batch from src_side first */
    mv      a0, s0
    mv      a1, s1
    call    opring_has_multi_batches
    beqz    a0, .Lfe_try_dst
    mv      a0, s0
    mv      a1, s1
    call    opring_evict_far_batch
    li      a0, 1
    j       .Lfe_ret

.Lfe_try_dst:
    mv      a0, s0
    mv      a1, s2
    call    opring_has_multi_batches
    beqz    a0, .Lfe_none
    mv      a0, s0
    mv      a1, s2
    call    opring_evict_far_batch
    li      a0, 1
    j       .Lfe_ret

.Lfe_none:
    li      a0, 0
.Lfe_ret:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size   _tbuf_flip_evict, . - _tbuf_flip_evict


/* ============================================================================
 * Lifecycle & Streaming Load (Non-Undoable)
 * ============================================================================ */

/* tbuf_init(a0=buf, a1=text_mem, a2=text_cap, a3=hist_mem, a4=hist_cap) */
.section .text.tbuf_init, "ax", @progbits
.global tbuf_init
.type   tbuf_init, @function
tbuf_init:
    beqz    a0, .Lti_inval
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    mv      s0, a0                          /* s0 = buf */
    mv      s1, a3                          /* s1 = hist_mem */
    mv      s2, a4                          /* s2 = hist_cap */

    /* gapbuf sits at TBUF_OFF_GAPBUF (0) */
    call    gapbuf_init
    bltz    a0, .Lti_ret

    addi    a0, s0, TBUF_OFF_OPRING
    mv      a1, s1
    mv      a2, s2
    call    opring_init

.Lti_ret:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.Lti_inval:
    li      a0, ERR_INVALID_ARG
    ret
.size   tbuf_init, . - tbuf_init


/* tbuf_clear(a0 = buf) -> a0 = ERR_OK */
.section .text.tbuf_clear, "ax", @progbits
.global tbuf_clear
.type   tbuf_clear, @function
tbuf_clear:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0
    call    gapbuf_clear
    addi    a0, s0, TBUF_OFF_OPRING
    call    opring_clear
    li      a0, ERR_OK
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size   tbuf_clear, . - tbuf_clear


/* tbuf_load_append(a0 = buf, a1 = src, a2 = len) -> a0 = ERR_OK / err */
.section .text.tbuf_load_append, "ax", @progbits
.global tbuf_load_append
.type   tbuf_load_append, @function
tbuf_load_append:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                          /* buf / gb */
    mv      s1, a1                          /* src */
    mv      s2, a2                          /* len */

    call    gapbuf_len                      /* a0 = doc_len */
    mv      a1, a0                          /* pos = doc_len */
    mv      a0, s0
    mv      a2, s1
    mv      a3, s2
    call    gapbuf_insert

    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size   tbuf_load_append, . - tbuf_load_append


/* ============================================================================
 * Read-Only Queries & View Access (Zero-Overhead Tail-Jumps to Layer 1)
 * ============================================================================ */
.section .text.tbuf_len, "ax", @progbits
.global tbuf_len
.type   tbuf_len, @function
tbuf_len:
    j       gapbuf_len
.size   tbuf_len, . - tbuf_len

.section .text.tbuf_free, "ax", @progbits
.global tbuf_free
.type   tbuf_free, @function
tbuf_free:
    j       gapbuf_free
.size   tbuf_free, . - tbuf_free

.section .text.tbuf_byte_at, "ax", @progbits
.global tbuf_byte_at
.type   tbuf_byte_at, @function
tbuf_byte_at:
    j       gapbuf_byte_at
.size   tbuf_byte_at, . - tbuf_byte_at

.section .text.tbuf_read, "ax", @progbits
.global tbuf_read
.type   tbuf_read, @function
tbuf_read:
    j       gapbuf_read
.size   tbuf_read, . - tbuf_read

.section .text.tbuf_peek_chunk, "ax", @progbits
.global tbuf_peek_chunk
.type   tbuf_peek_chunk, @function
tbuf_peek_chunk:
    j       gapbuf_peek_chunk
.size   tbuf_peek_chunk, . - tbuf_peek_chunk


/* ============================================================================
 * Undo-Managed Mutations
 * ============================================================================ */

/* tbuf_insert_byte(a0 = buf, a1 = pos, a2 = byte) -> a0 = ERR_OK / err */
.section .text.tbuf_insert_byte, "ax", @progbits
.global tbuf_insert_byte
.type   tbuf_insert_byte, @function
tbuf_insert_byte:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                          /* buf */
    mv      s1, a1                          /* pos */

    call    gapbuf_insert_byte
    bltz    a0, .Ltib_ret                   /* atomic failure: history untouched */

    addi    a0, s0, TBUF_OFF_OPRING
    mv      a1, s1
    call    _tbuf_prepare_do

    addi    a0, s0, TBUF_OFF_OPRING
    li      a1, OPRING_OP_DEL_BYTE
    mv      a2, s1
    li      a3, 0
    call    _tbuf_do_push_fixed
    li      a0, ERR_OK

.Ltib_ret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size   tbuf_insert_byte, . - tbuf_insert_byte


/* tbuf_insert(a0 = buf, a1 = pos, a2 = src, a3 = len) -> a0 = ERR_OK / err */
.section .text.tbuf_insert, "ax", @progbits
.global tbuf_insert
.type   tbuf_insert, @function
tbuf_insert:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    mv      s0, a0                          /* buf */
    mv      s1, a1                          /* pos */
    mv      s2, a3                          /* len */

    call    gapbuf_insert
    bltz    a0, .Ltin_ret                   /* atomic failure */
    beqz    s2, .Ltin_ok                    /* len == 0: no-op */

    addi    a0, s0, TBUF_OFF_OPRING
    mv      a1, s1
    call    _tbuf_prepare_do

    li      t0, 1
    beq     s2, t0, .Ltin_one
    srli    t0, s2, 16
    bnez    t0, .Ltin_huge

    addi    a0, s0, TBUF_OFF_OPRING
    li      a1, OPRING_OP_DEL_RANGE
    mv      a2, s1
    mv      a3, s2
    call    _tbuf_do_push_fixed
    j       .Ltin_ok

.Ltin_one:
    addi    a0, s0, TBUF_OFF_OPRING
    li      a1, OPRING_OP_DEL_BYTE
    mv      a2, s1
    li      a3, 0
    call    _tbuf_do_push_fixed
    j       .Ltin_ok

.Ltin_huge:
    /* len > 65535 cannot be represented in u16 OP_DEL_RANGE: clear history */
    addi    a0, s0, TBUF_OFF_OPRING
    call    opring_clear

.Ltin_ok:
    li      a0, ERR_OK
.Ltin_ret:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   tbuf_insert, . - tbuf_insert


/* tbuf_delete(a0 = buf, a1 = pos, a2 = len) -> a0 = ERR_OK / ERR_INVALID_ARG */
.section .text.tbuf_delete, "ax", @progbits
.global tbuf_delete
.type   tbuf_delete, @function
tbuf_delete:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                          /* buf */
    mv      s1, a1                          /* pos */
    mv      s2, a2                          /* len */

    /* Validate bounds before mutating history */
    call    gapbuf_len                      /* a0 = doc_len */
    bgtu    s1, a0, .Ltd_inval
    sub     t0, a0, s1
    bgtu    s2, t0, .Ltd_inval
    beqz    s2, .Ltd_ok

    li      t0, 1
    beq     s2, t0, .Ltd_one

    /* Multi-byte delete: capture bytes into OP_INS_RANGE before deleting */
    addi    a0, s0, TBUF_OFF_OPRING
    mv      a1, s1
    call    _tbuf_prepare_do

    srli    t0, s2, 16
    bnez    t0, .Ltd_clear_hist

.Ltd_res_try:
    addi    a0, s0, TBUF_OFF_OPRING
    li      a1, OPRING_SIDE_UNDO
    mv      a2, s1
    mv      a3, s2
    call    opring_push_ins_range_reserve   /* a0 = status, a1 = payload_off */
    beqz    a0, .Ltd_stream

    addi    a0, s0, TBUF_OFF_OPRING
    li      a1, OPRING_SIDE_UNDO
    call    opring_has_multi_batches
    beqz    a0, .Ltd_clear_hist
    addi    a0, s0, TBUF_OFF_OPRING
    li      a1, OPRING_SIDE_UNDO
    call    opring_evict_far_batch
    bnez    a0, .Ltd_res_try

.Ltd_clear_hist:
    addi    a0, s0, TBUF_OFF_OPRING
    call    opring_clear
    j       .Ltd_do_del

.Ltd_stream:
    mv      a4, a1                          /* ring_off */
    mv      a0, s0                          /* gb */
    addi    a1, s0, TBUF_OFF_OPRING         /* r */
    mv      a2, s1                          /* pos */
    mv      a3, s2                          /* len */
    call    _tbuf_stream_gb_to_ring

.Ltd_do_del:
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    call    gapbuf_delete
    j       .Ltd_ret

.Ltd_one:
    mv      a0, s0
    mv      a1, s1
    call    gapbuf_byte_at                  /* a0 = deleted byte */
    mv      s3, a0
    mv      a0, s0
    mv      a1, s1
    li      a2, 1
    call    gapbuf_delete
    bltz    a0, .Ltd_ret

    addi    a0, s0, TBUF_OFF_OPRING
    mv      a1, s1
    call    _tbuf_prepare_do

    addi    a0, s0, TBUF_OFF_OPRING
    li      a1, OPRING_OP_INS_BYTE
    mv      a2, s1
    mv      a3, s3
    call    _tbuf_do_push_fixed

.Ltd_ok:
    li      a0, ERR_OK
    j       .Ltd_ret
.Ltd_inval:
    li      a0, ERR_INVALID_ARG
.Ltd_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   tbuf_delete, . - tbuf_delete


/* ============================================================================
 * Checkpoints & Undo / Redo Queries
 * ============================================================================ */

/* tbuf_checkpoint(a0 = buf, a1 = cur_pos) -> a0 = ERR_OK */
.section .text.tbuf_checkpoint, "ax", @progbits
.global tbuf_checkpoint
.type   tbuf_checkpoint, @function
tbuf_checkpoint:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    addi    s0, a0, TBUF_OFF_OPRING         /* s0 = r */
    mv      s1, a1                          /* s1 = cur_pos */

    /* If Undo's near end is already a CP, update cur_pos in place */
    mv      a0, s0
    li      a1, OPRING_SIDE_UNDO
    mv      a2, s1
    call    opring_update_near_cp
    beqz    a0, .Ltcp_done

    /* Otherwise push a new CP (evicting oldest Undo batch if needed) */
    mv      a0, s0
    li      a1, OPRING_OP_CHECKPOINT
    mv      a2, s1
    li      a3, 0
    call    _tbuf_do_push_fixed

.Ltcp_done:
    li      a0, ERR_OK
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size   tbuf_checkpoint, . - tbuf_checkpoint


/* Internal: _tbuf_can_side(a0 = buf, a1 = side) -> a0 = 0 or 1 */
.section .text._tbuf_can_side, "ax", @progbits
.type   _tbuf_can_side, @function
_tbuf_can_side:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    addi    s0, a0, TBUF_OFF_OPRING
    mv      s1, a1

    mv      a0, s0
    mv      a1, s1
    call    opring_peek_near
    beqz    a0, .Lcs_no                     /* OP_NONE -> 0 */
    li      t0, OPRING_OP_CHECKPOINT
    bne     a0, t0, .Lcs_yes                /* non-CP op at near end -> 1 */

    /* Lone trailing CP: undoable only if there is data beneath it (> 6 B) */
    mv      a0, s0
    mv      a1, s1
    call    opring_side_len
    li      t0, OPRING_SZ_CHECKPOINT
    bgtu    a0, t0, .Lcs_yes

.Lcs_no:
    li      a0, 0
    j       .Lcs_ret
.Lcs_yes:
    li      a0, 1
.Lcs_ret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size   _tbuf_can_side, . - _tbuf_can_side


.section .text.tbuf_can_undo, "ax", @progbits
.global tbuf_can_undo
.type   tbuf_can_undo, @function
tbuf_can_undo:
    li      a1, OPRING_SIDE_UNDO
    j       _tbuf_can_side
.size   tbuf_can_undo, . - tbuf_can_undo


.section .text.tbuf_can_redo, "ax", @progbits
.global tbuf_can_redo
.type   tbuf_can_redo, @function
tbuf_can_redo:
    li      a1, OPRING_SIDE_REDO
    j       _tbuf_can_side
.size   tbuf_can_redo, . - tbuf_can_redo


/* ============================================================================
 * Symmetric Batch Flip: _tbuf_flip_batch(a0=buf, a1=cur_pos, a2=src, a3=dst)
 *   -> a0 = ERR_OK (0) / TBUF_UNDO_EMPTY (1) / < 0 err, a1 = out_curspos
 *
 * Stack frame (112 bytes):
 *   0..63  : 64-byte streaming buffer for OP_INS_RANGE replay
 *   64..108: saved ra, s0..s9
 * ============================================================================ */
.section .text._tbuf_flip_batch, "ax", @progbits
.type   _tbuf_flip_batch, @function
_tbuf_flip_batch:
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
    sw      s9, 68(sp)

    mv      s0, a0                          /* s0 = buf (== gb) */
    addi    s1, a0, TBUF_OFF_OPRING         /* s1 = r */
    mv      s2, a1                          /* s2 = cur_pos (also fallback out_curspos) */
    mv      s3, a2                          /* s3 = src_side */
    mv      s4, a3                          /* s4 = dst_side */

    /* 1. Check if src_side has a complete undoable batch */
    mv      a0, s0
    mv      a1, s3
    call    _tbuf_can_side
    bnez    a0, .Lfb_start
    li      a0, TBUF_UNDO_EMPTY
    mv      a1, s2
    j       .Lfb_ret

.Lfb_start:
    /* Discard any lone trailing CP at src_side's near end */
    mv      a0, s1
    mv      a1, s3
    call    opring_peek_near
    li      t0, OPRING_OP_CHECKPOINT
    bne     a0, t0, 1f
    mv      a0, s1
    mv      a1, s3
    call    opring_pop_near
1:
    /* Discard any lone trailing CP at dst_side's near end */
    mv      a0, s1
    mv      a1, s4
    call    opring_peek_near
    li      t0, OPRING_OP_CHECKPOINT
    bne     a0, t0, 2f
    mv      a0, s1
    mv      a1, s4
    call    opring_pop_near
2:
    /* 2. Push CP(cur_pos) onto dst_side's near end (s5 = dst_ok: 1 or 0) */
    li      s5, 1
.Lfb_cp_try:
    mv      a0, s1
    mv      a1, s4
    li      a2, OPRING_OP_CHECKPOINT
    mv      a3, s2
    li      a4, 0
    call    opring_push_fixed
    beqz    a0, .Lfb_loop
    mv      a0, s1
    mv      a1, s3
    mv      a2, s4
    call    _tbuf_flip_evict
    bnez    a0, .Lfb_cp_try
    li      s5, 0
    mv      a0, s1
    mv      a1, s4
    call    opring_clear_side

    /* 3. Replay ops from src_side until OP_CHECKPOINT */
.Lfb_loop:
    mv      a0, s1
    mv      a1, s3
    call    opring_peek_near                /* a0=op, a1=pos, a2=val/len, a3=payload_off */
    beqz    a0, .Lfb_done_ok                /* OP_NONE (defensive) */

    mv      s6, a1                          /* s6 = pos */
    mv      s7, a2                          /* s7 = val / len */
    mv      s8, a3                          /* s8 = payload_off */

    li      t0, OPRING_OP_CHECKPOINT
    beq     a0, t0, .Lfb_hit_cp
    li      t0, OPRING_OP_DEL_BYTE
    beq     a0, t0, .Lfb_del_byte
    li      t0, OPRING_OP_INS_BYTE
    beq     a0, t0, .Lfb_ins_byte
    li      t0, OPRING_OP_DEL_RANGE
    beq     a0, t0, .Lfb_del_range
    /* Otherwise OP_INS_RANGE */
    j       .Lfb_ins_range

    /* ---- OP_CHECKPOINT: pop it and return its cur_pos ---- */
.Lfb_hit_cp:
    mv      a0, s1
    mv      a1, s3
    call    opring_pop_near
    mv      s2, s6                          /* out_curspos = cp.cur_pos */
    j       .Lfb_done_ok

    /* ---- OP_DEL_BYTE(pos) -> inverse OP_INS_BYTE(pos, ch) ---- */
.Lfb_del_byte:
    mv      a0, s0
    mv      a1, s6
    call    gapbuf_byte_at
    bltz    a0, .Lfb_err
    mv      s9, a0                          /* s9 = deleted byte */

    mv      a0, s0
    mv      a1, s6
    li      a2, 1
    call    gapbuf_delete
    bltz    a0, .Lfb_err

    mv      a0, s1
    mv      a1, s3
    call    opring_pop_near

    beqz    s5, .Lfb_loop
.Lfb_db_push:
    mv      a0, s1
    mv      a1, s4
    li      a2, OPRING_OP_INS_BYTE
    mv      a3, s6
    mv      a4, s9
    call    opring_push_fixed
    beqz    a0, .Lfb_loop
    mv      a0, s1
    mv      a1, s3
    mv      a2, s4
    call    _tbuf_flip_evict
    bnez    a0, .Lfb_db_push
    li      s5, 0
    mv      a0, s1
    mv      a1, s4
    call    opring_clear_side
    j       .Lfb_loop

    /* ---- OP_INS_BYTE(pos, byte) -> inverse OP_DEL_BYTE(pos) ---- */
.Lfb_ins_byte:
    mv      a0, s0
    mv      a1, s6
    mv      a2, s7
    call    gapbuf_insert_byte
    bltz    a0, .Lfb_err

    mv      a0, s1
    mv      a1, s3
    call    opring_pop_near

    beqz    s5, .Lfb_loop
.Lfb_ib_push:
    mv      a0, s1
    mv      a1, s4
    li      a2, OPRING_OP_DEL_BYTE
    mv      a3, s6
    li      a4, 0
    call    opring_push_fixed
    beqz    a0, .Lfb_loop
    mv      a0, s1
    mv      a1, s3
    mv      a2, s4
    call    _tbuf_flip_evict
    bnez    a0, .Lfb_ib_push
    li      s5, 0
    mv      a0, s1
    mv      a1, s4
    call    opring_clear_side
    j       .Lfb_loop

    /* ---- OP_DEL_RANGE(pos, len) -> inverse OP_INS_RANGE(pos, len, bytes) ---- */
.Lfb_del_range:
    /* Pop 8 B from src first to maximize gap_now before reserving INS_RANGE */
    mv      a0, s1
    mv      a1, s3
    call    opring_pop_near

    beqz    s5, .Lfb_dr_exec
.Lfb_dr_res:
    mv      a0, s1
    mv      a1, s4
    mv      a2, s6
    mv      a3, s7
    call    opring_push_ins_range_reserve   /* a0 = status, a1 = payload_off */
    beqz    a0, .Lfb_dr_stream
    mv      a0, s1
    mv      a1, s3
    mv      a2, s4
    call    _tbuf_flip_evict
    bnez    a0, .Lfb_dr_res
    li      s5, 0
    mv      a0, s1
    mv      a1, s4
    call    opring_clear_side
    j       .Lfb_dr_exec

.Lfb_dr_stream:
    mv      a4, a1
    mv      a0, s0
    mv      a1, s1
    mv      a2, s6
    mv      a3, s7
    call    _tbuf_stream_gb_to_ring

.Lfb_dr_exec:
    mv      a0, s0
    mv      a1, s6
    mv      a2, s7
    call    gapbuf_delete
    bltz    a0, .Lfb_err
    j       .Lfb_loop

    /* ---- OP_INS_RANGE(pos, len, payload_off) -> inverse OP_DEL_RANGE(pos, len) ---- */
.Lfb_ins_range:
    /* Stream len bytes from ring -> 64B stack buffer -> gapbuf_insert */
    mv      s9, s6                          /* s9 = cur_insert_pos */
    mv      t0, s7                          /* remaining = len (re-held in a3/s7) */
    /* Save original len in stack? Actually we need original s7 for OP_DEL_RANGE!
     * Stream using s8 (ring_off) and a loop counter in s9.. wait: we have s6=pos,
     * s7=orig_len, s8=ring_off, s9=cur_pos! Compute remaining = (s6 + s7) - s9! */
.Lfb_ir_chunk:
    add     t0, s6, s7
    sub     t0, t0, s9                      /* remaining = (pos + len) - cur_pos */
    beqz    t0, .Lfb_ir_pop
    li      t1, 64
    bleu    t0, t1, 3f
    mv      t0, t1                          /* chunk = min(remaining, 64) */
3:
    mv      a0, s1
    mv      a1, s8
    mv      a2, sp                          /* 64-byte stack buffer at 0(sp) */
    mv      a3, t0
    /* Save chunk len in s9? Wait: compute chunk after call? No, t0 is clobbered!
     * Advance s9 before call? No, gapbuf_insert needs old s9!
     * Wait: opring_read_bytes is a leaf that only clobbers t0-t3, a0-a3.
     * Even safer: push chunk len at 64(sp) (we have 64(sp) free!). */
    sw      t0, 64(sp)
    call    opring_read_bytes               /* a0 = next_ring_off */
    mv      s8, a0

    lw      a3, 64(sp)                      /* chunk len */
    mv      a0, s0                          /* gb */
    mv      a1, s9                          /* cur_insert_pos */
    mv      a2, sp                          /* src = stack buf */
    call    gapbuf_insert
    bltz    a0, .Lfb_err
    lw      t0, 64(sp)
    add     s9, s9, t0
    j       .Lfb_ir_chunk

.Lfb_ir_pop:
    mv      a0, s1
    mv      a1, s3
    call    opring_pop_near

    beqz    s5, .Lfb_loop
.Lfb_ir_push:
    mv      a0, s1
    mv      a1, s4
    li      a2, OPRING_OP_DEL_RANGE
    mv      a3, s6
    mv      a4, s7
    call    opring_push_fixed
    beqz    a0, .Lfb_loop
    mv      a0, s1
    mv      a1, s3
    mv      a2, s4
    call    _tbuf_flip_evict
    bnez    a0, .Lfb_ir_push
    li      s5, 0
    mv      a0, s1
    mv      a1, s4
    call    opring_clear_side
    j       .Lfb_loop

.Lfb_done_ok:
    li      a0, ERR_OK
    mv      a1, s2
    j       .Lfb_ret

.Lfb_err:
    mv      a1, s2

.Lfb_ret:
    lw      s9, 68(sp)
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
.size   _tbuf_flip_batch, . - _tbuf_flip_batch


/* tbuf_undo(a0 = buf, a1 = cur_pos) -> a0 = status, a1 = out_curspos */
.section .text.tbuf_undo, "ax", @progbits
.global tbuf_undo
.type   tbuf_undo, @function
tbuf_undo:
    li      a2, OPRING_SIDE_UNDO
    li      a3, OPRING_SIDE_REDO
    j       _tbuf_flip_batch
.size   tbuf_undo, . - tbuf_undo


/* tbuf_redo(a0 = buf, a1 = cur_pos) -> a0 = status, a1 = out_curspos */
.section .text.tbuf_redo, "ax", @progbits
.global tbuf_redo
.type   tbuf_redo, @function
tbuf_redo:
    li      a2, OPRING_SIDE_REDO
    li      a3, OPRING_SIDE_UNDO
    j       _tbuf_flip_batch
.size   tbuf_redo, . - tbuf_redo
