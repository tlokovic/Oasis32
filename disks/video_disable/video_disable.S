/*
 * ============================================================================
 * Oasis32 Stage-2 Disk — Per-Layer Video Disable Test (video_disable)
 * ============================================================================
 * Interactive test disk for VIDEO_CTRL_FLAGS_OFF per-layer disable bits:
 *   - Layer 1 (Bitmap):       Outer screen border + central 256x160 checkerboard
 *   - Layer 2 (Low Sprites):  4 opaque bordered boxes behind the text layer
 *   - Layer 3 (Text+Cursor):  Menu with live [ON ]/[OFF] status, overlapping
 *                             sample text banner, and blinking hardware cursor
 *   - Layer 4 (High Sprites): 4 opaque diamonds floating above text & bitmap
 *
 * Controls:
 *   1   - Toggle VIDEO_CTRL_DISABLE_BITMAP_BIT
 *   2   - Toggle VIDEO_CTRL_DISABLE_SPRITES_BEHIND_BIT
 *   3   - Toggle VIDEO_CTRL_DISABLE_TEXT_BIT
 *   4   - Toggle VIDEO_CTRL_DISABLE_SPRITES_FRONT_BIT
 *   ESC - Quit (BIOS_SYS_REBOOT)
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"

.section .text.entry, "ax"
.global _start

_start:
    /* 1. Draw Layer 1 (Bitmap FRAMEBUF): outer 1 px border + central checkerboard */
    call    draw_bitmap_layer

    /* 2. Load Sprite Patterns 0 (low) and 1 (high) and populate OAM slots 0..7 */
    call    init_sprite_layers

    /* 3. Draw Layer 3 (Text Overlay + Reverse Header + Overlapping Banner + Cursor) */
    call    draw_text_layer

    /* Keep live copy of VIDEO_CTRL flags in s0 (starts with LATCH_OAM = 1) */
    li      s0, VIDEO_CTRL_LATCH_OAM_BIT
    li      t0, VIDEO_CTRL_BASE
    sw      s0, VIDEO_CTRL_FLAGS_OFF(t0)
    call    update_status_tags

    /* 4. Interactive keyboard loop */
.Lmain_loop:
    li      a7, BIOS_KEYBOARD_READ
    ecall

    /* Act only on fresh key-down events (ignore releases & typematic repeats) */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t1, a0, t0
    beqz    t1, .Lmain_loop
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t1, a0, t0
    bnez    t1, .Lmain_loop

    andi    t0, a0, KEY_EVENT_CODE_MASK

    li      t1, KEY_1
    beq     t0, t1, .Ltoggle_bitmap
    li      t1, KEY_2
    beq     t0, t1, .Ltoggle_low_spr
    li      t1, KEY_3
    beq     t0, t1, .Ltoggle_text
    li      t1, KEY_4
    beq     t0, t1, .Ltoggle_high_spr
    li      t1, KEY_ESC
    beq     t0, t1, .Lquit
    j       .Lmain_loop

.Ltoggle_bitmap:
    xori    s0, s0, VIDEO_CTRL_DISABLE_BITMAP_BIT
    j       .Lapply_ctrl

.Ltoggle_low_spr:
    xori    s0, s0, VIDEO_CTRL_DISABLE_SPRITES_BEHIND_BIT
    j       .Lapply_ctrl

.Ltoggle_text:
    xori    s0, s0, VIDEO_CTRL_DISABLE_TEXT_BIT
    j       .Lapply_ctrl

.Ltoggle_high_spr:
    xori    s0, s0, VIDEO_CTRL_DISABLE_SPRITES_FRONT_BIT

.Lapply_ctrl:
    li      t0, VIDEO_CTRL_BASE
    sw      s0, VIDEO_CTRL_FLAGS_OFF(t0)
    call    update_status_tags
    j       .Lmain_loop

.Lquit:
    li      a7, BIOS_SYS_REBOOT
    ecall
    j       .Lquit

/* ----------------------------------------------------------------------------
 * draw_bitmap_layer(): 1 px outer border (0,0)-(639,479) + 256x160 checkerboard
 * ---------------------------------------------------------------------------- */
.type draw_bitmap_layer, @function
draw_bitmap_layer:
    /* Top border (y = 0) and bottom border (y = 479): 20 words of 0xFFFFFFFF */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + (479 * VIDEO_STRIDE_BYTES)
    li      t2, -1
    li      t3, VIDEO_STRIDE_WORDS
1:
    sw      t2, 0(t0)
    sw      t2, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t3, t3, -1
    bnez    t3, 1b

    /* Left (x = 0, bit 0) and right (x = 639, bit 7 of byte 79) borders */
    li      t0, VIDEO_FRAMEBUF_BASE + VIDEO_STRIDE_BYTES
    li      t1, VIDEO_FRAMEBUF_BASE + (479 * VIDEO_STRIDE_BYTES)
    li      t2, 0x01
    li      t3, 0x80
