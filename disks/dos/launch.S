/*
 * ============================================================================
 * Oasis32 DOS — Boot Image & DOS Executable Launcher + VRAM Trampoline
 * ============================================================================
 * Implements boot-image launching and DOS executable loading:
 *   1. Pre-flight validation in DOS (while DOS is still alive):
 *        - Checks `.boot` filename extension.
 *        - Resolves path relative to CWD, opens file (rejecting directories).
 *        - Reads and validates the 32-byte boot header (magic `"OA32"`) and exact file size.
 *        - Streams the file to verify its IEEE 802.3 CRC-32 so corrupt files
 *          return cleanly to the DOS prompt without vacating User SRAM.
 *   2. Copies the position-independent trampoline `[dos_tramp_start,
 *      dos_tramp_end)` into `VIDEO_SPRITE_PAT_BASE` (`0x2007_E440`), executes
 *      `fence.i`, switches `sp = 0x2008_0000`, and jumps into VRAM.
 *   3. Trampoline walks the `OasisFS` block chain (`next_lba` / `bytes_used`)
 *      directly into `[load_addr, load_addr + payload_size)`, verifies CRC-32,
 *      performs the clean peripheral handoff (`ProgrammersReference.md §3.3`),
 *      executes `fence.i`, sets `sp = USER_STACK_TOP`, and jumps to `entry_addr`.
 * ============================================================================
 */

#include "dos_defs.h"
#include "abi/boot_header.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

#define DOS_TRAMP_SECTOR_BUF        0x2007F400  /* 512 B staging in SPRITE_PAT */
#define DOS_TRAMP_STACK_TOP         (VIDEO_RAM_BASE + VIDEO_RAM_SIZE)
#define DOS_CRC32_POLY              0xEDB88320

/* OasisFS chained block header offsets (docs/Filesystem.md §5) */
#define OAFS_BLK_OFF_NEXT_LBA       0x04
#define OAFS_BLK_OFF_BYTES_USED     0x0C
#define OAFS_BLK_OFF_DATA           0x10

.section .text

/* ============================================================================
 * Internal: dos_crc32_update(a0 = crc, a1 = buf, a2 = len) -> a0 = crc
 *   IEEE 802.3 CRC-32 step (caller initializes crc = 0xFFFFFFFF and inverts
 *   the final result with `not`). Leaf function.
 * ============================================================================ */
dos_crc32_update:
    beqz    a2, 3f
    li      t2, DOS_CRC32_POLY
1:
    lbu     t1, 0(a1)
    xor     a0, a0, t1
    li      t3, 8
2:
    andi    t4, a0, 1
    srli    a0, a0, 1
    neg     t4, t4
    and     t4, t4, t2
    xor     a0, a0, t4
    addi    t3, t3, -1
    bnez    t3, 2b

    addi    a1, a1, 1
    addi    a2, a2, -1
    bnez    a2, 1b
3:
    ret

/* ============================================================================
 * Internal: dos_has_boot_ext(a0 = cstr) -> a0 = 1 if ends with ".boot", else 0
 * ============================================================================ */
dos_has_boot_ext:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    call    str_len
    li      t0, 5
    bltu    a0, t0, .Lext_no

    add     a0, s0, a0
    addi    a0, a0, -5
    la      a1, str_boot_ext
    call    str_eq
    j       .Lext_ret

.Lext_no:
    li      a0, 0
.Lext_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_launch_boot_image(a0 = path_arg)
 *   Validates that `path_arg` has the `.boot` extension and is a valid boot
 *   image on `OasisFS`, then boots into it via the VRAM trampoline (never
 *   returning on success; printing an error and returning on pre-flight error).
 * ============================================================================ */
