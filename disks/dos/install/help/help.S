/*
 * ============================================================================
 * Oasis32 DOS Utility — `help` (On-System Documentation Viewer)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/help` (DOS executable).
 *
 * Usage:
 *   help            Display `toc.txt`.
 *   help <topic>    Display `<topic>.txt` (case-insensitive).
 *
 * Searches `/dos/helpfiles/<topic>.txt` first, then `/lib/helpfiles/<topic>.txt`
 * (first match wins), and enqueues `ed --readonly <matched_path>` in
 * `/tmp/cmdqueue` (`DOS_CMDQUEUE_PATH`) so Oasis32 DOS tail-calls the
 * fullscreen viewer immediately upon exit.
 *
 * Reference: docs/helpfiles/help.txt, docs/helpfiles/dos-abi.txt
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "dos_abi.h"
#include "oafs.h"
#include "strings.h"

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                              /* s0 = argc */
    mv      s1, a1                              /* s1 = argv */

    /* Zero .bss */
    la      t0, __bss_start
    la      t1, __bss_end
.Lbss_zero:
    bgeu    t0, t1, .Lbss_done
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       .Lbss_zero
.Lbss_done:

    /* Parse arguments: argc == 1 (toc) or argc == 2 (topic) */
    li      t0, 1
    beq     s0, t0, .Larg_toc
    li      t0, 2
    bne     s0, t0, .Lusage

    lw      s2, 4(s1)                           /* s2 = argv[1] (topic) */
    j       .Lbuild_name

.Larg_toc:
    li      s2, 0                               /* NULL -> "toc.txt" */

.Lbuild_name:
    mv      a0, s2
    la      a1, filename_buf
    li      a2, OAFS_NAME_BUF_SIZE
    call    help_build_filename
    bltz    a0, .Lerr_invalid_topic

    /* 1. Open user OasisFS volume */
    la      a0, disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lerr_disk

    /* 2. Search /dos/helpfiles first, then /lib/helpfiles (first match wins) */
    la      a0, str_dir_dos
    call    help_try_open_in
    bltz    a0, .Lerr_disk
    beqz    a0, .Ltry_lib
    la      s3, str_ed_pfx_dos
    j       .Lenqueue

.Ltry_lib:
    la      a0, str_dir_lib
    call    help_try_open_in
    bltz    a0, .Lerr_disk
    beqz    a0, .Lerr_topic_missing
    la      s3, str_ed_pfx_lib

.Lenqueue:
    /* 3. Enqueue `ed --readonly <dir>/helpfiles/<filename_buf>\n` in /tmp/cmdqueue */
    la      a0, disk_ctx
    la      a1, dir_ctx
    call    oafs_file_open_root
    bltz    a0, .Lerr_disk

    /* Open or create /tmp */
    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, str_dir_tmp
    call    oafs_dir_open
    bgez    a0, .Lsys_opened
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lerr_disk

    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, str_dir_tmp
    li      a3, OAFS_FLAG_DIR
    li      a4, 0
    call    oafs_dir_create
    bltz    a0, .Lerr_disk
    j       .Lsys_ready

.Lsys_opened:
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lerr_disk

.Lsys_ready:
    call    copy_file_to_dir                    /* dir_ctx = /tmp */

    /* Open or create /tmp/cmdqueue */
    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, str_cmdqueue
    call    oafs_dir_open
    bgez    a0, .Lcq_opened
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Lerr_disk

    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, str_cmdqueue
    li      a3, 0
    li      a4, 0
    call    oafs_dir_create
    bltz    a0, .Lerr_disk
    j       .Lcq_write

.Lcq_opened:
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lerr_disk
    la      a0, file_ctx
    li      a1, 0
    li      a2, OAFS_SEEK_END
    call    oafs_file_seek
    bltz    a0, .Lerr_disk

.Lcq_write:
    /* Build "ed --readonly <dir>/helpfiles/<filename_buf>\n" into io_buf */
    la      t0, io_buf
    mv      t1, s3
1:
    lbu     t2, 0(t1)
    beqz    t2, 2f
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       1b
2:
    la      t1, filename_buf
