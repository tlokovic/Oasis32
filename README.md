# Oasis32 — 32-bit RISC-V Retro-Inspired Computer

<img src="images/assembled_left_side.jpg" width="30%" title="Oasis32 build, left side"> <img src="images/assembled_right_side.jpg" width="30%" title="Oasis32 build, right side"> <img src="images/assembled_closeup_reset.jpg" width="30%" title="Oasis32 build, closeup">
<img src="images/desktop_setup.jpg" width="30%" title="Oasis32 With Keyboard/Mouse/Monitor"> <img src="images/boot_menu_screenshot.jpg" width="30%" title="Oasis32 BIOS boot menu"> <img src="images/oasis_dos_screenshot.jpg" width="30%" title="Oasis32 DOS help screen">
<img src="images/help_screenshot.jpg" width="30%" title="Oasis32 Help Screen"> <img src="images/fontedit_screenshot.jpg" width="30%" title="Font Editor"> <img src="images/paint_demo_screenshot.jpg" width="30%" title="Paint Demo">

> [!WARNING]
> **Active Development:** All Oasis32 protocols, ABIs, and on-disk formats (BIOS syscalls, DOS syscalls, `OasisFS`, executable headers, file formats, and serial transfer protocols) are actively evolving. Expect breaking changes until further notice.

## Overview

**Oasis32** is a complete retro-inspired computer built around the Raspberry Pi Pico 2. It supports video, keyboard, mouse, removable SD card storage, serial I/O, and piezo audio, all accessible through memory-mapped interfaces with no complex protocols like USB. The entire on-device stack—BIOS, video coprocessor, USB HID driver, `OasisFS`, `Oasis32 DOS`, libraries, and demos—is implemented 100% from the ground up in a novel language
[Midway](host/midway/README.md), which combines RISC-V assembly with a higher-level embedded
programming language. It depends on no third-party code (drivers, libraries, or SDKs), with
the goal of being understood top-to-bottom by a single person.

Oasis32 intentionally combines the simple architecture of a 1980s computer (single core, no threading, no memory protection) with modern affordances that make low-level assembly programming less restrictive (32-bit RISC-V instruction set, 512KB of RAM, elegant syscall ABIs).

The goal is *not* to converge on mainstream standards like C, POSIX, UNIX, or FAT32. Instead, Oasis32 is a foundation for exploring a from-scratch homebrew software stack, including custom BIOS, OS, filesystem, tools, languages, and applications. It currently supports cross-assembling from modern hosts as well as editing and compiling on the system itself,
up to and including recompiling the entire BIOS, DOS, compiler, and tools.

Oasis32 comes with a complete [on-system ASCII reference manual](o32/helpfiles/toc.txt) covering everything you need to know to use and program the machine, from the ground up.

## Features

