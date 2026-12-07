/*
 * ============================================================================
 * Oasis32 Disk Demo — Simple Paint Program (paint_demo)
 * ============================================================================
 * Interactive monochrome bitmap paint program using strictly the public
 * Oasis32 BIOS ABI (`include/abi/`):
 *   - 8 centered circular 16x16 brush patterns (1 px up to full 16x16 sprite)
 *     loaded into `VIDEO_SPRITE_PAT_BASE` (patterns 0..7).
 *   - Hardware Sprite 0 acts as the live XOR-blended mouse brush cursor
 *     (defaulting to a middle-sized brush, index 3 = 7x7 circle).
 *   - Mouse wheel up increases brush size (capped at 7); wheel down decreases
 *     brush size (capped at 0).
 *   - Right mouse button toggles between Pencil and Eraser, updating the
 *     non-destructive text overlay at (col=2, row=58) with "Pencil" or "Eraser".
 *   - Left mouse button draws (Pencil) or erases (Eraser) the current brush
 *     onto the 640x480 1 bpp framebuffer, with Bresenham stroke interpolation
 *     for smooth dragging.
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"
#ifdef PAINT_DOS_EXE
#include "dos_abi.h"
#endif

#define BRUSH_COUNT             8
#define BRUSH_DEFAULT           3           /* Middle-sized 7x7 brush */
#define BRUSH_HOTSPOT           7           /* Center of 16x16 sprite */

#define TOOL_PENCIL             0
#define TOOL_ERASER             1

/* Configurable HUD & Help Screen positions (80x60 text grid) */
#define TITLE_COL               31          /* Centered "Oasis32 Paint demo" (18 chars) */
#define TITLE_ROW               2

#define LABEL_COL               2           /* Active tool ("Pencil" / "Eraser") */
#define LABEL_ROW               58

#define HELP_HINT_COL           68          /* Bottom-right "F1 for help" (10 chars) */
#define HELP_HINT_ROW           58

#define HELP_TEXT_COL           2           /* Multiline help screen origin */
#define HELP_TEXT_ROW           2

#define VIDEO_CTRL_NORMAL       VIDEO_CTRL_LATCH_OAM_BIT
#define VIDEO_CTRL_HELP_ONLY    (VIDEO_CTRL_LATCH_OAM_BIT | VIDEO_CTRL_DISABLE_BITMAP_BIT | VIDEO_CTRL_DISABLE_SPRITES_BEHIND_BIT | VIDEO_CTRL_DISABLE_SPRITES_FRONT_BIT)

/* Assemble-time 16-pixel ASCII-art brush row encoder (char 0 -> bit 0 LSB):
 *   '#' = set bit (1)
 *   '.' = clear bit (0) */
.macro brush_row str
    .set _b_val, 0
    .set _b_bit, 1
    .irpc _c, "\str"
        .ifc "\_c", "#"
            .set _b_val, _b_val | _b_bit
        .endif
        .set _b_bit, _b_bit << 1
    .endr
    .hword _b_val
.endm

/* ============================================================================
 * Disk Entry Point (_start)
 * ============================================================================
 * Main-loop callee-saved register assignments:
 *   s0 = cur_x       (0..639)
 *   s1 = cur_y       (0..479)
 *   s2 = brush_idx   (0..BRUSH_COUNT-1)
 *   s3 = tool_mode   (TOOL_PENCIL=0, TOOL_ERASER=1)
 *   s4 = left_down   (0=released, 1=held)
 *   s5 = last_draw_x (previous stroke endpoint X while left_down)
 *   s6 = last_draw_y (previous stroke endpoint Y while left_down)
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type _start, @function

_start:
#ifdef PAINT_DOS_EXE
    /* Preserve caller registers (returning DOS executable) and disable DOS UI */
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)
    sw      s4, 8(sp)
    sw      s5, 4(sp)
    sw      s6, 0(sp)

    li      a0, 0
    li      a7, DOS_SET_GUI_ENABLED
    ecall