.global dos_launch_boot_image
.type   dos_launch_boot_image, @function
dos_launch_boot_image:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* path_arg / head_lba */
    sw      s1, 36(sp)                  /* load_addr */
    sw      s2, 32(sp)                  /* entry_addr */
    sw      s3, 28(sp)                  /* payload_size */
    sw      s4, 24(sp)                  /* expected_crc32 */
    sw      s5, 20(sp)                  /* remaining / running crc */
    sw      s6, 16(sp)                  /* running crc */
    mv      s0, a0

    /* 1. Check .boot extension */
    call    dos_has_boot_ext
    beqz    a0, .Llo_bad_ext

    /* 2. Ensure OasisFS volume is mounted */
    call    dos_disk_ensure_mounted
    bltz    a0, .Llo_ret

    /* 3. Resolve path relative to CWD and open file */
    la      a0, dos_cwd_buf
    mv      a1, s0
    la      a2, launch_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Llo_err

    la      a0, launch_path_buf
    la      a1, launch_file
    call    dos_fs_open_path
    bltz    a0, .Llo_err

    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Llo_is_dir

    /* Capture immutable head_lba while cursor == 0 */
    la      a0, launch_file
    call    oafs_file_tell
    mv      s0, a2                      /* s0 = head_lba */

    /* Check total file size > 32 */
    la      a0, launch_file
    call    oafs_file_stat
    bltz    a0, .Llo_err
    mv      s5, a1                      /* s5 = file_size */
    li      t0, BOOT_HEADER_SIZE
    bleu    s5, t0, .Llo_bad_size

    /* 4. Read & validate 32-byte boot header */
    la      a0, launch_file
    la      a1, launch_hdr_buf
    li      a2, BOOT_HEADER_SIZE
    call    oafs_file_read
    li      t0, BOOT_HEADER_SIZE
    bne     a0, t0, .Llo_bad_size

    la      t0, launch_hdr_buf
    lw      t1, BOOT_HEADER_OFF_MAGIC(t0)
    li      t2, BOOT_HEADER_MAGIC
    bne     t1, t2, .Llo_bad_magic

    lw      s1, BOOT_HEADER_OFF_LOAD_ADDR(t0)
    lw      s2, BOOT_HEADER_OFF_ENTRY_ADDR(t0)
    lw      s3, BOOT_HEADER_OFF_PAYLOAD_SZ(t0)
    lw      s4, BOOT_HEADER_OFF_CRC32(t0)

    /* payload_size > 0 and file_size >= 32 + payload_size (allows bundled images) */
    beqz    s3, .Llo_bad_size
    addi    t1, s3, BOOT_HEADER_SIZE
    bltu    s5, t1, .Llo_bad_size

    /* load_addr in [USER_RAM_BASE, USER_STACK_TOP) and no wrap-around */
    li      t1, USER_RAM_BASE
    bltu    s1, t1, .Llo_bad_range
    li      t2, USER_STACK_TOP
    bgeu    s1, t2, .Llo_bad_range
    sub     t3, t2, s1                  /* max allowed payload_size */
    bgtu    s3, t3, .Llo_bad_range

    /* entry_addr in [USER_RAM_BASE, USER_STACK_TOP) and 2-byte aligned */
    bltu    s2, t1, .Llo_bad_entry
    bgeu    s2, t2, .Llo_bad_entry
    andi    t3, s2, 1
    bnez    t3, .Llo_bad_entry

    /* 5. Pre-flight IEEE 802.3 CRC-32 check before vacating User SRAM */
    mv      s5, s3                      /* remaining payload bytes */
    li      s6, -1                      /* crc = 0xFFFFFFFF */
.Llo_crc_loop:
    beqz    s5, .Llo_crc_done
    li      a2, DISK_SECTOR_SIZE
    bleu    a2, s5, 1f
    mv      a2, s5
1:
    la      a0, launch_file
    la      a1, launch_io_buf
    call    oafs_file_read
    blez    a0, .Llo_err_io
    sub     s5, s5, a0

    mv      a2, a0                      /* len */
    mv      a0, s6                      /* crc */
    la      a1, launch_io_buf
    call    dos_crc32_update
    mv      s6, a0
    j       .Llo_crc_loop

.Llo_crc_done:
    not     s6, s6
    bne     s6, s4, .Llo_bad_crc

    /* 6. Copy position-independent trampoline to VIDEO_SPRITE_PAT_BASE */
    la      t0, dos_tramp_start
    la      t1, dos_tramp_end
    li      t2, VIDEO_SPRITE_PAT_BASE
.Llo_copy_tramp:
    bgeu    t0, t1, .Llo_jump_tramp
    lw      t3, 0(t0)
    sw      t3, 0(t2)
    addi    t0, t0, 4
    addi    t2, t2, 4
    j       .Llo_copy_tramp

