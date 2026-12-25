/*
 * ============================================================================
 * Oasis32 DOS Utility — `unpack` (Extract `.pack` or Self-Extracting Archive)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/unpack` (DOS executable).
 *
 * Normal mode (file_size == 32 + OAEX payload_size):
 *   unpack [-f | -l] <archive.pack> [<dest_dir>]
 *
 * Self-extracting mode (file_size > 32 + OAEX payload_size):
 *   unpack [-f | -l] [<dest_dir>]
 *
 * Strictly uses public BIOS + DOS + library ABIs (`dos_abi.h`, `dos_util.h`,
 * `oafs.h`, `path.h`, `strings.h`, `pack_format.h`).
 *
 * Reference: docs/helpfiles/unpack.txt, docs/helpfiles/pack-format.txt
 * ============================================================================
 */

#include "abi/devices.h"
#include "dos_abi.h"
#include "dos_util.h"
#include "oafs.h"
#include "pack_format.h"
#include "path.h"
#include "strings.h"

.section .bss.unpack, "aw", @nobits
.balign 4
up_disk:            .space  OAFS_DISK_SIZE
up_arc_file:        .space  OAFS_FILE_SIZE
up_out_file:        .space  OAFS_FILE_SIZE
up_tmp_file:        .space  OAFS_FILE_SIZE
up_tmp_dir:         .space  OAFS_FILE_SIZE
up_cwd_buf:         .space  PATH_BUF_SIZE
up_arc_abs:         .space  PATH_BUF_SIZE
up_dest_abs:        .space  PATH_BUF_SIZE
up_rel_buf:         .space  PATH_BUF_SIZE
up_target_abs:      .space  PATH_BUF_SIZE
up_tmp_leaf:        .space  OAFS_NAME_BUF_SIZE
up_hdr_buf:         .space  PACK_HEADER_SIZE
up_ent_hdr:         .space  PACK_ENTRY_HDR_SIZE
up_io_buf:          .space  DISK_SECTOR_SIZE
up_resp_buf:        .space  32
up_is_sfx:          .space  4
up_flag_force:      .space  4
up_flag_list:       .space  4
up_archive_off:     .space  4
up_file_size:       .space  4
up_arc_flags:       .space  4
up_stored_size:     .space  4
up_uncomp_size:     .space  4
up_exp_crc:         .space  4
up_entry_count:     .space  4
up_from_root_hint:  .space  4
up_create_dest:     .space  4

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* argc */
    sw      s1, 36(sp)                  /* argv */
    sw      s2, 32(sp)                  /* arg idx / loop counter */
    sw      s3, 28(sp)                  /* remaining bytes / entry_type */
    sw      s4, 24(sp)                  /* path_len / crc */
    sw      s5, 20(sp)                  /* file_type */
    sw      s6, 16(sp)                  /* data_size */

    mv      s0, a0
    mv      s1, a1

    /* Zero .bss */
    la      t0, __bss_start
    la      t1, __bss_end
.Lup_bss:
    bgeu    t0, t1, .Lup_bss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lup_bss
.Lup_bss_done:

    /* 1. Query DOS CWD and open user OasisFS volume */
    la      a0, up_cwd_buf
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Lup_err

    la      a0, up_disk
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lup_err

    /* 2. Inspect argv[0] to detect normal vs. self-extracting mode */
    lw      a1, 0(s1)                   /* canonical abs path of argv[0] */
    la      a0, up_arc_abs
    li      a2, PATH_BUF_SIZE
    call    str_copy

    la      a0, up_disk
    la      a1, up_arc_abs
    la      a2, up_arc_file
    call    dos_util_open_path
    bltz    a0, .Lup_err

    la      a0, up_arc_file
    call    oafs_file_stat
    bltz    a0, .Lup_err
    mv      s2, a1                      /* s2 = self_file_size */

    la      a0, up_arc_file
    la      a1, up_hdr_buf
    li      a2, DOS_EXE_HEADER_SIZE
    call    oafs_file_read
    li      t0, DOS_EXE_HEADER_SIZE
    bne     a0, t0, .Lup_err_corrupt

    la      t0, up_hdr_buf
    lw      t1, DOS_EXE_HEADER_OFF_PAYLOAD_SZ(t0)
    addi    t1, t1, DOS_EXE_HEADER_SIZE /* t1 = exe_end */
    bleu    s2, t1, .Lup_parse_cli

    /* Self-extracting mode! */
    li      t0, 1
    la      t2, up_is_sfx
    sw      t0, 0(t2)
    la      t2, up_archive_off
    sw      t1, 0(t2)
    la      t2, up_file_size
    sw      s2, 0(t2)

    /* 3. Parse leading flags (-f or -l, mutually exclusive) */
