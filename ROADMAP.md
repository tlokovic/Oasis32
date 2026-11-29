# Oasis32 Development Roadmap

## Project Overview

The objective of the **Oasis32** project is to construct a self-contained computer powered by the Raspberry Pi Pico 2 that can be programmed completely from bare-metal RISC-V assembly with zero third-party software, drivers, or SDKs.

The roadmap is divided into four sequential phases:
1. **Phase 1: Test Hardware with Pico C++ SDK:** Incrementally assemble, solder, and electrically verify the hardware peripherals using a non-blocking C++ test harness. Once complete, all soldering tools are put away and the physical platform is frozen as known-good.
2. **Phase 2: Port Test Harness to RISC-V Assembly:** Re-implement the full test harness in pure, bare-metal RISC-V assembly with zero linked libraries or SDK code, establishing our hardware-abstraction foundation.
3. **Phase 3: System ROM / BIOS & Bootloader:** Establish the project's representational foundation (layered headers, preprocessed linker scripts, and CMake boundary enforcement) and build the Flash-resident Oasis32 BIOS, stable ROM ABI, and SD-card bootloader.
4. **Phase 4: SD-Card Software & OS Development:** Develop standalone bootable demos, utilities, and the native Oasis32 operating system (interactive console, shell/monitor, custom filesystem, and program loader) as SD-card payloads targeting the published BIOS ABI.

---

## Phase 1 (COMPLETE): Test Hardware with Pico C++ SDK

The goal of this phase is to confirm that the hardware is functioning and electrically sound. To eliminate ambiguous faults (distinguishing bad solder joints from register or compiler bugs), all hardware bring-up is conducted in C++ using the official Raspberry Pi Pico SDK (but no other libraries).

Peripherals are attached and tested one at a time. If an addition introduces a fault, the issue is isolated immediately to the newly attached component.

### Test Harness Behavior

All development in Phase 1 lives in `test_harness/cpp/`. 

On startup, the test harness enters a **non-blocking cooperative polling loop** on a single RISC-V core (`rp2350-riscv`). Rather than using blocking delays (which would starve UART receive FIFOs or cause visual stutter), the loop continuously checks hardware timestamps alongside peripheral status registers to run the following tasks concurrently:

* **LEDs:** Blink the Red, Green, and Blue LEDs sequentially, advancing once per second.
* **Piezo:** Beep the piezo once every three seconds for a duration of **100 ms at 1 kHz** (started and stopped non-blockingly via timer comparison).
* **Serial Heartbeat:** Print an incrementing timestamp/counter message to the debug serial port (`UART0`) once a second.
* **Serial Echo:** Immediately echo incoming keystrokes from `UART0` back to the host terminal.
* **HDMI Display:** Maintain a **640×480 monochrome (1 bpp) framebuffer** in SRAM (38,400 bytes). Render a static 1-pixel outer border `(0,0)–(639,479)` and a word-aligned **20×15 grid of 32×32-pixel cells** to verify native 640×480 framing and bit order, plus a **32×32 XOR box** that glides at ~60 px/s and bounces off the border on a non-blocking timer.
* **Keyboard/Mouse:** Poll the CH9350 bridge (`UART1`) for framed serial HID packets, decode incoming events, and log a human-readable summary to the debug serial port (`UART0`).
* **SD Card:** Treat the SD card as a raw block device over SPI. Once a second, write a 512-byte test pattern to a rotating block address, read it back, verify data integrity, and log pass/fail status over `UART0`.

### C++ Constraints & Toolchain
* **Target Architecture:** RP2350 Hazard3 RISC-V (`PICO_PLATFORM=rp2350-riscv`, `PICO_BOARD=pico2`).
* **Strictly Non-Blocking Runtime:** The main loop must never use `sleep_ms()` or blocking busy-waits. Short, bounded waits are restricted strictly to one-time boot initialization (e.g., crystal oscillator lock, SD card power-up handshake).
* **Progressive Reduction:** Where helpful, high-level SDK helper routines may be progressively refactored down to direct hardware register operations (`sio_hw`, `uart0_hw`, etc.) to serve as direct blueprints for Phase 2.

### Sub-Phase 1a (COMPLETE): Host-Side Tools & Baseline C++ Blink

#### Hardware
Bare, unmodified Raspberry Pi Pico 2 (using the onboard LED on `GPIO25`).

#### Software & Setup
* Install the Raspberry Pi Pico extension in Antigravity IDE / VS Code to configure the Pico SDK, RISC-V toolchain (`riscv32-unknown-elf`), CMake, Ninja, and `picotool`.
* Configure `test_harness/cpp/` with a standalone `CMakeLists.txt` targeting `rp2350-riscv` and `pico2`.
* Implement non-blocking timer-based blink on `GPIO25` and verify flash & execution on hardware.

### Sub-Phase 1b: Solder LEDs, Piezo, and Reset

#### Hardware
Solder the status LEDs (Red, Green, Blue), Piezo buzzer, and momentary reset button to the Pico 2.

