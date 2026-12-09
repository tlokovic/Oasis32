/*
 * ============================================================================
 * Oasis32 BIOS — Vectored mtvec Trap Table & ecall ABI Dispatcher
 * ============================================================================
 * Installs the RP2350 Hazard3 Vectored Mode (MODE=1) trap table in .text.mtvec
 * (256-byte aligned inside the first 4 KB of Flash, internal/bios/ld/bios.ld.S).
 *
 * Trap Routing (internal/docs/ExecutionModel.md §3 & §5):
 *   - BASE + 0x00 (Sync exceptions):
 *       * mcause == 11 (M-mode ecall) -> Resident BIOS ABI Dispatcher
 *         - Saves ra, mepc+4, mstatus on caller's stack (16-byte aligned)
 *         - Re-enables mstatus.MIE during service execution
 *         - Dispatches a7 in 0x0000-0x00FF (BIOS) or >= 0x0100 (OS hook)
 *         - Restores mstatus/mepc with MIE=0, returns via mret
 *       * Other mcause -> BIOS fault halt (reports fault over UART0)
 *   - BASE + 0x2C (Cause 11: MEIP / Xh3irq):
 *       * Core 0 peripheral IRQs (IRQ 34 / UART1_IRQ; swaps sp <-> mscratch)
 *
 * References:
 *   - riscv-privileged.pdf §3.1.6-§3.1.12 (mstatus, mtvec, mepc, mcause)
 *   - internal/docs/ExecutionModel.md §3, §5
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "hw/rp2350_regs.h"
#include "bios_ram.h"

/* ============================================================================
 * 1. Vectored mtvec Table (256-byte aligned, uncompressed 4-byte entries)
 * ============================================================================ */
.section .text.mtvec, "ax"
.option push
.option norvc

.global mtvec_table
mtvec_table:
    j       trap_sync_entry             /* +0x00: Synchronous exceptions (ecall, faults) */
    j       trap_unhandled_irq          /* +0x04: Cause 1  (reserved) */
    j       trap_unhandled_irq          /* +0x08: Cause 2  (reserved) */
    j       trap_unhandled_irq          /* +0x0C: Cause 3  (MSIP) */
    j       trap_unhandled_irq          /* +0x10: Cause 4  (reserved) */
    j       trap_unhandled_irq          /* +0x14: Cause 5  (reserved) */
    j       trap_unhandled_irq          /* +0x18: Cause 6  (reserved) */
    j       trap_unhandled_irq          /* +0x1C: Cause 7  (MTIP) */
    j       trap_unhandled_irq          /* +0x20: Cause 8  (reserved) */
    j       trap_unhandled_irq          /* +0x24: Cause 9  (reserved) */
    j       trap_unhandled_irq          /* +0x28: Cause 10 (reserved) */
    j       trap_meip_entry             /* +0x2C: Cause 11 (MEIP / Hazard3 Xh3irq) */

.option pop

/* ============================================================================
 * 2. Synchronous Trap Entry & Resident BIOS ecall Dispatcher
 * ============================================================================ */
.section .text, "ax"

