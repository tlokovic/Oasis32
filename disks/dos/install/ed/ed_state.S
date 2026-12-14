/*
 * ============================================================================
 * Oasis32 `ed` Text Editor — Pure LRU View-State Cache (`ed_state`)
 * ============================================================================
 * Zero BIOS, DOS, OAFS, or VRAM dependencies; zero `.bss` state.
 * Every function sits in its own `.section .text.<name>` for `--gc-sections`.
 *
 * Exports:
 *   - ed_state_init(a0=table) -> (void)
 *   - ed_state_serialized_size(a0=table) -> a0=byte_count
 *   - ed_state_validate(a0=table, a1=bytes_read) -> a0=ERR_OK / ERR_INVALID_ARG
 *   - ed_state_get(a0=table, a1=path_cstr) -> a0=found, a1=cur, a2=top, a3=vcol
 *   - ed_state_put(a0=table, a1=path_cstr, a2=cur, a3=top, a4=vcol)
 *       -> a0=ERR_OK / ERR_INVALID_ARG
 *
 * Calling Convention (RISC-V ILP32):
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "path.h"
#include "ed_state.h"

/* ============================================================================
 * ed_state_init(a0=table) -> (void)
 * ============================================================================ */
.section .text.ed_state_init, "ax", @progbits
.global ed_state_init
.type   ed_state_init, @function
ed_state_init:
    beqz    a0, .Lesi_ret
    li      t0, ED_STATE_MAGIC
    sw      t0, ED_STATE_HDR_OFF_MAGIC(a0)
    li      t0, ED_STATE_VERSION
    sw      t0, ED_STATE_HDR_OFF_VERSION(a0)
    sw      zero, ED_STATE_HDR_OFF_COUNT(a0)
    sw      zero, ED_STATE_HDR_OFF_RESERVED(a0)
.Lesi_ret:
    ret
.size ed_state_init, . - ed_state_init


/* ============================================================================
 * ed_state_serialized_size(a0=table) -> a0=byte_count
 * ============================================================================ */
.section .text.ed_state_serialized_size, "ax", @progbits
.global ed_state_serialized_size
.type   ed_state_serialized_size, @function
ed_state_serialized_size:
    beqz    a0, .Less_zero
    lw      t0, ED_STATE_HDR_OFF_COUNT(a0)
    li      t1, ED_STATE_MAX_ENTRIES
    bleu    t0, t1, 1f
    mv      t0, t1
1:
    li      t2, ED_STATE_ENTRY_SIZE
    mul     t0, t0, t2
    addi    a0, t0, ED_STATE_HDR_SIZE
    ret
.Less_zero:
    li      a0, 0
    ret
.size ed_state_serialized_size, . - ed_state_serialized_size


/* ============================================================================
 * ed_state_validate(a0=table, a1=bytes_read) -> a0=ERR_OK / ERR_INVALID_ARG
 * ============================================================================ */
.section .text.ed_state_validate, "ax", @progbits
.global ed_state_validate
.type   ed_state_validate, @function
ed_state_validate:
    beqz    a0, .Lesv_bad
    li      t0, ED_STATE_HDR_SIZE
    bltu    a1, t0, .Lesv_bad

    lw      t0, ED_STATE_HDR_OFF_MAGIC(a0)
    li      t1, ED_STATE_MAGIC
    bne     t0, t1, .Lesv_bad

    lw      t0, ED_STATE_HDR_OFF_VERSION(a0)
    li      t1, ED_STATE_VERSION
    bne     t0, t1, .Lesv_bad

    lw      t2, ED_STATE_HDR_OFF_COUNT(a0)
    li      t1, ED_STATE_MAX_ENTRIES
    bgtu    t2, t1, .Lesv_bad

    /* Verify exact serialized byte count */
    li      t3, ED_STATE_ENTRY_SIZE
    mul     t4, t2, t3
    addi    t4, t4, ED_STATE_HDR_SIZE
    bne     a1, t4, .Lesv_bad

    /* Validate each entry's path: non-empty and NUL-terminated in PATH_BUF_SIZE */
    addi    t0, a0, ED_STATE_OFF_ENTRIES        /* t0 = entry_ptr */