.Lup_parse_cli:
    li      s2, 1
.Lup_opt_loop:
    bge     s2, s0, .Lup_pos_args
    slli    t0, s2, 2
    add     t0, s1, t0
    lw      s3, 0(t0)
    lbu     t1, 0(s3)
    li      t2, '-'
    bne     t1, t2, .Lup_pos_args

    mv      a0, s3
    la      a1, str_opt_f
    call    str_eq
    bnez    a0, .Lup_set_f

    mv      a0, s3
    la      a1, str_opt_l
    call    str_eq
    bnez    a0, .Lup_set_l
    j       .Lup_usage

.Lup_set_f:
    la      t0, up_flag_list
    lw      t0, 0(t0)
    bnez    t0, .Lup_usage
    li      t0, 1
    la      t1, up_flag_force
    sw      t0, 0(t1)
    addi    s2, s2, 1
    j       .Lup_opt_loop

.Lup_set_l:
    la      t0, up_flag_force
    lw      t0, 0(t0)
    bnez    t0, .Lup_usage
    li      t0, 1
    la      t1, up_flag_list
    sw      t0, 0(t1)
    addi    s2, s2, 1
    j       .Lup_opt_loop

.Lup_pos_args:
    sub     s3, s0, s2                  /* s3 = remaining positional arg count */
    li      s4, 0                       /* s4 = explicit dest_arg (or 0) */
    la      t0, up_is_sfx
    lw      t0, 0(t0)
    bnez    t0, .Lup_pos_sfx

    /* Normal mode: 1 or 2 args (<archive.pack> [<dest_dir>]) */
    li      t0, 1
    blt     s3, t0, .Lup_usage
    li      t0, 2
    bgt     s3, t0, .Lup_usage

    slli    t0, s2, 2
    add     t0, s1, t0
    lw      a1, 0(t0)                   /* <archive.pack> */
    li      t1, 2
    bne     s3, t1, 1f
    lw      s4, 4(t0)                   /* optional <dest_dir> */
1:
    la      a0, up_cwd_buf
    la      a2, up_arc_abs
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lup_err

    la      a0, up_disk
    la      a1, up_arc_abs
    la      a2, up_arc_file
    call    dos_util_open_path
    bltz    a0, .Lup_err
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lup_err_arc_dir

    la      a0, up_arc_file
    call    oafs_file_stat
    bltz    a0, .Lup_err
    la      t0, up_file_size
    sw      a1, 0(t0)
    j       .Lup_read_hdr

.Lup_pos_sfx:
    /* Self-extracting mode: 0 or 1 arg ([<dest_dir>]) */
    li      t0, 1
    bgt     s3, t0, .Lup_usage
    beqz    s3, .Lup_read_hdr
    slli    t0, s2, 2
    add     t0, s1, t0
    lw      s4, 0(t0)                   /* optional <dest_dir> */

    /* 4. Seek to archive_offset, validate 32-byte "OAPK" header & payload CRC */
