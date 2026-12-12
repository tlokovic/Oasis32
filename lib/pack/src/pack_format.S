/*
 * ============================================================================
 * Oasis32 `.pack` v1 Archive Format (`oasis32_pack`) — Pure Codec & Validators
 * ============================================================================
 * Pure, zero-dependency routines implementing the `.pack` v1 binary format:
 *   - pack_crc32_update       (IEEE 802.3 CRC-32, poly 0xEDB88320)
 *   - pack_header_encode      (32-byte "OAPK" v1 header + header_crc32)
 *   - pack_header_validate    (32-byte "OAPK" v1 header + exact size check)
 *   - pack_entry_encode       (12-byte entry header encoder)
 *   - pack_entry_decode       (12-byte entry header decoder/validator)
 *   - pack_validate_rel_path  (strict relative path safety validator)
 *
 * Each routine lives in its own `.text.<name>` section for `--gc-sections`.
 * Reference: docs/helpfiles/pack-format.txt
 * ============================================================================
 */

#include "pack_format.h"

#define PACK_CRC32_POLY             0xEDB88320

/* ============================================================================
 * pack_crc32_update(a0 = crc, a1 = buf_ptr, a2 = len) -> a0 = crc
 *   IEEE 802.3 CRC-32 step (caller initializes crc = 0xFFFFFFFF and inverts
 *   the final result with `not`). Pure leaf.
 * ============================================================================ */
.section .text.pack_crc32_update, "ax", @progbits
.global pack_crc32_update
.type   pack_crc32_update, @function
pack_crc32_update:
    beqz    a2, 3f
    li      t2, PACK_CRC32_POLY
1:
    lbu     t1, 0(a1)
    xor     a0, a0, t1
    li      t3, 8
2:
    andi    t4, a0, 1
    srli    a0, a0, 1
    neg     t4, t4
    and     t4, t4, t2
    xor     a0, a0, t4
    addi    t3, t3, -1
    bnez    t3, 2b

    addi    a1, a1, 1
    addi    a2, a2, -1
    bnez    a2, 1b
3:
    ret
.size pack_crc32_update, . - pack_crc32_update

/* ============================================================================
 * pack_header_encode(a0 = dst_32b, a1 = flags, a2 = stored_size,
 *                    a3 = uncomp_size, a4 = payload_crc32, a5 = entry_count)
 *   -> a0 = PACK_OK (0) or PACK_ERR_BAD_FLAGS (4)
 * ============================================================================ */
.section .text.pack_header_encode, "ax", @progbits
.global pack_header_encode
.type   pack_header_encode, @function
pack_header_encode:
    /* Reject unknown flag bits */
    li      t0, ~PACK_FLAGS_KNOWN_MASK
    and     t0, a1, t0
    bnez    t0, .Lhe_bad_flags

    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    li      t0, PACK_HEADER_MAGIC
    sw      t0, PACK_HEADER_OFF_MAGIC(s0)
    li      t0, PACK_FORMAT_VERSION
    sb      t0, PACK_HEADER_OFF_VERSION(s0)
    sb      zero, PACK_HEADER_OFF_METHOD(s0)    /* PACK_METHOD_STORED = 0 */
    sh      a1, PACK_HEADER_OFF_FLAGS(s0)
    sw      a2, PACK_HEADER_OFF_STORED_SZ(s0)
    sw      a3, PACK_HEADER_OFF_UNCOMP_SZ(s0)
    sw      a4, PACK_HEADER_OFF_PAYLOAD_CRC(s0)
    sw      a5, PACK_HEADER_OFF_ENTRY_CNT(s0)
    sw      zero, PACK_HEADER_OFF_RESERVED(s0)

    /* Compute IEEE 802.3 header_crc32 over bytes [+0x00..+0x1B] */
    li      a0, -1
    mv      a1, s0
    li      a2, PACK_HEADER_CRC_LEN
    call    pack_crc32_update
    not     a0, a0
    sw      a0, PACK_HEADER_OFF_HDR_CRC(s0)

    li      a0, PACK_OK
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

.Lhe_bad_flags:
    li      a0, PACK_ERR_BAD_FLAGS
    ret
.size pack_header_encode, . - pack_header_encode

/* ============================================================================
 * pack_header_validate(a0 = hdr_32b, a1 = avail_bytes)
 *   -> a0 = PACK_OK (0) or PACK_ERR_BAD_* (1..6)
 *   When a0 == PACK_OK:
 *     a1 = flags, a2 = stored_size, a3 = uncomp_size,
 *     a4 = payload_crc32, a5 = entry_count
 * ============================================================================ */