#### Software
* Configure a free-running hardware timer or microsecond counter for non-blocking scheduling.
* Add the 1-second cycling Red -> Green -> Blue sequence to the non-blocking loop.
* Add the once-every-3-seconds 100 ms @ 1 kHz piezo beep (driven via PWM or timer-toggled GPIO).
* Verify that pressing the reset button cleanly restarts the sequence (and enters `BOOTSEL` mode when held with `BOOTSEL`).

### Sub-Phase 1c (COMPLETE): Solder Serial Port (CP2102N Debug Port)

#### Hardware
Solder the CP2102N USB-to-UART bridge (`UART0`, `GP0` TX, `GP1` RX).

#### Software
* Initialize `UART0` at 115200 baud, 8N1.
* Transmit a boot banner message upon startup.
* Add the once-per-second status/heartbeat message to the main loop.
* Poll `UART0` on every main loop iteration and immediately echo any received characters back to the host terminal. Rather than printing the characters raw, it should print a separate line with "Serial character received:" with decimal, hex, and binary representations of the character.

### Sub-Phase 1d (COMPLETE): Solder Display (DVI Sock)

#### Hardware
Solder the Adafruit DVI Sock (`GP12–GP19`).

#### Software
* Allocate the 640×480 1 bpp monochrome framebuffer (38,400 bytes).
* Configure `PLL_SYS` / `CLK_HSTX`, the `HSTX` serializer/crossbar, and DMA channels to stream out 640×480 @ 60 Hz video.
* Render a static 1-pixel outer border `(0,0)–(639,479)` with a word-aligned `20×15` (`32×32` px) grid, and in the non-blocking main loop animate a `32×32` XOR box bouncing off the border (~60 px/s) without interrupting LED or UART tasks.

### Sub-Phase 1e (COMPLETE): Solder Keyboard/Mouse Host (CH9350)

#### Hardware
Solder the CH9350 Dual USB Host-to-UART module (`UART1`, `GP20` RX, `GP21` TX) and set hardware DIP switches to Lower Computer Mode, 115200 Baud, State 2.

#### Software
* Initialize `UART1` at 115200 baud, 8N1.
* In the main loop, poll `UART1` to parse incoming `0x57 0xAB`-framed serial HID packets (and transmit handshake replies if required).
* Print decoded keypresses and mouse movement summaries over debug `UART0`.

### Sub-Phase 1f: Solder SD Card Breakout

#### Hardware
Solder the SD card breakout (`SPI0`, `GP2–GP6`).

#### Software
* Initialize `SPI0`, execute the SD SPI initialization sequence (`CMD0`, `CMD8`, `ACMD41`, `CMD58`), and switch to high-speed SPI.
* In the main loop, non-blockingly write a 512-byte test pattern once per second across a rotating block ring, read it back, verify integrity, and log pass/fail status over `UART0`.
* **Hardware Milestone Complete:** The physical hardware is now 100% assembled, tested under full concurrent load, and physically validated. Soldering and wiring tools can be packed away.

---

## Phase 2 (COMPLETE): Port Test Harness to RISC-V Assembly

With physical hardware integrity proven and frozen, the entire test harness is ported to pure bare-metal RISC-V assembly in `test_harness/asm/`. The assembly version reproduces the exact same concurrent polling behavior as the C++ harness, proving full bare-metal control of all peripherals without any linked libraries or third-party code.

### Key Assembly-Specific Architecture & Details
* **Zero Linked SDK / Runtime:** Pure bare-metal assembly compiled with `riscv32-unknown-elf-gcc`/`as`/`ld` using `-nostdlib -nostartfiles -march=rv32imac_zicsr_zifencei -mabi=ilp32`.
* **Boot Metadata (`PICOBIN`):** Embed a hand-crafted `IMAGE_DEF` block in the first 4 KB of flash declaring the RP2350 Hazard3 architecture, vector table, and execution entry point, converted into a `.uf2` via `picotool`.
* **Custom Linker Script (`memmap.ld`):** Explicitly maps flash (`0x10000000`), SRAM banks (`0x20000000`), stack pointer, and the 1 bpp framebuffer address space.
* **Direct Hardware Initialization:**
  * **Clocks:** Switch from boot `ROSC` to 12 MHz `XOSC`, configure `PLL_SYS` for system execution and HSTX pixel clock generation.
  * **Subsystem Un-gating:** Explicitly clear reset bits in `RESETS->RESET` and poll `RESETS->RESET_DONE` for all active peripherals (`IO_BANK0`, `PADS_BANK0`, `UART0`, `UART1`, `SPI0`, `PWM`, `HSTX`, `DMA`).
  * **Pad Isolation:** Explicitly clear the RP2350 pad isolation latch bit (`ISO`, bit 8) in `PADS_BANK0` across all configured pins.
* **Non-Blocking Architecture:** Replicate the C++ non-blocking state machine using RISC-V CSR/hardware timers and peripheral FIFO/status flags.

---

## Phase 3 (COMPLETE): System ROM / BIOS & Bootloader