.Lup_read_hdr:
    la      a0, up_arc_file
    la      t0, up_archive_off
    lw      a1, 0(t0)
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    bltz    a0, .Lup_err

    la      a0, up_arc_file
    la      a1, up_hdr_buf
    li      a2, PACK_HEADER_SIZE
    call    oafs_file_read
    li      t0, PACK_HEADER_SIZE
    bne     a0, t0, .Lup_err_corrupt

    la      t0, up_file_size
    lw      t0, 0(t0)
    la      t1, up_archive_off
    lw      t1, 0(t1)
    sub     a1, t0, t1                  /* avail_bytes = file_size - archive_off */
    la      a0, up_hdr_buf
    call    pack_header_validate
    bnez    a0, .Lup_err_corrupt

    la      t0, up_arc_flags;   sw a1, 0(t0)
    la      t0, up_stored_size; sw a2, 0(t0)
    la      t0, up_uncomp_size; sw a3, 0(t0)
    la      t0, up_exp_crc;     sw a4, 0(t0)
    la      t0, up_entry_count; sw a5, 0(t0)

    /* Verify IEEE 802.3 CRC-32 over stored_size payload bytes */
    mv      s3, a2                      /* remaining = stored_size */
    li      s5, -1                      /* running crc = 0xFFFFFFFF */
.Lup_crc_loop:
    beqz    s3, .Lup_crc_done
    li      a2, DISK_SECTOR_SIZE
    bleu    a2, s3, 1f
    mv      a2, s3
1:
    la      a0, up_arc_file
    la      a1, up_io_buf
    call    oafs_file_read
    blez    a0, .Lup_err_corrupt
    sub     s3, s3, a0

    mv      a2, a0
    mv      a0, s5
    la      a1, up_io_buf
    call    pack_crc32_update
    mv      s5, a0

    li      a7, DOS_SYS_YIELD
    ecall
    j       .Lup_crc_loop

.Lup_crc_done:
    not     s5, s5
    la      t0, up_exp_crc
    lw      t0, 0(t0)
    bne     s5, t0, .Lup_err_crc

    /* 5. Resolve destination directory (explicit > unpack_at_root > PWD) */
    beqz    s4, .Lup_dest_default
    la      a0, up_cwd_buf
    mv      a1, s4
    la      a2, up_dest_abs
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lup_err
    j       .Lup_chk_dest

.Lup_dest_default:
    la      t0, up_arc_flags
    lw      t0, 0(t0)
    andi    t0, t0, PACK_FLAG_UNPACK_AT_ROOT
    beqz    t0, .Lup_dest_pwd
    li      t0, 1
    la      t1, up_from_root_hint
    sw      t0, 0(t1)
    la      a0, up_dest_abs
    la      a1, str_root
    li      a2, PATH_BUF_SIZE
    call    str_copy
    j       .Lup_chk_dest

.Lup_dest_pwd:
    la      a0, up_dest_abs
    la      a1, up_cwd_buf
    li      a2, PATH_BUF_SIZE
    call    str_copy

.Lup_chk_dest:
    /* In -l mode, skip destination existence checks */
    la      t0, up_flag_list
    lw      t0, 0(t0)
    bnez    t0, .Lup_scan_begin

    la      a0, up_disk
    la      a1, up_dest_abs
    la      a2, up_tmp_file
    call    dos_util_open_path
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lup_dest_missing
    bltz    a0, .Lup_err
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lup_err_dest_not_dir
    j       .Lup_scan_begin

.Lup_dest_missing:
    /* Nonexistent dest_dir is allowed iff its parent exists (no mkdir -p) */
    la      a0, up_disk
    la      a1, up_dest_abs
    la      a2, up_tmp_dir
    la      a3, up_tmp_leaf
    call    dos_util_walk_to_parent
    bltz    a0, .Lup_err
    li      t0, 1
    la      t1, up_create_dest
    sw      t0, 0(t1)

    /* 6. Pre-flight scan pass: validate all entries & print listing */