.section .text.pack_header_validate, "ax", @progbits
.global pack_header_validate
.type   pack_header_validate, @function
pack_header_validate:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    mv      s0, a0                              /* hdr_32b */
    mv      s1, a1                              /* avail_bytes */

    /* 1. Magic == "OAPK" */
    lw      t0, PACK_HEADER_OFF_MAGIC(s0)
    li      t1, PACK_HEADER_MAGIC
    bne     t0, t1, .Lhv_bad_magic

    /* 2. Version == 1 */
    lbu     t0, PACK_HEADER_OFF_VERSION(s0)
    li      t1, PACK_FORMAT_VERSION
    bne     t0, t1, .Lhv_bad_version

    /* 3. Method == 0 (stored) */
    lbu     t0, PACK_HEADER_OFF_METHOD(s0)
    bnez    t0, .Lhv_bad_method

    /* 4. Known flags only & reserved[0..3] == 0 */
    lhu     t0, PACK_HEADER_OFF_FLAGS(s0)
    li      t1, ~PACK_FLAGS_KNOWN_MASK
    and     t1, t0, t1
    bnez    t1, .Lhv_bad_flags
    lw      t0, PACK_HEADER_OFF_RESERVED(s0)
    bnez    t0, .Lhv_bad_flags

    /* 5. Header CRC-32 over [+0x00..+0x1B] */
    li      a0, -1
    mv      a1, s0
    li      a2, PACK_HEADER_CRC_LEN
    call    pack_crc32_update
    not     a0, a0
    lw      t0, PACK_HEADER_OFF_HDR_CRC(s0)
    bne     a0, t0, .Lhv_bad_hdr_crc

    /* 6. Exact extent: avail_bytes >= 32, stored_size == avail_bytes - 32,
     *    and for method == 0: uncomp_size == stored_size */
    li      t0, PACK_HEADER_SIZE
    bltu    s1, t0, .Lhv_bad_size
    addi    t0, s1, -PACK_HEADER_SIZE           /* expected stored_size */
    lw      a2, PACK_HEADER_OFF_STORED_SZ(s0)
    bne     a2, t0, .Lhv_bad_size
    lw      a3, PACK_HEADER_OFF_UNCOMP_SZ(s0)
    bne     a3, a2, .Lhv_bad_size

    lhu     a1, PACK_HEADER_OFF_FLAGS(s0)
    lw      a4, PACK_HEADER_OFF_PAYLOAD_CRC(s0)
    lw      a5, PACK_HEADER_OFF_ENTRY_CNT(s0)
    li      a0, PACK_OK
    j       .Lhv_ret

.Lhv_bad_magic:
    li      a0, PACK_ERR_BAD_MAGIC
    j       .Lhv_ret
.Lhv_bad_version:
    li      a0, PACK_ERR_BAD_VERSION
    j       .Lhv_ret
.Lhv_bad_method:
    li      a0, PACK_ERR_BAD_METHOD
    j       .Lhv_ret
.Lhv_bad_flags:
    li      a0, PACK_ERR_BAD_FLAGS
    j       .Lhv_ret
.Lhv_bad_hdr_crc:
    li      a0, PACK_ERR_BAD_HDR_CRC
    j       .Lhv_ret
.Lhv_bad_size:
    li      a0, PACK_ERR_BAD_SIZE

.Lhv_ret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size pack_header_validate, . - pack_header_validate

/* ============================================================================
 * pack_entry_encode(a0 = dst_12b, a1 = entry_type, a2 = path_len,
 *                   a3 = file_type, a4 = data_size)
 *   -> a0 = PACK_OK (0), PACK_ERR_BAD_ENTRY (7), or PACK_ERR_BAD_SIZE (6)
 *   Pure leaf.
 * ============================================================================ */
.section .text.pack_entry_encode, "ax", @progbits
.global pack_entry_encode
.type   pack_entry_encode, @function
pack_entry_encode:
    li      t0, PACK_ENTRY_TYPE_DIR
    bgtu    a1, t0, .Lee_bad_entry
    beqz    a2, .Lee_bad_entry
    li      t1, PACK_PATH_MAX_LEN
    bgtu    a2, t1, .Lee_bad_entry

    /* Directory entries must have file_type == 0 and data_size == 0 */
    bne     a1, t0, 1f
    bnez    a3, .Lee_bad_entry
    bnez    a4, .Lee_bad_size
1:
    sb      a1, PACK_ENTRY_OFF_TYPE(a0)
    sb      zero, PACK_ENTRY_OFF_FLAGS(a0)
    sh      a2, PACK_ENTRY_OFF_PATH_LEN(a0)
    sw      a3, PACK_ENTRY_OFF_FILE_TYPE(a0)
    sw      a4, PACK_ENTRY_OFF_DATA_SIZE(a0)
    li      a0, PACK_OK
    ret

