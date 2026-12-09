/*
 * ============================================================================
 * Oasis32 DOS Cold-Tool Utility Library (`oasis32_dos_util`)
 * ============================================================================
 * Reusable public-ABI helpers for DOS executables (`/dos/bin/*`,
 * `oasis32_dos_tools`, and user programs):
 *   - Sink-aware output: `dos_util_console_puts`, `dos_util_putc`,
 *     `dos_util_print_u32`, `dos_util_err_str`, `dos_util_print_err`
 *   - Cold-tool entry wrapper: `dos_util_run_tool`
 *   - Path & OasisFS helpers: `dos_util_walk_to_parent`, `dos_util_open_path`,
 *     `dos_util_mount_and_resolve`, `dos_util_copy_file`,
 *     `dos_util_path_basename`, `dos_util_path_is_same_or_ancestor`,
 *     `dos_util_path_same_parent`
 *
 * Strictly uses public BIOS + DOS ABIs (`dos_abi.h`, `oafs.h`, `path.h`,
 * `strings.h`). Zero global `.data` or `.bss`; every function lives in its
 * own `.text.<fn>` section so `--gc-sections` strips unused helpers.
 * ============================================================================
 */

#include "abi/devices.h"
#include "dos_abi.h"
#include "dos_tools.h"
#include "glob.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

/* ============================================================================
 * Public: dos_util_console_puts(a0 = cstr) -> a0 = ERR_OK or < 0
 *   Default `puts_fn` sink for DOS executables: prints `cstr` via
 *   `DOS_CONSOLE_PUTS`.
 * ============================================================================ */
.section .text.dos_util_console_puts, "ax", @progbits
.global dos_util_console_puts
.type   dos_util_console_puts, @function
dos_util_console_puts:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    ret
.size dos_util_console_puts, . - dos_util_console_puts

/* ============================================================================
 * Public: dos_util_yield() -> a0 = ERR_OK
 *   Default `yield_fn` callback for DOS executables: yields cooperatively to
 *   the resident DOS UI via `DOS_SYS_YIELD`.
 * ============================================================================ */
.section .text.dos_util_yield, "ax", @progbits
.global dos_util_yield
.type   dos_util_yield, @function
dos_util_yield:
    li      a7, DOS_SYS_YIELD
    ecall
    ret
.size dos_util_yield, . - dos_util_yield

/* ============================================================================
 * Public: dos_util_set_busy(a0 = label_cstr_or_0) -> a0 = ERR_OK or < 0
 *   Default `set_busy_fn` callback for DOS executables: overrides the busy
 *   spinner prompt label via `DOS_UI_SET_BUSY_PROMPT` (NULL reverts to exe name).
 * ============================================================================ */
.section .text.dos_util_set_busy, "ax", @progbits
.global dos_util_set_busy
.type   dos_util_set_busy, @function
dos_util_set_busy:
    li      a7, DOS_UI_SET_BUSY_PROMPT
    ecall
    ret
.size dos_util_set_busy, . - dos_util_set_busy

/* ============================================================================
 * Public: dos_util_putc(a0 = ch, a1 = puts_fn) -> a0 = puts_fn return
 *   Prints a single ASCII character via `puts_fn(cstr)`.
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
    jalr    a1

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size dos_util_putc, . - dos_util_putc

/* ============================================================================
 * Public: dos_util_print_u32(a0 = value, a1 = puts_fn) -> a0 = puts_fn return
 *   Formats `value` as unsigned decimal and prints it via `puts_fn(cstr)`.
 * ============================================================================ */
.section .text.dos_util_print_u32, "ax", @progbits
.global dos_util_print_u32
.type   dos_util_print_u32, @function
dos_util_print_u32:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    mv      s0, a1

    mv      a1, sp
    li      a2, 16
    call    str_u32_to_dec
    mv      a0, sp
    jalr    s0

    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size dos_util_print_u32, . - dos_util_print_u32

/* ============================================================================
 * Public: dos_util_err_str(a0 = err_code) -> a0 = cstr
 *   Pure lookup returning a human-readable NUL-terminated error message (with
 *   trailing '\n') for BIOS / OAFS / Path error codes.
 * ============================================================================ */
