/*
 * ============================================================================
 * Oasis32 DOS — Startup ASCII Art Banner (`banner.S`)
 * ============================================================================
 * Embeds `disks/dos/banner.txt` verbatim via `.incbin` so the logo can be
 * edited as a plain text file with zero assembly escaping.
 * ============================================================================
 */

.section .rodata
.global dos_startup_banner
dos_startup_banner:
    .incbin "banner.txt"
    .byte   0x0A, 0x00                  /* trailing newline + NUL terminator */
