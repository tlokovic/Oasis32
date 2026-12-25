/*
 * ============================================================================
 * Oasis32 DOS File Tool Library — `dos_tool_touch` (Create / Write File)
 * ============================================================================
 * Signature:
 *   dos_tool_touch(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = puts_fn)
 *     -> a0 = exit_code (0 or 1)
 *
 * Usage:
 *   touch <path> [content]
 *
 * Behavior:
 *   - 1 arg (`touch <path>`): creates an empty regular file if absent; leaves
 *     an existing regular file untouched.
 *   - 2 args (`touch <path> <content>`): creates or truncates/overwrites the
 *     regular file with the exact bytes of `<content>` (no added newline).
 *   - Rejects existing directories.
 *
 * Reference: docs/helpfiles/touch.txt
 * ============================================================================
 */

#include "dos_abi.h"
#include "dos_tools.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

.section .text.dos_tool_touch, "ax", @progbits
.global dos_tool_touch
.type   dos_tool_touch, @function
dos_tool_touch:
    /* Stack layout (368 B, 16-byte aligned):
     *   [  0.. 15] dir_ctx  (16 B)
     *   [ 16.. 31] file_ctx (16 B)
     *   [ 32..287] path_buf (256 B)
     *   [288..335] name_buf (48 B)
     *   [336..367] saved regs (ra, s0..s5)
     */
    addi    sp, sp, -368
    sw      ra, 364(sp)
    sw      s0, 360(sp)                 /* disk */
    sw      s1, 356(sp)                 /* cwd */
    sw      s2, 352(sp)                 /* argc */
    sw      s3, 348(sp)                 /* argv */
    sw      s4, 344(sp)                 /* puts_fn */
    sw      s5, 340(sp)                 /* content_cstr (when argc == 3) */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2
    mv      s3, a3
    lw      s4, DOS_TOOL_OPS_OFF_PUTS(a4)

    li      t0, 2
    bltu    s2, t0, .Ltouch_usage
    li      t0, 3
    bgtu    s2, t0, .Ltouch_usage

    lw      t0, 4(s3)
    lbu     t0, 0(t0)
    li      t1, '-'
    beq     t0, t1, .Ltouch_usage

    mv      a0, s1                      /* cwd */
    lw      a1, 4(s3)                   /* argv[1] */
    addi    a2, sp, 32                  /* path_buf */
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Ltouch_err

    mv      a0, s0                      /* disk */
    addi    a1, sp, 32                  /* path_buf */
    mv      a2, sp                      /* dir_ctx */
    addi    a3, sp, 288                 /* name_buf */
    call    dos_util_walk_to_parent
    bltz    a0, .Ltouch_err

    /* Probe whether target already exists */
    mv      a0, sp                      /* dir_ctx */
    addi    a1, sp, 16                  /* file_ctx */
    addi    a2, sp, 288                 /* name_buf */
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Ltouch_create
    bltz    a0, .Ltouch_err

    /* Existing entry: reject directories */
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Ltouch_is_dir

    /* Existing regular file: leave untouched when [content] is omitted */
    li      t0, 2
    beq     s2, t0, .Ltouch_ok

    /* Truncate existing regular file to 0 before writing [content] */
    addi    a0, sp, 16                  /* file_ctx (cursor == 0) */
    call    oafs_file_truncate
    bltz    a0, .Ltouch_err
    j       .Ltouch_write

.Ltouch_create:
    mv      a0, sp                      /* dir_ctx */
    addi    a1, sp, 16                  /* file_ctx */
    addi    a2, sp, 288                 /* name_buf */
    li      a3, 0                       /* regular file */
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Ltouch_err

    li      t0, 2
    beq     s2, t0, .Ltouch_ok

.Ltouch_write:
    lw      s5, 8(s3)                   /* argv[2] */
    mv      a0, s5
    call    str_len
    beqz    a0, .Ltouch_ok

    mv      a2, a0                      /* len */
    addi    a0, sp, 16                  /* file_ctx */
    mv      a1, s5                      /* src */
    call    oafs_file_write
    bltz    a0, .Ltouch_err

.Ltouch_ok:
    li      a0, 0
    j       .Ltouch_ret

.Ltouch_usage:
    la      a0, str_touch_usage
    jalr    s4
    li      a0, 1
    j       .Ltouch_ret

.Ltouch_is_dir:
    la      a0, str_touch_err_dir
    jalr    s4
    li      a0, 1
    j       .Ltouch_ret

.Ltouch_err:
    mv      a1, s4
    call    dos_util_print_err
    li      a0, 1

.Ltouch_ret:
    lw      s5, 340(sp)
    lw      s4, 344(sp)
    lw      s3, 348(sp)
    lw      s2, 352(sp)
    lw      s1, 356(sp)
    lw      s0, 360(sp)
    lw      ra, 364(sp)
    addi    sp, sp, 368
    ret
.size dos_tool_touch, . - dos_tool_touch

.section .rodata.dos_tool_touch, "a", @progbits
str_touch_usage:        .asciz "Usage: touch <path> [content]\n"
str_touch_err_dir:      .asciz "Is a directory.\n"
