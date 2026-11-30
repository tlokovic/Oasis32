/*
 * ============================================================================
 * Oasis32 Stage-1 BIOS â€” Embedded Boot Menu Background (640x480 1 bpp)
 * ============================================================================
 * Embeds `boot_menu_background.bin` (38,400 bytes, top-down, LSB-left, 1=white)
 * generated at build time from `internal/bios/assets/boot_menu_background.bmp` by
 * `cmake/bmp_to_fb.py`.
 *
 * Placed in XIP Flash `.rodata` (4-byte aligned for word-copy into
 * VIDEO_FRAMEBUF_BASE by `internal/bios/src/main.S`).
 * ============================================================================
 */

.section .rodata, "a"
.balign 4

.global bios_boot_menu_bg_fb
.type bios_boot_menu_bg_fb, @object
bios_boot_menu_bg_fb:
    .incbin "boot_menu_background.bin"
.size bios_boot_menu_bg_fb, . - bios_boot_menu_bg_fb
