/*
 * ============================================================================
 * Oasis32 BIOS — Main Entry Point, Auto-Boot & Hybrid Boot Menu
 * ============================================================================
 * Startup sequence (internal/docs/BootBehavior.md §3.5):
 *   1. Display 640x480 boot menu background bitmap with 5 px white border,
 *      play startup tune, and hold for at least SPLASH_TIME_MINIMUM_US (6 s)
 *      for reliable DVI/HDMI display lock-on.
 *   2. Attempt automatic SD boot (boot_auto_sd): if a card with a valid
 *      boot header is seated, load & verify it and launch after the minimum
 *      hold time unless F1 is pressed; otherwise fall through to the
 *      interactive hybrid graphical/textual boot menu.
 *   3. In the boot menu, keep `internal/bios/assets/boot_menu_background.bmp`
 *      (with its 5 px white border) in VIDEO_FRAMEBUF_BASE and overlay the
 *      BIOS version + three static items with TEXT_ATTR reverse-video
 *      highlighting:
 *        - Boot from disk
 *        - Write disk from serial
 *        - Boot from serial
 *      Up/Down cursor keys move the highlight (with wrap-around); Enter clears
 *      both framebuffer and text overlay and invokes the selected item.
 *
 * Note: Because BIOS_TEXT_PUTS enforces User SRAM bounds on caller pointers,
 * Flash-resident BIOS strings are printed via a local BIOS_TEXT_PUTC loop.
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"

#define SPLASH_TIME_MINIMUM_US      6000000 /* Min 6 s on splash for DVI lock-on */
#define BOOT_SPLASH_MSG_COL         4       /* X (col) of splash status message */
#define BOOT_SPLASH_MSG_ROW         43      /* Y (row) of splash status message */

/* ----------------------------------------------------------------------------
 * Hybrid Boot Menu Layout Parameters (80x60 text grid coordinates)
 *   Tuned for the dark mid-lower-left region of internal/bios/assets/boot_menu_background.bmp
 *   (underneath the upper-left "Oasis32" logo, clear of the palm tree & sand).
 *   Highlight bar begins at (BOOT_MENU_ITEM_COL - 1) and spans
 *   BOOT_MENU_HILITE_WIDTH columns.
 * ---------------------------------------------------------------------------- */
#define BOOT_MENU_VER_COL           13       /* X (col) of "BIOS vX.Y.Z" */
#define BOOT_MENU_VER_ROW           14      /* Y (row) of "BIOS vX.Y.Z" */
#define BOOT_MENU_ITEM_COL          7       /* X (col) of first menu item text */
#define BOOT_MENU_ITEM_ROW          38      /* Y (row) of first menu item */
#define BOOT_MENU_HILITE_WIDTH      26      /* Highlight width in columns */
#define BOOT_MENU_ITEM_COUNT        3
#define BOOT_MENU_HINT_ROW          48      /* Y (row) of navigation hint */

.section .text, "ax"

.global bios_main
.type bios_main, @function
bios_main:
    /* 1. Startup screen: display embedded 640x480 boot menu background with
     *    5 px white border, record start time, play startup tune, and overlap
     *    SD probing/auto-boot with the minimum DVI lock-on hold time
     *    (SPLASH_TIME_MINIMUM_US). */
    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    li      a7, BIOS_TEXT_CLEAR
    ecall

    call    boot_draw_boot_bg
    call    boot_draw_version

    /* Record splash start timestamp before tune & SD probing */
    li      a7, BIOS_TIME_US
    ecall
    mv      s0, a0                      /* s0 = splash_start_us */

    call    play_startup_tune

    /* 2. Startup SD probing & automatic boot attempt.
     *    - Prints status on the boot background at (BOOT_SPLASH_MSG_COL, ROW).
     *    - Guarantees at least SPLASH_TIME_MINIMUM_US total time on screen
     *      across all paths (boot menu, successful boot, or fatal error).
     *    - Returns when no bootable disk is present or when F1 is pressed. */
    mv      a0, s0
    call    boot_auto_sd

    /* Background and BIOS version are already on screen; clear status row */
    call    boot_clear_splash_row
    j       boot_menu_draw_overlay

boot_menu_draw:
    /* Redraw 640x480 boot menu background + white border and BIOS version
     * when returning from a menu action (boot_menu_select clears the screen). */
    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    li      a7, BIOS_TEXT_CLEAR
    ecall

    call    boot_draw_boot_bg
    call    boot_draw_version

