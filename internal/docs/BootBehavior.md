# Oasis32 — Boot Behavior

## 1. Philosophy: A "Boot from Removable Disk" Computer

**Oasis32** is designed in the tradition of classic microcomputers (such as the IBM PC, CP/M machines, and the Commodore 64): it is a **"boot from removable disk" computer** with **no built-in operating system**.

Rather than flashing a monolithic OS into the Pico 2's onboard flash memory, the onboard flash holds only a compact, permanent **System ROM (BIOS & Bootloader)**. Once this System ROM stabilizes, the Pico 2 rarely—or never—needs to be re-flashed over USB in `BOOTSEL` mode. Instead, what the computer does on power-up or reset is determined entirely by the **boot disk** inserted into the SD card slot.

Programming and using the machine becomes a matter of populating SD cards with standalone demos, games, hardware utilities, or full operating systems, inserting a card, and pressing the Reset button.

---

## 2. Two-Stage Boot Chain & Memory Architecture

The RP2350 already contains an immutable silicon Boot ROM, so our architecture forms a clean multi-stage boot chain across three distinct memory regions:

```text
┌─────────────────────────────────────────────────────────────────────────┐
│ Stage 0: RP2350 Silicon Boot ROM         0x0000_0000 – 0x0000_7FFF     │
│ (32 KB immutable mask ROM)                                             │
│   • Handles USB BOOTSEL (UF2 flashing)                                 │
│   • Scans external flash for a valid PICOBIN IMAGE_DEF block           │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ Jumps to Flash entry point
                                     ▼
┌─────────────────────────────────────────────────────────────────────────┐
│ Stage 1: System ROM / BIOS               0x1000_0000+ (XIP Flash)      │
│ (Flashed once via UF2; treated as immutable once stabilized)           │
│   1. Hardware Bring-Up (POST / Init): clocks, PLLs, resets, pads, I/O  │
│   2. Resident BIOS / HAL Services: reusable low-level hardware drivers │
│   3. SD Bootloader: reads Boot Header (LBA 0), copies payload to SRAM  │
└────────────────────────────────────┬────────────────────────────────────┘
                                     │ fence.i + jump to Entry Point
                                     ▼
┌─────────────────────────────────────────────────────────────────────────┐
│ Stage 2: Bootable Disk Payload           0x2000_0000 – 0x2007_FFFF     │
│ (Loaded into 512 KB Main SRAM, Banks 0–7; plus 8 KB Scratch Banks 8–9) │
│   • Standalone demo, game, monitor, or full OS kernel + shell          │
│   • Calls back into Stage 1's Resident BIOS ABI for hardware I/O       │
└─────────────────────────────────────────────────────────────────────────┘
```

### Key RP2350 Physical Memory Regions

| Region | Physical Address Range | Size | Role in System Architecture | Datasheet Citation |
|:---|:---|:---:|:---|:---|
| **Silicon Boot ROM** | `0x0000_0000`–`0x0000_7FFF` | 32 KB | Immutable Stage-0 ROM built into RP2350 silicon. | `rp2350-datasheet.pdf §2.2.1, p. 26` |
| **XIP Cached Flash** | `0x1000_0000`–`0x13FF_FFFF` | 4 MB* | Hosts Stage-1 **System ROM / BIOS** (Execute-In-Place). | `rp2350-datasheet.pdf §2.2.2, p. 26` |
| **Main SRAM (Banks 0–7)** | `0x2000_0000`–`0x2007_FFFF` | 512 KB | Framebuffer, BIOS state, and Stage-2 **Boot Payloads**. | `rp2350-datasheet.pdf §4.2, p. 312` |
| **Scratchpad SRAM (Banks 8–9)** | `0x2008_0000`–`0x2008_1FFF` | 8 KB | Non-striped 4 KB scratchpad banks (e.g., per-core stacks). | `rp2350-datasheet.pdf §4.2, p. 312` |

*\*The RP2350 XIP window maps up to 64 MB; the Raspberry Pi Pico 2 board populates 4 MB of external QSPI flash.*

---

## 3. Architectural Components

### 3.1 Silicon Boot ROM (Stage 0)
The immutable 32 KB mask ROM inside the RP2350 (`rp2350-datasheet.pdf §2.2.1, p. 26`). It is responsible for low-level chip startup, `BOOTSEL` USB Mass Storage mode, and locating the `PICOBIN` `IMAGE_DEF` metadata block in external flash to launch our Stage-1 System ROM in Hazard3 RISC-V mode.

