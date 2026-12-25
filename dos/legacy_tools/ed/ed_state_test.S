/*
 * ============================================================================
 * Oasis32 `ed` LRU View-State Cache (`ed_state`) — Tier 1 RAM-Only Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production binaries).
 * Tests all exported `ed_state_*` functions via `TEST_CALL` (ILP32 `sp` +
 * `s0`-`s11` enforcement) and `TEST_GUARDED_BUF` canaries.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "path.h"
#include "ed_state.h"
#include "test_harness.h"

.section .text

.global test_ed_state_unit
.type   test_ed_state_unit, @function
test_ed_state_unit:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    la      s0, es_ut_table

    /* Initialize guard canaries around table */
    mv      a0, s0
    li      a1, ED_STATE_TABLE_SIZE
    call    test_canary_init

    /* ------------------------------------------------------------------------
     * 1. ed_state_init, serialized_size, and validate on empty table
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    TEST_CALL ed_state_init

    lw      t0, ED_STATE_HDR_OFF_MAGIC(s0)
    li      t1, ED_STATE_MAGIC
    TEST_ASSERT_EQ t0, t1, str_es_init_magic
    lw      t0, ED_STATE_HDR_OFF_VERSION(s0)
    TEST_ASSERT_EQ_IMM t0, ED_STATE_VERSION, str_es_init_ver
    lw      t0, ED_STATE_HDR_OFF_COUNT(s0)
    TEST_ASSERT_EQ_IMM t0, 0, str_es_init_cnt

    mv      a0, s0
    TEST_CALL ed_state_serialized_size
    TEST_ASSERT_EQ_IMM a0, ED_STATE_HDR_SIZE, str_es_sz_empty

    mv      a0, s0
    li      a1, ED_STATE_HDR_SIZE
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_val_empty

    /* ------------------------------------------------------------------------
     * 2. ed_state_validate negative / corruption cases
     * ------------------------------------------------------------------------ */
    li      a0, 0
    li      a1, ED_STATE_HDR_SIZE
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_val_null

    mv      a0, s0
    li      a1, ED_STATE_HDR_SIZE - 1
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_val_short_hdr

    mv      a0, s0
    li      a1, ED_STATE_HDR_SIZE + 4
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_val_extra_bytes

    /* Bad magic */
    li      t0, 0x12345678
    sw      t0, ED_STATE_HDR_OFF_MAGIC(s0)
    mv      a0, s0
    li      a1, ED_STATE_HDR_SIZE
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_val_bad_magic

    /* Bad version */
    mv      a0, s0
    TEST_CALL ed_state_init
    li      t0, 2
    sw      t0, ED_STATE_HDR_OFF_VERSION(s0)
    mv      a0, s0
    li      a1, ED_STATE_HDR_SIZE
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_val_bad_ver

    /* Count > ED_STATE_MAX_ENTRIES */
    mv      a0, s0
    TEST_CALL ed_state_init
    li      t0, ED_STATE_MAX_ENTRIES + 1
    sw      t0, ED_STATE_HDR_OFF_COUNT(s0)
    mv      a0, s0
    li      a1, ED_STATE_HDR_SIZE + ((ED_STATE_MAX_ENTRIES + 1) * ED_STATE_ENTRY_SIZE)
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_val_bad_cnt

    /* Re-init clean table */
    mv      a0, s0
    TEST_CALL ed_state_init

    /* ------------------------------------------------------------------------
     * 3. ed_state_get misses & invalid args
     * ------------------------------------------------------------------------ */
    li      a0, 0
    la      a1, str_es_pa
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 0, str_es_get_null_tbl

    mv      a0, s0
    li      a1, 0
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 0, str_es_get_null_path

    mv      a0, s0
    la      a1, str_es_empty
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 0, str_es_get_empty_path

    mv      a0, s0
    la      a1, str_es_pa
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 0, str_es_get_miss

    /* ------------------------------------------------------------------------
     * 4. ed_state_put invalid args & basic MRU ordering
     * ------------------------------------------------------------------------ */
    li      a0, 0
    la      a1, str_es_pa
    li      a2, 10
    li      a3, 0
    li      a4, 0
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_put_null_tbl

    mv      a0, s0
    li      a1, 0
    li      a2, 10
    li      a3, 0
    li      a4, 0
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_put_null_path

    mv      a0, s0
    la      a1, str_es_empty
    li      a2, 10
    li      a3, 0
    li      a4, 0
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_put_empty_path

    /* Build 256-char (too long) path in es_ut_long_path */
    la      t0, es_ut_long_path
    li      t1, 'x'
    li      t2, 0
    li      t3, PATH_BUF_SIZE
