/*
 * ============================================================================
 * Oasis32 DOS — Disk Lifecycle, Hot-Swap Polling & Path Traversal
 * ============================================================================
 * Owns the resident `oafs_disk` context (`1,040` B), current working directory
 * string (`dos_cwd_buf`, `256` B), 4-state disk machine (`docs/DOS.md §7.2`),
 * 60 Hz shell hot-swap polling (`dos_disk_poll`), and single-pass `OasisFS`
 * path-traversal helpers (`dos_fs_walk_to_parent`, `dos_fs_open_path`).
 *
 * Reference: docs/DOS.md §7, docs/Paths.md §6, docs/Filesystem.md §9
 * ============================================================================
 */

#include "dos_defs.h"
#include "oafs.h"
#include "path.h"
#include "strings.h"

.section .text

/* ============================================================================
 * Internal: dos_cwd_reset_root()
 *   Sets `dos_cwd_buf` to "/". Leaf function.
 * ============================================================================ */
.global dos_cwd_reset_root
.type   dos_cwd_reset_root, @function
dos_cwd_reset_root:
    la      t0, dos_cwd_buf
    li      t1, PATH_SEP
    sb      t1, 0(t0)
    sb      zero, 1(t0)
    ret

/* ============================================================================
 * Public: dos_disk_set_state(a0 = new_state)
 *   Updates `dos_disk_state`, points `dos_sep_cwd_ptr` at the appropriate
 *   status indicator or live CWD string, and redraws row 57.
 * ============================================================================ */
.global dos_disk_set_state
.type   dos_disk_set_state, @function
dos_disk_set_state:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, dos_disk_state
    sw      a0, 0(t0)

    li      t1, DOS_DISK_MOUNTED
    beq     a0, t1, .Ldss_mounted
    li      t1, DOS_DISK_UNFORMATTED
    beq     a0, t1, .Ldss_unfmt
    li      t1, DOS_DISK_ERROR
    beq     a0, t1, .Ldss_err
    li      t1, DOS_DISK_UNMOUNTED
    beq     a0, t1, .Ldss_unmounted

    la      t2, str_disk_none
    j       .Ldss_apply
.Ldss_mounted:
    la      t2, dos_cwd_buf
    j       .Ldss_apply
.Ldss_unfmt:
    la      t2, str_disk_unfmt
    j       .Ldss_apply
.Ldss_err:
    la      t2, str_disk_err
    j       .Ldss_apply
.Ldss_unmounted:
    la      t2, str_disk_unmounted

.Ldss_apply:
    la      t0, dos_sep_cwd_ptr
    sw      t2, 0(t0)
    call    dos_ui_render_sep

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_disk_mount_now() -> a0 = ERR_OK or < 0
 *   Probes BIOS SD status, initializes card if needed, opens `OasisFS` at
 *   `DOS_USER_FS_SUPER_LBA` (65536) into `dos_oafs_disk`, resets CWD to "/",
 *   and updates state/UI.
 * ============================================================================ */
.global dos_disk_mount_now
.type   dos_disk_mount_now, @function
dos_disk_mount_now:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    call    dos_cwd_reset_root

    li      a7, BIOS_DISK_STATUS
    ecall
    andi    t0, a0, DISK_STATUS_PRESENT
    bnez    t0, .Ldmn_present

    li      a0, DOS_DISK_NONE
    call    dos_disk_set_state
    li      a0, ERR_NO_DEVICE
    j       .Ldmn_ret

.Ldmn_present:
    andi    t0, a0, DISK_STATUS_READY
    bnez    t0, .Ldmn_open

    li      a7, BIOS_DISK_INIT
    ecall
    bgez    a0, .Ldmn_open
    mv      s0, a0
    li      a0, DOS_DISK_ERROR
    call    dos_disk_set_state
    mv      a0, s0
    j       .Ldmn_ret

.Ldmn_open:
    la      a0, dos_oafs_disk
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    mv      s0, a0
    beqz    s0, .Ldmn_ok

    li      t0, OAFS_ERR_NOT_OAFS
    beq     s0, t0, .Ldmn_unfmt

    li      a0, DOS_DISK_ERROR
    call    dos_disk_set_state
    mv      a0, s0
    j       .Ldmn_ret

.Ldmn_unfmt:
    li      a0, DOS_DISK_UNFORMATTED
    call    dos_disk_set_state
    mv      a0, s0
    j       .Ldmn_ret

