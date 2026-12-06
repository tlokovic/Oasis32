/*
 * ============================================================================
 * Oasis32 DOS — Built-In Command Dispatcher & Milestone 2b Shell Commands
 * ============================================================================
 * Tokenizes command lines using `str_tokenize_next` (double quotes + backslash
 * escaping) and dispatches the 10 Milestone 2b resident built-in commands:
 *   cls, help, pwd, df, cd, ls, mkdir, rmdir, rm, format [-f] [-label <name>]
 *
 * Reference: docs/DOS.md §5, §7, §8 (Milestone 2b)
 * ============================================================================
 */

#include "dos_defs.h"
#include "oafs.h"
#include "oaxf.h"
#include "path.h"
#include "strings.h"

.section .text

/* ============================================================================
 * Public Helper: dos_argv_ptr(a0 = idx) -> a0 = &dos_argv_buf[idx * 128]
 *   Leaf function.
 * ============================================================================ */
.global dos_argv_ptr
.type   dos_argv_ptr, @function
dos_argv_ptr:
    slli    t0, a0, 7
    la      a0, dos_argv_buf
    add     a0, a0, t0
    ret

/* ============================================================================
 * Public Helper: dos_print_u32(a0 = value)
 *   Formats `value` as unsigned decimal and prints it to the console pane.
 * ============================================================================ */
.global dos_print_u32
.type   dos_print_u32, @function
dos_print_u32:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      a1, cmd_dec_buf
    li      a2, 16
    call    str_u32_to_dec
    la      a0, cmd_dec_buf
    call    dos_console_puts

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Internal Helper: dos_print_err(a0 = err_code)
 *   Prints a human-readable error message for BIOS / OAFS / Path error codes.
 * ============================================================================ */
.global dos_print_err
.type   dos_print_err, @function
dos_print_err:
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

    la      a0, str_err_invalid
    j       .Lpe_print
.Lpe_not_found:
    la      a0, str_err_not_found
    j       .Lpe_print
.Lpe_exists:
    la      a0, str_err_exists
    j       .Lpe_print
.Lpe_no_space:
    la      a0, str_err_no_space
    j       .Lpe_print
.Lpe_not_empty:
    la      a0, str_err_not_empty
    j       .Lpe_print
.Lpe_corrupt:
    la      a0, str_err_corrupt
    j       .Lpe_print
.Lpe_read_only:
    la      a0, str_err_read_only
    j       .Lpe_print
.Lpe_no_dev:
    la      a0, str_err_no_dev
    j       .Lpe_print
.Lpe_io:
    la      a0, str_err_io
    j       .Lpe_print
.Lpe_too_long:
    la      a0, str_err_too_long
.Lpe_print:
    call    dos_console_puts

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_cmd_exec(a0 = cmd_line_cstr)
 *   Echoes `<prompt><cmd_line>\n`, tokenizes into `dos_argv_buf[0..argc-1]`,
 *   and dispatches built-in commands.
 * ============================================================================ */
.global dos_cmd_exec
.type   dos_cmd_exec, @function
dos_cmd_exec:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* cmd_line cursor */
    sw      s1, 20(sp)                  /* argc */
    mv      s0, a0

    /* 1. Echo `<prompt><cmd_line>\n` */
    call    dos_prompt_get_prefix
    beqz    a1, 1f
    call    dos_console_puts
1:
    mv      a0, s0
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc

    /* 2. Tokenize command line into dos_argv_buf[0..DOS_MAX_ARGS-1] */
    li      s1, 0
.Ltok_loop:
    li      t0, DOS_MAX_ARGS
    bgeu    s1, t0, .Ltok_too_many

    mv      a0, s1
    call    dos_argv_ptr
    mv      a1, a0                      /* out_buf = &dos_argv_buf[argc*128] */
    mv      a0, s0                      /* cursor */
    li      a2, DOS_ARG_BUF_SIZE
    call    str_tokenize_next

    li      t0, ERR_EMPTY
    beq     a0, t0, .Ltok_done
    bltz    a0, .Ltok_err

    addi    s1, s1, 1
    beqz    a0, .Ltok_done              /* last token */
    mv      s0, a0                      /* advance cursor */
    j       .Ltok_loop

.Ltok_too_many:
    la      a0, str_err_too_many_args
    call    dos_console_puts
    j       .Lexec_ret

.Ltok_err:
    li      t0, STR_ERR_UNCLOSED_QUOTE
    beq     a0, t0, .Ltok_err_quote
    li      t0, STR_ERR_TRAILING_ESC
    beq     a0, t0, .Ltok_err_esc
    la      a0, str_err_arg_long
    call    dos_console_puts
    j       .Lexec_ret
.Ltok_err_quote:
    la      a0, str_err_unclosed_q
    call    dos_console_puts
    j       .Lexec_ret
.Ltok_err_esc:
    la      a0, str_err_trailing_esc
    call    dos_console_puts
    j       .Lexec_ret

.Ltok_done:
    beqz    s1, .Lexec_ret              /* whitespace-only line -> quiet */
    la      t0, dos_argc
    sw      s1, 0(t0)

    /* 3. If argv[0] contains '/', skip built-ins and resolve strictly as path */
    la      t0, dos_argv_buf
.Lchk_slash:
    lbu     t1, 0(t0)
    beqz    t1, .Ldisp_builtins
    li      t2, PATH_SEP
    beq     t1, t2, .Ldisp_oaex_path
    addi    t0, t0, 1
    j       .Lchk_slash

.Ldisp_builtins:
    /* Dispatch bare argv[0] against built-in command table */
    la      s0, tbl_builtins
.Ldisp_loop:
    lw      a1, 0(s0)                   /* command name */
    beqz    a1, .Ldisp_oaex_bare
    la      a0, dos_argv_buf            /* argv[0] */
    call    str_eq
    bnez    a0, .Ldisp_found
    addi    s0, s0, 8
    j       .Ldisp_loop

.Ldisp_found:
    lw      t0, 4(s0)                   /* handler fn ptr */
    mv      a0, s1                      /* pass argc in a0 */
    jalr    ra, t0, 0
    j       .Lexec_ret

.Ldisp_oaex_bare:
    mv      a0, s1                      /* argc */
    li      a1, 0                       /* has_slash = 0 (search CWD, /bin, /dos/bin) */
    call    dos_launch_oaex
    j       .Lexec_ret

.Ldisp_oaex_path:
    mv      a0, s1                      /* argc */
    li      a1, 1                       /* has_slash = 1 (explicit path) */
    call    dos_launch_oaex

.Lexec_ret:
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Built-In: restart [path]
 *   With no arguments, reboots Oasis32 (`BIOS_SYS_REBOOT`).
 *   With `<path>`, validates the `.boot` `"OA32"` image and boots into it via
 *   the VRAM trampoline (`dos_launch_boot_image`).
 * ============================================================================ */
cmd_restart:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, 1
    beq     a0, t0, .Lrst_reboot
    li      t0, 2
    beq     a0, t0, .Lrst_boot_img

    la      a0, str_usage_restart
    call    dos_console_puts
    j       .Lrst_ret

.Lrst_reboot:
    li      a7, BIOS_SYS_REBOOT
    ecall
1:
    j       1b

.Lrst_boot_img:
    li      a0, 1
    call    dos_argv_ptr
    call    dos_launch_boot_image

.Lrst_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: cls
 * ============================================================================ */