boot_menu_draw_overlay:
    /* Flush any buffered keystrokes before entering interactive menu */
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

    /* Default selection to item 0 ("Boot from disk") and draw all items */
    li      s2, 0                       /* s2 = selected item index (0..2) */
    mv      a0, s2
    call    boot_menu_draw_items

    /* Draw navigation hint at (BOOT_MENU_ITEM_COL, BOOT_MENU_HINT_ROW) */
    li      a0, BOOT_MENU_ITEM_COL
    li      a1, BOOT_MENU_HINT_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_menu_nav_hint
    call    boot_text_puts

boot_menu_poll:
    /* Block for next keyboard event */
    li      a7, BIOS_KEYBOARD_READ
    ecall

    /* Ignore key-up and typematic repeat events */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, boot_menu_poll

    li      t0, KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    bnez    t0, boot_menu_poll

    andi    t1, a0, KEY_EVENT_CODE_MASK

    /* Cursor Up: move selection up with wrap-around */
    li      t0, KEY_UP
    beq     t1, t0, boot_menu_move_up

    /* Cursor Down: move selection down with wrap-around */
    li      t0, KEY_DOWN
    beq     t1, t0, boot_menu_move_down

    /* Enter (main or keypad): invoke currently highlighted item */
    li      t0, KEY_ENTER
    beq     t1, t0, boot_menu_select
    li      t0, KEY_KP_ENTER
    beq     t1, t0, boot_menu_select

    j       boot_menu_poll

boot_menu_move_up:
    addi    s2, s2, -1
    bgez    s2, 1f
    li      s2, BOOT_MENU_ITEM_COUNT - 1
1:
    mv      a0, s2
    call    boot_menu_draw_items
    j       boot_menu_poll

boot_menu_move_down:
    addi    s2, s2, 1
    li      t0, BOOT_MENU_ITEM_COUNT
    blt     s2, t0, 1f
    li      s2, 0
1:
    mv      a0, s2
    call    boot_menu_draw_items
    j       boot_menu_poll

boot_menu_select:
    /* Clear background bitmap and text overlay before handing off */
    call    boot_clear_screen

    beqz    s2, boot_menu_do_sd
    li      t0, 1
    beq     s2, t0, boot_menu_do_write_sd
    j       boot_menu_do_serial_boot

boot_menu_do_sd:
    call    boot_from_sd                /* Does not return */
    j       boot_menu_draw

boot_menu_do_serial_boot:
    call    boot_from_serial            /* Returns only on ESC cancel */
    j       boot_menu_draw

boot_menu_do_write_sd:
    call    boot_write_sd               /* Returns on cancel or write complete */
    j       boot_menu_draw
.size bios_main, . - bios_main

/* ----------------------------------------------------------------------------
 * boot_menu_draw_items(a0 = selected_index [0..BOOT_MENU_ITEM_COUNT-1])
 *   Draws all menu items stacked vertically starting at
 *   (BOOT_MENU_ITEM_COL, BOOT_MENU_ITEM_ROW). The selected row is rendered
 *   with TEXT_ATTR_REVERSE starting at (BOOT_MENU_ITEM_COL - 1) across
 *   BOOT_MENU_HILITE_WIDTH columns; unselected rows are rendered with
 *   TEXT_ATTR_NORMAL across the same span so moving the selection cleanly
 *   clears the previous highlight. Restores TEXT_ATTR_NORMAL before returning.
 * ---------------------------------------------------------------------------- */
.type boot_menu_draw_items, @function
boot_menu_draw_items:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                      /* s0 = selected_index */
    li      s1, 0                       /* s1 = item index i = 0..3 */

item_loop:
    li      t0, BOOT_MENU_ITEM_COUNT
    bge     s1, t0, items_done

    /* Choose TEXT_ATTR_REVERSE if i == selected_index, else TEXT_ATTR_NORMAL */
    li      a0, TEXT_ATTR_NORMAL
    bne     s1, s0, 1f
    li      a0, TEXT_ATTR_REVERSE
1:
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    /* Position cursor 1 column left of item text on row (ITEM_ROW + i) */
    li      a0, BOOT_MENU_ITEM_COL - 1
    addi    a1, s1, BOOT_MENU_ITEM_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    /* Leading space (left margin of highlight bar) */
    li      a0, ' '
    li      a7, BIOS_TEXT_PUTC
    ecall

    /* Look up item string pointer: boot_menu_item_table[i] */
    la      t0, boot_menu_item_table
    slli    t1, s1, 2
    add     t0, t0, t1
    lw      s2, 0(t0)                   /* s2 = char pointer */
    li      s3, 1                       /* s3 = columns written so far */