2:
    sb      t2, 0(t0)
    sb      t3, 79(t0)
    addi    t0, t0, VIDEO_STRIDE_BYTES
    bltu    t0, t1, 2b

    /* Central 256x160 checkerboard: y = 200..359, x = 192..447 (byte offs 24..55) */
    li      t0, 200                         /* y */
    li      t1, 360                         /* y_end */
    li      t2, VIDEO_STRIDE_BYTES
3:
    srli    t3, t0, 2
    andi    t3, t3, 1
    li      t4, 0x0F0F0F0F
    beqz    t3, 4f
    li      t4, 0xF0F0F0F0
4:
    mul     t5, t0, t2
    li      t6, VIDEO_FRAMEBUF_BASE + 24
    add     t5, t5, t6                      /* &FRAMEBUF[y * 80 + 24] */
    li      t6, 8                           /* 8 words = 256 pixels */
5:
    sw      t4, 0(t5)
    addi    t5, t5, 4
    addi    t6, t6, -1
    bnez    t6, 5b

    addi    t0, t0, 1
    bltu    t0, t1, 3b
    ret
.size draw_bitmap_layer, . - draw_bitmap_layer

/* ----------------------------------------------------------------------------
 * init_sprite_layers(): Copy Pattern 0 (low) & Pattern 1 (high) into
 *   VIDEO_SPRITE_PAT_BASE and configure 4 low + 4 high sprites in SPRITE_OAM.
 * ---------------------------------------------------------------------------- */
.type init_sprite_layers, @function
init_sprite_layers:
    /* Copy 128 bytes (2 x 64-byte patterns) from .rodata -> VIDEO_SPRITE_PAT_BASE */
    la      t0, sprite_patterns
    li      t1, VIDEO_SPRITE_PAT_BASE
    li      t2, 32                          /* 32 words = 128 bytes */
1:
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t2, t2, -1
    bnez    t2, 1b

    /* Copy 8 OAM entries (8 x 8 = 64 bytes = 16 words) -> VIDEO_SPRITE_OAM_BASE */
    la      t0, sprite_oam_init
    li      t1, VIDEO_SPRITE_OAM_BASE
    li      t2, 16
2:
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    addi    t2, t2, -1
    bnez    t2, 2b
    ret
.size init_sprite_layers, . - init_sprite_layers

/* ----------------------------------------------------------------------------
 * draw_text_layer(): Print title, controls menu, overlapping Layer 3 banner,
 *   and enable blinking hardware cursor so disabling Layer 3 hides both.
 * ---------------------------------------------------------------------------- */
.type draw_text_layer, @function
draw_text_layer:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    li      a7, BIOS_TEXT_CLEAR
    ecall

    /* Reverse-video title bar at (2, 2) */
    li      a0, TEXT_ATTR_REVERSE
    li      a7, BIOS_TEXT_SET_ATTR
    ecall
    li      a0, 2
    li      a1, 2
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_title
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Normal attribute for menu items */
    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    li      a0, 2
    li      a1, 4
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_opt1
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, 2
    li      a1, 5
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_opt2
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, 2
    li      a1, 6
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_opt3
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, 2
    li      a1, 7
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_opt4
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, 2
    li      a1, 8
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_opt_esc
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Overlapping Layer 3 sample banner across the central bitmap & sprites (row 34) */
    li      a0, 25
    li      a1, 34
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_layer3_banner
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Enable blinking hardware cursor at (2, 10) (30 frames = 0.5 s half-period) */
    li      a0, 2
    li      a1, 10
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    li      a0, 1
    li      a1, 30
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size draw_text_layer, . - draw_text_layer

/* ----------------------------------------------------------------------------
 * update_status_tags(): Redraw [ON ] / [OFF] indicators on rows 4..7 based on
 *   s0 (VIDEO_CTRL flags), then park blinking cursor back at (2, 10).
 * ---------------------------------------------------------------------------- */
.type update_status_tags, @function
update_status_tags:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    /* Row 4: Bitmap */
    li      a0, 27
    li      a1, 4
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    andi    t0, s0, VIDEO_CTRL_DISABLE_BITMAP_BIT
    la      a0, str_on
    beqz    t0, 1f
    la      a0, str_off
1:
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Row 5: Low Sprites */
    li      a0, 27
    li      a1, 5
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    andi    t0, s0, VIDEO_CTRL_DISABLE_SPRITES_BEHIND_BIT
    la      a0, str_on
    beqz    t0, 2f
    la      a0, str_off
2:
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Row 6: Text */
    li      a0, 27
    li      a1, 6
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    andi    t0, s0, VIDEO_CTRL_DISABLE_TEXT_BIT
    la      a0, str_on
    beqz    t0, 3f
    la      a0, str_off