cmd_cls:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    call    dos_console_init
    call    dos_console_render
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: help
 *   Reads and prints `/dos/helpfiles/help.txt` from the mounted user volume.
 *   Falls back cleanly to a compact built-in help summary if the card is
 *   absent, unformatted, or `install` has not been run yet.
 * ============================================================================ */
/* ============================================================================
 * Internal Helper: dos_stream_file(a0 = oafs_file_ptr) -> a0 = ERR_OK or < 0
 *   Streams an open regular file to the DOS console in 512-byte chunks via
 *   `cmd_io_buf`, replacing embedded NULs with spaces, keeping UI scrolling
 *   responsive, and appending a trailing '\n' if non-empty and not already
 *   newline-terminated.
 * ============================================================================ */
dos_stream_file:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* file_ptr */
    sw      s1, 20(sp)                  /* last_byte printed */
    mv      s0, a0
    li      s1, 0

.Lsf_read_loop:
    mv      a0, s0
    la      a1, cmd_io_buf
    li      a2, SD_SECTOR_SIZE
    call    oafs_file_read
    bltz    a0, .Lsf_ret
    beqz    a0, .Lsf_eof

    /* Replace embedded NULs with space so dos_console_puts prints full chunk */
    la      t0, cmd_io_buf
    add     t1, t0, a0
    sb      zero, 0(t1)                 /* NUL-terminate chunk */
    lbu     s1, -1(t1)                  /* remember last byte of chunk */
    li      t2, 0x20                    /* ' ' */
.Lsf_san_loop:
    lbu     t3, 0(t0)
    bnez    t3, 1f
    sb      t2, 0(t0)
1:
    addi    t0, t0, 1
    bltu    t0, t1, .Lsf_san_loop

    la      a0, cmd_io_buf
    call    dos_console_puts
    li      a0, 0
    call    dos_poll_ui                 /* keep scrolling responsive */
    j       .Lsf_read_loop

.Lsf_eof:
    /* Ensure trailing newline if file was non-empty and didn't end with '\n' */
    beqz    s1, .Lsf_ok
    li      t0, 0x0A
    beq     s1, t0, .Lsf_ok
    li      a0, 0x0A
    call    dos_console_putc
.Lsf_ok:
    li      a0, ERR_OK
.Lsf_ret:
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Public: dos_print_banner()
 *   Prints `/dos/assets/banner.txt` from the mounted volume if present;
 *   otherwise prints the short fallback banner string.
 * ============================================================================ */
.global dos_print_banner
.type   dos_print_banner, @function
dos_print_banner:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_disk_state
    lw      t1, 0(t0)
    li      t2, DOS_DISK_MOUNTED
    bne     t1, t2, .Lbnr_fallback

    la      a0, str_banner_path
    la      a1, cmd_file
    call    dos_fs_open_path
    bltz    a0, .Lbnr_fallback
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lbnr_fallback

    la      a0, cmd_file
    call    dos_stream_file
    bgez    a0, .Lbnr_ret

.Lbnr_fallback:
    la      a0, str_banner_fallback
    call    dos_console_puts

.Lbnr_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: help
 *   Prints `/dos/helpfiles/help.txt` if mounted and present; otherwise prints
 *   a concise built-in fallback command summary.
 * ============================================================================ */
cmd_help:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    call    dos_disk_poll
    la      t0, dos_disk_state
    lw      t1, 0(t0)
    li      t2, DOS_DISK_MOUNTED
    bne     t1, t2, .Lhlp_fallback

    la      a0, str_help_path
    la      a1, cmd_file
    call    dos_fs_open_path
    bltz    a0, .Lhlp_fallback
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lhlp_fallback

    la      a0, cmd_file
    call    dos_stream_file
    bgez    a0, .Lhlp_ret

.Lhlp_fallback:
    la      a0, str_help_fallback
    call    dos_console_puts

.Lhlp_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: install
 *   Recursively merges `/` from the read-only install `OasisFS` volume at
 *   `DOS_INSTALL_FS_SUPER_LBA` (128) onto the mounted user volume (`65536`),
 *   creating directories and overwriting matching files while preserving all
 *   other user files. Borrows transient scratch RAM at `DOS_OAEX_RAM_BASE`.
 * ============================================================================ */
#define INST_SRC_DISK               (DOS_OAEX_RAM_BASE + 0x0000)
#define INST_COPY_BUF               (DOS_OAEX_RAM_BASE + 0x0410)
#define INST_COPY_BUF_SIZE          4096
#define INST_PATH_BUF               (DOS_OAEX_RAM_BASE + 0x1410)
#define INST_DIR_STACK              (DOS_OAEX_RAM_BASE + 0x1510)
#define INST_MAX_DEPTH              16
#define INST_FRAME_SIZE             32
#define INST_FRAME_OFF_SRC          0
#define INST_FRAME_OFF_DST          12
#define INST_FRAME_OFF_PATH_LEN     24
#define INST_TMP_SRC                (DOS_OAEX_RAM_BASE + 0x1710)
#define INST_TMP_DST                (DOS_OAEX_RAM_BASE + 0x1720)
#define INST_NAME_BUF               (DOS_OAEX_RAM_BASE + 0x1730)

cmd_install:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* depth (0..INST_MAX_DEPTH-1) */
    sw      s1, 36(sp)                  /* cur frame ptr */
    sw      s2, 32(sp)                  /* files_installed */
    sw      s3, 28(sp)                  /* dirs_installed */
    sw      s4, 24(sp)                  /* child head_lba */
    sw      s5, 20(sp)                  /* child flags */
    sw      s6, 16(sp)                  /* new_path_len */

    li      t0, 1
    beq     a0, t0, .Linst_check_disk
    la      a0, str_usage_install
    call    dos_console_puts
    j       .Linst_ret

.Linst_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Linst_ret

    /* Open install volume at LBA 128 into temporary src_disk at OAEX_RAM_BASE */
    li      a0, INST_SRC_DISK
    li      a1, DOS_INSTALL_FS_SUPER_LBA
    call    oafs_disk_open
    li      t0, OAFS_ERR_NOT_OAFS
    beq     a0, t0, .Linst_no_vol
    bltz    a0, .Linst_err

    /* Enforce strict region isolation: sector_count <= 65408 */
    li      a0, INST_SRC_DISK
    li      a1, 0
    call    oafs_disk_get_info
    bltz    a0, .Linst_err
    li      t0, DOS_INSTALL_FS_MAX_SECTORS
    bgtu    a1, t0, .Linst_bad_bounds

    /* Seed depth-0 frame with root dirs of install & user volumes */
    li      s0, 0
    li      s1, INST_DIR_STACK
    li      s2, 0                       /* files_installed */
    li      s3, 0                       /* dirs_installed */

    li      a0, INST_SRC_DISK
    addi    a1, s1, INST_FRAME_OFF_SRC
    call    oafs_file_open_root
    bltz    a0, .Linst_err

    la      a0, dos_oafs_disk
    addi    a1, s1, INST_FRAME_OFF_DST
    call    oafs_file_open_root
    bltz    a0, .Linst_err

    sw      zero, INST_FRAME_OFF_PATH_LEN(s1)
    li      t0, INST_PATH_BUF
    sb      zero, 0(t0)

