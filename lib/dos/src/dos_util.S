/*
 * ============================================================================
 * Oasis32 DOS Cold-Tool Utility Library (`oasis32_dos_util`)
 * ============================================================================
 * Reusable public-ABI helpers for DOS executables (`/dos/bin/*` and user
 * programs): console character/u32/error printing, CWD + path resolution +
 * volume open, and single-pass OasisFS path traversal.
 *
 * Strictly uses public BIOS + DOS ABIs (`dos_abi.h`, `oafs.h`, `path.h`,
 * `strings.h`). Zero global `.data` or `.bss`; every function lives in its
 * own `.text.<fn>` section so `--gc-sections` strips unused helpers.
 * ============================================================================
 */

#include "dos_abi.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

/* ============================================================================
 * Public: dos_util_putc(a0 = ch) -> a0 = ERR_OK or < 0
 *   Prints a single ASCII character via `DOS_CONSOLE_PUTS`.
 * ============================================================================ */
.section .text.dos_util_putc, "ax", @progbits
.global dos_util_putc
.type   dos_util_putc, @function
dos_util_putc:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    sb      a0, 0(sp)
    sb      zero, 1(sp)
    mv      a0, sp
    li      a7, DOS_CONSOLE_PUTS
    ecall

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size dos_util_putc, . - dos_util_putc

/* ============================================================================
 * Public: dos_util_print_u32(a0 = value) -> a0 = ERR_OK or < 0
 *   Formats `value` as unsigned decimal and prints it via `DOS_CONSOLE_PUTS`.
 * ============================================================================ */
.section .text.dos_util_print_u32, "ax", @progbits
.global dos_util_print_u32
.type   dos_util_print_u32, @function
dos_util_print_u32:
    addi    sp, sp, -32
    sw      ra, 28(sp)

    mv      a1, sp
    li      a2, 16
    call    str_u32_to_dec
    mv      a0, sp
    li      a7, DOS_CONSOLE_PUTS
    ecall

    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size dos_util_print_u32, . - dos_util_print_u32

/* ============================================================================
 * Public: dos_util_print_err(a0 = err_code)
 *   Prints a human-readable error message for BIOS / OAFS / Path error codes.
 * ============================================================================ */
.section .text.dos_util_print_err, "ax", @progbits
.global dos_util_print_err
.type   dos_util_print_err, @function
dos_util_print_err:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lpe_not_found
    li      t0, OAFS_ERR_EXISTS
    beq     a0, t0, .Lpe_exists
    li      t0, OAFS_ERR_NO_SPACE
    beq     a0, t0, .Lpe_no_space
    li      t0, OAFS_ERR_NOT_EMPTY
    beq     a0, t0, .Lpe_not_empty
    li      t0, OAFS_ERR_CORRUPT
    beq     a0, t0, .Lpe_corrupt
    li      t0, OAFS_ERR_READ_ONLY
    beq     a0, t0, .Lpe_read_only
    li      t0, ERR_NO_DEVICE
    beq     a0, t0, .Lpe_no_dev
    li      t0, ERR_IO
    beq     a0, t0, .Lpe_io
    li      t0, PATH_ERR_TOO_LONG
    beq     a0, t0, .Lpe_too_long

    la      a0, str_du_err_invalid
    j       .Lpe_print
.Lpe_not_found:
    la      a0, str_du_err_not_found
    j       .Lpe_print
.Lpe_exists:
    la      a0, str_du_err_exists
    j       .Lpe_print
.Lpe_no_space:
    la      a0, str_du_err_no_space
    j       .Lpe_print
.Lpe_not_empty:
    la      a0, str_du_err_not_empty
    j       .Lpe_print
.Lpe_corrupt:
    la      a0, str_du_err_corrupt
    j       .Lpe_print
.Lpe_read_only:
    la      a0, str_du_err_read_only
    j       .Lpe_print
.Lpe_no_dev:
    la      a0, str_du_err_no_dev
    j       .Lpe_print
.Lpe_io:
    la      a0, str_du_err_io
    j       .Lpe_print
