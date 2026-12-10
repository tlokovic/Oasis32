/*
 * ============================================================================
 * Oasis32 Text Buffer Library — Layer 2b (`textbuf`) Tier 1 Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Pure RAM-only unit tests verifying:
 *   - tbuf_init, tbuf_clear, tbuf_load_append (non-undoable streaming load)
 *   - Multi-batch edits, compound replace, symmetric undo/redo + out_curspos
 *   - Idempotent & trailing checkpoints, Redo-clearing on new edit
 *   - Atomic -ENOSPC on text slab (leaves history & Redo untouched)
 *   - Multi-chunk (> 64 B) OP_INS_RANGE streaming replay on Undo/Redo
 *   - Oversized-batch escape hatch (Undo succeeds even when Redo can't fit)
 *   - Tiny-ring far-end whole-batch eviction verified against snapshot oracle
 *   - ILP32 ABI preservation (`TEST_CALL`) and 16-byte buffer canaries
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "textbuf.h"
#include "test_harness.h"

#define TB_TEXT_CAP         128
#define TB_HIST_CAP         256

.section .text

/* ============================================================================
 * Local helper: tb_assert_doc(a0 = buf, a1 = expected_cstr, a2 = label)
 *   Checks tbuf_len == str_len(expected) and tbuf_read matches byte-for-byte.
 * ============================================================================ */
tb_assert_doc:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s3, 12(sp)

    mv      s0, a0                          /* buf */
    mv      s1, a1                          /* expected cstr */
    mv      s2, a2                          /* label */

    /* Compute expected length */
    li      s3, 0
1:
    add     t0, s1, s3
    lbu     t0, 0(t0)
    beqz    t0, 2f
    addi    s3, s3, 1
    j       1b
