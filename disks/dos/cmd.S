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
    beq     t1, t2, .Ldisp_exe_path
    addi    t0, t0, 1
    j       .Lchk_slash

.Ldisp_builtins:
    /* Dispatch bare argv[0] against built-in command table */
    la      s0, tbl_builtins
.Ldisp_loop:
    lw      a1, 0(s0)                   /* command name */
    beqz    a1, .Ldisp_exe_bare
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

.Ldisp_exe_bare:
    mv      a0, s1                      /* argc */
    li      a1, 0                       /* has_slash = 0 (search CWD, /bin, /dos/bin) */
    call    dos_launch_exe
    j       .Lexec_ret

.Ldisp_exe_path:
    mv      a0, s1                      /* argc */
    li      a1, 1                       /* has_slash = 1 (explicit path) */
    call    dos_launch_exe

.Lexec_ret:
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Built-In: restart [path]
 *   With no arguments, reboots Oasis32 (`BIOS_SYS_REBOOT`).
 *   With `<path>`, validates the `.boot` boot image and boots into it via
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
 * Internal Helper: dos_open_install_vol() -> a0 = ERR_OK or < 0
 *   Opens and validates the read-only install `OasisFS` volume at
 *   `DOS_INSTALL_FS_SUPER_LBA` (128) into `INST_SRC_DISK` (transient scratch
 *   RAM at `DOS_EXE_RAM_BASE`) and enforces `sector_count <= 65408`. Prints a
 *   diagnostic to the DOS console on error.
 * ============================================================================ */
#define INST_SRC_DISK               (DOS_EXE_RAM_BASE + 0x0000)
#define INST_COPY_BUF               (DOS_EXE_RAM_BASE + 0x0410)
#define INST_COPY_BUF_SIZE          4096
#define INST_PATH_BUF               (DOS_EXE_RAM_BASE + 0x1410)
#define INST_DIR_STACK              (DOS_EXE_RAM_BASE + 0x1510)
#define INST_MAX_DEPTH              16
#define INST_FRAME_OFF_SRC          0
#define INST_FRAME_OFF_DST          OAFS_FILE_SIZE
#define INST_FRAME_OFF_PATH_LEN     (2 * OAFS_FILE_SIZE)
#define INST_FRAME_SIZE             (2 * OAFS_FILE_SIZE + 4)
#define INST_TMP_SRC                (INST_DIR_STACK + INST_MAX_DEPTH * INST_FRAME_SIZE)
#define INST_TMP_DST                (INST_TMP_SRC + OAFS_FILE_SIZE)
#define INST_NAME_BUF               (INST_TMP_DST + OAFS_FILE_SIZE)

dos_open_install_vol:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* Open install volume at LBA 128 into temporary src_disk at DOS_EXE_RAM_BASE */
    li      a0, INST_SRC_DISK
    li      a1, DOS_INSTALL_FS_SUPER_LBA
    call    oafs_disk_open
    li      t0, OAFS_ERR_NOT_OAFS
    beq     a0, t0, .Loiv_no_vol
    bltz    a0, .Loiv_err

    /* Enforce strict region isolation: sector_count <= 65408 */
    li      a0, INST_SRC_DISK
    li      a1, 0
    call    oafs_disk_get_info
    bltz    a0, .Loiv_err
    li      t0, DOS_INSTALL_FS_MAX_SECTORS
    bgtu    a1, t0, .Loiv_bad_bounds

    li      a0, ERR_OK
    j       .Loiv_ret

.Loiv_no_vol:
    la      a0, str_inst_no_vol
    call    dos_console_puts
    li      a0, OAFS_ERR_NOT_OAFS
    j       .Loiv_ret

.Loiv_bad_bounds:
    la      a0, str_inst_bad_bnd
    call    dos_console_puts
    li      a0, ERR_INVALID_ARG
    j       .Loiv_ret

.Loiv_err:
    mv      t0, a0
    sw      t0, 8(sp)
    call    dos_print_err
    lw      a0, 8(sp)

.Loiv_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Internal Helper: dos_do_install_opened() -> a0 = ERR_OK or < 0
 *   Recursively merges `/` from the already-opened install volume at
 *   `INST_SRC_DISK` onto the mounted user volume (`dos_oafs_disk`), creating
 *   directories and overwriting matching files while preserving all other
 *   user files. Prints progress and summary (or error message) to console.
 * ============================================================================ */
dos_do_install_opened:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* depth (0..INST_MAX_DEPTH-1) */
    sw      s1, 36(sp)                  /* cur frame ptr */
    sw      s2, 32(sp)                  /* files_installed */
    sw      s3, 28(sp)                  /* dirs_installed */
    sw      s4, 24(sp)                  /* child head_lba */
    sw      s5, 20(sp)                  /* child flags */
    sw      s6, 16(sp)                  /* new_path_len */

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
    li      a0, ERR_OK
    j       .Linst_ret

.Linst_conflict:
    la      a0, str_inst_conflict
    call    dos_console_puts
    li      a0, OAFS_ERR_EXISTS
    j       .Linst_ret

.Linst_path_long:
    li      a0, PATH_ERR_TOO_LONG