.Lee_bad_entry:
    li      a0, PACK_ERR_BAD_ENTRY
    ret
.Lee_bad_size:
    li      a0, PACK_ERR_BAD_SIZE
    ret
.size pack_entry_encode, . - pack_entry_encode

/* ============================================================================
 * pack_entry_decode(a0 = hdr_12b)
 *   -> a0 = PACK_OK (0), PACK_ERR_BAD_ENTRY (7), or PACK_ERR_BAD_SIZE (6)
 *   When a0 == PACK_OK:
 *     a1 = entry_type, a2 = path_len, a3 = file_type, a4 = data_size
 *   Pure leaf.
 * ============================================================================ */
.section .text.pack_entry_decode, "ax", @progbits
.global pack_entry_decode
.type   pack_entry_decode, @function
pack_entry_decode:
    lbu     a1, PACK_ENTRY_OFF_TYPE(a0)
    li      t0, PACK_ENTRY_TYPE_DIR
    bgtu    a1, t0, .Led_bad_entry

    lbu     t1, PACK_ENTRY_OFF_FLAGS(a0)
    bnez    t1, .Led_bad_entry

    lhu     a2, PACK_ENTRY_OFF_PATH_LEN(a0)
    beqz    a2, .Led_bad_entry
    li      t1, PACK_PATH_MAX_LEN
    bgtu    a2, t1, .Led_bad_entry

    lw      a3, PACK_ENTRY_OFF_FILE_TYPE(a0)
    lw      a4, PACK_ENTRY_OFF_DATA_SIZE(a0)

    /* Directory entries must have file_type == 0 and data_size == 0 */
    bne     a1, t0, 1f
    bnez    a3, .Led_bad_entry
    bnez    a4, .Led_bad_size
1:
    li      a0, PACK_OK
    ret

.Led_bad_entry:
    li      a0, PACK_ERR_BAD_ENTRY
    ret
.Led_bad_size:
    li      a0, PACK_ERR_BAD_SIZE
    ret
.size pack_entry_decode, . - pack_entry_decode

/* ============================================================================
 * pack_validate_rel_path(a0 = path_ptr, a1 = path_len)
 *   -> a0 = PACK_OK (0) or PACK_ERR_BAD_PATH (8)
 *   Pure leaf.
 * ============================================================================ */
.section .text.pack_validate_rel_path, "ax", @progbits
.global pack_validate_rel_path
.type   pack_validate_rel_path, @function
pack_validate_rel_path:
    beqz    a0, .Lvp_bad
    beqz    a1, .Lvp_bad
    li      t0, PACK_PATH_MAX_LEN
    bgtu    a1, t0, .Lvp_bad

    mv      t0, a0                              /* t0 = cur */
    add     t1, a0, a1                          /* t1 = end */
    li      t5, '/'
    li      t6, '.'

.Lvp_comp_start:
    mv      t2, t0                              /* t2 = comp_start */
.Lvp_char_loop:
    lbu     t3, 0(t0)
    beqz    t3, .Lvp_bad                        /* reject NUL byte */
    beq     t3, t5, .Lvp_comp_end
    addi    t0, t0, 1
    bltu    t0, t1, .Lvp_char_loop

.Lvp_comp_end:
    sub     t4, t0, t2                          /* t4 = comp_len */
    beqz    t4, .Lvp_bad                        /* leading '/' or "//" */
    li      t3, PACK_COMPONENT_MAX_LEN
    bgtu    t4, t3, .Lvp_bad                    /* component > 47 bytes */

    /* Reject exact "." or ".." components */
    li      t3, 1
    beq     t4, t3, .Lvp_chk_dot1
    li      t3, 2
    beq     t4, t3, .Lvp_chk_dot2
    j       .Lvp_comp_ok

.Lvp_chk_dot1:
    lbu     t3, 0(t2)
    beq     t3, t6, .Lvp_bad
    j       .Lvp_comp_ok

.Lvp_chk_dot2:
    lbu     t3, 0(t2)
    bne     t3, t6, .Lvp_comp_ok
    lbu     t3, 1(t2)
    beq     t3, t6, .Lvp_bad

.Lvp_comp_ok:
    beq     t0, t1, .Lvp_ok
    addi    t0, t0, 1                           /* skip '/' */
    beq     t0, t1, .Lvp_bad                    /* reject trailing '/' */
    j       .Lvp_comp_start

.Lvp_ok:
    li      a0, PACK_OK
    ret
.Lvp_bad:
    li      a0, PACK_ERR_BAD_PATH
    ret
.size pack_validate_rel_path, . - pack_validate_rel_path
