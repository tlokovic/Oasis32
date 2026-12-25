/*
 * ============================================================================
 * Oasis32 DOS Utility — `pack` (Create `.pack` or Self-Extracting Archive)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/pack` (DOS executable).
 *
 * Usage:
 *   pack [-r] [-x] <dir> <archive.pack>
 *
 *   -r  Set `PACK_FLAG_UNPACK_AT_ROOT` hint (default unpack target "/").
 *   -x  Prepend `/dos/bin/unpack` to emit a self-extracting executable.
 *
 * Strictly uses public BIOS + DOS + library ABIs (`dos_abi.h`, `dos_util.h`,
 * `oafs.h`, `path.h`, `strings.h`, `pack_format.h`).
 *
 * Reference: docs/helpfiles/pack.txt, docs/helpfiles/pack-format.txt
 * ============================================================================
 */

#include "abi/devices.h"
#include "dos_abi.h"
#include "dos_util.h"
#include "oafs.h"
#include "pack_format.h"
#include "path.h"
#include "strings.h"

#define PACK_MAX_DEPTH      16

.section .bss.pack, "aw", @nobits
.balign 4
pk_disk:            .space  OAFS_DISK_SIZE
pk_root_dir:        .space  OAFS_FILE_SIZE
pk_out_parent:      .space  OAFS_FILE_SIZE
pk_out_file:        .space  OAFS_FILE_SIZE
pk_src_file:        .space  OAFS_FILE_SIZE
pk_stub_file:       .space  OAFS_FILE_SIZE
pk_cwd_buf:         .space  PATH_BUF_SIZE
pk_src_abs:         .space  PATH_BUF_SIZE
pk_out_abs:         .space  PATH_BUF_SIZE
pk_rel_buf:         .space  PATH_BUF_SIZE
pk_out_leaf:        .space  OAFS_NAME_BUF_SIZE
pk_name_buf:        .space  OAFS_NAME_BUF_SIZE
pk_hdr_buf:         .space  PACK_HEADER_SIZE
pk_ent_hdr:         .space  PACK_ENTRY_HDR_SIZE
pk_io_buf:          .space  DISK_SECTOR_SIZE
pk_archive_off:     .space  4
pk_stored_size:     .space  4
pk_payload_crc:     .space  4
pk_entry_count:     .space  4
pk_flags:           .space  4
pk_is_sfx:          .space  4

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* argc */
    sw      s1, 20(sp)                  /* argv */
    sw      s2, 16(sp)                  /* arg index / src_arg */
    sw      s3, 12(sp)                  /* out_arg */

    mv      s0, a0
    mv      s1, a1

    /* Zero .bss */
    la      t0, __bss_start
    la      t1, __bss_end
.Lpk_bss:
    bgeu    t0, t1, .Lpk_bss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lpk_bss
.Lpk_bss_done:

    /* 1. Parse leading options (-r, -x) */
    li      s2, 1
.Lpk_opt_loop:
    bge     s2, s0, .Lpk_usage
    slli    t0, s2, 2
    add     t0, s1, t0
    lw      s3, 0(t0)                   /* s3 = argv[i] */
    lbu     t1, 0(s3)
    li      t2, '-'
    bne     t1, t2, .Lpk_pos_args

    mv      a0, s3
    la      a1, str_opt_r
    call    str_eq
    bnez    a0, .Lpk_set_r

    mv      a0, s3
    la      a1, str_opt_x
    call    str_eq
    bnez    a0, .Lpk_set_x
    j       .Lpk_usage

.Lpk_set_r:
    li      t0, PACK_FLAG_UNPACK_AT_ROOT
    la      t1, pk_flags
    sw      t0, 0(t1)
    addi    s2, s2, 1
    j       .Lpk_opt_loop

.Lpk_set_x:
    li      t0, 1
    la      t1, pk_is_sfx
    sw      t0, 0(t1)
    addi    s2, s2, 1
    j       .Lpk_opt_loop

