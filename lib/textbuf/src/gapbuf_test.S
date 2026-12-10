/*
 * ============================================================================
 * Oasis32 Text Buffer Library — Layer 1 (`gapbuf`) Tier 1 Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Pure RAM-only unit tests verifying:
 *   - gapbuf_init (NULL / cap=0 / normal) & gapbuf_clear
 *   - gapbuf_len, gapbuf_free, gapbuf_byte_at, gapbuf_read, gapbuf_peek_chunk
 *   - gapbuf_insert_byte, gapbuf_insert, gapbuf_delete (fast & general paths)
 *   - Overlapping left/right gap moves with 1-byte and 0-byte gaps
 *   - Overflow-safe bounds checks & atomic -ENOSPC failure
 *   - 250-step deterministic PRNG fuzz against a flat-array reference oracle
 *   - ILP32 ABI preservation (`TEST_CALL`) and 16-byte buffer canaries
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "gapbuf.h"
#include "test_harness.h"

#define GB_TEST_CAP         64
#define GB_FUZZ_ITERS       250

.section .text

/* ============================================================================
 * Local helper: verify_matches_oracle(a0 = gb, a1 = oracle, a2 = exp_len, a3 = cap)
 *
 * Asserts:
 *   1. gapbuf_len(gb) == exp_len
 *   2. gapbuf_free(gb) == cap - exp_len
 *   3. gapbuf_read(gb, 0, gb_read_buf, GB_TEST_CAP) == exp_len and matches oracle
 *   4. gapbuf_peek_chunk traversal reconstructs oracle byte-for-byte in <= 2
 *      chunks and returns a1 == 0 at EOF
 * ============================================================================ */
verify_matches_oracle:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)

    mv      s0, a0                          /* s0 = gb */
    mv      s1, a1                          /* s1 = oracle */
    mv      s2, a2                          /* s2 = exp_len */
    mv      s4, a3                          /* s4 = cap */

    /* 1. Check len */
    mv      a0, s0
    TEST_CALL gapbuf_len
    TEST_ASSERT_EQ a0, s2, str_gb_oracle_len

    /* 2. Check free == cap - exp_len */
    mv      a0, s0
    TEST_CALL gapbuf_free
    sub     t0, s4, s2
    TEST_ASSERT_EQ a0, t0, str_gb_oracle_free

    /* 3. Check gapbuf_read(0, gb_read_buf, GB_TEST_CAP) */
    mv      a0, s0
    li      a1, 0
    la      a2, gb_read_buf
    li      a3, GB_TEST_CAP
    TEST_CALL gapbuf_read
    TEST_ASSERT_EQ a0, s2, str_gb_oracle_rdlen

    li      t0, 0
    la      t1, gb_read_buf
.Lvo_rd_cmp:
    bgeu    t0, s2, .Lvo_rd_ok
    add     t2, t1, t0
    add     t3, s1, t0
    lbu     t2, 0(t2)
    lbu     t3, 0(t3)
    TEST_ASSERT_EQ t2, t3, str_gb_oracle_rdbyte
    addi    t0, t0, 1
    j       .Lvo_rd_cmp
.Lvo_rd_ok:

    /* 4. Check gapbuf_peek_chunk loop from pos=0 to EOF (at most 2 chunks) */
    li      s3, 0                           /* s3 = pos */
    li      s5, 0                           /* s5 = chunk_count */
.Lvo_pk_loop:
    mv      a0, s0
    mv      a1, s3
    TEST_CALL gapbuf_peek_chunk
    beqz    a0, .Lvo_pk_eof
    addi    s5, s5, 1
    /* a0 = chunk_len > 0, a1 = chunk_ptr */
    li      t0, 0
.Lvo_pk_cmp:
    bgeu    t0, a0, .Lvo_pk_next
    add     t1, a1, t0
    lbu     t1, 0(t1)
    add     t2, s3, t0
    add     t2, s1, t2
    lbu     t2, 0(t2)
    TEST_ASSERT_EQ t1, t2, str_gb_oracle_pkbyte
    addi    t0, t0, 1
    j       .Lvo_pk_cmp