* **Bare-Metal 32-Bit RISC-V:** Single-core 126 MHz Hazard3 (RV32IMAC) CPU with 456 KB contiguous User SRAM and 56 KB directly accessible Video RAM.
* **Zero-Overhead 640×480 @ 60 Hz Monochrome HDMI Video:** Dedicated Core 1 video coprocessor compositing a 1bpp bitmap framebuffer, 80×60 CP437 text overlay, customizable 8×8 font, and 16 masked hardware sprites with no mode switching (see [Video Capabilities](#video-capabilities) below).
* **Clean `ecall` BIOS ABI:** Flash-resident BIOS isolates RP2350 hardware behind documented syscalls for USB keyboard/mouse, hot-swappable SD card block I/O, 921,600 baud USB-C serial, text console, microsecond timer, VSYNC, status LEDs, piezo audio, and an extensible OS syscall hook.
* **Classic Removable-Disk Boot Model:** No built-in OS—insert an SD card with a bootable image to launch standalone demos, utilities, games, or an OS directly.
* **`OasisFS` & `Oasis32 DOS`:** Custom hierarchical filesystem (`o32/lib/oafs.mw`) paired with a split-pane resident DOS shell (`o32/dos/`), file/disk utilities, fullscreen text editor (`ed`), live 8×8 font editor (`fontedit`), fullscreen serial terminal (`serialterm`), on-system ASCII manual (`help`), and an embedded install volume for non-destructive OS upgrades.
* **Fullscreen Text Editor (`ed`):** Interactive 80×60 editor (`o32/dos/tools/ed`, [`help ed`](o32/helpfiles/ed.txt)), featuring selection, copy/cut/paste, text search, batched multiple undo/redo, command bar with history, and `--readonly` mode (which also powers `help`).
* **Self-Hosting Midway Assembler & Compiler:** Flagless `RV32IMAC_Zifencei` assembler (`mwa`) and embedded function language (`mwc`) with both a Python host reference (`host/midway/python/`) and a bit-for-bit self-hosting native Oasis32 implementation (`o32/midway/`).
* **Integrated Host Serial Workflow (`OAXF` v1):** Boot from serial or stream-flash SD cards, transfer files in either direction with `dl`/`ul`, and use the desktop CP437 serial console ([`host/tools/oasis_term.py`](host/docs/OasisTerm.md)) with auto-reconnect, one-click **Build & Send** (auto-discovered directly from `.mw` and `.cq` files), drag-and-drop send, auto-detected receive (Save As), and a localhost TCP proxy so standalone `host/tools/oaxf_send.py` invocations coexist seamlessly with an open terminal.
* **Built-In Automated Testing:** On-device three-tier test suite ([`o32/test_suite`](o32/test_suite)) for hermetic RAM unit tests and safety-gated SD/`OasisFS`/DOS integration tests, dual-target `.cq` test scripts (`o32/test.cq`, `ws/test.cq`), plus host-side Python unit tests and RV32 simulator suites (`python3 host/tools/run_all_tests.py`).

## Video Capabilities

A second Hazard3 core acts as a dedicated video coprocessor driving a 640×480 @ 60 Hz monochrome HDMI display directly from 56 KB of public Video RAM, with **zero CPU overhead** and no required synchronization on the main core:

* **Unified Graphics & Text (No Mode Switching):** Combines a 640×480 1bpp memory-mapped framebuffer with an 80×60 character text buffer (bitwise `OR`-composited) and an 80×60 per-cell attribute buffer supporting reverse video. Zero the text buffer for pure bitmap graphics, zero the framebuffer for pure text, or layer both freely.
* **Live-Editable CP437 Font & Hardware Cursor:** 256-glyph 8×8 memory-mapped font (IBM Code Page 437 default, editable live via RAM or `fontedit`), plus an optional non-destructive blinking hardware text cursor (XOR-inverted on the fly so it stays clearly visible even over reversed cells).
* **16 Masked Hardware Sprites:** 16×16 sprites assignable to 111 memory-mapped tile/animation patterns with per-pixel opacity masks, H/V flipping, three blend modes (opaque, OR, XOR), and per-sprite layering above or below the text overlay (Sprite 0 is conventionally used as a hardware mouse cursor).
* **Dynamic Layer Disabling & RAM Reuse:** Individual layers (bitmap, behind-text sprites, text, in-front sprites) can be disabled dynamically, and the Video RAM of unused layers can be freely repurposed for general data or executable code.

## Requirements

### Hardware
For components and details on the physical build, see [`host/docs/internal/Hardware.md`](host/docs/internal/Hardware.md).

### Host-Side Software
All Oasis32 programs, libraries, DOS, and the BIOS are assembled by the in-repo **Midway** RISC-V assembler/compiler with zero external compiler, SDK, or build-system dependencies. You will need:

* **Python 3** (3.10+, with stdlib `tkinter`; runs the Midway compiler `host/midway/python/mwc.py`, `.cq` build runner `host/tools/run_cq.py`, packaging/UF2 tools, test runners, and desktop serial console `host/tools/oasis_term.py`)
* **`pyserial`** (required for `host/tools/oasis_term.py` and `host/tools/oaxf_*.py`; install with `pip install pyserial`)
* **`tkinterdnd2`** *(optional)* — enables drag-and-drop file sending in `host/tools/oasis_term.py` (install with `pip install tkinterdnd2`; right-click **Send file...** works without it)

## Project Structure

The repository is organized Oasis-first around two self-contained, `ROOT`-anchored Oasis32 workspaces (`o32/` and `ws/`, which pack directly onto an Oasis32 SD card as `/o32` and `/ws`) plus `host/` for host-only cross-tooling:

```text
Oasis32/
├── o32/                    # Hermetic Oasis32 system workspace (packs directly to /o32)
│   ├── ROOT                # Workspace root tag (`^`, `%`, `$` anchored paths)
│   ├── bios/               # Flash-resident BIOS (`private/`, `build.cq`)
│   ├── dos/                # Oasis32 DOS (`private/` kernel, `tools/`, `dos.manifest`, `build.cq`)
│   ├── helpfiles/          # On-system 7-bit ASCII reference manual (`/dos/helpfiles/`)
│   ├── lib/                # Reusable Midway libraries, BIOS/DOS ABIs & test harness (`/dos/lib/`)
│   ├── midway/             # Native Oasis32 Midway (`mwa`, `mwc`, `mwtest`, specs & `.mwtest` suite)
│   ├── hw_test/            # Unified bare-metal hardware & SD/OAFS test suite (`hw_test.obt`)
│   ├── build.cq            # Builds all system images, DOS tools, tests, and `o32_src.opack`
│   └── test.cq             # Runs system Tier-1 unit tests on host (`--emu`) or Oasis32 DOS
├── ws/                     # User workspace demo (packs directly to /ws; uses bare `/dos/lib` imports)
│   ├── ROOT                # Workspace root tag
│   ├── apps/               # Standalone DOS-hosted applications (`golfpaint/`)
│   ├── boot_images/        # Standalone bootable demo images
│   ├── itty/               # Itty scripting language (Oasis32 VM/compiler, bindings, docs & tests)
│   ├── build.cq            # Builds all demo boot images, apps, Itty, and `ws_src.opack`
│   └── test.cq             # Runs workspace Tier-1 unit tests on host (`--emu`) or Oasis32 DOS
├── host/                   # Host-only cross-tooling operating on `o32/` and `ws/`
│   ├── assets/             # Host source media (e.g. `boot_menu_background.bmp`)
│   ├── bin/                # Optional 1-line Windows `.cmd` shims (`mwc`, `cq`, `oasis_term`, ...)
│   ├── docs/               # Host guides (`Building.md`, `OasisTerm.md`, `Testing.md`), `internal/`, `future/`
│   ├── itty/               # Itty Python reference interpreter & host Tier-1 test runner
│   ├── midway/             # Midway Python reference compiler (`mwc.py`/`mwa.py`) & Layer-2 runners
│   └── tools/              # Serial console (`oasis_term.py`), `.cq` runner, OAXF/OAFS/CLI tools, `DosSim` & tests
├── images/                 # Documentation photos, screenshots, and hardware diagrams
└── TASKS.md                # In-flight engineering tasks, bugs, and upcoming features
```

## Documentation
* **User & programmer documentation (ASCII reference manual, designed to live on Oasis32)**
  * [host/docs/README.md](host/docs/README.md) — Documentation index
  * [o32/helpfiles/toc.txt](o32/helpfiles/toc.txt) — Top-level table of contents covering system architecture (`arch.txt`, `memmap.txt`, `boot.txt`, `video.txt`, `cp437.txt`), BIOS `ecall` ABI (`bios.txt` and per-block `bios-*.txt`), Oasis32 DOS (`dos.txt`, `dos-abi.txt`, `commands.txt`, and per-command helpfiles including `ed.txt`), and formats/libraries (`oafs-format.txt`, `oafs-api.txt`, `oaxf-protocol.txt`, `oaxf-api.txt`, `paths.txt`, `paths-api.txt`, `glob-api.txt`, `textbuf-api.txt`, `font-format.txt`). This also includes, by reference:
    * **The RISC-V Instruction Set Manual, Volume I, Unprivileged Architecture:** [PDF](https://docs.riscv.org/reference/isa/_attachments/riscv-unprivileged.pdf) | [Web](https://docs.riscv.org/reference/isa/unpriv/unpriv-index.html)
    * **The RISC-V ELF psABI Specification (ILP32):** [PDF](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/releases/download/v1.0/riscv-abi.pdf) | [Web (Calling Convention)](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/blob/master/riscv-cc.adoc)
* **Host tooling & project roadmaps (Markdown)**
  * [host/docs/Building.md](host/docs/Building.md) — Host-side cross-compiling, `.cq` / CLI build workflows, DOS install-bundle packaging, and `host/tools/oaxf_*.py` serial transfer tools.
  * [host/docs/OasisTerm.md](host/docs/OasisTerm.md) — Host desktop CP437 serial console (`host/tools/oasis_term.py`), drag-and-drop OAXF send, auto-receive, and **Build & Send** / TCP proxy usage.
  * [TASKS.md](TASKS.md) — In-flight engineering tasks, bugs, and upcoming features.
  * [host/docs/future/](host/docs/future/) — Speculative/future design notes ([DigitalAudio.md](host/docs/future/DigitalAudio.md), [ImageFormats.md](host/docs/future/ImageFormats.md)).
* **Internal documentation (for working on the hardware or BIOS)**
  * [host/docs/internal/Hardware.md](host/docs/internal/Hardware.md) — RP2350 wiring, pinout, and peripheral bring-up details.
  * [host/docs/internal/BootBehavior.md](host/docs/internal/BootBehavior.md) — splash screen, auto-boot, interactive boot menu, and serial loaders.
  * [host/docs/internal/ExecutionModel.md](host/docs/internal/ExecutionModel.md) — single-core M-mode model, interrupts, and `ecall` ABI dispatch.
  * [host/docs/internal/VideoArchitecture.md](host/docs/internal/VideoArchitecture.md) — Core 1 Video Coprocessor, HSTX DVI scanout, and 4-layer compositing.
  * [host/docs/internal/MemoryMap.md](host/docs/internal/MemoryMap.md) — internal Flash, SRAM, scratchpad, and USB DPRAM layout.

## Disk Images & Demo Programs

Oasis32 comes with `Oasis32 DOS` and a collection of standalone disk images that demonstrate the system's features. You can build these on a modern host via `host/tools/run_cq.py`, `host/midway/python/mwc.py`, or the **Build & Send** panel in `host/tools/oasis_term.py`, then send the disk image to Oasis32 via USB serial (using `oasis_term.py` or `host/tools/oaxf_send.py`). In the Oasis32 BIOS, choose `Boot from serial` to boot directly to the sent image, or `Write disk from serial` to write it to an SD card.

* **[o32/dos/](o32/dos/):** Oasis32 DOS — resident shell, `OasisFS` file manager, `dl`/`ul` OAXF serial file transfer, `ed` fullscreen text editor, `serialterm` serial terminal, `fontedit` 8×8 font editor, on-system `help` manual, and launcher for both DOS-hosted programs and standalone bootable disk images.
* **[o32/test_suite/](o32/test_suite/):** Unified on-device test suite (Tier 1 hermetic RAM-only unit tests for `strings`, `path`, `glob`, `font`, `textbuf`, and `ed` UI/viewport libraries; Tier 2/3 disk, filesystem, and hardware integration tests).
* **[ws/boot_images/hello_world/](ws/boot_images/hello_world/):** A minimal starter program that clears the screen and prints `"Hello world!"` via the BIOS text console syscalls.
* **[ws/boot_images/paint/](ws/boot_images/paint/):** An interactive paint boot image demonstrating keyboard, mouse, sprites, and bitmap graphics.
* **[ws/boot_images/hardware_demo/](ws/boot_images/hardware_demo/):** A full-system diagnostic, regression, and load test exercising every BIOS subsystem all at once—640×480 grid and bouncing XOR box, text overlay with periodic full-screen reverse-attribute toggling, 16 hardware sprites across blend/flip/layer modes, LED cycling, piezo beeps, serial echo, keyboard/mouse event logging, and SD card block writes and verified reads.
* **[ws/boot_images/video_disable/](ws/boot_images/video_disable/):** An interactive demonstration of per-layer video disabling.
* **[ws/boot_images/churn_vram/](ws/boot_images/churn_vram/):** **⚠️ WARNING — PHOTOSENSITIVITY / RAPID FLICKERING PATTERN ⚠️:** Continually writes pseudorandom values to every byte of Video RAM as a fuzz test to confirm that the video coprocessor is resilient to arbitrary/malformed data. Expected behavior is rapid white noise and intense, unpleasant flickering with no hanging or video signal loss.
* **[ws/apps/golfpaint/](ws/apps/golfpaint/):** A DOS-hosted paint/golf application.
