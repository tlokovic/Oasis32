/*
 * ============================================================================
 * Oasis32 DOS Utility Library (`oasis32_dos_util`) — Tier 1 Pure Unit Tests
 * ============================================================================
 * Linked into `disks/test_suite` (never linked into production targets).
 * Hermetic RAM-only unit tests for the pure helpers in `lib/dos/src/dos_util.S`:
 *   - dos_util_err_str
 *   - dos_util_path_basename
 *   - dos_util_path_is_same_or_ancestor
 *   - dos_util_path_same_parent
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/boot_header.h"
#include "dos_abi.h"
#include "dos_util.h"
#include "oafs.h"
#include "path.h"
#include "test_harness.h"

.section .text

.global test_dos_util_unit
.type   test_dos_util_unit, @function
test_dos_util_unit:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    /* ------------------------------------------------------------------------
     * 1. dos_util_err_str
     * ------------------------------------------------------------------------ */
    li      a0, OAFS_ERR_NOT_FOUND
    TEST_CALL dos_util_err_str
    la      a1, str_exp_not_found
    la      a2, str_lbl_err_nf
    call    test_assert_streq

    li      a0, OAFS_ERR_EXISTS
    TEST_CALL dos_util_err_str
    la      a1, str_exp_exists
    la      a2, str_lbl_err_ex
    call    test_assert_streq

    li      a0, OAFS_ERR_NO_SPACE
    TEST_CALL dos_util_err_str
    la      a1, str_exp_no_space
    la      a2, str_lbl_err_ns
    call    test_assert_streq

    li      a0, OAFS_ERR_NOT_EMPTY
    TEST_CALL dos_util_err_str
    la      a1, str_exp_not_empty
    la      a2, str_lbl_err_ne
    call    test_assert_streq

    li      a0, OAFS_ERR_CORRUPT
    TEST_CALL dos_util_err_str
    la      a1, str_exp_corrupt
    la      a2, str_lbl_err_co
    call    test_assert_streq

    li      a0, OAFS_ERR_READ_ONLY
    TEST_CALL dos_util_err_str
    la      a1, str_exp_ro
    la      a2, str_lbl_err_ro
    call    test_assert_streq

    li      a0, ERR_NO_DEVICE
    TEST_CALL dos_util_err_str
    la      a1, str_exp_no_dev
    la      a2, str_lbl_err_nd
    call    test_assert_streq

    li      a0, ERR_IO
    TEST_CALL dos_util_err_str
    la      a1, str_exp_io
    la      a2, str_lbl_err_io
    call    test_assert_streq

    li      a0, PATH_ERR_TOO_LONG
    TEST_CALL dos_util_err_str
    la      a1, str_exp_too_long
    la      a2, str_lbl_err_tl
    call    test_assert_streq

    /* Note: OAFS_ERR_NOT_OAFS (-16) shares numeric code with PATH_ERR_TOO_LONG */
    li      a0, OAFS_ERR_NOT_OAFS
    TEST_CALL dos_util_err_str
    la      a1, str_exp_too_long
    la      a2, str_lbl_err_not_oafs
    call    test_assert_streq

    li      a0, ERR_INVALID_ARG
    TEST_CALL dos_util_err_str
    la      a1, str_exp_invalid
    la      a2, str_lbl_err_inv
    call    test_assert_streq

    li      a0, -999
    TEST_CALL dos_util_err_str
    la      a1, str_exp_invalid
    la      a2, str_lbl_err_unk
    call    test_assert_streq

    /* ------------------------------------------------------------------------
     * 2. dos_util_path_basename
     * ------------------------------------------------------------------------ */
    la      a0, str_p_root
    TEST_CALL dos_util_path_basename
    la      a1, str_empty
    la      a2, str_lbl_base_root
    call    test_assert_streq

    la      a0, str_p_foo
    TEST_CALL dos_util_path_basename
    la      a1, str_exp_foo
    la      a2, str_lbl_base_foo
    call    test_assert_streq

    la      a0, str_p_deep
    TEST_CALL dos_util_path_basename
    la      a1, str_exp_c_txt
    la      a2, str_lbl_base_deep
    call    test_assert_streq

    /* ------------------------------------------------------------------------
     * 3. dos_util_path_is_same_or_ancestor
     * ------------------------------------------------------------------------ */
    la      a0, str_p_root
    la      a1, str_p_root
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_rr

    la      a0, str_p_root
    la      a1, str_p_ab
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_rchild

    la      a0, str_p_a
    la      a1, str_p_a
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_same

    la      a0, str_p_a
    la      a1, str_p_ab
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_child

    la      a0, str_p_a
    la      a1, str_p_deep
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_anc_deep

    la      a0, str_p_a
    la      a1, str_p_a_prefix_trap
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_anc_prefix

    la      a0, str_p_ab
    la      a1, str_p_a
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_anc_rev

    la      a0, str_p_a
    la      a1, str_p_root
    TEST_CALL dos_util_path_is_same_or_ancestor
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_anc_aroot

    /* ------------------------------------------------------------------------
     * 4. dos_util_path_same_parent
     * ------------------------------------------------------------------------ */
    la      a0, str_p_a
    la      a1, str_p_foo
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_sp_root

    la      a0, str_p_dir_a
    la      a1, str_p_dir_b
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 1, str_lbl_sp_dir

    la      a0, str_p_dir_a
    la      a1, str_p_a
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_sp_diff_depth

    la      a0, str_p_dir1_a
    la      a1, str_p_dir2_a
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_sp_diff_name

    la      a0, str_p_d_a
    la      a1, str_p_dd_a
    TEST_CALL dos_util_path_same_parent
    TEST_ASSERT_EQ_IMM a0, 0, str_lbl_sp_prefix

    /* ------------------------------------------------------------------------
     * 5. dos_validate_img_header (boot image "OA32" & DOS exe "OAEX")
     * ------------------------------------------------------------------------ */
    la      s0, dos_ut_hdr
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE
    call    test_canary_init

    /* 5.1 Valid boot image (exact size) + verify a1..a4 outputs */
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE
    call    test_memzero
    li      t0, BOOT_HEADER_MAGIC
    sw      t0, BOOT_HEADER_OFF_MAGIC(s0)
    li      t0, USER_RAM_BASE
    sw      t0, BOOT_HEADER_OFF_LOAD_ADDR(s0)
    li      t0, USER_RAM_BASE + 4
    sw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    li      t0, 128
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    li      t0, 0x12345678
    sw      t0, BOOT_HEADER_OFF_CRC32(s0)

    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE + 128
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_OK, str_lbl_ih_boot_ok
    TEST_ASSERT_EQ_IMM a1, USER_RAM_BASE, str_lbl_ih_boot_la
    TEST_ASSERT_EQ_IMM a2, USER_RAM_BASE + 4, str_lbl_ih_boot_ea
    TEST_ASSERT_EQ_IMM a3, 128, str_lbl_ih_boot_sz
    TEST_ASSERT_EQ_IMM a4, 0x12345678, str_lbl_ih_boot_crc

    /* 5.2 Valid bundled boot image (file_size > 32 + payload_size) */
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE + 128 + 4096
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_OK, str_lbl_ih_boot_bundle

    /* 5.2b Boot image non-zero reserved bytes (offsets 20..31) accepted */
    li      t0, 0xDEADBEEF
    sw      t0, 20(s0)
    sw      t0, 24(s0)
    sw      t0, 28(s0)
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE + 128
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_OK, str_lbl_ih_boot_rsv
    sw      zero, 20(s0)
    sw      zero, 24(s0)
    sw      zero, 28(s0)

    /* 5.3 Boot image wrong magic ("OAEX") -> DOS_IMG_HDR_BAD_MAGIC */
    li      t0, DOS_EXE_HEADER_MAGIC
    sw      t0, BOOT_HEADER_OFF_MAGIC(s0)
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE + 128
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_MAGIC, str_lbl_ih_boot_magic
    li      t0, BOOT_HEADER_MAGIC
    sw      t0, BOOT_HEADER_OFF_MAGIC(s0)

    /* 5.4 Boot image payload_size == 0 / file_size == 32 -> BAD_SIZE */
    sw      zero, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE + 128
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_SIZE, str_lbl_ih_boot_sz0

    li      t0, 128
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_SIZE, str_lbl_ih_boot_fs32

    /* 5.5 Boot image 32-bit wrap-around -> BAD_SIZE */
    li      t0, 0xFFFFFFE0
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    mv      a0, s0
    li      a1, 64
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_SIZE, str_lbl_ih_boot_wrap1

    li      t0, 0xFFFFFFFF
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    mv      a0, s0
    li      a1, 0xFFFFFFFF
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_SIZE, str_lbl_ih_boot_wrap2

    /* 5.6 Boot image load_addr out of range -> BAD_RANGE */
    li      t0, 128
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    li      t0, USER_RAM_BASE - 4
    sw      t0, BOOT_HEADER_OFF_LOAD_ADDR(s0)
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE + 128
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_RANGE, str_lbl_ih_boot_rng_lo

    li      t0, USER_STACK_TOP - 64
    sw      t0, BOOT_HEADER_OFF_LOAD_ADDR(s0)
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE + 128
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_RANGE, str_lbl_ih_boot_rng_hi

    /* 5.7 Boot image entry_addr odd / == USER_STACK_TOP -> BAD_ENTRY */
    li      t0, USER_RAM_BASE
    sw      t0, BOOT_HEADER_OFF_LOAD_ADDR(s0)
    li      t0, USER_RAM_BASE + 1
    sw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE + 128
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_ENTRY, str_lbl_ih_boot_ent_odd

    li      t0, USER_STACK_TOP
    sw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE + 128
    li      a2, 0
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_ENTRY, str_lbl_ih_boot_ent_hi

    /* 5.8 Valid DOS executable ("OAEX", exact size) + verify all a1..a4 outputs */
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE
    call    test_memzero
    li      t0, DOS_EXE_HEADER_MAGIC
    sw      t0, BOOT_HEADER_OFF_MAGIC(s0)
    li      t0, DOS_EXE_RAM_BASE
    sw      t0, BOOT_HEADER_OFF_LOAD_ADDR(s0)
    li      t0, DOS_EXE_RAM_BASE + 8
    sw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    li      t0, 256
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    li      t0, 0x89ABCDEF
    sw      t0, BOOT_HEADER_OFF_CRC32(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 256
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_OK, str_lbl_ih_exe_ok
    TEST_ASSERT_EQ_IMM a1, DOS_EXE_RAM_BASE, str_lbl_ih_exe_la
    TEST_ASSERT_EQ_IMM a2, DOS_EXE_RAM_BASE + 8, str_lbl_ih_exe_ea
    TEST_ASSERT_EQ_IMM a3, 256, str_lbl_ih_exe_sz
    TEST_ASSERT_EQ_IMM a4, 0x89ABCDEF, str_lbl_ih_exe_crc

    /* 5.8b DOS exe non-zero reserved bytes (offsets 20..31) accepted */
    li      t0, 0xCAFEBABE
    sw      t0, 20(s0)
    sw      t0, 24(s0)
    sw      t0, 28(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 256
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_OK, str_lbl_ih_exe_rsv
    sw      zero, 20(s0)
    sw      zero, 24(s0)
    sw      zero, 28(s0)

    /* 5.9 DOS exe wrong magic ("OA32") -> BAD_MAGIC */
    li      t0, BOOT_HEADER_MAGIC
    sw      t0, BOOT_HEADER_OFF_MAGIC(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 256
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_MAGIC, str_lbl_ih_exe_magic
    li      t0, DOS_EXE_HEADER_MAGIC
    sw      t0, BOOT_HEADER_OFF_MAGIC(s0)

    /* 5.10 DOS exe trailing bytes allowed (file_size > 32 + payload_size) -> OK */
    li      t0, 256
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 257
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_OK, str_lbl_ih_exe_trail
    TEST_ASSERT_EQ_IMM a3, 256, str_lbl_ih_exe_trail_sz

    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 256 + 4096
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_OK, str_lbl_ih_exe_trail2

    /* 5.10b DOS exe bad sizes: payload_size==0, truncated, wrap -> BAD_SIZE */
    sw      zero, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_SIZE, str_lbl_ih_exe_sz0

    li      t0, 256
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 255
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_SIZE, str_lbl_ih_exe_trunc

    li      t0, 0xFFFFFFE0
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    mv      a0, s0
    li      a1, 0
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_SIZE, str_lbl_ih_exe_wrap1

    li      t0, 0xFFFFFFFC
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    mv      a0, s0
    li      a1, 28
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_SIZE, str_lbl_ih_exe_wrap2

    /* 5.11 DOS exe load_addr out of range (isolated from entry_addr) -> BAD_RANGE */
    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE
    call    test_memzero
    li      t0, DOS_EXE_HEADER_MAGIC
    sw      t0, BOOT_HEADER_OFF_MAGIC(s0)
    li      t0, 256
    sw      t0, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    li      t0, USER_RAM_BASE
    sw      t0, BOOT_HEADER_OFF_LOAD_ADDR(s0)
    li      t0, USER_RAM_BASE + 8           /* valid relative to load_addr */
    sw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 256
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_RANGE, str_lbl_ih_exe_rng_dos

    /* Upper-RAM overflow: load_addr + payload_size > USER_STACK_TOP -> BAD_RANGE */
    li      t0, USER_STACK_TOP - 64
    sw      t0, BOOT_HEADER_OFF_LOAD_ADDR(s0)
    li      t0, USER_STACK_TOP - 60
    sw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 256
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_RANGE, str_lbl_ih_exe_rng_hi

    /* 5.12 DOS exe entry_addr invalid (odd, == load_end, < load_addr) -> BAD_ENTRY */
    li      t0, DOS_EXE_RAM_BASE
    sw      t0, BOOT_HEADER_OFF_LOAD_ADDR(s0)
    li      t0, DOS_EXE_RAM_BASE + 1
    sw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 256
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_ENTRY, str_lbl_ih_exe_ent_odd

    li      t0, DOS_EXE_RAM_BASE + 256
    sw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 256
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_ENTRY, str_lbl_ih_exe_ent_end

    li      t0, DOS_EXE_RAM_BASE - 2
    sw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    mv      a0, s0
    li      a1, DOS_EXE_HEADER_SIZE + 256
    li      a2, 1
    TEST_CALL dos_validate_img_header
    TEST_ASSERT_EQ_IMM a0, DOS_IMG_HDR_BAD_ENTRY, str_lbl_ih_exe_ent_lo

    mv      a0, s0
    li      a1, BOOT_HEADER_SIZE
    la      a2, str_lbl_ih_canary
    call    test_canary_check

    /* ------------------------------------------------------------------------
     * 6. dos_cmdq_pop_line (/tmp/cmdqueue line popper)
     * ------------------------------------------------------------------------ */
    la      s0, dos_ut_cmdq
    mv      a0, s0
    li      a1, 16
    call    test_canary_init

    /* 6.1 Empty buffer -> (0, 0) */
    la      a0, str_cq_ws_only
    li      a1, 0
    mv      a2, s0
    li      a3, 16
    TEST_CALL dos_cmdq_pop_line
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_POP_EMPTY, str_lbl_cq_empty_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_lbl_cq_empty_off

    /* 6.2 Whitespace-only lines -> (DOS_CMDQ_POP_EMPTY, len) */
    la      a0, str_cq_ws_only
    li      a1, 9
    mv      a2, s0
    li      a3, 16
    TEST_CALL dos_cmdq_pop_line
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_POP_EMPTY, str_lbl_cq_ws_rc
    TEST_ASSERT_EQ_IMM a1, 9, str_lbl_cq_ws_off

    /* 6.3 Leading blanks + CRLF + 2nd line without trailing '\n' (len 18) */
    la      a0, str_cq_multi
    li      a1, 18
    mv      a2, s0
    li      a3, 16
    TEST_CALL dos_cmdq_pop_line
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_POP_OK, str_lbl_cq_m1_rc
    TEST_ASSERT_EQ_IMM a1, 10, str_lbl_cq_m1_off
    mv      a0, s0
    la      a1, str_cq_exp_ls
    la      a2, str_lbl_cq_m1_str
    call    test_assert_streq

    /* Pop 2nd line from remaining slice (buf + 10, len = 8) */
    la      a0, str_cq_multi
    addi    a0, a0, 10
    li      a1, 8
    mv      a2, s0
    li      a3, 16
    TEST_CALL dos_cmdq_pop_line
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_POP_OK, str_lbl_cq_m2_rc
    TEST_ASSERT_EQ_IMM a1, 8, str_lbl_cq_m2_off
    mv      a0, s0
    la      a1, str_cq_exp_pwd
    la      a2, str_lbl_cq_m2_str
    call    test_assert_streq

    /* 6.4 Exact capacity fit (len 15 with cap 16) -> OK; overflow (len 16) -> TOO_LONG */
    la      a0, str_cq_15
    li      a1, 15
    mv      a2, s0
    li      a3, 16
    TEST_CALL dos_cmdq_pop_line
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_POP_OK, str_lbl_cq_fit_rc
    TEST_ASSERT_EQ_IMM a1, 15, str_lbl_cq_fit_off
    mv      a0, s0
    la      a1, str_cq_15_z
    la      a2, str_lbl_cq_fit_str
    call    test_assert_streq

    la      a0, str_cq_16
    li      a1, 16
    mv      a2, s0
    li      a3, 16
    TEST_CALL dos_cmdq_pop_line
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_POP_TOO_LONG, str_lbl_cq_ovf_rc

    mv      a0, s0
    li      a1, 16
    la      a2, str_lbl_cq_canary
    call    test_canary_check

    /* ------------------------------------------------------------------------
     * 7. dos_argv_pack (packed argv arena + 16-byte-aligned user_sp)
     * ------------------------------------------------------------------------ */
    la      s0, dos_ut_argv_arena
    mv      a0, s0
    li      a1, 512
    call    test_canary_init
    addi    s1, s0, 512                 /* s1 = stack_top (16-byte aligned) */

    /* 7.1 argc == 0 (src_ptrs == NULL not dereferenced) */
    li      a0, 0
    li      a1, 0
    mv      a2, s1
    mv      a3, s0
    TEST_CALL dos_argv_pack
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_lbl_ap_0_rc
    addi    t0, s1, -4
    TEST_ASSERT_EQ a1, t0, str_lbl_ap_0_tbl
    addi    t0, s1, -16
    TEST_ASSERT_EQ a2, t0, str_lbl_ap_0_sp
    lw      t0, 0(a1)
    TEST_ASSERT_EQ_IMM t0, 0, str_lbl_ap_0_null

    /* 7.2 argc == 3 ("/dos/bin/cat", "-o", "") -> total 17 B, arena -20, tbl -36, sp -48 */
    la      s2, dos_ut_src_ptrs
    la      t0, str_ap_arg0
    sw      t0, 0(s2)
    la      t0, str_ap_arg1
    sw      t0, 4(s2)
    la      t0, str_empty
    sw      t0, 8(s2)

    mv      a0, s2
    li      a1, 3
    mv      a2, s1
    mv      a3, s0
    TEST_CALL dos_argv_pack
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_lbl_ap_3_rc
    addi    t0, s1, -36
    TEST_ASSERT_EQ a1, t0, str_lbl_ap_3_tbl
    addi    t0, s1, -48
    TEST_ASSERT_EQ a2, t0, str_lbl_ap_3_sp
    andi    t0, a2, 15
    TEST_ASSERT_EQ_IMM t0, 0, str_lbl_ap_3_align
    mv      s2, a1                      /* s2 = argv_table */
    lw      a0, 0(s2)
    la      a1, str_ap_arg0
    la      a2, str_lbl_ap_3_a0
    call    test_assert_streq
    lw      a0, 4(s2)
    la      a1, str_ap_arg1
    la      a2, str_lbl_ap_3_a1
    call    test_assert_streq
    lw      a0, 8(s2)
    la      a1, str_empty
    la      a2, str_lbl_ap_3_a2
    call    test_assert_streq
    lw      t0, 12(s2)
    TEST_ASSERT_EQ_IMM t0, 0, str_lbl_ap_3_null

    /* 7.3 Exact fit (min_addr == stack_top - 48) -> OK; 1 B tighter -> FAIL + no write */
    la      s2, dos_ut_src_ptrs
    mv      a0, s2
    li      a1, 3
    mv      a2, s1
    addi    a3, s1, -48
    TEST_CALL dos_argv_pack
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_lbl_ap_fit_rc
    addi    t0, s1, -48
    TEST_ASSERT_EQ a2, t0, str_lbl_ap_fit_sp

    /* Sentinel at stack_top - 4 must remain untouched when overlap fails */
    li      t0, 0xA5
    sb      t0, -4(s1)
    mv      a0, s2
    li      a1, 3
    mv      a2, s1
    addi    a3, s1, -47
    TEST_CALL dos_argv_pack
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_lbl_ap_ovf_rc
    lbu     t0, -4(s1)
    TEST_ASSERT_EQ_IMM t0, 0xA5, str_lbl_ap_ovf_nowr

    /* 7.4 argc == 8 with 255-byte argv[0] + 7 short args (270 B -> arena -272, tbl -308, sp -320) */
    la      t0, dos_ut_long_arg
    li      t1, 255
    li      t2, 'x'
.Lap_fill_255:
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, -1
    bnez    t1, .Lap_fill_255
    sb      zero, 0(t0)

    la      t0, dos_ut_long_arg
    sw      t0, 0(s2)
    la      t0, str_ap_a; sw t0, 4(s2)
    la      t0, str_ap_b; sw t0, 8(s2)
    la      t0, str_ap_c; sw t0, 12(s2)
    la      t0, str_ap_d; sw t0, 16(s2)
    la      t0, str_ap_e; sw t0, 20(s2)
    la      t0, str_ap_f; sw t0, 24(s2)
    la      t0, str_ap_g; sw t0, 28(s2)

    mv      a0, s2
    li      a1, 8
    mv      a2, s1
    mv      a3, s0
    TEST_CALL dos_argv_pack
    TEST_ASSERT_EQ_IMM a0, ERR_OK, str_lbl_ap_8_rc
    addi    t0, s1, -308
    TEST_ASSERT_EQ a1, t0, str_lbl_ap_8_tbl
    addi    t0, s1, -320
    TEST_ASSERT_EQ a2, t0, str_lbl_ap_8_sp
    mv      s2, a1
    lw      a0, 0(s2)
    la      a1, dos_ut_long_arg
    la      a2, str_lbl_ap_8_a0
    call    test_assert_streq
    lw      a0, 28(s2)
    la      a1, str_ap_g
    la      a2, str_lbl_ap_8_a7
    call    test_assert_streq
    lw      t0, 32(s2)
    TEST_ASSERT_EQ_IMM t0, 0, str_lbl_ap_8_null

    /* 7.5 Adversarial / overflow bounds */
    la      a0, dos_ut_src_ptrs
    li      a1, 1
    mv      a2, s1
    addi    a3, s1, 4                   /* min_addr > stack_top */
    TEST_CALL dos_argv_pack
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_lbl_ap_bad_bnd

    la      a0, dos_ut_src_ptrs
    li      a1, -1                      /* argc = 0xFFFFFFFF */
    mv      a2, s1
    mv      a3, s0
    TEST_CALL dos_argv_pack
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_lbl_ap_wrap1

    la      a0, dos_ut_src_ptrs
    li      a1, 0x40000000              /* (argc+1)*4 would wrap */
    mv      a2, s1
    mv      a3, s0
    TEST_CALL dos_argv_pack
    TEST_ASSERT_EQ_IMM a0, ERR_INVALID_ARG, str_lbl_ap_wrap2

    /* 7.6 Canary check on 512 B argv arena */
    mv      a0, s0
    li      a1, 512
    la      a2, str_lbl_ap_canary
    call    test_canary_check

    /* ------------------------------------------------------------------------
     * 8. dos_cmdq_split_semi (quote-aware semicolon command splitter)
     * ------------------------------------------------------------------------ */
    la      s0, dos_ut_split
    mv      a0, s0
    li      a1, 128
    call    test_canary_init

    /* 8.1 Single commands (no unquoted ';') -> SINGLE (0), len 0 */
    la      a0, str_empty
    mv      a1, s0
    li      a2, 128
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_SINGLE, str_lbl_cs_empty
    TEST_ASSERT_EQ_IMM a1, 0, str_lbl_cs_empty_len

    la      a0, str_cs_plain
    mv      a1, s0
    li      a2, 128
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_SINGLE, str_lbl_cs_plain

    la      a0, str_cs_quoted
    mv      a1, s0
    li      a2, 128
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_SINGLE, str_lbl_cs_quoted

    la      a0, str_cs_esc_q
    mv      a1, s0
    li      a2, 128
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_SINGLE, str_lbl_cs_esc_q

    la      a0, str_cs_unclosed
    mv      a1, s0
    li      a2, 128
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_SINGLE, str_lbl_cs_unclosed

    /* 8.2 Only empty/whitespace around ';' -> EMPTY (1), len 0 */
    la      a0, str_cs_only_semi
    mv      a1, s0
    li      a2, 128
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_EMPTY, str_lbl_cs_only_semi
    TEST_ASSERT_EQ_IMM a1, 0, str_lbl_cs_only_len

    /* 8.3 Multi-command with trimming */
    la      a0, str_cs_multi
    mv      a1, s0
    li      a2, 127
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_MULTI, str_lbl_cs_multi_rc
    TEST_ASSERT_EQ_IMM a1, 46, str_lbl_cs_multi_len
    add     t0, s0, a1
    sb      zero, 0(t0)
    mv      a0, s0
    la      a1, str_cs_multi_exp
    la      a2, str_lbl_cs_multi_str
    call    test_assert_streq

    /* 8.4 Escaped backslash before closing quote splits after quote */
    la      a0, str_cs_esc_bs
    mv      a1, s0
    li      a2, 127
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_MULTI, str_lbl_cs_esc_bs_rc
    add     t0, s0, a1
    sb      zero, 0(t0)
    mv      a0, s0
    la      a1, str_cs_esc_bs_exp
    la      a2, str_lbl_cs_esc_bs_str
    call    test_assert_streq

    /* 8.5 Leading, trailing, and repeated ';' */
    la      a0, str_cs_sparse
    mv      a1, s0
    li      a2, 127
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_MULTI, str_lbl_cs_sparse_rc
    TEST_ASSERT_EQ_IMM a1, 7, str_lbl_cs_sparse_len
    add     t0, s0, a1
    sb      zero, 0(t0)
    mv      a0, s0
    la      a1, str_cs_sparse_exp
    la      a2, str_lbl_cs_sparse_str
    call    test_assert_streq

    /* 8.6 Exact-fit (cap=4 for "a;b" -> "a\nb\n") vs 1B short (cap=3) vs cap=0 */
    la      a0, str_cs_ab
    mv      a1, s0
    li      a2, 4
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_MULTI, str_lbl_cs_fit_rc
    TEST_ASSERT_EQ_IMM a1, 4, str_lbl_cs_fit_len

    la      a0, str_cs_ab
    mv      a1, s0
    li      a2, 3
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_TOO_LONG, str_lbl_cs_ovf_rc
    TEST_ASSERT_EQ_IMM a1, 0, str_lbl_cs_ovf_len

    la      a0, str_cs_ab
    mv      a1, s0
    li      a2, 0
    TEST_CALL dos_cmdq_split_semi
    TEST_ASSERT_EQ_IMM a0, DOS_CMDQ_SPLIT_TOO_LONG, str_lbl_cs_cap0_rc

    /* 8.7 Canary check on 128 B split buffer */
    mv      a0, s0
    li      a1, 128
    la      a2, str_lbl_cs_canary
    call    test_canary_check

    la      a0, str_pass_dos_util
    call    test_pass

    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size test_dos_util_unit, . - test_dos_util_unit

.section .rodata
str_pass_dos_util:      .asciz "Tier 1 (dos_util): err_str, path utils, img_hdr, cmdq, argv_pack"

str_exp_not_found:      .asciz "Not found.\n"
str_exp_exists:         .asciz "Already exists.\n"
str_exp_no_space:       .asciz "Disk full.\n"
str_exp_not_empty:      .asciz "Directory not empty.\n"
str_exp_corrupt:        .asciz "Filesystem corrupt.\n"
str_exp_ro:             .asciz "Volume is read-only.\n"
str_exp_no_dev:         .asciz "No disk inserted.\n"
str_exp_io:             .asciz "Disk I/O error.\n"
str_exp_too_long:       .asciz "Path or name too long.\n"
str_exp_invalid:        .asciz "Invalid path or argument.\n"

str_empty:              .asciz ""
str_p_root:             .asciz "/"
str_p_foo:              .asciz "/foo"
str_exp_foo:            .asciz "foo"
str_p_deep:             .asciz "/a/b/c.txt"
str_exp_c_txt:          .asciz "c.txt"
str_p_a:                .asciz "/a"
str_p_ab:               .asciz "/a/b"
str_p_a_prefix_trap:    .asciz "/ab"
str_p_dir_a:            .asciz "/dir/a"
str_p_dir_b:            .asciz "/dir/b"
str_p_dir1_a:           .asciz "/dir1/a"
str_p_dir2_a:           .asciz "/dir2/a"
str_p_d_a:              .asciz "/d/a"
str_p_dd_a:             .asciz "/dd/a"

str_lbl_err_nf:         .asciz "dos_util_err_str(NOT_FOUND)"
str_lbl_err_ex:         .asciz "dos_util_err_str(EXISTS)"
str_lbl_err_ns:         .asciz "dos_util_err_str(NO_SPACE)"
str_lbl_err_ne:         .asciz "dos_util_err_str(NOT_EMPTY)"
str_lbl_err_co:         .asciz "dos_util_err_str(CORRUPT)"
str_lbl_err_ro:         .asciz "dos_util_err_str(READ_ONLY)"
str_lbl_err_nd:         .asciz "dos_util_err_str(NO_DEVICE)"
str_lbl_err_io:         .asciz "dos_util_err_str(ERR_IO)"
str_lbl_err_tl:         .asciz "dos_util_err_str(TOO_LONG)"
str_lbl_err_not_oafs:   .asciz "dos_util_err_str(NOT_OAFS=-16)"
str_lbl_err_inv:        .asciz "dos_util_err_str(INVALID_ARG)"
str_lbl_err_unk:        .asciz "dos_util_err_str(unknown)"
str_lbl_base_root:      .asciz "dos_util_path_basename(/)"
str_lbl_base_foo:       .asciz "dos_util_path_basename(/foo)"
str_lbl_base_deep:      .asciz "dos_util_path_basename(/a/b/c.txt)"
str_lbl_anc_rr:         .asciz "dos_util_path_is_same_or_ancestor(/,/)"
str_lbl_anc_rchild:     .asciz "dos_util_path_is_same_or_ancestor(/,/a/b)"
str_lbl_anc_same:       .asciz "dos_util_path_is_same_or_ancestor(/a,/a)"
str_lbl_anc_child:      .asciz "dos_util_path_is_same_or_ancestor(/a,/a/b)"
str_lbl_anc_deep:       .asciz "dos_util_path_is_same_or_ancestor(/a,/a/b/c.txt)"
str_lbl_anc_prefix:     .asciz "dos_util_path_is_same_or_ancestor(/a,/ab)"
str_lbl_anc_rev:        .asciz "dos_util_path_is_same_or_ancestor(/a/b,/a)"
str_lbl_anc_aroot:      .asciz "dos_util_path_is_same_or_ancestor(/a,/)"
str_lbl_sp_root:        .asciz "dos_util_path_same_parent(/a,/foo)"
str_lbl_sp_dir:         .asciz "dos_util_path_same_parent(/dir/a,/dir/b)"
str_lbl_sp_diff_depth:  .asciz "dos_util_path_same_parent(/dir/a,/a)"
str_lbl_sp_diff_name:   .asciz "dos_util_path_same_parent(/dir1/a,/dir2/a)"
str_lbl_sp_prefix:      .asciz "dos_util_path_same_parent(/d/a,/dd/a)"
str_lbl_ih_boot_ok:     .asciz "img_hdr: boot ok"
str_lbl_ih_boot_la:     .asciz "img_hdr: boot load_addr"
str_lbl_ih_boot_ea:     .asciz "img_hdr: boot entry_addr"
str_lbl_ih_boot_sz:     .asciz "img_hdr: boot payload_sz"
str_lbl_ih_boot_crc:    .asciz "img_hdr: boot crc32"
str_lbl_ih_boot_bundle: .asciz "img_hdr: boot bundle"
str_lbl_ih_boot_rsv:    .asciz "img_hdr: boot reserved"
str_lbl_ih_boot_magic:  .asciz "img_hdr: boot bad magic"
str_lbl_ih_boot_sz0:    .asciz "img_hdr: boot sz 0"
str_lbl_ih_boot_fs32:   .asciz "img_hdr: boot fs 32"
str_lbl_ih_boot_wrap1:  .asciz "img_hdr: boot wrap 0xFFFFFFE0"
str_lbl_ih_boot_wrap2:  .asciz "img_hdr: boot wrap 0xFFFFFFFF"
str_lbl_ih_boot_rng_lo: .asciz "img_hdr: boot range lo"
str_lbl_ih_boot_rng_hi: .asciz "img_hdr: boot range hi"
str_lbl_ih_boot_ent_odd:.asciz "img_hdr: boot entry odd"
str_lbl_ih_boot_ent_hi: .asciz "img_hdr: boot entry hi"
str_lbl_ih_exe_ok:      .asciz "img_hdr: exe ok"
str_lbl_ih_exe_la:      .asciz "img_hdr: exe load_addr"
str_lbl_ih_exe_ea:      .asciz "img_hdr: exe entry_addr"
str_lbl_ih_exe_sz:      .asciz "img_hdr: exe payload_sz"
str_lbl_ih_exe_crc:     .asciz "img_hdr: exe crc32"
str_lbl_ih_exe_rsv:     .asciz "img_hdr: exe reserved"
str_lbl_ih_exe_magic:   .asciz "img_hdr: exe bad magic"
str_lbl_ih_exe_sz0:     .asciz "img_hdr: exe sz 0"
str_lbl_ih_exe_trunc:   .asciz "img_hdr: exe truncated"
str_lbl_ih_exe_trail:   .asciz "img_hdr: exe trailing +1B"
str_lbl_ih_exe_trail_sz:.asciz "img_hdr: exe trailing payload_sz"
str_lbl_ih_exe_trail2:  .asciz "img_hdr: exe trailing +4KB"
str_lbl_ih_exe_wrap1:   .asciz "img_hdr: exe wrap 0xFFFFFFE0"
str_lbl_ih_exe_wrap2:   .asciz "img_hdr: exe wrap 0xFFFFFFFC"
str_lbl_ih_exe_rng_dos: .asciz "img_hdr: exe range dos_ram"
str_lbl_ih_exe_rng_hi:  .asciz "img_hdr: exe range hi"
str_lbl_ih_exe_ent_odd: .asciz "img_hdr: exe entry odd"
str_lbl_ih_exe_ent_end: .asciz "img_hdr: exe entry end"
str_lbl_ih_exe_ent_lo:  .asciz "img_hdr: exe entry lo"
str_lbl_ih_canary:      .asciz "img_hdr: canary"
str_cq_ws_only:         .ascii "  \n\t\r\n   "
str_cq_multi:           .ascii " \n\nls -l\r\n  \ncat x"
str_cq_exp_ls:          .asciz "ls -l"
str_cq_exp_pwd:         .asciz "cat x"
str_cq_15:              .ascii "123456789012345"
str_cq_15_z:            .asciz "123456789012345"
str_cq_16:              .ascii "1234567890123456"
str_lbl_cq_empty_rc:    .asciz "cmdq: empty rc"
str_lbl_cq_empty_off:   .asciz "cmdq: empty off"
str_lbl_cq_ws_rc:       .asciz "cmdq: ws rc"
str_lbl_cq_ws_off:      .asciz "cmdq: ws off"
str_lbl_cq_m1_rc:       .asciz "cmdq: multi1 rc"
str_lbl_cq_m1_off:      .asciz "cmdq: multi1 off"
str_lbl_cq_m1_str:      .asciz "cmdq: multi1 str"
str_lbl_cq_m2_rc:       .asciz "cmdq: multi2 rc"
str_lbl_cq_m2_off:      .asciz "cmdq: multi2 off"
str_lbl_cq_m2_str:      .asciz "cmdq: multi2 str"
str_lbl_cq_fit_rc:      .asciz "cmdq: exact fit"
str_lbl_cq_fit_off:     .asciz "cmdq: exact fit off"
str_lbl_cq_fit_str:     .asciz "cmdq: exact fit str"
str_lbl_cq_ovf_rc:      .asciz "cmdq: overflow"
str_lbl_cq_canary:      .asciz "cmdq: canary"
str_ap_arg0:            .asciz "/dos/bin/cat"
str_ap_arg1:            .asciz "-o"
str_ap_a:               .asciz "a"
str_ap_b:               .asciz "b"
str_ap_c:               .asciz "c"
str_ap_d:               .asciz "d"
str_ap_e:               .asciz "e"
str_ap_f:               .asciz "f"
str_ap_g:               .asciz "g"
str_lbl_ap_0_rc:        .asciz "argv_pack: argc=0 rc"
str_lbl_ap_0_tbl:       .asciz "argv_pack: argc=0 tbl"
str_lbl_ap_0_sp:        .asciz "argv_pack: argc=0 sp"
str_lbl_ap_0_null:      .asciz "argv_pack: argc=0 null"
str_lbl_ap_3_rc:        .asciz "argv_pack: argc=3 rc"
str_lbl_ap_3_tbl:       .asciz "argv_pack: argc=3 tbl"
str_lbl_ap_3_sp:        .asciz "argv_pack: argc=3 sp"
str_lbl_ap_3_align:     .asciz "argv_pack: argc=3 align"
str_lbl_ap_3_a0:        .asciz "argv_pack: argc=3 a0"
str_lbl_ap_3_a1:        .asciz "argv_pack: argc=3 a1"
str_lbl_ap_3_a2:        .asciz "argv_pack: argc=3 a2"
str_lbl_ap_3_null:      .asciz "argv_pack: argc=3 null"
str_lbl_ap_fit_rc:      .asciz "argv_pack: exact fit rc"
str_lbl_ap_fit_sp:      .asciz "argv_pack: exact fit sp"
str_lbl_ap_ovf_rc:      .asciz "argv_pack: 1B overlap rc"
str_lbl_ap_ovf_nowr:    .asciz "argv_pack: 1B overlap no-write"
str_lbl_ap_8_rc:        .asciz "argv_pack: argc=8 255B rc"
str_lbl_ap_8_tbl:       .asciz "argv_pack: argc=8 255B tbl"
str_lbl_ap_8_sp:        .asciz "argv_pack: argc=8 255B sp"
str_lbl_ap_8_a0:        .asciz "argv_pack: argc=8 255B a0"
str_lbl_ap_8_a7:        .asciz "argv_pack: argc=8 255B a7"
str_lbl_ap_8_null:      .asciz "argv_pack: argc=8 255B null"
str_lbl_ap_bad_bnd:     .asciz "argv_pack: min > top"
str_lbl_ap_wrap1:       .asciz "argv_pack: argc=0xFFFFFFFF"
str_lbl_ap_wrap2:       .asciz "argv_pack: argc=0x40000000"
str_lbl_ap_canary:      .asciz "argv_pack: canary"
str_cs_plain:           .asciz "ls -l"
str_cs_quoted:          .asciz "echo \"a ; b\""
str_cs_esc_q:           .asciz "echo \"a \\\" ; b\""
str_cs_unclosed:        .asciz "echo \"unclosed ; b"
str_cs_only_semi:       .asciz " ; \t ; "
str_cs_multi:           .asciz "  dl ittyinst ; ittyinst -f ; lib/ittytest/ittytest  "
str_cs_multi_exp:       .asciz "dl ittyinst\nittyinst -f\nlib/ittytest/ittytest\n"
str_cs_esc_bs:          .asciz "echo \"a \\\\\" ; ls"
str_cs_esc_bs_exp:      .asciz "echo \"a \\\\\"\nls\n"
str_cs_sparse:          .asciz "; ls ; ; pwd ;"
str_cs_sparse_exp:      .asciz "ls\npwd\n"
str_cs_ab:              .asciz "a;b"
str_lbl_cs_empty:       .asciz "split_semi: empty"
str_lbl_cs_empty_len:   .asciz "split_semi: empty len"
str_lbl_cs_plain:       .asciz "split_semi: plain"
str_lbl_cs_quoted:      .asciz "split_semi: quoted ;"
str_lbl_cs_esc_q:       .asciz "split_semi: escaped quote"
str_lbl_cs_unclosed:    .asciz "split_semi: unclosed quote"
str_lbl_cs_only_semi:   .asciz "split_semi: only ;"
str_lbl_cs_only_len:    .asciz "split_semi: only ; len"
str_lbl_cs_multi_rc:    .asciz "split_semi: multi rc"
str_lbl_cs_multi_len:   .asciz "split_semi: multi len"
str_lbl_cs_multi_str:   .asciz "split_semi: multi str"
str_lbl_cs_esc_bs_rc:   .asciz "split_semi: esc bs rc"
str_lbl_cs_esc_bs_str:  .asciz "split_semi: esc bs str"
str_lbl_cs_sparse_rc:   .asciz "split_semi: sparse rc"
str_lbl_cs_sparse_len:  .asciz "split_semi: sparse len"
str_lbl_cs_sparse_str:  .asciz "split_semi: sparse str"
str_lbl_cs_fit_rc:      .asciz "split_semi: exact fit rc"
str_lbl_cs_fit_len:     .asciz "split_semi: exact fit len"
str_lbl_cs_ovf_rc:      .asciz "split_semi: 1B overflow rc"
str_lbl_cs_ovf_len:     .asciz "split_semi: 1B overflow len"
str_lbl_cs_cap0_rc:     .asciz "split_semi: cap 0 rc"
str_lbl_cs_canary:      .asciz "split_semi: canary"

.section .bss
    TEST_GUARDED_BUF dos_ut_hdr, BOOT_HEADER_SIZE
    TEST_GUARDED_BUF dos_ut_cmdq, 16
    TEST_GUARDED_BUF dos_ut_split, 128
    TEST_GUARDED_BUF dos_ut_argv_arena, 512
.balign 4
dos_ut_src_ptrs:
    .space  32
dos_ut_long_arg:
    .space  256