2:
    lbu     a0, 0(s2)
    beqz    a0, 3f
    li      a7, BIOS_TEXT_PUTC
    ecall
    addi    s2, s2, 1
    addi    s3, s3, 1
    j       2b

3:
    /* Right-pad with spaces up to BOOT_MENU_HILITE_WIDTH columns */
    li      t0, BOOT_MENU_HILITE_WIDTH
    bge     s3, t0, 4f
    li      a0, ' '
    li      a7, BIOS_TEXT_PUTC
    ecall
    addi    s3, s3, 1
    j       3b

4:
    addi    s1, s1, 1
    j       item_loop

items_done:
    /* Restore normal text attribute */
    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size boot_menu_draw_items, . - boot_menu_draw_items

/* ----------------------------------------------------------------------------
 * boot_text_puts(a0 = NUL-terminated string pointer in Flash or RAM)
 *   Prints a NUL-terminated string to the DVI text console via BIOS_TEXT_PUTC.
 * ---------------------------------------------------------------------------- */
.type boot_text_puts, @function
boot_text_puts:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    mv      s0, a0
1:
    lbu     a0, 0(s0)
    beqz    a0, 2f
    li      a7, BIOS_TEXT_PUTC
    ecall
    addi    s0, s0, 1
    j       1b
2:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size boot_text_puts, . - boot_text_puts

/* ----------------------------------------------------------------------------
 * boot_text_print_u8_dec(a0 = 0..255)
 *   Prints an unsigned 8-bit integer in decimal to the DVI text console.
 * ---------------------------------------------------------------------------- */
.type boot_text_print_u8_dec, @function
boot_text_print_u8_dec:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                      /* s0 = remaining value */
    li      s1, 0                       /* s1 = printed_any flag */

    li      t0, 100
    bltu    s0, t0, 1f
    divu    a0, s0, t0
    remu    s0, s0, t0
    addi    a0, a0, '0'
    li      a7, BIOS_TEXT_PUTC
    ecall
    li      s1, 1
1:
    li      t0, 10
    bnez    s1, 2f
    bltu    s0, t0, 3f
2:
    divu    a0, s0, t0
    remu    s0, s0, t0
    addi    a0, a0, '0'
    li      a7, BIOS_TEXT_PUTC
    ecall
3:
    addi    a0, s0, '0'
    li      a7, BIOS_TEXT_PUTC
    ecall

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size boot_text_print_u8_dec, . - boot_text_print_u8_dec

/* ----------------------------------------------------------------------------
 * boot_copy_framebuf(a0 = 4-byte-aligned 38,400-byte 1 bpp bitmap pointer)
 *   Copies a 640x480 1 bpp bitmap from XIP Flash into VIDEO_FRAMEBUF_BASE.
 * ---------------------------------------------------------------------------- */
.type boot_copy_framebuf, @function
boot_copy_framebuf:
    mv      t0, a0
    li      t1, VIDEO_FRAMEBUF_BASE
    li      t2, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
1:
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    bltu    t1, t2, 1b
    ret
.size boot_copy_framebuf, . - boot_copy_framebuf

/* ----------------------------------------------------------------------------
 * boot_draw_boot_bg():
 *   Copies the 38,400-byte (9,600-word) Flash-resident boot menu background
 *   (`bios_boot_menu_bg_fb` from `internal/bios/src/boot_menu_background.S`)
 *   into VIDEO_FRAMEBUF_BASE, then overlays a 5-pixel white outer border
 *   (0,0)-(639,479) to aid DVI monitor/capture-card active-frame lock-on
 *   after reset.
 * ---------------------------------------------------------------------------- */
#define BOOT_SPLASH_BORDER_PX       5
#define BOOT_SPLASH_BORDER_LEFT     0x1F    /* LSB-left x = 0..4   (bits 0..4) */
#define BOOT_SPLASH_BORDER_RIGHT    0xF8    /* LSB-left x = 635..639 (bits 3..7) */