.Linst_err:
    mv      s0, a0
    call    dos_print_err
    mv      a0, s0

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
 * Built-In: reinstall
 *   Updates/repairs `/dos/` on the mounted user volume from the read-only
 *   install volume at LBA 128.
 * ============================================================================ */
cmd_reinstall:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      t0, 1
    beq     a0, t0, .Lreinst_check_disk
    la      a0, str_usage_reinstall
    call    dos_console_puts
    j       .Lreinst_ret

.Lreinst_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Lreinst_ret
    call    dos_open_install_vol
    bltz    a0, .Lreinst_ret
    call    dos_do_install_opened

.Lreinst_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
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
 * Internal Helper: ls_print_long_entry(a0 = name, a1 = flags, a2 = file_or_0)
 *   Prints one long-format `ls -l` row:
 *     `<type> <10-char right-aligned size>  <name>[/]\n`
 *   where <type> is 'd' (dir, size '-'), 'x' (extensionless file with "OAEX"
 *   magic), or '-' (other regular file). Returns ERR_OK or < 0 on OAFS error.
 * ============================================================================ */
ls_print_long_entry:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* name_cstr */
    sw      s1, 20(sp)                  /* flags / pad count */
    sw      s2, 16(sp)                  /* file handle */
    sw      s3, 12(sp)                  /* type char ('-', 'x') */

    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    andi    t0, s1, OAFS_FLAG_DIR
    beqz    t0, .Llsle_file

    /* Directory row: "d          -  <name>/\n" (no extra SD read) */
    la      a0, str_ls_long_dir
    call    dos_console_puts
    mv      a0, s0
    call    dos_console_puts
    li      a0, PATH_SEP
    call    dos_console_putc
    li      a0, 0x0A
    call    dos_console_putc
    li      a0, ERR_OK
    j       .Llsle_ret

.Llsle_file:
    li      s3, '-'

    /* If name has no '.', peek first 4 bytes (head block is already cached!) */
    mv      t0, s0
    li      t1, '.'
.Llsle_dot_scan:
    lbu     t2, 0(t0)
    beqz    t2, .Llsle_check_magic
    beq     t2, t1, .Llsle_stat         /* has extension -> keep '-' */
    addi    t0, t0, 1
    j       .Llsle_dot_scan

.Llsle_check_magic:
    mv      a0, s2
    la      a1, cmd_dec_buf
    li      a2, 4
    call    oafs_file_read
    bltz    a0, .Llsle_ret
    li      t0, 4
    bne     a0, t0, .Llsle_stat
    la      t0, cmd_dec_buf
    lw      t1, 0(t0)
    li      t2, DOS_EXE_HEADER_MAGIC
    bne     t1, t2, .Llsle_stat
    li      s3, 'x'

.Llsle_stat:
    mv      a0, s2
    call    oafs_file_stat
    bltz    a0, .Llsle_ret

    /* Format byte size into cmd_dec_buf -> a0 = dec_len (1..10) */
    mv      a0, a1
    la      a1, cmd_dec_buf
    li      a2, 16
    call    str_u32_to_dec
    li      t0, 11
    sub     s1, t0, a0                  /* pad spaces = 11 - dec_len (1..10) */

    mv      a0, s3                      /* '-' or 'x' */
    call    dos_console_putc

.Llsle_pad:
    blez    s1, .Llsle_size
    li      a0, ' '
    call    dos_console_putc
    addi    s1, s1, -1
    j       .Llsle_pad

.Llsle_size:
    la      a0, cmd_dec_buf
    call    dos_console_puts
    la      a0, str_ls_two_sp
    call    dos_console_puts
    mv      a0, s0
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc
    li      a0, ERR_OK

.Llsle_ret:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Built-In: ls [-l] [path]
 * ============================================================================ */
cmd_ls:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* argc / entry flags */
    sw      s1, 20(sp)                  /* long_mode (0 or 1) */
    sw      s2, 16(sp)                  /* path_arg ptr / entry head_lba */

    mv      s0, a0
    li      s1, 0                       /* long_mode = 0 */
    la      s2, str_dot                 /* default path = "." */

    li      t0, 1
    beq     s0, t0, .Lls_check_disk
    li      t0, 3
    bgtu    s0, t0, .Lls_usage

    /* Inspect argv[1] */
    li      a0, 1
    call    dos_argv_ptr
    mv      s2, a0
    la      a1, str_flag_l
    call    str_eq
    bnez    a0, .Lls_opt_l

    /* argv[1] is not "-l": reject argc == 3 or unknown "-*" flag */
    li      t0, 2
    bne     s0, t0, .Lls_usage
    lbu     t0, 0(s2)
    li      t1, '-'
    beq     t0, t1, .Lls_usage
    j       .Lls_check_disk

.Lls_opt_l:
    li      s1, 1                       /* long_mode = 1 */
    la      s2, str_dot
    li      t0, 3
    bne     s0, t0, .Lls_check_disk
    li      a0, 2
    call    dos_argv_ptr
    mv      s2, a0
    j       .Lls_check_disk

.Lls_usage:
    la      a0, str_usage_ls
    call    dos_console_puts
    j       .Lls_ret