#endif

    /* 1. Clear 640x480 1 bpp bitmap framebuffer (38,400 bytes) */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
.Lclear_fb:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lclear_fb

    /* 2. Disable all 16 hardware sprite OAM slots */
    li      t0, VIDEO_SPRITE_OAM_BASE
    li      t1, VIDEO_SPRITE_OAM_BASE + VIDEO_SPRITE_OAM_SIZE
.Lclear_oam:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, .Lclear_oam

    /* 3. Enable all display layers with VBLANK-latched OAM */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_NORMAL
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    /* 4. Load 8 centered circular brush patterns into SPRITE_PAT[0..7].
     *    Each pattern's 32-byte pixel plane and 32-byte mask plane receive
     *    the same 16-row circle bitmap. */
    call    init_brush_patterns

    /* 5. Clear text overlay and hide blinking hardware cursor */
    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    /* 6. Flush stale input events and query initial screen-space position */
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall
    li      a7, BIOS_MOUSE_STATE
    ecall

    mv      s0, a1                          /* cur_x */
    mv      s1, a2                          /* cur_y */
    li      s2, BRUSH_DEFAULT               /* middle-sized brush */
    li      s3, TOOL_PENCIL                 /* default to Pencil */
    li      s4, 0                           /* left button not yet pressed */
    mv      s5, s0
    mv      s6, s1

    mv      a0, s3
    call    draw_normal_overlay

    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    call    update_cursor_sprite

/* ============================================================================
 * Main 60 Hz Interactive Paint Loop
 * ============================================================================ */
main_loop:
    /* 1. Drain all queued keyboard events (ESC = reboot, F1 = help, BS = clear) */
.Lpoll_kbd:
    li      a7, BIOS_KEYBOARD_TRY_READ
    ecall
    bltz    a0, .Lpoll_pos

    /* Process only fresh key presses (ignore releases and typematic repeats) */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, .Lpoll_kbd
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    bnez    t0, .Lpoll_kbd

    andi    t1, a0, KEY_EVENT_CODE_MASK     /* keycode */
    li      t2, KEY_ESC
    bne     t1, t2, .Lkbd_check_clear
#ifdef PAINT_DOS_EXE
    j       .Lpaint_exit
#else
    li      a7, BIOS_SYS_REBOOT
    ecall
#endif

.Lkbd_check_clear:
    li      t2, KEY_BACKSPACE
    bne     t1, t2, .Lkbd_check_help
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b
    j       .Lpoll_kbd

.Lkbd_check_help:
    li      t2, KEY_F1
    bne     t1, t2, .Lpoll_kbd

    /* Show help screen, then refresh mouse position with stroke inactive */
    mv      a0, s3
    call    show_help_screen
    li      a7, BIOS_MOUSE_STATE
    ecall
    mv      s0, a1
    mv      s1, a2
    li      s4, 0
    mv      s5, s0
    mv      s6, s1
    j       .Lframe_sync

    /* 2. Drain all queued mouse position & scroll-wheel events */
.Lpoll_pos:
    li      a7, BIOS_MOUSE_POS_TRY_READ
    ecall
    bltz    a0, .Lpoll_btn

    /* a1 = x, a2 = y, a3 = dx, a4 = dy, a5 = signed dwheel */
    mv      s0, a1
    mv      s1, a2

    /* Wheel up (dwheel > 0) increases brush size; wheel down (< 0) decreases */
    beqz    a5, .Lpos_check_draw
    add     s2, s2, a5
    bgez    s2, 1f
    li      s2, 0
1:
    li      t0, BRUSH_COUNT - 1
    ble     s2, t0, .Lpos_check_draw
    mv      s2, t0

.Lpos_check_draw:
    beqz    s4, .Lpoll_pos
    mv      a0, s5
    mv      a1, s6
    mv      a2, s0
    mv      a3, s1
    mv      a4, s2
    mv      a5, s3
    call    draw_brush_line
    mv      s5, s0
    mv      s6, s1
    j       .Lpoll_pos

    /* 2. Drain all queued mouse button transition events */
