/*
 * ============================================================================
 * Oasis32 DOS — Resident OS Syscall Dispatcher (`a7 >= 0x0100`)
 * ============================================================================
 * Registered with the BIOS via `BIOS_SYS_SET_OS_ECALL_HANDLER` at startup.
 * Runs directly on the caller's stack as a standard ILP32 function
 * (`docs/ProgrammersReference.md §4.4`), preserving `s0`–`s11`, `gp`, `tp`,
 * and `sp` across every syscall.
 *
 * Implements the §6 OS syscall interface (`lib/dos/include/dos_abi.h`):
 *   0x0100  DOS_SYS_YIELD
 *   0x0101  DOS_SYS_VERSION
 *   0x0110  DOS_CONSOLE_PUTS
 *   0x0111  DOS_SET_GUI_ENABLED
 *   0x0112  DOS_CONSOLE_CLEAR
 *   0x0113  DOS_UI_SET_BUSY_PROMPT
 *   0x0114  DOS_GET_GUI_ENABLED
 *   0x0120  DOS_RESPONSE_SET_ENABLED
 *   0x0121  DOS_RESPONSE_READ
 *   0x0122  DOS_RESPONSE_TRY_READ
 *   0x0130  DOS_GET_CWD
 *   0x0131  DOS_SET_CWD
 *
 * Reference: docs/DOS.md §6 & §7.3
 * ============================================================================
 */

#include "dos_defs.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

#define PUBLIC_RAM_END              (VIDEO_RAM_BASE + VIDEO_RAM_SIZE)

.section .text

/* ============================================================================
 * Internal: dos_validate_ro_cstr(a0 = ptr) -> a0 = 1 if valid, 0 if invalid
 *   Verifies `ptr` lies within Public RAM `[USER_RAM_BASE, PUBLIC_RAM_END)`
 *   and is NUL-terminated before `PUBLIC_RAM_END`. Leaf function.
 * ============================================================================ */
dos_validate_ro_cstr:
    li      t0, USER_RAM_BASE
    bltu    a0, t0, .Lvro_bad
    li      t1, PUBLIC_RAM_END
    bgeu    a0, t1, .Lvro_bad

    mv      t2, a0
.Lvro_scan:
    bgeu    t2, t1, .Lvro_bad
    lbu     t3, 0(t2)
    beqz    t3, .Lvro_ok
    addi    t2, t2, 1
    j       .Lvro_scan

.Lvro_ok:
    li      a0, 1
    ret
.Lvro_bad:
    li      a0, 0
    ret

/* ============================================================================
 * Internal: dos_validate_exe_buf(a0 = ptr, a1 = size) -> a0 = 1 if valid
 *   Verifies `size > 0` and `[ptr, ptr + size) ⊆ [DOS_EXE_RAM_BASE, USER_STACK_TOP)`
 *   with no unsigned wrap-around so a buggy DOS executable cannot ask DOS to
 *   overwrite its own resident 64 KB window. Leaf function.
 * ============================================================================ */
dos_validate_exe_buf:
    beqz    a1, .Lvob_bad
    li      t0, DOS_EXE_RAM_BASE
    bltu    a0, t0, .Lvob_bad
    li      t1, USER_STACK_TOP
    bgeu    a0, t1, .Lvob_bad
    sub     t2, t1, a0                  /* max_size = USER_STACK_TOP - ptr */
    bgtu    a1, t2, .Lvob_bad
    li      a0, 1
    ret
.Lvob_bad:
    li      a0, 0
    ret

/* ============================================================================
 * Public: dos_ecall_handler(a7 = service_id, a0..a5 = args) -> a0 = result
 *   Top-level OS ecall dispatcher invoked by BIOS when `a7 >= 0x0100`.
 * ============================================================================ */