.Ldmn_ok:
    li      a0, DOS_DISK_MOUNTED
    call    dos_disk_set_state
    call    dos_cmdq_clear              /* drop any stale /sys/cmdqueue on mount */
    li      a0, ERR_OK

.Ldmn_ret:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_disk_init()
 *   Initial mount pass at DOS startup.
 * ============================================================================ */
.global dos_disk_init
.type   dos_disk_init, @function
dos_disk_init:
    j       dos_disk_mount_now

/* ============================================================================
 * Public: dos_disk_poll()
 *   Called from the 60 Hz shell idle loop (NEVER from dos_yield while an
 *   DOS executable is running). Detects card removal/insertion/swap via the
 *   non-blocking BIOS_DISK_STATUS hardware removal latch.
 * ============================================================================ */
.global dos_disk_poll
.type   dos_disk_poll, @function
dos_disk_poll:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      a7, BIOS_DISK_STATUS
    ecall
    andi    t0, a0, DISK_STATUS_PRESENT
    andi    t1, a0, DISK_STATUS_READY

    la      t2, dos_disk_state
    lw      t3, 0(t2)

    /* Card absent */
    bnez    t0, .Ldp_present
    li      t4, DOS_DISK_NONE
    beq     t3, t4, .Ldp_done
    call    dos_cwd_reset_root
    li      a0, DOS_DISK_NONE
    call    dos_disk_set_state
    j       .Ldp_done

.Ldp_present:
    /* Card present: if NONE or UNMOUNTED -> auto-mount */
    li      t4, DOS_DISK_NONE
    beq     t3, t4, .Ldp_mount
    li      t4, DOS_DISK_UNMOUNTED
    beq     t3, t4, .Ldp_mount

    /* If ERROR -> don't spam-retry every frame while bad card stays seated */
    li      t4, DOS_DISK_ERROR
    beq     t3, t4, .Ldp_done

    /* MOUNTED or UNFORMATTED: if READY cleared -> card was swapped! */
    beqz    t1, .Ldp_mount
    j       .Ldp_done

.Ldp_mount:
    call    dos_disk_mount_now

.Ldp_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_disk_check_removal_nonblocking()
 *   Safe for use inside OS syscalls while a DOS executable is running
 *   (`docs/DOS.md §7.3`): queries non-blocking `BIOS_DISK_STATUS` (NEVER calls
 *   `BIOS_DISK_INIT`). If `DISK_STATUS_READY == 0`, marks DOS unmounted/none,
 *   resets CWD to "/", and refreshes the separator bar when UI is enabled.
 * ============================================================================ */
.global dos_disk_check_removal_nonblocking
.type   dos_disk_check_removal_nonblocking, @function
dos_disk_check_removal_nonblocking:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      a7, BIOS_DISK_STATUS
    ecall
    andi    t0, a0, DISK_STATUS_PRESENT
    andi    t1, a0, DISK_STATUS_READY

    la      t2, dos_disk_state
    lw      t3, 0(t2)

    /* Card absent -> DOS_DISK_NONE */
    bnez    t0, .Ldcr_present
    li      t4, DOS_DISK_NONE
    beq     t3, t4, .Ldcr_done
    call    dos_cwd_reset_root
    li      a0, DOS_DISK_NONE
    call    dos_disk_set_state
    j       .Ldcr_done

.Ldcr_present:
    /* Card present but READY cleared -> DOS_DISK_UNMOUNTED (do not init) */
    bnez    t1, .Ldcr_done
    li      t4, DOS_DISK_UNMOUNTED
    beq     t3, t4, .Ldcr_done
    call    dos_cwd_reset_root
    li      a0, DOS_DISK_UNMOUNTED
    call    dos_disk_set_state

.Ldcr_done:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_disk_resync_after_exe()
 *   Called unconditionally when a DOS executable returns:
 *   re-syncs disk state even if `DISK_STATUS_READY` stayed 1 (since an
 *   unsandboxed DOS executable may have mutated the volume or deleted CWD),
 *   verifies the saved CWD still exists as a directory (falling back to "/"),
 *   and redraws the separator bar.
 * ============================================================================ */
.global dos_disk_resync_after_exe
.type   dos_disk_resync_after_exe, @function
dos_disk_resync_after_exe:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)                   /* was_mounted */

    /* Remember whether DOS was mounted & save CWD string */
    la      t0, dos_disk_state
    lw      t0, 0(t0)
    li      t1, DOS_DISK_MOUNTED
    seqz    s0, zero
    beq     t0, t1, 1f
    li      s0, 0
