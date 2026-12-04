# Oasis32 — 32-bit RISC-V Retro-Inspired Computer

<img src="images/assembled_left_side.jpg" width="30%" title="Oasis32 build, left side"> <img src="images/assembled_right_side.jpg" width="30%" title="Oasis32 build, right side"> <img src="images/assembled_closeup_reset.jpg" width="30%" title="Oasis32 build, closeup">
<img src="images/splash_screenshot.jpg" width="30%" title="Oasis32 BIOS boot splash screen"> <img src="images/boot_menu_screenshot.jpg" width="30%" title="Oasis32 BIOS boot menu"> <img src="images/oasis_dos_screenshot.jpg" width="30%" title="Oasis32 DOS help screen">
<img src="images/hardware_demo_screenshot.jpg" width="30%" title="Oasis32 Hardware Demo"> <img src="images/video_disable_screenshot.jpg" width="30%" title="Video Layer Disabling Demo"> <img src="images/paint_demo_screenshot.jpg" width="30%" title="Paint Demo">

## Overview

**Oasis32** is a complete retro-inspired computer built around the Raspberry Pi Pico 2. It supports video, keyboard, mouse, removable SD card storage, serial I/O, and piezo audio, all accessible through memory-mapped interfaces with no complex protocols like USB. The BIOS and hardware interface have been implemented 100% from the ground up in RISC-V assembly without any third-party code (drivers, libraries, or SDKs), and can be understood top-to-bottom by a single person.

Oasis32 intentionally combines the simple architecture of a 1980s computer (single core, no threading, no memory protection) with modern affordances that make low-level assembly programming less restrictive (32-bit RISC-V instruction set, 512KB of RAM, elegant syscall ABIs).

The goal is *not* to converge on mainstream standards like C, POSIX, UNIX, or FAT32. Instead, Oasis32 is a foundation for exploring a from-scratch homebrew software stack, including custom BIOS, OS, filesystem, tools, languages, and applications. It currently requires cross-assembling from modern hosts, but the long-term aspiration is a self-hosted machine that can be programmed entirely on its own.

Like the Commodore 64 and other classic computers, Oasis32 comes with a complete [Programmers Reference](docs/ProgrammersReference.md) that tells you everything you need to know to program the machine, from the ground up.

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
  * **Three User-Controllable Status LEDs** (Red, Green, Blue)
  * **Piezo Buzzer** (PWM tone generation)
* **Classic "Boot from Removable Disk" Vibe**
  * No built-in OS: insert an SD card containing a bootable `.oa32` image to boot directly into demos, utilities, games, or an OS
* **OasisFS (`OAFS`) & Oasis32 DOS**
  * **OasisFS (`lib/oafs`):** Custom block-chained hierarchical filesystem starting at `LBA 2048` (leaving `LBA 0..2047` reserved for a bootable `.oa32` image). Uses doubly-linked 512-byte blocks, $O(1)$ formatting, and a 1,040-byte write-through RAM context.
  * **Oasis32 DOS (`disks/dos`):** Single-tasking resident OS and split-pane shell (57-row scrollable console with 200-row scrollback, reverse-video CWD/status bar, 2-row command prompt with 16-entry history). Supports `OasisFS` directory/file commands (`ls`, `cd`, `pwd`, `mkdir`, `rmdir`, `rm`, `cat`, `format`, `unformat`, `df`, `cls`, `help`), hot-swap disk detection, symmetric serial file transfer (`dl`/`ul` over `OAXF`), and launching `.oa32` executables from disk.
* **Disk-image-over-serial for rapid development**
  * Cross-assemble an Oasis32 disk image on a modern machine, then send it over USB serial (`OAXF`, via `tools/oaxf_send.py` or CMake `send_*` targets) to:
    * Boot directly from the received disk image; OR
    * Write the received disk image to an SD card for future use

## Requirements

### Hardware
For components and details on the physical build, see [`internal/docs/Hardware.md`](internal/docs/Hardware.md).

### Host-Side Software
Currently all Oasis32 programs (and the BIOS itself) are cross-assembled from a modern host. You will need:

* **RISC-V 32-bit GCC Toolchain** (`riscv32-pico-elf-gcc` or `riscv32-unknown-elf-gcc`, plus `objcopy` and `objdump`; Hazard3 RP2350 support is required to build the BIOS)
* **CMake** (3.20+) and **Ninja**
* **`picotool`** (for converting `oasis32_bios.elf` into a flashable `.uf2` image)
* **Python 3** (used by build scripts in `cmake/` for bitmap conversion, `.oa32` CRC-32 stamping, and serial uploading)
* **`pyserial`** (required for the `send_*` serial upload targets; install with `pip install pyserial`)

The easiest way to get the compiler, CMake, Ninja, and `picotool` is to install the **Raspberry Pi Pico extension** in VS Code or Antigravity IDE—it installs those tools automatically under `~/.pico-sdk/`, where `cmake/riscv32_toolchain.cmake` and `cmake/oasis32.cmake` pick them up automatically. Because Oasis32 is baremetal RISC-V assembly, it does not actually link to the Pico SDK libraries, it just uses the toolchain.

## Project Structure

Everything outside `internal/` is the public programmer-facing side of Oasis32; everything inside `internal/` is "behind the curtain" (RP2350 hardware details and the Flash-resident BIOS implementation):