.Llo_jump_tramp:
    fence.i

    /* Pass metadata in a0-a4, switch sp into SPRITE_PAT, and vacate SRAM */
    mv      a0, s0                      /* head_lba */
    mv      a1, s1                      /* load_addr */
    mv      a2, s2                      /* entry_addr */
    mv      a3, s3                      /* payload_size */
    mv      a4, s4                      /* expected_crc32 */
    li      sp, DOS_TRAMP_STACK_TOP
    li      t0, VIDEO_SPRITE_PAT_BASE
    jr      t0                          /* point of no return */

.Llo_bad_ext:
    la      a0, str_lo_bad_ext
    call    dos_console_puts
    j       .Llo_ret

.Llo_is_dir:
    la      a0, str_lo_is_dir
    call    dos_console_puts
    j       .Llo_ret

.Llo_bad_magic:
    la      a0, str_lo_bad_magic
    call    dos_console_puts
    j       .Llo_ret

.Llo_bad_size:
    la      a0, str_lo_bad_size
    call    dos_console_puts
    j       .Llo_ret

.Llo_bad_range:
    la      a0, str_lo_bad_range
    call    dos_console_puts
    j       .Llo_ret

.Llo_bad_entry:
    la      a0, str_lo_bad_entry
    call    dos_console_puts
    j       .Llo_ret

.Llo_bad_crc:
    la      a0, str_lo_bad_crc
    call    dos_console_puts
    j       .Llo_ret

.Llo_err_io:
    li      a0, ERR_IO
.Llo_err:
    call    dos_print_err

.Llo_ret:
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
 * Internal: dos_exe_invoke(a0 = argc, a1 = argv_ptr, a2 = user_sp,
 *                          a3 = entry_addr) -> a0 = program exit code
 *   Saves DOS's callee-saved registers (`ra`, `s0`–`s11`) onto DOS's private
 *   OS stack, stashes OS `sp` in `dos_saved_os_sp`, switches to `user_sp`,
 *   calls `entry_addr(argc, argv)`, and restores DOS's OS stack & registers
 *   when the DOS executable returns via `ret`.
 * ============================================================================ */
dos_exe_invoke:
    addi    sp, sp, -64
    sw      ra, 60(sp)
    sw      s0, 56(sp)
    sw      s1, 52(sp)
    sw      s2, 48(sp)
    sw      s3, 44(sp)
    sw      s4, 40(sp)
    sw      s5, 36(sp)
    sw      s6, 32(sp)
    sw      s7, 28(sp)
    sw      s8, 24(sp)
    sw      s9, 20(sp)
    sw      s10, 16(sp)
    sw      s11, 12(sp)

    la      t0, dos_saved_os_sp
    sw      sp, 0(t0)

    mv      t1, a3                      /* entry_addr */
    mv      sp, a2                      /* 16-byte-aligned user stack below argv */
    jalr    ra, t1, 0                   /* call entry_addr(a0=argc, a1=argv) */

    /* Stash exit code in t0 and restore DOS's private OS stack */
    mv      t0, a0
    la      t1, dos_saved_os_sp
    lw      sp, 0(t1)

    lw      s11, 12(sp)
    lw      s10, 16(sp)
    lw      s9, 20(sp)
    lw      s8, 24(sp)
    lw      s7, 28(sp)
    lw      s6, 32(sp)
    lw      s5, 36(sp)
    lw      s4, 40(sp)
    lw      s3, 44(sp)
    lw      s2, 48(sp)
    lw      s1, 52(sp)
    lw      s0, 56(sp)
    lw      ra, 60(sp)
    addi    sp, sp, 64
    mv      a0, t0
    ret

/* ============================================================================
 * Public: dos_launch_exe(a0 = argc, a1 = has_slash)
 *   Resolves a DOS executable (explicit path if `has_slash != 0`, else
 *   fixed `PATH`: `CWD` -> `/bin` -> `/dos/bin`), validates its 32-byte
 *   executable header (magic `"OAEX"`) and CRC-32, builds the packed `argv`
 *   arena & pointer table below `USER_STACK_TOP`, invokes the program, and
 *   performs post-exit UI, response-mode, and disk re-sync cleanup.
 * ============================================================================ */
