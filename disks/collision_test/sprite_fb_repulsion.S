/*
 * ============================================================================
 * Sprite-vs-Framebuffer Aggregate Repulsion Kernel (`sprite_fb_repulsion.S`)
 * ============================================================================
 * Pure RV32IMAC function with zero BIOS/DOS/Itty dependencies, zero
 * `.data`/`.bss`, PIC-safe (PC-relative `.rodata` only), and alignment-safe
 * (byte loads only for `fb`, halfword loads for `sprite_mask`).
 *
 * Computes the overlap pixel count and aggregate repulsion vector for a 16x16
 * LSB-left sprite opacity mask against an arbitrary 1bpp row-major LSB-left
 * framebuffer:
 *
 *   count = N                             (0..256)
 *   rx    = sum(15 - 2*px) = 15*N - 2*sum(px)   (-1024..+1024)
 *   ry    = sum(15 - 2*py) = 15*N - 2*sum(py)   (-1024..+1024)
 *
 * Pixels outside [0, fb_width) x [0, fb_height) are treated as solid (1).
 *
 * Calling Convention (RISC-V ILP32):
 *   Inputs:
 *     a0 = sprite_mask  const uint16_t* (2-byte aligned, 16 rows x uint16_t)
 *     a1 = fb           const uint8_t*  (1bpp row-major, LSB-left)
 *     a2 = fb_width     int32_t         (pixels; MUST be multiple of 8, > 0)
 *     a3 = fb_height    int32_t         (pixels; > 0)
 *     a4 = sx           int32_t         (signed sprite top-left X)
 *     a5 = sy           int32_t         (signed sprite top-left Y)
 *
 *   Outputs:
 *     a0 = count        uint32_t        (0..256)
 *     a1 = rx           int32_t         (0 if count == 0)
 *     a2 = ry           int32_t         (0 if count == 0)
 *
 * Reference: disks/collision_test/README.md
 * ============================================================================
 */

.section .text.sprite_fb_repulsion, "ax", @progbits
.global sprite_fb_repulsion
.type   sprite_fb_repulsion, @function
sprite_fb_repulsion:
    addi    sp, sp, -16
    sw      s0, 12(sp)

    /* Loop-invariant setup:
     *   a0 = sprite_mask row pointer (advances by +2 per row)
     *   a1 = fb base pointer
     *   a2 = stride = fb_width >> 3 (bytes per scanline)
     *   a3 = fb_height
     *   a4 = byte_x = sx >> 3 (arithmetic shift for negative sx)
     *   a5 = y = sy + py (advances by +1 per row)
     *   a6 = bit_off = sx & 7 (0..7)
     *   a7 = py (0..15)
     *   t0 = total_count
     *   t1 = sum_px
     *   t2 = sum_py
     *   s0 = .Lsfr_nibble_lut
     */
    srli    a2, a2, 3                   /* stride = fb_width / 8 */
    andi    a6, a4, 7                   /* bit_off = sx & 7 */
    srai    a4, a4, 3                   /* byte_x = sx >> 3 (signed) */
    li      a7, 0                       /* py = 0 */
    li      t0, 0                       /* total_count = 0 */
    li      t1, 0                       /* sum_px = 0 */
    li      t2, 0                       /* sum_py = 0 */
    lla     s0, .Lsfr_nibble_lut

.Lsfr_row_loop:
    lhu     t3, 0(a0)                   /* mask_row = sprite_mask[py] */
    beqz    t3, .Lsfr_next

    /* Vertical OOB check: y < 0 or y >= fb_height -> fb_row = 0xFFFF,
     * so overlap = mask_row (already in t3, non-zero). */
    bgeu    a5, a3, .Lsfr_overlap_ready

    /* row_ptr + byte_x */
    mul     t4, a5, a2                  /* y * stride */
    add     t4, a1, t4                  /* fb + y * stride */
    add     t4, t4, a4                  /* row_ptr + byte_x */

    /* Load b0 = row_ptr[byte_x + 0] (0xFF if col < 0 or col >= stride) */
    li      t5, 0xFF
    bgeu    a4, a2, .Lsfr_b1
    lbu     t5, 0(t4)

.Lsfr_b1:
    /* Load b1 = row_ptr[byte_x + 1] */
    addi    t6, a4, 1
    bgeu    t6, a2, .Lsfr_b1_oob
    lbu     t6, 1(t4)
    j       .Lsfr_b1_merge
.Lsfr_b1_oob:
    li      t6, 0xFF
.Lsfr_b1_merge:
    slli    t6, t6, 8
    or      t5, t5, t6

    /* Load b2 = row_ptr[byte_x + 2] */
    addi    t6, a4, 2
    bgeu    t6, a2, .Lsfr_b2_oob
    lbu     t6, 2(t4)
    j       .Lsfr_b2_merge
