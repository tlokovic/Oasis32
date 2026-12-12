/*
 * ============================================================================
 * Oasis32 `.pack` v1 Library (`oasis32_pack`) — Tier 1 Pure Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Hermetic RAM-only unit tests for `lib/pack/src/pack_format.S`:
 *   - pack_crc32_update
 *   - pack_header_encode / pack_header_validate
 *   - pack_entry_encode / pack_entry_decode
 *   - pack_validate_rel_path
 * ============================================================================
 */

#include "pack_format.h"
#include "test_harness.h"

.section .text

.global test_pack_unit
.type   test_pack_unit, @function
test_pack_unit:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    /* ------------------------------------------------------------------------
     * 1. pack_crc32_update (empty, standard vector "123456789", incremental)
     * ------------------------------------------------------------------------ */
    li      a0, -1
    la      a1, str_crc_vec
    li      a2, 0
    TEST_CALL pack_crc32_update
    not     a0, a0
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_crc_empty

    li      a0, -1
    la      a1, str_crc_vec
    li      a2, 9
    TEST_CALL pack_crc32_update
    not     a0, a0
    TEST_ASSERT_EQ_IMM a0, 0xCBF43926, str_lbl_crc_vec

    /* Incremental: "1234" then "56789" */
    li      a0, -1
    la      a1, str_crc_vec
    li      a2, 4
    TEST_CALL pack_crc32_update
    la      a1, str_crc_vec
    addi    a1, a1, 4
    li      a2, 5
    TEST_CALL pack_crc32_update
    not     a0, a0
    TEST_ASSERT_EQ_IMM a0, 0xCBF43926, str_lbl_crc_chain

    /* ------------------------------------------------------------------------
     * 2. pack_header_encode & pack_header_validate
     * ------------------------------------------------------------------------ */
    la      s0, pack_ut_hdr
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE
    call    test_canary_init

    /* 2.1 Empty archive round-trip */
    mv      a0, s0
    li      a1, 0                       /* flags */
    li      a2, 0                       /* stored_size */
    li      a3, 0                       /* uncomp_size */
    li      a4, 0                       /* payload_crc32 */
    li      a5, 0                       /* entry_count */
    TEST_CALL pack_header_encode
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_he_empty

    mv      a0, s0
    li      a1, PACK_HEADER_SIZE
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_hv_empty_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_lbl_hv_empty_flg
    TEST_ASSERT_EQ_IMM a2, 0, str_lbl_hv_empty_st
    TEST_ASSERT_EQ_IMM a3, 0, str_lbl_hv_empty_uc
    TEST_ASSERT_EQ_IMM a4, 0, str_lbl_hv_empty_crc
    TEST_ASSERT_EQ_IMM a5, 0, str_lbl_hv_empty_cnt

    /* 2.2 Non-empty archive with PACK_FLAG_UNPACK_AT_ROOT */
    mv      a0, s0
    li      a1, PACK_FLAG_UNPACK_AT_ROOT
    li      a2, 1024
    li      a3, 1024
    li      a4, 0x12345678
    li      a5, 5
    TEST_CALL pack_header_encode
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_he_root

    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 1024
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_hv_root_rc
    TEST_ASSERT_EQ_IMM a1, PACK_FLAG_UNPACK_AT_ROOT, str_lbl_hv_root_flg
    TEST_ASSERT_EQ_IMM a2, 1024, str_lbl_hv_root_st
    TEST_ASSERT_EQ_IMM a3, 1024, str_lbl_hv_root_uc
    TEST_ASSERT_EQ_IMM a4, 0x12345678, str_lbl_hv_root_crc
    TEST_ASSERT_EQ_IMM a5, 5, str_lbl_hv_root_cnt

    /* 2.3 Encode rejects unknown flags */
    mv      a0, s0
    li      a1, 0x0002
    li      a2, 0
    li      a3, 0
    li      a4, 0
    li      a5, 0
    TEST_CALL pack_header_encode
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_FLAGS, str_lbl_he_bad_flg

    /* 2.4 Validate: bit-flip in unpack_at_root flag caught by header_crc32! */
    lhu     t0, PACK_HEADER_OFF_FLAGS(s0)
    xori    t0, t0, PACK_FLAG_UNPACK_AT_ROOT
    sh      t0, PACK_HEADER_OFF_FLAGS(s0)
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 1024
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_HDR_CRC, str_lbl_hv_flip_flg
    /* Restore flags */
    lhu     t0, PACK_HEADER_OFF_FLAGS(s0)
    xori    t0, t0, PACK_FLAG_UNPACK_AT_ROOT
    sh      t0, PACK_HEADER_OFF_FLAGS(s0)

    /* 2.5 Validate: corrupted header_crc32 */
    lw      t0, PACK_HEADER_OFF_HDR_CRC(s0)
    xori    t0, t0, 1
    sw      t0, PACK_HEADER_OFF_HDR_CRC(s0)
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 1024
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_HDR_CRC, str_lbl_hv_bad_hcrc
    lw      t0, PACK_HEADER_OFF_HDR_CRC(s0)
    xori    t0, t0, 1
    sw      t0, PACK_HEADER_OFF_HDR_CRC(s0)

    /* 2.6 Validate: size mismatches (avail < 32, truncated, trailing) */
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE - 1
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_SIZE, str_lbl_hv_avail_lt32

    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 1023
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_SIZE, str_lbl_hv_trunc

    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 1025
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_SIZE, str_lbl_hv_trail

    /* 2.7 Validate: uncomp_size != stored_size for method == 0 */
    mv      a0, s0
    li      a1, 0
    li      a2, 100
    li      a3, 200                     /* mismatch */
    li      a4, 0
    li      a5, 1
    TEST_CALL pack_header_encode
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 100
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_SIZE, str_lbl_hv_uncomp_mis

    /* 2.8 Validate: bad magic, version, method, flags, reserved */
    sw      zero, PACK_HEADER_OFF_MAGIC(s0)
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 100
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_MAGIC, str_lbl_hv_magic

    li      t0, PACK_HEADER_MAGIC
    sw      t0, PACK_HEADER_OFF_MAGIC(s0)
    li      t0, 2
    sb      t0, PACK_HEADER_OFF_VERSION(s0)
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 100
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_VERSION, str_lbl_hv_ver

    li      t0, PACK_FORMAT_VERSION
    sb      t0, PACK_HEADER_OFF_VERSION(s0)
    li      t0, 1
    sb      t0, PACK_HEADER_OFF_METHOD(s0)
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 100
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_METHOD, str_lbl_hv_method

    sb      zero, PACK_HEADER_OFF_METHOD(s0)
    li      t0, 0x0002
    sh      t0, PACK_HEADER_OFF_FLAGS(s0)
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 100
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_FLAGS, str_lbl_hv_flags

    sh      zero, PACK_HEADER_OFF_FLAGS(s0)
    li      t0, 1
    sw      t0, PACK_HEADER_OFF_RESERVED(s0)
    mv      a0, s0
    li      a1, PACK_HEADER_SIZE + 100
    TEST_CALL pack_header_validate
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_FLAGS, str_lbl_hv_rsv

    mv      a0, s0
    li      a1, PACK_HEADER_SIZE
    la      a2, str_lbl_hdr_canary
    call    test_canary_check

    /* ------------------------------------------------------------------------
     * 3. pack_entry_encode & pack_entry_decode
     * ------------------------------------------------------------------------ */
    la      s0, pack_ut_ent
    mv      a0, s0
    li      a1, PACK_ENTRY_HDR_SIZE
    call    test_canary_init

    /* 3.1 File entry round-trip */
    mv      a0, s0
    li      a1, PACK_ENTRY_TYPE_FILE
    li      a2, 12
    li      a3, 0x54584554              /* "TEXT" */
    li      a4, 4096
    TEST_CALL pack_entry_encode
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_ee_file

    mv      a0, s0
    TEST_CALL pack_entry_decode
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_ed_file_rc
    TEST_ASSERT_EQ_IMM a1, PACK_ENTRY_TYPE_FILE, str_lbl_ed_file_t
    TEST_ASSERT_EQ_IMM a2, 12, str_lbl_ed_file_pl
    TEST_ASSERT_EQ_IMM a3, 0x54584554, str_lbl_ed_file_ft
    TEST_ASSERT_EQ_IMM a4, 4096, str_lbl_ed_file_sz

    /* 3.2 Directory entry round-trip (max path_len = 255) */
    mv      a0, s0
    li      a1, PACK_ENTRY_TYPE_DIR
    li      a2, 255
    li      a3, 0
    li      a4, 0
    TEST_CALL pack_entry_encode
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_ee_dir

    mv      a0, s0
    TEST_CALL pack_entry_decode
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_ed_dir_rc
    TEST_ASSERT_EQ_IMM a1, PACK_ENTRY_TYPE_DIR, str_lbl_ed_dir_t
    TEST_ASSERT_EQ_IMM a2, 255, str_lbl_ed_dir_pl
    TEST_ASSERT_EQ_IMM a3, 0, str_lbl_ed_dir_ft
    TEST_ASSERT_EQ_IMM a4, 0, str_lbl_ed_dir_sz

    /* 3.3 Encode rejections */
    mv      a0, s0; li a1, 2; li a2, 4; li a3, 0; li a4, 0
    TEST_CALL pack_entry_encode
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_ENTRY, str_lbl_ee_bad_type

    mv      a0, s0; li a1, PACK_ENTRY_TYPE_FILE; li a2, 0; li a3, 0; li a4, 0
    TEST_CALL pack_entry_encode
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_ENTRY, str_lbl_ee_plen0

    mv      a0, s0; li a1, PACK_ENTRY_TYPE_FILE; li a2, 256; li a3, 0; li a4, 0
    TEST_CALL pack_entry_encode
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_ENTRY, str_lbl_ee_plen256

    mv      a0, s0; li a1, PACK_ENTRY_TYPE_DIR; li a2, 3; li a3, 1; li a4, 0
    TEST_CALL pack_entry_encode
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_ENTRY, str_lbl_ee_dir_ft

    mv      a0, s0; li a1, PACK_ENTRY_TYPE_DIR; li a2, 3; li a3, 0; li a4, 1
    TEST_CALL pack_entry_encode
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_SIZE, str_lbl_ee_dir_sz

    /* 3.4 Decode rejections (non-zero entry_flags, dir data_size != 0) */
    li      t0, 1
    sb      t0, PACK_ENTRY_OFF_FLAGS(s0)
    mv      a0, s0
    TEST_CALL pack_entry_decode
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_ENTRY, str_lbl_ed_bad_flg
    sb      zero, PACK_ENTRY_OFF_FLAGS(s0)

    li      t0, 10
    sw      t0, PACK_ENTRY_OFF_DATA_SIZE(s0)
    mv      a0, s0
    TEST_CALL pack_entry_decode
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_SIZE, str_lbl_ed_bad_dsz

    mv      a0, s0
    li      a1, PACK_ENTRY_HDR_SIZE
    la      a2, str_lbl_ent_canary
    call    test_canary_check

    /* ------------------------------------------------------------------------
     * 4. pack_validate_rel_path
     * ------------------------------------------------------------------------ */
    /* Valid paths */
    la      a0, str_vp_a; li a1, 1
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_vp_a

    la      a0, str_vp_deep; li a1, 12
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_vp_deep

    la      a0, str_vp_dots_ok; li a1, 19
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_vp_dots_ok

    /* 47-byte component -> OK; 48-byte component -> BAD_PATH */
    la      s1, pack_ut_path
    mv      a0, s1
    li      a1, 256
    call    test_canary_init

    mv      t0, s1
    li      t1, 48
    li      t2, 'a'
1:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, -1
    bnez    t1, 1b

    mv      a0, s1; li a1, 47
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_vp_c47

    mv      a0, s1; li a1, 48
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_c48

    /* 255-byte multi-component path (47/47/47/47/47/15 = 255) -> OK; 256 -> BAD */
    mv      t0, s1
    li      t1, 256
    li      t2, 'x'
2:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, -1
    bnez    t1, 2b
    li      t2, '/'
    sb      t2, 47(s1)
    sb      t2, 95(s1)
    sb      t2, 143(s1)
    sb      t2, 191(s1)
    sb      t2, 239(s1)

    mv      a0, s1; li a1, 255
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_OK, str_lbl_vp_p255

    mv      a0, s1; li a1, 256
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_p256

    /* Invalid paths */
    li      a0, 0; li a1, 1
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_null

    la      a0, str_vp_a; li a1, 0
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_empty

    la      a0, str_vp_lead; li a1, 2
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_lead

    la      a0, str_vp_trail; li a1, 2
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_trail

    la      a0, str_vp_dbl; li a1, 4
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_dbl

    la      a0, str_vp_dot; li a1, 1
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_dot

    la      a0, str_vp_dotdot; li a1, 2
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_dotdot

    la      a0, str_vp_mid_dot; li a1, 5
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_mid_dot

    la      a0, str_vp_mid_dd; li a1, 6
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_mid_dd

    la      a0, str_vp_nul; li a1, 3
    TEST_CALL pack_validate_rel_path
    TEST_ASSERT_EQ_IMM a0, PACK_ERR_BAD_PATH, str_lbl_vp_nul

    mv      a0, s1
    li      a1, 256
    la      a2, str_lbl_path_canary
    call    test_canary_check

    la      a0, str_pass_pack
    call    test_pass

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_pack_unit, . - test_pack_unit