.global dos_launch_exe
.type   dos_launch_exe, @function
dos_launch_exe:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)                  /* argc */
    sw      s1, 36(sp)                  /* load_addr */
    sw      s2, 32(sp)                  /* entry_addr */
    sw      s3, 28(sp)                  /* payload_size */
    sw      s4, 24(sp)                  /* expected_crc32 / argv_table */
    sw      s5, 20(sp)                  /* has_slash / user_sp / exit_code */
    sw      s6, 16(sp)                  /* path candidate index / file_size */
    sw      s7, 12(sp)                  /* arena_base / dst_ptr */
    mv      s0, a0
    mv      s5, a1

    /* 1. Unmounted disks fail immediately without PATH probes */
    call    dos_disk_ensure_mounted
    bltz    a0, .Lx_ret

    /* 2. Resolve candidate path (explicit path vs CWD -> /bin -> /dos/bin) */
    bnez    s5, .Lx_explicit_path

    li      s6, 0                       /* 0 = CWD, 1 = /bin, 2 = /dos/bin */
.Lx_path_loop:
    beqz    s6, .Lx_try_cwd
    li      t0, 1
    beq     s6, t0, .Lx_try_bin
    la      s7, str_path_dos_bin
    j       .Lx_try_resolve
.Lx_try_cwd:
    la      s7, dos_cwd_buf
    j       .Lx_try_resolve
.Lx_try_bin:
    la      s7, str_path_bin

.Lx_try_resolve:
    li      a0, 0
    call    dos_argv_ptr                /* a0 = argv[0] */
    mv      a1, a0
    mv      a0, s7                      /* base_dir */
    la      a2, launch_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lx_next_cand

    la      a0, launch_path_buf
    la      a1, launch_file
    call    dos_fs_open_path
    beqz    a0, .Lx_found               /* first-match stops! (a1 = flags) */

    li      t0, OAFS_ERR_NOT_FOUND
    beq     a0, t0, .Lx_next_cand
    j       .Lx_err                     /* real I/O or corrupt error */

.Lx_next_cand:
    addi    s6, s6, 1
    li      t0, 3
    bltu    s6, t0, .Lx_path_loop

    /* Not found in CWD, /bin, or /dos/bin */
    la      a0, str_exe_unknown
    call    dos_console_puts
    li      a0, 0
    call    dos_argv_ptr
    call    dos_console_puts
    li      a0, 0x0A
    call    dos_console_putc
    j       .Lx_ret

.Lx_explicit_path:
    li      a0, 0
    call    dos_argv_ptr
    mv      a1, a0
    la      a0, dos_cwd_buf
    la      a2, launch_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lx_err

    la      a0, launch_path_buf
    la      a1, launch_file
    call    dos_fs_open_path
    bltz    a0, .Lx_err

    /* 3. Validate matched entry (reject directory, verify DOS executable header) */
.Lx_found:
    andi    t0, a1, OAFS_FLAG_DIR
    bnez    t0, .Lx_is_dir

    la      a0, launch_file
    call    oafs_file_stat
    bltz    a0, .Lx_err
    mv      s6, a1                      /* s6 = file_size */
    li      t0, DOS_EXE_HEADER_SIZE
    bleu    s6, t0, .Lx_bad_size

    la      a0, launch_file
    la      a1, launch_hdr_buf
    li      a2, DOS_EXE_HEADER_SIZE
    call    oafs_file_read
    li      t0, DOS_EXE_HEADER_SIZE
    bne     a0, t0, .Lx_bad_size

    la      t0, launch_hdr_buf
    lw      t1, DOS_EXE_HEADER_OFF_MAGIC(t0)
    li      t2, DOS_EXE_HEADER_MAGIC
    bne     t1, t2, .Lx_bad_magic

    lw      s1, DOS_EXE_HEADER_OFF_LOAD_ADDR(t0)
    lw      s2, DOS_EXE_HEADER_OFF_ENTRY_ADDR(t0)
    lw      s3, DOS_EXE_HEADER_OFF_PAYLOAD_SZ(t0)
    lw      s4, DOS_EXE_HEADER_OFF_CRC32(t0)

    /* payload_size > 0 and exact file_size == 32 + payload_size */
    beqz    s3, .Lx_bad_size
    addi    t1, s3, DOS_EXE_HEADER_SIZE
    bne     s6, t1, .Lx_bad_size

    /* [load_addr, load_addr + payload_size) ⊆ [DOS_EXE_RAM_BASE, USER_STACK_TOP) */
    li      t1, DOS_EXE_RAM_BASE
    bltu    s1, t1, .Lx_bad_range
    li      t2, USER_STACK_TOP
    bgeu    s1, t2, .Lx_bad_range
    sub     t3, t2, s1                  /* max allowed payload_size */
    bgtu    s3, t3, .Lx_bad_range

    /* entry_addr 2-byte aligned and within [load_addr, load_addr + payload_size) */
    bltu    s2, s1, .Lx_bad_entry
    add     t3, s1, s3                  /* load_end */
    bgeu    s2, t3, .Lx_bad_entry
    andi    t4, s2, 1
    bnez    t4, .Lx_bad_entry

    /* 4. Compute packed argv arena + NULL-terminated pointer table below USER_STACK_TOP */
    li      s6, 0                       /* i = 0 */
    li      s7, 0                       /* total_str_bytes */