.Lvo_pk_next:
    add     s3, s3, a0
    j       .Lvo_pk_loop

.Lvo_pk_eof:
    TEST_ASSERT_EQ_IMM a1, 0, str_gb_oracle_pkeof_ptr
    TEST_ASSERT_EQ s3, s2, str_gb_oracle_pklen
    li      t0, 3
    sltu    t0, s5, t0                      /* chunk_count <= 2 */
    TEST_ASSERT_EQ_IMM t0, 1, str_gb_oracle_pkchunks

    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret


/* ============================================================================
 * Public Tier 1 Entry Point: test_gapbuf_unit()
 * ============================================================================ */
.global test_gapbuf_unit
.type   test_gapbuf_unit, @function
test_gapbuf_unit:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)

    /* Initialize buffer canaries */
    la      a0, gb_slab
    li      a1, GB_TEST_CAP
    call    test_canary_init
    la      a0, gb_read_buf
    li      a1, GB_TEST_CAP
    call    test_canary_init
    la      a0, gb_oracle
    li      a1, GB_TEST_CAP
    call    test_canary_init

    la      s0, gb_ctx

    /* ------------------------------------------------------------------------
     * 1. gapbuf_init error cases & cap == 0
     * ------------------------------------------------------------------------ */
    li      a0, 0
    la      a1, gb_slab
    li      a2, GB_TEST_CAP
    TEST_CALL gapbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_init_null_gb

    mv      a0, s0
    li      a1, 0
    li      a2, 16
    TEST_CALL gapbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_init_null_mem

    /* cap == 0 with mem == NULL is valid */
    mv      a0, s0
    li      a1, 0
    li      a2, 0
    TEST_CALL gapbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_init_zero_cap

    mv      a0, s0
    TEST_CALL gapbuf_len
    TEST_ASSERT_EQ_IMM a0, 0, str_gb_zero_len

    mv      a0, s0
    TEST_CALL gapbuf_free
    TEST_ASSERT_EQ_IMM a0, 0, str_gb_zero_free

    mv      a0, s0
    li      a1, 0
    li      a2, 'x'
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_gb_zero_ins

    mv      a0, s0
    li      a1, 0
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_zero_ba

    mv      a0, s0
    li      a1, 0
    TEST_CALL gapbuf_peek_chunk
    TEST_ASSERT_EQ_IMM a0, 0, str_gb_zero_pk0
    TEST_ASSERT_EQ_IMM a1, 0, str_gb_zero_pk0_ptr

    mv      a0, s0
    li      a1, 1
    TEST_CALL gapbuf_peek_chunk
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_zero_pk1
    TEST_ASSERT_EQ_IMM a1, 0, str_gb_zero_pk1_ptr

    /* ------------------------------------------------------------------------
     * 2. Basic insert, insert_byte, byte_at, read (split & clamped), peek_chunk
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, gb_slab
    li      a2, GB_TEST_CAP
    TEST_CALL gapbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_init_ok

    /* Insert "Hello" at 0 */
    mv      a0, s0
    li      a1, 0
    la      a2, str_hello
    li      a3, 5
    TEST_CALL gapbuf_insert
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ins_hello

    /* Append " World" at 5 -> "Hello World" */
    mv      a0, s0
    li      a1, 5
    la      a2, str_world
    li      a3, 6
    TEST_CALL gapbuf_insert
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ins_world

    /* Insert ',' at 5 (moves gap left!) -> "Hello, World" */
    mv      a0, s0
    li      a1, 5
    li      a2, ','
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ins_comma

    mv      a0, s0
    la      a1, str_hello_comma_world
    li      a2, 12
    li      a3, GB_TEST_CAP
    call    verify_matches_oracle

    /* byte_at before gap ('H'), at comma (','), after gap ('W', 'd'), OOB */
    mv      a0, s0
    li      a1, 0
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, 'H', str_gb_ba_0

    mv      a0, s0
    li      a1, 5
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, ',', str_gb_ba_5

    mv      a0, s0
    li      a1, 7
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, 'W', str_gb_ba_7

    mv      a0, s0
    li      a1, 11
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, 'd', str_gb_ba_11

    mv      a0, s0
    li      a1, 12
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_ba_oob

    mv      a0, s0
    li      a1, -1
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_ba_max

    /* Split read across gap: pos=3, len=6 -> "lo, Wo" */
    mv      a0, s0
    li      a1, 3
    la      a2, gb_read_buf
    li      a3, 6
    TEST_CALL gapbuf_read
    TEST_ASSERT_EQ_IMM a0, 6, str_gb_rd_split_len

    la      t0, gb_read_buf
    sb      zero, 6(t0)
    la      a0, gb_read_buf
    la      a1, str_lo_wo
    la      a2, str_gb_rd_split_cmp
    call    test_assert_streq

    /* Clamped read past EOF (including 0xFFFFFFFF overflow test) */
    mv      a0, s0
    li      a1, 8
    la      a2, gb_read_buf
    li      a3, -1
    TEST_CALL gapbuf_read
    TEST_ASSERT_EQ_IMM a0, 4, str_gb_rd_clamp_len

    la      t0, gb_read_buf
    sb      zero, 4(t0)
    la      a0, gb_read_buf
    la      a1, str_orld
    la      a2, str_gb_rd_clamp_cmp
    call    test_assert_streq

    /* Read at EOF -> 0; read past EOF -> ERR_INVALID_ARG */
    mv      a0, s0
    li      a1, 12
    la      a2, gb_read_buf
    li      a3, 10
    TEST_CALL gapbuf_read
    TEST_ASSERT_EQ_IMM a0, 0, str_gb_rd_eof

    mv      a0, s0
    li      a1, 13
    la      a2, gb_read_buf
    li      a3, 1
    TEST_CALL gapbuf_read
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_rd_oob

    /* len == 0 / NULL / invalid-arg edge cases */
    mv      a0, s0
    li      a1, 0
    li      a2, 0
    li      a3, 0
    TEST_CALL gapbuf_read
    TEST_ASSERT_EQ_IMM a0, 0, str_gb_rd_len0_null

    mv      a0, s0
    li      a1, 0
    li      a2, 0
    li      a3, 1
    TEST_CALL gapbuf_read
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_rd_null

    mv      a0, s0
    li      a1, 0
    li      a2, 0
    li      a3, 0
    TEST_CALL gapbuf_insert
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ins_len0_null

    mv      a0, s0
    li      a1, 0
    li      a2, 0
    li      a3, 1
    TEST_CALL gapbuf_insert
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_ins_null

    mv      a0, s0
    li      a1, 13
    la      a2, str_hello
    li      a3, 1
    TEST_CALL gapbuf_insert
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_ins_oob

    mv      a0, s0
    li      a1, 13
    li      a2, 'x'
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_ib_oob

    /* 0x00 and 0x80..0xFF binary bytes (catches lb sign-extension in byte_at) */
    mv      a0, s0
    li      a1, 0
    li      a2, 0x00
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_bin_ins0
    mv      a0, s0
    li      a1, 1
    li      a2, 0x80
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_bin_ins80
    mv      a0, s0
    li      a1, 14
    li      a2, 0xFF
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_bin_insff

    mv      a0, s0
    li      a1, 0
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, 0x00, str_gb_bin_ba0
    mv      a0, s0
    li      a1, 1
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, 0x80, str_gb_bin_ba80
    mv      a0, s0
    li      a1, 14
    TEST_CALL gapbuf_byte_at
    TEST_ASSERT_EQ_IMM a0, 0xFF, str_gb_bin_baff

    /* ------------------------------------------------------------------------
     * 3. Overlapping gap moves with 1-byte gap & 0-byte gap + atomic -ENOSPC
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, gb_slab
    li      a2, 8                           /* tiny 8-byte cap */
    TEST_CALL gapbuf_init
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ov_init

    mv      a0, s0
    li      a1, 0
    la      a2, str_abcdefg
    li      a3, 7                           /* leaves 1-byte gap at [7,8) */
    TEST_CALL gapbuf_insert
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ov_ins7

    /* Insert '!' at 0 -> 7-byte high-to-low overlapping shift with gap_len=1 */
    mv      a0, s0
    li      a1, 0
    li      a2, '!'
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ov_ins_bang

    mv      a0, s0
    la      a1, str_bang_abcdefg
    li      a2, 8
    li      a3, 8
    call    verify_matches_oracle

    /* Buffer is now full (gap_len == 0): insert_byte and insert must fail atomically */
    mv      a0, s0
    li      a1, 4
    li      a2, 'X'
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_gb_full_ib

    mv      a0, s0
    li      a1, 0
    la      a2, str_hello
    li      a3, 1
    TEST_CALL gapbuf_insert
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_gb_full_ins

    /* Delete 'G' at 7 (0-byte gap move right, then delete) -> "!ABCDEF" */
    mv      a0, s0
    li      a1, 7
    li      a2, 1
    TEST_CALL gapbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ov_del7

    /* Insert 'Z' at 7 -> 1-byte gap already at 7; move gap to 0 first by deleting '!' */
    mv      a0, s0
    li      a1, 0
    li      a2, 1
    TEST_CALL gapbuf_delete                 /* gap now at 0, len=6 ("ABCDEF"), gap_len=2 */
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ov_del0

    /* Insert '!' at 0 -> gap at 1, gap_len=1 ("!ABCDEF") */
    mv      a0, s0
    li      a1, 0
    li      a2, '!'
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ov_ins0

    /* Insert 'Z' at 7 -> 6-byte low-to-high overlapping shift with gap_len=1 */
    mv      a0, s0
    li      a1, 7
    li      a2, 'Z'
    TEST_CALL gapbuf_insert_byte
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_ov_ins_z

    mv      a0, s0
    la      a1, str_bang_abcdefz
    li      a2, 8
    li      a3, 8
    call    verify_matches_oracle

    /* ------------------------------------------------------------------------
     * 4. Delete fast paths (Delete & Backspace), strict bounds, clear
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, gb_slab
    li      a2, GB_TEST_CAP
    TEST_CALL gapbuf_init

    mv      a0, s0
    li      a1, 0
    la      a2, str_hello_comma_world
    li      a3, 12                          /* "Hello, World", gap at 12 */
    TEST_CALL gapbuf_insert

    /* Backspace fast path: delete 2 bytes ending at gap (10..12 -> "Hello, Wor") */
    mv      a0, s0
    li      a1, 10
    li      a2, 2
    TEST_CALL gapbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_del_bs

    /* Move gap to 5 via general delete of ", " (5..7 -> "HelloWor") */
    mv      a0, s0
    li      a1, 5
    li      a2, 2
    TEST_CALL gapbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_del_mid

    /* Forward delete fast path at gap (pos=5, len=3 -> "Hello") */
    mv      a0, s0
    li      a1, 5
    li      a2, 3
    TEST_CALL gapbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_del_fwd

    mv      a0, s0
    la      a1, str_hello
    li      a2, 5
    li      a3, GB_TEST_CAP
    call    verify_matches_oracle

    /* Strict delete bounds & 32-bit wrap safety */
    mv      a0, s0
    li      a1, 5
    li      a2, 1
    TEST_CALL gapbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_del_oob1

    mv      a0, s0
    li      a1, 2
    li      a2, -1
    TEST_CALL gapbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_gb_del_wrap

    mv      a0, s0
    li      a1, 5
    li      a2, 0
    TEST_CALL gapbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_del_zero

    /* Clear resets len to 0 and free to cap */
    mv      a0, s0
    TEST_CALL gapbuf_clear
    mv      a0, s0
    TEST_CALL gapbuf_len
    TEST_ASSERT_EQ_IMM a0, 0, str_gb_clr_len
    mv      a0, s0
    TEST_CALL gapbuf_free
    TEST_ASSERT_EQ_IMM a0, GB_TEST_CAP, str_gb_clr_free

    /* ------------------------------------------------------------------------
     * 5. 250-step deterministic PRNG fuzz against flat-array oracle
     *    s0 = gb_ctx, s1 = gb_oracle, s2 = oracle_len, s3 = prng_state,
     *    s4 = iter_count, s5 = scratch
     * ------------------------------------------------------------------------ */
    la      s1, gb_oracle
    li      s2, 0                           /* oracle_len = 0 */
    li      s3, 0x13579BDF                  /* xorshift32 seed */
    li      s4, GB_FUZZ_ITERS