.Lpoll_btn:
    li      a7, BIOS_MOUSE_BUTTON_TRY_READ
    ecall
    bltz    a0, .Lframe_sync

    /* a0 = btn_event, a1 = x, a2 = y */
    mv      s0, a1
    mv      s1, a2
    andi    t0, a0, MOUSE_EVENT_BTN_MASK
    li      t1, MOUSE_EVENT_DOWN_BIT
    and     t1, a0, t1

    /* Right button press toggles Pencil <-> Eraser */
    andi    t2, t0, MOUSE_BTN_RIGHT
    beqz    t2, .Lcheck_left_btn
    beqz    t1, .Lpoll_btn
    xori    s3, s3, 1
    mv      a0, s3
    call    draw_tool_label
    j       .Lpoll_btn

.Lcheck_left_btn:
    andi    t2, t0, MOUSE_BTN_LEFT
    beqz    t2, .Lpoll_btn
    beqz    t1, .Lleft_up

    /* Left button pressed: begin stroke and stamp brush at click point */
    li      s4, 1
    mv      s5, s0
    mv      s6, s1
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    mv      a3, s3
    call    stamp_brush
    j       .Lpoll_btn

.Lleft_up:
    li      s4, 0
    j       .Lpoll_btn

    /* 3. Update Sprite 0 cursor and pace to 60 Hz VSYNC */
.Lframe_sync:
    mv      a0, s0
    mv      a1, s1
    mv      a2, s2
    call    update_cursor_sprite

    li      a7, BIOS_VIDEO_WAIT_VSYNC
    ecall
    j       main_loop

#ifdef PAINT_DOS_EXE
.Lpaint_exit:
    /* Clear bitmap framebuffer and disable all sprites before returning to DOS */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b

    li      t0, VIDEO_SPRITE_OAM_BASE
    li      t1, VIDEO_SPRITE_OAM_BASE + VIDEO_SPRITE_OAM_SIZE
2:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 2b

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall

    lw      s6, 0(sp)
    lw      s5, 4(sp)
    lw      s4, 8(sp)
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    li      a0, 0
    ret
#endif
.size _start, . - _start

/* ============================================================================
 * init_brush_patterns()
 *   Copies BRUSH_COUNT 32-byte brush bitmaps from .rodata into both the pixel
 *   plane (+0x00) and mask plane (+0x20) of VIDEO_SPRITE_PAT_BASE[0..7].
 * ============================================================================ */
.section .text
.type init_brush_patterns, @function
init_brush_patterns:
    la      t0, brush_bitmaps               /* src pointer (32 B per brush) */
    li      t1, VIDEO_SPRITE_PAT_BASE       /* dst pattern base */
    li      t2, BRUSH_COUNT
.Lpat_loop:
    li      t3, 8                           /* 8 words = 32 bytes per plane */