.Lx_arg_len_loop:
    bgeu    s6, s0, .Lx_arg_layout
    mv      a0, s6
    call    dos_argv_ptr
    call    str_len
    addi    a0, a0, 1                   /* + NUL */
    add     s7, s7, a0
    addi    s6, s6, 1
    j       .Lx_arg_len_loop

.Lx_arg_layout:
    li      t0, USER_STACK_TOP
    sub     t0, t0, s7
    andi    s7, t0, -4                  /* s7 = arena_base (4-byte aligned) */

    addi    t1, s0, 1                   /* argc + 1 entries (NULL-terminated) */
    slli    t1, t1, 2                   /* (argc + 1) * 4 bytes */
    sub     t2, s7, t1                  /* t2 = argv_table */
    andi    s5, t2, -16                 /* s5 = 16-byte-aligned user_sp */

    /* Ensure loaded image does not overlap the argv block / user_sp */
    add     t3, s1, s3                  /* load_end = load_addr + payload_size */
    bgtu    t3, s5, .Lx_bad_range

    /* 5. Load payload directly into [load_addr, load_addr + payload_size) */
    mv      t4, s1                      /* dst_ptr */
    mv      t5, s3                      /* remaining */
    /* Save argv_table (t2) across oafs_file_read calls on stack */
    addi    sp, sp, -16
    sw      t2, 12(sp)                  /* argv_table */
    sw      t4, 8(sp)                   /* dst_ptr */
    sw      t5, 4(sp)                   /* remaining */

.Lx_load_loop:
    lw      t5, 4(sp)
    beqz    t5, .Lx_load_done
    la      a0, launch_file
    lw      a1, 8(sp)                   /* dst_ptr */
    mv      a2, t5                      /* remaining */
    call    oafs_file_read
    blez    a0, .Lx_load_io_err
    lw      t4, 8(sp)
    add     t4, t4, a0
    sw      t4, 8(sp)
    lw      t5, 4(sp)
    sub     t5, t5, a0
    sw      t5, 4(sp)
    j       .Lx_load_loop

.Lx_load_io_err:
    addi    sp, sp, 16
    li      a0, ERR_IO
    j       .Lx_err

.Lx_load_done:
    /* Verify IEEE 802.3 CRC-32 over [load_addr, load_addr + payload_size) */
    li      a0, -1
    mv      a1, s1
    mv      a2, s3
    call    dos_crc32_update
    not     a0, a0
    mv      t0, s4                      /* expected_crc32 */
    lw      s4, 12(sp)                  /* s4 = argv_table */
    addi    sp, sp, 16
    bne     a0, t0, .Lx_bad_crc

    /* Populate packed argv string arena & NULL-terminated pointer table */
    li      s6, 0                       /* i = 0 */
    /* s7 = arena_cursor */
.Lx_arg_copy_loop:
    bgeu    s6, s0, .Lx_arg_copy_done
    slli    t0, s6, 2
    add     t0, s4, t0
    sw      s7, 0(t0)                   /* argv[i] = arena_cursor */

    mv      a0, s6
    call    dos_argv_ptr                /* a0 = src */