.Lfuzz_loop:
    /* xorshift32: x ^= x << 13; x ^= x >> 17; x ^= x << 5 */
    slli    t0, s3, 13
    xor     s3, s3, t0
    srli    t0, s3, 17
    xor     s3, s3, t0
    slli    t0, s3, 5
    xor     s3, s3, t0

    /* op = s3 & 3: 0 -> insert_byte, 1 -> insert_bulk, 2/3 -> delete */
    andi    t0, s3, 3
    beqz    t0, .Lfuzz_ins_byte
    li      t1, 1
    beq     t0, t1, .Lfuzz_ins_bulk
    j       .Lfuzz_delete

.Lfuzz_ins_byte:
    /* pos = (s3 >> 8) % (oracle_len + 1) */
    srli    t0, s3, 8
    addi    t1, s2, 1
    remu    s5, t0, t1                      /* s5 = pos */
    srli    t2, s3, 24
    andi    t2, t2, 0x3F
    addi    t2, t2, 0x21                    /* printable ASCII byte */

    mv      a0, s0
    mv      a1, s5
    mv      a2, t2
    TEST_CALL gapbuf_insert_byte

    li      t3, GB_TEST_CAP
    bltu    s2, t3, .Lfuzz_ib_expect_ok
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_gb_fz_ib_nospc
    j       .Lfuzz_verify