3:
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Row 7: High Sprites */
    li      a0, 27
    li      a1, 7
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    andi    t0, s0, VIDEO_CTRL_DISABLE_SPRITES_FRONT_BIT
    la      a0, str_on
    beqz    t0, 4f
    la      a0, str_off
4:
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Park blinking cursor back at (2, 10) */
    li      a0, 2
    li      a1, 10
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size update_status_tags, . - update_status_tags

/* ============================================================================
 * Read-Only Data: Strings, Sprite Patterns & OAM Table
 * ============================================================================ */
.section .rodata

str_title:          .asciz " Oasis32 Per-Layer Video Disable Test "
str_opt1:           .asciz "1: disable bitmap"
str_opt2:           .asciz "2: disable low sprites"
str_opt3:           .asciz "3: disable text"
str_opt4:           .asciz "4: disable high sprites"
str_opt_esc:        .asciz "ESC: quit"
str_on:             .asciz "[ON ]"
str_off:            .asciz "[OFF]"
str_layer3_banner:  .asciz "=== LAYER 3: TEXT OVERLAY ==="

.p2align 2
sprite_patterns:
    /* Pattern 0 (Low / Behind-Text Sprite): 16x16 opaque white square w/ 2 px black border */
    /* Pixel plane (16 x uint16_t) */
    .half 0x0000, 0x0000, 0x3FFC, 0x3FFC, 0x3FFC, 0x3FFC, 0x3FFC, 0x3FFC
    .half 0x3FFC, 0x3FFC, 0x3FFC, 0x3FFC, 0x3FFC, 0x3FFC, 0x0000, 0x0000
    /* Mask plane (16 x uint16_t) */
    .half 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF
    .half 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF, 0xFFFF

    /* Pattern 1 (High / In-Front Sprite): 16x16 opaque white diamond w/ 1 px black outline */
    /* Pixel plane (16 x uint16_t) */
    .half 0x0000, 0x0180, 0x03C0, 0x07E0, 0x0FF0, 0x1FF8, 0x3FFC, 0x7FFE
    .half 0x7FFE, 0x3FFC, 0x1FF8, 0x0FF0, 0x07E0, 0x03C0, 0x0180, 0x0000
    /* Mask plane (16 x uint16_t) */
    .half 0x0180, 0x03C0, 0x07E0, 0x0FF0, 0x1FF8, 0x3FFC, 0x7FFE, 0xFFFF
    .half 0xFFFF, 0x7FFE, 0x3FFC, 0x1FF8, 0x0FF0, 0x07E0, 0x03C0, 0x0180

.p2align 2
sprite_oam_init:
    /* Slots 0..3: High / In-Front Sprites (Pattern 1, BEHIND_TEXT = 0) */
    /* Slot 0: (280, 268) — floats directly over Layer 3 text banner */
    .half 280, 268
    .byte 1, (SPRITE_FLAG_ENABLE | SPRITE_BLEND_OPAQUE), 0, 0
    /* Slot 1: (360, 268) — floats directly over Layer 3 text banner */
    .half 360, 268
    .byte 1, (SPRITE_FLAG_ENABLE | SPRITE_BLEND_OPAQUE), 0, 0
    /* Slot 2: (224, 312) — over bitmap checkerboard */
    .half 224, 312
    .byte 1, (SPRITE_FLAG_ENABLE | SPRITE_BLEND_OPAQUE), 0, 0
    /* Slot 3: (464, 268) — right of bitmap (visible even if bitmap & text are off) */
    .half 464, 268
    .byte 1, (SPRITE_FLAG_ENABLE | SPRITE_BLEND_OPAQUE), 0, 0

    /* Slots 4..7: Low / Behind-Text Sprites (Pattern 0, BEHIND_TEXT = 1) */
    /* Slot 4: (160, 268) — left of bitmap (visible even if bitmap & text are off) */
    .half 160, 268
    .byte 0, (SPRITE_FLAG_ENABLE | SPRITE_FLAG_BEHIND_TEXT | SPRITE_BLEND_OPAQUE), 0, 0
    /* Slot 5: (240, 268) — sits above bitmap and behind Layer 3 text banner */
    .half 240, 268
    .byte 0, (SPRITE_FLAG_ENABLE | SPRITE_FLAG_BEHIND_TEXT | SPRITE_BLEND_OPAQUE), 0, 0
    /* Slot 6: (320, 224) — over bitmap checkerboard */
    .half 320, 224
    .byte 0, (SPRITE_FLAG_ENABLE | SPRITE_FLAG_BEHIND_TEXT | SPRITE_BLEND_OPAQUE), 0, 0
    /* Slot 7: (400, 312) — over bitmap checkerboard */
    .half 400, 312
    .byte 0, (SPRITE_FLAG_ENABLE | SPRITE_FLAG_BEHIND_TEXT | SPRITE_BLEND_OPAQUE), 0, 0