### 3.2 System ROM / BIOS Firmware (Stage 1)
Our permanent, bare-metal RISC-V assembly firmware stored in QSPI Flash and executed via Execute-In-Place (`XIP_BASE` = `0x1000_0000`). Like a classic **BIOS** (*Basic Input/Output System*), it has three responsibilities:

1. **Hardware Initialization (Bring-Up / POST):**
   * Configure the 12 MHz `XOSC` crystal, `PLL_SYS`, and system/peripheral clock multiplexers.
   * Deassert peripheral resets in `RESETS` and clear RP2350 pad isolation (`ISO`) bits in `PADS_BANK0`.
   * Initialize core peripherals: DVI/HSTX video output, `UART0` (debug serial), `UART1` (CH9350 keyboard/mouse), `SPI0` (SD card), `PWM` (piezo buzzer), `TIMER0`, and status LEDs.
2. **Resident BIOS / HAL Services:**
   * Keep low-level hardware-access routines permanently resident in XIP Flash so that SD-loaded software does not need to re-implement drivers for the display, keyboard/mouse, SD block I/O, serial port, timer, buzzer, or LEDs.
3. **Startup Screen, Auto-Boot & Interactive Boot Menu:**
   * Display the 640×480 boot menu background bitmap (`internal/bios/assets/boot_menu_background.bmp`, framed by a programmatically drawn 5-pixel white outer border to ensure reliable DVI/HDMI monitor and capture-card signal lock-on), play the startup tune, and hold for at least `SPLASH_TIME_MINIMUM_US` (currently 6 seconds).
   * Immediately check for an inserted SD card (`GP6`) with a valid packed 32-byte **Boot Image Header** (magic `"OA32"`) at LBA 0; if present and valid, automatically attempt to boot from it unless the user presses `F1` during the startup window.
   * Otherwise (no disk inserted, invalid header, or `F1` pressed), clear the status text and present the hybrid graphical/textual interactive boot menu over the already-displayed background on the 640×480 / 80×60 DVI display (controlled via USB keyboard `Up`/`Down` cursor keys and `Enter`), allowing the user to boot from an SD card (`Boot from disk`), write a raw binary boot image (`.oasis32-boot`) received over `UART0` to an SD card (`Write disk from serial`), or boot a raw binary boot image streamed directly into SRAM over `UART0` (`Boot from serial`).
   * Perform the SD SPI initialization handshake, read and validate the packed 32-byte **Boot Image Header**, copy the **Boot Payload** into User SRAM, verify its IEEE **CRC-32** checksum, synchronize the instruction stream (`fence.i`), and jump to the payload's entry point.

### 3.3 Stable ROM ABI (Application Binary Interface)
Because software on SD cards is assembled and linked independently of the System ROM, it must be able to call resident BIOS routines without breaking if the System ROM is ever updated or bug-fixed. Oasis32 decouples callers from Flash addresses using a RISC-V **`ecall` trap dispatcher** (`a7` service ID, `a0–a5` arguments, `a0` return value). For the complete privilege, interrupt, and `ecall` runtime contract, see [ExecutionModel.md](ExecutionModel.md).

### 3.4 Bootable Disk Image Format
Oasis32 uses a single, uniform raw binary **Boot Image Format** (`.oasis32-boot` on the host) both when stored raw on an SD card (starting at **LBA 0**) and when transmitted raw over the serial port (`UART0`, 115,200 baud 8N1, no flow control).

The image begins with a **packed 32-byte little-endian Boot Image Header**, followed immediately by the raw payload bytes at offset `0x20` (`32`):

| Offset | Size | Field | Encoding / Description |
|:---:|:---:|:---|:---|
| `0x00` | 4 bytes | `magic` | 4 ASCII bytes `"OA32"` (`0x4F, 0x41, 0x33, 0x32` in byte order; `0x3233414F` as a little-endian 32-bit word). Identifies a valid Oasis32 disk image. |
| `0x04` | 4 bytes | `load_addr` | 32-bit little-endian SRAM address where payload byte 0 is copied (must lie within User SRAM). |
| `0x08` | 4 bytes | `entry_addr` | 32-bit little-endian SRAM address to jump to when booting (must lie within User SRAM). |
| `0x0C` | 4 bytes | `payload_size` | 32-bit little-endian payload length in bytes (total disk image size minus the 32-byte header). `load_addr + payload_size` must lie within User SRAM. |
| `0x10` | 4 bytes | `crc32` | 32-bit little-endian standard IEEE 802.3 CRC-32 (polynomial `0xEDB88320`, init `0xFFFFFFFF`, final XOR `0xFFFFFFFF`) computed over the `payload_size` raw payload bytes. |
| `0x14` | 12 bytes | `reserved` | Reserved for future header extensions; must be zero (`0x00`) in ABI `0.1.0`. |
| `0x20` | `payload_size` bytes | `payload` | Raw Stage-2 payload bytes. On SD cards, the first up to 480 bytes share LBA 0 with the header, and subsequent bytes continue contiguously across LBA 1, LBA 2, etc. (trailing bytes in the final 512-byte sector are zero-padded when written). |