.Linst_loop:
    /* Read next active entry from current install-volume directory */
    addi    a0, s1, INST_FRAME_OFF_SRC
    li      a1, INST_NAME_BUF
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Linst_pop_dir
    bltz    a0, .Linst_err

    mv      s4, a1                      /* child head_lba */
    mv      s5, a2                      /* child flags */

    /* Build full path string: INST_PATH_BUF[0..base_len] + "/" + name */
    lw      t0, INST_FRAME_OFF_PATH_LEN(s1)
    li      t1, INST_PATH_BUF
    add     t2, t1, t0                  /* dst cursor */
    li      t3, PATH_SEP
    sb      t3, 0(t2)
    addi    t2, t2, 1
    addi    s6, t0, 1                   /* new_path_len */

    li      t4, INST_NAME_BUF
.Linst_cat_name:
    lbu     t5, 0(t4)
    beqz    t5, .Linst_cat_done
    li      t6, PATH_BUF_SIZE - 1
    bgeu    s6, t6, .Linst_path_long
    sb      t5, 0(t2)
    addi    t2, t2, 1
    addi    t4, t4, 1
    addi    s6, s6, 1
    j       .Linst_cat_name
.Linst_cat_done:
    sb      zero, 0(t2)

    /* Print "Installing <path>[/]\n" */
    la      a0, str_inst_pfx
    call    dos_console_puts
    li      a0, INST_PATH_BUF
    call    dos_console_puts
    andi    t0, s5, OAFS_FLAG_DIR
    beqz    t0, 1f
    li      a0, PATH_SEP
    call    dos_console_putc
1:
    li      a0, 0x0A
    call    dos_console_putc
    li      a0, 0
    call    dos_poll_ui

    andi    t0, s5, OAFS_FLAG_DIR
    beqz    t0, .Linst_copy_file

    /* --- Directory entry: open or create on user volume, then descend --- */
    addi    t0, s0, 1
    li      t1, INST_MAX_DEPTH
    bgeu    t0, t1, .Linst_path_long

    addi    t2, s1, INST_FRAME_SIZE     /* next_frame ptr */
    addi    a0, s1, INST_FRAME_OFF_DST
    addi    a1, t2, INST_FRAME_OFF_DST
    li      a2, INST_NAME_BUF
    call    oafs_dir_open
    beqz    a0, .Linst_dir_exists
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Linst_err

    /* Create missing directory */
    addi    t2, s1, INST_FRAME_SIZE
    addi    a0, s1, INST_FRAME_OFF_DST
    addi    a1, t2, INST_FRAME_OFF_DST
    li      a2, INST_NAME_BUF
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Linst_err
    j       .Linst_descend

.Linst_dir_exists:
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Linst_conflict

.Linst_descend:
    addi    s1, s1, INST_FRAME_SIZE
    addi    s0, s0, 1
    addi    s3, s3, 1                   /* dirs_installed++ */
    sw      s6, INST_FRAME_OFF_PATH_LEN(s1)

    li      a0, INST_SRC_DISK
    addi    a1, s1, INST_FRAME_OFF_SRC
    mv      a2, s4                      /* child head_lba */
    call    oafs_file_open_lba
    bltz    a0, .Linst_err
    j       .Linst_loop

    /* --- Regular file entry: open/create+truncate on user volume & stream --- */
.Linst_copy_file:
    li      a0, INST_SRC_DISK
    li      a1, INST_TMP_SRC
    mv      a2, s4
    call    oafs_file_open_lba
    bltz    a0, .Linst_err

    addi    a0, s1, INST_FRAME_OFF_DST
    li      a1, INST_TMP_DST
    li      a2, INST_NAME_BUF
    call    oafs_dir_open
    beqz    a0, .Linst_file_exists
    li      t0, OAFS_ERR_NOT_FOUND
    bne     a0, t0, .Linst_err

    addi    a0, s1, INST_FRAME_OFF_DST
    li      a1, INST_TMP_DST
    li      a2, INST_NAME_BUF
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Linst_err
    j       .Linst_stream

.Linst_file_exists:
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Linst_conflict
    li      a0, INST_TMP_DST
    call    oafs_file_truncate
    bltz    a0, .Linst_err

.Linst_stream:
    li      a0, INST_TMP_SRC
    li      a1, INST_COPY_BUF
    li      a2, INST_COPY_BUF_SIZE
    call    oafs_file_read
    bltz    a0, .Linst_err
    beqz    a0, .Linst_file_done

    mv      a2, a0
    li      a0, INST_TMP_DST
    li      a1, INST_COPY_BUF
    call    oafs_file_write
    bltz    a0, .Linst_err
    li      a0, 0
    call    dos_poll_ui
    j       .Linst_stream

.Linst_file_done:
    addi    s2, s2, 1                   /* files_installed++ */
    /* Restore path string to current directory prefix */
    lw      t0, INST_FRAME_OFF_PATH_LEN(s1)
    li      t1, INST_PATH_BUF
    add     t1, t1, t0
    sb      zero, 0(t1)
    j       .Linst_loop

.Linst_pop_dir:
    beqz    s0, .Linst_done_ok
    addi    s0, s0, -1
    addi    s1, s1, -INST_FRAME_SIZE
    lw      t0, INST_FRAME_OFF_PATH_LEN(s1)
    li      t1, INST_PATH_BUF
    add     t1, t1, t0
    sb      zero, 0(t1)
    j       .Linst_loop

.Linst_done_ok:
    la      a0, str_inst_done1
    call    dos_console_puts
    mv      a0, s2
    call    dos_print_u32
    la      a0, str_inst_done2
    call    dos_console_puts
    mv      a0, s3
    call    dos_print_u32
    la      a0, str_inst_done3
    call    dos_console_puts
    j       .Linst_ret

.Linst_no_vol:
    la      a0, str_inst_no_vol
    call    dos_console_puts
    j       .Linst_ret

.Linst_bad_bounds:
    la      a0, str_inst_bad_bnd
    call    dos_console_puts
    j       .Linst_ret

.Linst_conflict:
    la      a0, str_inst_conflict
    call    dos_console_puts
    j       .Linst_ret

.Linst_path_long:
    li      a0, PATH_ERR_TOO_LONG
.Linst_err:
    call    dos_print_err

.Linst_ret:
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

/* ============================================================================
 * Built-In: pwd
 * ============================================================================ */
cmd_pwd:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    call    dos_disk_ensure_mounted
    bltz    a0, .Lpwd_ret
    la      a0, dos_cwd_buf
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc

.Lpwd_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: df
 * ============================================================================ */
cmd_df:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* data_blocks */
    sw      s1, 20(sp)                  /* total_free */
    sw      s2, 16(sp)                  /* unchained */
    sw      s3, 12(sp)                  /* free_list */

    call    dos_disk_ensure_mounted
    bltz    a0, .Ldf_ret

    la      a0, dos_oafs_disk
    la      a1, cmd_label_buf
    call    oafs_disk_get_info
    bltz    a0, .Ldf_err
    addi    s0, a1, -1                  /* s0 = total data blocks (sector_count - 1) */

    la      a0, dos_oafs_disk
    call    oafs_disk_stat_space
    bltz    a0, .Ldf_err
    mv      s1, a1                      /* total_free */
    mv      s2, a2                      /* unchained */
    mv      s3, a3                      /* free_list */

    /* Label line */
    la      a0, str_df_label
    call    dos_console_puts
    la      a0, cmd_label_buf
    lbu     t0, 0(a0)
    bnez    t0, 1f
    la      a0, str_df_none
