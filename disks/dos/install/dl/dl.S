/*
 * ============================================================================
 * Oasis32 DOS Utility — `dl` (Download File from Host over Serial OAXF)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/dl` (DOS executable).
 *
 * Usage:
 *   dl <path>
 *
 * Validates destination path/parent upfront, polls `oaxf_recv_try_begin` and
 * `DOS_RESPONSE_TRY_READ` (allowing "cancel" before transfer starts), checks
 * free disk space against `total_size`, and writes received chunks to OasisFS.
 *
 * Reference: docs/helpfiles/dl.txt, docs/helpfiles/oaxf-api.txt
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "dos_abi.h"
#include "oafs.h"
#include "oaxf.h"
#include "path.h"
#include "strings.h"

#define RESP_BUF_SIZE   128

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* argc -> existed (0/1) */
    sw      s1, 20(sp)                  /* argv -> existing_blocks */
    sw      s2, 16(sp)                  /* total_size */
    sw      s3, 12(sp)                  /* chunk_len / blocks_needed / err */

    mv      s0, a0                      /* s0 = argc */
    mv      s1, a1                      /* s1 = argv */

    /* Zero .bss */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    /* Require exactly 1 argument (argc == 2) */
    li      t0, 2
    beq     s0, t0, .Ldl_resolve
    la      a0, str_usage_dl
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Ldl_ret

.Ldl_resolve:
    /* Fetch DOS CWD and resolve destination path */
    la      a0, cwd_buf
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Ldl_oafs_err

    la      a0, cwd_buf
    lw      a1, 4(s1)                   /* argv[1] */
    la      a2, path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Ldl_oafs_err

    /* Open user OasisFS volume */
    la      a0, disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Ldl_oafs_err

    /* Walk to parent directory and extract leaf filename */
    la      a0, path_buf
    la      a1, dir_ctx
    la      a2, name_buf
    call    walk_to_parent
    bltz    a0, .Ldl_oafs_err

    /* Check whether destination already exists */
    li      s0, 0                       /* existed = 0 */
    li      s1, 0                       /* existing_blocks = 0 */
    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, name_buf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Ldl_prompt
    bltz    a0, .Ldl_oafs_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Ldl_is_dir

    /* Regular file already exists: record block count and warn user */
    li      s0, 1
    la      a0, file_ctx
    call    oafs_file_stat
    bltz    a0, .Ldl_oafs_err
    mv      s1, a2                      /* existing_blocks */

    la      a0, str_dl_exists1
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, path_buf
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, str_dl_exists2
    li      a7, DOS_CONSOLE_PUTS
    ecall

.Ldl_prompt:
    /* Discard any stale UART0 RX bytes (e.g. from an earlier timed-out send)
     * before prompting the user to begin transmitting. */
1:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bgez    a0, 1b

    la      a0, str_dl_ready1
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, path_buf
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, str_dl_ready2
    li      a7, DOS_CONSOLE_PUTS
    ecall

    /* Enable cooperative cancel prompt while waiting for Start Packet */
    li      a0, 1
    la      a1, str_pfx_dl
    li      a7, DOS_RESPONSE_SET_ENABLED
    ecall

.Ldl_wait_loop:
    la      a0, oaxf_sess
    call    oaxf_recv_try_begin
    beqz    a0, .Ldl_got_start
    li      t0, ERR_EMPTY
    bne     a0, t0, .Ldl_wait_oaxf_err

    la      a0, resp_buf
    li      a1, RESP_BUF_SIZE
    li      a7, DOS_RESPONSE_TRY_READ
    ecall
    bltz    a0, .Ldl_wait_loop

    la      a0, resp_buf
    call    str_tolower
    la      a0, resp_buf
    la      a1, str_cancel
    call    str_eq
    beqz    a0, .Ldl_wait_loop

    /* User entered "cancel" */
    li      a0, 0
    li      a1, 0
    li      a7, DOS_RESPONSE_SET_ENABLED
    ecall
    la      a0, str_dl_cancelled
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 0
    j       .Ldl_ret