With bare-metal peripheral control proven in Phase 2, Phase 3 builds the permanent, Flash-resident **Stage-1 System ROM (BIOS & Bootloader)** described in `docs/BootBehavior.md`. Rather than modifying `test_harness/asm/` (which remains preserved as a standalone Phase 2 reference), Phase 3 learns from it to establish a clean, modular multi-file architecture and the representational foundation that will support both BIOS and SD-card development.

### Architectural Constraints
* **Zero Linked SDK / Runtime:** Pure bare-metal RISC-V assembly (`-nostdlib -nostartfiles -nodefaultlibs`).
* **Strict ABI Boundary:** Public contracts live in `include/` (`abi/` headers + `ld/sd_payload.ld.S`); all RP2350 register maps, Oasis32 pin wiring (`hw/`), and BIOS-private state live strictly inside `bios/internal/` and are never exposed to `disks/`.
* **Single Source of Truth:** Shared constants use pure `#define` headers (`.h`) consumed by both `.S` sources and preprocessed `.ld.S` linker script templates via a shared `cmake/oasis32.cmake` helper.

### Sub-Phase 3a (COMPLETE): Architectural Decisions & Representational Foundation
* Architectural decisions finalized in `docs/BootBehavior.md` (interactive `UART0` boot menu, packed 32-byte `"OA32"` disk image format with IEEE CRC-32, raw binary serial loader/writer), `docs/ExecutionModel.md` (single-core M-mode programmer model, BIOS-owned Vectored `mtvec` with `mscratch` IRQ stack, `ecall` ROM ABI with OS extension hook), `docs/VideoArchitecture.md` (Core 1 hidden Video Coprocessor compositing `80×60` `TEXT_BUF` + glyph-major `256×8` `FONT_RAM` + `16` masked `16×16` hardware sprites across `58` patterns onto `640×480` `FRAMEBUF`), and `docs/MemoryMap.md` (464 KB contiguous User SRAM + 48 KB Public Video Block + 4 KB BIOS-private USB DPRAM).
* Created `cmake/oasis32.cmake` with the `oasis32_abi` interface target, `.ld.S` preprocessing helper (using `gcc -E -P -x c` with `DEPFILE` tracking), and bare-metal disk target helper.
* Authored the public ABI headers (`include/abi/memory_map.h`, `boot_header.h`, `bios_abi.h`, `devices.h`) and shared `include/ld/sd_payload.ld.S`.
* Authored the private BIOS headers (`bios/internal/hw/`, `bios_ram.h`, `bios_flash.h`, `bios_config.h`) and `bios/ld/bios.ld.S`.

### Sub-Phase 3b (COMPLETE): Subsystem-by-Subsystem Driver & `ecall` ABI Bring-Up (`hardware_demo`)
Rather than implementing all drivers first and wiring the `ecall` ABI afterward, Phase 3b brings up **one subsystem at a time**—implementing its resident driver under `bios/src/`, finalizing its public `ecall` contract in `include/abi/`, wiring it into the Vectored `mtvec` dispatcher (`bios/src/abi_dispatch.S`), and immediately validating it on hardware via `bios/src/hardware_demo.S` called from `bios/src/main.S`.

