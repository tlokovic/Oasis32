# Building, Packaging & Deploying Oasis32 Images (Host Workflow)

This document covers host-side cross-compilation, CMake/CLI build workflows, DOS install-bundle packaging, and serial transfer tools for deploying images and files from a host PC to Oasis32.

For on-system architecture, memory map, BIOS/DOS ABIs, and binary formats, see the ASCII reference manual in [`docs/helpfiles/toc.txt`](helpfiles/toc.txt).

---

## 1. Toolchain & Required Flags

Oasis32 programs are cross-compiled on a host computer using a bare-metal 32-bit RISC-V GNU toolchain (`riscv32-pico-elf-gcc` or `riscv32-unknown-elf-gcc`, plus `objcopy` and `objdump`). Assembly source files use the uppercase `.S` extension so `gcc` runs the C preprocessor before assembling, allowing `#include "abi/..."` of the public headers.

### Required Compiler / Assembler Flags

| Flag | Purpose |
| :--- | :--- |
| `-march=rv32imac_zifencei` | Targets Oasis32's unprivileged RISC-V ISA (`docs/helpfiles/arch.txt`). |
| `-mabi=ilp32` | Selects the 32-bit integer calling convention (`ILP32`). |
| `-I<repo>/include` | Adds the public ABI header directory (`abi/memory_map.h`, `bios_abi.h`, `devices.h`, `keycodes.h`, `boot_header.h`). |

### Required Linker Flags

| Flag | Purpose |
| :--- | :--- |
| `-nostdlib -nostartfiles -nodefaultlibs` | Produces a pure bare-metal image with no C runtime or startup code. |
| `-Wl,--build-id=none` | Suppresses ELF build-ID note sections so `.boot_header` / `.dos_exe_header` and `.text` stay packed at exact offsets. |
| `-Wl,--gc-sections` | Strips unreferenced `.text.<fn>` sections. |
| `-Wl,-T,<script.ld>` | Links against preprocessed `include/ld/boot_image.ld.S` (for boot images) or `lib/dos/ld/dos_exe.ld.S` (for DOS executables). |

Because `.ld.S` linker script templates `#include` public ABI headers, preprocess them with `gcc -E -P -x c` before passing them to the linker.

---

## 2. Building Disk Images & DOS Executables

Regardless of build method, keep two entry-point rules in mind (`docs/helpfiles/boot.txt`, `docs/helpfiles/dos-abi.txt`):
1. Place `_start` in `.section .text.entry, "ax"` with `.global _start` so it lands at the load base and populates `entry_addr`.
2. Zero `[__bss_start, __bss_end)` at the start of `_start` if your program uses `.bss`.

### Option A: Project CMake Helpers (`cmake/oasis32.cmake`)

For standalone boot images under `disks/`:

```cmake
oasis32_add_disk_executable(my_app
    my_app.S
)
```

For DOS-hosted executables (returning to Oasis32 DOS):

```cmake
oasis32_add_dos_executable(my_tool
    my_tool.S
)
```

These helpers automatically:
- Link strictly against `oasis32_abi` (and `oasis32_dos_abi` for DOS executables) so user programs cannot depend on `internal/`.
- Preprocess the linker script template with header dependency tracking.
- Compile and link with the required flags, emitting `.elf`, `.map`, `.dis`, and `.size.txt` (with a console budget summary via `cmake/gen_size_report.py`).
- Flatten the ELF via `objcopy -Obinary` into `.oasis32-boot` or `.oasis32-exe` and stamp the IEEE 802.3 CRC-32 at header offset `0x10` via `cmake/patch_image_crc.py`.
- Create CMake targets `<prog>-oasis32-boot` / `<prog>-oasis32-exe` (which `tools/oasis_term.py` can build and transmit directly over serial via OAXF, or you can send from the CLI via `tools/oaxf_send.py`).

### Option B: Standalone Manual CLI Workflow (Boot Image)