.Lfuzz_ib_expect_ok:
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_fz_ib_ok
    /* Mirror in oracle: shift [pos, oracle_len) right by 1 */
    mv      t0, s2
.Lfuzz_ib_shift:
    bleu    t0, s5, .Lfuzz_ib_store
    addi    t0, t0, -1
    add     t1, s1, t0
    lbu     t3, 0(t1)
    sb      t3, 1(t1)
    j       .Lfuzz_ib_shift
.Lfuzz_ib_store:
    srli    t2, s3, 24
    andi    t2, t2, 0x3F
    addi    t2, t2, 0x21
    add     t1, s1, s5
    sb      t2, 0(t1)
    addi    s2, s2, 1
    j       .Lfuzz_verify

.Lfuzz_ins_bulk:
    /* pos = (s3 >> 8) % (oracle_len + 1), n = ((s3 >> 16) & 7) + 1 (1..8) */
    srli    t0, s3, 8
    addi    t1, s2, 1
    remu    s5, t0, t1                      /* s5 = pos */
    srli    t2, s3, 16
    andi    t2, t2, 7
    addi    t2, t2, 1                       /* t2 = n (1..8) */

    /* Fill gb_tmp_src[0..n) with deterministic bytes */
    la      t3, gb_tmp_src
    li      t4, 0