* **Strict ABI Validation Rule:** `bios/src/hardware_demo.S` reconstructs the full Phase 2 test harness behaviors using **only** `include/abi/` headers and `ecall` BIOS calls (zero `bios/internal/` includes or direct MMIO). Once all subsystems are validated, `hardware_demo.S` remains permanently resident in the System ROM as boot menu option `3`, providing rapid on-device diagnostics and regression testing across future BIOS cleanups and refactorings.
* **Memory Isolation:** All BIOS-private driver state is confined to the 4 KB USB DPRAM (`0x5010_0000`, with `clk_usb` enabled from 12 MHz `XOSC` so `RESETS.RESET_DONE.USBCTRL` asserts while the USB controller remains disabled) and BIOS stacks/scanline buffers to Scratchpad Banks 8–9 (`bios_ram.h`), leaving 100% of Main SRAM user-facing (`memory_map.h`).
* **Subsystem Checklist:**
  * [x] **Core Bring-Up & Vectored `mtvec` Dispatcher:** `boot.S` (`PICOBIN` `IMAGE_DEF`, Bank 8 stack, USB DPRAM zeroing, `mtvec` Vectored Mode), `clocks.S` (12 MHz `XOSC` → 126 MHz `PLL_SYS` + 12 MHz `clk_usb`), and `abi_dispatch.S` (`ecall` dispatcher + OS extension hook).
  * [x] **Debug Serial (`uart0.S`):** `BIOS_SERIAL_READ` (`0x10`), `BIOS_SERIAL_TRY_READ` (`0x11`), `BIOS_SERIAL_WRITE` (`0x12`), `BIOS_SERIAL_TRY_WRITE` (`0x13`) — verified in `hardware_demo.S` (splash + dec/hex/bin echo).
  * [x] **Monotonic Timer (`timer.S`):** `TICKS` 1 MHz + `TIMER0` atomic 64-bit `BIOS_TIME_US` (`0x50`) — verified in `hardware_demo.S`.
  * [x] **Status LEDs (`leds.S`):** `BIOS_LED_WRITE` (`0x70`), `BIOS_LED_READ` (`0x71`) — verified in `hardware_demo.S` (non-blocking 1 s Red → Green → Blue cycle).
  * [x] **Piezo Buzzer (`piezo.S`):** `PWM3 A` `BIOS_AUDIO_TONE` (`0x60`, `0` = off, `16..20000` Hz) — verified in `hardware_demo.S` (non-blocking 100 ms @ 1 kHz beep every 3 s).
  * [x] **Keyboard / Mouse (`UART1` CH9350):** Define `BIOS_BLK_INPUT` (`0x30`) ABI, implement resident driver (and Core 0 `Xh3irq` buffering on the `mscratch` stack if needed), and add HID event logging to `hardware_demo.S`.
  * [x] **SD Card Block I/O (`SPI0` + `GP6` card detect):** Define `BIOS_BLK_SD` (`0x40`) ABI, implement resident block driver, and add rotating 512-byte write/read/verify to `hardware_demo.S`.
  * [x] **Core 1 Video Coprocessor — Bitmap Framebuffer (`video.S`, `HSTX` + ping-pong DMA):** Launch Core 1 via SIO FIFO (private stack & ping-pong line buffers in Scratchpad Bank 9), stream `640×480` 1 bpp `FRAMEBUF`, maintain VSYNC frame counter, and validate border/grid/XOR box in `hardware_demo.S`.
  * [x] **Core 1 Video Coprocessor — Text Overlay (`TEXT_BUF` + `FONT_RAM`):** Initialize `FONT_RAM` from default Flash 8×8 font, OR-composite `FRAMEBUF | FONT_RAM[TEXT_BUF]` per scanline on Core 1, define `BIOS_BLK_VIDEO` (`0x20`) ABI, and validate text overlay in `hardware_demo.S`.
  * [x] **Core 1 Video Coprocessor — Hardware Sprites (`SPRITE_OAM` + `SPRITE_PAT`):** Implement `VIDEO_CTRL.LATCH_OAM` frame-latching and 16 masked `16×16` hardware sprites (behind-text & in-front layers across 58 patterns) on Core 1, and validate sprites in `hardware_demo.S`.
  * [x] **System Control (`BIOS_BLK_SYS` `0x00`):** Define and implement `SYS_VERSION`, `SYS_REBOOT`, and `SYS_SET_OS_ECALL_HANDLER`.
  * [x] **Text Console & Hardware Cursor (`BIOS_BLK_TEXT` `0x80`):** Implement BIOS-managed cursor (`col`/`row`, visibility, blink rate (in number of 60 Hz frames) in USB DPRAM), Core 1 non-destructive cell inversion (`^ 0xFF`), `TEXT_CLEAR`, `TEXT_PUTC`/`PUTS` (Unix `\n`, wrap, auto-scroll), and `TEXT_SCROLL_UP`/`DOWN`.
  * [x] **Per-Cell Reverse Text Attributes (`TEXT_ATTR`) & 56 KB Video RAM Expansion:** Expand Public Video RAM from `48 KB` to `56 KB` (`0x2007_2000`–`0x2007_FFFF`, shifting User SRAM to `456 KB`, `0x2000_0000`–`0x2007_1FFF`), place a `4,800`-byte `TEXT_ATTR` buffer (`80×60`, 1 byte/cell, bit `0` = reverse `^ 0xFF`, bits `7:1` reserved `0`) immediately after `TEXT_BUF`, and expand `SPRITE_PAT` into the remaining space (`7,104` B = `111` patterns). Both `TEXT_ATTR` reverse and the hardware blinking cursor compose via XOR (`^ 0xFF`), so when the cursor is visible on a reversed cell, the two inversions cancel out and the cell temporarily renders in normal polarity (keeping the cursor clearly visible over highlighted text). Update `include/abi/` (`memory_map.h`, `devices.h`, `bios_abi.h`), Core 1 scanline compositing (`bios/src/video.S`), `BIOS_BLK_TEXT` (`bios/src/text.S` — clear/scroll `TEXT_ATTR` in lockstep + current attribute syscalls if desired), `hardware_demo.S`, and docs (`MemoryMap.md`, `VideoArchitecture.md`, `ProgrammersReference.md`).  `hardware_demo.S` should reverse all text characters once every five seconds to test worst-case performance and ensure that timing constraints are still met.


