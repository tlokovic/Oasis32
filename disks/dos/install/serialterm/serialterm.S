/*
 * ============================================================================
 * Oasis32 DOS Utility — `serialterm` (Fullscreen Serial Terminal)
 * ============================================================================
 * Packaged in the DOS install volume as `/dos/bin/serialterm` (DOS executable).
 *
 * Usage:
 *   serialterm
 *
 * Disables the DOS GUI and connects the 80x60 BIOS text console and keyboard
 * directly to the BIOS serial port (921600 8N1, no local echo):
 *   - Serial RX bytes are passed raw to `BIOS_TEXT_PUTC` (CP437 + control
 *     chars `\n`, `\r`, `\b`). Stale RX bytes are not drained on entry.
 *   - Keyboard press/repeat events are translated to CP437/ASCII (`Enter` ->
 *     `\n`, `Backspace` -> `\b`, `Tab` -> `\t`, printable keys via
 *     `BIOS_KEYBOARD_KEYCODE_TO_ASCII`) and sent via `BIOS_SERIAL_WRITE`.
 *   - `Esc` restores the DOS GUI and exits with status 0.
 *
 * Reference: docs/helpfiles/serialterm.txt, docs/helpfiles/bios-serial.txt
 * ============================================================================
 */

#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"
#include "dos_abi.h"

#define CURSOR_BLINK_FRAMES     30

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* Reject extra arguments before leaving the DOS GUI (require argc == 1) */
    li      t0, 1
    beq     a0, t0, .Lst_init
    la      a0, str_usage
    li      a7, DOS_CONSOLE_PUTS
    ecall
    li      a0, 1
    j       .Lst_ret

.Lst_init:
    /* Disable DOS split-pane GUI and take over the 80x60 BIOS text console */
    li      a0, 0
    li      a7, DOS_SET_GUI_ENABLED
    ecall

    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    li      a0, 1
    li      a1, CURSOR_BLINK_FRAMES
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    /* Flush stale keyboard events (leave serial RX untouched so queued bytes print) */
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

.Lst_loop:
    /* 1. Drain all pending serial RX bytes to the BIOS text console */
.Lst_rx_drain:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bltz    a0, .Lst_poll_kbd
    li      a7, BIOS_TEXT_PUTC
    ecall
    j       .Lst_rx_drain

    /* 2. Poll keyboard for press/repeat events */
.Lst_poll_kbd:
    li      a7, BIOS_KEYBOARD_TRY_READ
    ecall
    bltz    a0, .Lst_loop

    /* Ignore key-release events (require KEY_EVENT_DOWN_BIT) */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t1, a0, t0
    beqz    t1, .Lst_loop

    /* Extract keycode (a0[7:0]) and modifiers (a0[15:8]) */
    andi    t0, a0, KEY_EVENT_CODE_MASK
    srli    t1, a0, KEY_EVENT_MOD_SHIFT
    andi    t1, t1, 0xFF

    /* Esc quits back to DOS */
    li      t2, KEY_ESC
    beq     t0, t2, .Lst_exit

    /* Control keys: Enter -> '\n', Backspace -> '\b', Tab -> '\t' */
    li      t2, KEY_ENTER
    beq     t0, t2, .Lst_send_nl
    li      t2, KEY_KP_ENTER
    beq     t0, t2, .Lst_send_nl
    li      t2, KEY_BACKSPACE
    beq     t0, t2, .Lst_send_bs
    li      t2, KEY_TAB
    beq     t0, t2, .Lst_send_tab

    /* Printable keys via BIOS_KEYBOARD_KEYCODE_TO_ASCII(keycode, mods) */
    mv      a0, t0
    mv      a1, t1
    li      a7, BIOS_KEYBOARD_KEYCODE_TO_ASCII
    ecall
    beqz    a0, .Lst_loop
    j       .Lst_tx_byte

.Lst_send_nl:
    li      a0, '\n'
    j       .Lst_tx_byte

.Lst_send_bs:
    li      a0, '\b'
    j       .Lst_tx_byte

.Lst_send_tab:
    li      a0, '\t'

.Lst_tx_byte:
    li      a7, BIOS_SERIAL_WRITE
    ecall
    j       .Lst_loop

.Lst_exit:
    li      a0, 1
    li      a7, DOS_SET_GUI_ENABLED
    ecall
    li      a0, 0

.Lst_ret:
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size _start, . - _start

.section .rodata
str_usage:
    .asciz "Usage: serialterm\n"