.Lpk_pos_args:
    /* Require exactly 2 remaining positional args: <dir> <archive> */
    sub     t0, s0, s2
    li      t1, 2
    bne     t0, t1, .Lpk_usage

    slli    t0, s2, 2
    add     t0, s1, t0
    lw      s2, 0(t0)                   /* s2 = <dir> */
    lw      s3, 4(t0)                   /* s3 = <archive> */

    /* 2. Query DOS CWD & open user OasisFS volume */
    la      a0, pk_cwd_buf
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Lpk_err

    la      a0, pk_disk
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lpk_err

    /* Resolve <dir> and <archive> to canonical absolute paths */
    la      a0, pk_cwd_buf
    mv      a1, s2
    la      a2, pk_src_abs
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lpk_err

    la      a0, pk_cwd_buf
    mv      a1, s3
    la      a2, pk_out_abs
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lpk_err

    /* Reject <archive> inside <dir>'s tree (also rejects packing "/") */
    la      a0, pk_src_abs
    la      a1, pk_out_abs
    call    dos_util_path_is_same_or_ancestor
    bnez    a0, .Lpk_err_inside

    /* Verify <dir> exists and is a directory */
    la      a0, pk_disk
    la      a1, pk_src_abs
    la      a2, pk_root_dir
    call    dos_util_open_path
    bltz    a0, .Lpk_err
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lpk_err_not_dir

    /* If -x, verify /dos/bin/unpack exists and is a regular file before clobbering out */
    la      t0, pk_is_sfx
    lw      t0, 0(t0)
    beqz    t0, .Lpk_chk_out
    la      a0, pk_disk
    la      a1, str_unpack_bin
    la      a2, pk_stub_file
    call    dos_util_open_path
    bltz    a0, .Lpk_err_no_unpack
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lpk_err_no_unpack

.Lpk_chk_out:
    /* Walk to output parent directory & verify output is not an existing directory */
    la      a0, pk_disk
    la      a1, pk_out_abs
    la      a2, pk_out_parent
    la      a3, pk_out_leaf
    call    dos_util_walk_to_parent
    bltz    a0, .Lpk_err

    la      a0, pk_out_parent
    la      a1, pk_out_file
    la      a2, pk_out_leaf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lpk_create_out
    bltz    a0, .Lpk_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lpk_err_out_dir

    /* Existing regular file: truncate to 0 and set FourCC = OAFS_TYPE_NONE */
    la      a0, pk_out_file
    call    oafs_file_truncate
    bltz    a0, .Lpk_err
    la      a0, pk_out_parent
    la      a1, pk_out_leaf
    li      a2, OAFS_TYPE_NONE
    call    oafs_dir_set_type
    bltz    a0, .Lpk_err
    j       .Lpk_out_ready

.Lpk_create_out:
    la      a0, pk_out_parent
    la      a1, pk_out_file
    la      a2, pk_out_leaf
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lpk_err

.Lpk_out_ready:
    /* 3. If -x, copy /dos/bin/unpack first and record archive_offset */
    la      t0, pk_is_sfx
    lw      t0, 0(t0)
    beqz    t0, .Lpk_write_placeholder

    la      a0, pk_stub_file
    la      a1, pk_out_file
    la      a2, dos_util_yield
    call    dos_util_copy_file
    bltz    a0, .Lpk_err

    la      a0, pk_out_file
    call    oafs_file_tell
    la      t0, pk_archive_off
    sw      a1, 0(t0)