1:
    lbu     t1, 0(a0)
    sb      t1, 0(s7)
    addi    a0, a0, 1
    addi    s7, s7, 1
    bnez    t1, 1b

    addi    s6, s6, 1
    j       .Lx_arg_copy_loop

.Lx_arg_copy_done:
    slli    t0, s0, 2
    add     t0, s4, t0
    sw      zero, 0(t0)                 /* argv[argc] = NULL */

    /* 6. Synchronize instruction fetch, enter busy prompt, and invoke */
    fence.i

    la      t0, dos_enter_enabled
    sw      zero, 0(t0)

    /* Default busy spinner label = basename(argv[0]) */
    lw      t0, 0(s4)                   /* argv[0] */
    mv      a0, t0
    li      t2, PATH_SEP
.Lx_base_scan:
    lbu     t1, 0(t0)
    beqz    t1, .Lx_base_done
    bne     t1, t2, 1f
    addi    a0, t0, 1
1:
    addi    t0, t0, 1
    j       .Lx_base_scan
.Lx_base_done:
    call    dos_busy_enter

    mv      a0, s0                      /* argc */
    mv      a1, s4                      /* argv */
    mv      a2, s5                      /* user_sp */
    mv      a3, s2                      /* entry_addr */
    call    dos_exe_invoke
    mv      s5, a0                      /* s5 = program exit code */

    /* 7. Automatic post-exit cleanup & disk re-sync (docs/DOS.md §4.2 & §7.3) */
    li      t0, 1
    la      t1, dos_enter_enabled
    sw      t0, 0(t1)

    li      a0, 0
    li      a1, 0
    call    dos_set_response_enabled

    call    dos_busy_exit

    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    bnez    t0, 1f
    li      a0, 1
    call    dos_set_gui_enabled
1:
    call    dos_disk_resync_after_exe

    /* Print non-zero exit status if a0 != 0 */
    beqz    s5, .Lx_ret
    la      a0, str_exe_exit_nz
    call    dos_console_puts
    bgez    s5, .Lx_print_pos
    li      a0, '-'
    call    dos_console_putc
    neg     s5, s5
.Lx_print_pos:
    mv      a0, s5
    call    dos_print_u32
    li      a0, 0x0A
    call    dos_console_putc
    j       .Lx_ret

.Lx_is_dir:
    la      a0, str_exe_is_dir
    call    dos_console_puts
    j       .Lx_ret

.Lx_bad_magic:
    la      a0, str_exe_bad_magic
    call    dos_console_puts
    j       .Lx_ret

.Lx_bad_size:
    la      a0, str_exe_bad_size
    call    dos_console_puts
    j       .Lx_ret

.Lx_bad_range:
    la      a0, str_exe_bad_range
    call    dos_console_puts
    j       .Lx_ret

.Lx_bad_entry:
    la      a0, str_exe_bad_entry
    call    dos_console_puts
    j       .Lx_ret

.Lx_bad_crc:
    la      a0, str_exe_bad_crc
    call    dos_console_puts
    j       .Lx_ret

.Lx_err:
    call    dos_print_err

.Lx_ret:
    lw      s7, 12(sp)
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
 * Position-Independent VRAM Loader Trampoline (copied to 0x2007_E440)
 * ============================================================================
 * STRICT POSITION-INDEPENDENCE RULE:
 *   Every branch, call, and `la` inside [dos_tramp_start, dos_tramp_end) MUST
 *   target symbols defined inside this block only (pure PC-relative).
 *
 * Entry ABI:
 *   a0 = head_lba
 *   a1 = load_addr
 *   a2 = entry_addr
 *   a3 = payload_size
 *   a4 = expected_crc32
 *   sp = 0x2008_0000
 * ============================================================================ */