1:
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc

    /* Total line */
    la      a0, str_df_total
    call    dos_console_puts
    mv      a0, s0
    call    dos_print_u32
    la      a0, str_df_blks
    call    dos_console_puts
    srli    a0, s0, 1                   /* KB = blocks / 2 */
    call    dos_print_u32
    la      a0, str_df_kb
    call    dos_console_puts

    /* Used line */
    la      a0, str_df_used
    call    dos_console_puts
    sub     t0, s0, s1
    mv      a0, t0
    call    dos_print_u32
    la      a0, str_df_blks
    call    dos_console_puts
    sub     t0, s0, s1
    srli    a0, t0, 1
    call    dos_print_u32
    la      a0, str_df_kb
    call    dos_console_puts

    /* Free line */
    la      a0, str_df_free
    call    dos_console_puts
    mv      a0, s1
    call    dos_print_u32
    la      a0, str_df_blks
    call    dos_console_puts
    srli    a0, s1, 1
    call    dos_print_u32
    la      a0, str_df_kb
    call    dos_console_puts
    j       .Ldf_ret

.Ldf_err:
    call    dos_print_err

.Ldf_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Built-In: cd <path>
 * ============================================================================ */
cmd_cd:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, 2
    beq     a0, t0, .Lcd_check_disk
    la      a0, str_usage_cd
    call    dos_console_puts
    j       .Lcd_ret

.Lcd_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Lcd_ret

    li      a0, 1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, dos_cwd_buf
    la      a2, cmd_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcd_err

    la      a0, cmd_path_buf
    la      a1, cmd_file
    call    dos_fs_open_path
    bltz    a0, .Lcd_err

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lcd_not_dir

    la      a0, dos_cwd_buf
    la      a1, cmd_path_buf
    li      a2, PATH_BUF_SIZE
    call    str_copy
    call    dos_ui_render_sep
    j       .Lcd_ret

.Lcd_not_dir:
    la      a0, str_err_not_dir
    call    dos_console_puts
    j       .Lcd_ret

.Lcd_err:
    call    dos_print_err

.Lcd_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: ls [path]
 * ============================================================================ */
cmd_ls:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* argc / flags */
    mv      s0, a0

    li      t0, 2
    bleu    s0, t0, .Lls_check_disk
    la      a0, str_usage_ls
    call    dos_console_puts
    j       .Lls_ret

.Lls_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Lls_ret

    li      t0, 2
    beq     s0, t0, .Lls_has_arg
    la      a1, str_dot
    j       .Lls_resolve
.Lls_has_arg:
    li      a0, 1
    call    dos_argv_ptr
    mv      a1, a0

.Lls_resolve:
    la      a0, dos_cwd_buf
    la      a2, cmd_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lls_err

    la      a0, cmd_path_buf
    la      a1, cmd_file
    call    dos_fs_open_path
    bltz    a0, .Lls_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lls_dir

    /* Regular file: print its basename on one line */
    la      t0, cmd_path_buf
    mv      t1, t0                      /* last_slash */
    li      t2, PATH_SEP
.Lls_find_slash:
    lbu     t3, 0(t0)
    beqz    t3, .Lls_print_file
    bne     t3, t2, 1f
    mv      t1, t0
1:
    addi    t0, t0, 1
    j       .Lls_find_slash
.Lls_print_file:
    addi    a0, t1, 1
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc
    j       .Lls_ret

.Lls_dir:
    la      a0, cmd_file
    call    oafs_dir_rewind
    bltz    a0, .Lls_err

.Lls_read_loop:
    la      a0, cmd_file
    la      a1, cmd_name_buf
    call    oafs_dir_read
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lls_ret
    bltz    a0, .Lls_err

    mv      s0, a2                      /* save entry flags */
    la      a0, cmd_name_buf
    call    dos_console_puts
    andi    t0, s0, OAFS_FLAG_DIR
    beqz    t0, 2f
    li      a0, PATH_SEP                /* trailing '/' for directories */
    call    dos_console_putc
2:
    li      a0, 0x0A
    call    dos_console_putc
    j       .Lls_read_loop

.Lls_err:
    call    dos_print_err

.Lls_ret:
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Built-In: mkdir <path>
 * ============================================================================ */
cmd_mkdir:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, 2
    beq     a0, t0, .Lmk_check_disk
    la      a0, str_usage_mkdir
    call    dos_console_puts
    j       .Lmk_ret

.Lmk_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Lmk_ret

    li      a0, 1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, dos_cwd_buf
    la      a2, cmd_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lmk_err

    la      a0, cmd_path_buf
    la      a1, cmd_dir_file
    la      a2, cmd_name_buf
    call    dos_fs_walk_to_parent
    bltz    a0, .Lmk_err

    la      a0, cmd_dir_file
    li      a1, 0
    la      a2, cmd_name_buf
    li      a3, OAFS_FLAG_DIR
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Lmk_err
    j       .Lmk_ret

.Lmk_err:
    call    dos_print_err

.Lmk_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: rmdir <path>
 * ============================================================================ */
cmd_rmdir:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, 2
    beq     a0, t0, .Lrd_check_disk
    la      a0, str_usage_rmdir
    call    dos_console_puts
    j       .Lrd_ret

.Lrd_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Lrd_ret

    li      a0, 1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, dos_cwd_buf
    la      a2, cmd_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lrd_err

    /* Prevent removing the current working directory */
    la      a0, cmd_path_buf
    la      a1, dos_cwd_buf
    call    str_eq
    bnez    a0, .Lrd_is_cwd

    la      a0, cmd_path_buf
    la      a1, cmd_dir_file
    la      a2, cmd_name_buf
    call    dos_fs_walk_to_parent
    bltz    a0, .Lrd_err

    /* Verify target is a directory before deleting */
    la      a0, cmd_dir_file
    la      a1, cmd_file
    la      a2, cmd_name_buf
    call    oafs_dir_open
    bltz    a0, .Lrd_err

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lrd_not_dir

    la      a0, cmd_dir_file
    la      a1, cmd_name_buf
    call    oafs_dir_delete
    bltz    a0, .Lrd_err
    j       .Lrd_ret

.Lrd_is_cwd:
    la      a0, str_err_rm_cwd
    call    dos_console_puts
    j       .Lrd_ret

.Lrd_not_dir:
    la      a0, str_err_rmdir_file
    call    dos_console_puts
    j       .Lrd_ret

.Lrd_err:
    call    dos_print_err

.Lrd_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: rm <path>
 * ============================================================================ */
cmd_rm:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, 2
    beq     a0, t0, .Lrm_check_disk
    la      a0, str_usage_rm
    call    dos_console_puts
    j       .Lrm_ret

.Lrm_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Lrm_ret

    li      a0, 1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, dos_cwd_buf
    la      a2, cmd_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lrm_err

    la      a0, cmd_path_buf
    la      a1, cmd_dir_file
    la      a2, cmd_name_buf
    call    dos_fs_walk_to_parent
    bltz    a0, .Lrm_err

    /* Verify target is a regular file before deleting */
    la      a0, cmd_dir_file
    la      a1, cmd_file
    la      a2, cmd_name_buf
    call    oafs_dir_open
    bltz    a0, .Lrm_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lrm_is_dir

    la      a0, cmd_dir_file
    la      a1, cmd_name_buf
    call    oafs_dir_delete
    bltz    a0, .Lrm_err
    j       .Lrm_ret