.Lup_scan_begin:
    la      t0, up_flag_list
    lw      t0, 0(t0)
    beqz    t0, .Lup_scan_seek
    la      t0, up_arc_flags
    lw      t0, 0(t0)
    andi    t0, t0, PACK_FLAG_UNPACK_AT_ROOT
    beqz    t0, .Lup_scan_seek
    la      a0, str_list_root_hint
    call    dos_util_console_puts

.Lup_scan_seek:
    la      a0, up_arc_file
    la      t0, up_archive_off
    lw      a1, 0(t0)
    addi    a1, a1, PACK_HEADER_SIZE
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    bltz    a0, .Lup_err

    li      s2, 0                       /* entry index i = 0 */
    la      t0, up_uncomp_size
    lw      s3, 0(t0)                   /* s3 = remaining uncomp bytes */

.Lup_scan_loop:
    la      t0, up_entry_count
    lw      t0, 0(t0)
    bgeu    s2, t0, .Lup_scan_done

    li      t0, PACK_ENTRY_HDR_SIZE
    bltu    s3, t0, .Lup_err_corrupt
    la      a0, up_arc_file
    la      a1, up_ent_hdr
    li      a2, PACK_ENTRY_HDR_SIZE
    call    oafs_file_read
    li      t0, PACK_ENTRY_HDR_SIZE
    bne     a0, t0, .Lup_err_corrupt
    addi    s3, s3, -PACK_ENTRY_HDR_SIZE

    la      a0, up_ent_hdr
    call    pack_entry_decode
    bnez    a0, .Lup_err_corrupt
    mv      s4, a1                      /* s4 = entry_type */
    mv      s5, a2                      /* s5 = path_len */
    mv      s6, a4                      /* s6 = data_size */

    bltu    s3, s5, .Lup_err_corrupt
    la      a0, up_arc_file
    la      a1, up_rel_buf
    mv      a2, s5
    call    oafs_file_read
    bne     a0, s5, .Lup_err_corrupt
    sub     s3, s3, s5

    la      t0, up_rel_buf
    add     t0, t0, s5
    sb      zero, 0(t0)                 /* NUL-terminate rel_path */

    la      a0, up_rel_buf
    mv      a1, s5
    call    pack_validate_rel_path
    bnez    a0, .Lup_err_corrupt

    bltu    s3, s6, .Lup_err_corrupt
    beqz    s6, .Lup_scan_handle
    la      a0, up_arc_file
    mv      a1, s6
    li      a2, OAFS_SEEK_CUR
    call    oafs_file_seek
    bltz    a0, .Lup_err_corrupt
    sub     s3, s3, s6

.Lup_scan_handle:
    /* -l mode: print relative path + "/" or " (<size> B)" */
    la      t0, up_flag_list
    lw      t0, 0(t0)
    beqz    t0, .Lup_scan_extract_item

    la      a0, str_indent
    call    dos_util_console_puts
    la      a0, up_rel_buf
    call    dos_util_console_puts
    li      t0, PACK_ENTRY_TYPE_DIR
    beq     s4, t0, .Lup_list_dir
    la      a0, str_size_l
    call    dos_util_console_puts
    mv      a0, s6
    la      a1, dos_util_console_puts
    call    dos_util_print_u32
    la      a0, str_size_r
    call    dos_util_console_puts
    j       .Lup_scan_next
.Lup_list_dir:
    la      a0, str_slash_nl
    call    dos_util_console_puts
    j       .Lup_scan_next

