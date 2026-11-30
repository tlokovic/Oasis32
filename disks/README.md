# Bootable Disks (`disks/`)

Standalone bare-metal RISC-V programs that build into CRC-stamped `.oa32` disk images loadable from SD card or over `UART0` serial.

Every program under `disks/` targets strictly the public Oasis32 ABI (`include/abi/` and `include/ld/`) as documented in [`docs/ProgrammersReference.md`](../docs/ProgrammersReference.md), with no dependencies on `internal/`. Each subdirectory defines its own CMake disk target via `oasis32_add_disk_executable`.