.section .text.trampoline, "ax"
.balign 4
dos_tramp_start:
    mv      s0, a0                      /* s0 = cur_lba */
    mv      s1, a1                      /* s1 = load_addr */
    mv      s2, a2                      /* s2 = entry_addr */
    mv      s3, a3                      /* s3 = payload_size */
    mv      s4, a4                      /* s4 = expected_crc32 */
    mv      s5, a1                      /* s5 = dst_ptr */
    mv      s6, a3                      /* s6 = remaining */
    li      s7, BOOT_HEADER_SIZE        /* s7 = skip (32 on block 0, 0 after) */

    /* Blank display layers during load so user sees clean black screen */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_LATCH_OAM_BIT | VIDEO_CTRL_DISABLE_BITMAP_BIT | VIDEO_CTRL_DISABLE_SPRITES_BEHIND_BIT | VIDEO_CTRL_DISABLE_TEXT_BIT | VIDEO_CTRL_DISABLE_SPRITES_FRONT_BIT
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    /* Walk OasisFS block chain directly into User SRAM */
.Ltr_chain_loop:
    beqz    s6, .Ltr_verify_crc
    beqz    s0, .Ltr_err_chain

    mv      a0, s0
    li      a1, DOS_TRAMP_SECTOR_BUF
    li      a7, BIOS_DISK_READ
    ecall
    bltz    a0, .Ltr_err_sd

    li      t0, DOS_TRAMP_SECTOR_BUF
    lw      t1, OAFS_BLK_OFF_NEXT_LBA(t0)
    lw      t2, OAFS_BLK_OFF_BYTES_USED(t0)
    bltu    t2, s7, .Ltr_err_chain
    sub     t2, t2, s7                  /* avail = bytes_used - skip */
    bleu    t2, s6, 1f
    mv      t2, s6                      /* to_copy = min(avail, remaining) */
1:
    addi    t3, t0, OAFS_BLK_OFF_DATA
    add     t3, t3, s7                  /* src = buf + 16 + skip */
    mv      t4, s5                      /* dst */
    mv      t5, t2                      /* count */
2:
    beqz    t5, 3f
    lbu     t6, 0(t3)
    sb      t6, 0(t4)
    addi    t3, t3, 1
    addi    t4, t4, 1
    addi    t5, t5, -1
    j       2b
3:
    add     s5, s5, t2                  /* dst_ptr += to_copy */
    sub     s6, s6, t2                  /* remaining -= to_copy */
    mv      s0, t1                      /* cur_lba = next_lba */
    li      s7, 0                       /* skip = 0 for all subsequent blocks */
    j       .Ltr_chain_loop

    /* Verify IEEE 802.3 CRC-32 over [s1, s1 + s3) */
.Ltr_verify_crc:
    li      t0, -1
    li      t2, DOS_CRC32_POLY
    mv      t5, s1
    mv      t6, s3
    beqz    t6, 6f
4:
    lbu     t1, 0(t5)
    xor     t0, t0, t1
    li      t3, 8
5:
    andi    t4, t0, 1
    srli    t0, t0, 1
    neg     t4, t4
    and     t4, t4, t2
    xor     t0, t0, t4
    addi    t3, t3, -1
    bnez    t3, 5b

    addi    t5, t5, 1
    addi    t6, t6, -1
    bnez    t6, 4b
6:
    not     t0, t0
    bne     t0, s4, .Ltr_err_crc

    /* Clean Peripheral & Video Handoff (ProgrammersReference.md §3.3) */
    li      a0, AUDIO_FREQ_OFF
    li      a7, BIOS_AUDIO_TONE
    ecall

    li      a0, LED_RED
    li      a1, 0
    li      a7, BIOS_LED_WRITE
    ecall
    li      a0, LED_GREEN
    li      a1, 0
    li      a7, BIOS_LED_WRITE
    ecall
    li      a0, LED_BLUE
    li      a1, 0
    li      a7, BIOS_LED_WRITE
    ecall

    li      a0, 0
    li      a7, BIOS_SYS_SET_OS_ECALL_HANDLER
    ecall

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall
    li      a0, 320
    li      a1, 240
    li      a7, BIOS_MOUSE_SET_POS
    ecall
    li      a0, 500
    li      a1, 50
    li      a7, BIOS_KEYBOARD_SET_REPEAT
    ecall

    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall
    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall
    li      a7, BIOS_TEXT_CLEAR
    ecall

    /* Zero FRAMEBUF (38,400 B) */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
7:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 7b

    /* Zero VIDEO_CTRL and SPRITE_OAM (0x2007E380..0x2007E43F) */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_SPRITE_PAT_BASE
8:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 8b

    /* Restore default VIDEO_CTRL (LATCH_OAM = 1, all 4 layers enabled) */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_LATCH_OAM_BIT
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    /* Reload default CP437 8x8 font */
    li      a7, BIOS_VIDEO_RESET_FONT
    ecall

    /* Synchronize instruction fetch, set User SRAM stack, and jump */
    fence.i
    li      sp, USER_STACK_TOP
    jr      s2

    /* Trampoline fatal error handler (User SRAM already overwritten) */
.Ltr_err_sd:
    la      a0, str_tr_sd
    j       .Ltr_fatal
.Ltr_err_chain:
    la      a0, str_tr_chain
    j       .Ltr_fatal
.Ltr_err_crc:
    la      a0, str_tr_crc

.Ltr_fatal:
    mv      s0, a0

    li      a0, LED_RED
    li      a1, 1
    li      a7, BIOS_LED_WRITE
    ecall

    /* Re-enable display layers so error text is visible */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_LATCH_OAM_BIT
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall
    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
9:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 9b

    mv      a0, s0
    li      a7, BIOS_TEXT_PUTS
    ecall
    la      a0, str_tr_reboot
    li      a7, BIOS_TEXT_PUTS
    ecall

    mv      t0, s0
10:
    lbu     a0, 0(t0)
    beqz    a0, 11f
    li      a7, BIOS_SERIAL_WRITE
    ecall
    addi    t0, t0, 1
    j       10b
11:
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
12:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, 12b

    li      a7, BIOS_SYS_REBOOT
    ecall
13:
    j       13b

str_tr_sd:          .asciz "\r\nOasis32 DOS ERROR: Disk read failed while loading .boot image.\r\n"
str_tr_chain:       .asciz "\r\nOasis32 DOS ERROR: Corrupt OasisFS chain while loading .boot image.\r\n"
str_tr_crc:         .asciz "\r\nOasis32 DOS ERROR: CRC-32 mismatch while loading .boot image.\r\n"
str_tr_reboot:      .asciz "\nPress any key to reboot...\n"

.balign 4
dos_tramp_end:

/* ============================================================================
 * Read-Only Strings & BSS Scratch (for pre-flight validation)
 * ============================================================================ */
.section .rodata
str_boot_ext:       .asciz ".boot"
str_lo_bad_ext:     .asciz "Boot image must have a '.boot' extension.\n"
str_lo_is_dir:      .asciz "Cannot boot a directory.\n"
str_lo_bad_magic:   .asciz "Invalid boot image (bad magic header).\n"
str_lo_bad_size:    .asciz "Invalid boot image (size mismatch).\n"
str_lo_bad_range:   .asciz "Invalid boot image (load range outside User SRAM).\n"
str_lo_bad_entry:   .asciz "Invalid boot image (invalid entry address).\n"
str_lo_bad_crc:     .asciz "Invalid boot image (CRC-32 mismatch).\n"

str_path_bin:       .asciz "/bin"
str_path_dos_bin:   .asciz "/dos/bin"
str_exe_unknown:    .asciz "Unknown command: "
str_exe_is_dir:     .asciz "Cannot execute a directory.\n"
str_exe_bad_magic:  .asciz "Invalid executable (bad magic header).\n"
str_exe_bad_size:   .asciz "Invalid executable (size mismatch).\n"
str_exe_bad_range:  .asciz "Invalid executable (load range outside executable RAM).\n"
str_exe_bad_entry:  .asciz "Invalid executable (invalid entry address).\n"
str_exe_bad_crc:    .asciz "Invalid executable (CRC-32 mismatch).\n"
str_exe_exit_nz:    .asciz "Exited with non-zero error status "

.section .bss
.balign 4
dos_saved_os_sp:
    .word   0
.balign 4
launch_path_buf:
    .space  PATH_BUF_SIZE
.balign 4
launch_file:
    .space  OAFS_FILE_SIZE
.balign 4
launch_hdr_buf:
    .space  BOOT_HEADER_SIZE
.balign 4
launch_io_buf:
    .space  DISK_SECTOR_SIZE