.Lword_loop:
    lw      t4, 0(t0)
    sw      t4, SPRITE_PAT_PIXEL_OFF(t1)
    sw      t4, SPRITE_PAT_MASK_OFF(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t3, t3, -1
    bnez    t3, .Lword_loop

    addi    t1, t1, 32                      /* skip past mask plane to next pat */
    addi    t2, t2, -1
    bnez    t2, .Lpat_loop
    ret
.size init_brush_patterns, . - init_brush_patterns

/* ============================================================================
 * draw_tool_label(a0 = tool_mode)
 *   Writes "Pencil" (mode 0) or "Eraser" (mode 1) at (LABEL_COL, LABEL_ROW).
 * ============================================================================ */
.type draw_tool_label, @function
draw_tool_label:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    li      a0, LABEL_COL
    li      a1, LABEL_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    la      a0, str_pencil
    beqz    s0, 1f
    la      a0, str_eraser
1:
    li      a7, BIOS_TEXT_PUTS
    ecall

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size draw_tool_label, . - draw_tool_label

/* ============================================================================
 * draw_normal_overlay(a0 = tool_mode)
 *   Draws the title, active tool label, and bottom-right help hint.
 * ============================================================================ */
.type draw_normal_overlay, @function
draw_normal_overlay:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    li      a0, TITLE_COL
    li      a1, TITLE_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_title
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, HELP_HINT_COL
    li      a1, HELP_HINT_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_help_hint
    li      a7, BIOS_TEXT_PUTS
    ecall

    mv      a0, s0
    call    draw_tool_label

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size draw_normal_overlay, . - draw_normal_overlay

/* ============================================================================
 * draw_multiline_at(a0 = start_col, a1 = start_row, a2 = cstr_ptr)
 *   Prints a NUL-terminated multiline string starting at (start_col, start_row)
 *   with every '\n' advancing to (start_col, cur_row + 1).
 * ============================================================================ */
.type draw_multiline_at, @function
draw_multiline_at:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)
    sw      s2, 0(sp)

    mv      s0, a0                          /* start_col */
    mv      s1, a1                          /* cur_row */
    mv      s2, a2                          /* src ptr */

    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

.Lml_loop:
    lbu     a0, 0(s2)
    beqz    a0, .Lml_done
    addi    s2, s2, 1

    li      t0, '\n'
    bne     a0, t0, .Lml_putc
    addi    s1, s1, 1
    mv      a0, s0
    mv      a1, s1
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    j       .Lml_loop

.Lml_putc:
    li      a7, BIOS_TEXT_PUTC
    ecall
    j       .Lml_loop

.Lml_done:
    lw      s2, 0(sp)
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size draw_multiline_at, . - draw_multiline_at

/* ============================================================================
 * show_help_screen(a0 = tool_mode)
 *   Disables bitmap and sprite layers, clears text, renders str_help_screen at
 *   (HELP_TEXT_COL, HELP_TEXT_ROW), waits for ESC, and restores the paint view.
 * ============================================================================ */
.type show_help_screen, @function
show_help_screen:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0                          /* preserve tool_mode */

    /* Disable bitmap and sprite layers (keep text layer enabled) */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_HELP_ONLY
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      a0, HELP_TEXT_COL
    li      a1, HELP_TEXT_ROW
    la      a2, str_help_screen
    call    draw_multiline_at

    /* Block until ESC is pressed */
.Lhelp_wait:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, .Lhelp_wait
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    bnez    t0, .Lhelp_wait
    andi    t1, a0, KEY_EVENT_CODE_MASK
    li      t2, KEY_ESC
    bne     t1, t2, .Lhelp_wait

    /* Restore text overlay and re-enable bitmap + sprites */
    li      a7, BIOS_TEXT_CLEAR
    ecall

    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_NORMAL
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    mv      a0, s0
    call    draw_normal_overlay

    /* Discard any mouse/keyboard events queued while viewing help */
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size show_help_screen, . - show_help_screen

/* ============================================================================
 * update_cursor_sprite(a0 = cur_x, a1 = cur_y, a2 = brush_idx)
 *   Positions Hardware Sprite 0 centered on (cur_x, cur_y) using the current
 *   brush pattern in XOR blend mode (visible over both black and white).
 * ============================================================================ */
.type update_cursor_sprite, @function
update_cursor_sprite:
    addi    t0, a0, -BRUSH_HOTSPOT          /* signed spr_x = cur_x - 7 */
    addi    t1, a1, -BRUSH_HOTSPOT          /* signed spr_y = cur_y - 7 */
    slli    t0, t0, 16
    srli    t0, t0, 16                      /* zero-extend low 16 bits */
    slli    t1, t1, 16
    or      t0, t0, t1                      /* packed [spr_y:16 | spr_x:16] */

    li      t2, VIDEO_SPRITE_OAM_BASE
    sw      t0, SPRITE_OAM_OFF_X(t2)        /* atomic (x, y) update */
    sb      a2, SPRITE_OAM_OFF_PAT(t2)
    li      t3, SPRITE_FLAG_ENABLE | SPRITE_BLEND_XOR
    sb      t3, SPRITE_OAM_OFF_FLAGS(t2)
    ret