1:
    la      a0, dos_resync_cwd_buf
    la      a1, dos_cwd_buf
    li      a2, PATH_BUF_SIZE
    call    str_copy

    /* Check BIOS_DISK_STATUS */
    li      a7, BIOS_DISK_STATUS
    ecall
    andi    t0, a0, DISK_STATUS_PRESENT
    bnez    t0, .Ldr_present

    call    dos_cwd_reset_root
    li      a0, DOS_DISK_NONE
    call    dos_disk_set_state
    j       .Ldr_done

.Ldr_present:
    andi    t0, a0, DISK_STATUS_READY
    bnez    t0, .Ldr_open

    /* Card was removed/re-inserted while DOS exe ran -> drop saved CWD & init */
    li      s0, 0
    li      a7, BIOS_DISK_INIT
    ecall
    bgez    a0, .Ldr_open
    call    dos_cwd_reset_root
    li      a0, DOS_DISK_ERROR
    call    dos_disk_set_state
    j       .Ldr_done

.Ldr_open:
    la      a0, dos_oafs_disk
    li      a1, DOS_USER_FS_SUPER_LBA
    call    oafs_disk_open
    beqz    a0, .Ldr_verify_cwd

    call    dos_cwd_reset_root
    li      t0, OAFS_ERR_NOT_OAFS
    beq     a0, t0, .Ldr_unfmt
    li      a0, DOS_DISK_ERROR
    call    dos_disk_set_state
    j       .Ldr_done

.Ldr_unfmt:
    li      a0, DOS_DISK_UNFORMATTED
    call    dos_disk_set_state
    j       .Ldr_done

.Ldr_verify_cwd:
    beqz    s0, .Ldr_reset_cwd
    la      a0, dos_resync_cwd_buf
    la      a1, dos_fs_tmp_file
    call    dos_fs_open_path
    bltz    a0, .Ldr_reset_cwd
    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Ldr_reset_cwd

    /* Saved CWD still exists as a directory: restore it */
    la      a0, dos_cwd_buf
    la      a1, dos_resync_cwd_buf
    li      a2, PATH_BUF_SIZE
    call    str_copy
    j       .Ldr_mounted

.Ldr_reset_cwd:
    call    dos_cwd_reset_root

.Ldr_mounted:
    li      a0, DOS_DISK_MOUNTED
    call    dos_disk_set_state

.Ldr_done:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_disk_ensure_mounted() -> a0 = ERR_OK or < 0 (prints message)
 *   Refreshes disk state and verifies an OasisFS volume is mounted.
 * ============================================================================ */
.global dos_disk_ensure_mounted
.type   dos_disk_ensure_mounted, @function
dos_disk_ensure_mounted:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    call    dos_disk_poll

    la      t0, dos_disk_state
    lw      t1, 0(t0)
    li      t2, DOS_DISK_MOUNTED
    beq     t1, t2, .Ldem_ok

    /* If previously in ERROR, allow one explicit retry on user command */
    li      t2, DOS_DISK_ERROR
    bne     t1, t2, .Ldem_report
    call    dos_disk_mount_now
    la      t0, dos_disk_state
    lw      t1, 0(t0)
    li      t2, DOS_DISK_MOUNTED
    beq     t1, t2, .Ldem_ok

.Ldem_report:
    li      t2, DOS_DISK_NONE
    beq     t1, t2, .Ldem_no_disk
    li      t2, DOS_DISK_UNFORMATTED
    beq     t1, t2, .Ldem_unfmt

    la      a0, str_msg_disk_err
    call    dos_console_puts
    li      a0, ERR_IO
    j       .Ldem_ret

.Ldem_no_disk:
    la      a0, str_msg_no_disk
    call    dos_console_puts
    li      a0, ERR_NO_DEVICE
    j       .Ldem_ret

.Ldem_unfmt:
    la      a0, str_msg_unfmt
    call    dos_console_puts
    li      a0, OAFS_ERR_NOT_OAFS
    j       .Ldem_ret

.Ldem_ok:
    li      a0, ERR_OK

.Ldem_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret

/* ============================================================================
 * Public: dos_fs_walk_to_parent(a0 = abs_path, a1 = out_parent_dir,
 *                               a2 = out_leaf_48) -> a0 = ERR_OK or < 0
 *   Single-pass traversal of a normalized absolute path (`docs/Paths.md §6`):
 *   opens root and descends all intermediate directories so `out_parent_dir`
 *   is positioned on the parent directory and `out_leaf_48` holds the final
 *   component name. Rejects "/" with `ERR_INVALID_ARG`.
 * ============================================================================ */