.type trap_sync_entry, @function
trap_sync_entry:
    csrr    t0, mcause
    li      t1, MCAUSE_ECALL_M
    bne     t0, t1, trap_fault

    /* M-mode ecall: save caller ra, advanced mepc, and mstatus on caller stack */
    addi    sp, sp, -16
    sw      ra, 12(sp)
    csrr    t0, mepc
    addi    t0, t0, 4                   /* Advance past 4-byte ecall instruction */
    sw      t0, 8(sp)
    csrr    t1, mstatus
    sw      t1, 4(sp)

    /* Re-enable global interrupts so Core 0 IRQs stay live during BIOS calls */
    csrsi   mstatus, MSTATUS_MIE_BIT

    /* Partition check: a7 >= OS_SVC_BASE (0x0100) -> OS extension hook */
    li      t0, OS_SVC_BASE
    bgeu    a7, t0, ecall_os_extension

    /* ------------------------------------------------------------------------
     * Resident BIOS Service Dispatch (0x0000 - 0x00FF)
     *   0x00-0x02: System Control Services (version, reboot, OS ecall hook)
     *   0x10-0x13: Serial Console Services (UART0)
     *   0x20-0x22: Video / VSYNC Services (Core 1 Video Coprocessor)
     *   0x30-0x3F: Input Services (Keyboard & Mouse over UART1 CH9350)
     *   0x40-0x45: Storage Services (SD Card over SPI0)
     *   0x50:      Timer Services (TIMER0 1 us monotonic clock)
     *   0x60:      Audio Services (Piezo Buzzer)
     *   0x70-0x71: Status LED Services (Red/Green/Blue)
     *   0x80-0x89: Text Console & Hardware Cursor Services (80x60 TEXT_BUF/ATTR)
     * ------------------------------------------------------------------------ */
    li      t0, BIOS_SYS_VERSION
    beq     a7, t0, svc_sys_version
    li      t0, BIOS_SYS_REBOOT
    beq     a7, t0, svc_sys_reboot
    li      t0, BIOS_SYS_SET_OS_ECALL_HANDLER
    beq     a7, t0, svc_sys_set_os_handler
    li      t0, BIOS_SERIAL_READ
    beq     a7, t0, svc_serial_read
    li      t0, BIOS_SERIAL_TRY_READ
    beq     a7, t0, svc_serial_try_read
    li      t0, BIOS_SERIAL_WRITE
    beq     a7, t0, svc_serial_write
    li      t0, BIOS_SERIAL_TRY_WRITE
    beq     a7, t0, svc_serial_try_write
    li      t0, BIOS_SERIAL_GET_STATS
    beq     a7, t0, svc_serial_get_stats
    li      t0, BIOS_SERIAL_RESET_STATS
    beq     a7, t0, svc_serial_reset_stats
    li      t0, BIOS_VIDEO_FRAME_COUNT
    beq     a7, t0, svc_video_frame_count
    li      t0, BIOS_VIDEO_WAIT_VSYNC
    beq     a7, t0, svc_video_wait_vsync
    li      t0, BIOS_VIDEO_RESET_FONT
    beq     a7, t0, svc_video_reset_font
    li      t0, BIOS_KEYBOARD_READ
    beq     a7, t0, svc_kbd_read
    li      t0, BIOS_KEYBOARD_TRY_READ
    beq     a7, t0, svc_kbd_try_read
    li      t0, BIOS_KEYBOARD_FLUSH
    beq     a7, t0, svc_kbd_flush
    li      t0, BIOS_KEYBOARD_STATE
    beq     a7, t0, svc_kbd_state
    li      t0, BIOS_KEYBOARD_KEYCODE_TO_ASCII
    beq     a7, t0, svc_kbd_keycode_to_ascii
    li      t0, BIOS_KEYBOARD_SET_REPEAT
    beq     a7, t0, svc_kbd_set_repeat
    li      t0, BIOS_KEYBOARD_GET_REPEAT
    beq     a7, t0, svc_kbd_get_repeat
    li      t0, BIOS_MOUSE_POS_READ
    beq     a7, t0, svc_mouse_pos_read
    li      t0, BIOS_MOUSE_POS_TRY_READ
    beq     a7, t0, svc_mouse_pos_try_read
    li      t0, BIOS_MOUSE_POS_FLUSH
    beq     a7, t0, svc_mouse_pos_flush
    li      t0, BIOS_MOUSE_BUTTON_READ
    beq     a7, t0, svc_mouse_btn_read
    li      t0, BIOS_MOUSE_BUTTON_TRY_READ
    beq     a7, t0, svc_mouse_btn_try_read
    li      t0, BIOS_MOUSE_BUTTON_FLUSH
    beq     a7, t0, svc_mouse_btn_flush
    li      t0, BIOS_MOUSE_STATE
    beq     a7, t0, svc_mouse_state
    li      t0, BIOS_MOUSE_SET_POS
    beq     a7, t0, svc_mouse_set_pos
    li      t0, BIOS_SD_STATUS
    beq     a7, t0, svc_sd_status
    li      t0, BIOS_SD_INIT
    beq     a7, t0, svc_sd_init
    li      t0, BIOS_SD_READ
    beq     a7, t0, svc_sd_read
    li      t0, BIOS_SD_WRITE
    beq     a7, t0, svc_sd_write
    li      t0, BIOS_SD_CAPACITY
    beq     a7, t0, svc_sd_capacity
    li      t0, BIOS_SD_NARROW
    beq     a7, t0, svc_sd_narrow
    li      t0, BIOS_TIME_US
    beq     a7, t0, svc_time_us
    li      t0, BIOS_AUDIO_TONE
    beq     a7, t0, svc_audio_tone
    li      t0, BIOS_LED_WRITE
    beq     a7, t0, svc_led_write
    li      t0, BIOS_LED_READ
    beq     a7, t0, svc_led_read
    li      t0, BIOS_TEXT_CLEAR
    beq     a7, t0, svc_text_clear
    li      t0, BIOS_TEXT_PUTC
    beq     a7, t0, svc_text_putc
    li      t0, BIOS_TEXT_PUTS
    beq     a7, t0, svc_text_puts
    li      t0, BIOS_TEXT_SET_CURSOR_POS
    beq     a7, t0, svc_text_set_cursor_pos
    li      t0, BIOS_TEXT_GET_CURSOR_POS
    beq     a7, t0, svc_text_get_cursor_pos
    li      t0, BIOS_TEXT_SET_CURSOR_STATE
    beq     a7, t0, svc_text_set_cursor_state
    li      t0, BIOS_TEXT_SCROLL_UP
    beq     a7, t0, svc_text_scroll_up
    li      t0, BIOS_TEXT_SCROLL_DOWN
    beq     a7, t0, svc_text_scroll_down
    li      t0, BIOS_TEXT_SET_ATTR
    beq     a7, t0, svc_text_set_attr
    li      t0, BIOS_TEXT_GET_ATTR
    beq     a7, t0, svc_text_get_attr

    li      a0, ERR_UNSUPPORTED
    j       ecall_return