.size update_cursor_sprite, . - update_cursor_sprite

/* ============================================================================
 * stamp_brush(a0 = cx, a1 = cy, a2 = brush_idx, a3 = tool_mode)
 *   Stamps the 16x16 brush pattern centered at (cx, cy) onto FRAMEBUF:
 *     - tool_mode == 0 (Pencil): OR pixels (set white)
 *     - tool_mode == 1 (Eraser): AND-NOT pixels (clear black)
 *   Clips cleanly to [0..639] x [0..479]. Leaf function (no stack usage).
 * ============================================================================ */
.type stamp_brush, @function
stamp_brush:
    addi    a0, a0, -BRUSH_HOTSPOT          /* x0 = cx - 7 (-7..632) */
    addi    a1, a1, -BRUSH_HOTSPOT          /* y0 = cy - 7 (-7..472) */
    slli    a2, a2, 6
    li      t0, VIDEO_SPRITE_PAT_BASE
    add     a2, a2, t0                      /* pat_ptr = SPRITE_PAT[brush].pix */

    /* Precompute horizontal clipping & byte alignment for all 16 rows:
     *   a4 = rshift    (right-shift to clip left edge when x0 < 0)
     *   a5 = clip_mask (bitmask to clip right edge when x0 + 16 > 640)
     *   a6 = byte_idx  (starting framebuffer byte column 0..79)
     *   a7 = bit_off   (starting bit offset 0..7 within byte_idx) */
    bgez    a0, .Lx_nonneg
    neg     a4, a0                          /* rshift = -x0 (1..7) */
    li      a5, 0xFFFF
    li      a6, 0
    li      a7, 0
    j       .Lrows_start

.Lx_nonneg:
    li      a4, 0
    li      t0, VIDEO_WIDTH - SPRITE_WIDTH  /* 624 */
    ble     a0, t0, .Lx_no_rclip
    li      t1, VIDEO_WIDTH
    sub     t1, t1, a0                      /* keep = 640 - x0 (1..15) */
    li      t2, 1
    sll     t2, t2, t1
    addi    a5, t2, -1                      /* clip_mask = (1 << keep) - 1 */
    j       .Lx_align
.Lx_no_rclip:
    li      a5, 0xFFFF
.Lx_align:
    srli    a6, a0, 3                       /* byte_idx = x0 >> 3 */
    andi    a7, a0, 7                       /* bit_off  = x0 & 7 */

.Lrows_start:
    li      t0, SPRITE_HEIGHT               /* 16 rows */
.Lrow_loop:
    li      t1, VIDEO_HEIGHT
    bgeu    a1, t1, .Lrow_next              /* skip if y < 0 or y >= 480 */

    lhu     t2, 0(a2)                       /* 16-bit brush row (LSB = left) */
    beqz    t2, .Lrow_next

    srl     t2, t2, a4                      /* clip left */
    and     t2, t2, a5                      /* clip right */
    beqz    t2, .Lrow_next
    sll     t2, t2, a7                      /* align to bit_off (up to 23 b) */

    /* dst = VIDEO_FRAMEBUF_BASE + y * 80 + byte_idx */
    slli    t3, a1, 6                       /* y * 64 */
    slli    t4, a1, 4                       /* y * 16 */
    add     t3, t3, t4                      /* y * 80 */
    li      t4, VIDEO_FRAMEBUF_BASE
    add     t3, t3, t4
    add     t3, t3, a6                      /* + byte_idx */

    bnez    a3, .Lrow_erase

    /* Pencil: OR up to 3 bytes into FRAMEBUF */
    andi    t4, t2, 0xFF
    beqz    t4, 1f
    lbu     t5, 0(t3)
    or      t5, t5, t4
    sb      t5, 0(t3)