.global dos_fs_walk_to_parent
.type   dos_fs_walk_to_parent, @function
dos_fs_walk_to_parent:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* cursor */
    sw      s1, 20(sp)                  /* out_parent_dir */
    sw      s2, 16(sp)                  /* out_leaf_48 */
    mv      s0, a0
    mv      s1, a1
    mv      s2, a2

    /* Reject "/" (no parent/leaf split) */
    lbu     t0, 0(s0)
    li      t1, PATH_SEP
    bne     t0, t1, .Lwtp_invalid
    lbu     t0, 1(s0)
    beqz    t0, .Lwtp_invalid

    /* Open root directory */
    la      a0, dos_oafs_disk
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
    la      a1, dos_fs_tmp_file
    mv      a2, s2
    call    oafs_dir_open
    bltz    a0, .Lwtp_ret

    andi    t0, a1, OAFS_FLAG_DIR
    beqz    t0, .Lwtp_invalid           /* intermediate is a file, not dir */

    /* Copy 16-byte oafs_file handle dos_fs_tmp_file -> out_parent_dir */
    la      t0, dos_fs_tmp_file
    lw      t1, 0(t0)
    lw      t2, 4(t0)
    lw      t3, 8(t0)
    lw      t4, 12(t0)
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
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Public: dos_fs_open_path(a0 = abs_path, a1 = out_file)
 *         -> a0 = ERR_OK or < 0, a1 = flags (OAFS_FLAG_*)
 *   Opens any normalized absolute path (including "/") into `out_file`.
 * ============================================================================ */
.global dos_fs_open_path
.type   dos_fs_open_path, @function
dos_fs_open_path:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)                  /* abs_path */
    sw      s1, 20(sp)                  /* out_file */
    mv      s0, a0
    mv      s1, a1

    /* Special case: "/" -> open root directory */
    lbu     t0, 0(s0)
    li      t1, PATH_SEP
    bne     t0, t1, .Lfop_invalid
    lbu     t0, 1(s0)
    bnez    t0, .Lfop_walk

    la      a0, dos_oafs_disk
    mv      a1, s1
    call    oafs_file_open_root
    bltz    a0, .Lfop_ret
    li      a1, OAFS_FLAG_USED | OAFS_FLAG_DIR
    j       .Lfop_ret

.Lfop_walk:
    mv      a0, s0
    la      a1, dos_fs_parent_file
    la      a2, dos_fs_leaf_buf
    call    dos_fs_walk_to_parent
    bltz    a0, .Lfop_ret

    la      a0, dos_fs_parent_file
    mv      a1, s1
    la      a2, dos_fs_leaf_buf
    call    oafs_dir_open
    j       .Lfop_ret

.Lfop_invalid:
    li      a0, ERR_INVALID_ARG
    li      a1, 0

.Lfop_ret:
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret

/* ============================================================================
 * Read-Only Status & Error Strings
 * ============================================================================ */
.section .rodata
str_disk_none:      .asciz "<no disk>"
str_disk_unfmt:     .asciz "<unformatted>"
str_disk_err:       .asciz "<disk error>"
str_disk_unmounted: .asciz "<unmounted>"

str_msg_no_disk:    .asciz "No disk inserted.\n"
str_msg_unfmt:      .asciz "Disk is not formatted (run 'format').\n"
str_msg_disk_err:   .asciz "Disk I/O error.\n"

/* ============================================================================
 * Resident Disk & CWD State (`.bss`)
 * ============================================================================ */
.section .bss
.balign 4
.global dos_oafs_disk
dos_oafs_disk:
    .space  OAFS_DISK_SIZE
.balign 4
.global dos_disk_state
dos_disk_state:
    .word   0
.balign 4
.global dos_cwd_buf
dos_cwd_buf:
    .space  PATH_BUF_SIZE

.balign 4
dos_fs_tmp_file:
    .space  OAFS_FILE_SIZE
.balign 4
dos_fs_parent_file:
    .space  OAFS_FILE_SIZE
.balign 4
dos_fs_leaf_buf:
    .space  PATH_COMPONENT_BUF_SIZE
.balign 4
dos_resync_cwd_buf:
    .space  PATH_BUF_SIZE