1:
    bgeu    t2, t3, 2f
    sb      t1, 0(t0)
    addi    t0, t0, 1
    addi    t2, t2, 1
    j       1b
2:
    sb      zero, 0(t0)

    mv      a0, s0
    la      a1, es_ut_long_path
    li      a2, 1
    li      a3, 2
    li      a4, 3
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_put_too_long

    /* Insert A, B, C -> order should be [C, B, A] */
    mv      a0, s0
    la      a1, str_es_pa
    li      a2, 111
    li      a3, 100
    li      a4, 4
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_put_a

    mv      a0, s0
    la      a1, str_es_pb
    li      a2, 222
    li      a3, 200
    li      a4, 8
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_put_b

    mv      a0, s0
    la      a1, str_es_pc
    li      a2, 333
    li      a3, 300
    li      a4, 12
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_put_c

    lw      t0, ED_STATE_HDR_OFF_COUNT(s0)
    TEST_ASSERT_EQ_IMM t0, 3, str_es_cnt_3

    mv      a0, s0
    TEST_CALL ed_state_serialized_size
    li      t1, ED_STATE_HDR_SIZE + (3 * ED_STATE_ENTRY_SIZE)
    TEST_ASSERT_EQ a0, t1, str_es_sz_3

    mv      a1, a0
    mv      a0, s0
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_val_3

    /* Verify lookup for A, B, C */
    mv      a0, s0
    la      a1, str_es_pa
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 1, str_es_get_a_hit
    TEST_ASSERT_EQ_IMM a1, 111, str_es_get_a_cur
    TEST_ASSERT_EQ_IMM a2, 100, str_es_get_a_top
    TEST_ASSERT_EQ_IMM a3, 4, str_es_get_a_vcol

    mv      a0, s0
    la      a1, str_es_pb
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 1, str_es_get_b_hit
    TEST_ASSERT_EQ_IMM a1, 222, str_es_get_b_cur
    TEST_ASSERT_EQ_IMM a2, 200, str_es_get_b_top
    TEST_ASSERT_EQ_IMM a3, 8, str_es_get_b_vcol

    /* ------------------------------------------------------------------------
     * 5. Upsert existing entry moves it to MRU (index 0) without duplicating
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    la      a1, str_es_pa
    li      a2, 999
    li      a3, 900
    li      a4, 15
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_upd_a

    lw      t0, ED_STATE_HDR_OFF_COUNT(s0)
    TEST_ASSERT_EQ_IMM t0, 3, str_es_upd_cnt_3

    /* Entry 0 should now have cur_pos == 999 (A) */
    lw      t0, (ED_STATE_OFF_ENTRIES + ED_STATE_ENT_OFF_CUR_POS)(s0)
    TEST_ASSERT_EQ_IMM t0, 999, str_es_upd_mru

    /* Update index 0 in place */
    mv      a0, s0
    la      a1, str_es_pa
    li      a2, 777
    li      a3, 700
    li      a4, 1
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_upd_mru_ok
    lw      t0, ED_STATE_HDR_OFF_COUNT(s0)
    TEST_ASSERT_EQ_IMM t0, 3, str_es_upd_mru_cnt
    mv      a0, s0
    la      a1, str_es_pa
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 1, str_es_upd_mru_hit
    TEST_ASSERT_EQ_IMM a1, 777, str_es_upd_mru_cur
    TEST_ASSERT_EQ_IMM a2, 700, str_es_upd_mru_top
    TEST_ASSERT_EQ_IMM a3, 1, str_es_upd_mru_vcol

    /* ------------------------------------------------------------------------
     * 6. Corrupt entry path validation (empty path & missing NUL terminator)
     * ------------------------------------------------------------------------ */
    /* Corrupt entry 0 path[0] = 0 */
    sb      zero, (ED_STATE_OFF_ENTRIES + ED_STATE_ENT_OFF_PATH)(s0)
    mv      a0, s0
    li      a1, ED_STATE_HDR_SIZE + (3 * ED_STATE_ENTRY_SIZE)
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_val_empty_path

    /* Fill entry 0 path[0..255] with 'z' (no NUL) */
    addi    t0, s0, ED_STATE_OFF_ENTRIES + ED_STATE_ENT_OFF_PATH
    li      t1, 'z'
    li      t2, 0
    li      t3, PATH_BUF_SIZE