.Lsfr_b2_oob:
    li      t6, 0xFF
.Lsfr_b2_merge:
    slli    t6, t6, 16
    or      t5, t5, t6

    /* Extract 16-bit aligned window and intersect with mask_row.
     * Upper 16 bits of t3 are zero (loaded via lhu), so `and` clips to 16 b. */
    srl     t5, t5, a6
    and     t3, t3, t5
    beqz    t3, .Lsfr_next

.Lsfr_overlap_ready:
    /* Accumulate (k, row_sum_px) across all 4 nibbles of 16-bit overlap (t3).
     * LUT[n] = (pop[n] << 4) | sum_pos[n]. */

    /* Nibble 0 (bit offset 0) */
    andi    t5, t3, 0xF
    add     t5, s0, t5
    lbu     t5, 0(t5)
    srli    t4, t5, 4                   /* k = pop0 */
    andi    t6, t5, 0xF                 /* sum0 */
    add     t1, t1, t6                  /* sum_px += sum0 */

    /* Nibble 1 (bit offset 4) */
    srli    t3, t3, 4
    andi    t5, t3, 0xF
    add     t5, s0, t5
    lbu     t5, 0(t5)
    srli    t6, t5, 4                   /* pop1 */
    add     t4, t4, t6                  /* k += pop1 */
    andi    t5, t5, 0xF                 /* sum1 */
    add     t1, t1, t5                  /* sum_px += sum1 */
    slli    t6, t6, 2                   /* 4 * pop1 */
    add     t1, t1, t6                  /* sum_px += 4 * pop1 */

    /* Nibble 2 (bit offset 8) */
    srli    t3, t3, 4
    andi    t5, t3, 0xF
    add     t5, s0, t5
    lbu     t5, 0(t5)
    srli    t6, t5, 4                   /* pop2 */
    add     t4, t4, t6                  /* k += pop2 */
    andi    t5, t5, 0xF                 /* sum2 */
    add     t1, t1, t5                  /* sum_px += sum2 */
    slli    t6, t6, 3                   /* 8 * pop2 */
    add     t1, t1, t6                  /* sum_px += 8 * pop2 */

    /* Nibble 3 (bit offset 12; upper bits of t3 are already 0) */
    srli    t3, t3, 4
    add     t5, s0, t3
    lbu     t5, 0(t5)
    srli    t6, t5, 4                   /* pop3 */
    add     t4, t4, t6                  /* k += pop3 */
    andi    t5, t5, 0xF                 /* sum3 */
    add     t1, t1, t5                  /* sum_px += sum3 */
    slli    t5, t6, 2                   /* 4 * pop3 */
    slli    t6, t6, 3                   /* 8 * pop3 */
    add     t1, t1, t5                  /* sum_px += 4 * pop3 */
    add     t1, t1, t6                  /* sum_px += 8 * pop3 (total +12*pop3) */

    /* Update total_count and sum_py += k * py */
    add     t0, t0, t4
    mul     t4, t4, a7
    add     t2, t2, t4

.Lsfr_next:
    addi    a0, a0, 2
    addi    a5, a5, 1
    addi    a7, a7, 1
    li      t3, 16
    blt     a7, t3, .Lsfr_row_loop

    /* Finalize outputs */
    beqz    t0, .Lsfr_miss
    slli    t3, t0, 4                   /* 16 * N */
    sub     t3, t3, t0                  /* 15 * N */
    slli    t1, t1, 1                   /* 2 * sum_px */
    slli    t2, t2, 1                   /* 2 * sum_py */
    mv      a0, t0                      /* count */
    sub     a1, t3, t1                  /* rx = 15*N - 2*sum_px */
    sub     a2, t3, t2                  /* ry = 15*N - 2*sum_py */
    j       .Lsfr_ret

.Lsfr_miss:
    li      a0, 0
    li      a1, 0
    li      a2, 0

.Lsfr_ret:
    lw      s0, 12(sp)
    addi    sp, sp, 16
    ret
.size sprite_fb_repulsion, . - sprite_fb_repulsion

/* ============================================================================
 * 16-Byte Nibble Lookup Table: LUT[n] = (pop[n] << 4) | sum_pos[n]
 * ============================================================================ */
.section .rodata.sprite_fb_repulsion, "a", @progbits
.Lsfr_nibble_lut:
    .byte   0x00, 0x10, 0x11, 0x21      /* 0000..0011 */
    .byte   0x12, 0x22, 0x23, 0x33      /* 0100..0111 */
    .byte   0x13, 0x23, 0x24, 0x34      /* 1000..1011 */
    .byte   0x25, 0x35, 0x36, 0x46      /* 1100..1111 */
