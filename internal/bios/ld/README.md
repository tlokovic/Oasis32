# BIOS Linker Template (`internal/bios/ld/`)

Preprocessed linker script template (`.ld.S`) for the Flash-resident Stage-1 BIOS (`oasis32_bios`).

Maps the XIP Flash entry vector, `PICOBIN` `IMAGE_DEF` block (within the Boot ROM's initial 4 KB scan window), vectored `mtvec` table, read-only assets, and private Scratchpad/USB-DPRAM stack and state symbols while leaving Main SRAM untouched for Stage-2 software.