### Sub-Phase 3c (COMPLETE): Splash, Auto-Boot, Interactive Boot Menu & Stage-1 Loaders
Once all BIOS syscalls are validated via `hardware_demo.S`, update `bios/src/main.S` and add the Stage-1 loaders (`bios/src/bootloader.S`) according to `docs/BootBehavior.md`:
* [x] **Startup Splash & DVI Menu Shell (`bios/src/main.S`):** Display the 640×480 splash bitmap with a 5-pixel white outer border (for reliable DVI signal lock-on), play the startup tune, hold 3 seconds, and present the 80×60 DVI text-mode boot menu (`BIOS_BLK_TEXT` + `BIOS_BLK_INPUT`) with working option `3` (`hardware_demo`).
* [x] **Post-Splash Automatic SD Boot:** After the splash screen, check SD card presence (`GP6`) and validate LBA 0's packed 32-byte `"OA32"` Boot Image Header; if valid, immediately attempt to boot from the card, falling through to the interactive boot menu if no disk is inserted or the header is invalid (and printing any SD read or CRC-32 error to both `UART0` and DVI before halting).
* [x] **Live SD Card & Header Polling in Boot Menu:** Frequently poll SD card presence (`GP6`) while in the menu and dynamically update disabled states:
  * *No disk inserted:* Append `[disabled, no disk inserted]` to `[ENTER]` and `[2]` and ignore those keys; immediately re-evaluate when a disk is inserted.
  * *Disk inserted, invalid header:* Append `[disabled, not a valid OA32 header]` to `[ENTER]` and ignore `ENTER` (keeping `[2]` enabled so a valid image can be written); poll `GP6` regularly without re-reading LBA 0 while the card stays seated, updating only if the disk is removed (or after option `2` writes a new image).
  * *Disk inserted, valid header:* Enable both `[ENTER]` and `[2]`, reverting if the disk is removed.
* [x] **Stage-1 SD Bootloader (`ENTER` & Auto-Boot):** Initialize the SD card over `SPI0`, validate the packed 32-byte `"OA32"` Boot Image Header at LBA 0, copy payload bytes (starting at offset `32` of LBA 0 across subsequent sectors) into User SRAM, verify the payload's IEEE CRC-32 checksum, execute `fence.i`, and jump to `entry_addr` (printing any SD read or CRC-32 checksum error to both `UART0` and DVI, then halting).
* [x] **Raw Binary Serial Loaders (`UART0`):** Implement option `1` (prints `"Boot from serial: Transmit .oa32 file to boot from"` over `UART0` and performs raw binary serial-to-SRAM boot) and option `2` (prints `"Write SD card from serial: Transmit .oa32 file to write"` over `UART0` and performs raw binary serial-to-SD disk write buffered in User SRAM), including pre-transfer cancel (`ESC`), mid-transfer idle timeout, and CRC-32 verification (printing any serial read, header/bounds, SD I/O, or CRC-32 checksum error to both `UART0` and DVI, then halting).
* [x] **Hybrid Graphical/Textual Boot Menu (`bios/src/boot_menu_background.S`, `bios/src/main.S`):** Replace the purely textual, single-keystroke boot menu with a hybrid graphical/textual menu using `Up`/`Down` cursor navigation and `TEXT_ATTR` reverse-video highlighting:
  * *Embedded Background Bitmap:* Add `bios/src/boot_menu_background.S` (and corresponding `cmake/bmp_to_fb.py` build rule in `bios/CMakeLists.txt`) to embed `images/boot_menu_background.bmp` as a 640×480 1 bpp framebuffer image in Flash `.rodata`, mirroring `bios/src/splash.S` / `images/splash.bmp`.
  * *Hybrid Rendering & Configurable Layout:* Draw the background bitmap into `VIDEO_FRAMEBUF_BASE`, hide the hardware cursor, and overlay `Bios v<MAJOR>.<MINOR>.<PATCH>` (from `BIOS_SYS_VERSION`) plus the four static menu items stacked vertically (`Boot from disk`, `Boot from serial`, `Write disk from serial`, `Hardware Demo`). Expose the BIOS version `(col, row)`, first menu item `(col, row)`, and highlight bar width (in columns) as configurable `#define` parameters—initialized to fit the dark mid-lower-left region of `images/boot_menu_background.bmp` (e.g., version at `(6, 32)`, first item at `(7, 35)`, highlight width `26` starting at `col - 1`).
  * *Selection & Highlighting:* Highlight the currently selected menu item (defaulting to `Boot from disk`) via `TEXT_ATTR` reverse video starting 1 character to the left of the item text (`col - 1`) for the configured width. `Up` and `Down` cursor keys move selection with wrap-around; `Enter` invokes the highlighted item (clearing the background bitmap and text before handing off to loaders/demo).
  * *Remove Live SD Polling:* Remove the continuous `BIOS_SD_STATUS` polling and dynamic `[disabled, ...]` menu state updates; keep all menu item labels static and let the chosen loader report any missing-disk or invalid-header error when selected. Update `docs/BootBehavior.md` to match.