.section .text.dos_util_err_str, "ax", @progbits
.global dos_util_err_str
.type   dos_util_err_str, @function
dos_util_err_str:
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Les_not_found
    li      t0, OAFS_ERR_EXISTS
    beq     a0, t0, .Les_exists
    li      t0, OAFS_ERR_NO_SPACE
    beq     a0, t0, .Les_no_space
    li      t0, OAFS_ERR_NOT_EMPTY
    beq     a0, t0, .Les_not_empty
    li      t0, OAFS_ERR_CORRUPT
    beq     a0, t0, .Les_corrupt
    li      t0, OAFS_ERR_READ_ONLY
    beq     a0, t0, .Les_read_only
    li      t0, ERR_NO_DEVICE
    beq     a0, t0, .Les_no_dev
    li      t0, ERR_IO
    beq     a0, t0, .Les_io
    li      t0, PATH_ERR_TOO_LONG
    beq     a0, t0, .Les_too_long
    li      t0, GLOB_ERR_TOO_MANY_WILDCARDS
    beq     a0, t0, .Les_too_many_wc

    la      a0, str_du_err_invalid
    ret
.Les_not_found:
    la      a0, str_du_err_not_found
    ret
.Les_exists:
    la      a0, str_du_err_exists
    ret
.Les_no_space:
    la      a0, str_du_err_no_space
    ret
.Les_not_empty:
    la      a0, str_du_err_not_empty
    ret
.Les_corrupt:
    la      a0, str_du_err_corrupt
    ret
.Les_read_only:
    la      a0, str_du_err_read_only
    ret
.Les_no_dev:
    la      a0, str_du_err_no_dev
    ret
.Les_io:
    la      a0, str_du_err_io
    ret
.Les_too_long:
    la      a0, str_du_err_too_long
    ret
.Les_too_many_wc:
    la      a0, str_du_err_too_many_wc
    ret
.size dos_util_err_str, . - dos_util_err_str

/* ============================================================================
 * Public: dos_util_print_err(a0 = err_code, a1 = puts_fn) -> a0 = puts_fn ret
 *   Looks up `err_code` via `dos_util_err_str` and prints it via `puts_fn`.
 * ============================================================================ */
.section .text.dos_util_print_err, "ax", @progbits
.global dos_util_print_err
.type   dos_util_print_err, @function
dos_util_print_err:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a1

    call    dos_util_err_str
    jalr    s0

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size dos_util_print_err, . - dos_util_print_err

/* ============================================================================
 * Public: dos_util_print_no_matches(a0 = raw_pattern, a1 = puts_fn)
 *   Prints `No matches found for '<raw_pattern>'\n` via `puts_fn`.
 * ============================================================================ */
.section .text.dos_util_print_no_matches, "ax", @progbits
.global dos_util_print_no_matches
.type   dos_util_print_no_matches, @function
dos_util_print_no_matches:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    mv      s0, a0
    mv      s1, a1

    la      a0, str_du_no_match_pfx
    jalr    s1
    mv      a0, s0
    jalr    s1
    la      a0, str_du_no_match_sfx
    jalr    s1

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size dos_util_print_no_matches, . - dos_util_print_no_matches

.section .rodata.dos_util_print_no_matches, "a", @progbits
str_du_no_match_pfx:    .asciz "No matches found for '"
str_du_no_match_sfx:    .asciz "'\n"

/* ============================================================================
 * Public: dos_util_run_tool(a0 = argc, a1 = argv, a2 = impl_fn)
 *         -> a0 = exit_code (0 or 1)
 *   Standard thin entry driver for `/dos/bin/*` file utilities:
 *   allocates `oafs_disk` (1040 B) + `cwd_buf` (256 B) on the stack, queries
 *   `DOS_GET_CWD`, opens the user OasisFS volume (`DOS_USER_FS_SUPER_LBA`),
 *   and invokes `impl_fn(disk, cwd, argc, argv, dos_util_console_puts)`.
 * ============================================================================ */