3:
    lbu     t2, 0(t1)
    beqz    t2, 4f
    sb      t2, 0(t0)
    addi    t0, t0, 1
    addi    t1, t1, 1
    j       3b
4:
    li      t2, 0x0A                            /* '\n' */
    sb      t2, 0(t0)
    addi    t0, t0, 1

    la      t1, io_buf
    sub     a2, t0, t1                          /* byte length */
    la      a0, file_ctx
    mv      a1, t1
    call    oafs_file_write
    bltz    a0, .Lerr_disk

.Lexit_ok:
    li      a0, 0
    j       .Lret

.Lusage:
    la      a0, str_usage
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lerr_invalid_topic:
    la      a0, str_err_invalid_pfx
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s2
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, str_err_hint
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lerr_topic_missing:
    beqz    s2, .Lerr_not_installed
    la      a0, str_err_not_found_pfx
    li      a7, DOS_CONSOLE_PUTS
    ecall
    mv      a0, s2
    li      a7, DOS_CONSOLE_PUTS
    ecall
    la      a0, str_err_hint
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lerr_not_installed:
    la      a0, str_err_not_installed
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lret

.Lerr_disk:
    la      a0, str_err_disk
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1

.Lret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start

/* ============================================================================
 * help_try_open_in(a0 = top_dir_cstr) -> a0 = 1 (found), 0 (missing), -1 (I/O)
 *   Checks whether `/<top_dir_cstr>/helpfiles/<filename_buf>` exists as a
 *   regular file on the already-opened `disk_ctx`.
 * ============================================================================ */
.section .text.help_try_open_in, "ax", @progbits
.type   help_try_open_in, @function
help_try_open_in:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0,  8(sp)
    mv      s0, a0

    la      a0, disk_ctx
    la      a1, dir_ctx
    call    oafs_file_open_root
    bltz    a0, .Lhto_io

    /* Descend into /<top_dir_cstr> */
    la      a0, dir_ctx
    la      a1, file_ctx
    mv      a2, s0
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lhto_miss
    bltz    a0, .Lhto_io
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lhto_miss
    call    copy_file_to_dir

    /* Descend into /<top_dir_cstr>/helpfiles */
    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, str_dir_helpfiles
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lhto_miss
    bltz    a0, .Lhto_io
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lhto_miss
    call    copy_file_to_dir

    /* Open /<top_dir_cstr>/helpfiles/<filename_buf> */
    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, filename_buf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lhto_miss
    bltz    a0, .Lhto_io
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lhto_miss

    li      a0, 1
    j       .Lhto_ret
.Lhto_miss:
    li      a0, 0
    j       .Lhto_ret
.Lhto_io:
    li      a0, -1
.Lhto_ret:
    lw      s0,  8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size help_try_open_in, . - help_try_open_in

/* ============================================================================
 * Pure Helper: help_build_filename(a0 = topic_or_null, a1 = dst, a2 = dst_size)
 *   -> a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 *
 * Validates `<topic>` and writes lowercase `<topic>.txt` (or `"toc.txt"` when
 * `a0 == NULL`) into `dst`. Rejects empty strings, `"."`, `".."`, `'/'`,
 * control/non-ASCII bytes, and names whose `<topic>.txt` exceeds `dst_size - 1`.
 * ============================================================================ */
.section .text.help_build_filename, "ax", @progbits
.type   help_build_filename, @function
help_build_filename:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    mv      s0, a1                              /* s0 = dst base */

    /* Require dst != NULL and dst_size >= 8 (enough for "toc.txt\0") */
    beqz    a1, .Lhbf_err
    li      t0, 8
    bltu    a2, t0, .Lhbf_err

    /* NULL topic -> default "toc.txt" */
    bnez    a0, .Lhbf_topic
    mv      a0, s0
    la      a1, str_default_toc
    /* a2 already holds dst_size */
    call    str_copy
    bltz    a0, .Lhbf_err
    li      a0, ERR_OK
    j       .Lhbf_ret