3:
    bgeu    t2, t3, 4f
    sb      t1, 0(t0)
    addi    t0, t0, 1
    addi    t2, t2, 1
    j       3b
4:
    mv      a0, s0
    li      a1, ED_STATE_HDR_SIZE + (3 * ED_STATE_ENTRY_SIZE)
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_es_val_no_nul

    /* ------------------------------------------------------------------------
     * 7. Exact-fit PATH_MAX (255-byte) path
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    TEST_CALL ed_state_init

    la      t0, es_ut_long_path
    sb      zero, PATH_MAX(t0)                  /* truncate to exactly 255 bytes */

    mv      a0, s0
    la      a1, es_ut_long_path
    li      a2, 42
    li      a3, 40
    li      a4, 2
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_put_max_path

    mv      a0, s0
    li      a1, ED_STATE_HDR_SIZE + ED_STATE_ENTRY_SIZE
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_val_max_path

    mv      a0, s0
    la      a1, es_ut_long_path
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 1, str_es_get_max_hit
    TEST_ASSERT_EQ_IMM a1, 42, str_es_get_max_cur

    /* ------------------------------------------------------------------------
     * 8. Full-table (16 entries) LRU eviction & LRU-to-MRU promotion
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    TEST_CALL ed_state_init

    /* Insert 16 distinct paths "/f00" .. "/f15" with cur_pos = i * 10 */
    li      s1, 0
.Les_fill_loop:
    li      t0, ED_STATE_MAX_ENTRIES
    bgeu    s1, t0, .Les_fill_done

    la      a0, es_ut_dyn_path
    mv      a1, s1
    call    _es_ut_make_path

    mv      a0, s0
    la      a1, es_ut_dyn_path
    li      t0, 10
    mul     a2, s1, t0                          /* cur_pos = i * 10 */
    mv      a3, s1                              /* top_pos = i */
    li      a4, 3                               /* view_col = 3 */
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_fill_put

    addi    s1, s1, 1
    j       .Les_fill_loop