.Lpk_write_placeholder:
    /* 4. Write 32-byte zero placeholder header at archive_offset */
    la      a0, pk_out_file
    la      a1, pk_hdr_buf
    li      a2, PACK_HEADER_SIZE
    call    oafs_file_write
    bltz    a0, .Lpk_err

    /* Initialize streaming CRC-32 = 0xFFFFFFFF */
    li      t0, -1
    la      t1, pk_payload_crc
    sw      t0, 0(t1)

    /* 5. Recursive DFS pre-order walk of <dir> in OasisFS directory order */
    la      a0, pk_root_dir
    call    oafs_file_tell              /* a2 = head_lba of root dir */
    mv      a0, a2
    li      a1, 0                       /* rel_len = 0 */
    li      a2, 0                       /* depth = 0 */
    call    _pack_dir_dfs
    bltz    a0, .Lpk_err

    /* 6. Finalize CRC-32, encode 32-byte "OAPK" header, seek back & patch */
    la      a0, pk_hdr_buf
    la      t0, pk_flags
    lw      a1, 0(t0)
    la      t0, pk_stored_size
    lw      a2, 0(t0)
    mv      a3, a2                      /* uncomp_size == stored_size */
    la      t0, pk_payload_crc
    lw      a4, 0(t0)
    not     a4, a4                      /* final IEEE 802.3 CRC-32 */
    la      t0, pk_entry_count
    lw      a5, 0(t0)
    call    pack_header_encode
    bnez    a0, .Lpk_err_internal

    la      a0, pk_out_file
    la      t0, pk_archive_off
    lw      a1, 0(t0)
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    bltz    a0, .Lpk_err

    la      a0, pk_out_file
    la      a1, pk_hdr_buf
    li      a2, PACK_HEADER_SIZE
    call    oafs_file_write
    bltz    a0, .Lpk_err

    /* Print concise summary */
    la      a0, str_pk_done1
    call    dos_util_console_puts
    la      t0, pk_entry_count
    lw      a0, 0(t0)
    la      a1, dos_util_console_puts
    call    dos_util_print_u32
    la      a0, str_pk_done2
    call    dos_util_console_puts
    la      t0, pk_stored_size
    lw      a0, 0(t0)
    la      a1, dos_util_console_puts
    call    dos_util_print_u32
    la      a0, str_pk_done3
    call    dos_util_console_puts

    li      a0, 0
    j       .Lpk_ret

.Lpk_usage:
    la      a0, str_usage_pack
    call    dos_util_console_puts
    j       .Lpk_fail
.Lpk_err_inside:
    la      a0, str_err_inside
    call    dos_util_console_puts
    j       .Lpk_fail
.Lpk_err_not_dir:
    la      a0, str_err_not_dir
    call    dos_util_console_puts
    j       .Lpk_fail
.Lpk_err_no_unpack:
    la      a0, str_err_no_unpack
    call    dos_util_console_puts
    j       .Lpk_fail
.Lpk_err_out_dir:
    la      a0, str_err_out_dir
    call    dos_util_console_puts
    j       .Lpk_fail
.Lpk_err_internal:
    li      a0, ERR_INVALID_ARG
.Lpk_err:
    la      a1, dos_util_console_puts
    call    dos_util_print_err
.Lpk_fail:
    li      a0, 1
.Lpk_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start

/* ============================================================================
 * Internal: _pack_emit_bytes(a0 = buf, a1 = len) -> a0 = ERR_OK or < 0
 *   Writes `len` bytes to `pk_out_file`, updates `pk_payload_crc` and
 *   `pk_stored_size`.
 * ============================================================================ */
.section .text._pack_emit_bytes, "ax", @progbits
.type   _pack_emit_bytes, @function
_pack_emit_bytes:
    beqz    a1, .Lpeb_ok
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    mv      s0, a0
    mv      s1, a1

    la      a0, pk_out_file
    mv      a1, s0
    mv      a2, s1
    call    oafs_file_write
    bltz    a0, .Lpeb_ret

    la      t0, pk_payload_crc
    lw      a0, 0(t0)
    mv      a1, s0
    mv      a2, s1
    call    pack_crc32_update
    la      t0, pk_payload_crc
    sw      a0, 0(t0)

    la      t0, pk_stored_size
    lw      t1, 0(t0)
    add     t1, t1, s1
    sw      t1, 0(t0)
    li      a0, ERR_OK

