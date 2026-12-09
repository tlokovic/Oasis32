/*
 * ============================================================================
 * Oasis32 BIOS — Pure SD CSD v1.0 / v2.0 Capacity Parser
 * ============================================================================
 * Standalone pure leaf routine with zero hardware/BIOS header dependencies so
 * it can be unit-tested directly in Tier 1 RAM-only tests (`disks/test_suite`).
 *
 * References (sd-physical-layer-simplified-spec.pdf, Version 6.00):
 *   - §5.3.1, Table 5-3  (p. 163 / PDF p. 182): CSD_STRUCTURE (0=v1, 1=v2, 2-3=reserved)
 *   - §5.3.2, Table 5-4  (p. 163), Table 5-8 (p. 167): CSD v1.0 READ_BL_LEN (9..11),
 *     C_SIZE [73:62], C_SIZE_MULT [49:47]
 *   - §5.3.3, Table 5-16 (pp. 171-172 / PDF pp. 190-191): CSD v2.0 C_SIZE [69:48]
 * ============================================================================
 */

/* ----------------------------------------------------------------------------
 * sd_parse_csd_sectors(a0 = csd16_ptr) -> a0 = total 512-byte sectors (u32)
 *
 * Parses a 16-byte raw big-endian CSD register (`csd[0]` = bits [127:120]).
 * Returns 0 on NULL pointer, reserved CSD_STRUCTURE (>= 2), or CSD v1.0 with
 * reserved READ_BL_LEN (outside 9..11). Clamps CSD v2.0 C_SIZE == 0x3FFFFF
 * (where `(C_SIZE + 1) << 10` wraps 32 bits to 0) to 0xFFFFFFFF.
 *
 * Pure leaf: clobbers a0, t0-t3; preserves sp, ra, s0-s11.
 * ---------------------------------------------------------------------------- */
.section .text.sd_parse_csd_sectors, "ax", @progbits
.global sd_parse_csd_sectors
.type   sd_parse_csd_sectors, @function
sd_parse_csd_sectors:
    beqz    a0, .Lcsd_unknown

    lbu     t0, 0(a0)
    srli    t0, t0, 6                       /* CSD_STRUCTURE = csd[0][7:6] */
    beqz    t0, .Lcsd_v1
    li      t1, 1
    bne     t0, t1, .Lcsd_unknown           /* Reject reserved CSD_STRUCTURE 2..3 */

    /* CSD v2.0: sectors = (C_SIZE + 1) * 1024; clamp 2^32 wrap to 0xFFFFFFFF */
    lbu     t0, 7(a0)
    andi    t0, t0, 0x3F
    slli    t0, t0, 16
    lbu     t1, 8(a0)
    slli    t1, t1, 8
    or      t0, t0, t1
    lbu     t1, 9(a0)
    or      t0, t0, t1                      /* t0 = C_SIZE (0..0x3FFFFF) */
    addi    t0, t0, 1                       /* t0 = 1..0x400000 */
    slli    a0, t0, 10                      /* wraps to 0 iff C_SIZE == 0x3FFFFF */
    bnez    a0, .Lcsd_ret
    li      a0, -1                          /* clamp to 0xFFFFFFFF */
.Lcsd_ret:
    ret

.Lcsd_v1:
    /* CSD v1.0: READ_BL_LEN must be 9..11 (Table 5-8); guarantees shift in 2..11 */
    lbu     t0, 5(a0)
    andi    t0, t0, 0x0F                    /* READ_BL_LEN */
    addi    t1, t0, -9
    li      t2, 3
    bgeu    t1, t2, .Lcsd_unknown

    lbu     t1, 6(a0)
    andi    t1, t1, 0x03
    slli    t1, t1, 10
    lbu     t2, 7(a0)
    slli    t2, t2, 2
    or      t1, t1, t2
    lbu     t2, 8(a0)
    srli    t2, t2, 6
    or      t1, t1, t2                      /* C_SIZE (0..4095) */
    addi    t1, t1, 1

    lbu     t2, 9(a0)
    andi    t2, t2, 0x03
    slli    t2, t2, 1
    lbu     t3, 10(a0)
    srli    t3, t3, 7
    or      t2, t2, t3                      /* C_SIZE_MULT (0..7) */

    add     t0, t0, t2
    addi    t0, t0, -7                      /* shift = READ_BL_LEN + C_SIZE_MULT - 7 (2..11) */
    sll     a0, t1, t0
    ret

.Lcsd_unknown:
    li      a0, 0
    ret
.size sd_parse_csd_sectors, . - sd_parse_csd_sectors