.Les_fill_done:
    lw      t0, ED_STATE_HDR_OFF_COUNT(s0)
    TEST_ASSERT_EQ_IMM t0, ED_STATE_MAX_ENTRIES, str_es_full_cnt

    mv      a0, s0
    TEST_CALL ed_state_serialized_size
    li      t1, ED_STATE_TABLE_SIZE
    TEST_ASSERT_EQ a0, t1, str_es_full_sz

    mv      a0, s0
    li      a1, ED_STATE_TABLE_SIZE
    TEST_CALL ed_state_validate
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_full_val

    /* Insert 17th entry ("/f16") -> evicts "/f00", keeps "/f01" */
    la      a0, es_ut_dyn_path
    li      a1, 16
    call    _es_ut_make_path
    mv      a0, s0
    la      a1, es_ut_dyn_path
    li      a2, 160
    li      a3, 16
    li      a4, 7
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_evict_put

    lw      t0, ED_STATE_HDR_OFF_COUNT(s0)
    TEST_ASSERT_EQ_IMM t0, ED_STATE_MAX_ENTRIES, str_es_evict_cnt

    /* "/f00" must be evicted */
    la      a0, es_ut_dyn_path
    li      a1, 0
    call    _es_ut_make_path
    mv      a0, s0
    la      a1, es_ut_dyn_path
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 0, str_es_evicted_0

    /* "/f01" is now LRU (index 15): promote it to MRU via put */
    la      a0, es_ut_dyn_path
    li      a1, 1
    call    _es_ut_make_path
    mv      a0, s0
    la      a1, es_ut_dyn_path
    li      a2, 1111
    li      a3, 1100
    li      a4, 5
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_promo_put

    /* Now insert "/f17" -> should evict "/f02", while "/f01" survives! */
    la      a0, es_ut_dyn_path
    li      a1, 17
    call    _es_ut_make_path
    mv      a0, s0
    la      a1, es_ut_dyn_path
    li      a2, 170
    li      a3, 17
    li      a4, 0
    TEST_CALL ed_state_put
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_es_evict2_put

    la      a0, es_ut_dyn_path
    li      a1, 2
    call    _es_ut_make_path
    mv      a0, s0
    la      a1, es_ut_dyn_path
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 0, str_es_evicted_2

    la      a0, es_ut_dyn_path
    li      a1, 1
    call    _es_ut_make_path
    mv      a0, s0
    la      a1, es_ut_dyn_path
    TEST_CALL ed_state_get
    TEST_ASSERT_EQ_IMM a0, 1, str_es_promo_kept
    TEST_ASSERT_EQ_IMM a1, 1111, str_es_promo_cur

    /* Verify guard canaries around the entire table */
    mv      a0, s0
    li      a1, ED_STATE_TABLE_SIZE
    la      a2, str_es_canary
    call    test_canary_check

    la      a0, str_es_pass
    call    test_pass

    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size test_ed_state_unit, . - test_ed_state_unit


/* Helper: formats "/fNN\0" (00..99) into a0 for a1=N */
.type _es_ut_make_path, @function
_es_ut_make_path:
    li      t0, '/'
    sb      t0, 0(a0)
    li      t0, 'f'
    sb      t0, 1(a0)
    li      t1, 10
    divu    t2, a1, t1
    remu    t3, a1, t1
    addi    t2, t2, '0'
    addi    t3, t3, '0'
    sb      t2, 2(a0)
    sb      t3, 3(a0)
    sb      zero, 4(a0)
    ret
.size _es_ut_make_path, . - _es_ut_make_path


/* ============================================================================
 * Read-Only Test Data & Labels
 * ============================================================================ */
.section .rodata

str_es_empty:           .asciz ""
str_es_pa:              .asciz "/a.txt"
str_es_pb:              .asciz "/dir/b.txt"
str_es_pc:              .asciz "/c"

