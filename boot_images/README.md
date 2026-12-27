# Bootable Disks (`disks/`)

Standalone bare-metal RISC-V programs that build into CRC-stamped `.obt` boot images (and DOS `.oex` executables) loadable from SD card or over serial.

Every program under `disks/` targets strictly the public Oasis32 ABI (`include/abi/` and `include/ld/`) as documented in [`docs/helpfiles/toc.txt`](../docs/helpfiles/toc.txt), with no dependencies on `internal/`. Each subdirectory defines its own CMake target via `oasis32_add_disk_executable` or `oasis32_add_dos_executable`.
