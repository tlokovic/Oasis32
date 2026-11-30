/*
 * ============================================================================
 * Oasis32 MultiBoot — Embedded Menu Background Bitmap (640x480 1 bpp)
 * ============================================================================
 * Reuses internal/bios/assets/boot_menu_background.bmp converted to 38,400-byte raw 1 bpp
 * framebuffer format by cmake/bmp_to_fb.py.
 * ============================================================================
 */

.section .rodata, "a"
.balign 4

.global mb_menu_bg_fb
.type mb_menu_bg_fb, @object
mb_menu_bg_fb:
    .incbin "boot_menu_background.bin"
.size mb_menu_bg_fb, . - mb_menu_bg_fb