.Lesv_ent_loop:
    beqz    t2, .Lesv_ok
    addi    t4, t0, ED_STATE_ENT_OFF_PATH       /* t4 = path_ptr */
    lbu     t5, 0(t4)
    beqz    t5, .Lesv_bad                       /* empty path invalid */
    li      t6, 1                               /* scan index 1..PATH_BUF_SIZE-1 */
    li      t1, PATH_BUF_SIZE
.Lesv_nul_loop:
    bgeu    t6, t1, .Lesv_bad                   /* no NUL within PATH_BUF_SIZE */
    add     a2, t4, t6
    lbu     t5, 0(a2)
    beqz    t5, .Lesv_ent_next
    addi    t6, t6, 1
    j       .Lesv_nul_loop

.Lesv_ent_next:
    add     t0, t0, t3                          /* entry_ptr += ED_STATE_ENTRY_SIZE */
    addi    t2, t2, -1
    j       .Lesv_ent_loop

.Lesv_ok:
    li      a0, ERR_OK
    ret
.Lesv_bad:
    li      a0, ERR_INVALID_ARG
    ret
.size ed_state_validate, . - ed_state_validate


/* ============================================================================
 * ed_state_get(a0=table, a1=path_cstr)
 *   -> a0=found (1/0), a1=cur_pos, a2=top_pos, a3=view_col
 * ============================================================================ */
.section .text.ed_state_get, "ax", @progbits
.global ed_state_get
.type   ed_state_get, @function
ed_state_get:
    beqz    a0, .Lesg_miss
    beqz    a1, .Lesg_miss
    lbu     t0, 0(a1)
    beqz    t0, .Lesg_miss

    lw      t0, ED_STATE_HDR_OFF_COUNT(a0)
    li      t1, ED_STATE_MAX_ENTRIES
    bleu    t0, t1, 1f
    mv      t0, t1
1:
    addi    t2, a0, ED_STATE_OFF_ENTRIES        /* t2 = entry_ptr */
    li      t3, ED_STATE_ENTRY_SIZE

.Lesg_loop:
    beqz    t0, .Lesg_miss
    addi    t4, t2, ED_STATE_ENT_OFF_PATH       /* t4 = entry->path */
    mv      t5, a1                              /* t5 = path_cstr */
.Lesg_cmp:
    lbu     t6, 0(t4)
    lbu     a2, 0(t5)
    bne     t6, a2, .Lesg_next
    beqz    t6, .Lesg_hit
    addi    t4, t4, 1
    addi    t5, t5, 1
    j       .Lesg_cmp

.Lesg_next:
    add     t2, t2, t3
    addi    t0, t0, -1
    j       .Lesg_loop

.Lesg_hit:
    lw      a1, ED_STATE_ENT_OFF_CUR_POS(t2)
    lw      a2, ED_STATE_ENT_OFF_TOP_POS(t2)
    lw      a3, ED_STATE_ENT_OFF_VIEW_COL(t2)
    li      a0, 1
    ret

.Lesg_miss:
    li      a0, 0
    li      a1, 0
    li      a2, 0
    li      a3, 0
    ret
.size ed_state_get, . - ed_state_get


/* ============================================================================
 * ed_state_put(a0=table, a1=path_cstr, a2=cur_pos, a3=top_pos, a4=view_col)
 *   -> a0=ERR_OK (0) or ERR_INVALID_ARG (-2)
 * ============================================================================ */
.section .text.ed_state_put, "ax", @progbits
.global ed_state_put
.type   ed_state_put, @function
ed_state_put:
    beqz    a0, .Lesp_bad
    beqz    a1, .Lesp_bad
    lbu     t0, 0(a1)
    beqz    t0, .Lesp_bad

    /* Validate path length <= PATH_MAX (255) before mutating table */
    mv      t1, a1
    li      t2, 0
    li      t3, PATH_BUF_SIZE
.Lesp_len_loop:
    bgeu    t2, t3, .Lesp_bad                   /* >= 256 bytes without NUL */
    lbu     t0, 0(t1)
    beqz    t0, .Lesp_len_ok
    addi    t1, t1, 1
    addi    t2, t2, 1
    j       .Lesp_len_loop

