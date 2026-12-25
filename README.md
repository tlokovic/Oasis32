# Oasis32 — 32-bit RISC-V Retro-Inspired Computer

<img src="images/assembled_left_side.jpg" width="30%" title="Oasis32 build, left side"> <img src="images/assembled_right_side.jpg" width="30%" title="Oasis32 build, right side"> <img src="images/assembled_closeup_reset.jpg" width="30%" title="Oasis32 build, closeup">
<img src="images/desktop_setup.jpg" width="30%" title="Oasis32 With Keyboard/Mouse/Monitor"> <img src="images/boot_menu_screenshot.jpg" width="30%" title="Oasis32 BIOS boot menu"> <img src="images/oasis_dos_screenshot.jpg" width="30%" title="Oasis32 DOS help screen">
<img src="images/help_screenshot.jpg" width="30%" title="Oasis32 Help Screen"> <img src="images/fontedit_screenshot.jpg" width="30%" title="Font Editor"> <img src="images/paint_demo_screenshot.jpg" width="30%" title="Paint Demo">

> [!WARNING]
> **Active Development:** All Oasis32 protocols, ABIs, and on-disk formats (BIOS syscalls, DOS syscalls, `OasisFS`, executable headers, file formats, and serial transfer protocols) are actively evolving. Expect breaking changes until further notice.

## Overview

**Oasis32** is a complete retro-inspired computer built around the Raspberry Pi Pico 2. It supports video, keyboard, mouse, removable SD card storage, serial I/O, and piezo audio, all accessible through memory-mapped interfaces with no complex protocols like USB. The entire on-device stack—BIOS, video coprocessor, USB HID driver, `OasisFS`, `Oasis32 DOS`, libraries, and demos—is implemented 100% from the ground up in RISC-V assembly without any third-party code (drivers, libraries, or SDKs), and can be understood top-to-bottom by a single person.

Oasis32 intentionally combines the simple architecture of a 1980s computer (single core, no threading, no memory protection) with modern affordances that make low-level assembly programming less restrictive (32-bit RISC-V instruction set, 512KB of RAM, elegant syscall ABIs).

The goal is *not* to converge on mainstream standards like C, POSIX, UNIX, or FAT32. Instead, Oasis32 is a foundation for exploring a from-scratch homebrew software stack, including custom BIOS, OS, filesystem, tools, languages, and applications. It currently requires cross-assembling from modern hosts, but the long-term aspiration is a self-hosted machine that can be programmed entirely on its own.

Oasis32 comes with a complete [on-system ASCII reference manual](docs/helpfiles/toc.txt) covering everything you need to know to use and program the machine, from the ground up.

## Features

