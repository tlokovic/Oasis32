# BIOS Private Headers (`internal/bios/include/`)

Private `#define` headers visible exclusively to the BIOS build (never exposed to `disks/`).

Contains internal BIOS SRAM/USB-DPRAM driver state layouts, Flash/PICOBIN metadata constants, clock/baud/DMA tuning parameters, and RP2350 hardware definitions under `hw/`.