.Lfuzz_fill:
    add     t5, s3, t4
    andi    t5, t5, 0x3F
    addi    t5, t5, 0x21
    add     t6, t3, t4
    sb      t5, 0(t6)
    addi    t4, t4, 1
    bltu    t4, t2, .Lfuzz_fill

    /* Save n in t4? TEST_CALL clobbers t0-t6, so stash n on stack or recompute */
    mv      a0, s0
    mv      a1, s5
    la      a2, gb_tmp_src
    mv      a3, t2
    TEST_CALL gapbuf_insert

    /* Recompute n = ((s3 >> 16) & 7) + 1 */
    srli    t2, s3, 16
    andi    t2, t2, 7
    addi    t2, t2, 1

    add     t3, s2, t2
    li      t4, GB_TEST_CAP
    bleu    t3, t4, .Lfuzz_bulk_expect_ok
    TEST_ASSERT_EQ_IMM a0, TBUF_ERR_NO_SPACE, str_gb_fz_bulk_nospc
    j       .Lfuzz_verify

.Lfuzz_bulk_expect_ok:
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_fz_bulk_ok
    /* Shift oracle [pos, oracle_len) right by n (high-to-low) */
    mv      t0, s2
.Lfuzz_bulk_shift:
    bleu    t0, s5, .Lfuzz_bulk_copy
    addi    t0, t0, -1
    add     t1, s1, t0
    lbu     t3, 0(t1)
    add     t4, t1, t2
    sb      t3, 0(t4)
    j       .Lfuzz_bulk_shift
