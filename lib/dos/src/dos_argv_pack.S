/*
 * ============================================================================
 * Oasis32 DOS — Packed `argv` Arena & 16-Byte-Aligned `user_sp` Builder
 * ============================================================================
 * Pure leaf routine that computes the downward-growing `argv` string arena,
 * NULL-terminated `argv[0..argc]` pointer table, and 16-byte-aligned initial
 * `user_sp` below `stack_top`, checks for overlap against `min_addr` using
 * strictly overflow-free unsigned arithmetic, and populates the region on
 * success (writing zero bytes on failure).
 *
 * Layout below `stack_top`:
 *   [min_addr .. user_sp)          unmodified (caller payload / stack room)
 *   [user_sp  .. argv_table)       0..12 bytes 16-byte alignment padding
 *   [argv_table .. arena_base)     (argc + 1) * 4 bytes: char* argv[0..argc]
 *   [arena_base .. stack_top)      packed NUL-terminated arg strings (+ 0..3 B)
 *
 * Reference: docs/helpfiles/dos-abi.txt §1
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "dos_util.h"

/* ----------------------------------------------------------------------------
 * dos_argv_pack(a0 = src_ptrs, a1 = argc, a2 = stack_top, a3 = min_addr)
 *
 * Arguments:
 *   a0 = src_ptrs   (array of `argc` NUL-terminated `const char *` pointers;
 *                    not dereferenced when `argc == 0`)
 *   a1 = argc       (number of arguments, unsigned)
 *   a2 = stack_top  (exclusive upper address of target region, e.g. USER_STACK_TOP)
 *   a3 = min_addr   (inclusive lower address bound, e.g. load_addr + payload_size)
 *
 * Returns:
 *   a0 = ERR_OK (0) on success, or ERR_INVALID_ARG (-2) on overlap / bad bounds
 *   When a0 == ERR_OK:
 *     a1 = argv_table (4-byte-aligned char**, with argv_table[argc] == NULL)
 *     a2 = user_sp    (16-byte-aligned, min_addr <= user_sp <= argv_table)
 *
 * Pure leaf: clobbers a0-a2, a4-a6, t0-t6; preserves sp, ra, s0-s11.
 * ---------------------------------------------------------------------------- */
.section .text.dos_argv_pack, "ax", @progbits
.global dos_argv_pack
.type   dos_argv_pack, @function
dos_argv_pack:
    /* 1. Overflow-free bounds pre-check: min_addr <= stack_top and 4*(argc+1) <= avail */
    bltu    a2, a3, .Lap_fail
    sub     t0, a2, a3                  /* t0 = avail = stack_top - min_addr */
    srli    t1, t0, 2                   /* t1 = max_entries = avail / 4 */
    bgeu    a1, t1, .Lap_fail           /* need argc + 1 <= max_entries */

    /* 2. Pass 1: sum (strlen(src_ptrs[i]) + 1), tracking remaining avail */
    li      t1, 0                       /* t1 = total_str_bytes */
    mv      t2, a0                      /* t2 = src_ptrs cursor */
    li      t5, 0                       /* t5 = i */
.Lap_len_loop:
    bgeu    t5, a1, .Lap_layout
    lw      t3, 0(t2)                   /* t3 = src_ptrs[i] */
    mv      t6, t3                      /* t6 = start */
1:
    lbu     t4, 0(t3)
    addi    t3, t3, 1
    bnez    t4, 1b

    sub     t6, t3, t6                  /* t6 = strlen + 1 (includes NUL) */
    bgtu    t6, t0, .Lap_fail           /* overflow-free check vs remaining avail */
    sub     t0, t0, t6                  /* avail -= str_bytes */
    add     t1, t1, t6                  /* total_str_bytes += str_bytes */
    addi    t2, t2, 4
    addi    t5, t5, 1
    j       .Lap_len_loop

    /* 3. Compute aligned arena_base, argv_table, and 16-byte-aligned user_sp */
.Lap_layout:
    sub     t3, a2, t1                  /* raw_arena = stack_top - total_str_bytes */
    andi    t3, t3, -4                  /* t3 = arena_base (4-byte aligned) */
    bltu    t3, a3, .Lap_fail           /* alignment pad pushed below min_addr? */

    sub     t4, t3, a3                  /* avail_for_table = arena_base - min_addr */
    srli    t4, t4, 2                   /* max_entries = avail_for_table / 4 */
    bgeu    a1, t4, .Lap_fail           /* need 4*(argc + 1) <= avail_for_table */

    addi    t5, a1, 1
    slli    t5, t5, 2                   /* table_bytes = (argc + 1) * 4 */
    sub     a4, t3, t5                  /* a4 = argv_table (4-byte aligned) */
    andi    a5, a4, -16                 /* a5 = user_sp (16-byte aligned) */
    bltu    a5, a3, .Lap_fail           /* user_sp < min_addr -> overlap */

    /* 4. Pass 2: populate string arena [arena_base, ...) & argv_table[0..argc] */
    mv      t0, a0                      /* t0 = src_ptrs cursor */
    mv      t1, a4                      /* t1 = argv_table cursor */
    li      t5, 0                       /* t5 = i */
    /* t3 = arena_cursor (starts at arena_base) */
.Lap_copy_loop:
    bgeu    t5, a1, .Lap_copy_done
    sw      t3, 0(t1)                   /* argv[i] = arena_cursor */
    lw      t6, 0(t0)                   /* t6 = src_ptrs[i] */
2:
    lbu     a6, 0(t6)
    sb      a6, 0(t3)
    addi    t6, t6, 1
    addi    t3, t3, 1
    bnez    a6, 2b

    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t5, t5, 1
    j       .Lap_copy_loop

.Lap_copy_done:
    sw      zero, 0(t1)                 /* argv[argc] = NULL */
    li      a0, ERR_OK
    mv      a1, a4                      /* argv_table */
    mv      a2, a5                      /* user_sp */
    ret

.Lap_fail:
    li      a0, ERR_INVALID_ARG
    ret
.size dos_argv_pack, . - dos_argv_pack