.section .text.dos_util_run_tool, "ax", @progbits
.global dos_util_run_tool
.type   dos_util_run_tool, @function
dos_util_run_tool:
    /* Stack: [0..1039] disk_ctx (1040 B), [1040..1295] cwd_buf (256 B),
     *        [1296..1327] saved regs (32 B) -> total 1328 B (16-B aligned) */
    addi    sp, sp, -1328
    sw      ra, 1324(sp)
    sw      s0, 1320(sp)                /* argc */
    sw      s1, 1316(sp)                /* argv */
    sw      s2, 1312(sp)                /* impl_fn */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    /* Query DOS CWD */
    addi    a0, sp, OAFS_DISK_SIZE      /* cwd_buf */
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Lrt_err

    /* Open user OasisFS volume */
    mv      a0, sp                      /* disk_ctx */
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lrt_err

    /* Invoke impl_fn(disk, cwd, argc, argv, &dos_util_default_ops) */
    mv      a0, sp
    addi    a1, sp, OAFS_DISK_SIZE
    mv      a2, s0
    mv      a3, s1
    la      a4, dos_util_default_ops
    jalr    s2
    j       .Lrt_ret

.Lrt_err:
    la      a1, dos_util_console_puts
    call    dos_util_print_err
    li      a0, 1

.Lrt_ret:
    lw      s2, 1312(sp)
    lw      s1, 1316(sp)
    lw      s0, 1320(sp)
    lw      ra, 1324(sp)
    addi    sp, sp, 1328
    ret
.size dos_util_run_tool, . - dos_util_run_tool

.section .rodata.dos_util_run_tool, "a", @progbits
.balign 4
dos_util_default_ops:
    .word   dos_util_console_puts
    .word   dos_util_yield
    .word   dos_util_set_busy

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
 *         -> a0 = ERR_OK or < 0, a1 = flags (OAFS_FLAG_*), a2 = file_type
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
    li      a2, OAFS_TYPE_NONE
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
    li      a2, 0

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
 * Public: dos_util_copy_file(a0 = src_file, a1 = dst_file,
 *                            a2 = yield_fn_or_0) -> a0 = ERR_OK or < 0
 *   Streams all remaining bytes from `src_file` into `dst_file` in 512-byte
 *   chunks using a stack buffer, calling `yield_fn` (if non-NULL) after each
 *   chunk so the DOS UI stays responsive on large files.
 * ============================================================================ */
.section .text.dos_util_copy_file, "ax", @progbits
.global dos_util_copy_file
.type   dos_util_copy_file, @function
dos_util_copy_file:
    /* Stack: [0..511] io_buf (512 B), [512..543] saved regs (32 B) */
    addi    sp, sp, -544
    sw      ra, 540(sp)
    sw      s0, 536(sp)                 /* src_file */
    sw      s1, 532(sp)                 /* dst_file */
    sw      s2, 528(sp)                 /* yield_fn_or_0 */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

.Lcf_loop:
    mv      a0, s0
    mv      a1, sp
    li      a2, DISK_SECTOR_SIZE
    call    oafs_file_read
    bltz    a0, .Lcf_ret
    beqz    a0, .Lcf_ok

    mv      a2, a0                      /* bytes read */
    mv      a0, s1
    mv      a1, sp
    call    oafs_file_write
    bltz    a0, .Lcf_ret
    beqz    s2, .Lcf_loop
    jalr    s2
    j       .Lcf_loop

.Lcf_ok:
    li      a0, ERR_OK

.Lcf_ret:
    lw      s2, 528(sp)
    lw      s1, 532(sp)
    lw      s0, 536(sp)
    lw      ra, 540(sp)
    addi    sp, sp, 544
    ret
.size dos_util_copy_file, . - dos_util_copy_file

/* ============================================================================
 * Public: dos_util_path_basename(a0 = abs_path) -> a0 = ptr to basename
 *   Pure leaf: returns a pointer to the substring after the last '/' in
 *   `abs_path` (empty string for "/").
 * ============================================================================ */
.section .text.dos_util_path_basename, "ax", @progbits
.global dos_util_path_basename
.type   dos_util_path_basename, @function
dos_util_path_basename:
    mv      t0, a0
    mv      t1, a0                      /* last_slash */
    li      t2, PATH_SEP
.Lpb_scan:
    lbu     t3, 0(t0)
    beqz    t3, .Lpb_done
    bne     t3, t2, 1f
    mv      t1, t0
1:
    addi    t0, t0, 1
    j       .Lpb_scan
.Lpb_done:
    addi    a0, t1, 1
    ret
.size dos_util_path_basename, . - dos_util_path_basename

