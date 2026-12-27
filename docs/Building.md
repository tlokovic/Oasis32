# Building, Packaging & Deploying Oasis32 Images (Host Workflow)

This document covers host-side Midway compilation, CMake/Ninja and CLI build workflows, DOS install-bundle packaging, and serial transfer tools for deploying images and files from a host PC to Oasis32.

For on-system architecture, memory map, BIOS/DOS ABIs, and binary formats, see the ASCII reference manual in [`docs/helpfiles/toc.txt`](helpfiles/toc.txt). For Midway language and assembler documentation, see [`midway/README.md`](../midway/README.md).

---

## 1. Prerequisites

Oasis32 is 100% self-contained with zero external compiler or SDK dependencies:

* **Python 3** (3.10+, with stdlib `tkinter` for `tools/oasis_term.py`) — powers the in-repo Midway Plus/Core compiler (`midway/python/mwc.py`), DOS bundle packager (`tools/oasis_cli/mkdos.py`), UF2 converter (`tools/oasis_cli/bin_to_uf2.py`), and test runners.
* **CMake** (3.20+) and **Ninja** — optional incremental build driver and IDE / `oasis_term.py` target discovery (`project(Oasis32 LANGUAGES NONE)`, requiring no C/ASM toolchain).
* **`pyserial`** (`pip install pyserial`) — required for host serial transfer tools (`tools/oasis_term.py`, `tools/oaxf_*.py`).
* **`tkinterdnd2`** *(optional)* — enables drag-and-drop file sending in `tools/oasis_term.py`.

---

## 2. Building Images & Executables

All Oasis32 source files use the `.mw` extension (Midway Plus / Midway Core) and declare their output filename and binary layout statically via `@output` and `@at` (using the standard `lib/bios/oa32.mw` or `lib/dos/oaex.mw` header templates, which compute the IEEE 802.3 CRC-32 automatically via `@crc32`).

### Option A: CMake + Ninja (`cmake/oasis32.cmake`, `cmake/midway.cmake`)

Configure once (no compiler kit required) and build:

```sh
cmake -B build -G Ninja
cmake --build build
```

Target helpers for adding new programs:

```cmake
# Standalone bootable image under boot_images/ -> target `<name>-obt`
oasis32_add_midway_boot(my_app my_app.mw)

# DOS-hosted executable under apps/ or dos/tools/ -> target `<name>-oex`
oasis32_add_midway_executable(my_tool my_tool.mw)

# Flash-resident BIOS -> target `<name>` emitting `<name>.bin` and `<name>.uf2`
oasis32_add_midway_bios(bios private/bios_main.mw)
```

These helpers:
- Invoke `midway/python/mwc.py --opt ${OASIS32_MIDWAY_OPT}` (default `size`; `basic` also supported) with Ninja-compatible `.d` depfile tracking.
- Emit `.obt` (boot images), `.oex` (DOS executables), or `.bin` + `.uf2` (BIOS via `tools/oasis_cli/bin_to_uf2.py`).
- Register sendable `.obt`/`.oex` targets for one-click **Build & Send** in `tools/oasis_term.py`.

### Option B: Direct Midway CLI (`mwc.py`)

Because `.mw` files are flagless and self-describing (resolving `//` via the repo `ROOT` tag file and bare library imports via `lib/`), any top-level entry point can be compiled directly without CMake:

```sh
python3 midway/python/mwc.py boot_images/hello_world/hello_world.mw
# -> writes build/boot_images/hello_world/hello_world.obt
```

### Running Host-Side Automated Tests

```sh
python3 tools/run_all_tests.py
# or via CMake:
cmake --build build --target check
```

---

## 3. DOS Install-Volume Packaging (`tools/oasis_cli/mkdos.py`)

Oasis32 DOS (`dos/CMakeLists.txt`) combines the resident boot kernel (`dos_kernel.obt`, `LBA 0..127`, `<= 64 KB`) with a read-only `OasisFS` v1 install volume starting at `LBA 128` (`OAFS_SUPER_FLAG_READONLY` set, `M < 65536`) into a single `dos.obt` bundle using `tools/oasis_cli/mkdos.py` and the declarative manifest [`dos/dos.manifest`](../dos/dos.manifest):

- `dos/dos.manifest` declares `KERNEL`, `OUTPUT`, `DIR`, `FILE`, `TEXTFILE`, `TEXTGLOB`, and `TEXTTREE` entries using `//` (`ROOT`-relative) paths.
- `mkdos.py` validates the `"OA32"` boot header, asserts `32 + payload_size <= 65,536`, zero-pads the kernel to `LBA 128`, normalizes CRLF -> LF on text entries, constructs the read-only `OasisFS` volume in memory with absolute LBAs starting at `128`, and asserts the bundle fits below `LBA 65536` (preserving the user volume at `LBA 65536+`).
- Because the BIOS serial writer streams OAXF chunks directly to SD (`boot_write_sd`) and the RAM serial loader drains trailing install-volume chunks cleanly (`boot_from_serial`), the same `dos.obt` works with both **Write disk from serial** and **Boot from serial**.

---

## 4. Host Serial Transfer Tools (`tools/`)

Host-side Python CLI tools live in `tools/` and require Python 3 and `pyserial` (`pip install pyserial`). They speak the `OAXF` v1 protocol (`docs/helpfiles/oaxf-protocol.txt`) at `SERIAL_BAUD` (`921,600` baud, read automatically from `lib/bios/bios.mw`), 8N1, with no hardware or software flow control:

- **`tools/oaxf_detect.py`**: Shared USB-serial port detector (CP2102N VID/PID, `$OASIS32_PORT`, or explicit `--port`). Run directly to print the detected port.
- **`tools/oaxf_send.py`**: Sends a local file to Oasis32 over OAXF (for BIOS **Boot from serial**, BIOS **Write disk from serial**, or DOS `dl <path>`). Automatically delegates through a running `tools/oasis_term.py` instance via its loopback TCP proxy.
  ```sh
  # Build with CMake, then send via oaxf_send.py (or click the target under "Build & Send" in oasis_term.py)
  cmake --build build --target dos_bundle-obt
  python3 tools/oaxf_send.py build/dos/dos.obt --port COM3
  ```
- **`tools/oaxf_recv.py`**: Receives a file sent from Oasis32 DOS (`ul <path>`) over OAXF and writes the exact received payload to disk.
  ```sh
  python3 tools/oaxf_recv.py output.txt --port COM3
  ```

### Serial Troubleshooting
- Close any open serial terminal emulator holding the port before running `oaxf_send.py` or `oaxf_recv.py` directly (unless using `tools/oasis_term.py`, which proxies `oaxf_send.py` over its open connection).
- Ensure no software flow control (XON/XOFF) or newline translation is enabled if using a separate terminal program.
- In the BIOS boot menu, pressing **ESC** before the first byte arrives cancels back to the menu; in DOS `dl`, typing `cancel` cancels before transmission starts.