.Lhbf_topic:
    /* Max topic length = dst_size - 5 (room for ".txt\0") */
    addi    t4, a2, -5                          /* t4 = max_topic_len */
    mv      t0, a0                              /* t0 = src cursor */
    mv      t1, s0                              /* t1 = dst cursor */
    li      t2, 0                               /* t2 = len */

.Lhbf_scan:
    lbu     t3, 0(t0)
    beqz    t3, .Lhbf_scan_done

    /* Reject length overflow */
    bgeu    t2, t4, .Lhbf_err

    /* Reject '/' (0x2F), control chars (< 0x20), and non-ASCII (> 0x7E) */
    li      t5, 0x2F
    beq     t3, t5, .Lhbf_err
    li      t5, 0x20
    bltu    t3, t5, .Lhbf_err
    li      t5, 0x7E
    bgtu    t3, t5, .Lhbf_err

    sb      t3, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t2, t2, 1
    j       .Lhbf_scan

.Lhbf_scan_done:
    /* Reject empty string "" */
    beqz    t2, .Lhbf_err

    /* Reject "." and ".." */
    li      t5, 0x2E                            /* '.' */
    lbu     t3, 0(s0)
    bne     t3, t5, .Lhbf_append_ext
    li      t6, 1
    beq     t2, t6, .Lhbf_err                   /* "." */
    li      t6, 2
    bne     t2, t6, .Lhbf_append_ext
    lbu     t3, 1(s0)
    beq     t3, t5, .Lhbf_err                   /* ".." */

.Lhbf_append_ext:
    /* Append ".txt\0" at t1 */
    li      t3, '.'
    sb      t3, 0(t1)
    li      t3, 't'
    sb      t3, 1(t1)
    li      t3, 'x'
    sb      t3, 2(t1)
    li      t3, 't'
    sb      t3, 3(t1)
    sb      zero, 4(t1)

    /* Lowercase in-place for case-insensitive topic lookup */
    mv      a0, s0
    call    str_tolower
    bltz    a0, .Lhbf_err

    li      a0, ERR_OK
    j       .Lhbf_ret

.Lhbf_err:
    li      a0, ERR_INVALID_ARG

.Lhbf_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size help_build_filename, . - help_build_filename

/* ============================================================================
 * Internal Helper: copy_file_to_dir()
 *   Copies `file_ctx` -> `dir_ctx` (OAFS_FILE_SIZE = 16 bytes = 4 words).
 * ============================================================================ */
.section .text.copy_file_to_dir, "ax", @progbits
.type   copy_file_to_dir, @function
copy_file_to_dir:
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
    ret
.size copy_file_to_dir, . - copy_file_to_dir

/* ============================================================================
 * Read-Only Strings
 * ============================================================================ */
.section .rodata
str_dir_dos:            .asciz "dos"
str_dir_lib:            .asciz "lib"
str_dir_helpfiles:      .asciz "helpfiles"
str_dir_tmp:            .asciz "tmp"
str_cmdqueue:           .asciz "cmdqueue"
str_ed_pfx_dos:         .asciz "ed --readonly /dos/helpfiles/"
str_ed_pfx_lib:         .asciz "ed --readonly /lib/helpfiles/"
str_default_toc:        .asciz "toc.txt"

str_usage:              .asciz "Usage: help [topic]\n"
str_err_invalid_pfx:    .asciz "Invalid help topic: "
str_err_not_found_pfx:  .asciz "Help topic not found: "
str_err_hint:           .asciz "\nRun 'help' for the table of contents.\n"
str_err_not_installed:  .asciz "Helpfiles not installed. Run 'reinstall' first.\n"
str_err_disk:           .asciz "Disk I/O error.\n"

/* ============================================================================
 * BSS Buffers
 * ============================================================================ */
.section .bss
.balign 4
disk_ctx:               .space OAFS_DISK_SIZE
dir_ctx:                .space OAFS_FILE_SIZE
file_ctx:               .space OAFS_FILE_SIZE
filename_buf:           .space OAFS_NAME_BUF_SIZE
.balign 4
io_buf:                 .space DISK_SECTOR_SIZE + 4