.type boot_draw_boot_bg, @function
boot_draw_boot_bg:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* 1. Copy 38,400-byte boot background bitmap from Flash to VIDEO_FRAMEBUF_BASE */
    la      a0, bios_boot_menu_bg_fb
    call    boot_copy_framebuf

    /* 2. Top 5 rows (y = 0..4) and bottom 5 rows (y = 475..479): all white */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + ((VIDEO_HEIGHT - BOOT_SPLASH_BORDER_PX) * VIDEO_STRIDE_BYTES)
    li      t2, BOOT_SPLASH_BORDER_PX * VIDEO_STRIDE_WORDS
    li      t3, -1
2:
    sw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t2, t2, -1
    bnez    t2, 2b

    /* 3. Left 5 px (0x1F) and right 5 px (0xF8) across middle rows (y = 5..474) */
    li      t0, VIDEO_FRAMEBUF_BASE + (BOOT_SPLASH_BORDER_PX * VIDEO_STRIDE_BYTES)
    li      t1, VIDEO_FRAMEBUF_BASE + ((VIDEO_HEIGHT - BOOT_SPLASH_BORDER_PX) * VIDEO_STRIDE_BYTES)
3:
    lbu     t2, 0(t0)
    ori     t2, t2, BOOT_SPLASH_BORDER_LEFT
    sb      t2, 0(t0)
    lbu     t2, (VIDEO_STRIDE_BYTES - 1)(t0)
    ori     t2, t2, BOOT_SPLASH_BORDER_RIGHT
    sb      t2, (VIDEO_STRIDE_BYTES - 1)(t0)
    addi    t0, t0, VIDEO_STRIDE_BYTES
    bltu    t0, t1, 3b

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size boot_draw_boot_bg, . - boot_draw_boot_bg

/* ----------------------------------------------------------------------------
 * boot_clear_framebuf():
 *   Zero-fills VIDEO_FRAMEBUF_BASE (38,400 bytes).
 * ---------------------------------------------------------------------------- */
.type boot_clear_framebuf, @function
boot_clear_framebuf:
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b
    ret
.size boot_clear_framebuf, . - boot_clear_framebuf

/* ----------------------------------------------------------------------------
 * boot_clear_screen():
 *   Resets text attribute to normal, clears TEXT_BUF/TEXT_ATTR (resetting
 *   cursor to 0,0), and zero-fills VIDEO_FRAMEBUF_BASE.
 * ---------------------------------------------------------------------------- */
.global boot_clear_screen
.type boot_clear_screen, @function
boot_clear_screen:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    li      a7, BIOS_TEXT_CLEAR
    ecall

    call    boot_clear_framebuf

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size boot_clear_screen, . - boot_clear_screen

/* ----------------------------------------------------------------------------
 * boot_draw_version():
 *   Prints "BIOS v<MAJOR>.<MINOR>.<PATCH>" at (BOOT_MENU_VER_COL,
 *   BOOT_MENU_VER_ROW) in normal polarity.
 * ---------------------------------------------------------------------------- */
.type boot_draw_version, @function
boot_draw_version:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    li      a0, BOOT_MENU_VER_COL
    li      a1, BOOT_MENU_VER_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    la      a0, str_bios_ver_prefix
    call    boot_text_puts

    li      a7, BIOS_SYS_VERSION
    ecall
    mv      s0, a0                      /* s0 = (maj << 16) | (min << 8) | pat */

    srli    a0, s0, 16
    andi    a0, a0, 0xFF
    call    boot_text_print_u8_dec

    li      a0, '.'
    li      a7, BIOS_TEXT_PUTC
    ecall

    srli    a0, s0, 8
    andi    a0, a0, 0xFF
    call    boot_text_print_u8_dec

    li      a0, '.'
    li      a7, BIOS_TEXT_PUTC
    ecall

    andi    a0, s0, 0xFF
    call    boot_text_print_u8_dec

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size boot_draw_version, . - boot_draw_version

/* ----------------------------------------------------------------------------
 * boot_clear_splash_row():
 *   Clears the startup status message row (BOOT_SPLASH_MSG_ROW, columns
 *   BOOT_SPLASH_MSG_COL..77) with spaces without disturbing the BIOS version.
 * ---------------------------------------------------------------------------- */
#define BOOT_SPLASH_MSG_CLEAR_COLS  (78 - BOOT_SPLASH_MSG_COL)

.type boot_clear_splash_row, @function
boot_clear_splash_row:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    li      a0, BOOT_SPLASH_MSG_COL
    li      a1, BOOT_SPLASH_MSG_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    li      s0, BOOT_SPLASH_MSG_CLEAR_COLS