.Lpeb_ret:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.Lpeb_ok:
    li      a0, ERR_OK
    ret
.size _pack_emit_bytes, . - _pack_emit_bytes

/* ============================================================================
 * Internal: _pack_dir_dfs(a0 = dir_head_lba, a1 = rel_len, a2 = depth)
 *   -> a0 = ERR_OK or < 0
 *   Traverses `dir_head_lba` in OasisFS directory order, emitting each entry
 *   in strict DFS pre-order. Frame holds its own 16-byte `oafs_file` context.
 * ============================================================================ */
.section .text._pack_dir_dfs, "ax", @progbits
.type   _pack_dir_dfs, @function
_pack_dir_dfs:
    li      t0, PACK_MAX_DEPTH
    bgeu    a2, t0, .Ldfs_too_deep

    /* Stack: [0..15] dir_file (16 B), [16..47] saved regs (32 B) = 48 B */
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* base rel_len */
    sw      s1, 36(sp)                  /* depth */
    sw      s2, 32(sp)                  /* child_head_lba */
    sw      s3, 28(sp)                  /* child_flags */
    sw      s4, 24(sp)                  /* child_file_type */
    sw      s5, 20(sp)                  /* new_rel_len / remaining */

    mv      s0, a1
    mv      s1, a2

    /* Open this directory by head_lba at cursor 0 */
    mv      a2, a0
    la      a0, pk_disk
    mv      a1, sp                      /* &dir_file */
    call    oafs_file_open_lba
    bltz    a0, .Ldfs_ret

.Ldfs_next:
    mv      a0, sp                      /* &dir_file */
    la      a1, pk_name_buf
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Ldfs_ok
    bltz    a0, .Ldfs_ret

    mv      s2, a1                      /* child_head_lba */
    mv      s3, a2                      /* child_flags */
    mv      s4, a3                      /* child_file_type */

    /* Build relative path in pk_rel_buf: [base][/]name */
    la      a0, pk_name_buf
    call    str_len
    mv      t1, a0                      /* name_len */
    mv      s5, s0                      /* cur_len = base rel_len */
    beqz    s5, .Ldfs_no_slash
    addi    s5, s5, 1                   /* + '/' */
.Ldfs_no_slash:
    add     s5, s5, t1                  /* new_rel_len */
    li      t0, PACK_PATH_MAX_LEN
    bgtu    s5, t0, .Ldfs_too_long

    la      t2, pk_rel_buf
    add     t2, t2, s0
    beqz    s0, .Ldfs_copy_name
    li      t0, '/'
    sb      t0, 0(t2)
    addi    t2, t2, 1
.Ldfs_copy_name:
    la      t3, pk_name_buf
.Ldfs_cn_loop:
    lbu     t0, 0(t3)
    beqz    t0, .Ldfs_cn_done
    sb      t0, 0(t2)
    addi    t3, t3, 1
    addi    t2, t2, 1
    j       .Ldfs_cn_loop
.Ldfs_cn_done:

    /* Sanity-validate relative path */
    la      a0, pk_rel_buf
    mv      a1, s5
    call    pack_validate_rel_path
    bnez    a0, .Ldfs_inval

    andi    t0, s3, OAFS_FLAG_DIR
    bnez    t0, .Ldfs_emit_dir

    /* --- Regular file entry --- */
    la      a0, pk_disk
    la      a1, pk_src_file
    mv      a2, s2
    call    oafs_file_open_lba
    bltz    a0, .Ldfs_ret

    la      a0, pk_src_file
    call    oafs_file_stat
    bltz    a0, .Ldfs_ret
    mv      s2, a1                      /* s2 = data_size */

    la      a0, pk_ent_hdr
    li      a1, PACK_ENTRY_TYPE_FILE
    mv      a2, s5                      /* path_len */
    mv      a3, s4                      /* file_type */
    mv      a4, s2                      /* data_size */
    call    pack_entry_encode
    bnez    a0, .Ldfs_inval

    la      a0, pk_ent_hdr
    li      a1, PACK_ENTRY_HDR_SIZE
    call    _pack_emit_bytes
    bltz    a0, .Ldfs_ret

    la      a0, pk_rel_buf
    mv      a1, s5
    call    _pack_emit_bytes
    bltz    a0, .Ldfs_ret

    /* Stream file data in 512-byte chunks */
    mv      s5, s2                      /* remaining = data_size */
