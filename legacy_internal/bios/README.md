# Oasis32 Flash-resident BIOS (`internal/bios/`)

The Flash-resident bare-metal RISC-V System ROM and bootloader for Oasis32, compiled with zero third-party libraries, SDKs, or C runtime into a flashable `.uf2` image (`oasis32_bios`).

It brings up the RP2350 clocks and peripherals, launches the Core 1 Video Coprocessor, hosts the resident `ecall` BIOS service drivers, presents the startup splash and boot menu, and loads user boot images (`.oasis32-boot`) from SD card or `UART0` serial.