svc_sys_version:
    call    sys_version
    j       ecall_return

svc_sys_reboot:
    call    sys_reboot
    j       ecall_return

svc_sys_set_os_handler:
    call    sys_set_os_ecall_handler
    j       ecall_return

svc_serial_read:
    call    uart0_read
    j       ecall_return

svc_serial_try_read:
    call    uart0_try_read
    j       ecall_return

svc_serial_write:
    call    uart0_write
    j       ecall_return

svc_serial_try_write:
    call    uart0_try_write
    j       ecall_return

svc_serial_get_stats:
    call    uart0_get_stats
    j       ecall_return

svc_serial_reset_stats:
    call    uart0_reset_stats
    j       ecall_return

svc_video_frame_count:
    call    video_frame_count
    j       ecall_return

svc_video_wait_vsync:
    call    video_wait_vsync
    j       ecall_return

svc_video_reset_font:
    call    font_load_default
    li      a0, ERR_OK
    j       ecall_return

svc_kbd_read:
    call    input_kbd_read
    j       ecall_return

svc_kbd_try_read:
    call    input_kbd_try_read
    j       ecall_return

svc_kbd_flush:
    call    input_kbd_flush
    j       ecall_return

svc_kbd_state:
    call    input_kbd_state
    j       ecall_return

svc_kbd_keycode_to_ascii:
    call    input_kbd_keycode_to_ascii
    j       ecall_return

svc_kbd_set_repeat:
    call    input_kbd_set_repeat
    j       ecall_return

svc_kbd_get_repeat:
    call    input_kbd_get_repeat
    j       ecall_return

svc_mouse_pos_read:
    call    input_mouse_pos_read
    j       ecall_return

svc_mouse_pos_try_read:
    call    input_mouse_pos_try_read
    j       ecall_return

svc_mouse_pos_flush:
    call    input_mouse_pos_flush
    j       ecall_return

svc_mouse_btn_read:
    call    input_mouse_btn_read
    j       ecall_return

svc_mouse_btn_try_read:
    call    input_mouse_btn_try_read
    j       ecall_return

svc_mouse_btn_flush:
    call    input_mouse_btn_flush
    j       ecall_return

svc_mouse_state:
    call    input_mouse_state
    j       ecall_return

svc_mouse_set_pos:
    call    input_mouse_set_pos
    j       ecall_return

svc_sd_status:
    call    sd_status
    j       ecall_return

svc_sd_init:
    call    sd_init
    j       ecall_return

svc_sd_read:
    call    sd_read
    j       ecall_return

svc_sd_write:
    call    sd_write
    j       ecall_return

svc_sd_capacity:
    call    sd_capacity
    j       ecall_return

svc_sd_narrow:
    call    sd_narrow
    j       ecall_return

svc_time_us:
    call    timer_read_us
    j       ecall_return

svc_audio_tone:
    call    piezo_tone
    j       ecall_return

svc_led_write:
    call    led_write
    j       ecall_return

svc_led_read:
    call    led_read
    j       ecall_return

svc_text_clear:
    call    text_clear
    j       ecall_return

svc_text_putc:
    call    text_putc
    j       ecall_return

svc_text_puts:
    call    text_puts
    j       ecall_return

svc_text_set_cursor_pos:
    call    text_set_cursor_pos
    j       ecall_return

svc_text_get_cursor_pos:
    call    text_get_cursor_pos
    j       ecall_return

svc_text_set_cursor_state:
    call    text_set_cursor_state
    j       ecall_return

svc_text_scroll_up:
    call    text_scroll_up
    j       ecall_return

svc_text_scroll_down:
    call    text_scroll_down
    j       ecall_return

svc_text_set_attr:
    call    text_set_attr
    j       ecall_return

svc_text_get_attr:
    call    text_get_attr
    j       ecall_return