.Lrm_is_dir:
    la      a0, str_err_rm_dir
    call    dos_console_puts
    j       .Lrm_ret

.Lrm_err:
    call    dos_print_err

.Lrm_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: format [-f] [-label <name>]
 * ============================================================================ */
cmd_format:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* argc */
    sw      s1, 20(sp)                  /* arg index i */
    sw      s2, 16(sp)                  /* force flag (0/1) */
    sw      s3, 12(sp)                  /* has_label flag (0/1) */
    mv      s0, a0
    li      s1, 1
    li      s2, 0
    li      s3, 0
    la      t0, cmd_label_buf
    sb      zero, 0(t0)

    /* 1. Parse optional flags: -f and -label <name> */
.Lfmt_arg_loop:
    bgeu    s1, s0, .Lfmt_check_card
    mv      a0, s1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, str_flag_f
    call    str_eq
    bnez    a0, .Lfmt_set_force

    mv      a0, s1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, str_flag_label
    call    str_eq
    beqz    a0, .Lfmt_usage

    addi    s1, s1, 1
    bgeu    s1, s0, .Lfmt_usage         /* missing label value */
    mv      a0, s1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, cmd_label_buf
    li      a2, OAFS_LABEL_BUF_SIZE
    call    str_copy
    bltz    a0, .Lfmt_label_long
    li      s3, 1
    addi    s1, s1, 1
    j       .Lfmt_arg_loop

.Lfmt_set_force:
    li      s2, 1
    addi    s1, s1, 1
    j       .Lfmt_arg_loop

.Lfmt_usage:
    la      a0, str_usage_format
    call    dos_console_puts
    j       .Lfmt_ret

.Lfmt_label_long:
    la      a0, str_err_label_long
    call    dos_console_puts
    j       .Lfmt_ret

    /* 2. Verify an SD card is physically seated */
.Lfmt_check_card:
    li      a7, BIOS_SD_STATUS
    ecall
    andi    t0, a0, SD_STATUS_PRESENT
    bnez    t0, .Lfmt_maybe_label
    la      a0, str_err_no_dev
    call    dos_console_puts
    j       .Lfmt_ret

    /* 3. Interactive label prompt if -label was omitted */
.Lfmt_maybe_label:
    bnez    s3, .Lfmt_maybe_confirm
    la      a0, str_fmt_ask_label
    call    dos_console_puts

    li      a0, 1
    la      a1, str_pfx_label
    call    dos_set_response_enabled
    la      a0, cmd_resp_buf
    li      a1, DOS_CMD_BUF_SIZE
    call    dos_read_response
    li      a0, 0
    li      a1, 0
    call    dos_set_response_enabled

    la      a0, str_pfx_label
    call    dos_console_puts
    la      a0, cmd_resp_buf
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc

    la      a0, cmd_label_buf
    la      a1, cmd_resp_buf
    li      a2, OAFS_LABEL_BUF_SIZE
    call    str_copy
    bltz    a0, .Lfmt_label_long

    /* 4. Interactive case-insensitive "yes" confirmation if -f was omitted */
.Lfmt_maybe_confirm:
    bnez    s2, .Lfmt_do_format
    la      a0, str_fmt_warn
    call    dos_console_puts

    li      a0, 1
    la      a1, str_pfx_confirm
    call    dos_set_response_enabled
    la      a0, cmd_resp_buf
    li      a1, DOS_CMD_BUF_SIZE
    call    dos_read_response
    li      a0, 0
    li      a1, 0
    call    dos_set_response_enabled

    la      a0, str_pfx_confirm
    call    dos_console_puts
    la      a0, cmd_resp_buf
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc

    la      a0, cmd_resp_buf
    call    str_tolower
    la      a0, cmd_resp_buf
    la      a1, str_yes
    call    str_eq
    bnez    a0, .Lfmt_do_format

    la      a0, str_fmt_cancelled
    call    dos_console_puts
    j       .Lfmt_ret

    /* 5. Initialize SD if needed and format OasisFS volume at LBA 65536+ */
.Lfmt_do_format:
    li      a7, BIOS_SD_STATUS
    ecall
    andi    t0, a0, SD_STATUS_PRESENT
    beqz    t0, .Lfmt_no_dev
    andi    t0, a0, SD_STATUS_READY
    bnez    t0, .Lfmt_call_oafs
    li      a7, BIOS_SD_INIT
    ecall
    bltz    a0, .Lfmt_err

.Lfmt_call_oafs:
    la      a0, dos_oafs_disk
    li      a1, DOS_USER_FS_SUPER_LBA
    li      a2, 0                       /* remainder of card */
    la      a3, cmd_label_buf
    lbu     t0, 0(a3)
    bnez    t0, 1f
    li      a3, 0                       /* empty label */
1:
    call    oafs_disk_format
    bltz    a0, .Lfmt_err

    call    dos_cwd_reset_root
    li      a0, DOS_DISK_MOUNTED
    call    dos_disk_set_state

    la      a0, str_fmt_ok
    call    dos_console_puts
    j       .Lfmt_ret

.Lfmt_no_dev:
    la      a0, str_err_no_dev
    call    dos_console_puts
    j       .Lfmt_ret

.Lfmt_err:
    call    dos_print_err

.Lfmt_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Built-In: unformat [-f]
 *   Zeroes the key header/superblock sectors (LBA 0, LBA 128, and LBA 65536)
 *   and transitions the disk state to `<unformatted>`.
 * ============================================================================ */
cmd_unformat:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)                   /* force flag (0/1) */

    li      s0, 0
    li      t0, 1
    beq     a0, t0, .Lunf_check_card
    li      t0, 2
    bne     a0, t0, .Lunf_usage
    li      a0, 1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, str_flag_f
    call    str_eq
    beqz    a0, .Lunf_usage
    li      s0, 1
    j       .Lunf_check_card

.Lunf_usage:
    la      a0, str_usage_unformat
    call    dos_console_puts
    j       .Lunf_ret

.Lunf_check_card:
    li      a7, BIOS_SD_STATUS
    ecall
    andi    t0, a0, SD_STATUS_PRESENT
    bnez    t0, .Lunf_maybe_confirm
    la      a0, str_err_no_dev
    call    dos_console_puts
    j       .Lunf_ret

.Lunf_maybe_confirm:
    bnez    s0, .Lunf_do_wipe
    la      a0, str_unf_warn
    call    dos_console_puts

    li      a0, 1
    la      a1, str_pfx_confirm
    call    dos_set_response_enabled
    la      a0, cmd_resp_buf
    li      a1, DOS_CMD_BUF_SIZE
    call    dos_read_response
    li      a0, 0
    li      a1, 0
    call    dos_set_response_enabled

    la      a0, str_pfx_confirm
    call    dos_console_puts
    la      a0, cmd_resp_buf
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc

    la      a0, cmd_resp_buf
    call    str_tolower
    la      a0, cmd_resp_buf
    la      a1, str_yes
    call    str_eq
    bnez    a0, .Lunf_do_wipe

    la      a0, str_unf_cancelled
    call    dos_console_puts
    j       .Lunf_ret

.Lunf_do_wipe:
    /* Ensure SD card is present and initialized */
    li      a7, BIOS_SD_STATUS
    ecall
    andi    t0, a0, SD_STATUS_PRESENT
    beqz    t0, .Lunf_no_dev
    andi    t0, a0, SD_STATUS_READY
    bnez    t0, .Lunf_zero_buf
    li      a7, BIOS_SD_INIT
    ecall
    bltz    a0, .Lunf_err