.Lup_scan_extract_item:
    /* Resolve target path against dest_dir */
    la      a0, up_dest_abs
    la      a1, up_rel_buf
    la      a2, up_target_abs
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lup_err

    /* Prevent archive from overwriting itself */
    la      a0, up_target_abs
    la      a1, up_arc_abs
    call    str_eq
    bnez    a0, .Lup_err_self_ovw

    /* Check if target exists (only if dest_dir already exists) */
    li      s5, 0                       /* s5 = overwrite flag (0/1) */
    la      t0, up_create_dest
    lw      t0, 0(t0)
    bnez    t0, .Lup_scan_print_target

    la      a0, up_disk
    la      a1, up_target_abs
    la      a2, up_tmp_file
    call    dos_util_open_path
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lup_scan_print_target
    bltz    a0, .Lup_err

    andi    t0, a1, OAFS_FLAG_DIR
    li      t1, PACK_ENTRY_TYPE_DIR
    beq     s4, t1, .Lup_chk_dir_exist
    /* Entry is file: existing dir is a conflict; existing file -> [OVERWRITE] */
    bnez    t0, .Lup_err_type_conflict
    li      s5, 1
    j       .Lup_scan_print_target
.Lup_chk_dir_exist:
    /* Entry is dir: existing file is a conflict; existing dir is ok */
    beqz    t0, .Lup_err_type_conflict

.Lup_scan_print_target:
    la      t0, up_flag_force
    lw      t0, 0(t0)
    bnez    t0, .Lup_scan_next

    la      a0, str_indent
    call    dos_util_console_puts
    la      a0, up_target_abs
    call    dos_util_console_puts
    li      t0, PACK_ENTRY_TYPE_DIR
    bne     s4, t0, 1f
    la      a0, str_slash_nl
    call    dos_util_console_puts
    j       .Lup_scan_next
1:
    beqz    s5, 2f
    la      a0, str_overwrite_nl
    call    dos_util_console_puts
    j       .Lup_scan_next
2:
    la      a0, str_nl
    call    dos_util_console_puts

.Lup_scan_next:
    li      a7, DOS_SYS_YIELD
    ecall
    addi    s2, s2, 1
    j       .Lup_scan_loop

.Lup_scan_done:
    bnez    s3, .Lup_err_corrupt        /* exact uncomp_size must be consumed */

    la      t0, up_entry_count
    lw      t0, 0(t0)
    bnez    t0, .Lup_post_scan
    la      t0, up_flag_force
    lw      t0, 0(t0)
    bnez    t0, .Lup_post_scan
    la      a0, str_empty_arc
    call    dos_util_console_puts

.Lup_post_scan:
    /* -l mode exits cleanly without creating dest_dir or prompting */
    la      t0, up_flag_list
    lw      t0, 0(t0)
    bnez    t0, .Lup_ok

    /* 7. Interactive confirmation prompt unless -f */
    la      t0, up_flag_force
    lw      t0, 0(t0)
    bnez    t0, .Lup_extract_begin

    la      t0, up_from_root_hint
    lw      t0, 0(t0)
    beqz    t0, .Lup_prompt
    la      a0, str_warn_root
    call    dos_util_console_puts

.Lup_prompt:
    li      a0, 1
    la      a1, str_prompt_yn
    li      a7, DOS_RESPONSE_SET_ENABLED
    ecall

    la      a0, up_resp_buf
    li      a1, 32
    li      a7, DOS_RESPONSE_READ
    ecall
    mv      s2, a0

    li      a0, 0
    li      a1, 0
    li      a7, DOS_RESPONSE_SET_ENABLED
    ecall

    bltz    s2, .Lup_aborted
    la      a0, up_resp_buf
    la      a1, str_y_lo
    call    str_eq
    bnez    a0, .Lup_extract_begin
    la      a0, up_resp_buf
    la      a1, str_y_hi
    call    str_eq
    bnez    a0, .Lup_extract_begin
    la      a0, up_resp_buf
    la      a1, str_yes_lo
    call    str_eq
    bnez    a0, .Lup_extract_begin
    la      a0, up_resp_buf
    la      a1, str_yes_hi
    call    str_eq
    bnez    a0, .Lup_extract_begin

.Lup_aborted:
    la      a0, str_aborted
    call    dos_util_console_puts
    j       .Lup_ok

    /* 8. Extraction pass */