.global dos_ecall_handler
.type   dos_ecall_handler, @function
dos_ecall_handler:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)

    li      t0, DOS_SYS_YIELD
    beq     a7, t0, .Lsc_yield
    li      t0, DOS_SYS_VERSION
    beq     a7, t0, .Lsc_sys_version
    li      t0, DOS_CONSOLE_PUTS
    beq     a7, t0, .Lsc_console_puts
    li      t0, DOS_SET_GUI_ENABLED
    beq     a7, t0, .Lsc_set_gui
    li      t0, DOS_CONSOLE_CLEAR
    beq     a7, t0, .Lsc_console_clear
    li      t0, DOS_UI_SET_BUSY_PROMPT
    beq     a7, t0, .Lsc_set_busy_prompt
    li      t0, DOS_GET_GUI_ENABLED
    beq     a7, t0, .Lsc_get_gui
    li      t0, DOS_RESPONSE_SET_ENABLED
    beq     a7, t0, .Lsc_resp_set
    li      t0, DOS_RESPONSE_READ
    beq     a7, t0, .Lsc_resp_read
    li      t0, DOS_RESPONSE_TRY_READ
    beq     a7, t0, .Lsc_resp_try_read
    li      t0, DOS_GET_CWD
    beq     a7, t0, .Lsc_get_cwd
    li      t0, DOS_SET_CWD
    beq     a7, t0, .Lsc_set_cwd

    li      a0, ERR_UNSUPPORTED
    j       .Lsc_ret

/* --- 0x0100: DOS_SYS_YIELD() -> ERR_OK --- */
.Lsc_yield:
    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lsc_ok
    li      a0, 0
    call    dos_poll_ui
    call    dos_disk_check_removal_nonblocking
    j       .Lsc_ok

/* --- 0x0101: DOS_SYS_VERSION() -> (major<<16)|(minor<<8)|patch --- */
.Lsc_sys_version:
    li      a0, DOS_VERSION_PACKED
    j       .Lsc_ret

/* --- 0x0110: DOS_CONSOLE_PUTS(a0 = cstr_ptr) -> ERR_OK / ERR_INVALID_ARG --- */
.Lsc_console_puts:
    mv      s0, a0
    call    dos_validate_ro_cstr
    beqz    a0, .Lsc_invalid

    mv      a0, s0
    call    dos_console_puts

    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lsc_ok
    li      a0, 0
    call    dos_poll_ui
    call    dos_disk_check_removal_nonblocking
    j       .Lsc_ok

/* --- 0x0111: DOS_SET_GUI_ENABLED(a0 = enabled) -> ERR_OK --- */
.Lsc_set_gui:
    call    dos_set_gui_enabled
    j       .Lsc_ret

/* --- 0x0112: DOS_CONSOLE_CLEAR() -> ERR_OK --- */
.Lsc_console_clear:
    call    dos_console_init
    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, .Lsc_ok
    call    dos_console_render
    j       .Lsc_ok

/* --- 0x0113: DOS_UI_SET_BUSY_PROMPT(a0 = label_cstr|0) -> ERR_OK / < 0 --- */
.Lsc_set_busy_prompt:
    mv      s0, a0
    beqz    s0, .Lsc_sbp_go
    call    dos_validate_ro_cstr
    beqz    a0, .Lsc_invalid
.Lsc_sbp_go:
    mv      a0, s0
    call    dos_busy_set_label
    j       .Lsc_ret

/* --- 0x0114: DOS_GET_GUI_ENABLED() -> 0|1 --- */
.Lsc_get_gui:
    la      t0, dos_ui_enabled
    lw      a0, 0(t0)
    snez    a0, a0
    j       .Lsc_ret

/* --- 0x0120: DOS_RESPONSE_SET_ENABLED(a0 = enabled, a1 = prompt_cstr|0) --- */
.Lsc_resp_set:
    mv      s0, a0
    mv      s1, a1
    beqz    s0, .Lsc_resp_set_go
    beqz    s1, .Lsc_resp_set_go
    mv      a0, s1
    call    dos_validate_ro_cstr
    beqz    a0, .Lsc_invalid
.Lsc_resp_set_go:
    mv      a0, s0
    mv      a1, s1
    call    dos_set_response_enabled
    j       .Lsc_ret

