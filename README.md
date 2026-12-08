# Oasis32 — 32-bit RISC-V Retro-Inspired Computer

<img src="images/assembled_left_side.jpg" width="30%" title="Oasis32 build, left side"> <img src="images/assembled_right_side.jpg" width="30%" title="Oasis32 build, right side"> <img src="images/assembled_closeup_reset.jpg" width="30%" title="Oasis32 build, closeup">
<img src="images/desktop_setup.jpg" width="30%" title="Oasis32 With Keyboard/Mouse/Monitor"> <img src="images/boot_menu_screenshot.jpg" width="30%" title="Oasis32 BIOS boot menu"> <img src="images/oasis_dos_screenshot.jpg" width="30%" title="Oasis32 DOS help screen">
<img src="images/hardware_demo_screenshot.jpg" width="30%" title="Oasis32 Hardware Demo"> <img src="images/video_disable_screenshot.jpg" width="30%" title="Video Layer Disabling Demo"> <img src="images/paint_demo_screenshot.jpg" width="30%" title="Paint Demo">

> [!WARNING]
> **Active Development:** All Oasis32 protocols, ABIs, and on-disk formats (BIOS syscalls, DOS syscalls, `OasisFS`, executable headers, file formats, and serial transfer protocols) are actively evolving. Expect breaking changes until further notice.

## Overview

**Oasis32** is a complete retro-inspired computer built around the Raspberry Pi Pico 2. It supports video, keyboard, mouse, removable SD card storage, serial I/O, and piezo audio, all accessible through memory-mapped interfaces with no complex protocols like USB. The entire on-device stack—BIOS, video coprocessor, USB HID driver, `OasisFS`, `Oasis32 DOS`, libraries, and demos—is implemented 100% from the ground up in RISC-V assembly without any third-party code (drivers, libraries, or SDKs), and can be understood top-to-bottom by a single person.

Oasis32 intentionally combines the simple architecture of a 1980s computer (single core, no threading, no memory protection) with modern affordances that make low-level assembly programming less restrictive (32-bit RISC-V instruction set, 512KB of RAM, elegant syscall ABIs).

The goal is *not* to converge on mainstream standards like C, POSIX, UNIX, or FAT32. Instead, Oasis32 is a foundation for exploring a from-scratch homebrew software stack, including custom BIOS, OS, filesystem, tools, languages, and applications. It currently requires cross-assembling from modern hosts, but the long-term aspiration is a self-hosted machine that can be programmed entirely on its own.

Oasis32 comes with a complete [on-system ASCII reference manual](docs/helpfiles/toc.txt) covering everything you need to know to use and program the machine, from the ground up.

## Features

* **Bare-Metal 32-Bit RISC-V Architecture**
  * Single-core Hazard3 RISC-V (RV32IMAC) processor running at 126 MHz
  * 456 KB of contiguous User SRAM plus 56 KB of directly accessible video RAM.
* **Feature-Rich 640×480 @ 60 Hz Monochrome HDMI Display**
  * Unified graphics and text overlay (no mode switching)
  * 640x480 1bpp monochrome memory-mapped framebuffer for bitmap graphics
  * 80x60 memory-mapped character text buffer that overlays the bitmap graphics with bitwise `OR`, paired with an 80x60 per-cell attribute buffer supporting reverse video
  * User-modifiable 256-glyph 8x8 memory-mapped font (IBM Code Page 437 character set)
  * Optional non-destructive hardware blinking text cursor (inverts the active 8x8 cell via XOR on-the-fly without modifying the text buffer, staying clearly visible over reversed cells)
  * Zero the text buffer for pure bitmap graphics, zero the framebuffer for pure text mode, or use both at the same time!
  * 16 16x16 hardware sprites, assignable to 111 memory-mapped animation/tile patterns, each with its own opacity mask
  * Sprites support horizontal and vertical flipping, three blending modes (opaque, bitwise OR, bitwise XOR), and can render above or below the text layer
  * Sprite zero conventionally used as a customizable hardware mouse cursor
  * Dynamic disabling of individual graphics layers (bitmap, low sprites, text, high sprites)
  * Video RAM of unused layers can be reused for non-graphics purposes, including execution of instructions
  * A second Hazard3 core acts as a dedicated video coprocessor driving all of the above with zero CPU overhead and no required synchronization on the main core.