### 3.5 Startup Sequence, Boot Menu & Serial Transfer Workflow
The startup splash and interactive boot menu render directly on the 640×480 / 80×60 DVI display using the resident `BIOS_BLK_TEXT` and `BIOS_BLK_INPUT` (CH9350 USB keyboard) services, while raw boot image transfers (`1` and `2`) stream over the debug serial port (`UART0`, 115,200 baud 8N1).

#### Startup Screen, Overlapped SD Probing & Automatic Boot
On power-up or reset, after completing hardware initialization (POST):
1. **Boot Background & Minimum Hold Timer:** The System ROM copies the embedded 640×480 boot menu background bitmap (`internal/bios/assets/boot_menu_background.bmp`) into `FRAMEBUF` with a programmatically drawn 5-pixel white outer border `(0,0)–(639,479)` (critical for reliable DVI/HDMI monitor and capture-card active-frame lock-on), draws the BIOS version (`BIOS v<MAJOR>.<MINOR>.<PATCH>`), records the startup timestamp (`BIOS_TIME_US`), and plays the startup tune on the piezo buzzer. Across **all** exit paths (boot menu, successful auto-boot, `F1` menu override, and fatal errors), the System ROM guarantees at least `SPLASH_TIME_MINIMUM_US` (currently 6 seconds) total elapsed time on the startup screen before transitioning or clearing.
2. **Overlapped SD Probing & Status Feedback:** While the boot background and BIOS version remain displayed, the System ROM checks SD card presence (`GP6`), initializes the card if seated, reads LBA 0, and overlays status text directly on the screen (at configurable coordinates, default `COL = 2, ROW = 43`):
   * **No disk inserted:** Prints `"No disk detected, going to boot menu..."`, waits until `SPLASH_TIME_MINIMUM_US` has elapsed, clears the status row, and enters the interactive boot menu.
   * **Disk inserted, no `"OA32"` magic:** Prints `"Non-bootable disk detected, going to boot menu..."`, waits until `SPLASH_TIME_MINIMUM_US` has elapsed, clears the status row, and enters the interactive boot menu.
   * **Disk inserted with `"OA32"` magic:** Prints `"Booting from disk (or press F1 for boot menu)..."` and immediately validates the remaining header fields (`load_addr`, `entry_addr`, `payload_size`, SD capacity), copies the payload into User SRAM, and verifies its IEEE `crc32`:
     * On success, waits until at least `SPLASH_TIME_MINIMUM_US` has elapsed while polling `BIOS_KEYBOARD_TRY_READ` for a `KEY_F1` key-down event.
       * If `F1` is pressed during the startup window, replaces the status message with `"F1 pressed, going to boot menu..."`, finishes waiting until `SPLASH_TIME_MINIMUM_US` has elapsed, clears the status row, and enters the interactive boot menu.
       * Otherwise, performs a clean handoff (`fence.i`) and jumps to `entry_addr`.
     * On an invalid header field, SD init/read error, or CRC-32 checksum mismatch, waits until at least `SPLASH_TIME_MINIMUM_US` has elapsed, then clears the screen, prints a descriptive error message to **both serial and the DVI display**, and **halts**.

#### Interactive Hybrid Graphical/Textual Boot Menu
When entering the boot menu from startup, `internal/bios/assets/boot_menu_background.bmp` (with its 5-pixel white outer border) and `BIOS v<MAJOR>.<MINOR>.<PATCH>` are already on screen, so the System ROM simply clears the status row, flushes keyboard events, and overlays the three static menu items and navigation hint via `BIOS_BLK_TEXT` (redrawing the background, border, and version only when returning from a menu action that cleared the screen):

```text
  Bios v0.1.0

  Boot from disk
  Write disk from serial
  Boot from serial
```

* **Navigation & Highlighting:** The currently selected item (defaulting to `Boot from disk`) is highlighted using `TEXT_ATTR` reverse video starting 1 character to the left of the item text across a configurable highlight bar width. `Up` and `Down` cursor keys move the highlight with wrap-around; `Enter` clears both the background bitmap and text overlay and invokes the selected item.
* **Static Items (No Live SD Polling):** All three menu items remain static and selectable regardless of whether an SD card is currently inserted or contains a valid boot header. If the user selects an SD-dependent option when no valid disk is present, the loader reports a descriptive error message to both `UART0` and DVI and halts.