.Lfuzz_bulk_copy:
    la      t3, gb_tmp_src
    li      t4, 0
.Lfuzz_bulk_cp_loop:
    add     t5, t3, t4
    lbu     t5, 0(t5)
    add     t6, s5, t4
    add     t6, s1, t6
    sb      t5, 0(t6)
    addi    t4, t4, 1
    bltu    t4, t2, .Lfuzz_bulk_cp_loop
    add     s2, s2, t2
    j       .Lfuzz_verify

.Lfuzz_delete:
    beqz    s2, .Lfuzz_verify
    /* pos = (s3 >> 8) % oracle_len, max_del = oracle_len - pos,
     * n = ((s3 >> 16) % max_del) + 1 clamped to 8 */
    srli    t0, s3, 8
    remu    s5, t0, s2                      /* s5 = pos */
    sub     t1, s2, s5                      /* max_del >= 1 */
    srli    t2, s3, 16
    andi    t2, t2, 7
    addi    t2, t2, 1                       /* 1..8 */
    bleu    t2, t1, .Lfuzz_del_call
    mv      t2, t1
.Lfuzz_del_call:
    mv      a0, s0
    mv      a1, s5
    mv      a2, t2
    TEST_CALL gapbuf_delete
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_gb_fz_del_ok

    /* Recompute n */
    sub     t1, s2, s5
    srli    t2, s3, 16
    andi    t2, t2, 7
    addi    t2, t2, 1
    bleu    t2, t1, .Lfuzz_del_shift_init
    mv      t2, t1
.Lfuzz_del_shift_init:
    /* Shift oracle [pos + n, oracle_len) left by n */
    mv      t0, s5
    sub     t3, s2, t2                      /* new_len */
.Lfuzz_del_shift:
    bgeu    t0, t3, .Lfuzz_del_done
    add     t4, t0, t2
    add     t4, s1, t4
    lbu     t4, 0(t4)
    add     t5, s1, t0
    sb      t4, 0(t5)
    addi    t0, t0, 1
    j       .Lfuzz_del_shift
.Lfuzz_del_done:
    mv      s2, t3