* **Peripheral Access Through Stable `ecall` Syscall ABI**
  * Custom flash-resident BIOS isolates hardware details behind RISC-V `ecall` syscalls
  * **USB Keyboard & Mouse** events presented through simple syscalls (no software USB stack required), with hardware-independent keycodes, printable ASCII translation, and configurable timer-driven key repeat
  * **SD Card Storage** (raw 512-byte LBA block I/O with card-detect hot-swapping support)
  * **USB-C Serial Port** (presents to host PCs as a standard serial device for terminal emulators or host scripts)
  * **Text Console** (80×60 cursor positioning, character/string output with Unix newlines, line wrapping, auto-scrolling, manual up/down scroll, text clearing, and configurable hardware blinking cursor)
  * **Monotonic Microsecond Timer, VSYNC Frame Sync, Reset**
  * **Extensible OS Syscall Hook** (a resident OS can register its own `ecall` handler alongside the BIOS while the BIOS remains OS-agnostic)
  * **Three User-Controllable Status LEDs** (Red, Green, Blue)
  * **Piezo Buzzer** (PWM tone generation)
* **Classic "Boot from Removable Disk" Vibe**
  * No built-in OS: insert an SD card with a bootable disk image to boot directly into demos, utilities, games, or an OS
* **OasisFS & Oasis32 DOS**
  * **OasisFS (`lib/oafs`):** Custom block-chained hierarchical filesystem with instant formatting, optional read-only volumes, and a tiny (~1 KB) write-through RAM footprint.
  * **Oasis32 DOS (`disks/dos`):** Single-tasking resident OS and split-pane shell (scrollable console with scrollback buffer, status bar, command prompt with history), built strictly against the public BIOS ABI. Supports file and directory management, SD card hot-swap detection, serial file transfer, and an embedded read-only install volume so OS upgrades leave user files untouched.
  * **Hosted & Bare-Metal Programs:** Run hosted programs from disk that share DOS's resident syscalls (or temporarily take over the screen) and return cleanly to the shell, or boot directly into standalone bare-metal disk images.
* **Serial Boot, Flashing & File Transfer**
  * Cross-assemble a disk image on a modern host and send it over USB serial (`tools/oaxf_send.py` or CMake `send_*` targets) to boot directly from RAM or stream-write directly to an SD card (even for bundled OS images larger than User SRAM).
  * Transfer individual files in either direction between a host PC and `Oasis32 DOS` over USB serial.

## Requirements

### Hardware
For components and details on the physical build, see [`internal/docs/Hardware.md`](internal/docs/Hardware.md).

### Host-Side Software
Currently all Oasis32 programs (and the BIOS itself) are cross-assembled from a modern host. You will need:

* **RISC-V 32-bit GCC Toolchain** (`riscv32-pico-elf-gcc` or `riscv32-unknown-elf-gcc`, plus `objcopy` and `objdump`; Hazard3 RP2350 support is required to build the BIOS)
* **CMake** (3.20+) and **Ninja**
* **`picotool`** (for converting `oasis32_bios.elf` into a flashable `.uf2` image)
* **Python 3** (used by build scripts in `cmake/` for bitmap conversion, CRC-32 stamping, install-volume bundling, and serial transfer)
* **`pyserial`** (required for the `send_*` serial upload targets; install with `pip install pyserial`)

The easiest way to get the compiler, CMake, Ninja, and `picotool` is to install the **Raspberry Pi Pico extension** in VS Code or Antigravity IDE—it installs those tools automatically under `~/.pico-sdk/`, where `cmake/riscv32_toolchain.cmake` and `cmake/oasis32.cmake` pick them up automatically. Because Oasis32 is baremetal RISC-V assembly, it does not actually link to the Pico SDK libraries, it just uses the toolchain.

## Project Structure

Everything outside `internal/` is the public programmer-facing side of Oasis32; everything inside `internal/` is "behind the curtain" (RP2350 hardware details and the Flash-resident BIOS implementation). The CMake helpers in `cmake/` enforce this boundary so disk and DOS targets—including out-of-tree repositories—build strictly against the public ABI:

```text
Oasis32/
├── cmake/                  # Host-side CMake build helpers & Python image/packaging utilities
├── docs/                   # Public user documentation (ASCII helpfiles/ manual, host build guide, roadmaps)
├── include/                # Public ABI contract shared by the BIOS and disks
│   ├── abi/                #   Memory map, ecall IDs, device constants, keycodes, boot header
│   └── ld/                 #   Shared linker script template
├── disks/                  # Bootable disk images and DOS programs, including Oasis32 DOS
├── lib/                    # Reusable user-space RISC-V static libraries & DOS ABI
├── tools/                  # Host-side Python serial transfer utilities
├── images/                 # Documentation photos, screenshots, and hardware diagrams
└── internal/               # Behind the curtain: RP2350 hardware & BIOS internals
    ├── docs/               #   Hardware, boot, execution model, video & memory architecture
    └── bios/               #   Flash-resident BIOS (assets/, include/, ld/, src/)
```