2:
    mv      a0, s0
    TEST_CALL tbuf_len
    TEST_ASSERT_EQ a0, s3, str_tb_doc_len

    mv      a0, s0
    li      a1, 0
    la      a2, tb_read_buf
    li      a3, TB_TEXT_CAP
    TEST_CALL tbuf_read
    TEST_ASSERT_EQ a0, s3, str_tb_doc_rdlen

    la      t0, tb_read_buf
    add     t0, t0, s3
    sb      zero, 0(t0)

    la      a0, tb_read_buf
    mv      a1, s1
    mv      a2, s2
    call    test_assert_streq

    lw      s3, 12(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret


/* ============================================================================
 * Public Tier 1 Entry Point: test_tbuf_unit()
 * ============================================================================ */
.global test_tbuf_unit
.type   test_tbuf_unit, @function
test_tbuf_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    /* Init buffer canaries */
    la      a0, tb_text_slab
    li      a1, TB_TEXT_CAP
    call    test_canary_init
    la      a0, tb_hist_slab
    li      a1, TB_HIST_CAP
    call    test_canary_init
    la      a0, tb_read_buf
    li      a1, TB_TEXT_CAP + 1
    call    test_canary_init

    la      s0, tb_ctx

    /* ------------------------------------------------------------------------
     * 1. Init error/zero-cap, streaming load_append, free/peek_chunk/clear,
     *    empty undo/redo & lone/implicit checkpoint
     * ------------------------------------------------------------------------ */
    /* tbuf_init error cases */
    li      a0, 0
    la      a1, tb_text_slab
    li      a2, TB_TEXT_CAP
    la      a3, tb_hist_slab
    li      a4, TB_HIST_CAP
    TEST_CALL tbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_tb_init_null

    mv      a0, s0
    li      a1, 0
    li      a2, 16
    la      a3, tb_hist_slab
    li      a4, TB_HIST_CAP
    TEST_CALL tbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_tb_init_null_txt

    /* hist_cap == 0 is valid (undo/redo disabled cleanly) */
    mv      a0, s0
    la      a1, tb_text_slab
    li      a2, TB_TEXT_CAP
    li      a3, 0
    li      a4, 0
    TEST_CALL tbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_init_h0
    mv      a0, s0
    li      a1, 0
    li      a2, 'Z'
    TEST_CALL tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_h0_ins
    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_h0_no_undo

    /* Normal init */
    mv      a0, s0
    la      a1, tb_text_slab
    li      a2, TB_TEXT_CAP
    la      a3, tb_hist_slab
    li      a4, TB_HIST_CAP
    TEST_CALL tbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_init_ok

    mv      a0, s0
    TEST_CALL tbuf_free
    TEST_ASSERT_EQ_IMM a0, TB_TEXT_CAP, str_tb_free_init

    mv      a0, s0
    la      a1, str_tb_hello
    li      a2, 5
    TEST_CALL tbuf_load_append
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_load1

    mv      a0, s0
    la      a1, str_tb_world
    li      a2, 6
    TEST_CALL tbuf_load_append
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_load2

    mv      a0, s0
    TEST_CALL tbuf_free
    TEST_ASSERT_EQ_IMM a0, TB_TEXT_CAP - 11, str_tb_free_loaded

    /* tbuf_peek_chunk at 0 and EOF */
    mv      a0, s0
    li      a1, 0
    TEST_CALL tbuf_peek_chunk
    TEST_ASSERT_EQ_IMM a0, 11, str_tb_pk_len
    lbu     t0, 0(a1)
    TEST_ASSERT_EQ_IMM t0, 'H', str_tb_pk_b0
    lbu     t0, 10(a1)
    TEST_ASSERT_EQ_IMM t0, 'd', str_tb_pk_b10
    mv      a0, s0
    li      a1, 11
    TEST_CALL tbuf_peek_chunk
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_pk_eof
    TEST_ASSERT_EQ_IMM a1, 0, str_tb_pk_eof_ptr

    mv      a0, s0
    la      a1, str_tb_hello_world
    la      a2, str_tb_doc_loaded
    call    tb_assert_doc

    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_no_undo0

    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_no_redo0

    /* Empty undo & empty redo preserve cur_pos in a1 */
    mv      a0, s0
    li      a1, 7
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, TBUF_UNDO_EMPTY, str_tb_undo_empty
    TEST_ASSERT_EQ_IMM a1, 7, str_tb_undo_empty_pos

    mv      a0, s0
    li      a1, 9
    TEST_CALL tbuf_redo
    TEST_ASSERT_EQ_IMM a0, TBUF_UNDO_EMPTY, str_tb_redo_empty
    TEST_ASSERT_EQ_IMM a1, 9, str_tb_redo_empty_pos

    /* Lone checkpoint on empty Undo: still not undoable */
    mv      a0, s0
    li      a1, 4
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_lone_cp_can
    mv      a0, s0
    li      a1, 6
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, TBUF_UNDO_EMPTY, str_tb_lone_cp_u
    TEST_ASSERT_EQ_IMM a1, 6, str_tb_lone_cp_pos

    /* tbuf_clear resets len, free, and history; reload "Hello World" */
    mv      a0, s0
    li      a1, 0
    li      a2, '!'                         /* implicit checkpoint (no prior cp) */
    TEST_CALL tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_imp_ins
    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 1, str_tb_imp_can
    mv      a0, s0
    li      a1, 1
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_imp_undo
    mv      a0, s0
    TEST_CALL tbuf_clear
    mv      a0, s0
    TEST_CALL tbuf_len
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_clr_len
    mv      a0, s0
    TEST_CALL tbuf_free
    TEST_ASSERT_EQ_IMM a0, TB_TEXT_CAP, str_tb_clr_free
    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_clr_u
    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_clr_r

    /* Reload "Hello World" for Section 2 */
    mv      a0, s0
    la      a1, str_tb_hello_world
    li      a2, 11
    TEST_CALL tbuf_load_append
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_reload

    /* ------------------------------------------------------------------------
     * 2. Three batches (single-char, compound replace, char swap) + full
     *    Undo -> Redo round-trip with exact out_curspos verification
     * ------------------------------------------------------------------------ */
    /* Batch 1 (cur=5): insert ',' -> "Hello, World" */
    mv      a0, s0
    li      a1, 5
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 5
    li      a2, ','
    TEST_CALL tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_b1_ins

    /* Batch 2 (cur=12): replace "World" with "Oasis32" -> "Hello, Oasis32" */
    mv      a0, s0
    li      a1, 12
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 7
    li      a2, 5
    TEST_CALL tbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_b2_del
    mv      a0, s0
    li      a1, 7
    la      a2, str_tb_oasis32
    li      a3, 7
    TEST_CALL tbuf_insert
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_b2_ins

    /* Batch 3 (cur=0): delete 'H', insert 'h' -> "hello, Oasis32" */
    mv      a0, s0
    li      a1, 0
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 0
    li      a2, 1
    TEST_CALL tbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_b3_del
    mv      a0, s0
    li      a1, 0
    li      a2, 'h'
    TEST_CALL tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_b3_ins

    mv      a0, s0
    la      a1, str_tb_s3
    la      a2, str_tb_doc_s3
    call    tb_assert_doc

    /* Undo Batch 3 (pass cur=1) -> out_curspos=0, doc="Hello, Oasis32" */
    mv      a0, s0
    li      a1, 1
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_u3_ok
    TEST_ASSERT_EQ_IMM a1, 0, str_tb_u3_pos
    mv      a0, s0
    la      a1, str_tb_s2
    la      a2, str_tb_doc_u3
    call    tb_assert_doc

    /* Undo Batch 2 (pass cur=0) -> out_curspos=12, doc="Hello, World" */
    mv      a0, s0
    li      a1, 0
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_u2_ok
    TEST_ASSERT_EQ_IMM a1, 12, str_tb_u2_pos
    mv      a0, s0
    la      a1, str_tb_s1
    la      a2, str_tb_doc_u2
    call    tb_assert_doc

    /* Undo Batch 1 (pass cur=12) -> out_curspos=5, doc="Hello World" */
    mv      a0, s0
    li      a1, 12
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_u1_ok
    TEST_ASSERT_EQ_IMM a1, 5, str_tb_u1_pos
    mv      a0, s0
    la      a1, str_tb_hello_world
    la      a2, str_tb_doc_u1
    call    tb_assert_doc

    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_u_done
    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 1, str_tb_r_avail

    /* Redo Batch 1 (pass cur=5) -> out_curspos=12, doc="Hello, World" */
    mv      a0, s0
    li      a1, 5
    TEST_CALL tbuf_redo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_r1_ok
    TEST_ASSERT_EQ_IMM a1, 12, str_tb_r1_pos
    mv      a0, s0
    la      a1, str_tb_s1
    la      a2, str_tb_doc_r1
    call    tb_assert_doc

    /* Redo Batch 2 (pass cur=12) -> out_curspos=0, doc="Hello, Oasis32" */
    mv      a0, s0
    li      a1, 12
    TEST_CALL tbuf_redo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_r2_ok
    TEST_ASSERT_EQ_IMM a1, 0, str_tb_r2_pos
    mv      a0, s0
    la      a1, str_tb_s2
    la      a2, str_tb_doc_r2
    call    tb_assert_doc

    /* Redo Batch 3 (pass cur=0) -> out_curspos=1, doc="hello, Oasis32" */
    mv      a0, s0
    li      a1, 0
    TEST_CALL tbuf_redo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_r3_ok
    TEST_ASSERT_EQ_IMM a1, 1, str_tb_r3_pos
    mv      a0, s0
    la      a1, str_tb_s3
    la      a2, str_tb_doc_r3
    call    tb_assert_doc

    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_r_done

    /* ------------------------------------------------------------------------
     * 3. Idempotent in-place checkpoint update, trailing checkpoint skip,
     *    and Redo clearing on new edit
     * ------------------------------------------------------------------------ */
    /* Update 99 -> 77 in place, perform an edit, and observe out_curspos == 77 */
    mv      a0, s0
    li      a1, 99
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 77
    TEST_CALL tbuf_checkpoint               /* updates 99 -> 77 in place */
    mv      a0, s0
    li      a1, 0
    li      a2, '?'
    TEST_CALL tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_cp77_ins
    mv      a0, s0
    li      a1, 1
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_cp77_u
    TEST_ASSERT_EQ_IMM a1, 77, str_tb_cp77_upos

    /* Now test empty trailing checkpoint skipping (CP(88) with no edit) */
    mv      a0, s0
    li      a1, 88
    TEST_CALL tbuf_checkpoint

    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 1, str_tb_trcp_can

    /* Undo skips empty trailing CP(88) and undoes Batch 3 -> "Hello, Oasis32" */
    mv      a0, s0
    li      a1, 1
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_trcp_u
    TEST_ASSERT_EQ_IMM a1, 0, str_tb_trcp_upos
    mv      a0, s0
    la      a1, str_tb_s2
    la      a2, str_tb_doc_trcp
    call    tb_assert_doc

    /* New edit clears Redo */
    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 1, str_tb_clr_r_pre
    mv      a0, s0
    li      a1, 0
    li      a2, '!'
    TEST_CALL tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_clr_r_ins
    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_clr_r_post

    /* ------------------------------------------------------------------------
     * 4. Atomic -ENOSPC on text slab (must NOT touch Redo or document)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, tb_text_slab
    li      a2, 4                           /* tiny 4-byte text slab */
    la      a3, tb_hist_slab
    li      a4, TB_HIST_CAP
    TEST_CALL tbuf_init

    mv      a0, s0
    li      a1, 0
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 0
    la      a2, str_tb_abcd
    li      a3, 4                           /* fills 4-byte slab */
    TEST_CALL tbuf_insert
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ns_fill

    /* Undo then Redo? No: undo 1 batch? Let's delete 1 byte, undo so Redo is non-empty! */
    mv      a0, s0
    li      a1, 4
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 3
    li      a2, 1
    TEST_CALL tbuf_delete                   /* "ABC", len=3 */
    mv      a0, s0
    li      a1, 3
    TEST_CALL tbuf_undo                     /* back to "ABCD" (full!), Redo non-empty! */
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ns_u

    /* Now slab is full (len=4) AND Redo is non-empty: insert_byte & insert must fail atomically */
    mv      a0, s0
    li      a1, 0
    li      a2, 'X'
    TEST_CALL tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_tb_ns_err

    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 1, str_tb_ns_redo_kept

    mv      a0, s0
    li      a1, 0
    la      a2, str_tb_hello
    li      a3, 2
    TEST_CALL tbuf_insert
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_tb_ns_ins_err

    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 1, str_tb_ns_ins_redo

    mv      a0, s0
    la      a1, str_tb_abcd_z
    la      a2, str_tb_ns_doc
    call    tb_assert_doc

    /* ------------------------------------------------------------------------
     * 5. Multi-chunk (> 64 B) OP_INS_RANGE replay on Undo/Redo (80-byte delete)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, tb_text_slab
    li      a2, TB_TEXT_CAP
    la      a3, tb_hist_slab
    li      a4, TB_HIST_CAP
    TEST_CALL tbuf_init

    /* Fill tb_read_buf[0..90) with deterministic pattern, load into tbuf */
    la      t0, tb_read_buf
    li      t1, 0
    li      t2, 90
.Ltb_fill90:
    andi    t3, t1, 0x3F
    addi    t3, t3, 0x21
    add     t4, t0, t1
    sb      t3, 0(t4)
    addi    t1, t1, 1
    bltu    t1, t2, .Ltb_fill90

    mv      a0, s0
    la      a1, tb_read_buf
    li      a2, 90
    TEST_CALL tbuf_load_append
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_big_load

    mv      a0, s0
    li      a1, 5
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 5
    li      a2, 80                          /* deletes 80 B (> 64 B stack chunk!) */
    TEST_CALL tbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_big_del

    mv      a0, s0
    TEST_CALL tbuf_len
    TEST_ASSERT_EQ_IMM a0, 10, str_tb_big_len10

    /* Undo replays 80-byte OP_INS_RANGE in 64 B + 16 B chunks! */
    mv      a0, s0
    li      a1, 5
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_big_undo
    TEST_ASSERT_EQ_IMM a1, 5, str_tb_big_upos

    mv      a0, s0
    TEST_CALL tbuf_len
    TEST_ASSERT_EQ_IMM a0, 90, str_tb_big_len90

    /* Verify all 90 bytes restored identically (including chunk boundary byte 69) */
    mv      a0, s0
    li      a1, 0
    la      a2, tb_read_buf
    li      a3, 90
    TEST_CALL tbuf_read
    TEST_ASSERT_EQ_IMM a0, 90, str_tb_big_rd90
    la      t0, tb_read_buf
    li      t1, 0
    li      t2, 90
.Ltb_chk90:
    andi    t3, t1, 0x3F
    addi    t3, t3, 0x21
    add     t4, t0, t1
    lbu     t4, 0(t4)
    TEST_ASSERT_EQ t4, t3, str_tb_big_byte
    addi    t1, t1, 1
    bltu    t1, t2, .Ltb_chk90

    /* Redo deletes the 80 bytes again */
    mv      a0, s0
    li      a1, 5
    TEST_CALL tbuf_redo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_big_redo
    mv      a0, s0
    TEST_CALL tbuf_len
    TEST_ASSERT_EQ_IMM a0, 10, str_tb_big_rlen10

    /* ------------------------------------------------------------------------
     * 6. Oversized-batch escape hatch (tiny 32-byte history ring)
     *    Paste 30 bytes -> OP_DEL_RANGE (8 B) fits in 32 B ring!
     *    Undo succeeds (restores empty doc!), but 40 B OP_INS_RANGE can't fit
     *    in Redo -> can_redo == 0 cleanly!
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, tb_text_slab
    li      a2, TB_TEXT_CAP
    la      a3, tb_hist_slab
    li      a4, 32                          /* tiny 32-byte history ring */
    TEST_CALL tbuf_init

    mv      a0, s0
    li      a1, 0
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 0
    la      a2, tb_read_buf
    li      a3, 30
    TEST_CALL tbuf_insert
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ov_ins30

    mv      a0, s0
    li      a1, 30
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ov_undo_ok
    TEST_ASSERT_EQ_IMM a1, 0, str_tb_ov_undo_pos

    mv      a0, s0
    TEST_CALL tbuf_len
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_ov_len0

    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_ov_no_redo

    /* 6b. Oversized Doing-mode tbuf_delete (delete 30 B in 32 B hist ring):
     *     delete succeeds on document, history gracefully yields can_undo==0 */
    mv      a0, s0
    la      a1, tb_read_buf
    li      a2, 30
    TEST_CALL tbuf_load_append
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ovd_load
    mv      a0, s0
    li      a1, 0
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 0
    li      a2, 30
    TEST_CALL tbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ovd_del
    mv      a0, s0
    TEST_CALL tbuf_len
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_ovd_len0
    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_ovd_no_undo

    /* ------------------------------------------------------------------------
     * 7. Tiny-ring (48 B) far-end eviction + Undo/Redo round-trip over
     *    surviving batches (de-ossified: asserts monotonic eviction 1..5
     *    rather than pinning an exact op-encoding byte count)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, tb_text_slab
    li      a2, TB_TEXT_CAP
    la      a3, tb_hist_slab
    li      a4, 48
    TEST_CALL tbuf_init

    /* Push 6 batches: append 'A'..'F' with cur_pos = 0..5 */
    li      s1, 0
    li      s2, 6
.Ltb_ev_push:
    mv      a0, s0
    mv      a1, s1
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    mv      a1, s1
    addi    a2, s1, 'A'
    TEST_CALL tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ev_ins
    addi    s1, s1, 1
    bltu    s1, s2, .Ltb_ev_push

    /* Undo until TBUF_UNDO_EMPTY: assert monotonic cur_pos (5,4,...) and 1 <= cnt < 6 */
    li      s1, 6                           /* expected cur_pos before next undo */
    li      s2, 0                           /* undo_cnt */
.Ltb_ev_undo:
    mv      a0, s0
    mv      a1, s1
    TEST_CALL tbuf_undo
    li      t0, TBUF_UNDO_EMPTY
    beq     a0, t0, .Ltb_ev_undo_done
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ev_u_ok
    addi    s1, s1, -1
    TEST_ASSERT_EQ a1, s1, str_tb_ev_u_pos
    addi    s2, s2, 1
    j       .Ltb_ev_undo

.Ltb_ev_undo_done:
    /* At least 1 batch survived and at least 1 batch was evicted (1 <= s2 < 6) */
    TEST_ASSERT_NEZ s2, str_tb_ev_u_nonzero
    li      t0, 6
    sltu    t0, s2, t0
    TEST_ASSERT_EQ_IMM t0, 1, str_tb_ev_u_evicted
    mv      a0, s0
    TEST_CALL tbuf_len
    TEST_ASSERT_EQ a0, s1, str_tb_ev_u_len

    /* Redo until TBUF_UNDO_EMPTY (must NOT mask negative errors!) */
    li      s3, 0                           /* redo_cnt */
.Ltb_ev_redo:
    mv      a0, s0
    mv      a1, s1
    TEST_CALL tbuf_redo
    li      t0, TBUF_UNDO_EMPTY
    beq     a0, t0, .Ltb_ev_redo_done
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ev_r_ok
    addi    s3, s3, 1
    j       .Ltb_ev_redo
.Ltb_ev_redo_done:
    TEST_ASSERT_EQ s3, s2, str_tb_ev_redo_cnt
    mv      a0, s0
    la      a1, str_tb_abcdef
    la      a2, str_tb_ev_doc_abcdef
    call    tb_assert_doc

    /* ------------------------------------------------------------------------
     * 8. Verify all buffer canaries intact
     * ------------------------------------------------------------------------ */
    la      a0, tb_text_slab
    li      a1, TB_TEXT_CAP
    la      a2, str_tb_canary_text
    call    test_canary_check

    la      a0, tb_hist_slab
    li      a1, TB_HIST_CAP
    la      a2, str_tb_canary_hist
    call    test_canary_check

    la      a0, tb_read_buf
    li      a1, TB_TEXT_CAP + 1
    la      a2, str_tb_canary_rd
    call    test_canary_check

    la      a0, str_tb_pass
    call    test_pass

    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size   test_tbuf_unit, . - test_tbuf_unit


/* ============================================================================
 * Test Strings & Fixtures
 * ============================================================================ */
.section .rodata
str_tb_pass:            .asciz "Tier 1 (textbuf/tbuf): undo/redo, curspos, >64B stream, evict"
str_tb_hello:           .ascii "Hello"
str_tb_world:           .ascii " World"
str_tb_hello_world:     .asciz "Hello World"
str_tb_oasis32:         .ascii "Oasis32"
str_tb_s1:              .asciz "Hello, World"
str_tb_s2:              .asciz "Hello, Oasis32"
str_tb_s3:              .asciz "hello, Oasis32"
str_tb_abcd:            .ascii "ABCD"
str_tb_abcd_z:          .asciz "ABCD"
str_tb_abcdef:          .asciz "ABCDEF"

str_tb_doc_len:         .asciz "tbuf: doc len mismatch"
str_tb_doc_rdlen:       .asciz "tbuf: doc read len mismatch"
str_tb_init_null:       .asciz "tbuf: init(NULL)"
str_tb_init_null_txt:   .asciz "tbuf: init(NULL txt)"
str_tb_init_h0:         .asciz "tbuf: init(hist_cap=0)"
str_tb_h0_ins:          .asciz "tbuf: h0 insert"
str_tb_h0_no_undo:      .asciz "tbuf: h0 can_undo==0"
str_tb_init_ok:         .asciz "tbuf: init ok"
str_tb_free_init:       .asciz "tbuf: free after init"
str_tb_free_loaded:     .asciz "tbuf: free after load"
str_tb_pk_len:          .asciz "tbuf: peek_chunk len"
str_tb_pk_b0:           .asciz "tbuf: peek_chunk[0]"
str_tb_pk_b10:          .asciz "tbuf: peek_chunk[10]"
str_tb_pk_eof:          .asciz "tbuf: peek_chunk EOF"
str_tb_pk_eof_ptr:      .asciz "tbuf: peek_chunk EOF ptr"
str_tb_redo_empty:      .asciz "tbuf: redo empty status"
str_tb_redo_empty_pos:  .asciz "tbuf: redo empty cur_pos"
str_tb_lone_cp_can:     .asciz "tbuf: lone cp can_undo==0"
str_tb_lone_cp_u:       .asciz "tbuf: lone cp undo empty"
str_tb_lone_cp_pos:     .asciz "tbuf: lone cp cur_pos"
str_tb_imp_ins:         .asciz "tbuf: implicit cp ins"
str_tb_imp_can:         .asciz "tbuf: implicit cp can_undo"
str_tb_imp_undo:        .asciz "tbuf: implicit cp undo"
str_tb_clr_len:         .asciz "tbuf: clear len==0"
str_tb_clr_free:        .asciz "tbuf: clear free==cap"
str_tb_clr_u:           .asciz "tbuf: clear can_undo==0"
str_tb_clr_r:           .asciz "tbuf: clear can_redo==0"
str_tb_reload:          .asciz "tbuf: reload Hello World"
str_tb_cp77_ins:        .asciz "tbuf: cp77 ins"
str_tb_cp77_u:          .asciz "tbuf: cp77 undo ok"
str_tb_cp77_upos:       .asciz "tbuf: cp77 undo pos==77"
str_tb_ns_ins_err:      .asciz "tbuf: nospc insert err"
str_tb_ns_ins_redo:     .asciz "tbuf: nospc insert keeps redo"
str_tb_ns_doc:          .asciz "tbuf: nospc doc unchanged"
str_tb_big_rd90:        .asciz "tbuf: big read 90B"
str_tb_big_byte:        .asciz "tbuf: big full-doc byte"
str_tb_ovd_load:        .asciz "tbuf: ovdel load 30B"
str_tb_ovd_del:         .asciz "tbuf: ovdel delete 30B"
str_tb_ovd_len0:        .asciz "tbuf: ovdel len==0"
str_tb_ovd_no_undo:     .asciz "tbuf: ovdel can_undo==0"
str_tb_ev_u_nonzero:    .asciz "tbuf: evict undo_cnt>0"
str_tb_ev_u_evicted:    .asciz "tbuf: evict undo_cnt<6"
str_tb_ev_u_len:        .asciz "tbuf: evict len matches"
str_tb_ev_r_ok:         .asciz "tbuf: evict redo ok"
str_tb_load1:           .asciz "tbuf: load_append 1"
str_tb_load2:           .asciz "tbuf: load_append 2"
str_tb_doc_loaded:      .asciz "tbuf: loaded doc"
str_tb_no_undo0:        .asciz "tbuf: can_undo==0 after load"
str_tb_no_redo0:        .asciz "tbuf: can_redo==0 after load"
str_tb_undo_empty:      .asciz "tbuf: undo empty status"
str_tb_undo_empty_pos:  .asciz "tbuf: undo empty cur_pos"
str_tb_b1_ins:          .asciz "tbuf: b1 insert_byte"
str_tb_b2_del:          .asciz "tbuf: b2 delete"
str_tb_b2_ins:          .asciz "tbuf: b2 insert"
str_tb_b3_del:          .asciz "tbuf: b3 delete"
str_tb_b3_ins:          .asciz "tbuf: b3 insert_byte"
str_tb_doc_s3:          .asciz "tbuf: doc s3"
str_tb_u3_ok:           .asciz "tbuf: undo b3 ok"
str_tb_u3_pos:          .asciz "tbuf: undo b3 curspos"
str_tb_doc_u3:          .asciz "tbuf: doc after undo b3"
str_tb_u2_ok:           .asciz "tbuf: undo b2 ok"
str_tb_u2_pos:          .asciz "tbuf: undo b2 curspos"
str_tb_doc_u2:          .asciz "tbuf: doc after undo b2"
str_tb_u1_ok:           .asciz "tbuf: undo b1 ok"
str_tb_u1_pos:          .asciz "tbuf: undo b1 curspos"
str_tb_doc_u1:          .asciz "tbuf: doc after undo b1"
str_tb_u_done:          .asciz "tbuf: can_undo==0"
str_tb_r_avail:         .asciz "tbuf: can_redo==1"
str_tb_r1_ok:           .asciz "tbuf: redo b1 ok"
str_tb_r1_pos:          .asciz "tbuf: redo b1 curspos"
str_tb_doc_r1:          .asciz "tbuf: doc after redo b1"
str_tb_r2_ok:           .asciz "tbuf: redo b2 ok"
str_tb_r2_pos:          .asciz "tbuf: redo b2 curspos"
str_tb_doc_r2:          .asciz "tbuf: doc after redo b2"
str_tb_r3_ok:           .asciz "tbuf: redo b3 ok"
str_tb_r3_pos:          .asciz "tbuf: redo b3 curspos"
str_tb_doc_r3:          .asciz "tbuf: doc after redo b3"
str_tb_r_done:          .asciz "tbuf: can_redo==0"
str_tb_trcp_can:        .asciz "tbuf: trailing cp can_undo"
str_tb_trcp_u:          .asciz "tbuf: trailing cp undo ok"
str_tb_trcp_upos:       .asciz "tbuf: trailing cp undo pos"
str_tb_doc_trcp:        .asciz "tbuf: trailing cp doc"
str_tb_clr_r_pre:       .asciz "tbuf: can_redo==1 pre-edit"
str_tb_clr_r_ins:       .asciz "tbuf: new edit ok"
str_tb_clr_r_post:      .asciz "tbuf: can_redo==0 post-edit"
str_tb_ns_fill:         .asciz "tbuf: nospc fill"
str_tb_ns_u:            .asciz "tbuf: nospc undo"
str_tb_ns_err:          .asciz "tbuf: nospc atomic err"
str_tb_ns_redo_kept:    .asciz "tbuf: nospc keeps redo"
str_tb_big_load:        .asciz "tbuf: big load 90B"
str_tb_big_del:         .asciz "tbuf: big del 80B"
str_tb_big_len10:       .asciz "tbuf: big len==10"
str_tb_big_undo:        .asciz "tbuf: big undo 80B"
str_tb_big_upos:        .asciz "tbuf: big undo pos"
str_tb_big_len90:       .asciz "tbuf: big len==90"
str_tb_big_b5:          .asciz "tbuf: big byte[5]"
str_tb_big_b68:         .asciz "tbuf: big byte[68]"
str_tb_big_b84:         .asciz "tbuf: big byte[84]"
str_tb_big_redo:        .asciz "tbuf: big redo 80B"
str_tb_big_rlen10:      .asciz "tbuf: big redo len==10"
str_tb_ov_ins30:        .asciz "tbuf: oversized ins30"
str_tb_ov_undo_ok:      .asciz "tbuf: oversized undo ok"
str_tb_ov_undo_pos:     .asciz "tbuf: oversized undo pos"
str_tb_ov_len0:         .asciz "tbuf: oversized len==0"
str_tb_ov_no_redo:      .asciz "tbuf: oversized can_redo==0"
str_tb_ev_ins:          .asciz "tbuf: evict push ok"
str_tb_ev_u_ok:         .asciz "tbuf: evict undo ok"
str_tb_ev_u_pos:        .asciz "tbuf: evict undo pos"
str_tb_ev_u_end:        .asciz "tbuf: evict undo end"
str_tb_ev_doc_abc:      .asciz "tbuf: evict doc ABC"
str_tb_ev_redo_cnt:     .asciz "tbuf: evict redo count==3"
str_tb_ev_doc_abcdef:   .asciz "tbuf: evict doc ABCDEF"
str_tb_canary_text:     .asciz "tbuf: text_slab canary"
str_tb_canary_hist:     .asciz "tbuf: hist_slab canary"
str_tb_canary_rd:       .asciz "tbuf: read_buf canary"

/* ============================================================================
 * BSS Buffers
 * ============================================================================ */
.section .bss
    .balign 4
tb_ctx:
    .space  TBUF_SIZE
TEST_GUARDED_BUF tb_text_slab, TB_TEXT_CAP
TEST_GUARDED_BUF tb_hist_slab, TB_HIST_CAP
TEST_GUARDED_BUF tb_read_buf,  TB_TEXT_CAP + 1