.Lfuzz_verify:
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    li      a3, GB_TEST_CAP
    call    verify_matches_oracle

    addi    s4, s4, -1
    bnez    s4, .Lfuzz_loop

    /* ------------------------------------------------------------------------
     * 6. Verify all buffer canaries intact
     * ------------------------------------------------------------------------ */
    la      a0, gb_slab
    li      a1, GB_TEST_CAP
    la      a2, str_gb_canary_slab
    call    test_canary_check

    la      a0, gb_read_buf
    li      a1, GB_TEST_CAP
    la      a2, str_gb_canary_rd
    call    test_canary_check

    la      a0, gb_oracle
    li      a1, GB_TEST_CAP
    la      a2, str_gb_canary_oracle
    call    test_canary_check

    la      a0, str_gb_pass
    call    test_pass

    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size   test_gapbuf_unit, . - test_gapbuf_unit


/* ============================================================================
 * Test Strings & Fixtures
 * ============================================================================ */
.section .rodata
str_gb_pass:            .asciz "Tier 1 (textbuf/gapbuf): init, read, peek, insert, delete, 250-step fuzz"
str_hello:              .ascii "Hello"
str_world:              .ascii " World"
str_hello_comma_world:  .ascii "Hello, World"
str_lo_wo:              .asciz "lo, Wo"
str_orld:               .asciz "orld"
str_abcdefg:            .ascii "ABCDEFG"
str_bang_abcdefg:       .ascii "!ABCDEFG"
str_bang_abcdefz:       .ascii "!ABCDEFZ"