#### Menu Options
* **`Boot from disk`:**
  * Initializes the SD card (if needed), reads LBA 0 and validates the boot header, reads the payload bytes (starting at byte offset `32` of LBA 0, then continuing across LBA 1..N) into `load_addr`, verifies the payload against `crc32`, executes `fence.i`, and jumps to `entry_addr`. If no disk is inserted or the header is invalid, prints an error to both `UART0` and DVI and halts.
* **`Write disk from serial`:**
  * Prints `"Write SD card from serial (OAXF): Transmit boot image now"` over `UART0`, then receives the boot image via the BIOS-internal **OAXF v1** receiver (`oaxf_rx.S`, paired with `tools/oaxf_send.py` / CMake `send_<target>`) into a **User SRAM staging buffer first**, validates the 32-byte boot header, `total_size == 32 + payload_size`, and `crc32`, and only then initializes the SD card and writes the raw image (header + payload, zero-padding the tail of the final 512-byte sector) to the SD card starting at LBA 0.
  * *Why buffer in SRAM first?* `UART0` has no hardware flow control (`CTS`/`RTS`) and only a 32-byte RX FIFO, whereas an SD card flash write (`CMD24`) can stall for 10–250 ms. Buffering the complete image in User SRAM before touching the SD card completely eliminates UART FIFO overrun risk for all bootable images that fit in User SRAM, while OAXF adds CRC-16 framing and stop-and-wait flow control.
  * Once the write completes, returns to the boot menu (or halts with an error message on both `UART0` and DVI if no disk is inserted or an I/O error occurs).
* **`Boot from serial` (RAM-Only):**
  * Prints `"Boot from serial (OAXF): Transmit boot image now"` over `UART0`, then receives the boot image via **OAXF v1** into `USER_RAM_BASE` **without writing to the SD card**, validates the boot header and `total_size == 32 + payload_size`, moves the payload to `load_addr`, verifies `crc32`, executes `fence.i`, and jumps to `entry_addr`.
  * Supports cancelling before the first byte arrives (`ESC`, which never collides with OAXF Start Packet byte 0 `'O'` = `0x4F`), automatic CRC-16 retries, and mid-transfer stall timeouts.
  * Supports rapid host-to-target edit-assemble-test iteration with zero SD card swapping or wear.

*(Note: The hardware diagnostic demo now lives as a standalone Stage-2 bootable disk in `disks/hardware_demo`, where it can run safely sandboxed inside a MultiBoot slot and self-detects whether the inserted disk belongs to `hardware_demo` before issuing SD writes.)*

#### Validation & Error Handling
All errors encountered during bootup behaviors—including:
* Errors while reading (or writing) the SD card,
* Errors while reading from serial (e.g., invalid `"OA32"` magic, `load_addr`/`entry_addr`/`payload_size` outside User SRAM, or a mid-transfer stall timeout), and
* IEEE CRC-32 checksum mismatches while reading from either the SD card or serial

must print a descriptive error message to **both `UART0` (serial) and the DVI text display**, and then **halt** (until Reset). Printing to both outputs ensures the fault is immediately visible whether the user is watching the DVI monitor or an attached serial console. *(By contrast, an explicit pre-transfer cancel via `ESC` on the serial options is not an error and returns to the boot menu.)*

### 3.6 Bootable Disk Images / Stage-2 Payloads
Any software written to an SD card—ranging from tiny standalone graphics demos and games to a full operating system kernel, filesystem, and interactive shell.

* **SRAM Execution:** Payloads are linked to execute from User SRAM (`0x2000_0000`–`0x2007_FFFF`, excluding the BIOS-reserved region). Because the bootloader writes the payload's machine code into SRAM via data stores before jumping to it, the bootloader executes RISC-V's `fence.i` instruction prior to transfer so the instruction fetch pipeline observes the newly written instructions.
* **Development Workflow:** To run new software on the computer, assemble and link a payload targeting User SRAM on a host machine (automatically emitting the 32-byte Boot Image Header with its patched CRC-32), and stream the raw `.oasis32-boot` binary over `UART0` (e.g., via `tools/oaxf_send.py` or a CMake `send_<prog>-oasis32-boot` target)—using menu option `1` for instant RAM-only testing or menu option `2` to write a persistent boot disk onto an SD card.

---

## 4. Separation of Firmware and Software

This architecture establishes a clean boundary between two distinct layers of the project:

