# Building, Packaging & Deploying Oasis32 Images (Host Workflow)

This document covers host-side Midway compilation, `.cq` build scripts, DOS
install-bundle packaging, and serial transfer tools for deploying images and
files from a host PC to Oasis32.

For on-system architecture, memory map, BIOS/DOS ABIs, and binary formats, see
the ASCII reference manual in [`o32/helpfiles/toc.txt`](../../o32/helpfiles/toc.txt).
For Midway language and assembler documentation, see
[`host/midway/README.md`](../midway/README.md).

---

## 1. Prerequisites

Oasis32 is 100% self-contained with zero external compiler, SDK, or CMake/Ninja
dependencies:

* **Python 3** (3.10+, with stdlib `tkinter` for `host/tools/oasis_term.py`) —
  powers the in-repo Midway Plus/Core compiler (`host/midway/python/mwc.py`),
  `.cq` runner (`host/tools/run_cq.py`), DOS bundle packager
  (`host/tools/oasis_cli/mkdos.py`), UF2 converter
  (`host/tools/oasis_cli/bin_to_uf2.py`), and test runners.
* **`pyserial`** (`pip install pyserial`) — required for host serial transfer
  tools (`host/tools/oasis_term.py`, `host/tools/oaxf_*.py`).
* **`tkinterdnd2`** *(optional)* — enables drag-and-drop file sending in
  `host/tools/oasis_term.py`.

*(Optional Windows PATH ergonomics: add `host/bin/` to your `PATH` to invoke
`mwc`, `mwa`, `cq`, `mkdos`, `bin_to_uf2`, `oasis_term`, `oaxf_send`,
`oaxf_recv`, `oasis_pack`, and `oasis_unpack` directly.)*

---

## 2. Building Images & Executables

All Oasis32 source files use the `.mw` extension (Midway Plus / Midway Core)
and declare their output filename and binary layout statically via `@output`
and `@at` (using `o32/lib/bios/oa32.mw` or `o32/lib/dos/oaex.mw`).

`mwc.py` and `mwa.py` perform `mtime` dirty-checking by default and skip
up-to-date outputs automatically; pass `-f` / `--force` (or delete `o32/build/`
and `ws/build/`) for a clean rebuild.

### Option A: Workspace `.cq` Scripts (`run_cq.py`)

The exact same `.cq` scripts run on host (via `host/tools/run_cq.py`) and
natively on Oasis32:

```sh
# Build all system images, DOS tools, tests, and o32/build/o32_src.opack
python host/tools/run_cq.py o32/build.cq

# Build all ws/ demo boot images, apps, Itty, and ws/build/ws_src.opack
python host/tools/run_cq.py ws/build.cq

# Build individual subsystems or archives
python host/tools/run_cq.py o32/bios/build.cq     # -> o32/build/bios/bios.{bin,uf2}
python host/tools/run_cq.py o32/dos/build.cq      # -> o32/build/dos/dos.obt
python host/tools/run_cq.py o32/pack_src.cq       # -> o32/build/o32_src.opack
python host/tools/run_cq.py ws/pack_src.cq        # -> ws/build/ws_src.opack
```

### Option B: Direct Midway CLI (`mwc.py`)

Because `.mw` files are flagless and self-describing (resolving `^`/`%`/`$` via
the enclosing `ROOT` tag file and bare library imports via `o32/lib/`), any
entry point compiles directly:

```sh
python host/midway/python/mwc.py ws/boot_images/hello_world/main.mw
# -> writes ws/build/boot_images/hello_world/hello_world.obt
```

### Option C: Interactive Build & Send (`oasis_term.py`)

Launch `python host/tools/oasis_term.py` to auto-discover all `.mw` `@output`
and `.cq` `# @output` targets across `o32/` and `ws/` with one-click **Build**,
**Build & Send**, **Refresh Targets**, and **Clean**.

### Running Host-Side Automated Tests

```sh
python host/tools/run_all_tests.py
```

---

## 3. DOS Install-Volume Packaging (`host/tools/oasis_cli/mkdos.py`)

`o32/dos/build.cq` compiles the resident DOS kernel (`dos_kernel.obt`,
`LBA 0..127`, `<= 64 KB`), all 24 DOS tools (including `bin_to_uf2`, `mkdos`,
and `write_obt`), and `mwa`/`mwc`, then runs `mkdos ./dos.manifest` to pack a
read-only `OasisFS` v1 install volume starting at `LBA 128` into
`o32/build/dos/dos.obt`:

- `o32/dos/dos.manifest` declares `KERNEL`, `OUTPUT`, `DIR`, `FILE`,
  `TEXTFILE`, `TEXTGLOB`, and `TEXTTREE` entries using `^/` (`ROOT`-relative)
  paths.
- Both host `mkdos.py` and native `mkdos.oex` validate the `"OA32"` boot
  header, zero-pad the kernel to `LBA 128`, normalize CRLF -> LF on `TEXT*`
  entries, emit the read-only `OasisFS` volume starting at `LBA 128`, and
  assert the bundle fits below `LBA 65536` (preserving the user volume at
  `LBA 65536+`).

---

## 4. Host Serial Transfer Tools (`host/tools/`)

Host-side Python CLI tools live in `host/tools/` and require Python 3 and
`pyserial` (`pip install pyserial`). They speak the `OAXF` v1 protocol
(`o32/helpfiles/oaxf-protocol.txt`) at `SERIAL_BAUD` (`921,600` baud, read
automatically from `o32/lib/bios/bios.mw`), 8N1, with no flow control:

- **`host/tools/oaxf_detect.py`**: Shared USB-serial port detector (CP2102N
  VID/PID, `$OASIS32_PORT`, or explicit `--port`).
- **`host/tools/oaxf_send.py`**: Sends a local file to Oasis32 over OAXF (for
  BIOS **Boot from serial**, BIOS **Write disk from serial**, or DOS `dl`).
  Automatically delegates through a running `oasis_term.py` instance via its
  loopback TCP proxy.
  ```sh
  python host/tools/run_cq.py o32/dos/build.cq
  python host/tools/oaxf_send.py o32/build/dos/dos.obt --port COM3
  ```
- **`host/tools/oaxf_recv.py`**: Receives a file sent from Oasis32 DOS
  (`ul <path>`) over OAXF and writes the exact received payload to disk.
  ```sh
  python host/tools/oaxf_recv.py output.txt --port COM3
  ```

### Serial Troubleshooting
- Close any open serial terminal emulator holding the port before running
  `oaxf_send.py` or `oaxf_recv.py` directly (unless using `oasis_term.py`,
  which proxies `oaxf_send.py` over its open connection).
- Ensure no software flow control (XON/XOFF) or newline translation is enabled
  if using a separate terminal program.
- In the BIOS boot menu, pressing **ESC** before the first byte arrives cancels
  back to the menu; in DOS `dl`, typing `cancel` cancels before transmission
  starts.