str_es_pass:            .asciz "Tier 1 (ed/ed_state): init, validate, get, put, LRU eviction, canaries"
str_es_init_magic:      .asciz "ed_state: init magic"
str_es_init_ver:        .asciz "ed_state: init version"
str_es_init_cnt:        .asciz "ed_state: init count"
str_es_sz_empty:        .asciz "ed_state: serialized_size empty"
str_es_val_empty:       .asciz "ed_state: validate empty"
str_es_val_null:        .asciz "ed_state: validate null"
str_es_val_short_hdr:   .asciz "ed_state: validate short hdr"
str_es_val_extra_bytes: .asciz "ed_state: validate extra bytes"
str_es_val_bad_magic:   .asciz "ed_state: validate bad magic"
str_es_val_bad_ver:     .asciz "ed_state: validate bad version"
str_es_val_bad_cnt:     .asciz "ed_state: validate bad count"
str_es_get_null_tbl:    .asciz "ed_state: get null table"
str_es_get_null_path:   .asciz "ed_state: get null path"
str_es_get_empty_path:  .asciz "ed_state: get empty path"
str_es_get_miss:        .asciz "ed_state: get miss"
str_es_put_null_tbl:    .asciz "ed_state: put null table"
str_es_put_null_path:   .asciz "ed_state: put null path"
str_es_put_empty_path:  .asciz "ed_state: put empty path"
str_es_put_too_long:    .asciz "ed_state: put path too long"
str_es_put_a:           .asciz "ed_state: put A"
str_es_put_b:           .asciz "ed_state: put B"
str_es_put_c:           .asciz "ed_state: put C"
str_es_cnt_3:           .asciz "ed_state: count == 3"
str_es_sz_3:            .asciz "ed_state: serialized_size 3"
str_es_val_3:           .asciz "ed_state: validate 3"
str_es_get_a_hit:       .asciz "ed_state: get A hit"
str_es_get_a_cur:       .asciz "ed_state: get A cur"
str_es_get_a_top:       .asciz "ed_state: get A top"
str_es_get_a_vcol:      .asciz "ed_state: get A vcol"
str_es_get_b_hit:       .asciz "ed_state: get B hit"
str_es_get_b_cur:       .asciz "ed_state: get B cur"
str_es_get_b_top:       .asciz "ed_state: get B top"
str_es_get_b_vcol:      .asciz "ed_state: get B vcol"
str_es_upd_a:           .asciz "ed_state: update A"
str_es_upd_cnt_3:       .asciz "ed_state: update keeps count 3"
str_es_upd_mru:         .asciz "ed_state: update promotes to MRU"
str_es_upd_mru_ok:      .asciz "ed_state: update MRU in place"
str_es_upd_mru_cnt:     .asciz "ed_state: update MRU count"
str_es_upd_mru_hit:     .asciz "ed_state: update MRU hit"
str_es_upd_mru_cur:     .asciz "ed_state: update MRU cur"
str_es_upd_mru_top:     .asciz "ed_state: update MRU top"
str_es_upd_mru_vcol:    .asciz "ed_state: update MRU vcol"
str_es_val_empty_path:  .asciz "ed_state: validate empty entry path"
str_es_val_no_nul:      .asciz "ed_state: validate missing NUL"
str_es_put_max_path:    .asciz "ed_state: put PATH_MAX"
str_es_val_max_path:    .asciz "ed_state: validate PATH_MAX"
str_es_get_max_hit:     .asciz "ed_state: get PATH_MAX hit"
str_es_get_max_cur:     .asciz "ed_state: get PATH_MAX cur"
str_es_fill_put:        .asciz "ed_state: fill 16 entries"
str_es_full_cnt:        .asciz "ed_state: full count 16"
str_es_full_sz:         .asciz "ed_state: full serialized_size"
str_es_full_val:        .asciz "ed_state: full validate"
str_es_evict_put:       .asciz "ed_state: put 17th evicts LRU"
str_es_evict_cnt:       .asciz "ed_state: count stays 16"
str_es_evicted_0:       .asciz "ed_state: f00 evicted"
str_es_promo_put:       .asciz "ed_state: promote LRU f01"
str_es_evict2_put:      .asciz "ed_state: put 18th evicts f02"
str_es_evicted_2:       .asciz "ed_state: f02 evicted"
str_es_promo_kept:      .asciz "ed_state: promoted f01 kept"
str_es_promo_cur:       .asciz "ed_state: promoted f01 cur"
str_es_canary:          .asciz "ed_state: table canaries"


/* ============================================================================
 * BSS Scratch Buffers
 * ============================================================================ */
.section .bss
TEST_GUARDED_BUF es_ut_table, ED_STATE_TABLE_SIZE

.balign 4
es_ut_long_path:
    .space  PATH_BUF_SIZE + 4
es_ut_dyn_path:
    .space  16