.Lpe_too_long:
    la      a0, str_du_err_too_long
.Lpe_print:
    li      a7, DOS_CONSOLE_PUTS
    ecall

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size dos_util_print_err, . - dos_util_print_err

/* ============================================================================
 * Public: dos_util_walk_to_parent(a0 = disk_ptr, a1 = abs_path,
 *                                 a2 = out_parent_dir, a3 = out_leaf_48)
 *         -> a0 = ERR_OK or < 0
 *   Single-pass traversal of a normalized absolute path: opens root on
 *   `disk_ptr` and descends all intermediate directories so `out_parent_dir`
 *   is positioned on the parent directory and `out_leaf_48` holds the final
 *   component name. Rejects "/" with `ERR_INVALID_ARG`.
 * ============================================================================ */
.section .text.dos_util_walk_to_parent, "ax", @progbits
.global dos_util_walk_to_parent
.type   dos_util_walk_to_parent, @function
dos_util_walk_to_parent:
    /* Stack: [0..15] tmp_file (16 B), [16..47] saved regs */
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* cursor */
    sw      s1, 36(sp)                  /* out_parent_dir */
    sw      s2, 32(sp)                  /* out_leaf_48 */
    mv      s0, a1
    mv      s1, a2
    mv      s2, a3

    /* Reject "/" (no parent/leaf split) */
    lbu     t0, 0(s0)
    li      t1, PATH_SEP
    bne     t0, t1, .Lwtp_invalid
    lbu     t0, 1(s0)
    beqz    t0, .Lwtp_invalid

    /* Open root directory (a0 already holds disk_ptr) */
    mv      a1, s1
    call    oafs_file_open_root
    bltz    a0, .Lwtp_ret

.Lwtp_loop:
    mv      a0, s0
    mv      a1, s2
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    bltz    a0, .Lwtp_ret
    beqz    a0, .Lwtp_ok                /* final component reached */

    /* Intermediate component: open and verify it is a directory */
    mv      s0, a0                      /* advance cursor */
    mv      a0, s1
    mv      a1, sp                      /* tmp_file on stack */
    mv      a2, s2
    call    oafs_dir_open
    bltz    a0, .Lwtp_ret

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lwtp_invalid           /* intermediate is a file, not dir */

    /* Copy 16-byte oafs_file handle tmp_file -> out_parent_dir */
    lw      t1, 0(sp)
    lw      t2, 4(sp)
    lw      t3, 8(sp)
    lw      t4, 12(sp)
    sw      t1, 0(s1)
    sw      t2, 4(s1)
    sw      t3, 8(s1)
    sw      t4, 12(s1)
    j       .Lwtp_loop

.Lwtp_ok:
    li      a0, ERR_OK
    j       .Lwtp_ret

.Lwtp_invalid:
    li      a0, ERR_INVALID_ARG

.Lwtp_ret:
    lw      s2, 32(sp)
    lw      s1, 36(sp)
    lw      s0, 40(sp)
    lw      ra, 44(sp)
    addi    sp, sp, 48
    ret
.size dos_util_walk_to_parent, . - dos_util_walk_to_parent

/* ============================================================================
 * Public: dos_util_open_path(a0 = disk_ptr, a1 = abs_path, a2 = out_file)
 *         -> a0 = ERR_OK or < 0, a1 = flags (OAFS_FLAG_*)
 *   Opens any normalized absolute path (including "/") into `out_file`.
 * ============================================================================ */
.section .text.dos_util_open_path, "ax", @progbits
.global dos_util_open_path
.type   dos_util_open_path, @function
dos_util_open_path:
    /* Stack: [0..15] parent_file (16 B), [16..63] leaf_buf (48 B), [64..95] regs */
    addi    sp, sp, -96
    sw      ra, 92(sp)
    sw      s0, 88(sp)                  /* disk_ptr */
    sw      s1, 84(sp)                  /* abs_path */
    sw      s2, 80(sp)                  /* out_file */
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    /* Special case: "/" -> open root directory */
    lbu     t0, 0(s1)
    li      t1, PATH_SEP
    bne     t0, t1, .Lfop_invalid
    lbu     t0, 1(s1)
    bnez    t0, .Lfop_walk

    mv      a0, s0
    mv      a1, s2
    call    oafs_file_open_root
    bltz    a0, .Lfop_ret
    li      a1, OAFS_FLAG_USED | OAFS_FLAG_DIR
    j       .Lfop_ret

