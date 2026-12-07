# Bootable Disks (`disks/`)

Standalone bare-metal RISC-V programs that build into CRC-stamped `.oasis32-boot` boot images (and DOS `.oasis32-exe` executables) loadable from SD card or over `UART0` serial.

Every program under `disks/` targets strictly the public Oasis32 ABI (`include/abi/` and `include/ld/`) as documented in [`docs/helpfiles/toc.txt`](../docs/helpfiles/toc.txt), with no dependencies on `internal/`. Each subdirectory defines its own CMake target via `oasis32_add_disk_executable` or `oasis32_add_dos_executable`.
