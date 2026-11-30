# BIOS Embedded Assets (`internal/bios/assets/`)

Source 640×480 monochrome bitmaps converted at build time (via `cmake/bmp_to_fb.py`) into raw 38,400-byte 1 bpp framebuffer blobs embedded directly in the Stage-1 BIOS Flash `.rodata` (such as the boot splash screen and boot menu background).