* [x] **Splash-Screen Boot Probing, Status Messages & Minimum Hold Time (`bios/src/main.S`, `bios/src/bootloader.S`):** Overlap SD card detection, `"OA32"` header inspection, and disk loading with the splash screen's DVI signal lock-on window rather than idling for 3 seconds beforehand:
  * *Minimum Splash Hold Time:* Record the splash start timestamp (`BIOS_TIME_US`) when the splash screen is displayed and enforce a configurable minimum total splash duration (`SPLASH_TIME_MINIMUM_US`, default `3,000,000` µs = 3 s) across **all** exit paths (boot menu, successful SD boot, and fatal SD/header/CRC errors).
  * *Configurable Splash Status Position:* Overlay splash status text via `BIOS_BLK_TEXT` at configurable `(col, row)` coordinates (default `COL = 1`, `ROW = 58`).
  * *No Disk Inserted:* Print `"No disk detected, going to boot menu..."` on the splash screen, wait until `SPLASH_TIME_MINIMUM_US` has elapsed, clear the splash screen, and enter the boot menu.
  * *Non-Bootable Disk (No `"OA32"` Magic):* Print `"Non-bootable disk detected, going to boot menu..."` on the splash screen, wait until `SPLASH_TIME_MINIMUM_US` has elapsed, clear the splash screen, and enter the boot menu.
  * *Bootable Disk (`"OA32"` Magic Present):* Print `"Booting from disk..."` on the splash screen and immediately validate the header fields, load the payload from SD into User SRAM, and verify its IEEE CRC-32.
    * On invalid header fields, SD init/read error, or CRC-32 mismatch: wait until at least `SPLASH_TIME_MINIMUM_US` has elapsed on the splash screen, then clear the splash screen and print the descriptive fatal error message to both serial and DVI before halting.
    * On success: wait until at least `SPLASH_TIME_MINIMUM_US` has elapsed on the splash screen, then clear/handoff (`fence.i`) and jump to the booted image.
  * Update `docs/BootBehavior.md` to match.

### Sub-Phase 3d (COMPLETE): End-to-End Boot Verification & Stage-2 Test Disk
* Build a standalone Stage-2 bootable test disk under `disks/` (which may mirror `hardware_demo` or be a dedicated Stage-2 verification payload) linking strictly against `include/abi/` and `include/ld/sd_payload.ld.S`.
* Verify the complete boot chain (via `1` serial-to-RAM boot, `2` serial-to-SD write + `ENTER` SD boot, and `3` built-in hardware demo) running on top of the resident Flash BIOS.