.Ldl_wait_oaxf_err:
    mv      s3, a0
    li      a0, 0
    li      a1, 0
    li      a7, DOS_RESPONSE_SET_ENABLED
    ecall
    mv      a0, s3
    call    print_oaxf_err
    li      a0, 1
    j       .Ldl_ret

.Ldl_got_start:
    mv      s2, a1                      /* s2 = total_size */
    li      a0, 0
    li      a1, 0
    li      a7, DOS_RESPONSE_SET_ENABLED
    ecall

    /* Pre-check disk space (overflow-safe for all uint32 total_size):
     * blocks_needed = (total_size == 0) ? 1 : ((total_size - 1) / 496) + 1 */
    bnez    s2, 1f
    li      s3, 1
    j       2f
1:
    addi    t0, s2, -1
    li      t1, 496
    divu    s3, t0, t1
    addi    s3, s3, 1                   /* s3 = blocks_needed */
2:
    la      a0, disk_ctx
    call    oafs_disk_stat_space
    bltz    a0, .Ldl_cancel_oafs
    add     t0, a1, s1                  /* available = total_free + existing_blocks */
    bleu    s3, t0, .Ldl_prep_file

    /* Insufficient disk space -> cancel OAXF transfer immediately */
    mv      s1, t0                      /* save available */
    la      a0, oaxf_sess
    call    oaxf_recv_cancel
    la      a0, str_dl_nospace1
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s3
    call    print_u32
    la      a0, str_dl_nospace2
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s1
    call    print_u32
    la      a0, str_dl_nospace3
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Ldl_ret

.Ldl_prep_file:
    la      a0, str_dl_receiving1
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s2
    call    print_u32
    la      a0, str_dl_receiving2
    li      a7, DOS_CONSOLE_PUTS
    ecall

    beqz    s0, .Ldl_create_new
    /* Overwrite existing file: seek(0) + truncate() */
    la      a0, file_ctx
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    bltz    a0, .Ldl_cancel_oafs
    la      a0, file_ctx
    call    oafs_file_truncate
    bltz    a0, .Ldl_cancel_oafs
    j       .Ldl_chunk_loop

.Ldl_create_new:
    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, name_buf
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Ldl_cancel_oafs

.Ldl_chunk_loop:
    la      a0, oaxf_sess
    la      a1, io_buf
    li      a2, OAXF_MAX_CHUNK
    call    oaxf_recv_chunk
    beqz    a0, .Ldl_done_ok
    bltz    a0, .Ldl_chunk_oaxf_err

    mv      s3, a0                      /* chunk_len */
    la      a0, file_ctx
    la      a1, io_buf
    mv      a2, s3
    call    oafs_file_write
    bltz    a0, .Ldl_write_err

    li      a7, DOS_SYS_YIELD
    ecall
    j       .Ldl_chunk_loop

.Ldl_done_ok:
    la      a0, str_dl_ok1
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s2
    call    print_u32
    la      a0, str_bytes_ret1
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, oaxf_sess
    call    oaxf_session_retries
    call    print_u32
    la      a0, str_bytes_ret2
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 0
    j       .Ldl_ret

.Ldl_chunk_oaxf_err:
    mv      s3, a0
    bnez    s0, 3f
    la      a0, dir_ctx
    la      a1, name_buf
    call    oafs_dir_delete             /* remove partial newly-created file */
3:
    mv      a0, s3
    call    print_oaxf_err
    li      a0, 1
    j       .Ldl_ret

.Ldl_write_err:
    mv      s3, a0
    la      a0, oaxf_sess
    call    oaxf_recv_cancel
    bnez    s0, 4f
    la      a0, dir_ctx
    la      a1, name_buf
    call    oafs_dir_delete
4:
    mv      a0, s3
    call    print_err
    li      a0, 1
    j       .Ldl_ret

