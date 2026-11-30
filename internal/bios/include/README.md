# BIOS Private Headers (`internal/bios/include/`)

Private `#define` headers visible exclusively to the Stage-1 BIOS build (never exposed to `disks/`).

Contains internal BIOS SRAM/USB-DPRAM driver state layouts, Flash/PICOBIN metadata constants, clock/baud/DMA tuning parameters, and RP2350 hardware definitions under `hw/`.
