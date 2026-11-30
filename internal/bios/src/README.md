# BIOS Assembly Sources (`internal/bios/src/`)

Modular bare-metal RISC-V assembly (`.S`) modules implementing the Stage-1 BIOS: reset bring-up, clock/PLL initialization, Core 1 HSTX Video Coprocessor, peripheral drivers (UART0, CH9350 HID keyboard/mouse, SPI0 SD card, timer, PWM piezo, LEDs, text console), vectored `mtvec` / `ecall` dispatch, boot splash and menu, and Stage-1 SD/serial loaders.