1:
    srli    t4, t2, 8
    andi    t4, t4, 0xFF
    beqz    t4, 2f
    lbu     t5, 1(t3)
    or      t5, t5, t4
    sb      t5, 1(t3)
2:
    srli    t4, t2, 16
    andi    t4, t4, 0xFF
    beqz    t4, .Lrow_next
    lbu     t5, 2(t3)
    or      t5, t5, t4
    sb      t5, 2(t3)
    j       .Lrow_next

.Lrow_erase:
    /* Eraser: AND-NOT up to 3 bytes in FRAMEBUF */
    andi    t4, t2, 0xFF
    beqz    t4, 1f
    lbu     t5, 0(t3)
    not     t4, t4
    and     t5, t5, t4
    sb      t5, 0(t3)
1:
    srli    t4, t2, 8
    andi    t4, t4, 0xFF
    beqz    t4, 2f
    lbu     t5, 1(t3)
    not     t4, t4
    and     t5, t5, t4
    sb      t5, 1(t3)
2:
    srli    t4, t2, 16
    andi    t4, t4, 0xFF
    beqz    t4, .Lrow_next
    lbu     t5, 2(t3)
    not     t4, t4
    and     t5, t5, t4
    sb      t5, 2(t3)

.Lrow_next:
    addi    a2, a2, 2
    addi    a1, a1, 1
    addi    t0, t0, -1
    bnez    t0, .Lrow_loop
    ret
.size stamp_brush, . - stamp_brush

/* ============================================================================
 * draw_brush_line(a0=x0, a1=y0, a2=x1, a3=y1, a4=brush_idx, a5=tool_mode)
 *   Stamps the current brush along every pixel from (x0, y0) to (x1, y1)
 *   using Bresenham's line algorithm so fast mouse drags leave solid strokes.
 * ============================================================================ */
.type draw_brush_line, @function
draw_brush_line:
    addi    sp, sp, -48
    sw      ra, 44(sp)
    sw      s0, 40(sp)
    sw      s1, 36(sp)
    sw      s2, 32(sp)
    sw      s3, 28(sp)
    sw      s4, 24(sp)
    sw      s5, 20(sp)
    sw      s6, 16(sp)
    sw      s7, 12(sp)
    sw      s8,  8(sp)
    sw      s9,  4(sp)
    sw      s10, 0(sp)

    mv      s0, a0                          /* x */
    mv      s1, a1                          /* y */
    mv      s2, a2                          /* x1 */
    mv      s3, a3                          /* y1 */
    mv      s4, a4                          /* brush_idx */
    mv      s5, a5                          /* tool_mode */

    /* dx = abs(x1 - x0), sx = (x0 < x1) ? 1 : -1 */
    sub     s6, s2, s0
    li      s8, 1
    bgez    s6, 1f
    neg     s6, s6
    li      s8, -1
1:
    /* dy = -abs(y1 - y0), sy = (y0 < y1) ? 1 : -1 */
    sub     s7, s3, s1
    li      s9, 1
    bgez    s7, 2f
    neg     s7, s7
    li      s9, -1
2:
    neg     s7, s7                          /* s7 = -abs(y1 - y0) <= 0 */
    add     s10, s6, s7                     /* err = dx + dy */

.Lline_loop:
    mv      a0, s0
    mv      a1, s1
    mv      a2, s4
    mv      a3, s5
    call    stamp_brush

    bne     s0, s2, .Lline_step
    beq     s1, s3, .Lline_done

.Lline_step:
    slli    t0, s10, 1                      /* e2 = 2 * err */
    blt     t0, s7, 3f                      /* if (e2 >= dy) */
    add     s10, s10, s7                    /*   err += dy */
    add     s0, s0, s8                      /*   x += sx */