## Documentation
* **User & programmer documentation (ASCII reference manual, designed to live on Oasis32)**
  * [docs/README.md](docs/README.md) — Documentation index
  * [docs/helpfiles/toc.txt](docs/helpfiles/toc.txt) — Top-level table of contents covering system architecture (`arch.txt`, `memmap.txt`, `boot.txt`, `video.txt`, `cp437.txt`), BIOS `ecall` ABI (`bios.txt` and per-block `bios-*.txt`), Oasis32 DOS (`dos.txt`, `dos-abi.txt`, `commands.txt`, and per-command helpfiles), and formats/libraries (`oafs-format.txt`, `oafs-api.txt`, `oaxf-protocol.txt`, `oaxf-api.txt`, `paths.txt`, `paths-api.txt`, `font-format.txt`). This also includes, by reference:
    * **The RISC-V Instruction Set Manual, Volume I, Unprivileged Architecture:** [PDF](https://docs.riscv.org/reference/isa/_attachments/riscv-unprivileged.pdf) | [Web](https://docs.riscv.org/reference/isa/unpriv/unpriv-index.html)
    * **The RISC-V ELF psABI Specification (ILP32):** [PDF](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/releases/download/v1.0/riscv-abi.pdf) | [Web (Calling Convention)](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/blob/master/riscv-cc.adoc)
* **Host tooling & project roadmaps (Markdown)**
  * [docs/Building.md](docs/Building.md) — Host-side cross-compiling, CMake/CLI workflows, DOS install-bundle packaging, and `tools/oaxf_*.py` serial transfer tools.
  * [docs/FutureWork.md](docs/FutureWork.md), [docs/SelfHosting.md](docs/SelfHosting.md), [docs/Subprocess.md](docs/Subprocess.md) — Roadmaps and design notes.
* **Internal documentation (for working on the hardware or BIOS)**
  * [internal/docs/Hardware.md](internal/docs/Hardware.md) — RP2350 wiring, pinout, and peripheral bring-up details.
  * [internal/docs/BootBehavior.md](internal/docs/BootBehavior.md) — splash screen, auto-boot, interactive boot menu, and serial loaders.
  * [internal/docs/ExecutionModel.md](internal/docs/ExecutionModel.md) — single-core M-mode model, interrupts, and `ecall` ABI dispatch.
  * [internal/docs/VideoArchitecture.md](internal/docs/VideoArchitecture.md) — Core 1 Video Coprocessor, HSTX DVI scanout, and 4-layer compositing.
  * [internal/docs/MemoryMap.md](internal/docs/MemoryMap.md) — internal Flash, SRAM, scratchpad, and USB DPRAM layout.

## Disk Images & Demo Programs

Oasis32 comes with `Oasis32 DOS` and a collection of standalone disk images that demonstrate the system's features. You can build these on a modern host with CMake or VSCode, then send the disk image to Oasis32 via USB serial (`send_<target>`). In the Oasis32 BIOS, choose `Boot from serial` to boot directly to the sent image, or `Write disk from serial` to write it to an SD card.

* **[disks/dos](disks/dos):** Oasis32 DOS — resident shell, `OasisFS` file manager, serial file transfer, and launcher for both DOS-hosted programs and standalone bootable disk images.
* **[disks/test_suite](disks/test_suite):** Unified two-tier test suite (Tier 1 hermetic RAM-only unit tests for string, path, and font libraries; Tier 2 safety-gated SD/OasisFS hardware integration tests).
* **[disks/hello_world](disks/hello_world):** A minimal starter program that clears the screen and prints `"Hello world!"` via the BIOS text console syscalls.
* **[disks/paint_demo](disks/paint_demo):** An interactive paint program demonstrating keyboard, mouse, sprites, and bitmap graphics—built both as a standalone bootable disk image and as a DOS-hosted program.
* **[disks/hardware_demo](disks/hardware_demo):** A full-system diagnostic, regression, and load test exercising every BIOS subsystem all at once—640×480 grid and bouncing XOR box, text overlay with periodic full-screen reverse-attribute toggling, 16 hardware sprites across blend/flip/layer modes, LED cycling, piezo beeps, serial echo, keyboard/mouse event logging, and SD card block writes and verified reads.
* **[disks/video_disable](disks/video_disable):** An interactive demonstration of per-layer video disabling.
* **[disks/churn_vram](disks/churn_vram):** **⚠️ WARNING — PHOTOSENSITIVITY / RAPID FLICKERING PATTERN ⚠️:** Continually writes pseudorandom values to every byte of Video RAM as a fuzz test to confirm that the video coprocessor is resilient to arbitrary/malformed data. Expected behavior is rapid white noise and intense, unpleasant flickering with no hanging or video signal loss.