.Lunf_zero_buf:
    /* Zero 512-byte sector buffer */
    la      t0, cmd_io_buf
    addi    t1, t0, SD_SECTOR_SIZE
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b

    la      a0, str_unf_progress
    call    dos_console_puts

    /* Zero key header/superblock sectors: LBA 0, LBA 128, and LBA 65536 */
    li      a0, 0
    la      a1, cmd_io_buf
    li      a7, BIOS_SD_WRITE
    ecall
    bltz    a0, .Lunf_err

    li      a0, DOS_INSTALL_FS_SUPER_LBA
    la      a1, cmd_io_buf
    li      a7, BIOS_SD_WRITE
    ecall
    bltz    a0, .Lunf_err

    li      a0, DOS_USER_FS_SUPER_LBA
    la      a1, cmd_io_buf
    li      a7, BIOS_SD_WRITE
    ecall
    bltz    a0, .Lunf_err

.Lunf_done:
    call    dos_cwd_reset_root
    li      a0, DOS_DISK_UNFORMATTED
    call    dos_disk_set_state
    la      a0, str_unf_ok
    call    dos_console_puts
    j       .Lunf_ret

.Lunf_no_dev:
    la      a0, str_err_no_dev
    call    dos_console_puts
    j       .Lunf_ret

.Lunf_err:
    call    dos_print_err

.Lunf_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: cat <path>
 *   Prints the contents of a regular file to the console pane.
 * ============================================================================ */
cmd_cat:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, 2
    beq     a0, t0, .Lcat_check_disk
    la      a0, str_usage_cat
    call    dos_console_puts
    j       .Lcat_ret

.Lcat_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Lcat_ret

    li      a0, 1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, dos_cwd_buf
    la      a2, cmd_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lcat_err

    la      a0, cmd_path_buf
    la      a1, cmd_file
    call    dos_fs_open_path
    bltz    a0, .Lcat_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lcat_is_dir

    la      a0, cmd_file
    call    dos_stream_file
    bltz    a0, .Lcat_err
    j       .Lcat_ret

.Lcat_is_dir:
    la      a0, str_err_is_dir
    call    dos_console_puts
    j       .Lcat_ret

.Lcat_err:
    call    dos_print_err

.Lcat_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Internal Helper: dos_print_oaxf_err(a0 = err_code)
 *   Prints a human-readable error message for OAXF transfer error codes.
 * ============================================================================ */
dos_print_oaxf_err:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, OAXF_ERR_TIMEOUT
    beq     a0, t0, .Lpoe_timeout
    li      t0, OAXF_ERR_CANCELLED
    beq     a0, t0, .Lpoe_cancel
    li      t0, OAXF_ERR_RETRIES
    beq     a0, t0, .Lpoe_retries
    li      t0, OAXF_ERR_PROTOCOL
    beq     a0, t0, .Lpoe_proto
    call    dos_print_err
    j       .Lpoe_ret

.Lpoe_timeout:
    la      a0, str_oaxf_timeout
    j       .Lpoe_puts
.Lpoe_cancel:
    la      a0, str_oaxf_cancelled
    j       .Lpoe_puts
.Lpoe_retries:
    la      a0, str_oaxf_retries
    j       .Lpoe_puts
.Lpoe_proto:
    la      a0, str_oaxf_proto
.Lpoe_puts:
    call    dos_console_puts

.Lpoe_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Built-In: dl <path>  (Host -> Oasis32 over OAXF)
 *   Validates destination path/parent upfront, polls both `oaxf_recv_try_begin`
 *   and `dos_try_read_response` (allowing "cancel" before transfer starts),
 *   pre-checks free disk space against `total_size`, and writes received chunks
 *   to `OasisFS` (`file_type = 0`).
 * ============================================================================ */
cmd_dl:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* existed (0/1) */
    sw      s1, 20(sp)                  /* existing_blocks */
    sw      s2, 16(sp)                  /* total_size */
    sw      s3, 12(sp)                  /* chunk_len / blocks_needed */

    li      t0, 2
    beq     a0, t0, .Ldl_check_disk
    la      a0, str_usage_dl
    call    dos_console_puts
    j       .Ldl_ret

.Ldl_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Ldl_ret

    li      a0, 1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, dos_cwd_buf
    la      a2, cmd_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Ldl_oafs_err

    la      a0, cmd_path_buf
    la      a1, cmd_dir_file
    la      a2, cmd_name_buf
    call    dos_fs_walk_to_parent
    bltz    a0, .Ldl_oafs_err

    /* Check whether destination already exists */
    li      s0, 0                       /* existed = 0 */
    li      s1, 0                       /* existing_blocks = 0 */
    la      a0, cmd_dir_file
    la      a1, cmd_file
    la      a2, cmd_name_buf
    call    oafs_dir_open
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Ldl_prompt
    bltz    a0, .Ldl_oafs_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Ldl_is_dir

    /* Regular file already exists: record block count and warn user */
    li      s0, 1
    la      a0, cmd_file
    call    oafs_file_stat
    bltz    a0, .Ldl_oafs_err
    mv      s1, a2                      /* existing_blocks */

    la      a0, str_dl_exists1
    call    dos_console_puts
    la      a0, cmd_path_buf
    call    dos_console_puts
    la      a0, str_dl_exists2
    call    dos_console_puts

.Ldl_prompt:
    la      a0, str_dl_ready1
    call    dos_console_puts
    la      a0, cmd_path_buf
    call    dos_console_puts
    la      a0, str_dl_ready2
    call    dos_console_puts

    /* Enable cooperative cancel prompt while waiting for Start Packet */
    li      a0, 1
    la      a1, str_pfx_dl
    call    dos_set_response_enabled

.Ldl_wait_loop:
    la      a0, cmd_oaxf_sess
    call    oaxf_recv_try_begin
    beqz    a0, .Ldl_got_start
    li      t0, ERR_EMPTY
    bne     a0, t0, .Ldl_wait_oaxf_err

    la      a0, cmd_resp_buf
    li      a1, DOS_CMD_BUF_SIZE
    call    dos_try_read_response
    bltz    a0, .Ldl_wait_loop

    la      a0, cmd_resp_buf
    call    str_tolower
    la      a0, cmd_resp_buf
    la      a1, str_cancel
    call    str_eq
    beqz    a0, .Ldl_wait_loop

    /* User entered "cancel" */
    li      a0, 0
    li      a1, 0
    call    dos_set_response_enabled
    la      a0, str_dl_cancelled
    call    dos_console_puts
    j       .Ldl_ret

.Ldl_wait_oaxf_err:
    mv      s3, a0
    li      a0, 0
    li      a1, 0
    call    dos_set_response_enabled
    mv      a0, s3
    call    dos_print_oaxf_err
    j       .Ldl_ret

.Ldl_got_start:
    mv      s2, a1                      /* s2 = total_size */
    li      a0, 0
    li      a1, 0
    call    dos_set_response_enabled

    /* Pre-check disk space: blocks_needed = (total_size == 0) ? 1 : ceil(total_size / 496) */
    bnez    s2, 1f
    li      s3, 1
    j       2f
1:
    addi    t0, s2, 495
    li      t1, 496
    divu    s3, t0, t1                  /* s3 = blocks_needed */
