/*
 * ============================================================================
 * Oasis32 DOS Utility — `ul` (Upload File to Host over Serial OAXF)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/ul` (DOS executable).
 *
 * Usage:
 *   ul <path>
 *
 * Opens a regular file from the mounted OasisFS user volume and transmits it
 * to the host over serial using OAXF v1 (`tools/oaxf_recv.py` on the host).
 *
 * Reference: docs/helpfiles/ul.txt, docs/helpfiles/oaxf-api.txt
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

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* argc -> total_size */
    sw      s1, 20(sp)                  /* argv -> remaining */
    sw      s2, 16(sp)                  /* chunk_len / cursor */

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
    beq     s0, t0, .Lul_resolve
    la      a0, str_usage_ul
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lul_ret

.Lul_resolve:
    /* Fetch DOS CWD and resolve source path */
    la      a0, cwd_buf
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Lul_oafs_err

    la      a0, cwd_buf
    lw      a1, 4(s1)                   /* argv[1] */
    la      a2, path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lul_oafs_err

    /* Open user OasisFS volume */
    la      a0, disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lul_oafs_err

    /* Open target file by walking path_buf from root */
    la      a0, disk_ctx
    la      a1, dir_ctx
    call    oafs_file_open_root
    bltz    a0, .Lul_oafs_err

    la      s2, path_buf                /* s2 = path cursor */
.Lul_walk:
    mv      a0, s2
    la      a1, comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    bltz    a0, .Lul_oafs_err
    beqz    a1, .Lul_is_dir             /* "/" itself is a directory */
    mv      s2, a0                      /* next cursor (0 if final) */

    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, comp_buf
    call    oafs_dir_open
    bltz    a0, .Lul_oafs_err

    beqz    s2, .Lul_opened

    /* Intermediate component must be a directory */
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lul_not_found

    /* Copy file_ctx -> dir_ctx (OAFS_FILE_SIZE = 16 bytes = 4 words) */
    la      t0, file_ctx
    la      t1, dir_ctx
    lw      t2, 0(t0)
    sw      t2, 0(t1)
    lw      t2, 4(t0)
    sw      t2, 4(t1)
    lw      t2, 8(t0)
    sw      t2, 8(t1)
    lw      t2, 12(t0)
    sw      t2, 12(t1)
    j       .Lul_walk

.Lul_opened:
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lul_is_dir

    la      a0, file_ctx
    call    oafs_file_stat
    bltz    a0, .Lul_oafs_err
    mv      s0, a1                      /* total_size */
    mv      s1, a1                      /* remaining */

    la      a0, str_ul_sending1
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s0
    call    print_u32
    la      a0, str_ul_sending2
    li      a7, DOS_CONSOLE_PUTS
    ecall

    la      a0, oaxf_sess
    mv      a1, s0
    call    oaxf_send_begin
    bltz    a0, .Lul_oaxf_err

.Lul_loop:
    beqz    s1, .Lul_ok
    li      a2, OAXF_MAX_CHUNK
    bleu    a2, s1, 1f
    mv      a2, s1
1:
    la      a0, file_ctx
    la      a1, io_buf
    call    oafs_file_read
    blez    a0, .Lul_read_err
    mv      s2, a0

    la      a0, oaxf_sess
    la      a1, io_buf
    mv      a2, s2
    call    oaxf_send_chunk
    bltz    a0, .Lul_oaxf_err

    sub     s1, s1, s2
    li      a7, DOS_SYS_YIELD
    ecall
    j       .Lul_loop

.Lul_ok:
    la      a0, str_ul_ok1
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s0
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
    j       .Lul_ret

.Lul_not_found:
    li      a0, OAFS_ERR_NOT_FOUND
    j       .Lul_oafs_err

.Lul_read_err:
    bnez    a0, .Lul_oafs_err
    li      a0, ERR_IO
.Lul_oafs_err:
    call    print_err
    li      a0, 1
    j       .Lul_ret

.Lul_oaxf_err:
    call    print_oaxf_err
    li      a0, 1
    j       .Lul_ret

.Lul_is_dir:
    la      a0, str_err_is_dir
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1

.Lul_ret:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start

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
    li      t0, OAFS_ERR_CORRUPT
    beq     a0, t0, 2f
    li      t0, ERR_NO_DEVICE
    beq     a0, t0, 3f
    li      t0, ERR_IO
    beq     a0, t0, 4f
    li      t0, PATH_ERR_TOO_LONG
    beq     a0, t0, 5f
    la      a0, str_err_invalid
    j       6f
1:  la      a0, str_err_not_found
    j       6f
2:  la      a0, str_err_corrupt
    j       6f
3:  la      a0, str_err_no_dev
    j       6f
4:  la      a0, str_err_io
    j       6f
5:  la      a0, str_err_too_long
6:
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
str_usage_ul:           .asciz "Usage: ul <path>\n"
str_ul_sending1:        .asciz "Sending "
str_ul_sending2:        .asciz " bytes over serial OAXF...\n"
str_ul_ok1:             .asciz "Sent "
str_bytes_ret1:         .asciz " bytes ("
str_bytes_ret2:         .asciz " retries).\n"

str_oaxf_timeout:       .asciz "Serial transfer timed out.\n"
str_oaxf_cancelled:     .asciz "Serial transfer cancelled by host.\n"
str_oaxf_retries:       .asciz "Serial transfer failed (too many retries).\n"
str_oaxf_proto:         .asciz "Serial transfer protocol error.\n"

str_err_not_found:      .asciz "Not found.\n"
str_err_corrupt:        .asciz "Filesystem corrupt.\n"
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
oaxf_sess:              .space OAXF_SESSION_SIZE
.balign 4
io_buf:                 .space OAXF_MAX_CHUNK + 4
cwd_buf:                .space PATH_BUF_SIZE
path_buf:               .space PATH_BUF_SIZE
comp_buf:               .space PATH_COMPONENT_BUF_SIZE
dec_buf:                .space 16