3:
    bgt     t0, s6, .Lline_loop             /* if (e2 <= dx) */
    add     s10, s10, s6                    /*   err += dx */
    add     s1, s1, s9                      /*   y += sy */
    j       .Lline_loop

.Lline_done:
    lw      s10, 0(sp)
    lw      s9,  4(sp)
    lw      s8,  8(sp)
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
.size draw_brush_line, . - draw_brush_line

/* ============================================================================
 * Read-Only Data: Tool Labels & 8 Centered Circular 16x16 Brush Bitmaps
 * ============================================================================ */
.section .rodata

str_title:
    .asciz  "Oasis32 Paint demo"
str_help_hint:
    .asciz  "F1 for help"
str_pencil:
    .asciz  "Pencil"
str_eraser:
    .asciz  "Eraser"

str_help_screen:
    .ascii  "Oasis32 Paint demo\n"
    .ascii  "\n\n"
    .ascii  "Left click: Draw with current tool\n\n"
    .ascii  "Right click: Toggle tool (Pencil/Eraser)\n\n"
    .ascii  "Scroll up: Increase brush size\n\n"
    .ascii  "Scroll down: Decrease brush size\n\n"
    .ascii  "Backspace: Clear drawing\n\n"
    .ascii  "F1: This help screen\n\n"
    .ascii  "ESC: Quit\n\n"
    .ascii  "\n\n"
    .asciz  "(ESC to leave this help screen)"

.balign 4
brush_bitmaps:
    /* Brush 0: 1x1 pixel centered at (7, 7) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row ".......#........"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 1: 3x3 circle centered at (7, 7) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row ".......#........"
    brush_row "......###......."
    brush_row ".......#........"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 2: 5x5 circle centered at (7, 7) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "......###......."
    brush_row ".....#####......"
    brush_row ".....#####......"
    brush_row ".....#####......"
    brush_row "......###......."
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 3 (default): 7x7 circle centered at (7, 7) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "......###......."
    brush_row ".....#####......"
    brush_row "....#######....."
    brush_row "....#######....."
    brush_row "....#######....."
    brush_row ".....#####......"
    brush_row "......###......."
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 4: 9x9 circle centered at (7, 7) */
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row ".....#####......"
    brush_row "....#######....."
    brush_row "...#########...."
    brush_row "...#########...."
    brush_row "...#########...."
    brush_row "...#########...."
    brush_row "...#########...."
    brush_row "....#######....."
    brush_row ".....#####......"
    brush_row "................"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 5: 11x11 circle centered at (7, 7) */
    brush_row "................"
    brush_row "................"
    brush_row ".....#####......"
    brush_row "....#######....."
    brush_row "...#########...."
    brush_row "..###########..."
    brush_row "..###########..."
    brush_row "..###########..."
    brush_row "..###########..."
    brush_row "..###########..."
    brush_row "...#########...."
    brush_row "....#######....."
    brush_row ".....#####......"
    brush_row "................"
    brush_row "................"
    brush_row "................"

    /* Brush 6: 13x13 circle centered at (7, 7) */
    brush_row "................"
    brush_row ".....#####......"
    brush_row "...#########...."
    brush_row "..###########..."
    brush_row "..###########..."
    brush_row ".#############.."
    brush_row ".#############.."
    brush_row ".#############.."
    brush_row ".#############.."
    brush_row ".#############.."
    brush_row "..###########..."
    brush_row "..###########..."
    brush_row "...#########...."
    brush_row ".....#####......"
    brush_row "................"
    brush_row "................"

    /* Brush 7: 16x16 circle filling the entire sprite */
    brush_row ".....######....."
    brush_row "...##########..."
    brush_row "..############.."
    brush_row ".##############."
    brush_row ".##############."
    brush_row "################"
    brush_row "################"
    brush_row "################"
    brush_row "################"
    brush_row "################"
    brush_row "################"
    brush_row ".##############."
    brush_row ".##############."
    brush_row "..############.."
    brush_row "...##########..."
    brush_row ".....######....."