2:
    la      a0, dos_oafs_disk
    call    oafs_disk_stat_space
    bltz    a0, .Ldl_cancel_oafs
    add     t0, a1, s1                  /* available = total_free + existing_blocks */
    bleu    s3, t0, .Ldl_prep_file

    /* Insufficient disk space -> cancel OAXF transfer immediately */
    mv      s1, t0                      /* save available */
    la      a0, cmd_oaxf_sess
    call    oaxf_recv_cancel
    la      a0, str_dl_nospace1
    call    dos_console_puts
    mv      a0, s3
    call    dos_print_u32
    la      a0, str_dl_nospace2
    call    dos_console_puts
    mv      a0, s1
    call    dos_print_u32
    la      a0, str_dl_nospace3
    call    dos_console_puts
    j       .Ldl_ret

.Ldl_prep_file:
    beqz    s0, .Ldl_create_new
    /* Overwrite existing file: seek(0) + truncate() */
    la      a0, cmd_file
    li      a1, 0
    li      a2, OAFS_SEEK_SET
    call    oafs_file_seek
    bltz    a0, .Ldl_cancel_oafs
    la      a0, cmd_file
    call    oafs_file_truncate
    bltz    a0, .Ldl_cancel_oafs
    j       .Ldl_chunk_loop

.Ldl_create_new:
    la      a0, cmd_dir_file
    la      a1, cmd_file
    la      a2, cmd_name_buf
    li      a3, 0
    li      a4, OAFS_TYPE_NONE
    call    oafs_dir_create
    bltz    a0, .Ldl_cancel_oafs

.Ldl_chunk_loop:
    la      a0, cmd_oaxf_sess
    la      a1, cmd_io_buf
    li      a2, OAXF_MAX_CHUNK
    call    oaxf_recv_chunk
    beqz    a0, .Ldl_done_ok
    bltz    a0, .Ldl_chunk_oaxf_err

    mv      s3, a0                      /* chunk_len */
    la      a0, cmd_file
    la      a1, cmd_io_buf
    mv      a2, s3
    call    oafs_file_write
    bltz    a0, .Ldl_write_err

    li      a0, 0
    call    dos_poll_ui
    j       .Ldl_chunk_loop

.Ldl_done_ok:
    la      a0, str_dl_ok1
    call    dos_console_puts
    mv      a0, s2
    call    dos_print_u32
    la      a0, str_bytes_nl
    call    dos_console_puts
    j       .Ldl_ret

.Ldl_chunk_oaxf_err:
    mv      s3, a0
    bnez    s0, 3f
    la      a0, cmd_dir_file
    la      a1, cmd_name_buf
    call    oafs_dir_delete             /* remove partial newly-created file */
3:
    mv      a0, s3
    call    dos_print_oaxf_err
    j       .Ldl_ret

.Ldl_write_err:
    mv      s3, a0
    la      a0, cmd_oaxf_sess
    call    oaxf_recv_cancel
    bnez    s0, 4f
    la      a0, cmd_dir_file
    la      a1, cmd_name_buf
    call    oafs_dir_delete
4:
    mv      a0, s3
    call    dos_print_err
    j       .Ldl_ret

.Ldl_cancel_oafs:
    mv      s3, a0
    la      a0, cmd_oaxf_sess
    call    oaxf_recv_cancel
    mv      a0, s3
    call    dos_print_err
    j       .Ldl_ret

.Ldl_is_dir:
    la      a0, str_err_is_dir
    call    dos_console_puts
    j       .Ldl_ret

.Ldl_oafs_err:
    call    dos_print_err

.Ldl_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Built-In: ul <path>  (Oasis32 -> Host over OAXF)
 *   Opens a regular file from `OasisFS` and transmits it to the host (start
 *   `tools/oaxf_recv.py` on the host first).
 * ============================================================================ */
cmd_ul:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* total_size */
    sw      s1, 20(sp)                  /* remaining */
    sw      s2, 16(sp)                  /* chunk_len */

    li      t0, 2
    beq     a0, t0, .Lul_check_disk
    la      a0, str_usage_ul
    call    dos_console_puts
    j       .Lul_ret

.Lul_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Lul_ret

    li      a0, 1
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, dos_cwd_buf
    la      a2, cmd_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lul_oafs_err

    la      a0, cmd_path_buf
    la      a1, cmd_file
    call    dos_fs_open_path
    bltz    a0, .Lul_oafs_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lul_is_dir

    la      a0, cmd_file
    call    oafs_file_stat
    bltz    a0, .Lul_oafs_err
    mv      s0, a1                      /* total_size */
    mv      s1, a1                      /* remaining */

    la      a0, str_ul_sending1
    call    dos_console_puts
    mv      a0, s0
    call    dos_print_u32
    la      a0, str_ul_sending2
    call    dos_console_puts

    la      a0, cmd_oaxf_sess
    mv      a1, s0
    call    oaxf_send_begin
    bltz    a0, .Lul_oaxf_err

.Lul_loop:
    beqz    s1, .Lul_ok
    li      a2, OAXF_MAX_CHUNK
    bleu    a2, s1, 1f
    mv      a2, s1
1:
    la      a0, cmd_file
    la      a1, cmd_io_buf
    call    oafs_file_read
    blez    a0, .Lul_read_err
    mv      s2, a0

    la      a0, cmd_oaxf_sess
    la      a1, cmd_io_buf
    mv      a2, s2
    call    oaxf_send_chunk
    bltz    a0, .Lul_oaxf_err

    sub     s1, s1, s2
    li      a0, 0
    call    dos_poll_ui
    j       .Lul_loop

.Lul_ok:
    la      a0, str_ul_ok1
    call    dos_console_puts
    mv      a0, s0
    call    dos_print_u32
    la      a0, str_bytes_nl
    call    dos_console_puts
    j       .Lul_ret

.Lul_read_err:
    bnez    a0, .Lul_oafs_err
    li      a0, ERR_IO
.Lul_oafs_err:
    call    dos_print_err
    j       .Lul_ret

.Lul_oaxf_err:
    call    dos_print_oaxf_err
    j       .Lul_ret

.Lul_is_dir:
    la      a0, str_err_is_dir
    call    dos_console_puts

.Lul_ret:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Read-Only Command Table, Strings & Help Text
 * ============================================================================ */
.section .rodata

str_cmd_cls:            .asciz "cls"
str_cmd_help:           .asciz "help"
str_cmd_pwd:            .asciz "pwd"
str_cmd_df:             .asciz "df"
str_cmd_cd:             .asciz "cd"
str_cmd_ls:             .asciz "ls"
str_cmd_mkdir:          .asciz "mkdir"
str_cmd_rmdir:          .asciz "rmdir"
str_cmd_rm:             .asciz "rm"
str_cmd_cat:            .asciz "cat"
str_cmd_dl:             .asciz "dl"
str_cmd_ul:             .asciz "ul"
str_cmd_format:         .asciz "format"
str_cmd_unformat:       .asciz "unformat"
str_cmd_install:        .asciz "install"
str_cmd_restart:        .asciz "restart"

