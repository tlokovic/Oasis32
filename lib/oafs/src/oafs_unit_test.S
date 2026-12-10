/*
 * ============================================================================
 * Oasis32 OasisFS (`oasis32_oafs`) — Tier 1 Pure RAM-Only Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Performs zero SD I/O; tests pure internal validation/math seams directly
 * in RAM via `TEST_CALL` (enforcing ILP32 `sp` + `s0`-`s11` preservation).
 *
 * Currently covers:
 *   - `_oafs_validate_dir_entry`: tombstones (clean & dirty), valid active
 *     files/dirs (including exact 47-byte max name), reserved flag bits
 *     (bit 2, bit 31, combined with DIR), and unterminated `name[47] != 0`.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "oafs_internal.h"
#include "test_harness.h"

.section .text

.global test_oafs_unit
.type   test_oafs_unit, @function
test_oafs_unit:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    la      s0, oafs_ut_entry
    mv      a0, s0
    li      a1, OAFS_ENTRY_SIZE
    call    test_canary_init

    /* ------------------------------------------------------------------------
     * 1.1 — Tombstone: all-zero 64-byte slot -> 0
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, OAFS_ENTRY_SIZE
    call    test_memzero

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, 0, str_ou_tomb_zero

    /* ------------------------------------------------------------------------
     * 1.2 — Tombstone: USED == 0 with dirty flag bits & non-NUL name[47] -> 0
     * ------------------------------------------------------------------------ */
    li      t0, 0xFFFFFFFE
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)
    li      t0, 0xFF
    sb      t0, (OAFS_ENTRY_OFF_NAME + OAFS_NAME_MAX_LEN)(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, 0, str_ou_tomb_dirty

    /* ------------------------------------------------------------------------
     * 1.3 — Tombstone: DIR bit set without USED -> 0
     * ------------------------------------------------------------------------ */
    li      t0, OAFS_FLAG_DIR
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)
    li      t0, 'X'
    sb      t0, (OAFS_ENTRY_OFF_NAME + OAFS_NAME_MAX_LEN)(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, 0, str_ou_tomb_dir

    /* ------------------------------------------------------------------------
     * 1.4 — Valid active regular file (USED only, non-zero head_lba, NUL name)
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, OAFS_ENTRY_SIZE
    call    test_memzero
    li      t0, OAFS_FLAG_USED
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)
    li      t0, 10
    sw      t0, OAFS_ENTRY_OFF_HEAD_LBA(s0)
    li      t0, 'a'
    sb      t0, OAFS_ENTRY_OFF_NAME(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, 1, str_ou_valid_file

    /* ------------------------------------------------------------------------
     * 1.5 — Valid active directory (USED | DIR) -> 1
     * ------------------------------------------------------------------------ */
    li      t0, (OAFS_FLAG_USED | OAFS_FLAG_DIR)
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, 1, str_ou_valid_dir

    /* ------------------------------------------------------------------------
     * 1.6 — Valid active entry with max-length 47-char name (name[46] != 0,
     *       name[47] == 0) -> 1
     * ------------------------------------------------------------------------ */
    li      t0, 'A'
    li      t1, 0
    li      t2, OAFS_NAME_MAX_LEN
.Lou_fill_name:
    bgeu    t1, t2, .Lou_fill_done
    addi    t3, s0, OAFS_ENTRY_OFF_NAME
    add     t3, t3, t1
    sb      t0, 0(t3)
    addi    t1, t1, 1
    j       .Lou_fill_name
.Lou_fill_done:
    sb      zero, (OAFS_ENTRY_OFF_NAME + OAFS_NAME_MAX_LEN)(s0)
    li      t0, OAFS_FLAG_USED
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, 1, str_ou_valid_maxname

    /* ------------------------------------------------------------------------
     * 1.7 — Corrupt: reserved flag bit 2 (0x04) -> OAFS_ERR_CORRUPT
     *       Reset entry to clean short-name fixture before negative tests.
     * ------------------------------------------------------------------------ */
    mv      a0, s0
    li      a1, OAFS_ENTRY_SIZE
    call    test_memzero
    li      t0, 10
    sw      t0, OAFS_ENTRY_OFF_HEAD_LBA(s0)
    li      t0, 'a'
    sb      t0, OAFS_ENTRY_OFF_NAME(s0)
    li      t0, (OAFS_FLAG_USED | 0x04)
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CORRUPT, str_ou_bad_bit2

    /* ------------------------------------------------------------------------
     * 1.8 — Corrupt: reserved flag bit 31 (0x80000000) -> OAFS_ERR_CORRUPT
     * ------------------------------------------------------------------------ */
    li      t0, (OAFS_FLAG_USED | 0x80000000)
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CORRUPT, str_ou_bad_bit31

    /* ------------------------------------------------------------------------
     * 1.9 — Corrupt: reserved flag bit with DIR set (0x00010003) -> CORRUPT
     * ------------------------------------------------------------------------ */
    li      t0, (OAFS_FLAG_USED | OAFS_FLAG_DIR | 0x00010000)
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CORRUPT, str_ou_bad_dir_res

    /* ------------------------------------------------------------------------
     * 1.10 — Corrupt: unterminated name on file (name[47] != 0) -> CORRUPT
     * ------------------------------------------------------------------------ */
    li      t0, OAFS_FLAG_USED
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)
    li      t0, 'Z'
    sb      t0, (OAFS_ENTRY_OFF_NAME + OAFS_NAME_MAX_LEN)(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CORRUPT, str_ou_nonul_file

    /* ------------------------------------------------------------------------
     * 1.11 — Corrupt: unterminated name on dir (name[47] == 1) -> CORRUPT
     * ------------------------------------------------------------------------ */
    li      t0, (OAFS_FLAG_USED | OAFS_FLAG_DIR)
    sw      t0, OAFS_ENTRY_OFF_FLAGS(s0)
    li      t0, 1
    sb      t0, (OAFS_ENTRY_OFF_NAME + OAFS_NAME_MAX_LEN)(s0)

    mv      a0, s0
    TEST_CALL _oafs_validate_dir_entry
    TEST_ASSERT_EQ_IMM a0, OAFS_ERR_CORRUPT, str_ou_nonul_dir

    /* Verify buffer canaries remained intact */
    mv      a0, s0
    li      a1, OAFS_ENTRY_SIZE
    la      a2, str_ou_canary
    call    test_canary_check

    la      a0, str_ou_pass
    call    test_pass

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_oafs_unit, . - test_oafs_unit


/* ============================================================================
 * .rodata — Test Labels
 * ============================================================================ */
.section .rodata

str_ou_tomb_zero:       .asciz "oafs_unit: tomb_zero"
str_ou_tomb_dirty:      .asciz "oafs_unit: tomb_dirty"
str_ou_tomb_dir:        .asciz "oafs_unit: tomb_dir"
str_ou_valid_file:      .asciz "oafs_unit: valid_file"
str_ou_valid_dir:       .asciz "oafs_unit: valid_dir"
str_ou_valid_maxname:   .asciz "oafs_unit: valid_maxname"
str_ou_bad_bit2:        .asciz "oafs_unit: bad_flag_bit2"
str_ou_bad_bit31:       .asciz "oafs_unit: bad_flag_bit31"
str_ou_bad_dir_res:     .asciz "oafs_unit: bad_flag_dir_res"
str_ou_nonul_file:      .asciz "oafs_unit: nonul_file"
str_ou_nonul_dir:       .asciz "oafs_unit: nonul_dir"
str_ou_canary:          .asciz "oafs_unit: canary"
str_ou_pass:            .asciz "Tier 1 (oasis32_oafs): _oafs_validate_dir_entry"


/* ============================================================================
 * .bss — Guarded Test Scratch Buffer
 * ============================================================================ */
.section .bss
    TEST_GUARDED_BUF oafs_ut_entry, OAFS_ENTRY_SIZE