* **System ROM (BIOS & Bootloader) — Flash-Resident:** Stable, minimal, hardware-facing firmware. Changes infrequently once validated.
* **Boot Disks (Demos, Games, Monitor, OS) — SD-Card-Resident:** Rapidly iterable, swappable software that interacts with the machine strictly through the System ROM's BIOS ABI.

---

## 5. Repository Structure & Representational Foundation

To enforce the boundary between the Flash-resident System ROM and SD-card-resident software, the codebase is organized into a **two-layer include model** backed by build-system visibility rules.

### 5.1 Directory Layout

```text
Oasis32/
├── cmake/
│   └── oasis32.cmake            # Shared bare-metal & .ld.S preprocessing helpers
├── docs/                        # Public user documentation (Programmer's Reference)
├── include/                     # PUBLIC ABI (visible to both internal/bios/ and disks/)
│   ├── abi/
│   │   ├── memory_map.h         # Flash/SRAM regions, BIOS vs. User SRAM boundary
│   │   ├── boot_header.h        # LBA 0 Boot Image Header magic, offsets, flags
│   │   ├── bios_abi.h           # ABI entry point, service IDs / vectors, error codes
│   │   └── devices.h            # Public device constants (display geometry, HID, LEDs)
│   └── ld/
│       └── boot_image.ld.S      # Shared linker script template for SD payloads
├── disks/                       # Stage-2 Bootable SD-Card Payloads
│   └── ...
└── internal/                    # Private hardware & Stage-1 BIOS implementation
    ├── docs/                    # Internal hardware & BIOS architecture docs
    └── bios/                    # Stage-1 System ROM (Flash-resident)
        ├── CMakeLists.txt
        ├── assets/              # Embedded 1 bpp boot menu background bitmap
        ├── include/             # PRIVATE TO BIOS (never exposed to disks/)
        │   ├── hw/              # RP2350 silicon register maps & Oasis32 pin wiring
        │   ├── bios_ram.h       # Private BIOS SRAM buffers, driver state, DMA blocks
        │   ├── bios_flash.h     # PICOBIN IMAGE_DEF & internal ROM layout
        │   └── bios_config.h    # Clock/PLL tuning, UART divisors, DMA channel map
        ├── ld/
        │   └── bios.ld.S        # BIOS linker script template
        └── src/                 # Modular BIOS .S source files
```

### 5.2 Visibility Boundaries

* **Public ABI (`include/`):** Holds only the stable binary contract shared between Stage 1 (BIOS) and Stage 2 (SD payloads)—memory map boundaries, LBA 0 boot header layout, BIOS ABI entry points/service IDs, public device constants, and the shared SD payload linker template. Changes here are treated as breaking contracts.
* **BIOS Private (`internal/bios/include/`):** Holds all RP2350 silicon register definitions, Oasis32 board pin wiring (`hw/`), internal BIOS SRAM layouts, PICOBIN metadata, clock/PLL tuning, and DMA channel assignments. Keeping these strictly private ensures SD-card software hews exclusively to the published BIOS ABI and allows BIOS internals to be refactored without breaking existing boot disks.

### 5.3 Single Source of Truth Across Assembly & Linker Scripts

To avoid duplicating addresses or sizes between assembly sources and linker scripts:

* **Pure `#define` Headers (`.h`):** Shared constant headers contain only `#define` integer/hex expressions and `/* ... */` comments—no GAS `.equ` directives, no C types, and no integer suffixes like `U`/`UL` (which GNU `ld` rejects). Assembly-only helpers (such as GAS `.macro` wrappers) live in separate `.inc` files or are guarded with `#ifdef __ASSEMBLER__`.
* **Preprocessed Linker Scripts (`.ld.S`):** Both `internal/bios/ld/bios.ld.S` and `include/ld/boot_image.ld.S` are C-preprocessed into `.ld` files in the build directory at build time using the existing RISC-V toolchain (`riscv32-unknown-elf-gcc -E -P -x c`) with `-MD -MF` dependency files (`DEPFILE`) so edits to any included `.h` file automatically trigger re-preprocessing and relinking.

### 5.4 Build-Time Enforcement (`cmake/oasis32.cmake`)

A shared CMake helper module enforces the architectural boundary mechanically:

* Exposes `include/abi/` via a header-only `INTERFACE` target (`oasis32_abi`).
* Grants `internal/bios/` access to both `oasis32_abi` and its own `PRIVATE` `internal/bios/include/` include path.
* Grants `disks/` targets access **only** to `oasis32_abi` and the shared preprocessed `boot_image.ld`, so any accidental attempt by SD-card code to include a BIOS-private or raw hardware header fails at build time.