ecall_os_extension:
    li      t0, BIOS_OS_ECALL_HANDLER_ADDR
    lw      t0, 0(t0)
    beqz    t0, 1f
    jalr    ra, t0, 0
    j       ecall_return
1:
    li      a0, ERR_UNSUPPORTED

ecall_return:
    /* Mask MIE while restoring mepc/mstatus so an IRQ cannot clobber them */
    csrci   mstatus, MSTATUS_MIE_BIT
    lw      t0, 8(sp)
    csrw    mepc, t0
    lw      t1, 4(sp)
    csrw    mstatus, t1
    lw      ra, 12(sp)
    addi    sp, sp, 16
    mret
.size trap_sync_entry, . - trap_sync_entry

/* ============================================================================
 * 3. Unhandled Synchronous Fault & Hardware IRQ Handlers
 * ============================================================================ */
.type trap_fault, @function
trap_fault:
    /* Switch to known-good Bank 8 BIOS stack in case faulting sp is corrupt */
    li      sp, BIOS_CORE0_IRQ_STACK_TOP
    csrr    s0, mcause
    csrr    s1, mepc
    csrr    s2, mtval

    la      a0, str_bios_fault
    call    uart0_puts
    mv      a0, s0
    call    trap_print_hex32

    la      a0, str_fault_mepc
    call    uart0_puts
    mv      a0, s1
    call    trap_print_hex32

    la      a0, str_fault_mtval
    call    uart0_puts
    mv      a0, s2
    call    trap_print_hex32

    la      a0, str_fault_crlf
    call    uart0_puts
1:
    wfi
    j       1b
.size trap_fault, . - trap_fault

/* trap_print_hex32(a0 = uint32_t): prints 8 uppercase hex digits via uart0_write
 * (called from fault handler; must stay direct MMIO and must not ecall) */
.type trap_print_hex32, @function
trap_print_hex32:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    mv      s0, a0
    li      s1, 28
1:
    srl     a0, s0, s1
    andi    a0, a0, 0x0F
    li      t0, 10
    bltu    a0, t0, 2f
    addi    a0, a0, ('A' - 10)
    j       3f
2:
    addi    a0, a0, '0'
3:
    call    uart0_write
    addi    s1, s1, -4
    bgez    s1, 1b

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size trap_print_hex32, . - trap_print_hex32

.type trap_meip_entry, @function
trap_meip_entry:
    /* Switch onto disjoint Core 0 private IRQ stack (Bank 8 top via mscratch) */
    csrrw   sp, mscratch, sp
    addi    sp, sp, -64
    sw      ra,  0(sp)
    sw      t0,  4(sp)
    sw      t1,  8(sp)
    sw      t2, 12(sp)
    sw      t3, 16(sp)
    sw      t4, 20(sp)
    sw      t5, 24(sp)
    sw      t6, 28(sp)
    sw      a0, 32(sp)
    sw      a1, 36(sp)
    sw      a2, 40(sp)
    sw      a3, 44(sp)
    sw      a4, 48(sp)
    sw      a5, 52(sp)
    sw      a6, 56(sp)
    sw      a7, 60(sp)

meip_dispatch_loop:
    csrr    t0, CSR_MEINEXT             /* (irq_num << 2), or bit 31 = 1 if none */
    bltz    t0, meip_done
    li      t1, (IRQ_UART1 << 2)
    beq     t0, t1, meip_uart1
    li      t1, (IRQ_TIMER0_0 << 2)
    beq     t0, t1, meip_timer0
    j       meip_done

meip_uart1:
    call    input_uart1_irq_handler
    j       meip_dispatch_loop

meip_timer0:
    call    input_timer0_irq_handler
    j       meip_dispatch_loop

meip_done:
    lw      ra,  0(sp)
    lw      t0,  4(sp)
    lw      t1,  8(sp)
    lw      t2, 12(sp)
    lw      t3, 16(sp)
    lw      t4, 20(sp)
    lw      t5, 24(sp)
    lw      t6, 28(sp)
    lw      a0, 32(sp)
    lw      a1, 36(sp)
    lw      a2, 40(sp)
    lw      a3, 44(sp)
    lw      a4, 48(sp)
    lw      a5, 52(sp)
    lw      a6, 56(sp)
    lw      a7, 60(sp)
    addi    sp, sp, 64
    csrrw   sp, mscratch, sp
    mret

trap_unhandled_irq:
    mret
.size trap_meip_entry, . - trap_meip_entry

.section .rodata, "a"
str_bios_fault:
    .asciz "\r\n[BIOS FATAL] Unhandled sync trap: mcause=0x"
str_fault_mepc:
    .asciz " mepc=0x"
str_fault_mtval:
    .asciz " mtval=0x"
str_fault_crlf:
    .asciz "\r\n"