/* ============================================================================
 * Public: dos_util_path_is_same_or_ancestor(a0 = target_abs, a1 = path_abs)
 *         -> a0 = 1 if target_abs == path_abs or target_abs is an ancestor of
 *                 path_abs, else 0.
 *   Pure leaf. Both inputs must be normalized absolute paths starting with '/'.
 * ============================================================================ */
.section .text.dos_util_path_is_same_or_ancestor, "ax", @progbits
.global dos_util_path_is_same_or_ancestor
.type   dos_util_path_is_same_or_ancestor, @function
dos_util_path_is_same_or_ancestor:
    /* Special case: target_abs == "/" is ancestor of every absolute path */
    lbu     t0, 0(a0)
    li      t2, PATH_SEP
    bne     t0, t2, .Lpa_no
    lbu     t0, 1(a0)
    beqz    t0, .Lpa_yes

.Lpa_loop:
    lbu     t0, 0(a0)
    lbu     t1, 0(a1)
    beqz    t0, .Lpa_end
    bne     t0, t1, .Lpa_no
    addi    a0, a0, 1
    addi    a1, a1, 1
    j       .Lpa_loop

.Lpa_end:
    beqz    t1, .Lpa_yes                /* exact match */
    beq     t1, t2, .Lpa_yes            /* strict ancestor ('/' boundary) */
.Lpa_no:
    li      a0, 0
    ret
.Lpa_yes:
    li      a0, 1
    ret
.size dos_util_path_is_same_or_ancestor, . - dos_util_path_is_same_or_ancestor

/* ============================================================================
 * Public: dos_util_path_same_parent(a0 = abs1, a1 = abs2) -> a0 = 1 or 0
 *   Pure leaf: returns 1 if two normalized absolute paths share the exact same
 *   parent directory prefix (everything before the last '/'), else 0.
 * ============================================================================ */
.section .text.dos_util_path_same_parent, "ax", @progbits
.global dos_util_path_same_parent
.type   dos_util_path_same_parent, @function
dos_util_path_same_parent:
    li      t2, PATH_SEP

    /* Find last '/' in abs1 -> t4 */
    mv      t0, a0
    mv      t4, a0
1:
    lbu     t3, 0(t0)
    beqz    t3, 2f
    bne     t3, t2, 3f
    mv      t4, t0
3:
    addi    t0, t0, 1
    j       1b
2:
    sub     t4, t4, a0                  /* t4 = parent prefix len of abs1 */

    /* Find last '/' in abs2 -> t5 */
    mv      t0, a1
    mv      t5, a1
4:
    lbu     t3, 0(t0)
    beqz    t3, 5f
    bne     t3, t2, 6f
    mv      t5, t0
6:
    addi    t0, t0, 1
    j       4b
5:
    sub     t5, t5, a1                  /* t5 = parent prefix len of abs2 */

    bne     t4, t5, .Lsp_no
    mv      t0, a0
    mv      t1, a1
.Lsp_cmp:
    beqz    t4, .Lsp_yes
    lbu     t2, 0(t0)
    lbu     t3, 0(t1)
    bne     t2, t3, .Lsp_no
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t4, t4, -1
    j       .Lsp_cmp

.Lsp_yes:
    li      a0, 1
    ret
.Lsp_no:
    li      a0, 0
    ret
.size dos_util_path_same_parent, . - dos_util_path_same_parent

/* ============================================================================
 * Read-Only Error Strings (only linked if `dos_util_err_str` is referenced)
 * ============================================================================ */
.section .rodata.dos_util_err_str, "a", @progbits
str_du_err_not_found:   .asciz "Not found.\n"
str_du_err_exists:      .asciz "Already exists.\n"
str_du_err_no_space:    .asciz "Disk full.\n"
str_du_err_not_empty:   .asciz "Directory not empty.\n"
str_du_err_corrupt:     .asciz "Filesystem corrupt.\n"
str_du_err_read_only:   .asciz "Volume is read-only.\n"
str_du_err_no_dev:      .asciz "No disk inserted.\n"
str_du_err_io:          .asciz "Disk I/O error.\n"
str_du_err_too_long:    .asciz "Path or name too long.\n"
str_du_err_too_many_wc: .asciz "Too many wildcards (max 4).\n"
str_du_err_invalid:     .asciz "Invalid path or argument.\n"