.Ldfs_file_loop:
    beqz    s5, .Ldfs_inc_cnt
    li      a2, DISK_SECTOR_SIZE
    bleu    a2, s5, 1f
    mv      a2, s5
1:
    la      a0, pk_src_file
    la      a1, pk_io_buf
    call    oafs_file_read
    bltz    a0, .Ldfs_ret
    beqz    a0, .Ldfs_io_err
    sub     s5, s5, a0

    mv      a1, a0
    la      a0, pk_io_buf
    call    _pack_emit_bytes
    bltz    a0, .Ldfs_ret

    li      a7, DOS_SYS_YIELD
    ecall
    j       .Ldfs_file_loop

    /* --- Directory entry (emit dir first, then recurse) --- */
.Ldfs_emit_dir:
    la      a0, pk_ent_hdr
    li      a1, PACK_ENTRY_TYPE_DIR
    mv      a2, s5
    li      a3, 0
    li      a4, 0
    call    pack_entry_encode
    bnez    a0, .Ldfs_inval

    la      a0, pk_ent_hdr
    li      a1, PACK_ENTRY_HDR_SIZE
    call    _pack_emit_bytes
    bltz    a0, .Ldfs_ret

    la      a0, pk_rel_buf
    mv      a1, s5
    call    _pack_emit_bytes
    bltz    a0, .Ldfs_ret

    la      t0, pk_entry_count
    lw      t1, 0(t0)
    addi    t1, t1, 1
    sw      t1, 0(t0)

    li      a7, DOS_SYS_YIELD
    ecall

    /* Recurse into subdirectory */
    mv      a0, s2                      /* child_head_lba */
    mv      a1, s5                      /* new_rel_len */
    addi    a2, s1, 1                   /* depth + 1 */
    call    _pack_dir_dfs
    bltz    a0, .Ldfs_ret
    j       .Ldfs_next

.Ldfs_inc_cnt:
    la      t0, pk_entry_count
    lw      t1, 0(t0)
    addi    t1, t1, 1
    sw      t1, 0(t0)
    j       .Ldfs_next

.Ldfs_ok:
    li      a0, ERR_OK
    j       .Ldfs_ret
.Ldfs_too_long:
    li      a0, PATH_ERR_TOO_LONG
    j       .Ldfs_ret
.Ldfs_io_err:
    li      a0, ERR_IO
    j       .Ldfs_ret
.Ldfs_inval:
    li      a0, ERR_INVALID_ARG
.Ldfs_ret:
    lw      s5, 20(sp)
    lw      s4, 24(sp)
    lw      s3, 28(sp)
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret

.Ldfs_too_deep:
    li      a0, PATH_ERR_TOO_LONG
    ret
.size _pack_dir_dfs, . - _pack_dir_dfs

.section .rodata.pack, "a", @progbits
str_opt_r:          .asciz "-r"
str_opt_x:          .asciz "-x"
str_unpack_bin:     .asciz "/dos/bin/unpack"
str_usage_pack:     .asciz "Usage: pack [-r] [-x] <dir> <archive.pack>\n"
str_err_inside:     .asciz "Error: Archive cannot be inside source directory.\n"
str_err_not_dir:    .asciz "Error: Source is not a directory.\n"
str_err_no_unpack:  .asciz "Error: /dos/bin/unpack not found (run reinstall).\n"
str_err_out_dir:    .asciz "Error: Output path is a directory.\n"
str_pk_done1:       .asciz "Packed "
str_pk_done2:       .asciz " entries ("
str_pk_done3:       .asciz " B payload).\n"