.Lup_extract_begin:
    /* Create dest_dir if it didn't exist (parent already verified) */
    la      t0, up_create_dest
    lw      t0, 0(t0)
    beqz    t0, .Lup_ext_seek

    la      a0, up_disk
    la      a1, up_dest_abs
    la      a2, up_tmp_dir
    la      a3, up_tmp_leaf
    call    dos_util_walk_to_parent
    bltz    a0, .Lup_err

    la      a0, up_tmp_dir
    li      a1, 0
    la      a2, up_tmp_leaf
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lup_err

.Lup_ext_seek:
    la      a0, up_arc_file
    la      t0, up_archive_off
    lw      a1, 0(t0)
    addi    a1, a1, PACK_HEADER_SIZE
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    bltz    a0, .Lup_err

    li      s2, 0
.Lup_ext_loop:
    la      t0, up_entry_count
    lw      t0, 0(t0)
    bgeu    s2, t0, .Lup_ext_done

    la      a0, up_arc_file
    la      a1, up_ent_hdr
    li      a2, PACK_ENTRY_HDR_SIZE
    call    oafs_file_read
    li      t0, PACK_ENTRY_HDR_SIZE
    bne     a0, t0, .Lup_err_corrupt

    la      a0, up_ent_hdr
    call    pack_entry_decode
    bnez    a0, .Lup_err_corrupt
    mv      s3, a1                      /* entry_type */
    mv      s4, a2                      /* path_len */
    mv      s5, a3                      /* file_type */
    mv      s6, a4                      /* data_size */

    la      a0, up_arc_file
    la      a1, up_rel_buf
    mv      a2, s4
    call    oafs_file_read
    bne     a0, s4, .Lup_err_corrupt
    la      t0, up_rel_buf
    add     t0, t0, s4
    sb      zero, 0(t0)

    la      a0, up_dest_abs
    la      a1, up_rel_buf
    la      a2, up_target_abs
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lup_err

    /* Walk to parent (no auto-creating missing intermediates) */
    la      a0, up_disk
    la      a1, up_target_abs
    la      a2, up_tmp_dir
    la      a3, up_tmp_leaf
    call    dos_util_walk_to_parent
    bltz    a0, .Lup_err

    li      t0, PACK_ENTRY_TYPE_DIR
    beq     s3, t0, .Lup_ext_dir

    /* --- Extract regular file --- */
    la      a0, up_tmp_dir
    la      a1, up_out_file
    la      a2, up_tmp_leaf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lup_ext_create_file
    bltz    a0, .Lup_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lup_err_type_conflict

    la      a0, up_out_file
    call    oafs_file_truncate
    bltz    a0, .Lup_err
    la      a0, up_tmp_dir
    la      a1, up_tmp_leaf
    mv      a2, s5                      /* file_type FourCC */
    call    oafs_dir_set_type
    bltz    a0, .Lup_err
    j       .Lup_ext_stream

.Lup_ext_create_file:
    la      a0, up_tmp_dir
    la      a1, up_out_file
    la      a2, up_tmp_leaf
    li      a3, 0
    mv      a4, s5                      /* file_type FourCC */
    call    oafs_dir_create
    bltz    a0, .Lup_err

.Lup_ext_stream:
    beqz    s6, .Lup_ext_next
    li      a2, DISK_SECTOR_SIZE
    bleu    a2, s6, 1f
    mv      a2, s6
1:
    la      a0, up_arc_file
    la      a1, up_io_buf
    call    oafs_file_read
    blez    a0, .Lup_err_corrupt
    sub     s6, s6, a0

    mv      a2, a0
    la      a0, up_out_file
    la      a1, up_io_buf
    call    oafs_file_write
    bltz    a0, .Lup_err

    li      a7, DOS_SYS_YIELD
    ecall
    j       .Lup_ext_stream

    /* --- Extract directory --- */
.Lup_ext_dir:
    la      a0, up_tmp_dir
    la      a1, up_tmp_file
    la      a2, up_tmp_leaf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lup_ext_create_dir
    bltz    a0, .Lup_err
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lup_err_type_conflict
    j       .Lup_ext_next