```text
Oasis32/
├── cmake/                  # Host-side CMake build helpers & Python image/upload utilities
├── docs/                   # Public user documentation (Programmer's Reference)
├── include/                # Public ABI contract shared by the BIOS and disks
│   ├── abi/                #   Memory map, ecall IDs, device constants, keycodes, boot header
│   └── ld/                 #   Shared linker script template
├── disks/                  # Standalone bootable disk programs (.oa32), including Oasis32 DOS
├── lib/                    # Reusable user-space RISC-V static libraries (oafs, oaxf, path, strings)
├── tools/                  # Host-side Python serial transfer utilities (OAXF)
├── images/                 # Documentation photos, screenshots, and hardware diagrams
└── internal/               # Behind the curtain: RP2350 hardware & BIOS internals
    ├── docs/               #   Hardware, boot, execution model, video & memory architecture
    └── bios/               #   Flash-resident BIOS (assets/, include/, ld/, src/)
```

## Documentation
* **User documentation (for code that runs on Oasis32)**
  * [docs/ProgrammersReference.md](docs/ProgrammersReference.md) — everything needed to write software for Oasis32. This also includes, by reference:
    * **The RISC-V Instruction Set Manual, Volume I, Unprivileged Architecture:** [PDF](https://docs.riscv.org/reference/isa/_attachments/riscv-unprivileged.pdf) | [Web](https://docs.riscv.org/reference/isa/unpriv/unpriv-index.html)
    * **The RISC-V ELF psABI Specification (ILP32):** [PDF](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/releases/download/v1.0/riscv-abi.pdf) | [Web (Calling Convention)](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/blob/master/riscv-cc.adoc)
  * [docs/Filesystem.md](docs/Filesystem.md) — OasisFS (`OAFS`) block-chained hierarchical filesystem specification and RISC-V library API (`lib/oafs`).
  * [docs/Paths.md](docs/Paths.md) — POSIX-style path syntax, normalization, resolution, and component iteration library (`lib/path`).
  * [docs/DOS.md](docs/DOS.md) — Oasis32 DOS resident operating system architecture, memory map, and `"OAEX"` executable design (draft).
  * [docs/SerialTransfer.md](docs/SerialTransfer.md) — Oasis32 Serial Transfer Protocol (`OAXF`) specification for symmetric host ↔ Oasis32 file transfers.
* **Internal documentation (for working on the hardware or BIOS)**
  * [internal/docs/Hardware.md](internal/docs/Hardware.md) — RP2350 wiring, pinout, and peripheral bring-up details.
  * [internal/docs/BootBehavior.md](internal/docs/BootBehavior.md) — splash screen, auto-boot, interactive boot menu, and serial loaders.
  * [internal/docs/ExecutionModel.md](internal/docs/ExecutionModel.md) — single-core M-mode model, interrupts, and `ecall` ABI dispatch.
  * [internal/docs/VideoArchitecture.md](internal/docs/VideoArchitecture.md) — Core 1 Video Coprocessor, HSTX DVI scanout, and 4-layer compositing.
  * [internal/docs/MemoryMap.md](internal/docs/MemoryMap.md) — internal Flash, SRAM, scratchpad, and USB DPRAM layout.

## Disk Images & Demo Programs

Oasis32 comes with `Oasis32 DOS` and a collection of standalone disk images that demonstrate the system's features. You can build these on a modern host with CMake or VSCode, then send the disk image to Oasis32 via USB serial (`send_<target>`). In the Oasis32 BIOS, choose `Boot from serial` to boot directly to the sent image, or `Write disk from serial` to write it to an SD card.

* **[disks/dos](disks/dos):** Oasis32 DOS — resident shell, `OasisFS` file manager, `OAXF` serial file transfer (`dl`/`ul`), and `.oa32` executable launcher.
* **[disks/oafs_test](disks/oafs_test):** Hardware integration test suite covering `oasis32_oafs`, `oasis32_path`, and `oasis32_strings`.
* **[disks/hello_world](disks/hello_world):** A minimal starter program that clears the screen and prints `"Hello world!"` via the BIOS text console syscalls.
* **[disks/paint_demo](disks/paint_demo):** An interactive paint program demonstrating the use of keyboard, mouse, sprites, and bitmap graphics.
* **[disks/hardware_demo](disks/hardware_demo):** A full-system diagnostic, regression, and load test exercising every BIOS subsystem all at once—640×480 grid and bouncing XOR box, text overlay with periodic full-screen reverse-attribute toggling, 16 hardware sprites across blend/flip/layer modes, LED cycling, piezo beeps, serial echo, keyboard/mouse event logging, and SD card block writes and verified reads.
* **[disks/video_disable](disks/video_disable):** An interactive demonstration of per-layer video disabling.
* **[disks/churn_vram](disks/churn_vram):** **⚠️ WARNING — PHOTOSENSITIVITY / RAPID FLICKERING PATTERN ⚠️:** Continually writes pseudorandom values to every byte of Video RAM as a fuzz test to confirm that the video coprocessor is resilient to arbitrary/malformed data. Expected behavior is rapid white noise and intense, unpleasant flickering with no hanging or video signal loss.