.section .rodata
str_pass_pack:          .asciz "Tier 1 (pack): crc32, hdr codec, entry codec, rel_path"
str_crc_vec:            .ascii "123456789"
str_vp_a:               .ascii "a"
str_vp_deep:            .ascii "dir/file.txt"
str_vp_dots_ok:         .ascii ".hid/.../..foo/a./b"
str_vp_lead:            .ascii "/a"
str_vp_trail:           .ascii "a/"
str_vp_dbl:             .ascii "a//b"
str_vp_dot:             .ascii "."
str_vp_dotdot:          .ascii ".."
str_vp_mid_dot:         .ascii "a/./b"
str_vp_mid_dd:          .ascii "a/../b"
str_vp_nul:             .byte  'a', 0, 'b'

str_lbl_crc_empty:      .asciz "pack: crc32 empty"
str_lbl_crc_vec:        .asciz "pack: crc32 123456789"
str_lbl_crc_chain:      .asciz "pack: crc32 chained"
str_lbl_he_empty:       .asciz "pack: hdr enc empty"
str_lbl_hv_empty_rc:    .asciz "pack: hdr val empty rc"
str_lbl_hv_empty_flg:   .asciz "pack: hdr val empty flg"
str_lbl_hv_empty_st:    .asciz "pack: hdr val empty st"
str_lbl_hv_empty_uc:    .asciz "pack: hdr val empty uc"
str_lbl_hv_empty_crc:   .asciz "pack: hdr val empty crc"
str_lbl_hv_empty_cnt:   .asciz "pack: hdr val empty cnt"
str_lbl_he_root:        .asciz "pack: hdr enc root"
str_lbl_hv_root_rc:     .asciz "pack: hdr val root rc"
str_lbl_hv_root_flg:    .asciz "pack: hdr val root flg"
str_lbl_hv_root_st:     .asciz "pack: hdr val root st"
str_lbl_hv_root_uc:     .asciz "pack: hdr val root uc"
str_lbl_hv_root_crc:    .asciz "pack: hdr val root crc"
str_lbl_hv_root_cnt:    .asciz "pack: hdr val root cnt"
str_lbl_he_bad_flg:     .asciz "pack: hdr enc bad flags"
str_lbl_hv_flip_flg:    .asciz "pack: hdr val flip flag crc"
str_lbl_hv_bad_hcrc:    .asciz "pack: hdr val bad hcrc"
str_lbl_hv_avail_lt32:  .asciz "pack: hdr val avail < 32"
str_lbl_hv_trunc:       .asciz "pack: hdr val truncated"
str_lbl_hv_trail:       .asciz "pack: hdr val trailing"
str_lbl_hv_uncomp_mis:  .asciz "pack: hdr val uncomp != stored"
str_lbl_hv_magic:       .asciz "pack: hdr val bad magic"
str_lbl_hv_ver:         .asciz "pack: hdr val bad version"
str_lbl_hv_method:      .asciz "pack: hdr val bad method"
str_lbl_hv_flags:       .asciz "pack: hdr val bad flags"
str_lbl_hv_rsv:         .asciz "pack: hdr val nonzero rsv"
str_lbl_hdr_canary:     .asciz "pack: hdr canary"
str_lbl_ee_file:        .asciz "pack: ent enc file"
str_lbl_ed_file_rc:     .asciz "pack: ent dec file rc"
str_lbl_ed_file_t:      .asciz "pack: ent dec file type"
str_lbl_ed_file_pl:     .asciz "pack: ent dec file plen"
str_lbl_ed_file_ft:     .asciz "pack: ent dec file fourcc"
str_lbl_ed_file_sz:     .asciz "pack: ent dec file size"
str_lbl_ee_dir:         .asciz "pack: ent enc dir"
str_lbl_ed_dir_rc:      .asciz "pack: ent dec dir rc"
str_lbl_ed_dir_t:       .asciz "pack: ent dec dir type"
str_lbl_ed_dir_pl:      .asciz "pack: ent dec dir plen"
str_lbl_ed_dir_ft:      .asciz "pack: ent dec dir fourcc"
str_lbl_ed_dir_sz:      .asciz "pack: ent dec dir size"
str_lbl_ee_bad_type:    .asciz "pack: ent enc bad type"
str_lbl_ee_plen0:       .asciz "pack: ent enc plen 0"
str_lbl_ee_plen256:     .asciz "pack: ent enc plen 256"
str_lbl_ee_dir_ft:      .asciz "pack: ent enc dir fourcc"
str_lbl_ee_dir_sz:      .asciz "pack: ent enc dir size"
str_lbl_ed_bad_flg:     .asciz "pack: ent dec bad flags"
str_lbl_ed_bad_dsz:     .asciz "pack: ent dec dir nonzero sz"
str_lbl_ent_canary:     .asciz "pack: ent canary"
str_lbl_vp_a:           .asciz "pack: path 'a'"
str_lbl_vp_deep:        .asciz "pack: path 'dir/file.txt'"
str_lbl_vp_dots_ok:     .asciz "pack: path valid dots"
str_lbl_vp_c47:         .asciz "pack: path comp 47B"
str_lbl_vp_c48:         .asciz "pack: path comp 48B"
str_lbl_vp_p255:        .asciz "pack: path 255B"
str_lbl_vp_p256:        .asciz "pack: path 256B"
str_lbl_vp_null:        .asciz "pack: path NULL"
str_lbl_vp_empty:       .asciz "pack: path empty"
str_lbl_vp_lead:        .asciz "pack: path leading /"
str_lbl_vp_trail:       .asciz "pack: path trailing /"
str_lbl_vp_dbl:         .asciz "pack: path //"
str_lbl_vp_dot:         .asciz "pack: path '.'"
str_lbl_vp_dotdot:      .asciz "pack: path '..'"
str_lbl_vp_mid_dot:     .asciz "pack: path a/./b"
str_lbl_vp_mid_dd:      .asciz "pack: path a/../b"
str_lbl_vp_nul:         .asciz "pack: path embedded NUL"
str_lbl_path_canary:    .asciz "pack: path canary"

.section .bss
    TEST_GUARDED_BUF pack_ut_hdr, PACK_HEADER_SIZE
    TEST_GUARDED_BUF pack_ut_ent, PACK_ENTRY_HDR_SIZE
    TEST_GUARDED_BUF pack_ut_path, 256