### Phase 3 Deliverable (COMPLETE): Oasis32 Programmer's Reference (`docs/ProgrammersReference.md`)
Drafted and evolved alongside Sub-Phases 3a–3d so it stays in exact lockstep with `include/abi/`, this manual serves as the authoritative, self-contained specification for programming Oasis32 (in the spirit of the *Commodore 64 Programmer's Reference Guide*).

* **Core Boundary Principle:** Defines everything an Oasis32 programmer needs—and is allowed—to know. The underlying RP2350, Pico 2, Hazard3, CH9350, CP2102N, and SD SPI hardware are treated strictly as hidden implementation details. The manual must **never** reference overly permissive vendor hardware datasheets or "slice" the RP2350 datasheet; if a raw RP2350 register ever needs to be mentioned, that signals a missing or leaking BIOS abstraction.
* **Circumscribed Programmer's Bookshelf:** Defers externally **only** to two standard specifications:
  1. **RISC-V Unprivileged ISA Specification** (`riscv-unprivileged.pdf`), scoped strictly by Oasis32's declared standard unprivileged ISA string (e.g., `RV32IMAC_Zifencei`; explicitly excluding `riscv-privileged.pdf` and Hazard3-proprietary `Xh3*` extensions).
  2. **RISC-V ELF psABI Specification** (`ILP32` calling convention).
* **Required Specification Chapters:**
  1. **Machine Model & Execution Rules:** 32-bit little-endian RISC-V, exact declared ISA string, nominal 126 MHz clock, single-core execution model, and explicit prohibition on direct MMIO, privileged CSR, or reserved-memory access.
  2. **Memory Map Contract:** User SRAM window (`USER_RAM_BASE`–`USER_RAM_END`), initial 16-byte-aligned stack top (`USER_STACK_TOP`), reserved/off-limits zones, and usage of `include/abi/memory_map.h` and `include/ld/sd_payload.ld.S`.
  3. **Bootable Disk Format & Startup State:** Exact packed 32-byte `"OA32"` Boot Image Header binary layout (including IEEE CRC-32), guaranteed CPU/peripheral state upon jumping to the payload entry point, and clean exit/reboot semantics.
  4. **BIOS ABI & Calling Contract:** `ecall` invocation mechanism (`a7` service ID, `a0–a5` arguments, `a0` return), `ILP32` register preservation rules, and standard return/error codes.
  5. **Resident BIOS Services Reference:** Complete input/output, blocking/non-blocking, and error specifications for Display (`640×480` 1 bpp `FRAMEBUF` with `80`-byte stride and bit-to-pixel ordering, `80×60` `TEXT_BUF` & `TEXT_ATTR` per-cell reverse attributes, glyph-major `256×8` `FONT_RAM` OR-compositing rule, `VIDEO_CTRL`, `16`-slot `SPRITE_OAM` & `111`-pattern masked `16×16` `SPRITE_PAT`, VSYNC/frame counter), Text Console (`BIOS_BLK_TEXT` `0x80`: cursor pos/state & 60 Hz blink, `CLEAR`, `PUTC`/`PUTS` with Unix `\n`/wrap/auto-scroll, `SCROLL_UP`/`DOWN`, `SET_ATTR`/`GET_ATTR`), Keyboard/Mouse polling & report formats, SD 512-byte LBA block read/write & capacity, Debug Serial Console, monotonic µs System Time, Piezo Audio tone control, 3-bit Status LEDs, and System Control (version, reboot, `SYS_SET_OS_ECALL_HANDLER`).
  6. **Self-Contained Appendices:** Compact 1-page USB HID Keyboard (`Usage Page 0x07`) scan code & modifier table (avoiding the external USB HID Usage Tables PDF), ASCII table, public `include/abi/*.h` quick reference, and built-in startup boot menu & raw serial loader usage.

---

## Phase 4: SD-Card Software & OS Development

With the Flash-resident System ROM stabilized and the SD boot chain verified, Phase 4 shifts development to swappable **Stage-2 Bootable Disks** in `disks/`. All software in this phase interacts with the machine strictly through the published BIOS ABI in `include/abi/`.

### Core Objectives
* **Standalone Demos & Utilities:** Build small bootable SD-card programs to validate and stress-test BIOS ABI services (video, input, storage, audio, serial).
* **Interactive Text Console:** Connect keyboard input and display output via the BIOS ABI to implement a text-mode terminal with an integrated font renderer and line-editing capabilities.
* **Command Shell & Monitor:** Provide an interactive REPL with built-in commands for memory inspection/modification, diagnostics, and execution control.
* **Block Storage & Filesystem:** Build a custom filesystem on top of the BIOS SD block I/O services to persist files, configuration, and programs.
* **Program Loading & Execution:** Implement an OS-level loader capable of reading user programs from the filesystem into User SRAM, transferring execution, and returning cleanly to the OS shell.

### Pending BIOS & Spec Updates
* [x] **Allow Code Execution & BIOS Data Pointers in Public Video RAM (Loader Trampoline Support):** Lift the data-only restriction on Public Video RAM (`0x2007_2000`–`0x2007_FFFF`) so Stage-2 OSes and launchers can copy loader trampolines (code, strings, staging buffers, and temporary stack) into unused Video RAM (e.g., `SPRITE_PAT`) and overwrite 100% of User SRAM (`0x2000_0000`–`0x2007_1FFF`) without memory-reservation conflicts:
  * **BIOS Pointer Bounds (`bios/src/`):** Widen the data-pointer upper bound in `sd_read` / `sd_write` (`bios/src/sd.S`), `text_puts` (`bios/src/text.S`), and `input_kbd_state` (`bios/src/input.S`) from `USER_RAM_BASE + USER_RAM_SIZE` (`0x2007_2000`) to `VIDEO_RAM_BASE + VIDEO_RAM_SIZE` (`0x2008_0000`), rebuild the BIOS, and verify on hardware. Keep `"OA32"` boot headers (`bios/src/bootloader.S`) and `BIOS_SYS_SET_OS_ECALL_HANDLER` (`bios/src/sys.S`) scoped to User SRAM.
  * **Video Coprocessor Resilience Invariant (`docs/VideoArchitecture.md`):** Add an explicit implementer requirement that Core 1 must remain completely resilient to arbitrary/malformed values in *every* Video RAM sub-region (including any future `VIDEO_CTRL` / `TEXT_ATTR` bits)—it may display garbage while arbitrary data is present, but must never trap, hang, or fail to recover once valid data is restored.
  * **Programmer's Reference (`docs/ProgrammersReference.md`):** Lift the data-only restriction on Public Video RAM (making the full 512 KB Public RAM window `R/W/X` with `fence.i`), and update the BIOS data-pointer contract to allow buffers/strings anywhere in `[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)` while keeping `"OA32"` headers and `BIOS_SYS_SET_OS_ECALL_HANDLER` scoped to User SRAM.
* [x] **Video RAM Fuzz / Stress-Test Disk (`disks/churn_vram`):** Build a standalone bootable disk program in `disks/churn_vram` using Marsaglia's `xorshift32` PRNG (`x ^= x << 13; x ^= x >> 17; x ^= x << 5`, unsigned right shift, seeded non-zero from `BIOS_TIME_US | 1`) that continuously loops forever writing pseudorandom 32-bit words across every byte of Public Video RAM (`VIDEO_RAM_BASE`..`VIDEO_RAM_END`), empirically stress-testing Core 1 Video Coprocessor resilience to arbitrary/malformed VRAM contents.
* [x] **Per-Layer Video Disable Bits in `VIDEO_CTRL`:** Add active-high, VBLANK-latched layer-disable bits to `VIDEO_CTRL_FLAGS_OFF` (`+0x00`)—bit `1` `DISABLE_BITMAP`, bit `2` `DISABLE_SPRITES_BEHIND`, bit `3` `DISABLE_TEXT`, and bit `4` `DISABLE_SPRITES_FRONT` (`0` = enabled default, preserving backward compatibility with boot value `0x01`). When `DISABLE_BITMAP = 1`, zero-fill the 20-word Bank 9 scanline buffer instead of reading `FRAMEBUF`; when `DISABLE_TEXT = 1`, skip both Layer 3 (`TEXT_BUF`/`FONT_RAM`/`TEXT_ATTR`) and Layer 3b (hardware cursor). Update `include/abi/devices.h`, `bios/src/video.S`, `docs/VideoArchitecture.md`, and `docs/ProgrammersReference.md`, maintaining full resilience to arbitrary bit patterns.
* [x] **Monotonic SD LBA Windowing (`BIOS_SD_NARROW`, `0x45`):** Add a general-purpose BIOS storage service `BIOS_SD_NARROW(a0 = offset_lba, a1 = sector_count) -> a0 = ERR_OK / ERR_NO_DEVICE / ERR_INVALID_ARG` that monotonically narrows the visible SD LBA window relative to the current window (`sd_lba_base` and `sd_lba_limit` in BIOS-private USB DPRAM, both `0` = full physical card by default):
  * **Relative Monotonic Semantics:** Requires card present & initialized (`SD_STATUS_READY`), `sector_count > 0`, `offset_lba < current_limit`, and `sector_count <= current_limit - offset_lba` (overflow-safe). On success, updates `sd_lba_base += offset_lba` and `sd_lba_limit = sector_count`. Subsequent calls narrow further relative to the active window—there is no API to widen or un-narrow.
  * **Transparent Translation & Reset:** `BIOS_SD_CAPACITY` returns `sd_lba_limit` when narrowed; `BIOS_SD_READ` / `BIOS_SD_WRITE` bounds-check `lba < sd_lba_limit` and add `sd_lba_base` before issuing `CMD17`/`CMD24`. Both `sd_lba_base` and `sd_lba_limit` automatically reset to `0` on hardware reset or actual SD card removal (detected via `IO_BANK0.INTR0.GPIO6_EDGE_HIGH` latch / `GP6` debounce in `bios/src/sd.S`, **not** unconditionally in `sd_init()`, so calling `BIOS_SD_INIT` on an already-seated card preserves the narrowing while any physical card swap resets it). Update `include/abi/bios_abi.h`, `bios/internal/bios_ram.h`, `bios/src/abi_dispatch.S`, `bios/src/sd.S`, and `docs/ProgrammersReference.md`.
* [x] **Multi-Slot SD Disk Switcher (`disks/multiboot`):** Build a standalone bootable disk launcher in `disks/multiboot` that partitions a single large SD card into up to **512 fixed-size 512 MiB (`1 << 20` = 1,048,576 sectors) virtual disk slots**, each hosting an independent `"OA32"` image *(depends on Video RAM code execution & BIOS data-pointer support, and `BIOS_SD_NARROW`)*:
  * **On-Disk Layout:** Region 0 (`LBA 0..1,048,575`) holds the immutable `multiboot` `"OA32"` image at LBA `0..N` (preserving its CRC-32), plus persistent metadata at a fixed offset outside the payload (e.g., **LBA `2048`**: 1-sector `"SWCH"` header containing magic, version, and `uint32_t current_slot`; **LBA `2049..2112`**: 64 sectors = `32,768` B holding `512 × 64 B` NUL-terminated slot names, 8 entries/sector, empty string `""` = `<unused>`). Slot $k$ starts at LBA `(k + 1) << 20`. At startup, query `BIOS_SD_CAPACITY` and set available slot count to $\min(512, \lfloor \text{total\_sectors} / 2^{20} \rfloor - 1)$. Auto-initialize the `"SWCH"` header and zero the slot table on first boot if the magic is absent.
  * **UI & Navigation:** Reuse the BIOS boot menu background bitmap (`images/boot_menu_background.bmp`), displaying `MultiBoot v<MAJOR>.<MINOR>.<PATCH>` in place of `Bios v...` with the menu in the same location, followed (after one blank line) by a `Slot <index>: <name>` (or `Slot <index>: <unused>`) indicator. `Up`/`Down` move menu selection (`TEXT_ATTR` highlight), `PageUp`/`PageDown` browse slots without writing to SD, and `Enter` runs the selected action.
  * **Menu Actions & Persistence:** Provide `Boot selected slot` (requiring both a non-empty slot name and a valid `"OA32"` header), `Write selected slot from serial` (validates `.oa32`, writes to Slot $k$'s base LBA, then prompts for a non-empty slot name up to 63 chars before saving), `Rename selected slot` (non-empty names only), `Clear selected slot` (sets name to `""`), `Boot from serial` (direct to RAM), and `Initialize switcher table` (with an *"Are you sure?"* confirmation to cleanly reset reused cards). Persist `current_slot` to SD **only** on boot or write (never on `PageUp`/`PageDown`).
  * **VRAM Trampoline Handoff & Slot Isolation:** `Boot selected slot` and `Boot from serial` copy a loader trampoline into unused Video RAM (e.g., `SPRITE_PAT`), load and CRC-32-verify the target `"OA32"` image into User SRAM (`0x2000_0000`–`0x2007_1FFF`), call `BIOS_SD_NARROW((slot + 1) << 20, 1 << 20)` (for `Boot selected slot`) so the booted program transparently sees its 512 MiB slot as an isolated LBA `0`..`1,048,575` SD card, restore clean display/stack (`USER_STACK_TOP`) state, execute `fence.i`, and jump to `entry_addr` so booted programs have 100% of User SRAM.
