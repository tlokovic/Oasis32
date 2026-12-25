/*
 * ============================================================================
 * Oasis32 DOS Utility — `font` (Custom Font Loader / Resetter)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/font` (DOS executable).
 *
 * Usage:
 *   font <file>     Validate a `.font` v1 file and load it into FONT_RAM.
 *   font --reset    Restore the default BIOS CP437 font into FONT_RAM.
 *
 * Reference: docs/FontFormat.md, docs/DOS.md, docs/ProgrammersReference.md §5.3
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "dos_abi.h"
#include "font_format.h"
#include "oafs.h"
#include "path.h"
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

    /* Require exactly 1 argument (argc == 2) */
    li      t0, 2
    bne     s0, t0, .Lusage

    lw      s2, 4(s1)                           /* s2 = argv[1] */

    /* Check for "--reset" */
    mv      a0, s2
    la      a1, str_flag_reset
    call    str_eq
    bnez    a0, .Ldo_reset

    /* 1. Fetch DOS CWD and resolve path */
    la      a0, cwd_buf
    li      a1, PATH_BUF_SIZE
    li      a7, DOS_GET_CWD
    ecall
    bltz    a0, .Lerr_no_disk

    la      a0, cwd_buf
    mv      a1, s2
    la      a2, abs_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lerr_bad_path

    /* 2. Open user OasisFS volume */
    la      a0, disk_ctx
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lerr_open_vol

    /* 3. Walk resolved absolute path from root directory */
    la      a0, disk_ctx
    la      a1, dir_ctx
    call    oafs_file_open_root
    bltz    a0, .Lerr_io

    la      s3, abs_path_buf                    /* s3 = path cursor */
.Lwalk_loop:
    mv      a0, s3
    la      a1, comp_buf
    li      a2, PATH_COMPONENT_BUF_SIZE
    call    path_next_component
    bltz    a0, .Lerr_bad_path
    beqz    a1, .Lerr_is_dir                    /* "/" itself */
    mv      s3, a0                              /* s3 = next cursor (0 if last) */

    beqz    s3, .Lcheck_ext
    j       .Lopen_comp

.Lcheck_ext:
    /* Enforce ".font" filename extension (at least 1 char before ".font") */
    la      a0, comp_buf
    call    str_len
    li      t0, 6
    bltu    a0, t0, .Lerr_bad_ext
    la      t1, comp_buf
    add     a0, t1, a0
    addi    a0, a0, -5
    la      a1, str_font_ext
    call    str_eq
    beqz    a0, .Lerr_bad_ext

.Lopen_comp:
    la      a0, dir_ctx
    la      a1, file_ctx
    la      a2, comp_buf
    call    oafs_dir_open
    bltz    a0, .Lcheck_open_err

    beqz    s3, .Lwalk_final

    /* Intermediate component must be a directory */
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lerr_not_found

    /* Copy file_ctx -> dir_ctx (16 bytes = 4 words) and continue */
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
    j       .Lwalk_loop

.Lwalk_final:
    /* Target must be a regular file, not a directory */
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lerr_is_dir

    /* 4. Stat file and verify exact .font size before reading */
    la      a0, file_ctx
    call    oafs_file_stat
    bltz    a0, .Lerr_io
    li      t0, FONT_FILE_SIZE
    bne     a1, t0, .Lerr_invalid_font

    /* 5. Read complete 2,056-byte file into font_buf */
    la      a0, file_ctx
    la      a1, font_buf
    li      a2, FONT_FILE_SIZE
    call    oafs_file_read
    li      t0, FONT_FILE_SIZE
    bne     a0, t0, .Lerr_io

    /* 6. Validate .font v1 header */
    la      a0, font_buf
    li      a1, FONT_FILE_SIZE
    call    font_validate_buf
    bnez    a0, .Lerr_invalid_font

    /* 7. Tear-free copy of 2,048-byte glyph table into FONT_RAM */
    li      a7, BIOS_VIDEO_WAIT_VSYNC
    ecall

    la      t0, font_buf + FONT_HEADER_OFF_DATA
    li      t1, VIDEO_FONT_RAM_BASE
    li      t2, VIDEO_FONT_RAM_BASE + VIDEO_FONT_RAM_SIZE
.Lcopy_vram:
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    bltu    t1, t2, .Lcopy_vram

    la      a0, str_loaded
    call    print_cstr
    li      a0, 0
    j       .Lexit

.Ldo_reset:
    li      a7, BIOS_VIDEO_RESET_FONT
    ecall
    la      a0, str_reset_ok
    call    print_cstr
    li      a0, 0
    j       .Lexit

.Lcheck_open_err:
    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lerr_not_found
    j       .Lerr_io

.Lusage:
    la      a0, str_usage
    call    print_cstr
    li      a0, 1
    j       .Lexit

.Lerr_no_disk:
    la      a0, str_err_no_disk
    call    print_cstr
    li      a0, 1
    j       .Lexit

.Lerr_bad_path:
    la      a0, str_err_bad_path
    call    print_cstr
    li      a0, 1
    j       .Lexit

.Lerr_open_vol:
    la      a0, str_err_open_vol
    call    print_cstr
    li      a0, 1
    j       .Lexit

.Lerr_not_found:
    la      a0, str_err_not_found
    call    print_cstr
    li      a0, 1
    j       .Lexit

.Lerr_is_dir:
    la      a0, str_err_is_dir
    call    print_cstr
    li      a0, 1
    j       .Lexit

.Lerr_bad_ext:
    la      a0, str_err_bad_ext
    call    print_cstr
    li      a0, 1
    j       .Lexit

.Lerr_invalid_font:
    la      a0, str_err_invalid_font
    call    print_cstr
    li      a0, 1
    j       .Lexit

.Lerr_io:
    la      a0, str_err_io
    call    print_cstr
    li      a0, 1

.Lexit:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size _start, . - _start

/* Helper: print NUL-terminated string via DOS_CONSOLE_PUTS */
.section .text
print_cstr:
    li      a7, DOS_CONSOLE_PUTS
    ecall
    ret

.section .rodata
str_flag_reset:         .asciz "--reset"
str_font_ext:           .asciz ".font"
str_usage:              .asciz "Usage: font <file> | --reset\n"
str_loaded:             .asciz "Font loaded.\n"
str_reset_ok:           .asciz "Restored BIOS default font.\n"
str_err_no_disk:        .asciz "font: no disk mounted\n"
str_err_bad_path:       .asciz "font: invalid path\n"
str_err_open_vol:       .asciz "font: failed to open volume\n"
str_err_not_found:      .asciz "font: file not found\n"
str_err_is_dir:         .asciz "font: path is a directory\n"
str_err_bad_ext:        .asciz "font: filename must end with .font\n"
str_err_invalid_font:   .asciz "font: invalid .font file\n"
str_err_io:             .asciz "font: disk I/O error\n"

.section .bss
.balign 4
disk_ctx:               .space OAFS_DISK_SIZE
dir_ctx:                .space OAFS_FILE_SIZE
file_ctx:               .space OAFS_FILE_SIZE
font_buf:               .space FONT_FILE_SIZE
cwd_buf:                .space PATH_BUF_SIZE
abs_path_buf:           .space PATH_BUF_SIZE
comp_buf:               .space PATH_COMPONENT_BUF_SIZE