.Ldl_cancel_oafs:
    mv      s3, a0
    la      a0, oaxf_sess
    call    oaxf_recv_cancel
    mv      a0, s3
    call    print_err
    li      a0, 1
    j       .Ldl_ret

.Ldl_is_dir:
    la      a0, str_err_is_dir
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Ldl_ret

.Ldl_oafs_err:
    call    print_err
    li      a0, 1

.Ldl_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start

/* ============================================================================
 * Internal Helper: walk_to_parent(a0 = abs_path, a1 = out_dir, a2 = out_name)
 *   -> a0 = ERR_OK (0) or < 0
 *   Walks a normalized absolute path from root, opening the parent directory
 *   into `out_dir` and copying the final component into `out_name`.
 *   Rejects `"/"` with ERR_INVALID_ARG.
 * ============================================================================ */
.section .text.walk_to_parent, "ax", @progbits
.type   walk_to_parent, @function
walk_to_parent:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* cursor */
    sw      s1, 20(sp)                  /* out_dir */
    sw      s2, 16(sp)                  /* out_name */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    la      a0, disk_ctx
    mv      a1, s1
    call    oafs_file_open_root
    bltz    a0, .Lwtp_ret

.Lwtp_loop:
    mv      a0, s0
    mv      a1, s2
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    bltz    a0, .Lwtp_ret
    beqz    a1, .Lwtp_root              /* "/" itself has no parent */
    mv      s0, a0                      /* next cursor (0 if final component) */
    beqz    s0, .Lwtp_ok

    /* Intermediate component: open and require directory */
    mv      a0, s1
    la      a1, tmp_file
    mv      a2, s2
    call    oafs_dir_open
    bltz    a0, .Lwtp_ret
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lwtp_not_found

    /* Copy tmp_file -> out_dir (OAFS_FILE_SIZE = 16 bytes = 4 words) */
    la      t0, tmp_file
    lw      t1, 0(t0)
    sw      t1, 0(s1)
    lw      t1, 4(t0)
    sw      t1, 4(s1)
    lw      t1, 8(t0)
    sw      t1, 8(s1)
    lw      t1, 12(t0)
    sw      t1, 12(s1)
    j       .Lwtp_loop

.Lwtp_ok:
    li      a0, ERR_OK
    j       .Lwtp_ret

.Lwtp_root:
    li      a0, ERR_INVALID_ARG
    j       .Lwtp_ret

.Lwtp_not_found:
    li      a0, OAFS_ERR_NOT_FOUND

.Lwtp_ret:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size walk_to_parent, . - walk_to_parent

/* ============================================================================
 * Internal Helper: print_u32(a0 = value)
 * ============================================================================ */
.section .text.print_u32, "ax", @progbits
.type   print_u32, @function
print_u32:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      a1, dec_buf
    li      a2, 16
    call    str_u32_to_dec
    la      a0, dec_buf
    li      a7, DOS_CONSOLE_PUTS
    ecall

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size print_u32, . - print_u32

/* ============================================================================
 * Internal Helper: print_err(a0 = err_code)
 * ============================================================================ */
.section .text.print_err, "ax", @progbits
.type   print_err, @function
print_err:
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, 1f
    li      t0, OAFS_ERR_NO_SPACE
    beq     a0, t0, 2f
    li      t0, OAFS_ERR_CORRUPT
    beq     a0, t0, 3f
    li      t0, OAFS_ERR_READ_ONLY
    beq     a0, t0, 4f
    li      t0, ERR_NO_DEVICE
    beq     a0, t0, 5f
    li      t0, ERR_IO
    beq     a0, t0, 6f
    li      t0, PATH_ERR_TOO_LONG
    beq     a0, t0, 7f
    la      a0, str_err_invalid
    j       8f
1:  la      a0, str_err_not_found
    j       8f
2:  la      a0, str_err_no_space
    j       8f
3:  la      a0, str_err_corrupt
    j       8f