.Lup_ext_create_dir:
    la      a0, up_tmp_dir
    li      a1, 0
    la      a2, up_tmp_leaf
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lup_err

.Lup_ext_next:
    li      a7, DOS_SYS_YIELD
    ecall
    addi    s2, s2, 1
    j       .Lup_ext_loop

.Lup_ext_done:
    la      a0, str_ext_done1
    call    dos_util_console_puts
    la      t0, up_entry_count
    lw      a0, 0(t0)
    la      a1, dos_util_console_puts
    call    dos_util_print_u32
    la      a0, str_ext_done2
    call    dos_util_console_puts

.Lup_ok:
    li      a0, 0
    j       .Lup_ret

.Lup_usage:
    la      t0, up_is_sfx
    lw      t0, 0(t0)
    bnez    t0, 1f
    la      a0, str_usage_norm
    j       2f
1:
    la      a0, str_usage_sfx
2:
    call    dos_util_console_puts
    j       .Lup_fail
.Lup_err_arc_dir:
    la      a0, str_err_arc_dir
    call    dos_util_console_puts
    j       .Lup_fail
.Lup_err_corrupt:
    la      a0, str_err_corrupt
    call    dos_util_console_puts
    j       .Lup_fail
.Lup_err_crc:
    la      a0, str_err_crc
    call    dos_util_console_puts
    j       .Lup_fail
.Lup_err_dest_not_dir:
    la      a0, str_err_dest_not_dir
    call    dos_util_console_puts
    j       .Lup_fail
.Lup_err_self_ovw:
    la      a0, str_err_self_ovw
    call    dos_util_console_puts
    j       .Lup_fail
.Lup_err_type_conflict:
    la      a0, str_err_conflict
    call    dos_util_console_puts
    j       .Lup_fail
.Lup_err:
    la      a1, dos_util_console_puts
    call    dos_util_print_err
.Lup_fail:
    li      a0, 1
.Lup_ret:
    lw      s6, 16(sp)
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size _start, . - _start

.section .rodata.unpack, "a", @progbits
str_opt_f:              .asciz "-f"
str_opt_l:              .asciz "-l"
str_root:               .asciz "/"
str_indent:             .asciz "  "
str_nl:                 .asciz "\n"
str_slash_nl:           .asciz "/\n"
str_overwrite_nl:       .asciz " [OVERWRITE]\n"
str_size_l:             .asciz " ("
str_size_r:             .asciz " B)\n"
str_empty_arc:          .asciz "(empty archive)\n"
str_list_root_hint:     .asciz "Archive flag: unpack_at_root (default '/')\n"
str_warn_root:          .asciz "WARNING: Unpacking into root directory!\n"
str_prompt_yn:          .asciz "Extract? (y/n): "
str_y_lo:               .asciz "y"
str_y_hi:               .asciz "Y"
str_yes_lo:             .asciz "yes"
str_yes_hi:             .asciz "YES"
str_aborted:            .asciz "Aborted.\n"
str_ext_done1:          .asciz "Extracted "
str_ext_done2:          .asciz " entries.\n"
str_usage_norm:         .asciz "Usage: unpack [-f | -l] <archive.pack> [<dest_dir>]\n"
str_usage_sfx:          .asciz "Usage: unpack [-f | -l] [<dest_dir>]\n"
str_err_arc_dir:        .asciz "Error: Archive path is a directory.\n"
str_err_corrupt:        .asciz "Error: Invalid or corrupt .pack archive.\n"
str_err_crc:            .asciz "Error: Archive CRC-32 mismatch.\n"
str_err_dest_not_dir:   .asciz "Error: Destination exists and is not a directory.\n"
str_err_self_ovw:       .asciz "Error: Archive cannot overwrite itself.\n"
str_err_conflict:       .asciz "Error: File/directory type conflict at destination.\n"