* **Bare-Metal 32-Bit RISC-V:** Single-core 126 MHz Hazard3 (RV32IMAC) CPU with 456 KB contiguous User SRAM and 56 KB directly accessible Video RAM.
* **Zero-Overhead 640×480 @ 60 Hz Monochrome HDMI Video:** Dedicated Core 1 video coprocessor compositing a 1bpp bitmap framebuffer, 80×60 CP437 text overlay, customizable 8×8 font, and 16 masked hardware sprites with no mode switching (see [Video Capabilities](#video-capabilities) below).
* **Clean `ecall` BIOS ABI:** Flash-resident BIOS isolates RP2350 hardware behind documented syscalls for USB keyboard/mouse, hot-swappable SD card block I/O, 921,600 baud USB-C serial, text console, microsecond timer, VSYNC, status LEDs, piezo audio, and an extensible OS syscall hook.
* **Classic Removable-Disk Boot Model:** No built-in OS—insert an SD card with a bootable image to launch standalone demos, utilities, games, or an OS directly.
* **`OasisFS` & `Oasis32 DOS`:** Custom hierarchical filesystem (`lib/oafs`) paired with a split-pane resident DOS shell (`dos/`), file/disk utilities, fullscreen text editor (`ed`), live 8×8 font editor (`fontedit`), fullscreen serial terminal (`serialterm`), on-system ASCII manual (`help`), and an embedded install volume for non-destructive OS upgrades.
* **Fullscreen Text Editor (`ed`):** Interactive 80×60 editor (`dos/tools/ed`, [`help ed`](docs/helpfiles/ed.txt)), featuring selection, copy/cut/paste, text search, batched multiple undo/redo, command bar with history, and `--readonly` mode (which also powers `help`).
* **Integrated Host Serial Workflow (`OAXF` v1):** Boot from serial or stream-flash SD cards, transfer files in either direction with `dl`/`ul`, and use the desktop CP437 serial console ([`tools/oasis_term.py`](docs/OasisTerm.md)) with auto-reconnect, one-click CMake **Build & Send**, drag-and-drop send, auto-detected receive (Save As), and a localhost TCP proxy so standalone `tools/oaxf_send.py` invocations coexist seamlessly with an open terminal.
* **Built-In Automated Testing:** On-device two-tier test suite ([`boot_images/test_suite`](boot_images/test_suite)) for hermetic RAM unit tests and safety-gated SD/`OasisFS` integration tests, plus host-side Python unit tests for `oaxf_core` and `oasis_term`.

## Video Capabilities

A second Hazard3 core acts as a dedicated video coprocessor driving a 640×480 @ 60 Hz monochrome HDMI display directly from 56 KB of public Video RAM, with **zero CPU overhead** and no required synchronization on the main core:

* **Unified Graphics & Text (No Mode Switching):** Combines a 640×480 1bpp memory-mapped framebuffer with an 80×60 character text buffer (bitwise `OR`-composited) and an 80×60 per-cell attribute buffer supporting reverse video. Zero the text buffer for pure bitmap graphics, zero the framebuffer for pure text, or layer both freely.
* **Live-Editable CP437 Font & Hardware Cursor:** 256-glyph 8×8 memory-mapped font (IBM Code Page 437 default, editable live via RAM or `fontedit`), plus an optional non-destructive blinking hardware text cursor (XOR-inverted on the fly so it stays clearly visible even over reversed cells).
* **16 Masked Hardware Sprites:** 16×16 sprites assignable to 111 memory-mapped tile/animation patterns with per-pixel opacity masks, H/V flipping, three blend modes (opaque, OR, XOR), and per-sprite layering above or below the text overlay (Sprite 0 is conventionally used as a hardware mouse cursor).
* **Dynamic Layer Disabling & RAM Reuse:** Individual layers (bitmap, behind-text sprites, text, in-front sprites) can be disabled dynamically, and the Video RAM of unused layers can be freely repurposed for general data or executable code.

## Requirements

### Hardware
For components and details on the physical build, see [`docs/internal/Hardware.md`](docs/internal/Hardware.md).

### Host-Side Software
Currently all Oasis32 programs (and the BIOS itself) are cross-assembled from a modern host. You will need:

* **RISC-V 32-bit GCC Toolchain** (`riscv32-pico-elf-gcc` or `riscv32-unknown-elf-gcc`, plus `objcopy` and `objdump`; Hazard3 RP2350 support is required to build the BIOS)
* **CMake** (3.20+) and **Ninja**
* **`picotool`** (for converting `oasis32_bios.elf` into a flashable `.uf2` image)
* **Python 3** (with stdlib `tkinter`; used by build/packaging scripts in `cmake/` and the desktop serial console `tools/oasis_term.py`)
* **`pyserial`** (required for `tools/oasis_term.py` and `tools/oaxf_*.py`; install with `pip install pyserial`)
* **`tkinterdnd2`** *(optional)* — enables drag-and-drop file sending in `tools/oasis_term.py` (install with `pip install tkinterdnd2`; right-click **Send file...** works without it)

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
├── tools/                  # Host-side desktop serial console (`oasis_term.py`), OAXF CLI tools & tests
├── images/                 # Documentation photos, screenshots, and hardware diagrams
└── internal/               # Behind the curtain: RP2350 hardware & BIOS internals
    ├── docs/               #   Hardware, boot, execution model, video & memory architecture
    └── bios/               #   Flash-resident BIOS (assets/, include/, ld/, src/)
```

## Documentation
* **User & programmer documentation (ASCII reference manual, designed to live on Oasis32)**
  * [docs/README.md](docs/README.md) — Documentation index
  * [docs/helpfiles/toc.txt](docs/helpfiles/toc.txt) — Top-level table of contents covering system architecture (`arch.txt`, `memmap.txt`, `boot.txt`, `video.txt`, `cp437.txt`), BIOS `ecall` ABI (`bios.txt` and per-block `bios-*.txt`), Oasis32 DOS (`dos.txt`, `dos-abi.txt`, `commands.txt`, and per-command helpfiles including `ed.txt`), and formats/libraries (`oafs-format.txt`, `oafs-api.txt`, `oaxf-protocol.txt`, `oaxf-api.txt`, `paths.txt`, `paths-api.txt`, `glob-api.txt`, `textbuf-api.txt`, `font-format.txt`). This also includes, by reference:
    * **The RISC-V Instruction Set Manual, Volume I, Unprivileged Architecture:** [PDF](https://docs.riscv.org/reference/isa/_attachments/riscv-unprivileged.pdf) | [Web](https://docs.riscv.org/reference/isa/unpriv/unpriv-index.html)
    * **The RISC-V ELF psABI Specification (ILP32):** [PDF](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/releases/download/v1.0/riscv-abi.pdf) | [Web (Calling Convention)](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/blob/master/riscv-cc.adoc)
* **Host tooling & project roadmaps (Markdown)**
  * [docs/Building.md](docs/Building.md) — Host-side cross-compiling, CMake/CLI workflows, DOS install-bundle packaging, and `tools/oaxf_*.py` serial transfer tools.
  * [docs/OasisTerm.md](docs/OasisTerm.md) — Host desktop CP437 serial console (`tools/oasis_term.py`), drag-and-drop OAXF send, auto-receive, and CMake TCP proxy usage.
  * [TASKS.md](TASKS.md) — In-flight engineering tasks, bugs, and upcoming features.
  * [docs/future/](docs/future/) — Speculative/future design notes ([DigitalAudio.md](docs/future/DigitalAudio.md), [ImageFormats.md](docs/future/ImageFormats.md)).
* **Internal documentation (for working on the hardware or BIOS)**
  * [docs/internal/Hardware.md](docs/internal/Hardware.md) — RP2350 wiring, pinout, and peripheral bring-up details.
  * [docs/internal/BootBehavior.md](docs/internal/BootBehavior.md) — splash screen, auto-boot, interactive boot menu, and serial loaders.
  * [docs/internal/ExecutionModel.md](docs/internal/ExecutionModel.md) — single-core M-mode model, interrupts, and `ecall` ABI dispatch.
  * [docs/internal/VideoArchitecture.md](docs/internal/VideoArchitecture.md) — Core 1 Video Coprocessor, HSTX DVI scanout, and 4-layer compositing.
  * [docs/internal/MemoryMap.md](docs/internal/MemoryMap.md) — internal Flash, SRAM, scratchpad, and USB DPRAM layout.

## Disk Images & Demo Programs

Oasis32 comes with `Oasis32 DOS` and a collection of standalone disk images that demonstrate the system's features. You can build these on a modern host with CMake or VSCode, then send the disk image to Oasis32 via USB serial (using the **Build & Send** panel in `tools/oasis_term.py` or `tools/oaxf_send.py`). In the Oasis32 BIOS, choose `Boot from serial` to boot directly to the sent image, or `Write disk from serial` to write it to an SD card.

* **[dos/](dos/):** Oasis32 DOS — resident shell, `OasisFS` file manager, `dl`/`ul` OAXF serial file transfer, `ed` fullscreen text editor, `serialterm` serial terminal, `fontedit` 8×8 font editor, on-system `help` manual, and launcher for both DOS-hosted programs and standalone bootable disk images.
* **[boot_images/test_suite](boot_images/test_suite):** Unified on-device test suite (Tier 1 hermetic RAM-only unit tests for `strings`, `path`, `glob`, `font`, `textbuf`, and `ed` UI/viewport libraries; Tier 2 disk, filesystem, and hardware integration tests).
* **[boot_images/hello_world](boot_images/hello_world):** A minimal starter program that clears the screen and prints `"Hello world!"` via the BIOS text console syscalls.
* **[boot_images/paint_demo](boot_images/paint_demo):** An interactive paint boot image demonstrating keyboard, mouse, sprites, and bitmap graphics.
* **[boot_images/hardware_demo](boot_images/hardware_demo):** A full-system diagnostic, regression, and load test exercising every BIOS subsystem all at once—640×480 grid and bouncing XOR box, text overlay with periodic full-screen reverse-attribute toggling, 16 hardware sprites across blend/flip/layer modes, LED cycling, piezo beeps, serial echo, keyboard/mouse event logging, and SD card block writes and verified reads.
* **[boot_images/video_disable](boot_images/video_disable):** An interactive demonstration of per-layer video disabling.
* **[boot_images/churn_vram](boot_images/churn_vram):** **⚠️ WARNING — PHOTOSENSITIVITY / RAPID FLICKERING PATTERN ⚠️:** Continually writes pseudorandom values to every byte of Video RAM as a fuzz test to confirm that the video coprocessor is resilient to arbitrary/malformed data. Expected behavior is rapid white noise and intense, unpleasant flickering with no hanging or video signal loss.
* **[apps/golfpaint](apps/golfpaint):** A DOS-hosted paint/golf application.