```sh
# 1. Preprocess the shared linker script
riscv32-unknown-elf-gcc -E -P -x c -Iinclude \
    include/ld/boot_image.ld.S -o my_app.ld

# 2. Assemble and link bare-metal ELF
riscv32-unknown-elf-gcc -march=rv32imac_zifencei -mabi=ilp32 -Iinclude \
    -nostdlib -nostartfiles -nodefaultlibs -Wl,--build-id=none \
    -Wl,-T,my_app.ld -Wl,-Map=my_app.map \
    my_app.S -o my_app.elf

# 3. Flatten to raw binary (32-byte boot header + payload)
riscv32-unknown-elf-objcopy -Obinary my_app.elf my_app.oasis32-boot

# 4. Patch IEEE 802.3 CRC-32 at header offset 0x10
python3 cmake/patch_image_crc.py my_app.oasis32-boot
```

---

## 3. DOS Install-Volume Packaging (`cmake/pack_boot_bundle.py`)

Oasis32 DOS (`disks/dos/CMakeLists.txt`) uses `oasis32_add_install_bundle(...)` to combine the resident boot kernel (`LBA 0..127`, `<= 64 KB`) with a read-only `OasisFS` v1 install volume starting at `LBA 128` (`OAFS_SUPER_FLAG_READONLY` set, `M < 65536`) into a single `dos.oasis32-boot` bundle:

- CMake emits a manifest via `file(GENERATE ...)` listing directories, static source files, and built `.oasis32-exe` targets (mapped to extensionless paths under `/dos/bin/`).
- `cmake/pack_boot_bundle.py` asserts `32 + payload_size <= 65,536`, zero-pads the kernel to `LBA 128`, constructs the read-only `OasisFS` volume in memory with real absolute LBAs starting at `128`, and asserts the bundle fits below `LBA 65536` (so writing `dos.oasis32-boot` to SD preserves the user volume at `LBA 65536+`).
- Because the BIOS serial writer streams OAXF chunks directly to SD (`boot_write_sd`) and the RAM serial loader drains trailing install-volume chunks cleanly (`boot_from_serial`), the same `dos.oasis32-boot` works with both **Write disk from serial** and **Boot from serial**.

---

## 4. Host Serial Transfer Tools (`tools/`)

Host-side Python CLI tools live in `tools/` and require Python 3 and `pyserial` (`pip install pyserial`). They speak the `OAXF` v1 protocol (`docs/helpfiles/oaxf-protocol.txt`) at `BIOS_SERIAL_BAUD` (`921,600` baud, read automatically from `include/abi/bios_abi.h`), 8N1, with no hardware or software flow control:

- **`tools/oaxf_detect.py`**: Shared USB-serial port detector (CP2102N VID/PID, `$OASIS32_PORT`, or explicit `--port`). Run directly to print the detected port.
- **`tools/oaxf_send.py`**: Sends a local file to Oasis32 over OAXF (for BIOS **Boot from serial**, BIOS **Write disk from serial**, or DOS `dl <path>`). Automatically delegates through a running `tools/oasis_term.py` instance via its loopback TCP proxy.
  ```sh
  # Build with CMake, then send via oaxf_send.py (or click the target under "Build & Send" in oasis_term.py)
  cmake --build build --target dos_bundle-oasis32-boot
  python3 tools/oaxf_send.py build/disks/dos/dos.oasis32-boot --port COM3
  ```
- **`tools/oaxf_recv.py`**: Receives a file sent from Oasis32 DOS (`ul <path>`) over OAXF and writes the exact received payload to disk.
  ```sh
  python3 tools/oaxf_recv.py output.txt --port COM3
  ```

### Serial Troubleshooting
- Close any open serial terminal emulator holding the port before running `oaxf_send.py` or `oaxf_recv.py` directly (unless using `tools/oasis_term.py`, which proxies `oaxf_send.py` over its open connection).
- Ensure no software flow control (XON/XOFF) or newline translation is enabled if using a separate terminal program.
- In the BIOS boot menu, pressing **ESC** before the first byte arrives cancels back to the menu; in DOS `dl`, typing `cancel` cancels before transmission starts.