.Lesp_len_ok:
    /* Load count (clamped to ED_STATE_MAX_ENTRIES defensively) */
    lw      t0, ED_STATE_HDR_OFF_COUNT(a0)
    li      t1, ED_STATE_MAX_ENTRIES
    bleu    t0, t1, 1f
    mv      t0, t1
1:
    /* Search for existing entry matching path_cstr */
    addi    t2, a0, ED_STATE_OFF_ENTRIES        /* t2 = entry_ptr */
    li      t3, ED_STATE_ENTRY_SIZE
    li      t4, 0                               /* t4 = idx */
.Lesp_find:
    bgeu    t4, t0, .Lesp_not_found
    addi    t5, t2, ED_STATE_ENT_OFF_PATH
    mv      t6, a1
.Lesp_cmp:
    lbu     a5, 0(t5)
    lbu     a6, 0(t6)
    bne     a5, a6, .Lesp_find_next
    beqz    a5, .Lesp_found
    addi    t5, t5, 1
    addi    t6, t6, 1
    j       .Lesp_cmp

.Lesp_find_next:
    add     t2, t2, t3
    addi    t4, t4, 1
    j       .Lesp_find

.Lesp_found:
    /* Existing entry at index t4: shift entries 0..t4-1 down by 1 slot */
    mv      t5, t4                              /* t5 = dst_idx (starts at t4) */
    j       .Lesp_shift_entries

.Lesp_not_found:
    /* New entry: if count < MAX, increment count and shift 0..old_count-1 -> 1..old_count.
     * If count == MAX, keep count == MAX and shift 0..MAX-2 -> 1..MAX-1 (evicts LRU). */
    bltu    t0, t1, .Lesp_grow
    addi    t5, t1, -1                          /* dst_idx = MAX - 1 */
    j       .Lesp_shift_entries

.Lesp_grow:
    mv      t5, t0                              /* dst_idx = old_count */
    addi    t0, t0, 1
    sw      t0, ED_STATE_HDR_OFF_COUNT(a0)

    /* Shift entries backward: for i = t5 down to 1, copy entries[i-1] -> entries[i] */
.Lesp_shift_entries:
    beqz    t5, .Lesp_write_mru
    addi    t6, a0, ED_STATE_OFF_ENTRIES        /* base of entries */
    mul     t1, t5, t3                          /* dst offset = t5 * ENTRY_SIZE */
    add     t1, t6, t1                          /* t1 = dst_entry */
    sub     t2, t1, t3                          /* t2 = src_entry */

    /* Word-copy ED_STATE_ENTRY_SIZE (268 = 67 words) bytes from t2 -> t1 */
    li      t4, ED_STATE_ENTRY_SIZE
.Lesp_wcopy:
    lw      a5, 0(t2)
    sw      a5, 0(t1)
    addi    t2, t2, 4
    addi    t1, t1, 4
    addi    t4, t4, -4
    bnez    t4, .Lesp_wcopy

    addi    t5, t5, -1
    j       .Lesp_shift_entries

.Lesp_write_mru:
    /* Write new/updated entry into entries[0] */
    addi    t0, a0, ED_STATE_OFF_ENTRIES
    sw      a2, ED_STATE_ENT_OFF_CUR_POS(t0)
    sw      a3, ED_STATE_ENT_OFF_TOP_POS(t0)
    sw      a4, ED_STATE_ENT_OFF_VIEW_COL(t0)

    addi    t1, t0, ED_STATE_ENT_OFF_PATH       /* dst path */
    addi    t2, t1, PATH_BUF_SIZE               /* dst end */
    mv      t3, a1                              /* src path */
.Lesp_pcopy:
    lbu     t4, 0(t3)
    sb      t4, 0(t1)
    addi    t1, t1, 1
    addi    t3, t3, 1
    bnez    t4, .Lesp_pcopy

    /* Zero-pad remainder of path[len+1 .. PATH_BUF_SIZE-1] */
.Lesp_pzero:
    bgeu    t1, t2, .Lesp_ok
    sb      zero, 0(t1)
    addi    t1, t1, 1
    j       .Lesp_pzero

.Lesp_ok:
    li      a0, ERR_OK
    ret
.Lesp_bad:
    li      a0, ERR_INVALID_ARG
    ret
.size ed_state_put, . - ed_state_put