/* --- 0x0121: DOS_RESPONSE_READ(a0 = dst_buf, a1 = dst_size) -> len / < 0 --- */
.Lsc_resp_read:
    mv      s0, a0
    mv      s1, a1
    call    dos_validate_exe_buf
    beqz    a0, .Lsc_invalid

.Lsc_rr_loop:
    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, 1f
    call    dos_disk_check_removal_nonblocking
1:
    mv      a0, s0
    mv      a1, s1
    call    dos_try_read_response
    li      t0, ERR_EMPTY
    bne     a0, t0, .Lsc_ret
    li      a7, BIOS_VIDEO_WAIT_VSYNC
    ecall
    j       .Lsc_rr_loop

/* --- 0x0122: DOS_RESPONSE_TRY_READ(a0 = dst_buf, a1 = dst_size) -> len / < 0 --- */
.Lsc_resp_try_read:
    mv      s0, a0
    mv      s1, a1
    call    dos_validate_exe_buf
    beqz    a0, .Lsc_invalid

    la      t0, dos_ui_enabled
    lw      t0, 0(t0)
    beqz    t0, 1f
    call    dos_disk_check_removal_nonblocking
1:
    mv      a0, s0
    mv      a1, s1
    call    dos_try_read_response
    j       .Lsc_ret

/* --- 0x0130: DOS_GET_CWD(a0 = dst_buf, a1 = dst_size) -> len / < 0 --- */
.Lsc_get_cwd:
    mv      s0, a0
    mv      s1, a1
    call    dos_validate_exe_buf
    beqz    a0, .Lsc_invalid

    call    dos_disk_check_removal_nonblocking
    la      t0, dos_disk_state
    lw      t0, 0(t0)
    li      t1, DOS_DISK_MOUNTED
    bne     t0, t1, .Lsc_no_dev

    la      a0, dos_cwd_buf
    call    str_len
    addi    t0, a0, 1
    bltu    s1, t0, .Lsc_invalid

    mv      a0, s0
    la      a1, dos_cwd_buf
    mv      a2, s1
    call    str_copy
    j       .Lsc_ret

/* --- 0x0131: DOS_SET_CWD(a0 = path_cstr) -> ERR_OK / < 0 --- */
.Lsc_set_cwd:
    mv      s0, a0
    call    dos_validate_ro_cstr
    beqz    a0, .Lsc_invalid

    call    dos_disk_check_removal_nonblocking
    la      t0, dos_disk_state
    lw      t0, 0(t0)
    li      t1, DOS_DISK_MOUNTED
    bne     t0, t1, .Lsc_no_dev

    /* Resolve path relative to current CWD */
    la      a0, dos_cwd_buf
    mv      a1, s0
    la      a2, dos_sc_path_buf
    li      a3, PATH_BUF_SIZE
    call    path_resolve
    bltz    a0, .Lsc_ret

    /* Refresh OAFS superblock/cache without calling BIOS_DISK_INIT */
    la      a0, dos_oafs_disk
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    bltz    a0, .Lsc_ret

    /* Verify target exists and is a directory */
    la      a0, dos_sc_path_buf
    la      a1, dos_sc_file
    call    dos_fs_open_path
    bltz    a0, .Lsc_ret
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lsc_invalid

    la      a0, dos_cwd_buf
    la      a1, dos_sc_path_buf
    li      a2, PATH_BUF_SIZE
    call    str_copy
    call    dos_ui_render_sep
    j       .Lsc_ok

.Lsc_no_dev:
    li      a0, ERR_NO_DEVICE
    j       .Lsc_ret

.Lsc_invalid:
    li      a0, ERR_INVALID_ARG
    j       .Lsc_ret

.Lsc_ok:
    li      a0, ERR_OK

.Lsc_ret:
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Syscall Scratch Buffers (`.bss`)
 * ============================================================================ */
.section .bss
.balign 4
dos_sc_path_buf:
    .space  PATH_BUF_SIZE
.balign 4
dos_sc_file:
    .space  OAFS_FILE_SIZE