.balign 4
tbl_builtins:
    .word   str_cmd_cls,      cmd_cls
    .word   str_cmd_help,     cmd_help
    .word   str_cmd_pwd,      cmd_pwd
    .word   str_cmd_df,       cmd_df
    .word   str_cmd_cd,       cmd_cd
    .word   str_cmd_ls,       cmd_ls
    .word   str_cmd_mkdir,    cmd_mkdir
    .word   str_cmd_rmdir,    cmd_rmdir
    .word   str_cmd_rm,       cmd_rm
    .word   str_cmd_cat,      cmd_cat
    .word   str_cmd_dl,       cmd_dl
    .word   str_cmd_ul,       cmd_ul
    .word   str_cmd_format,   cmd_format
    .word   str_cmd_unformat, cmd_unformat
    .word   str_cmd_install,  cmd_install
    .word   str_cmd_restart,  cmd_restart
    .word   0, 0

str_dot:                .asciz "."
str_flag_f:             .asciz "-f"
str_flag_label:         .asciz "-label"
str_yes:                .asciz "yes"
str_cancel:             .asciz "cancel"
str_pfx_label:          .asciz "Label: "
str_pfx_confirm:        .asciz "Confirm: "
str_pfx_dl:             .asciz "dl> "

str_unknown_cmd:        .asciz "Unknown command: "
str_err_too_many_args:  .asciz "Error: too many arguments (max 8).\n"
str_err_arg_long:       .asciz "Error: argument too long.\n"
str_err_unclosed_q:     .asciz "Syntax error: unclosed double quote.\n"
str_err_trailing_esc:   .asciz "Syntax error: trailing backslash.\n"

str_err_not_found:      .asciz "Not found.\n"
str_err_exists:         .asciz "Already exists.\n"
str_err_no_space:       .asciz "Disk full.\n"
str_err_not_empty:      .asciz "Directory not empty.\n"
str_err_corrupt:        .asciz "Filesystem corrupt.\n"
str_err_read_only:      .asciz "Volume is read-only.\n"
str_err_no_dev:         .asciz "No disk inserted.\n"
str_err_io:             .asciz "Disk I/O error.\n"
str_err_too_long:       .asciz "Path or name too long.\n"
str_err_invalid:        .asciz "Invalid path or argument.\n"
str_err_not_dir:        .asciz "Not a directory.\n"
str_err_rmdir_file:     .asciz "Not a directory (use 'rm' for files).\n"
str_err_rm_dir:         .asciz "Is a directory (use 'rmdir' for directories).\n"
str_err_is_dir:         .asciz "Is a directory.\n"
str_err_rm_cwd:         .asciz "Cannot remove current directory.\n"
str_err_label_long:     .asciz "Label too long (max 31 chars).\n"

str_usage_cd:           .asciz "Usage: cd <path>\n"
str_usage_ls:           .asciz "Usage: ls [path]\n"
str_usage_mkdir:        .asciz "Usage: mkdir <path>\n"
str_usage_rmdir:        .asciz "Usage: rmdir <path>\n"
str_usage_rm:           .asciz "Usage: rm <path>\n"
str_usage_cat:          .asciz "Usage: cat <path>\n"
str_usage_dl:           .asciz "Usage: dl <path>\n"
str_usage_ul:           .asciz "Usage: ul <path>\n"
str_usage_format:       .asciz "Usage: format [-f] [-label <name>]\n"
str_usage_unformat:     .asciz "Usage: unformat [-f]\n"
str_usage_install:      .asciz "Usage: install\n"
str_usage_restart:      .asciz "Usage: restart [image.boot]\n"

str_oaxf_timeout:       .asciz "Serial transfer timed out.\n"
str_oaxf_cancelled:     .asciz "Serial transfer cancelled by host.\n"
str_oaxf_retries:       .asciz "Serial transfer failed (too many retries).\n"
str_oaxf_proto:         .asciz "Serial transfer protocol error.\n"

str_dl_exists1:         .asciz "Note: '"
str_dl_exists2:         .asciz "' exists and will be overwritten.\n"
str_dl_ready1:          .asciz "Ready to receive '"
str_dl_ready2:          .asciz "' from serial OAXF...\nStart transmitting now, or enter 'cancel' to cancel.\n"
str_dl_cancelled:       .asciz "Download cancelled.\n"
str_dl_nospace1:        .asciz "Disk full (need "
str_dl_nospace2:        .asciz " blocks, "
str_dl_nospace3:        .asciz " available).\n"
str_dl_ok1:             .asciz "Received "
str_ul_sending1:        .asciz "Sending "
str_ul_sending2:        .asciz " bytes over serial OAXF...\n"
str_ul_ok1:             .asciz "Sent "
str_bytes_nl:           .asciz " bytes.\n"

str_df_label:           .asciz "Volume label: "
str_df_none:            .asciz "(none)"
str_df_total:           .asciz "Total: "
str_df_used:            .asciz "Used:  "
str_df_free:            .asciz "Free:  "
str_df_blks:            .asciz " blocks ("
str_df_kb:              .asciz " KB)\n"

str_fmt_ask_label:      .asciz "Enter volume label (max 31 chars, empty for none):\n"
str_fmt_warn:           .asciz "WARNING: This will erase all OasisFS files on the SD card!\nType 'yes' to confirm:\n"
str_fmt_cancelled:      .asciz "Format cancelled.\n"
str_fmt_ok:             .asciz "Format complete.\n"

str_unf_warn:           .asciz "WARNING: This will zero LBA 0, 128, and 65536 (boot header & superblocks)!\nType 'yes' to confirm:\n"
str_unf_cancelled:      .asciz "Unformat cancelled.\n"
str_unf_progress:       .asciz "Zeroing LBA 0, 128, and 65536...\n"
str_unf_ok:             .asciz "Unformat complete.\n"

str_banner_path:        .asciz "/dos/assets/banner.txt"
str_banner_fallback:    .asciz "Oasis32 DOS v1.0\n"
str_help_path:          .asciz "/dos/helpfiles/help.txt"
str_help_fallback:
    .ascii "Commands: pwd, cd, ls, mkdir, rmdir, rm, cat, dl, ul, df, cls,\n"
    .ascii "          format, unformat, install, restart [image.boot], help\n"
    .asciz "Run 'install' to install /dos/helpfiles/help.txt for full help.\n"

str_inst_pfx:           .asciz "Installing "
str_inst_done1:         .asciz "Install complete ("
str_inst_done2:         .asciz " files, "
str_inst_done3:         .asciz " dirs).\n"
str_inst_no_vol:        .asciz "No install volume found at LBA 128.\n"
str_inst_bad_bnd:       .asciz "Install volume exceeds reserved region.\n"
str_inst_conflict:      .asciz "Install conflict: file/directory type mismatch.\n"

/* ============================================================================
 * Command Scratch Buffers (`.bss`)
 * ============================================================================ */
.section .bss
.balign 4
dos_argc:
    .word   0
dos_argv_buf:
    .space  DOS_MAX_ARGS * DOS_ARG_BUF_SIZE
cmd_path_buf:
    .space  PATH_BUF_SIZE
cmd_name_buf:
    .space  PATH_COMPONENT_BUF_SIZE
cmd_label_buf:
    .space  OAFS_LABEL_BUF_SIZE
cmd_resp_buf:
    .space  DOS_CMD_BUF_SIZE
cmd_dec_buf:
    .space  16
.balign 4
cmd_io_buf:
    .space  SD_SECTOR_SIZE + 4
.balign 4
cmd_dir_file:
    .space  OAFS_FILE_SIZE
.balign 4
cmd_file:
    .space  OAFS_FILE_SIZE
.balign 4
cmd_oaxf_sess:
    .space  OAXF_SESSION_SIZE