.Lls_check_disk:
    call    dos_disk_ensure_mounted
    bltz    a0, .Lls_ret

    la      a0, dos_cwd_buf
    mv      a1, s2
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

    /* Regular file: find basename in cmd_path_buf */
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
    bnez    s1, .Lls_print_file_long
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc
    j       .Lls_ret

.Lls_print_file_long:
    li      a1, 0                       /* regular file flags */
    la      a2, cmd_file
    call    ls_print_long_entry
    bltz    a0, .Lls_err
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

    mv      s2, a1                      /* save entry head_lba */
    mv      s0, a2                      /* save entry flags */
    bnez    s1, .Lls_dir_long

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

.Lls_dir_long:
    andi    t0, s0, OAFS_FLAG_DIR
    bnez    t0, .Lls_dir_long_print

    /* Regular file entry: open head_lba into cmd_dir_file for magic + O(1) stat */
    la      a0, dos_oafs_disk
    la      a1, cmd_dir_file
    mv      a2, s2
    call    oafs_file_open_lba
    bltz    a0, .Lls_err

.Lls_dir_long_print:
    la      a0, cmd_name_buf
    mv      a1, s0
    la      a2, cmd_dir_file
    call    ls_print_long_entry
    bltz    a0, .Lls_err
    j       .Lls_read_loop

.Lls_err:
    call    dos_print_err

.Lls_ret:
    lw      s2, 16(sp)
    lw      s1, 20(sp)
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
    /* Pre-flight: require a valid install volume at LBA 128 before wiping LBA 65536 */
    call    dos_open_install_vol
    bltz    a0, .Lfmt_ret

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

    la      a0, str_fmt_fs_ok
    call    dos_console_puts

    call    dos_do_install_opened
    bltz    a0, .Lfmt_ret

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
 * Read-Only Command Table, Strings & Help Text
 * ============================================================================ */
.section .rodata

str_cmd_cls:            .asciz "cls"
str_cmd_pwd:            .asciz "pwd"
str_cmd_df:             .asciz "df"
str_cmd_cd:             .asciz "cd"
str_cmd_ls:             .asciz "ls"
str_cmd_mkdir:          .asciz "mkdir"
str_cmd_rmdir:          .asciz "rmdir"
str_cmd_rm:             .asciz "rm"
str_cmd_cat:            .asciz "cat"
str_cmd_format:         .asciz "format"
str_cmd_unformat:       .asciz "unformat"
str_cmd_reinstall:      .asciz "reinstall"
str_cmd_restart:        .asciz "restart"

.balign 4
tbl_builtins:
    .word   str_cmd_cls,      cmd_cls
    .word   str_cmd_pwd,      cmd_pwd
    .word   str_cmd_df,       cmd_df
    .word   str_cmd_cd,       cmd_cd
    .word   str_cmd_ls,       cmd_ls
    .word   str_cmd_mkdir,    cmd_mkdir
    .word   str_cmd_rmdir,    cmd_rmdir
    .word   str_cmd_rm,       cmd_rm
    .word   str_cmd_cat,      cmd_cat
    .word   str_cmd_format,   cmd_format
    .word   str_cmd_unformat, cmd_unformat
    .word   str_cmd_reinstall, cmd_reinstall
    .word   str_cmd_restart,  cmd_restart
    .word   0, 0

str_dot:                .asciz "."
str_flag_f:             .asciz "-f"
str_flag_label:         .asciz "-label"
str_yes:                .asciz "yes"
str_pfx_label:          .asciz "Label: "
str_pfx_confirm:        .asciz "Confirm: "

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
str_usage_ls:           .asciz "Usage: ls [-l] [path]\n"
str_flag_l:             .asciz "-l"
str_ls_long_dir:        .asciz "d          -  "
str_ls_two_sp:          .asciz "  "
str_usage_mkdir:        .asciz "Usage: mkdir <path>\n"
str_usage_rmdir:        .asciz "Usage: rmdir <path>\n"
str_usage_rm:           .asciz "Usage: rm <path>\n"
str_usage_cat:          .asciz "Usage: cat <path>\n"
str_usage_format:       .asciz "Usage: format [-f] [-label <name>]\n"
str_usage_unformat:     .asciz "Usage: unformat [-f]\n"
str_usage_reinstall:    .asciz "Usage: reinstall\n"
str_usage_restart:      .asciz "Usage: restart [image.boot]\n"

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
str_fmt_fs_ok:          .asciz "Filesystem creation complete.\n"
str_fmt_ok:             .asciz "Format complete.\n"

str_unf_warn:           .asciz "WARNING: This will zero LBA 0, 128, and 65536 (boot header & superblocks)!\nType 'yes' to confirm:\n"
str_unf_cancelled:      .asciz "Unformat cancelled.\n"
str_unf_progress:       .asciz "Zeroing LBA 0, 128, and 65536...\n"
str_unf_ok:             .asciz "Unformat complete.\n"

str_banner_path:        .asciz "/dos/assets/banner.txt"
str_banner_fallback:    .asciz "Oasis32 DOS v1.0\n"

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
.balign 4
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