.Lfop_walk:
    mv      a0, s0
    mv      a1, s1
    mv      a2, sp                      /* parent_file */
    addi    a3, sp, 16                  /* leaf_buf (48 B) */
    call    dos_util_walk_to_parent
    bltz    a0, .Lfop_ret

    mv      a0, sp                      /* parent_file */
    mv      a1, s2                      /* out_file */
    addi    a2, sp, 16                  /* leaf_buf */
    call    oafs_dir_open
    j       .Lfop_ret

.Lfop_invalid:
    li      a0, ERR_INVALID_ARG
    li      a1, 0

.Lfop_ret:
    lw      s2, 80(sp)
    lw      s1, 84(sp)
    lw      s0, 88(sp)
    lw      ra, 92(sp)
    addi    sp, sp, 96
    ret
.size dos_util_open_path, . - dos_util_open_path

/* ============================================================================
 * Public: dos_util_mount_and_resolve(a0 = disk_ptr, a1 = raw_path,
 *                                    a2 = abs_out_256, a3 = cwd_out_256_or_0)
 *         -> a0 = ERR_OK or < 0
 *   Queries DOS's CWD (`DOS_GET_CWD`), resolves `raw_path` into `abs_out_256`,
 *   and opens the user OasisFS volume (`DOS_USER_FS_SUPER_LBA`) into `disk_ptr`.
 *   If `cwd_out_256_or_0 != 0`, uses that buffer to store the CWD; otherwise
 *   uses a temporary 256-byte stack buffer.
 * ============================================================================ */
.section .text.dos_util_mount_and_resolve, "ax", @progbits
.global dos_util_mount_and_resolve
.type   dos_util_mount_and_resolve, @function
dos_util_mount_and_resolve:
    /* Stack: [0..255] tmp_cwd_buf, [256..287] saved regs */
    addi    sp, sp, -288
    sw      ra, 284(sp)
    sw      s0, 280(sp)                 /* disk_ptr */
    sw      s1, 276(sp)                 /* raw_path */
    sw      s2, 272(sp)                 /* abs_out_256 */
    sw      s3, 268(sp)                 /* cwd_buf */
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    bnez    s3, 1f
    mv      s3, sp                      /* use stack tmp_cwd_buf */
1:
    mv      a0, s3
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Lmar_ret

    mv      a0, s3
    mv      a1, s1
    mv      a2, s2
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmar_ret

    mv      a0, s0
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open

.Lmar_ret:
    lw      s3, 268(sp)
    lw      s2, 272(sp)
    lw      s1, 276(sp)
    lw      s0, 280(sp)
    lw      ra, 284(sp)
    addi    sp, sp, 288
    ret
.size dos_util_mount_and_resolve, . - dos_util_mount_and_resolve

/* ============================================================================
 * Read-Only Error Strings (only linked if `dos_util_print_err` is referenced)
 * ============================================================================ */
.section .rodata.dos_util_print_err, "a", @progbits
str_du_err_not_found:   .asciz "Not found.\n"
str_du_err_exists:      .asciz "Already exists.\n"
str_du_err_no_space:    .asciz "Disk full.\n"
str_du_err_not_empty:   .asciz "Directory not empty.\n"
str_du_err_corrupt:     .asciz "Filesystem corrupt.\n"
str_du_err_read_only:   .asciz "Volume is read-only.\n"
str_du_err_no_dev:      .asciz "No disk inserted.\n"
str_du_err_io:          .asciz "Disk I/O error.\n"
str_du_err_too_long:    .asciz "Path or name too long.\n"
str_du_err_invalid:     .asciz "Invalid path or argument.\n"