4:  la      a0, str_err_read_only
    j       8f
5:  la      a0, str_err_no_dev
    j       8f
6:  la      a0, str_err_io
    j       8f
7:  la      a0, str_err_too_long
8:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    ret
.size print_err, . - print_err

/* ============================================================================
 * Internal Helper: print_oaxf_err(a0 = err_code)
 * ============================================================================ */
.section .text.print_oaxf_err, "ax", @progbits
.type   print_oaxf_err, @function
print_oaxf_err:
    li      t0, OAXF_ERR_TIMEOUT
    beq     a0, t0, 1f
    li      t0, OAXF_ERR_CANCELLED
    beq     a0, t0, 2f
    li      t0, OAXF_ERR_RETRIES
    beq     a0, t0, 3f
    li      t0, OAXF_ERR_PROTOCOL
    beq     a0, t0, 4f
    j       print_err
1:  la      a0, str_oaxf_timeout
    j       5f
2:  la      a0, str_oaxf_cancelled
    j       5f
3:  la      a0, str_oaxf_retries
    j       5f
4:  la      a0, str_oaxf_proto
5:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    ret
.size print_oaxf_err, . - print_oaxf_err

/* ============================================================================
 * Read-Only Strings
 * ============================================================================ */
.section .rodata
str_usage_dl:           .asciz "Usage: dl <path>\n"
str_pfx_dl:             .asciz "dl> "
str_cancel:             .asciz "cancel"

str_dl_exists1:         .asciz "Note: '"
str_dl_exists2:         .asciz "' exists and will be overwritten.\n"
str_dl_ready1:          .asciz "Ready to receive '"
str_dl_ready2:          .asciz "' from serial OAXF...\nStart transmitting now, or enter 'cancel' to cancel.\n"
str_dl_cancelled:       .asciz "Download cancelled.\n"
str_dl_nospace1:        .asciz "Disk full (need "
str_dl_nospace2:        .asciz " blocks, "
str_dl_nospace3:        .asciz " available).\n"
str_dl_receiving1:      .asciz "Receiving "
str_dl_receiving2:      .asciz " bytes...\n"
str_dl_ok1:             .asciz "Received "
str_bytes_ret1:         .asciz " bytes ("
str_bytes_ret2:         .asciz " retries).\n"

str_oaxf_timeout:       .asciz "Serial transfer timed out.\n"
str_oaxf_cancelled:     .asciz "Serial transfer cancelled by host.\n"
str_oaxf_retries:       .asciz "Serial transfer failed (too many retries).\n"
str_oaxf_proto:         .asciz "Serial transfer protocol error.\n"

str_err_not_found:      .asciz "Not found.\n"
str_err_no_space:       .asciz "Disk full.\n"
str_err_corrupt:        .asciz "Filesystem corrupt.\n"
str_err_read_only:      .asciz "Volume is read-only.\n"
str_err_no_dev:         .asciz "No disk inserted.\n"
str_err_io:             .asciz "Disk I/O error.\n"
str_err_too_long:       .asciz "Path or name too long.\n"
str_err_invalid:        .asciz "Invalid path or argument.\n"
str_err_is_dir:         .asciz "Is a directory.\n"

/* ============================================================================
 * BSS Buffers
 * ============================================================================ */
.section .bss
.balign 4
disk_ctx:               .space OAFS_DISK_SIZE
dir_ctx:                .space OAFS_FILE_SIZE
file_ctx:               .space OAFS_FILE_SIZE
tmp_file:               .space OAFS_FILE_SIZE
oaxf_sess:              .space OAXF_SESSION_SIZE
.balign 4
io_buf:                 .space OAXF_MAX_CHUNK + 4
cwd_buf:                .space PATH_BUF_SIZE
path_buf:               .space PATH_BUF_SIZE
name_buf:               .space PATH_COMPONENT_BUF_SIZE
resp_buf:               .space RESP_BUF_SIZE
dec_buf:                .space 16