1:
    li      a0, ' '
    li      a7, BIOS_TEXT_PUTC
    ecall
    addi    s0, s0, -1
    bnez    s0, 1b

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size boot_clear_splash_row, . - boot_clear_splash_row

/* ----------------------------------------------------------------------------
 * boot_splash_print_msg(a0 = NUL-terminated string pointer in Flash or RAM)
 *   Clears the startup status row and prints a status message onto the
 *   startup screen at (BOOT_SPLASH_MSG_COL, BOOT_SPLASH_MSG_ROW) in normal
 *   polarity, leaving the BIOS version header intact.
 * ---------------------------------------------------------------------------- */
.global boot_splash_print_msg
.type boot_splash_print_msg, @function
boot_splash_print_msg:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    mv      s0, a0

    call    boot_clear_splash_row

    li      a0, BOOT_SPLASH_MSG_COL
    li      a1, BOOT_SPLASH_MSG_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    mv      a0, s0
    call    boot_text_puts

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size boot_splash_print_msg, . - boot_splash_print_msg

/* ----------------------------------------------------------------------------
 * boot_splash_wait_min(a0 = splash_start_us)
 *   Waits until at least SPLASH_TIME_MINIMUM_US microseconds have elapsed
 *   since splash_start_us (unsigned wrap-safe 32-bit subtraction).
 * ---------------------------------------------------------------------------- */
.global boot_splash_wait_min
.type boot_splash_wait_min, @function
boot_splash_wait_min:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    mv      s0, a0                      /* s0 = splash_start_us */
    li      s1, SPLASH_TIME_MINIMUM_US
1:
    li      a7, BIOS_TIME_US
    ecall
    sub     t0, a0, s0
    bltu    t0, s1, 1b

    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size boot_splash_wait_min, . - boot_splash_wait_min

/* ----------------------------------------------------------------------------
 * boot_splash_wait_min_or_f1(a0 = splash_start_us, a1 = f1_msg_ptr) -> a0
 *   Waits until at least SPLASH_TIME_MINIMUM_US microseconds have elapsed
 *   since splash_start_us while polling BIOS_KEYBOARD_TRY_READ for a KEY_F1
 *   key-down event. On the first KEY_F1 key-down, replaces the startup status
 *   message with f1_msg_ptr and continues waiting out SPLASH_TIME_MINIMUM_US.
 *   Returns a0 = 1 if F1 was pressed, 0 otherwise.
 * ---------------------------------------------------------------------------- */
.global boot_splash_wait_min_or_f1
.type boot_splash_wait_min_or_f1, @function
boot_splash_wait_min_or_f1:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                      /* s0 = splash_start_us */
    li      s1, SPLASH_TIME_MINIMUM_US
    mv      s2, a1                      /* s2 = f1_msg_ptr */
    li      s3, 0                       /* s3 = f1_pressed flag */

1:
    /* Drain any queued keyboard events, checking for KEY_F1 key-down */
2:
    li      a7, BIOS_KEYBOARD_TRY_READ
    ecall
    bltz    a0, 3f                      /* ERR_EMPTY -> check elapsed time */

    bnez    s3, 2b                      /* Already triggered -> keep draining */

    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, 2b                      /* Ignore key-up */

    andi    t1, a0, KEY_EVENT_CODE_MASK
    li      t0, KEY_F1
    bne     t1, t0, 2b

    /* First F1 press detected: update status message and keep waiting */
    li      s3, 1
    mv      a0, s2
    call    boot_splash_print_msg
    j       2b

3:
    li      a7, BIOS_TIME_US
    ecall
    sub     t0, a0, s0
    bltu    t0, s1, 1b

    mv      a0, s3
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size boot_splash_wait_min_or_f1, . - boot_splash_wait_min_or_f1

.section .rodata

str_bios_ver_prefix:
    .asciz  "BIOS v"

str_menu_item_0:
    .asciz  "Boot from disk"

str_menu_item_1:
    .asciz  "Write disk from serial"

str_menu_item_2:
    .asciz  "Boot from serial"

str_menu_nav_hint:
    .asciz  "Up/Down: Menu   Enter: Select"

.balign 4
boot_menu_item_table:
    .word   str_menu_item_0
    .word   str_menu_item_1
    .word   str_menu_item_2
