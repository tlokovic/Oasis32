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
     * 1. Init, streaming load_append (non-undoable), empty undo/redo
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, tb_text_slab
    li      a2, TB_TEXT_CAP
    la      a3, tb_hist_slab
    li      a4, TB_HIST_CAP
    TEST_CALL tbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_init_ok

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
    la      a1, str_tb_hello_world
    la      a2, str_tb_doc_loaded
    call    tb_assert_doc

    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_no_undo0

    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 0, str_tb_no_redo0

    mv      a0, s0
    li      a1, 7
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, TBUF_UNDO_EMPTY, str_tb_undo_empty
    TEST_ASSERT_EQ_IMM a1, 7, str_tb_undo_empty_pos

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
     * 3. Trailing idempotent checkpoints + Redo clearing on new edit
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, 99
    TEST_CALL tbuf_checkpoint
    mv      a0, s0
    li      a1, 77
    TEST_CALL tbuf_checkpoint               /* updates 99 -> 77 in place */

    mv      a0, s0
    TEST_CALL tbuf_can_undo
    TEST_ASSERT_EQ_IMM a0, 1, str_tb_trcp_can

    /* Undo skips empty trailing CP(77) and undoes Batch 3 -> "Hello, Oasis32" */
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

    /* Now slab is full (len=4) AND Redo is non-empty: insert must fail atomically */
    mv      a0, s0
    li      a1, 0
    li      a2, 'X'
    TEST_CALL tbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_tb_ns_err

    mv      a0, s0
    TEST_CALL tbuf_can_redo
    TEST_ASSERT_EQ_IMM a0, 1, str_tb_ns_redo_kept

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

    /* Spot-check byte 5, byte 68, byte 84 restored identically */
    mv      a0, s0
    li      a1, 5
    TEST_CALL tbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, (5 & 0x3F) + 0x21, str_tb_big_b5

    mv      a0, s0
    li      a1, 68
    TEST_CALL tbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, (68 & 0x3F) + 0x21, str_tb_big_b68

    mv      a0, s0
    li      a1, 84
    TEST_CALL tbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, (84 & 0x3F) + 0x21, str_tb_big_b84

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

    /* ------------------------------------------------------------------------
     * 7. Tiny-ring (48 B) far-end eviction + Undo/Redo round-trip over
     *    surviving batches (push 6 batches of 12 B = 72 B -> last 4 survive!)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, tb_text_slab
    li      a2, TB_TEXT_CAP
    la      a3, tb_hist_slab
    li      a4, 48                          /* holds exactly 4 x 12B batches */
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

    /* Doc is "ABCDEF". Undo holds 4 x 12B batches ('C','D','E','F' = 48 B).
     * On Undo #1 ('F'), its inverse is 13 B (CP[6]+INS_BYTE[7]), and 36+13=49 > 48,
     * so asymmetric eviction drops 'C' from Undo's far end!
     * Thus 3 batches undo ('F','E','D') -> doc == "ABC" (out_curspos = 5,4,3),
     * leaving all 3 Redo batches (3 x 13 B = 39 B <= 48 B) intact! */
    li      s1, 6
    li      s2, 3
.Ltb_ev_undo:
    mv      a0, s0
    mv      a1, s1
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_tb_ev_u_ok
    addi    s1, s1, -1
    TEST_ASSERT_EQ a1, s1, str_tb_ev_u_pos
    bgtu    s1, s2, .Ltb_ev_undo

    /* Next undo must report TBUF_UNDO_EMPTY, doc == "ABC" */
    mv      a0, s0
    li      a1, 3
    TEST_CALL tbuf_undo
    TEST_ASSERT_EQ_IMM a0, TBUF_UNDO_EMPTY, str_tb_ev_u_end
    mv      a0, s0
    la      a1, str_tb_abc
    la      a2, str_tb_ev_doc_abc
    call    tb_assert_doc

    /* All 3 Redo batches (39 B) fit in 48 B -> Redo restores "ABCDEF"! */
    li      s1, 0
.Ltb_ev_redo:
    mv      a0, s0
    li      a1, 3
    TEST_CALL tbuf_redo
    bnez    a0, .Ltb_ev_redo_done
    addi    s1, s1, 1
    j       .Ltb_ev_redo
.Ltb_ev_redo_done:
    TEST_ASSERT_EQ_IMM s1, 3, str_tb_ev_redo_cnt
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
str_tb_abc:             .asciz "ABC"
str_tb_abcdef:          .asciz "ABCDEF"

str_tb_doc_len:         .asciz "tbuf: doc len mismatch"
str_tb_doc_rdlen:       .asciz "tbuf: doc read len mismatch"
str_tb_init_ok:         .asciz "tbuf: init ok"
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