str_gb_init_null_gb:    .asciz "gapbuf: init(NULL gb)"
str_gb_init_null_mem:   .asciz "gapbuf: init(NULL mem, cap>0)"
str_gb_init_zero_cap:   .asciz "gapbuf: init(cap=0)"
str_gb_zero_len:        .asciz "gapbuf: cap=0 len"
str_gb_zero_free:       .asciz "gapbuf: cap=0 free"
str_gb_zero_ins:        .asciz "gapbuf: cap=0 insert_byte"
str_gb_zero_ba:         .asciz "gapbuf: cap=0 byte_at"
str_gb_zero_pk0:        .asciz "gapbuf: cap=0 peek_chunk(0)"
str_gb_zero_pk0_ptr:    .asciz "gapbuf: cap=0 peek_chunk(0) ptr"
str_gb_zero_pk1:        .asciz "gapbuf: cap=0 peek_chunk(1)"
str_gb_zero_pk1_ptr:    .asciz "gapbuf: cap=0 peek_chunk(1) ptr"
str_gb_rd_len0_null:    .asciz "gapbuf: read len=0 NULL"
str_gb_rd_null:         .asciz "gapbuf: read NULL dst"
str_gb_ins_len0_null:   .asciz "gapbuf: insert len=0 NULL"
str_gb_ins_null:        .asciz "gapbuf: insert NULL src"
str_gb_ins_oob:         .asciz "gapbuf: insert pos oob"
str_gb_ib_oob:          .asciz "gapbuf: insert_byte pos oob"
str_gb_bin_ins0:        .asciz "gapbuf: ins 0x00"
str_gb_bin_ins80:       .asciz "gapbuf: ins 0x80"
str_gb_bin_insff:       .asciz "gapbuf: ins 0xFF"
str_gb_bin_ba0:         .asciz "gapbuf: byte_at 0x00"
str_gb_bin_ba80:        .asciz "gapbuf: byte_at 0x80"
str_gb_bin_baff:        .asciz "gapbuf: byte_at 0xFF"
str_gb_oracle_pkeof_ptr:.asciz "gapbuf: oracle peek_chunk EOF ptr"
str_gb_oracle_pkchunks: .asciz "gapbuf: oracle peek_chunk <=2 chunks"
str_gb_init_ok:         .asciz "gapbuf: init ok"
str_gb_ins_hello:       .asciz "gapbuf: insert Hello"
str_gb_ins_world:       .asciz "gapbuf: insert World"
str_gb_ins_comma:       .asciz "gapbuf: insert_byte comma"
str_gb_ba_0:            .asciz "gapbuf: byte_at(0)"
str_gb_ba_5:            .asciz "gapbuf: byte_at(5)"
str_gb_ba_7:            .asciz "gapbuf: byte_at(7)"
str_gb_ba_11:           .asciz "gapbuf: byte_at(11)"
str_gb_ba_oob:          .asciz "gapbuf: byte_at(oob)"
str_gb_ba_max:          .asciz "gapbuf: byte_at(0xFFFFFFFF)"
str_gb_rd_split_len:    .asciz "gapbuf: split read len"
str_gb_rd_split_cmp:    .asciz "gapbuf: split read data"
str_gb_rd_clamp_len:    .asciz "gapbuf: clamped read len"
str_gb_rd_clamp_cmp:    .asciz "gapbuf: clamped read data"
str_gb_rd_eof:          .asciz "gapbuf: read at EOF"
str_gb_rd_oob:          .asciz "gapbuf: read past EOF"
str_gb_ov_init:         .asciz "gapbuf: overlap init"
str_gb_ov_ins7:         .asciz "gapbuf: overlap ins7"
str_gb_ov_ins_bang:     .asciz "gapbuf: overlap left shift (gap=1)"
str_gb_full_ib:         .asciz "gapbuf: full insert_byte -ENOSPC"
str_gb_full_ins:        .asciz "gapbuf: full insert -ENOSPC"
str_gb_ov_del7:         .asciz "gapbuf: overlap del7 (gap=0)"
str_gb_ov_del0:         .asciz "gapbuf: overlap del0"
str_gb_ov_ins0:         .asciz "gapbuf: overlap ins0"
str_gb_ov_ins_z:        .asciz "gapbuf: overlap right shift (gap=1)"
str_gb_del_bs:          .asciz "gapbuf: delete backspace fast path"
str_gb_del_mid:         .asciz "gapbuf: delete mid general path"
str_gb_del_fwd:         .asciz "gapbuf: delete forward fast path"
str_gb_del_oob1:        .asciz "gapbuf: delete past EOF"
str_gb_del_wrap:        .asciz "gapbuf: delete len=0xFFFFFFFF wrap"
str_gb_del_zero:        .asciz "gapbuf: delete len=0"
str_gb_clr_len:         .asciz "gapbuf: clear len"
str_gb_clr_free:        .asciz "gapbuf: clear free"
str_gb_fz_ib_nospc:     .asciz "gapbuf: fuzz ib -ENOSPC"
str_gb_fz_ib_ok:        .asciz "gapbuf: fuzz ib ok"
str_gb_fz_bulk_nospc:   .asciz "gapbuf: fuzz bulk -ENOSPC"
str_gb_fz_bulk_ok:      .asciz "gapbuf: fuzz bulk ok"
str_gb_fz_del_ok:       .asciz "gapbuf: fuzz del ok"
str_gb_oracle_len:      .asciz "gapbuf: oracle len mismatch"
str_gb_oracle_free:     .asciz "gapbuf: oracle free mismatch"
str_gb_oracle_rdlen:    .asciz "gapbuf: oracle read len mismatch"
str_gb_oracle_rdbyte:   .asciz "gapbuf: oracle read byte mismatch"
str_gb_oracle_pkbyte:   .asciz "gapbuf: oracle peek_chunk byte mismatch"
str_gb_oracle_pklen:    .asciz "gapbuf: oracle peek_chunk total len"
str_gb_canary_slab:     .asciz "gapbuf: slab canary"
str_gb_canary_rd:       .asciz "gapbuf: read_buf canary"
str_gb_canary_oracle:   .asciz "gapbuf: oracle canary"

/* ============================================================================
 * BSS Buffers
 * ============================================================================ */
.section .bss
    .balign 4
gb_ctx:
    .space  GAPBUF_SIZE
gb_tmp_src:
    .space  16
TEST_GUARDED_BUF gb_slab,     GB_TEST_CAP
TEST_GUARDED_BUF gb_read_buf, GB_TEST_CAP
TEST_GUARDED_BUF gb_oracle,   GB_TEST_CAP
