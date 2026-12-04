# Oasis32 Programmer's Reference

**System Architecture, Memory Map, Video Subsystem & Resident BIOS ABI Specification**

| | |
|:---|:---|
| **Target System** | Oasis32 32-bit RISC-V Microcomputer |
| **Declared ISA** | `RV32IMAC_Zifencei` (32-bit little-endian, nominal 126 MHz) |
| **Calling Convention** | RISC-V `ILP32` |
| **BIOS ABI Version** | `0.1.0` (`0x0000_0100`) |

This manual is the authoritative, self-contained specification for programming the **Oasis32** computer in bare-metal RISC-V assembly, defining its machine model, memory map, disk format, video layouts, and resident BIOS `ecall` ABI.

---

## Preface

### Purpose, Audience & Scope

This manual defines the complete technical contract between Oasis32's resident System ROM (BIOS) and software loaded onto the machine from an SD card or over the serial port.

**Audience.** It is written for programmers building bare-metal RISC-V software for Oasis32—ranging from small graphics demos, games, and hardware utilities to full operating systems, shells, filesystems, and language toolchains. Readers are assumed to be comfortable with basic RISC-V assembly, hexadecimal/binary arithmetic, and memory-mapped data structures.

**Scope.** This document specifies:
* The programmer-visible CPU architecture, execution rules, and memory map.
* The bootable disk image format, interactive bootloader user interface, and guaranteed machine state at program entry.
* The unified 640×480 display memory layouts (bitmap framebuffer, programmable font, text overlay, and hardware sprite engine).
* The `ecall` calling convention, error codes, OS syscall extension hook, and every resident BIOS service.
* Practical guidance for cross-compiling Oasis32 software on a host computer and deploying disk images over the serial port.
* Self-contained reference appendices for keycodes, character sets, BIOS services, and public ABI headers (`include/abi/`).

Internal System ROM implementation details, physical board wiring, and underlying peripheral controller registers are intentionally outside the scope of this manual. Software written strictly against the contracts defined here will remain portable across future System ROM revisions.

### External References

This manual is self-contained for all Oasis32-specific behavior—including memory layouts, display formats, keycodes, character sets, and BIOS services. For underlying RISC-V instruction encodings and standard calling conventions, it defers **only** to two standard specifications:

1. **The RISC-V Instruction Set Manual, Volume I: Unprivileged Architecture** ([PDF](https://docs.riscv.org/reference/isa/_attachments/riscv-unprivileged.pdf) | [Web](https://docs.riscv.org/reference/isa/unpriv/unpriv-index.html)) — scoped strictly to Oasis32's declared ISA string, **`RV32IMAC_Zifencei`** (see §1.1 for the extension breakdown and exclusions).
2. **The RISC-V ELF psABI Specification (`ILP32`)** ([PDF](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/releases/download/v1.0/riscv-abi.pdf) | [Web (Calling Convention)](https://github.com/riscv-non-isa/riscv-elf-psabi-doc/blob/master/riscv-cc.adoc)) — standard ABI register names, caller-saved vs. callee-saved rules, 16-byte stack alignment, and 32-bit integer/pointer widths.

### Document Conventions

* **Byte Order & Data Sizes:** Oasis32 is **little-endian** (the least significant byte of a multi-byte value is stored at the lowest memory address). Throughout this manual, a *byte* is 8 bits (`uint8_t`/`int8_t`), a *halfword* is 16 bits (`uint16_t`/`int16_t`), a *word* is 32 bits (`uint32_t`/`int32_t`), and a *doubleword* is 64 bits.
* **Numeric Notation:** Hexadecimal numbers use the `0x` prefix; underscores (such as `0x2007_2000`) are used in prose and tables for readability and are omitted in assembly/header literals. Binary values use the `0b` prefix. Unprefixed numbers are decimal.
* **Bit Numbering & Field Notation:** `bit 0` is always the least significant bit (LSB). Multi-bit fields are written `bits [hi:lo]` inclusive (for example, `bits [7:0]` is the low byte of a 32-bit word).
* **Address & Value Ranges:** Ranges written `A`–`B` or `A..B` are **inclusive** of both endpoints. Half-open intervals written `[A, B)` include `A` and exclude `B`.
* **Register Names:** General-purpose registers are referred to by their standard RISC-V ABI names (`zero`, `ra`, `sp`, `gp`, `tp`, `t0–t6`, `s0–s11`, `a0–a7`).
* **BIOS Return Convention:** Every resident BIOS service that can fail (and all status-returning services) returns a signed 32-bit integer in `a0`, where `a0 >= 0` signals success and `a0 < 0` signals a standardized negative error code (`ERR_*`). Infallible unsigned-counter services (`BIOS_TIME_US`, `BIOS_VIDEO_FRAME_COUNT`, `BIOS_VIDEO_WAIT_VSYNC`) return raw `uint32_t` values in `a0` (see §4.2).
* **Symbolic Constants:** Identifiers in `ALL_CAPS` (such as `USER_RAM_BASE`, `VIDEO_FRAMEBUF_BASE`, `BIOS_TEXT_PUTC`, or `KEY_ENTER`) correspond verbatim to `#define` constants provided in the public ABI headers under `include/abi/`.

---

## 1. System Architecture & Machine Model

### 1.1 CPU & Instruction Set Architecture

Oasis32 presents a **single-core, single-threaded, 32-bit little-endian RISC-V** processor operating in a flat 32-bit physical address space with no virtual memory or address translation.

| Property | Specification |
|:---|:---|
| **Word Width & Endianness** | 32-bit (`XLEN = 32`), little-endian |
| **Execution Model** | Single-core, single-threaded, flat address space |
| **Nominal System Clock** | 126 MHz (~7.94 ns per cycle) |
| **Declared ISA String** | `RV32IMAC_Zifencei` |
| **Calling Convention** | RISC-V `ILP32` (32 general-purpose registers `x0–x31`, 16-byte stack alignment) |

#### Supported Extensions (`RV32IMAC_Zifencei`)

| Extension | Scope & Role on Oasis32 |
|:---|:---|
| **`RV32I`** | Base 32-bit integer instruction set, including `ecall` for invoking BIOS and OS services. |
| **`M`** | Hardware integer multiplication and division (`mul`, `mulh*`, `div`, `divu`, `rem`, `remu`). |
| **`A`** | Standard atomic memory operations (`lr.w`, `sc.w`, `amo*`). |
| **`C`** | 16-bit compressed instructions for compact code density; instruction addresses are 2-byte aligned. |
| **`Zifencei`** | Instruction-fetch synchronization (`fence.i`). Required after writing or loading machine code into Public RAM (User SRAM or Public Video RAM, e.g., by an OS program loader, loader trampoline, or self-hosted assembler) before jumping to it. |

#### Excluded Instructions & Timing Guidance
* **Strictly Unprivileged:** `Zicsr` (CSR access instructions), privileged instructions (such as `mret` and `wfi`), floating-point extensions (`F`/`D`), and all vendor-specific extensions are **excluded** from the Oasis32 ISA contract. Oasis32 disk builds targeting `-march=rv32imac_zifencei` enforce this boundary automatically at assemble time.
* **Timing Independence:** While the processor runs at a nominal 126 MHz, software should never rely on hand-tuned instruction delay loops for real-time pacing. Use `BIOS_TIME_US` (`0x50`) for microsecond timing and `BIOS_VIDEO_WAIT_VSYNC` (`0x21`) for 60 Hz frame synchronization.

### 1.2 Hardware Overview (Programmer's View)

From a programmer's perspective, Oasis32 is a clean, self-contained microcomputer with two direct memory regions (User SRAM and Public Video RAM; see §2) and a permanent Resident System ROM (BIOS) that abstracts all I/O peripherals behind `ecall`:

```text
                       ┌────────────────────────────────────┐
                       │       Oasis32 32-bit CPU           │
                       │   RV32IMAC_Zifencei @ 126 MHz      │
                       └────────┬──────────────────┬────────┘
                                │                  │
               Direct Load/Store│                  │ ecall (a7 = Service ID)
                                ▼                  ▼
┌────────────────────────────────────────┐   ┌──────────────────────────────────┐
│           512 KB Public SRAM           │   │    Resident System ROM (BIOS)    │
│                                        │   │                                  │
│  ┌──────────────────────────────────┐  │   │  • System Control & OS Hook      │
│  │ User SRAM (456 KB)               │  │   │  • Serial Port                   │
│  │ Code, Data, Heap, Stack          │  │   │  • Keyboard & Mouse (Buffered)   │
│  └──────────────────────────────────┘  │   │  • SD Card Storage (512 B LBA)   │
│                                        │   │  • Monotonic 64-bit Timer (1 us) │
│  ┌──────────────────────────────────┐  │   │  • Piezo Audio (16–20,000 Hz)    │
│  │ Public Video RAM (56 KB)         │  │   │  • Status LEDs (Red/Green/Blue)  │
│  │ Bitmap, Font, Text & Attr,       │◀─┼──▶│  • Video Sync & Font Reset       │
│  │ Control, & Hardware Sprites      │  │   │  • Text Console & Blink Cursor   │
│  └──────────────────┬───────────────┘  │   └──────────────────────────────────┘
└─────────────────────┼──────────────────┘
                      │ Autonomous Scanout (Zero CPU Overhead)
                      ▼
       ┌──────────────────────────────┐
       │   640×480 @ 60 Hz Display    │
       │  Bitmap + 80×60 Text Overlay │
       │  + 16 Masked 16×16 Sprites   │
       └──────────────────────────────┘
```

#### Subsystem Summary

| Subsystem | Capabilities | Access Interface |
|:---|:---|:---|
| **User Memory** | 456 KB contiguous read/write/execute SRAM (§2.2). | Direct load/store & instruction fetch |
| **Display & Sprites** | 640×480 @ 60 Hz monochrome bitmap, 80×60 OR-composited text overlay with per-cell reverse attributes, programmable 256-glyph 8×8 CP437 font, 16 masked 16×16 hardware sprites (111 patterns). | Direct load/store to Video RAM (§2.3, §5) + `BIOS_BLK_VIDEO` (`0x20`) |
| **Text Console** | Managed 80×60 cursor, character/string output with `\n`/`\r`/`\b`, per-cell reverse attributes, line wrap, auto-scroll, manual scroll, and non-destructive hardware blinking cursor. | `BIOS_BLK_TEXT` (`0x80`) |
| **Keyboard** | Interrupt-buffered 32-event queue, hardware-independent keycodes, modifier tracking, 6-key state snapshot, US ASCII translation, configurable typematic repeat. | `BIOS_BLK_INPUT` (`0x30`–`0x36`) |
| **Mouse** | Screen-space tracking (`0..639 × 0..479`), separate 16-event motion/wheel and button queues, live state snapshot, and coordinate warping. | `BIOS_BLK_INPUT` (`0x38`–`0x3F`) |
| **Removable Storage** | Raw 512-byte LBA sector read/write, capacity query, debounced hot-swap card detection, and monotonic LBA windowing. | `BIOS_BLK_SD` (`0x40`) |
| **Serial Port** | Full-duplex 115,200 baud, 8N1 byte stream (no hardware flow control) for host terminal I/O and boot transfers. | `BIOS_BLK_SERIAL` (`0x10`) |
| **System Timer** | Free-running 64-bit monotonic counter ticking at 1 MHz (1 µs resolution) since reset. | `BIOS_BLK_TIME` (`0x50`) |
| **Audio** | Single-channel square-wave piezo buzzer (16–20,000 Hz, `0` = silent). | `BIOS_BLK_AUDIO` (`0x60`) |
| **Status LEDs** | Three individually controllable indicator LEDs (Red, Green, Blue). | `BIOS_BLK_LED` (`0x70`) |
| **System Control** | BIOS version query, full hardware reset, and OS `ecall` extension hook (`a7 >= 0x0100`). | `BIOS_BLK_SYS` (`0x00`) |

All display refresh and background input buffering operate autonomously with zero polling burden on Oasis32 software. Programs simply write pixels, glyphs, or sprite descriptors into Public Video RAM and poll or block on BIOS services as needed.

### 1.3 Execution Rules & Honor-System Boundaries

In the tradition of classic microcomputers, Oasis32 executes loaded programs directly on the processor without virtual memory or runtime hardware memory protection. The boundary between Oasis32 software and the Resident System ROM is maintained by **architectural contract** (backed by assemble-time checks in the disk build toolchain).

#### Permitted Operations
Oasis32 software is free to:
* Execute any standard **`RV32IMAC_Zifencei`** instruction located within **User SRAM** or **Public Video RAM** (§2; executing `fence.i` after writing machine code before jumping to it).
* Read and write anywhere in **User SRAM** and **Public Video RAM** (§2).
* Invoke Resident BIOS services (`a7 = 0x0000`–`0x00FF`) and OS extensions (`a7 >= 0x0100`) using `ecall`.
* Register a custom `ecall` dispatcher inside User SRAM via `BIOS_SYS_SET_OS_ECALL_HANDLER` (`0x02`).

#### Prohibited Operations
Oasis32 software must **never**:
* **Execute Excluded Instructions:** Do not execute any instruction outside `RV32IMAC_Zifencei` (§1.1). Trap vectors, interrupt masks, and system status registers belong exclusively to the System ROM.
* **Access Reserved or Unmapped Addresses:** Do not read, write, or branch to any address outside User SRAM and Public Video RAM (§2.1). Never hardcode System ROM addresses or attempt direct memory-mapped peripheral I/O.
* **Pass Out-of-Range Pointers to BIOS Services:** Data pointers (buffers and strings) passed to BIOS `ecall` services must lie completely within the 512 KB Public RAM window `[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)` (`0x2000_0000`–`0x2007_FFFF`), while `"OA32"` boot headers (§3.1) and `BIOS_SYS_SET_OS_ECALL_HANDLER` (`0x02`, §4.4) remain scoped to User SRAM (`[USER_RAM_BASE, USER_STACK_TOP)`). BIOS services validate pointer bounds and reject out-of-range addresses with `ERR_INVALID_ARG`.

#### Why These Boundaries Matter
Violating these rules results in undefined behavior: modifying system state can stall background keyboard/mouse input, corrupt display scanout, or crash the machine outright. Conversely, software that strictly honors these rules is guaranteed to remain portable across future System ROM updates—including any future revision that enables hardware-enforced privilege or memory protection.

### 1.4 Interrupt Transparency & Runtime Faults

#### Transparent Background Servicing
All background hardware activity—including display refresh, keyboard/mouse event capture, and typematic key repeat—is completely transparent to Oasis32 software:

* **Bit-for-Bit Register Preservation:** A background hardware interrupt may occur between any two instructions and is guaranteed to return with every general-purpose register (`x1`–`x31`) and the program counter completely unchanged.
* **Isolated Interrupt Stack:** Background interrupts execute on an internal BIOS stack and **never** touch the program's stack pointer (`sp`). Programs do not need to reserve extra stack space or write special interrupt-safe boilerplate for background events. *(Explicit `ecall` calls do use a small amount of the caller's stack; see §4.1.)*

#### Synchronous Runtime Faults
If Oasis32 software triggers a synchronous processor exception other than `ecall`—such as an illegal instruction, an unaligned memory access, or a bus fault from accessing an unmapped address—the BIOS catches the trap, prints a diagnostic report over the serial port, and halts the machine until Reset:

```text
[BIOS FATAL] Unhandled sync trap: mcause=0x00000002 mepc=0x20000148 mtval=0x00000000
```

| Field | Debugging Meaning |
|:---|:---|
| **`mcause`** | RISC-V synchronous exception code (e.g., `0x2` = illegal instruction, `0x4`/`0x6` = misaligned load/store, `0x5`/`0x7` = load/store access fault). |
| **`mepc`** | Address of the faulting instruction in Public RAM (match against your `.dis` disassembly listing). |
| **`mtval`** | Trap-specific value (typically the faulting memory address or offending instruction encoding, or `0` if unavailable). |

---

## 2. Memory Map

### 2.1 Address Space Overview

Oasis32 exposes a single contiguous **512 KB** (`524,288` bytes) public RAM window spanning `0x2000_0000`–`0x2007_FFFF`, divided into **456 KB of User SRAM** and **56 KB of Public Video RAM**. Every address outside this window is reserved and off-limits to Oasis32 software.

```text
0xFFFF_FFFF ┌──────────────────────────────────────────────────────────────┐
            │  Reserved / Off-Limits                                       │
0x2008_0000 ╞══════════════════════════════════════════════════════════════╡
            │  Public Video Memory Block — 56 KB (57,344 B), R/W/X         │
            │    0x2007_E440–0x2007_FFFF   SPRITE_PAT  (7,104 B)           │
            │    0x2007_E3C0–0x2007_E43F   SPRITE_OAM    (128 B)           │
            │    0x2007_E380–0x2007_E3BF   VIDEO_CTRL     (64 B)           │
            │    0x2007_D0C0–0x2007_E37F   TEXT_ATTR   (4,800 B)           │
            │    0x2007_BE00–0x2007_D0BF   TEXT_BUF    (4,800 B)           │
            │    0x2007_B600–0x2007_BDFF   FONT_RAM    (2,048 B)           │
            │    0x2007_2000–0x2007_B5FF   FRAMEBUF   (38,400 B)           │
0x2007_2000 ╞══════════════════════════════════════════════════════════════╡ ◀ USER_STACK_TOP / VIDEO_RAM_BASE
            │                                                              │
            │  User SRAM — 456 KB (466,944 B), R/W/X                       │
            │    • Program code (.text), constants (.rodata), data (.data) │
            │    • Uninitialized globals (.bss) and dynamic heap (↑)       │
            │    • Program stack (starts at 0x2007_2000, grows ↓)          │
            │                                                              │
0x2000_0000 ╞══════════════════════════════════════════════════════════════╡ ◀ USER_RAM_BASE
            │  Reserved / Off-Limits                                       │
0x0000_0000 └──────────────────────────────────────────────────────────────┘
```

#### Top-Level Address Map

| Region | Symbolic Constants | Address Range (Incl.) | Size (Bytes) | Size (Hex) | Permitted Access |
|:---|:---|:---|---:|---:|:---|
| **Reserved (Low)** | — | `0x0000_0000`–`0x1FFF_FFFF` | — | — | **Prohibited** |
| **User SRAM** | `USER_RAM_BASE` .. `USER_RAM_END` | `0x2000_0000`–`0x2007_1FFF` | `466,944` | `0x0007_2000` | Read / Write / Execute |
| **Public Video RAM** | `VIDEO_RAM_BASE` .. `VIDEO_RAM_END` | `0x2007_2000`–`0x2007_FFFF` | `57,344` | `0x0000_E000` | Read / Write / Execute |
| **Reserved (High)** | — | `0x2008_0000`–`0xFFFF_FFFF` | — | — | **Prohibited** |

All symbolic memory-map constants are defined in `include/abi/memory_map.h`. Software should reference these constants rather than hardcoding raw addresses.

### 2.2 User SRAM (`USER_RAM_BASE`–`USER_RAM_END`)

User SRAM is a flat, contiguous **456 KB** (`466,944` bytes) read/write/execute memory region owned entirely by the loaded program. The Resident System ROM keeps all internal driver state and background interrupt stacks outside User SRAM, leaving 100% of this window available for application or OS use.

| Constant (`include/abi/memory_map.h`) | Value | Meaning |
|:---|:---|:---|
| `USER_RAM_BASE` | `0x2000_0000` | Inclusive start of User SRAM (default program load base). |
| `USER_RAM_SIZE` | `0x0007_2000` | Total size in bytes (`466,944` bytes = 456 KB). |
| `USER_RAM_END` | `0x2007_1FFF` | Inclusive last byte of User SRAM. |
| `USER_STACK_TOP` | `0x2007_2000` | Exclusive upper bound; initial `sp` value on program entry. |

#### Conventional Program Layout

Programs linked with the standard Oasis32 linker script (§2.4) organize User SRAM from low to high addresses, with the stack growing downward from the top:

```text
0x2007_2000  ── USER_STACK_TOP (= VIDEO_RAM_BASE) ──
             │  User Stack (grows ↓)                │
             │    • Initialized to 0x2007_2000      │
             │    • 16-byte aligned (ILP32)         │
             │                                      │
             │         (Free RAM / Unallocated)     │
             │                                      │
             │  Dynamic Heap (optional, grows ↑)    │
             ├──────────────────────────────────────┤
             │  .bss  (uninitialized globals)       │  ◀ zeroed by _start (§3.3)
             ├──────────────────────────────────────┤
             │  .data (initialized writable data)   │  ┐
             │  .rodata (constants & strings)       │  ├─ Loaded from disk image
             │  .text (.text.entry followed by code)│  ┘
0x2000_0000  ── USER_RAM_BASE ──────────────────────
```

Programs are not forced to use a heap or even start at `0x2000_0000`—an OS loader or multi-stage program may partition User SRAM however it wishes, and may even copy a temporary loader trampoline (code, strings, staging buffers, and stack) into unused Public Video RAM (§2.3) in order to overwrite 100% of User SRAM, provided all code, data, and BIOS data pointers stay within the 512 KB Public RAM window `[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)` and `fence.i` is executed after writing new machine code before jumping to it (§1.1).

#### Alignment Requirements
* **Data Accesses:** Halfword (`lh`/`lhu`/`sh`) accesses must be 2-byte aligned and word (`lw`/`sw`/`amo*`) accesses must be 4-byte aligned. Misaligned loads or stores raise a synchronous trap (`mcause = 0x4` or `0x6`; §1.4).
* **Instruction Fetch:** Because the `C` extension is enabled, instruction addresses must be 2-byte aligned (standard 32-bit instructions may begin on any 2-byte boundary).
* **Stack Alignment:** Per `ILP32`, `sp` must remain **16-byte aligned** at function calls and `ecall` boundaries. `USER_STACK_TOP` (`0x2007_2000`) satisfies this requirement on entry.

#### Stack Headroom, Overflow & Underflow

Because Oasis32 has no virtual memory or hardware guard pages, stack bounds are not checked in hardware:

* **Stack Overflow (`sp` grows downward into `.bss`/heap/code):** Silently corrupts static variables, heap allocations, or program instructions. A hardware access fault (`mcause = 0x5`/`0x7`) only triggers if `sp` under-runs past `0x2000_0000` into the low reserved region.
* **Stack Underflow (`sp` pops above `USER_STACK_TOP`):** Because `VIDEO_RAM_BASE` begins immediately at `0x2007_2000`, writing above `USER_STACK_TOP` silently overwrites the top of `FRAMEBUF`—often appearing as stray lit pixels along the top-left scanlines of the display.
* **`ecall` Stack Usage:** Background interrupts never touch the user stack (§1.4), but synchronous `ecall` invocations temporarily use a small frame on the caller's stack (§4.1). Ensure `sp` points into valid Public RAM (normally User SRAM, or Public Video RAM during a loader trampoline) with adequate headroom before executing `ecall`.

### 2.3 Public Video Memory Block (`VIDEO_RAM_BASE`–`VIDEO_RAM_END`)

Public Video RAM is a contiguous **56 KB** (`57,344` bytes) read/write/execute memory block spanning `0x2007_2000`–`0x2007_FFFF` (`VIDEO_RAM_BASE`..`VIDEO_RAM_END`, size `VIDEO_RAM_SIZE = 0x0000_E000`). It is partitioned with zero interior padding into seven fixed buffers continuously scanned out at 60 Hz by the display subsystem.

| Sub-Region | Symbolic Constants (`memory_map.h`) | Address Range (Incl.) | Size (Bytes) | Size (Hex) | Alignment | Role & Spec |
|:---|:---|:---|---:|---:|:---:|:---|
| **Bitmap Framebuffer** | `VIDEO_FRAMEBUF_BASE` .. `VIDEO_FRAMEBUF_END`<br>`VIDEO_FRAMEBUF_SIZE` | `0x2007_2000`–`0x2007_B5FF` | `38,400` | `0x0000_9600` | 8 KB | 640×480 1 bpp bitmap (80 B/scanline). See §5.2. |
| **Programmable Font** | `VIDEO_FONT_RAM_BASE` .. `VIDEO_FONT_RAM_END`<br>`VIDEO_FONT_RAM_SIZE` | `0x2007_B600`–`0x2007_BDFF` | `2,048` | `0x0000_0800` | 512 B | 256 × 8-byte 8×8 glyphs (glyph-major, CP437 default). See §5.3. |
| **Text Overlay Grid** | `VIDEO_TEXT_BUF_BASE` .. `VIDEO_TEXT_BUF_END`<br>`VIDEO_TEXT_BUF_SIZE` | `0x2007_BE00`–`0x2007_D0BF` | `4,800` | `0x0000_12C0` | 512 B | 80×60 character cell grid, OR-composited over `FRAMEBUF`. See §5.3, §6.9. |
| **Text Attribute Grid** | `VIDEO_TEXT_ATTR_BASE` .. `VIDEO_TEXT_ATTR_END`<br>`VIDEO_TEXT_ATTR_SIZE` | `0x2007_D0C0`–`0x2007_E37F` | `4,800` | `0x0000_12C0` | 64 B | 80×60 per-cell attribute grid (bit `0` = reverse `^ 0xFF`, bits `7:1` = `0`). See §5.3, §6.9. |
| **Video Control Block** | `VIDEO_CTRL_BASE` .. `VIDEO_CTRL_END`<br>`VIDEO_CTRL_SIZE` | `0x2007_E380`–`0x2007_E3BF` | `64` | `0x0000_0040` | 128 B | Display control flags (`LATCH_OAM` & layer disables at `+0x00`; rest reserved). See §5.4.4. |
| **Sprite OAM Table** | `VIDEO_SPRITE_OAM_BASE` .. `VIDEO_SPRITE_OAM_END`<br>`VIDEO_SPRITE_OAM_SIZE` | `0x2007_E3C0`–`0x2007_E43F` | `128` | `0x0000_0080` | 64 B | 16 hardware sprite descriptors (8 B each). See §5.4.2. |
| **Sprite Pattern RAM** | `VIDEO_SPRITE_PAT_BASE` .. `VIDEO_SPRITE_PAT_END`<br>`VIDEO_SPRITE_PAT_SIZE` | `0x2007_E440`–`0x2007_FFFF` | `7,104` | `0x0000_1BC0` | 64 B | 111 masked 16×16 2-plane sprite patterns (64 B each). See §5.4.1. |

#### Access Rules & Concurrency Notes
* **Standard Read/Write/Execute RAM (Loader Trampoline Support):** All seven sub-regions support normal byte, halfword, and word loads and stores (subject to the natural alignment rules in §2.2) as well as instruction fetch (`R/W/X`). Programs may read back their own writes at any time, pass buffers or strings in Public Video RAM to BIOS data-pointer services (§4.1), and copy temporary loader trampolines (code, strings, staging buffers, and stack) into unused Video RAM (such as `SPRITE_PAT`) to overwrite 100% of User SRAM—executing `fence.i` after writing instructions before branching to them (§1.1). The display scanner is guaranteed to remain resilient to arbitrary or malformed bytes in any Video RAM sub-region: it may display visual garbage while non-video data is present, but will never trap, hang, or fail to recover once valid video data is restored.
* **Live Scanout Visibility:** Writes to `FRAMEBUF`, `FONT_RAM`, `TEXT_BUF`, `TEXT_ATTR`, and `SPRITE_PAT` are observed directly by the display scanner on subsequent scanlines. For tear-free updates, synchronize writes with `BIOS_VIDEO_WAIT_VSYNC` (§5.5). By contrast, `SPRITE_OAM` is latched once per frame during VBLANK by default (`VIDEO_CTRL_LATCH_OAM_BIT = 1`; §5.4.4).
* **Reserved `VIDEO_CTRL` Bytes:** Only bits `[4:0]` of `VIDEO_CTRL_FLAGS_OFF` (`+0x00`) are defined in BIOS ABI `0.1.0`. Leave bits `[31:5]` and bytes `+0x01..+0x3F` untouched (or zero) for forward compatibility.
* **BIOS Coexistence:** `BIOS_BLK_TEXT` services (§6.9) operate directly on `TEXT_BUF` and `TEXT_ATTR`, and `BIOS_VIDEO_RESET_FONT` (§6.3) reloads `FONT_RAM`. Programs may freely mix direct writes to Video RAM with BIOS video/text calls.

### 2.4 Linking Against the Memory Map (`memory_map.h` & `sd_payload.ld.S`)

Rather than hardcoding SRAM or Video RAM addresses in assembly and linker scripts, Oasis32 programs consume the public headers under `include/abi/` as a single source of truth. All `include/abi/*.h` headers contain pure `#define` integer expressions and C-style comments—no GAS `.equ` directives, C types, or `U`/`UL` suffixes—so the same definitions can be `#include`d directly by both RISC-V `.S` sources (assembled via `gcc`) and preprocessed `.ld.S` linker script templates.

#### The Standard Linker Script (`include/ld/sd_payload.ld.S`)

Oasis32 provides a shared linker script template, `include/ld/sd_payload.ld.S`, that imports `abi/memory_map.h` and `abi/boot_header.h` to link standalone programs directly at `USER_RAM_BASE` (`0x2000_0000`) while automatically synthesizing the 32-byte `"OA32"` Boot Image Header (§3.1):

* **Zero-Boilerplate Boot Header:** The script places a `.boot_header` section immediately below User SRAM (`USER_RAM_BASE - 32` = `0x1FFF_FFE0`), populated with `BOOT_HEADER_MAGIC`, `__payload_start`, `_start`, `__payload_size`, a `0` placeholder for `crc32`, and 12 reserved zero bytes. When the linked ELF is flattened with `objcopy -Obinary` and post-processed (§7.2), the 32-byte header (with its patched IEEE CRC-32) lands at file offset `0` and the payload follows immediately at offset `32` (`0x20`) with zero padding, while every runtime symbol in the payload resolves 1:1 to its actual User SRAM address (`0x2000_0000+`).
* **Entry-Point Placement (`.text.entry` & `_start`):** The script declares `ENTRY(_start)` and wraps `*(.text.entry)` in `KEEP(...)` at the very start of `.text`. Place your startup routine in `.section .text.entry, "ax"` with a `.global _start` label so the linker emits it at `USER_RAM_BASE`, writes its address into the header's `entry_addr` field, and preserves it under link-time garbage collection.
* **Non-Loaded `.bss`:** The `.bss` section (including `.sbss` and `COMMON`) is marked `NOLOAD`, so uninitialized globals consume zero bytes in the `.oa32` disk image. Because the bootloader only copies `[__payload_start, __payload_end)`, `_start` is responsible for zeroing `[__bss_start, __bss_end)` before using `.bss` variables (§3.3).

#### Exported Linker Symbols

`sd_payload.ld.S` exports six symbols that assembly code can reference directly (for example, via `la`):

| Symbol | Value / Alignment | Purpose |
|:---|:---|:---|
| `__payload_start` | `USER_RAM_BASE` (`0x2000_0000`) | Inclusive start of loaded payload (`.text`, `.rodata`, `.data`). |
| `__payload_end` | End of `.data` (4-byte aligned) | Exclusive end of loaded payload bytes in the disk image. |
| `__payload_size` | `__payload_end - __payload_start` | Loaded payload byte length (written into the `"OA32"` header). |
| `__bss_start` | Start of `.bss` (4-byte aligned) | Inclusive start of uninitialized globals to be zeroed by `_start`. |
| `__bss_end` | End of `.bss` (4-byte aligned) | Exclusive end of `.bss`; also the natural base for an upward-growing heap. |
| `__stack_top` | `USER_STACK_TOP` (`0x2007_2000`) | Top of the user stack (16-byte aligned). |

Programs with specialized layouts are free to use a custom linker script instead of `sd_payload.ld.S`. Any image booted directly by the BIOS must satisfy User SRAM bounds (§2.2) and the `"OA32"` header format (§3.1); executables loaded later by an OS—or stored on non-bootable disks—may use any format the OS defines, provided they execute within Public RAM (§2). For the exact preprocessing, CMake, and CLI commands used to build `.oa32` images, see §7.1–§7.2.

---

## 3. Boot Process, Disk Image Format & Startup State

### 3.1 Bootable Disk Image Format (`"OA32"`)

Oasis32 uses a single, uniform raw binary **Bootable Disk Image Format** (conventionally `.oa32`) for both raw SD boot disks (starting at **LBA 0**) and raw binary serial transfers (§3.2). Non-bootable disks and executables loaded by an operating system are not required to use this format.

An `"OA32"` image consists of a **packed 32-byte little-endian Boot Image Header** followed immediately by `payload_size` raw payload bytes starting at byte offset `0x20` (`32`). All header constants are defined in `include/abi/boot_header.h`.

#### Binary Layout

| Byte Offset | Offset Constant (`boot_header.h`) | Size | Type | Field | Description |
|:---:|:---|:---:|:---:|:---|:---|
| `0x00` | `BOOT_HEADER_OFF_MAGIC` | 4 B | `uint32_t` | `magic` | Magic identifier `BOOT_HEADER_MAGIC` = `0x3233_414F` (ASCII `"OA32"`, byte order `0x4F, 0x41, 0x33, 0x32`). |
| `0x04` | `BOOT_HEADER_OFF_LOAD_ADDR` | 4 B | `uint32_t` | `load_addr` | Destination address in User SRAM where payload byte `0` is copied. |
| `0x08` | `BOOT_HEADER_OFF_ENTRY_ADDR` | 4 B | `uint32_t` | `entry_addr` | Target address in User SRAM jumped to after loading completes. |
| `0x0C` | `BOOT_HEADER_OFF_PAYLOAD_SZ` | 4 B | `uint32_t` | `payload_size` | Payload length in bytes (total image length minus `BOOT_HEADER_SIZE` = `32`). |
| `0x10` | `BOOT_HEADER_OFF_CRC32` | 4 B | `uint32_t` | `crc32` | Standard IEEE 802.3 CRC-32 (polynomial `0xEDB8_8320`, init `0xFFFF_FFFF`, final XOR `0xFFFF_FFFF`) computed over the `payload_size` raw payload bytes. |
| `0x14` | `BOOT_HEADER_OFF_RESERVED` | 12 B | `uint8_t[12]` | `reserved` | Reserved for future header extensions; must be zero (`0x00`) in ABI `0.1.0`. |
| `0x20` | `BOOT_HEADER_OFF_PAYLOAD` | `payload_size` B | `uint8_t[]` | `payload` | Raw payload bytes copied verbatim to `[load_addr, load_addr + payload_size)`. |

#### SD Card Sector Mapping

When stored on an SD card (512-byte sectors), the image starts at **LBA 0** with no partition table or filesystem wrapper required:

```text
LBA 0 (512 B):  [ 32-byte "OA32" Header (0x00..0x1F) ][ Payload bytes 0..479 (up to 480 B) ]
LBA 1 (512 B):  [ Payload bytes 480..991                                                   ]
  ...
LBA N (512 B):  [ Remaining payload bytes ... ][ Zero-padded tail (ignored by bootloader)  ]
LBA N+1 .. end: [ Untouched by BIOS — free for program/OS data or filesystem               ]
```

* **LBA 0 Split:** The first up to `480` payload bytes (`BOOT_HEADER_LBA0_PAYLOAD_MAX = 512 - 32`) share LBA 0 with the header; remaining bytes continue contiguously across LBA 1..N.
* **Sector Count & Padding:** A boot image spans `ceil((32 + payload_size) / 512)` = `(32 + payload_size + 511) / 512` sectors. Trailing bytes in the final sector are zero-padded when written by the BIOS serial writer (§3.2) and ignored when booting.
* **Remaining Disk Space:** Sectors after LBA N are never read or modified by the bootloader and are completely available to the booted program or OS.

#### Header & Integrity Validation Rules

Before transferring control (or writing to an SD card via **Write disk from serial**), the bootloader validates every field of the `"OA32"` header and verifies the payload checksum, halting with an error message (§3.2) if any check fails:

1. **Magic Match:** `magic == BOOT_HEADER_MAGIC` (`0x3233_414F`).
2. **Non-Empty Payload:** `payload_size > 0`.
3. **Load Range Within User SRAM (No Wrap-Around):** `load_addr >= USER_RAM_BASE`, `load_addr < USER_STACK_TOP`, and `payload_size <= USER_STACK_TOP - load_addr` — guaranteeing `[load_addr, load_addr + payload_size) ⊆ [USER_RAM_BASE, USER_STACK_TOP)` without 32-bit unsigned overflow.
4. **Valid Entry Point:** `entry_addr >= USER_RAM_BASE`, `entry_addr < USER_STACK_TOP`, and `(entry_addr & 1) == 0` (2-byte aligned per §2.2).
5. **Media Bounds (SD Boot / Write):** For SD operations, the required sector count `(32 + payload_size + 511) / 512` must not exceed the card's reported capacity.
6. **Payload Checksum Match:** The IEEE 802.3 CRC-32 computed over the loaded `payload_size` payload bytes must equal the header's `crc32` field.

*(Note: `.bss` is not represented in the `"OA32"` header; see §2.4 and §3.3.)*

### 3.2 Bootloader Interface & Startup Menu (User Guide)

#### Startup Sequence (Power-On / Reset)

After power-on or reset, a brief splash screen displays a status message indicating what the system is about to do:

* **Bootable disk inserted:** If an SD card with a valid `"OA32"` header at LBA 0 is present, the bootloader loads the payload into User SRAM, verifies its CRC-32 checksum, and launches the program automatically without stopping at the menu.
* **No disk or non-bootable disk:** If no SD card is inserted, or if the inserted card does not begin with an `"OA32"` header, the system proceeds to the interactive boot menu.
* **Boot error:** If an `"OA32"` disk has an invalid header, fails to read, or fails its CRC-32 check, the system clears the screen, displays an error message on both the display and the serial port, lights the red status LED, and halts until reset.

#### Interactive Boot Menu

When the system enters the boot menu, the display shows the BIOS version and three options:

* **Boot from disk** — Loads, verifies, and launches the `"OA32"` image from the inserted SD card (useful if you insert a boot disk after reaching the menu).
* **Write disk from serial** — Receives a `.oa32` image over the serial port via **OAXF v1** (`tools/oaxf_send.py`), validates its header and CRC-32, and writes it raw to the inserted SD card starting at LBA 0 (zero-padding the tail of the final 512-byte sector). Returns to the boot menu when the write succeeds.
* **Boot from serial** — Receives a `.oa32` image over the serial port via **OAXF v1** (`tools/oaxf_send.py`) directly into User SRAM, verifies its header and CRC-32, and launches it immediately without touching the SD card. Useful for rapid edit-build-test iteration.

Use the **Up** and **Down** arrow keys on the keyboard to move the highlight (wrapping around between top and bottom), and press **Enter** to launch the highlighted option.

#### Sending a Disk Image Over Serial

To use **Boot from serial** or **Write disk from serial**:

1. Connect a host serial port at **115,200 baud, 8N1, no flow control**.
2. Select **Boot from serial** or **Write disk from serial** from the boot menu. The system prompts you on both the display and the serial console to transmit the `.oa32` file via OAXF.
3. Send the `.oa32` file using **`tools/oaxf_send.py <image.oa32>`** (or the CMake `send_<target>` target, which invokes `tools/oaxf_send.py` automatically). OAXF v1 frames the image in CRC-16-checked chunks with automatic retry and flow control (`docs/SerialTransfer.md`).
4. **Cancelling:** Before the first byte is sent, press **ESC** (on either the Oasis32 keyboard or the host serial terminal) to cancel and return to the boot menu.
5. **Stalled transfers:** Once transfer has begun, if the host stops sending before all bytes arrive or exceeds the retry limit, the bootloader transmits `CANCEL` (`0x18`) and halts with an error.

#### Error Handling & Recovery

If any boot or disk-write operation fails—such as a missing disk, an invalid `"OA32"` header, an SD read/write failure, a serial transfer timeout, or a CRC-32 mismatch—the bootloader prints a descriptive error message to **both the display and the serial port**, turns on the red status LED, and halts. Press the **Reset** button to restart.

### 3.3 Guaranteed Machine State at Entry (`_start`)

Immediately after validating the `"OA32"` header, loading the payload into `[load_addr, load_addr + payload_size)`, and verifying its IEEE CRC-32 checksum, the bootloader performs a clean peripheral handoff, synchronizes the instruction stream with `fence.i`, initializes the stack pointer, and jumps to `entry_addr`. Every Oasis32 program can rely on the following machine-state guarantees at its first instruction, regardless of whether it was auto-booted from SD, launched from the boot menu, or loaded over the serial port.

#### CPU & Register State

| Resource | Guaranteed State at Entry |
|:---|:---|
| **`pc`** | `entry_addr` from the `"OA32"` header (2-byte aligned, within User SRAM). |
| **`sp` (`x2`)** | `USER_STACK_TOP` (`0x2007_2000`), 16-byte aligned per `ILP32` (§2.2). |
| **`zero` (`x0`)** | Hardwired `0`. |
| **All other GPRs** (`ra`, `gp`, `tp`, `t0–t6`, `s0–s11`, `a0–a7`) | **Unspecified.** Programs must initialize any registers they depend on—including `gp`/`tp` if used—and must **not** treat `ra` as a valid return address (entry is a one-way jump; see §3.4). |
| **Instruction Coherence** | `fence.i` has already been executed after payload loading, so all instructions in `[load_addr, load_addr + payload_size)` are immediately visible to instruction fetch. |

#### Memory State & `.bss` Initialization

* **Loaded Payload:** `[load_addr, load_addr + payload_size)` contains the exact, CRC-32-verified payload bytes from the `"OA32"` image.
* **Unloaded User SRAM:** All bytes of User SRAM outside `[load_addr, load_addr + payload_size)` are **unspecified** and may contain leftover staging data from the bootloader.
* **Program `.bss` Responsibility:** Because `.bss` is marked `NOLOAD` and is not encoded in the 32-byte `"OA32"` header (§2.4, §3.1), **the program's `_start` routine is responsible for zeroing `[__bss_start, __bss_end)`** before reading any uninitialized static or global variables. When linked with `sd_payload.ld.S`, both symbols are 4-byte aligned, permitting a simple word-store zeroing loop.

#### Clean Peripheral & BIOS Handoff State

Before jumping to `entry_addr`, the bootloader resets all user-visible display, input, audio, indicator, and BIOS hook state to a clean baseline:

| Subsystem | Guaranteed State at Entry |
|:---|:---|
| **Bitmap Framebuffer (`FRAMEBUF`)** | Zero-filled (`0x00`; all 640×480 pixels black). |
| **Programmable Font (`FONT_RAM`)** | Default 256-glyph 8×8 IBM Code Page 437 font loaded (equivalent to `BIOS_VIDEO_RESET_FONT`). |
| **Text Overlay (`TEXT_BUF`, `TEXT_ATTR`)** | Zero-filled (`0x00`; all 80×60 cells transparent and normal polarity). |
| **Text Console Cursor & Attribute** | Positioned at `(col = 0, row = 0)`, hidden (`vis = 0`, `blink = 0`); current text attribute set to `TEXT_ATTR_NORMAL` (`0x00`). |
| **Video Control (`VIDEO_CTRL`)** | `VIDEO_CTRL_FLAGS_OFF` (`+0x00`) = `VIDEO_CTRL_LATCH_OAM_BIT` (`0x01`: frame-latched OAM enabled, all four display layers enabled); reserved bytes `+0x01..+0x3F` = `0x00`. |
| **Hardware Sprites (`SPRITE_OAM`, `SPRITE_PAT`)** | Zero-filled (`0x00`; all 16 sprite slots disabled and all 111 patterns blank). |
| **Keyboard** | Event queue flushed (empty); typematic repeat restored to boot defaults (`delay = 500 ms`, `rate = 50 ms`). Live state (`BIOS_KEYBOARD_STATE`) reflects keys physically held at entry. |
| **Mouse** | Motion/wheel and button event queues flushed (empty); screen-space position centered at `(320, 240)`. Live button mask (`BIOS_MOUSE_STATE`) reflects buttons physically held at entry. |
| **Audio (Piezo Buzzer)** | Silenced (`AUDIO_FREQ_OFF = 0`). |
| **Status LEDs** | All three LEDs (`LED_RED`, `LED_GREEN`, `LED_BLUE`) turned off (`0`). |
| **OS `ecall` Hook** | Cleared (`0`); `ecall` invocations with `a7 >= 0x0100` return `ERR_UNSUPPORTED` (`-1`) until a handler is registered via `BIOS_SYS_SET_OS_ECALL_HANDLER` (§4.4). |
| **Serial Port** | Active at 115,200 baud, 8N1 (no hardware flow control). Programs sensitive to stray host input should drain any pending RX bytes with `BIOS_SERIAL_TRY_READ`. |
| **System Timer & VSYNC Counter** | Free-running continuously since hardware reset (non-zero monotonic values; **not** reset to `0` at entry). Measure elapsed durations by subtracting an initial reading from `BIOS_TIME_US` or `BIOS_VIDEO_FRAME_COUNT`. |

#### SD Card State (Boot-Path Dependent)

Unlike the peripherals above, SD card initialization state depends on how the program was launched:

* **Booted from SD Card** (auto-boot or menu `ENTER`): A card is seated and already initialized—`BIOS_SD_STATUS` reports `SD_STATUS_PRESENT | SD_STATUS_READY` (plus `SD_STATUS_SDHC` if applicable), so `BIOS_SD_READ` / `BIOS_SD_WRITE` may be issued immediately.
* **Booted over Serial** (menu `1`): An SD card may or may not be inserted or initialized.

For portability across both boot paths, programs that use SD block storage should query `BIOS_SD_STATUS` and call `BIOS_SD_INIT` whenever `SD_STATUS_READY` is clear before issuing block I/O.

### 3.4 Program Termination, Exit & Reboot Semantics

#### One-Way Entry (No Return to Bootloader)

Bootable `"OA32"` payloads are entered via a **one-way jump** to `entry_addr`. There is no caller frame on the stack, `ra` is unspecified (§3.3), and the BIOS does not provide a "return to boot menu" `ret` target.

* **Never `ret` from `_start`:** Executing `ret` or falling off the end of `_start` transfers control to an undefined address and typically triggers a synchronous fatal fault (§1.4).
* **OS-Loaded Programs:** An operating system running in User SRAM is free to define its own exit contract for child programs it loads (such as calling them with a valid `ra` or exposing an OS exit `ecall` at `a7 >= 0x0100`; §4.4), but standalone bootable images own the machine until reboot or reset.

#### Idling Cleanly

Because privileged instructions such as `wfi` are excluded from the Oasis32 ISA (§1.1), a program that has completed its work and wants to keep its output visible on screen should enter an explicit idle or event loop rather than attempting to halt the CPU directly:

* **Wait for User Action:** Block in a BIOS input service such as `BIOS_KEYBOARD_READ` (`0x30`) or `BIOS_SERIAL_READ` (`0x10`)—for example, prompting the user to press a key to restart—or pace a passive screen with `BIOS_VIDEO_WAIT_VSYNC` (`0x21`).
* **Infinite Loop:** A simple branch-to-self loop keeps the current `FRAMEBUF`, `TEXT_BUF`, and sprite state displayed indefinitely; background display refresh and input buffering continue running normally.

#### Software Reboot (`BIOS_SYS_REBOOT`)

To restart the machine cleanly under software control, invoke `BIOS_SYS_REBOOT` (`a7 = 0x01`; see §6.1):

* **Does Not Return:** `BIOS_SYS_REBOOT` performs a full hardware reset of the system and never returns to the caller.
* **Complete State Reset:** Prior User SRAM and Public Video RAM contents are not preserved and must be treated as lost; all internal peripherals and clocks re-initialize from scratch, the System ROM restarts from the beginning, and the normal startup sequence (splash, SD check, and boot menu) runs anew.

#### Hardware Reset Button

Pressing the physical Reset button on the machine performs an equivalent full hardware reset at any time—including when software is unresponsive, caught in an infinite loop, or halted after a synchronous runtime fault (§1.4).

---

## 4. BIOS ABI & Calling Contract

### 4.1 Invoking BIOS Services (`ecall`)

Oasis32 software invokes all resident BIOS services (and registered OS extensions; §4.4) using the standard RISC-V `ecall` instruction rather than calling hardcoded System ROM addresses. This keeps every disk image completely independent of the BIOS's internal layout in Flash.

#### Register Contract (`ILP32`)

Before executing `ecall`, load the service ID into `a7` and any required arguments into `a0–a5`. Upon return, execution resumes at the instruction immediately following `ecall` with the result in `a0` (and `a1–a5` for select multi-return services):

| Register(s) | ABI Role | Across `ecall` |
|:---|:---|:---|
| **`a7`** (`x17`) | **Service ID** (`0x0000`–`0x00FF` BIOS; `0x0100+` OS) | **Caller-saved** (may be clobbered; reload before each `ecall`). |
| **`a0–a5`** (`x10–x15`) | **Arguments** (up to 6 words) & **Return Values** (`a0`, plus `a1–a5` where documented) | **Caller-saved** (any register not listed as an output may be clobbered). |
| **`a6`** (`x16`), **`t0–t6`** (`x5–x7`, `x28–x31`) | Temporary / scratch registers | **Caller-saved** (may be clobbered). |
| **`s0–s11`** (`x8–x9`, `x18–x27`) | Saved registers | **Preserved** (guaranteed unchanged). |
| **`sp`** (`x2`), **`gp`** (`x3`), **`tp`** (`x4`) | Stack, global, and thread pointers | **Preserved** (guaranteed unchanged). |
| **`ra`** (`x1`) | Return address | **Preserved** (unlike `call`/`jal`, `ecall` does not overwrite `ra`). |

#### Stack, Pointer & Concurrency Rules

* **Caller Stack Headroom & Alignment:** While background hardware interrupts never touch the user stack (§1.4), synchronous `ecall` invocations temporarily allocate a small trap frame and service locals on the **caller's stack**. Before executing `ecall`, `sp` must point inside Public RAM (`[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)`—normally User SRAM, or Public Video RAM during a loader trampoline), be **16-byte aligned** per `ILP32` (§2.2), and have at least **128 bytes** of free headroom below it (more if invoking nested OS extensions; §4.4).
* **Pointer Arguments:** Every non-null data pointer (buffer or string) passed to a BIOS service (`BIOS_KEYBOARD_STATE`, `BIOS_SD_READ`, `BIOS_SD_WRITE`, `BIOS_TEXT_PUTS`) must lie completely within the 512 KB Public RAM window `[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)` (`0x2000_0000`–`0x2007_FFFF`). By contrast, callback pointers passed to `BIOS_SYS_SET_OS_ECALL_HANDLER` (`0x02`, §4.4) remain scoped to User SRAM (`[USER_RAM_BASE, USER_STACK_TOP)`). Out-of-range pointers are rejected with `ERR_INVALID_ARG` (`-2`).
* **Live Background I/O:** Display refresh and background keyboard/mouse event capture remain continuously active during every BIOS call—including blocking waits (`BIOS_KEYBOARD_READ`, `BIOS_SERIAL_READ`, `BIOS_VIDEO_WAIT_VSYNC`) and longer block operations (`BIOS_SD_READ`, `BIOS_SD_WRITE`). Software will not drop display frames or buffered input events while inside an `ecall`.

### 4.2 Return Values & Standardized Error Codes

#### Signed Return Convention

With the explicit exceptions listed below, every Resident BIOS service uses a uniform **signed 32-bit integer return convention** in `a0`:

* **`a0 >= 0` (Success):** The call succeeded. Depending on the service, `a0` holds `ERR_OK` (`0`), a byte value (`0x00`–`0xFF`), a packed event word, a count, a cursor coordinate, a status bitmask, or a packed version number. For multi-return services, secondary outputs in `a1–a5` are valid only when `a0 >= 0`.
* **`a0 < 0` (Error or Non-Blocking Status):** The call failed or could not complete immediately, and `a0` holds one of the standardized negative error codes (`ERR_*`) defined in `include/abi/bios_abi.h`. When `a0 < 0`, the contents of `a1–a5` are unspecified.

Because every valid data byte (`0..255`), count, coordinate, status bitmask, and event word has bit 31 clear, callers can distinguish any error from any valid success return with a single branch instruction (`bltz a0, error_handler` or `bgez a0, ok`).

#### Standardized Error Codes (`include/abi/bios_abi.h`)

| Constant | Value | Meaning & Typical Causes |
|:---|---:|:---|
| **`ERR_OK`** | `0` | Success (generic return for services that produce no scalar value in `a0`). |
| **`ERR_UNSUPPORTED`** | `-1` | Unknown or unimplemented service ID in `a7` (including any `a7 >= 0x0100` when no OS `ecall` handler is registered; §4.4). |
| **`ERR_INVALID_ARG`** | `-2` | Invalid argument: out-of-range parameter (e.g., invalid LED index, cursor coordinate, mouse coordinate, frequency, or LBA), misaligned address, a data pointer/buffer extending outside Public RAM (`[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)`), or an OS `ecall` handler outside User SRAM (`[USER_RAM_BASE, USER_STACK_TOP)`). |
| **`ERR_EMPTY`** | `-3` | Non-blocking read found no data or event available (`BIOS_SERIAL_TRY_READ`, `BIOS_KEYBOARD_TRY_READ`, `BIOS_MOUSE_POS_TRY_READ`, `BIOS_MOUSE_BUTTON_TRY_READ`). |
| **`ERR_BUSY`** | `-4` | Non-blocking write could not proceed immediately because the hardware buffer is full (`BIOS_SERIAL_TRY_WRITE`). |
| **`ERR_IO`** | `-5` | Hardware or peripheral I/O failure (e.g., SD card initialization, CRC, or block transfer timeout error). |
| **`ERR_NO_DEVICE`** | `-6` | Removable device not present or not yet initialized (e.g., no SD card inserted, or `BIOS_SD_INIT` has not succeeded since insertion). |

*(Note: `ERR_EMPTY` and `ERR_BUSY` represent normal non-blocking polling outcomes rather than fatal faults. Operating systems registering custom syscalls at `a7 >= 0x0100` are encouraged—though not required—to follow the same `a0 >= 0` / `a0 < 0` convention.)*

#### Exceptions to the Signed Return Convention

Four BIOS services do not follow the signed `a0 >= 0` / `a0 < 0` convention:

* **Infallible Unsigned-Counter Services (`BIOS_TIME_US`, `BIOS_VIDEO_FRAME_COUNT`, `BIOS_VIDEO_WAIT_VSYNC`):** These three services cannot fail and return raw, full-width unsigned 32-bit counters in `a0` (plus the upper 32 bits in `a1` for `BIOS_TIME_US`). Bit 31 of `a0` will legitimately become `1` during normal uptime (for example, `BIOS_TIME_US` reaches `0x8000_0000` after ~35.8 minutes). Never test `a0` from these calls with `bltz`; treat it as an unsigned `uint32_t` and measure elapsed intervals using unsigned modular subtraction (`now - start`; see §5.5 and §6.6).
* **Non-Returning Service (`BIOS_SYS_REBOOT`):** Invoking `BIOS_SYS_REBOOT` (`0x01`) performs an immediate full hardware reset and never returns to the caller (§3.4, §6.1).

### 4.3 Service ID Partitioning & Subsystem Blocks

#### Top-Level Partition (`a7`)

The 32-bit unsigned service ID space in `a7` is divided into two non-overlapping ranges defined in `include/abi/bios_abi.h`:

| `a7` Range (Unsigned) | Constants (`bios_abi.h`) | Owner | Dispatch Behavior |
|:---|:---|:---|:---|
| **`0x0000_0000`–`0x0000_00FF`** | `BIOS_SVC_MIN` .. `BIOS_SVC_MAX` | **Resident BIOS** | Dispatched by the System ROM; unassigned IDs return `ERR_UNSUPPORTED` (`-1`). |
| **`0x0000_0100`–`0xFFFF_FFFF`** | `OS_SVC_BASE` and above | **OS / User Extension** | Forwarded to the handler registered via `BIOS_SYS_SET_OS_ECALL_HANDLER` (§4.4), or returns `ERR_UNSUPPORTED` (`-1`) if no handler is installed. |

#### Resident BIOS Subsystem Blocks (`0x00`–`0xFF`)

Within the Resident BIOS range, service IDs are grouped into **16-ID subsystem blocks** (bits `[7:4]` identify the subsystem; bits `[3:0]` select the service within that block). This allows future System ROM revisions to add services without renumbering existing IDs.

| Block Range | Base Constant (`bios_abi.h`) | Subsystem | Defined IDs (`0.1.0`) | Reference |
|:---|:---|:---|:---|:---:|
| `0x00`–`0x0F` | `BIOS_BLK_SYS` (`0x00`) | System Control | `0x00`–`0x02` | §6.1 |
| `0x10`–`0x1F` | `BIOS_BLK_SERIAL` (`0x10`) | Serial Port | `0x10`–`0x13` | §6.2 |
| `0x20`–`0x2F` | `BIOS_BLK_VIDEO` (`0x20`) | Video / VSYNC | `0x20`–`0x22` | §6.3 |
| `0x30`–`0x3F` | `BIOS_BLK_INPUT` (`0x30`) | Keyboard & Mouse | `0x30`–`0x36`, `0x38`–`0x3F` | §6.4 |
| `0x40`–`0x4F` | `BIOS_BLK_SD` (`0x40`) | SD Card Storage | `0x40`–`0x45` | §6.5 |
| `0x50`–`0x5F` | `BIOS_BLK_TIME` (`0x50`) | Monotonic Timer | `0x50` | §6.6 |
| `0x60`–`0x6F` | `BIOS_BLK_AUDIO` (`0x60`) | Piezo Audio | `0x60` | §6.7 |
| `0x70`–`0x7F` | `BIOS_BLK_LED` (`0x70`) | Status LEDs | `0x70`–`0x71` | §6.8 |
| `0x80`–`0x8F` | `BIOS_BLK_TEXT` (`0x80`) | Text Console | `0x80`–`0x89` | §6.9 |
| `0x90`–`0xFF` | — | Reserved (Future BIOS) | None | — |

Any unassigned ID—whether a spare slot inside an active block (such as `0x37` or `0x03`–`0x0F`) or an ID in `0x90`–`0xFF`—is guaranteed to return `ERR_UNSUPPORTED` (`-1`). For a consolidated single-table cheat sheet of all defined services, see Appendix C.

### 4.4 Extending `ecall` for an Operating System

An operating system or resident runtime loaded into User SRAM can expose its own address-independent system calls to child programs without modifying the System ROM or hardcoding jump-table addresses. It does so by registering a single dispatcher function for all `ecall` invocations with `a7 >= OS_SVC_BASE` (`0x0100`).

#### Registering & Clearing the OS Handler

Call `BIOS_SYS_SET_OS_ECALL_HANDLER` (`a7 = 0x02`; see §6.1) with the handler's entry address in `a0`:

* **Install Handler (`a0 != 0`):** The pointer must be **2-byte aligned** (`(fn_ptr & 1) == 0`) and lie within User SRAM (`USER_RAM_BASE <= fn_ptr <= USER_STACK_TOP - 2`, i.e., `0x2000_0000`–`0x2007_1FFE`). If valid, the BIOS installs the handler and returns `ERR_OK` (`0`). If misaligned or out of bounds, the BIOS returns `ERR_INVALID_ARG` (`-2`) and leaves any previously registered handler unchanged.
* **Clear Handler (`a0 = 0`):** Unregisters the OS handler and returns `ERR_OK` (`0`). Subsequent `ecall` calls with `a7 >= 0x0100` return `ERR_UNSUPPORTED` (`-1`), matching the clean boot state (§3.3).

#### Handler Entry & Return Contract

When a program executes `ecall` with an unsigned service ID `a7 >= 0x0100` and a handler is installed, the BIOS dispatches directly into the OS handler as a standard `ILP32` function call:

| Register(s) | State on Entry to OS Handler | Handler Responsibility |
|:---|:---|:---|
| **`a7`** (`x17`) | Caller's service ID (`>= 0x0100`), unmodified | Dispatch to the corresponding OS routine (or return `ERR_UNSUPPORTED` if unknown). |
| **`a0–a5`** (`x10–x15`) | Caller's up to 6 argument words, unmodified | Read arguments; place return value in `a0` (and optionally `a1–a5` for multi-return OS syscalls). |
| **`a6`**, **`t0–t6`** | Unspecified | Scratch registers; may be freely clobbered. |
| **`ra`** (`x1`) | Return address into the BIOS `ecall` epilogue | Return via standard **`ret`** (save/restore `ra` on the stack if the handler calls subroutines). |
| **`sp`** (`x2`) | Caller's `sp - 16` (16-byte aligned if caller's `sp` was aligned) | Must be restored to its entry value before `ret`. |
| **`s0–s11`**, **`gp`**, **`tp`** | Caller's values | **Must be preserved** per `ILP32` so the caller's `ecall` register contract (§4.1) holds. |

When the OS handler executes `ret`, the BIOS epilogue restores the caller's original `ra` and resumes execution at the instruction immediately following the caller's `ecall`, passing `a0` (and any secondary return registers `a1–a5`) straight through to the caller. Background display refresh and keyboard/mouse buffering remain continuously active throughout the OS handler's execution.

#### Nested `ecall` Re-Entrancy

Because the BIOS stores each active `ecall`'s return state on the **caller's stack** (16 bytes per nesting level) rather than in fixed global slots, OS syscall handlers are **fully re-entrant with respect to `ecall`**:

* An OS handler invoked via `a7 >= 0x0100` may freely execute nested `ecall` instructions to call Resident BIOS services (for example, an OS file-read syscall calling `BIOS_SD_READ`, or an OS console syscall calling `BIOS_TEXT_PUTS` and `BIOS_KEYBOARD_READ`).
* Nested calls into other OS syscalls (`a7 >= 0x0100`) are likewise supported by the BIOS, provided the OS handler's own internal data structures are re-entrant.
* **Stack Headroom:** Because each active `ecall` shares the caller's stack, ensure that user stacks have sufficient headroom for the outer BIOS frame, the OS handler's stack frame, and the 128-byte minimum headroom required by any inner BIOS `ecall` (§4.1).

*(Note: Returning from an OS handler always returns to the BIOS epilogue via `ret`, never via a privileged return instruction. If an OS implements process exit or context switching, it should manage that state in User SRAM before returning or transferring control cleanly within its own scheduler.)*

---

## 5. Video Subsystem & Display Programming

### 5.1 Unified Display Architecture

Oasis32 drives a fixed **640×480 @ 60 Hz** 1-bit monochrome display (`VIDEO_WIDTH = 640`, `VIDEO_HEIGHT = 480`, `VIDEO_REFRESH_HZ = 60` in `include/abi/devices.h`). Scanout and compositing run continuously and autonomously with **zero CPU overhead**: software simply reads and writes the 56 KB Public Video RAM block (§2.3) and optionally paces updates with `BIOS_VIDEO_WAIT_VSYNC` (§5.5).

Rather than providing separate "text" and "graphics" video modes, Oasis32 uses a **single unified display model** with zero mode switching. On every active scanline (`y = 0..479`), the display subsystem builds the 640-pixel output line through a deterministic **4-layer compositing pipeline**:

```text
  Layer 1 (Bottom):  FRAMEBUF (640×480 1 bpp bitmap)
                        │
                        ▼
  Layer 2:           Behind-Text Sprites (SPRITE_FLAG_BEHIND_TEXT = 1)
                        • Active slots composited Slot 15 → Slot 0
                        │
                        ▼
  Layer 3:           TEXT_BUF + FONT_RAM + TEXT_ATTR + Hardware Cursor
                        • Glyph XOR'd with TEXT_ATTR reverse & cursor (^ 0xFF)
                        • Resulting 8×8 text slice OR-composited onto scanline
                        │
                        ▼
  Layer 4 (Top):     In-Front Sprites (SPRITE_FLAG_BEHIND_TEXT = 0)
                        • Active slots composited Slot 15 → Slot 0
                        │
                        ▼
                     640×480 @ 60 Hz Display Output
```

#### Layer Breakdown

1. **Bitmap Framebuffer (`FRAMEBUF`):** Provides the base 640×480 1 bpp monochrome pixel canvas (`1` = white/lit, `0` = black/dark; §5.2).
2. **Behind-Text Hardware Sprites (`BEHIND_TEXT = 1`):** Enabled 16×16 sprites with `SPRITE_FLAG_BEHIND_TEXT` set are composited over `FRAMEBUF` in **Slot 15 → Slot 0** order (lower slot index has higher visual priority) using each sprite's selected blend mode (Opaque, OR, or XOR; §5.4).
3. **Text Overlay (`TEXT_BUF` / `FONT_RAM`), `TEXT_ATTR` & Hardware Cursor:** For each 8-pixel character column, the glyph slice indexed by `TEXT_BUF` in `FONT_RAM` is optionally inverted (`^ 0xFF`) by bit `0` (`TEXT_ATTR_REVERSE`) of the corresponding `TEXT_ATTR` cell—even for blank `0x00` cells—and/or by the BIOS hardware text cursor when visible in its "on" blink phase (§6.9). Both inversions compose via XOR, so when the cursor is visible on a reversed cell the two inversions cancel out and the cell temporarily renders in normal polarity (keeping the cursor clearly visible over highlighted text). The resulting 8-pixel text slice is then bitwise **`OR`-composited** onto the scanline (`line | text_byte`; §5.3), leaving `TEXT_BUF`, `TEXT_ATTR`, and `FONT_RAM` untouched and never inverting underlying `FRAMEBUF` or behind-text sprite pixels.
4. **In-Front Hardware Sprites (`BEHIND_TEXT = 0`):** Enabled 16×16 sprites with `SPRITE_FLAG_BEHIND_TEXT` clear are composited last in **Slot 15 → Slot 0** order. By convention, **Sprite 0** (`BEHIND_TEXT = 0`) floats above all graphics, text, and other sprites as a hardware mouse cursor (§5.4.3).

#### Emergent Display Modes (Zero Mode Switching)

Every classic microcomputer display configuration emerges naturally from this single pipeline:

* **Pure Graphics Mode:** Leave `TEXT_BUF` and `TEXT_ATTR` zero-filled (`0x00`) and the hardware cursor hidden. Because default glyph `0x00` is all zeros (transparent) and reverse bit `0` is clear, `line | 0x00 == line`, leaving `FRAMEBUF` (and any enabled sprites) completely unobstructed.
* **Pure 80×60 Text Mode:** Leave `FRAMEBUF` zero-filled (`0x00`). Only glyphs from `TEXT_BUF` (inverted via `^ 0xFF` when reversed by `TEXT_ATTR` or the hardware cursor, plus any enabled sprites) are visible (`0x00 | text_byte == text_byte`).
* **Non-Destructive Text-over-Graphics Overlay:** Draw scenes or vector/pixel graphics into `FRAMEBUF` while writing HUDs, menus, or console output into `TEXT_BUF` / `TEXT_ATTR` (directly or via `BIOS_BLK_TEXT`; §6.9). Clearing, updating, or scrolling text never disturbs `FRAMEBUF`, behind-text sprites glide underneath text overlays, and in-front sprites (such as a pointer) float cleanly above everything.

### 5.2 Bitmap Framebuffer (`FRAMEBUF`)

The bottom layer of the display pipeline (§5.1) is a linear **640×480 1-bit monochrome bitmap** (`38,400` bytes) stored in Public Video RAM with zero row padding.

#### Geometry & Symbolic Constants

| Property | Constant (`memory_map.h` / `devices.h`) | Value |
|:---|:---|---:|
| **Base Address** | `VIDEO_FRAMEBUF_BASE` | `0x2007_2000` |
| **End Address (Incl.)** | `VIDEO_FRAMEBUF_END` | `0x2007_B5FF` |
| **Total Size** | `VIDEO_FRAMEBUF_SIZE` | `38,400` B (`0x9600`) |
| **Resolution** | `VIDEO_WIDTH` × `VIDEO_HEIGHT` | `640` × `480` px |
| **Scanline Stride (Bytes)** | `VIDEO_STRIDE_BYTES` | `80` B (`640 / 8`) |
| **Scanline Stride (Words)** | `VIDEO_STRIDE_WORDS` | `20` words (`640 / 32`) |

#### Coordinate System, Polarity & LSB-Left Bit Order

* **Origin & Orientation:** Coordinates `(x, y)` run left-to-right for `x ∈ [0, 639]` and top-to-bottom for `y ∈ [0, 479]`. Pixel `(0, 0)` is the top-left corner of the display and `(639, 479)` is the bottom-right corner.
* **Pixel Polarity:** `1` = **white (lit)**, `0` = **black (dark)**.
* **LSB-Left Bit Order:** Within every framebuffer byte, **bit `0` (`0x01`) is the leftmost pixel** and **bit `7` (`0x80`) is the rightmost pixel**:

```text
  Scanline y starts at: VIDEO_FRAMEBUF_BASE + y * 80   (80 bytes = 20 aligned 32-bit words)

  Byte (x >> 3):   bit 0   bit 1   bit 2   bit 3   bit 4   bit 5   bit 6   bit 7
                  ┌───────┬───────┬───────┬───────┬───────┬───────┬───────┬───────┐
  Screen X:       │ 8c+0  │ 8c+1  │ 8c+2  │ 8c+3  │ 8c+4  │ 8c+5  │ 8c+6  │ 8c+7  │
                  └───────┴───────┴───────┴───────┴───────┴───────┴───────┴───────┘
                   leftmost                                              rightmost
```

Because Oasis32 is little-endian, LSB-left bit ordering extends seamlessly to **32-bit word accesses**: within any aligned 32-bit word at `VIDEO_FRAMEBUF_BASE + y * 80 + (x >> 5) * 4`, bit `0` is the leftmost pixel of the 32-pixel span (`x & ~31`) and bit `31` is the rightmost pixel (`(x & ~31) + 31`).

#### Pixel Addressing Formulas

For any pixel `(x, y)` with `0 <= x <= 639` and `0 <= y <= 479`:

* **Byte-wise addressing:**
  * `byte_offset = y * 80 + (x >> 3)` *(equivalent to `(y << 6) + (y << 4) + (x >> 3)` without multiplication)*
  * `byte_addr   = VIDEO_FRAMEBUF_BASE + byte_offset`
  * `bit_index   = x & 7`
  * `bit_mask    = 1 << (x & 7)`
* **Word-wise addressing (32 pixels per aligned `lw`/`sw`):**
  * `word_offset = y * 80 + ((x >> 5) << 2)`
  * `word_addr   = VIDEO_FRAMEBUF_BASE + word_offset`
  * `bit_mask    = 1 << (x & 31)`

Using the computed address and `bit_mask`, individual pixels are updated by standard read-modify-write operations:
* **Plot white:** `mem |= bit_mask`
* **Plot black:** `mem &= ~bit_mask`
* **Invert (XOR):** `mem ^= bit_mask`

#### Performance & Synchronization Notes

* **Fast Bulk Clears & Fills:** Because `VIDEO_FRAMEBUF_BASE` is 8 KB-aligned and `VIDEO_FRAMEBUF_SIZE` (`38,400` bytes) is exactly `9,600` 32-bit words (`20` words × `480` scanlines), clearing (`0x0000_0000`), inverting (`^ 0xFFFF_FFFF`), or blitting full-screen bitmaps using 32-bit `lw`/`sw` loops is 4× faster than byte loops.
* **Live Scanout & Tearing:** `FRAMEBUF` is scanned out live on every frame with no hardware double-buffering (§2.3). To prevent visible mid-frame tearing during animation or full-screen redraws, pace updates with `BIOS_VIDEO_WAIT_VSYNC` (§5.5).

### 5.3 Programmable Font (`FONT_RAM`), Text Overlay (`TEXT_BUF`) & Attributes (`TEXT_ATTR`)

Layer 3 of the display pipeline (§5.1) renders an **80×60 grid of 8×8-pixel cells** (`80 × 8 = 640` px wide, `60 × 8 = 480` px tall) driven by three contiguous buffers in Public Video RAM: `FONT_RAM`, `TEXT_BUF`, and `TEXT_ATTR`.

#### Region Summary & Symbolic Constants

| Buffer | Symbolic Constants (`memory_map.h` / `devices.h`) | Address Range (Incl.) | Size | Geometry |
|:---|:---|:---|---:|:---|
| **`FONT_RAM`** | `VIDEO_FONT_RAM_BASE` .. `VIDEO_FONT_RAM_END`<br>`VIDEO_FONT_GLYPHS = 256`, `VIDEO_FONT_GLYPH_HEIGHT = 8` | `0x2007_B600`–`0x2007_BDFF` | `2,048` B (`0x0800`) | 256 glyphs × 8 B (glyph-major) |
| **`TEXT_BUF`** | `VIDEO_TEXT_BUF_BASE` .. `VIDEO_TEXT_BUF_END`<br>`VIDEO_TEXT_COLS = 80`, `VIDEO_TEXT_ROWS = 60` | `0x2007_BE00`–`0x2007_D0BF` | `4,800` B (`0x12C0`) | 80 × 60 cells (1 B/cell) |
| **`TEXT_ATTR`** | `VIDEO_TEXT_ATTR_BASE` .. `VIDEO_TEXT_ATTR_END`<br>`TEXT_ATTR_NORMAL = 0x00`, `TEXT_ATTR_REVERSE = 0x01` | `0x2007_D0C0`–`0x2007_E37F` | `4,800` B (`0x12C0`) | 80 × 60 cells (1 B/cell) |

#### Programmable Font (`FONT_RAM`)

`FONT_RAM` holds 256 programmable 8×8 monochrome glyphs in **glyph-major order**:

* **Addressing:** Byte `row` (`0` = top scanline, `7` = bottom scanline) of glyph `ch` (`0x00`–`0xFF`) resides at:
  * `addr = VIDEO_FONT_RAM_BASE + (ch << 3) + row`
* **Bit Order & Polarity:** Uses the same **LSB-left** bit ordering as `FRAMEBUF` (§5.2): bit `0` (`0x01`) is the leftmost pixel of the 8-pixel glyph row and bit `7` (`0x80`) is the rightmost pixel (`1` = lit, `0` = transparent/unlit).
* **Default CP437 Font & Transparent `0x00` Convention:** On boot (and after `BIOS_VIDEO_RESET_FONT`; §6.3), `FONT_RAM` is loaded with the standard **IBM Code Page 437 (CP437)** 8×8 character set (printable ASCII `0x20`–`0x7E`, box-drawing/block graphics, accented letters, and symbols). Glyph `0x00` (and space `0x20`) is all zeros (`0x00`), so zero-filled cells in `TEXT_BUF` are completely transparent over `FRAMEBUF` and behind-text sprites.
* **Custom Glyphs & 8×8 Tile Maps:** Because `FONT_RAM` is ordinary read/write RAM, programs can overwrite any glyph at runtime to create custom icons, UI widgets, custom typefaces, or full-screen 8×8 tile maps—and restore the default CP437 font at any time via `BIOS_VIDEO_RESET_FONT` (`0x22`).

#### Text Grid (`TEXT_BUF`) & Per-Cell Attributes (`TEXT_ATTR`)

`TEXT_BUF` and `TEXT_ATTR` share the exact same **row-major 80×60** layout:

* **Cell Addressing:** Character cell `(col, row)` (`0 <= col <= 79`, `0 <= row <= 59`) occupies screen pixels `x = col*8 .. col*8+7`, `y = row*8 .. row*8+7`, at offset:
  * `cell_offset = row * 80 + col` *(equivalent to `(row << 6) + (row << 4) + col`)*
  * `TEXT_BUF[cell_offset]` selects the glyph index (`0x00`–`0xFF`) fetched from `FONT_RAM`.
  * `TEXT_ATTR[cell_offset]` controls per-cell rendering attributes:

| Bit(s) | Constant (`devices.h`) | Meaning |
|:---:|:---|:---|
| `0` | `TEXT_ATTR_REVERSE` (`1 << 0`) | `0` (`TEXT_ATTR_NORMAL`) = normal polarity; `1` = invert the cell's 8×8 glyph (`^ 0xFF`) before OR-compositing. |
| `7:1` | *(reserved)* | Reserved for future attributes; must be written as `0`. |

#### Scanline Compositing & Hardware Cursor Interaction

For each active scanline `y` (`0..479`) and character column `col` (`0..79`), Layer 3 evaluates:

```text
cell_idx  = (y >> 3) * 80 + col
glyph_idx = TEXT_BUF[cell_idx]
text_byte = FONT_RAM[(glyph_idx << 3) + (y & 7)]
if (TEXT_ATTR[cell_idx] & TEXT_ATTR_REVERSE) text_byte ^= 0xFF
if (hardware_cursor_visible_on_cell)         text_byte ^= 0xFF
out_byte  = line_byte | text_byte
```

Key behavioral consequences:

* **Non-Destructive Overlay:** Both `TEXT_ATTR_REVERSE` and the BIOS hardware cursor (§6.9) invert only `text_byte` *before* bitwise `OR`-compositing onto `line_byte` (`FRAMEBUF` + behind-text sprites). Reversed text and the cursor never invert underlying graphics, and clearing or scrolling text never disturbs `FRAMEBUF`.
* **Blank Reversed Cells:** Setting `TEXT_ATTR_REVERSE` on a blank (`0x00` or `' '`) cell produces `0x00 ^ 0xFF = 0xFF` (a solid 8×8 white block), enabling highlighted menu bars, status ribbons, and padded reverse-video spans without touching `FONT_RAM`.
* **Cursor Visibility Over Highlighted Text:** Because `TEXT_ATTR_REVERSE` and the hardware cursor compose via XOR (`^ 0xFF`), when the cursor is visible on a reversed cell the two inversions cancel out and the cell temporarily renders in normal polarity—keeping the cursor clearly visible over highlighted text.
* **Direct RAM vs. `BIOS_BLK_TEXT`:** Programs may write `TEXT_BUF` and `TEXT_ATTR` directly or use the resident text console services (`BIOS_BLK_TEXT`; §6.9), which automatically update and scroll `TEXT_BUF` and `TEXT_ATTR` in lockstep.

### 5.4 Hardware Sprite Engine (`SPRITE_OAM`, `SPRITE_PAT`, `VIDEO_CTRL`)

Oasis32 provides **16 simultaneous 16×16 masked hardware sprites** (`SPRITE_OAM`) backed by a bank of **111 reusable 16×16 patterns** (`SPRITE_PAT`) and a frame-latching control register (`VIDEO_CTRL`). Sprites support horizontal/vertical flipping, behind-text or in-front-of-text layering, three blend modes, and smooth signed off-screen clipping—with **zero per-scanline sprite limit**.

#### 5.4.1 Sprite Pattern Format (`SPRITE_PAT`)

`SPRITE_PAT` spans `0x2007_E440`–`0x2007_FFFF` (`VIDEO_SPRITE_PAT_BASE`..`VIDEO_SPRITE_PAT_END`, `VIDEO_SPRITE_PAT_SIZE = 7,104` bytes) and holds `SPRITE_PAT_COUNT = 111` patterns (indices `0..110`) of `SPRITE_PAT_STRIDE = 64` bytes each.

Each 16×16 (`SPRITE_WIDTH × SPRITE_HEIGHT`) pattern uses a **split 2-plane monochrome** layout:

| Byte Offset | Constant (`devices.h`) | Size | Layout |
|:---:|:---|---:|:---|
| `+0x00`..`+0x1F` | `SPRITE_PAT_PIXEL_OFF` (`0x00`) | `32` B | **Pixel Plane:** 16 rows × little-endian `uint16_t` (row `0` = top, row `15` = bottom). |
| `+0x20`..`+0x3F` | `SPRITE_PAT_MASK_OFF` (`0x20`) | `32` B | **Mask Plane:** 16 rows × little-endian `uint16_t` (row `0` = top, row `15` = bottom). |

* **Addressing:** For pattern `p` (`0 <= p <= 110`) and row `r` (`0 <= r <= 15`):
  * `pixel_row_addr = VIDEO_SPRITE_PAT_BASE + (p << 6) + (r << 1)`
  * `mask_row_addr  = VIDEO_SPRITE_PAT_BASE + (p << 6) + 32 + (r << 1)`
* **LSB-Left Bit Order:** Matching `FRAMEBUF` and `FONT_RAM`, within each 16-bit row word **bit `0` (`0x0001`) is the leftmost pixel** (`col = 0`) and **bit `15` (`0x8000`) is the rightmost pixel** (`col = 15`).
* **Three Pixel States (Opaque Mode):** In `SPRITE_BLEND_OPAQUE` mode (`(bg & ~mask) | pixels`), the two planes give every sprite pixel three visual states:

| `mask` bit | `pixel` bit | Rendered Result |
|:---:|:---:|:---|
| `0` | `0` | **Transparent** — underlying pixel (`bg`) shows through unchanged. |
| `1` | `0` | **Opaque Black** — clears pixel to black regardless of background. |
| `1` | `1` | **Opaque White** — sets pixel to white regardless of background. |

*(In `SPRITE_BLEND_OPAQUE` mode, keep `pixel = 0` wherever `mask = 0` so transparent pixels do not light up the background. In `SPRITE_BLEND_OR` and `SPRITE_BLEND_XOR` modes, the mask plane is ignored and `pixels` is combined directly with the background.)*

To build a crisp pointer or game sprite that remains legible over both black and white backgrounds, draw the interior in **Opaque White** (`mask = 1, pixel = 1`), surround it with a 1-pixel **Opaque Black** outline (`mask = 1, pixel = 0`), and leave all exterior pixels **Transparent** (`mask = 0, pixel = 0`).

#### 5.4.2 OAM Slot Descriptor Format (`SPRITE_OAM`)

`SPRITE_OAM` spans `0x2007_E3C0`–`0x2007_E43F` (`VIDEO_SPRITE_OAM_BASE`..`VIDEO_SPRITE_OAM_END`, `VIDEO_SPRITE_OAM_SIZE = 128` bytes) and holds `SPRITE_OAM_COUNT = 16` sprite slots (indices `0..15`) of `SPRITE_OAM_STRIDE = 8` bytes each. Slot `s` begins at `VIDEO_SPRITE_OAM_BASE + (s << 3)`.

Each 8-byte little-endian descriptor has the following layout:

| Offset | Constant (`devices.h`) | Size | Type | Field & Behavior |
|:---:|:---|:---:|:---:|:---|
| `+0x00` | `SPRITE_OAM_OFF_X` | 2 B | `int16_t` | Signed X coordinate. Visible range `-15..639` (smooth clipping on left/right edges; outside range is skipped). |
| `+0x02` | `SPRITE_OAM_OFF_Y` | 2 B | `int16_t` | Signed Y coordinate. Visible range `-15..479` (smooth clipping on top/bottom edges; outside range is skipped). |
| `+0x04` | `SPRITE_OAM_OFF_PAT` | 1 B | `uint8_t` | Pattern index (`0..110`) into `SPRITE_PAT`. Multiple slots may share one pattern; indices `>= 111` are skipped. |
| `+0x05` | `SPRITE_OAM_OFF_FLAGS` | 1 B | `uint8_t` | Enable, flip, layer, and blend control bitmask (see table below). |
| `+0x06` | *(reserved)* | 2 B | `uint16_t` | Reserved; write `0`. |

* **Atomic `(x, y)` Update Idiom:** Because `x` (low 16 bits) and `y` (high 16 bits) share a single 4-byte-aligned 32-bit word `[y:16 | x:16]` at slot offset `+0x00`, software can pack `((y & 0xFFFF) << 16) | (x & 0xFFFF)` and write both coordinates atomically with one `sw` instruction—preventing torn diagonal jumps even when OAM frame latching is disabled (§5.4.4).

#### Sprite `flags` Bitfield (`+0x05`)

| Bit(s) | Constant (`devices.h`) | Meaning |
|:---:|:---|:---|
| `0` | `SPRITE_FLAG_ENABLE` (`1 << 0`) | `1` = sprite active/visible; `0` = disabled (boot default). |
| `1` | `SPRITE_FLAG_HFLIP` (`1 << 1`) | `1` = mirror pattern horizontally (swap columns `0..15` ↔ `15..0`). |
| `2` | `SPRITE_FLAG_VFLIP` (`1 << 2`) | `1` = mirror pattern vertically (swap rows `0..15` ↔ `15..0`). |
| `3` | `SPRITE_FLAG_BEHIND_TEXT` (`1 << 3`) | `0` = Layer 4 (in front of text); `1` = Layer 2 (between `FRAMEBUF` and `TEXT_BUF`). |
| `5:4` | `SPRITE_BLEND_MASK` (`3 << 4`) | Blend mode:<br>• `SPRITE_BLEND_OPAQUE` (`0 << 4`): `(bg & ~mask) \| pixels`<br>• `SPRITE_BLEND_OR` (`1 << 4`): `bg \| pixels`<br>• `SPRITE_BLEND_XOR` (`2 << 4`): `bg ^ pixels`<br>• `3 << 4`: reserved (do not use) |
| `7:6` | *(reserved)* | Reserved; must be `0`. |

#### 5.4.3 Priority Order & Mouse Cursor Convention

Sprites are split into two independent layers in the compositing pipeline (§5.1):

* **Behind-Text Layer (`SPRITE_FLAG_BEHIND_TEXT = 1`):** Composited above `FRAMEBUF` and beneath `TEXT_BUF` / `TEXT_ATTR`.
* **In-Front Layer (`SPRITE_FLAG_BEHIND_TEXT = 0`):** Composited last, above `FRAMEBUF`, behind-text sprites, and `TEXT_BUF` / `TEXT_ATTR`.

Within each layer, enabled slots are drawn from **Slot 15 down to Slot 0**, so **lower slot index has higher visual priority** (Slot 0 overlays Slot 1, Slot 1 overlays Slot 2, and so on). All 16 sprites may overlap on the same scanline simultaneously with zero drop-out or flicker.

**Mouse Cursor Convention:** By convention, **Sprite 0** with `SPRITE_FLAG_BEHIND_TEXT = 0` is reserved for the hardware mouse pointer (positioned using `BIOS_MOUSE_STATE` or `BIOS_MOUSE_POS_*`; §6.4.4). Because Slot 0 has the highest priority in the topmost layer, it automatically floats above all graphics, text, and other sprites.

#### 5.4.4 Frame Latching, Per-Layer Disables & `VIDEO_CTRL`

`VIDEO_CTRL` spans `0x2007_E380`–`0x2007_E3BF` (`VIDEO_CTRL_BASE`..`VIDEO_CTRL_END`, `VIDEO_CTRL_SIZE = 64` bytes). The 32-bit flags word at `VIDEO_CTRL_FLAGS_OFF` (`+0x00`) is **latched once per frame during VBLANK** (leave bits `[31:5]` and bytes `+0x01..+0x3F` zero):

| Bit | Constant (`devices.h`) | Mode & Behavior |
|:---:|:---|:---|
| `0` | `VIDEO_CTRL_LATCH_OAM_BIT` (`1 << 0`) | **`1` (Boot Default — Frame-Latched):** `SPRITE_OAM` is snapshotted once per frame during VBLANK. Software can freely update all 16 OAM descriptors at any time without mid-frame tearing; updates become visible cleanly on the next frame.<br>**`0` (Live / Beam-Racing):** `SPRITE_OAM` is read live on every active scanline, enabling raster/beam-racing effects (use atomic 32-bit `sw` writes for `(x, y)` updates). |
| `1` | `VIDEO_CTRL_DISABLE_BITMAP_BIT` (`1 << 1`) | **`0` (Boot Default):** Layer 1 (`FRAMEBUF`) enabled.<br>**`1`:** Disables Layer 1—the scanline base is zero-filled (solid black) without reading `FRAMEBUF`. |
| `2` | `VIDEO_CTRL_DISABLE_SPRITES_BEHIND_BIT` (`1 << 2`) | **`0` (Boot Default):** Layer 2 (behind-text sprites) enabled.<br>**`1`:** Disables Layer 2 (applies in both frame-latched and live OAM modes). |
| `3` | `VIDEO_CTRL_DISABLE_TEXT_BIT` (`1 << 3`) | **`0` (Boot Default):** Layer 3 (`TEXT_BUF` / `FONT_RAM` / `TEXT_ATTR` + hardware text cursor) enabled.<br>**`1`:** Disables both Layer 3 text rendering and the hardware text cursor. |
| `4` | `VIDEO_CTRL_DISABLE_SPRITES_FRONT_BIT` (`1 << 4`) | **`0` (Boot Default):** Layer 4 (in-front sprites) enabled.<br>**`1`:** Disables Layer 4 (applies in both frame-latched and live OAM modes). |
| `31:5` | *(reserved)* | Reserved; must be `0`. |

*(Notes: All five flags take effect cleanly at the next VBLANK boundary without tearing or modifying the underlying Video RAM buffers—making it easy to blank or toggle individual layers, or to hide a layer while temporarily repurposing its Video RAM for a loader trampoline (§2.3). `VIDEO_CTRL_LATCH_OAM_BIT` latches only `SPRITE_OAM` descriptors, not `SPRITE_PAT` pixel/mask data; to animate a sprite cleanly without tearing, store multiple animation frames in separate `SPRITE_PAT` indices and switch the OAM `pattern` byte, or synchronize in-place `SPRITE_PAT` edits with `BIOS_VIDEO_WAIT_VSYNC` (§5.5).)*

### 5.5 VSYNC Synchronization & Video BIOS Services

While all pixel, text, and sprite buffers are accessed directly in Public Video RAM (§2.3), three Resident BIOS services in `BIOS_BLK_VIDEO` (`0x20`–`0x22`; full specifications in §6.3) provide 60 Hz frame synchronization and font restoration:

| Service | ID (`a7`) | Behavior |
|:---|:---:|:---|
| **`BIOS_VIDEO_FRAME_COUNT`** | `0x20` | Non-blocking; returns the current monotonic unsigned 32-bit VSYNC frame counter in `a0`. |
| **`BIOS_VIDEO_WAIT_VSYNC`** | `0x21` | Blocking; waits until the next vertical blanking (VSYNC) boundary and returns the new unsigned 32-bit frame counter in `a0`. |
| **`BIOS_VIDEO_RESET_FONT`** | `0x22` | Reloads the default 2 KB IBM CP437 8×8 font into `FONT_RAM` (§5.3). |

#### Tear-Free 60 Hz Pacing

The VSYNC frame counter increments once per display frame (**60 Hz**, ~`16.67 ms` per frame) at the start of vertical blanking (VBLANK):

* **Blocking Frame Loop:** Call `BIOS_VIDEO_WAIT_VSYNC` at the top (or bottom) of each game/animation iteration. Immediately after it returns, the display is in VBLANK—the ideal window to perform `FRAMEBUF` blits, `TEXT_BUF` updates, or in-place `FONT_RAM`/`SPRITE_PAT` edits without mid-frame tearing.
* **Non-Blocking Polling & Frame-Drop Detection:** In cooperative event loops that must poll serial or input continuously without blocking for up to `16.67 ms`, sample `BIOS_VIDEO_FRAME_COUNT` and check whether `now - prev >= target_frames`. Comparing `now - prev` after `BIOS_VIDEO_WAIT_VSYNC` also reveals whether a render pass overran a single frame (`now - prev > 1`).
* **Unsigned Rollover Safety:** Both `BIOS_VIDEO_FRAME_COUNT` and `BIOS_VIDEO_WAIT_VSYNC` are infallible unsigned 32-bit counters exempt from the signed `a0 < 0` error convention (§4.2). Never branch on `bltz a0`; always compute elapsed frames with unsigned subtraction (`now - prev`).

---

## 6. Resident BIOS Services Reference

Every Resident BIOS service is invoked via `ecall` with the service ID in `a7`, inputs in `a0–a5`, and outputs in `a0` (plus `a1–a5` where noted). All services obey the `ILP32` register preservation rules (§4.1) and the signed `a0 >= 0` / `a0 < 0` return convention (§4.2), except the three infallible unsigned-counter services (`BIOS_TIME_US`, `BIOS_VIDEO_FRAME_COUNT`, `BIOS_VIDEO_WAIT_VSYNC`) and non-returning `BIOS_SYS_REBOOT`.

Each service entry below uses a uniform format: **Service ID**, **Inputs**, **Outputs**, **Behavior** (Blocking / Non-Blocking), **Errors**, and **Notes**.

---

### 6.1 System Control (`BIOS_BLK_SYS`, `0x00`–`0x0F`)

#### `BIOS_SYS_VERSION` (`0x00`)
* **Inputs:** None.
* **Outputs:** `a0` = packed 32-bit version `(major << 16) | (minor << 8) | patch` (e.g., `0x0000_0100` for `0.1.0`).
* **Behavior:** Non-blocking.
* **Errors:** None.
* **Notes:** Extract fields with `major = (a0 >> 16) & 0xFF`, `minor = (a0 >> 8) & 0xFF`, `patch = a0 & 0xFF`.

#### `BIOS_SYS_REBOOT` (`0x01`)
* **Inputs:** None.
* **Outputs:** Does not return.
* **Behavior:** Immediate full hardware reset.
* **Errors:** None.
* **Notes:** Resets the entire machine as if the Reset button were pressed, restarting the boot sequence (§3.2). Programs may invoke this to exit cleanly (§3.4).

#### `BIOS_SYS_SET_OS_ECALL_HANDLER` (`0x02`)
* **Inputs:** `a0` = `fn_ptr` (handler entry address, or `0` to unregister).
* **Outputs:** `a0` = `ERR_OK` (`0`) on success, or negative error code.
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `fn_ptr != 0` and either `(fn_ptr & 1) != 0` (not 2-byte aligned) or `fn_ptr` lies outside `[USER_RAM_BASE, USER_STACK_TOP - 2]`.
* **Notes:** Registers or clears the OS syscall dispatcher for all `ecall` invocations with unsigned `a7 >= OS_SVC_BASE` (`0x0100`). On `ERR_INVALID_ARG`, any previously installed handler remains active. See §4.4 for the full handler entry/return and re-entrancy contract.

---

### 6.2 Serial Port (`BIOS_BLK_SERIAL`, `0x10`–`0x1F`)

Oasis32 exposes a single full-duplex serial console fixed at **115,200 baud, 8N1, no hardware flow control**. The channel is 8-bit clean—no character translation (such as `\n` → `\r\n`) or line buffering is performed by the BIOS, making it equally suitable for interactive terminals and raw binary protocols.

#### `BIOS_SERIAL_READ` (`0x10`)
* **Inputs:** None.
* **Outputs:** `a0` = received byte (`0x00`–`0xFF`).
* **Behavior:** **Blocking** — waits until at least one byte is available in the receive buffer.
* **Errors:** None.
* **Notes:** Upper bits `a0[31:8]` are guaranteed `0`.

#### `BIOS_SERIAL_TRY_READ` (`0x11`)
* **Inputs:** None.
* **Outputs:** `a0` = received byte (`0x00`–`0xFF`) if available, or `ERR_EMPTY` (`-3`).
* **Behavior:** **Non-blocking**.
* **Errors:** `ERR_EMPTY` (`-3`) when no byte is currently buffered.
* **Notes:** Suitable for cooperative polling loops.

#### `BIOS_SERIAL_WRITE` (`0x12`)
* **Inputs:** `a0` = byte to transmit (low 8 bits `a0 & 0xFF` sent).
* **Outputs:** `a0` = `ERR_OK` (`0`).
* **Behavior:** **Blocking** — waits until transmit buffer space is available, then enqueues the byte.
* **Errors:** None.
* **Notes:** Returns as soon as the byte is accepted by the hardware transmit buffer (the byte may still be shifting out on the wire).

#### `BIOS_SERIAL_TRY_WRITE` (`0x13`)
* **Inputs:** `a0` = byte to transmit (low 8 bits `a0 & 0xFF` sent).
* **Outputs:** `a0` = `ERR_OK` (`0`) if enqueued, or `ERR_BUSY` (`-4`).
* **Behavior:** **Non-blocking**.
* **Errors:** `ERR_BUSY` (`-4`) when the transmit buffer is currently full.
* **Notes:** Caller may retry later without stalling other tasks.

---

### 6.3 Video Services (`BIOS_BLK_VIDEO`, `0x20`–`0x2F`)

See Chapter 5 for the unified display architecture, Public Video RAM layout, and 60 Hz tear-free pacing patterns (§5.5).

#### `BIOS_VIDEO_FRAME_COUNT` (`0x20`)
* **Inputs:** None.
* **Outputs:** `a0` = unsigned 32-bit monotonic VSYNC frame counter.
* **Behavior:** Non-blocking.
* **Errors:** None (infallible unsigned counter; exempt from `a0 < 0` convention, §4.2).
* **Notes:** Increments by `1` at the start of every vertical blanking interval (60 Hz). Measure elapsed frames with unsigned subtraction (`now - prev`).

#### `BIOS_VIDEO_WAIT_VSYNC` (`0x21`)
* **Inputs:** None.
* **Outputs:** `a0` = new unsigned 32-bit VSYNC frame counter.
* **Behavior:** **Blocking** — waits until the VSYNC frame counter advances (start of the next VBLANK, at most ~`16.67 ms`).
* **Errors:** None (infallible unsigned counter; exempt from `a0 < 0` convention, §4.2).
* **Notes:** Use to pace animations at 60 Hz and to open a tear-free VBLANK window for updating `FRAMEBUF`, `TEXT_BUF`, `FONT_RAM`, or `SPRITE_PAT`.

#### `BIOS_VIDEO_RESET_FONT` (`0x22`)
* **Inputs:** None.
* **Outputs:** `a0` = `ERR_OK` (`0`).
* **Behavior:** Non-blocking (fast 2 KB copy).
* **Errors:** None.
* **Notes:** Overwrites all `2,048` bytes of `FONT_RAM` (`VIDEO_FONT_RAM_BASE`) with the default IBM Code Page 437 8×8 font (§5.3), restoring glyph `0x00` to all zeros. Does not alter `TEXT_BUF`, `TEXT_ATTR`, or cursor state.

---

### 6.4 Keyboard & Mouse Input (`BIOS_BLK_INPUT`, `0x30`–`0x3F`)

#### 6.4.1 Keyboard Event Model, Modifiers & Typematic Repeat

Keyboard input is captured asynchronously in the background into a **32-entry FIFO event queue**, so keystrokes are not lost during computation or other BIOS calls. If the queue fills before software reads it, the oldest or incoming overflow events are dropped until space is freed.

Each dequeued event is a packed 32-bit `key_event` word (constants in `include/abi/devices.h` and `include/abi/keycodes.h`):

| Bits | Constant (`devices.h`) | Meaning |
|:---:|:---|:---|
| `[7:0]` | `KEY_EVENT_CODE_MASK` (`0x00FF`) | Oasis32 keycode (`KEY_*`, Appendix A). Includes standalone press/release events for modifier keys (`0xE0`–`0xE7`). |
| `[15:8]` | `KEY_EVENT_MOD_MASK` (`0xFF00`)<br>`KEY_EVENT_MOD_SHIFT` (`8`) | Modifier bitmask active at the time of the event (`(event >> 8) & 0xFF`):<br>`KEY_MOD_LCTRL` (`bit 0`), `KEY_MOD_LSHIFT` (`bit 1`), `KEY_MOD_LALT` (`bit 2`), `KEY_MOD_LGUI` (`bit 3`),<br>`KEY_MOD_RCTRL` (`bit 4`), `KEY_MOD_RSHIFT` (`bit 5`), `KEY_MOD_RALT` (`bit 6`), `KEY_MOD_RGUI` (`bit 7`). |
| `16` | `KEY_EVENT_DOWN_BIT` (`1 << 16`) | `1` = key press (or repeat); `0` = key release. |
| `17` | `KEY_EVENT_REPEAT_BIT` (`1 << 17`) | `1` = synthesized typematic repeat (always has `KEY_EVENT_DOWN_BIT = 1`); `0` = physical press/release. |
| `[31:18]` | *(reserved)* | Always `0` (guaranteeing `key_event >= 0`). |

* **6-Key Rollover State:** Independent of the event queue, the BIOS maintains the live set of up to `KEY_STATE_MAX_KEYS` (`6`) simultaneously held non-modifier keys plus the 8-bit modifier bitmask, queryable at any time via `BIOS_KEYBOARD_STATE`.
* **Typematic Repeat:** When a non-modifier key is held down, the BIOS synthesizes repeat events (with both `KEY_EVENT_DOWN_BIT` and `KEY_EVENT_REPEAT_BIT` set) after an initial `delay_ms` (boot default: **`500 ms`**) and every `rate_ms` thereafter (boot default: **`50 ms`**). Setting either `delay_ms = 0` or `rate_ms = 0` disables repeat. Calling `BIOS_KEYBOARD_FLUSH` clears the queue and cancels any active repeat until a new key is pressed.

#### 6.4.2 Keyboard Services

#### `BIOS_KEYBOARD_READ` (`0x30`)
* **Inputs:** None.
* **Outputs:** `a0` = packed `key_event` (`>= 0`; see §6.4.1).
* **Behavior:** **Blocking** — waits until a keyboard event (physical or typematic repeat) is available.
* **Errors:** None.

#### `BIOS_KEYBOARD_TRY_READ` (`0x31`)
* **Inputs:** None.
* **Outputs:** `a0` = packed `key_event` (`>= 0`), or `ERR_EMPTY` (`-3`).
* **Behavior:** **Non-blocking**.
* **Errors:** `ERR_EMPTY` (`-3`) when the keyboard queue is empty and no repeat is due.

#### `BIOS_KEYBOARD_FLUSH` (`0x32`)
* **Inputs:** None.
* **Outputs:** `a0` = `ERR_OK` (`0`).
* **Behavior:** Non-blocking.
* **Errors:** None.
* **Notes:** Discards all queued keyboard events and cancels any active typematic repeat. Does not clear the live held-key state reported by `BIOS_KEYBOARD_STATE`.

#### `BIOS_KEYBOARD_STATE` (`0x33`)
* **Inputs:** `a0` = `dst_ptr` (pointer to an 8-byte buffer in Public RAM, `KEY_STATE_BUF_SIZE = 8`).
* **Outputs:** On success: `a0` = `count` (`0..6` active non-modifier keycodes), `a1` = current `KEY_MOD_*` bitmask (`0x00`–`0xFF`). On error: `a0` = `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `[dst_ptr, dst_ptr + 8)` extends outside Public RAM (`[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)`).
* **Notes:** Writes `count` active keycodes to `dst_ptr[0..count-1]` and zero-pads `dst_ptr[count..7]`. Ideal for real-time games polling held movement/action keys.

#### `BIOS_KEYBOARD_KEYCODE_TO_ASCII` (`0x34`)
* **Inputs:** `a0` = Oasis32 keycode (`0x00`–`0xFF`), `a1` = modifier bitmask (`KEY_MOD_*`; only `KEY_MOD_LSHIFT | KEY_MOD_RSHIFT` affect translation).
* **Outputs:** `a0` = printable US-layout ASCII character (`0x20`–`0x7E`), or `0` if the keycode has no printable ASCII representation (e.g., arrows, function keys, modifiers, Enter, Backspace, Escape).
* **Behavior:** Non-blocking (pure lookup).
* **Errors:** None.
* **Notes:** See Appendix A for the complete unshifted/shifted mapping table.

#### `BIOS_KEYBOARD_SET_REPEAT` (`0x35`)
* **Inputs:** `a0` = `delay_ms` (`0..65535`), `a1` = `rate_ms` (`0..65535`).
* **Outputs:** `a0` = `ERR_OK` (`0`), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `delay_ms > 65535` or `rate_ms > 65535`.
* **Notes:** Setting either `delay_ms = 0` or `rate_ms = 0` disables typematic repeat. Boot default is `delay_ms = 500`, `rate_ms = 50`.

#### `BIOS_KEYBOARD_GET_REPEAT` (`0x36`)
* **Inputs:** None.
* **Outputs:** `a0` = current `delay_ms` (`0..65535`), `a1` = current `rate_ms` (`0..65535`).
* **Behavior:** Non-blocking.
* **Errors:** None.

#### 6.4.3 Mouse Event Model & Screen-Space Coordinates

The BIOS tracks mouse motion asynchronously in screen space, integrating relative deltas (and absolute reports) into a clamped cursor position `(x, y)` within `0..639 × 0..479`, initialized to screen center **`(320, 240)`** at boot.

Events are buffered into two independent **16-entry FIFO queues**:
1. **Position / Wheel Queue (`BIOS_MOUSE_POS_*`):** Records motion and scroll-wheel reports with the updated absolute `(x, y)` and signed relative `(dx, dy, dwheel)`.
2. **Button Queue (`BIOS_MOUSE_BUTTON_*`):** Records individual button press/release transitions along with the exact `(x, y)` coordinates captured at the moment of the click.

Each button transition is packed into a 32-bit `btn_event` word (constants in `include/abi/devices.h`):

| Bits | Constant (`devices.h`) | Meaning |
|:---:|:---|:---|
| `[7:0]` | `MOUSE_EVENT_BTN_MASK` (`0x00FF`) | Single-bit mask of the button that changed (`MOUSE_BTN_LEFT` `1<<0`, `MOUSE_BTN_RIGHT` `1<<1`, `MOUSE_BTN_MIDDLE` `1<<2`, `MOUSE_BTN_SIDE1` `1<<3`, `MOUSE_BTN_SIDE2` `1<<4`). |
| `[15:8]` | `MOUSE_EVENT_STATE_MASK` (`0xFF00`)<br>`MOUSE_EVENT_STATE_SHIFT` (`8`) | Full button bitmask immediately *after* this transition (`(btn_event >> 8) & 0xFF`). |
| `16` | `MOUSE_EVENT_DOWN_BIT` (`1 << 16`) | `1` = button pressed; `0` = button released. |
| `[31:17]` | *(reserved)* | Always `0` (guaranteeing `btn_event >= 0`). |

#### 6.4.4 Mouse Services

#### `BIOS_MOUSE_POS_READ` (`0x38`) / `BIOS_MOUSE_POS_TRY_READ` (`0x39`)
* **Inputs:** None.
* **Outputs:** On success: `a0` = `ERR_OK` (`0`), `a1` = `x` (`0..639`), `a2` = `y` (`0..479`), `a3` = signed `dx`, `a4` = signed `dy`, `a5` = signed `dwheel`. On empty (`TRY_READ` only): `a0` = `ERR_EMPTY` (`-3`).
* **Behavior:** `BIOS_MOUSE_POS_READ` (`0x38`) is **blocking**; `BIOS_MOUSE_POS_TRY_READ` (`0x39`) is **non-blocking**.
* **Errors:** `ERR_EMPTY` (`-3`) for `BIOS_MOUSE_POS_TRY_READ` when the motion queue is empty.
* **Notes:** `dx`, `dy`, and `dwheel` are sign-extended 32-bit integers (`-128..+127`) with screen-space polarity: `dx > 0` is right (`< 0` left), `dy > 0` is down (`< 0` up), and `dwheel > 0` is wheel up / away from the user (`< 0` wheel down / toward the user).

#### `BIOS_MOUSE_POS_FLUSH` (`0x3A`)
* **Inputs:** None.
* **Outputs:** `a0` = `ERR_OK` (`0`).
* **Behavior:** Non-blocking.
* **Errors:** None.
* **Notes:** Discards all queued motion/wheel events without altering the current `(x, y)` position.

#### `BIOS_MOUSE_BUTTON_READ` (`0x3B`) / `BIOS_MOUSE_BUTTON_TRY_READ` (`0x3C`)
* **Inputs:** None.
* **Outputs:** On success: `a0` = packed `btn_event` (`>= 0`; see §6.4.3), `a1` = `x` (`0..639`), `a2` = `y` (`0..479`) at the time of the transition. On empty (`TRY_READ` only): `a0` = `ERR_EMPTY` (`-3`).
* **Behavior:** `BIOS_MOUSE_BUTTON_READ` (`0x3B`) is **blocking**; `BIOS_MOUSE_BUTTON_TRY_READ` (`0x3C`) is **non-blocking**.
* **Errors:** `ERR_EMPTY` (`-3`) for `BIOS_MOUSE_BUTTON_TRY_READ` when the button queue is empty.

#### `BIOS_MOUSE_BUTTON_FLUSH` (`0x3D`)
* **Inputs:** None.
* **Outputs:** `a0` = `ERR_OK` (`0`).
* **Behavior:** Non-blocking.
* **Errors:** None.
* **Notes:** Discards all queued button events without altering live button state.

#### `BIOS_MOUSE_STATE` (`0x3E`)
* **Inputs:** None.
* **Outputs:** `a0` = current `MOUSE_BTN_*` bitmask (`>= 0`), `a1` = current `x` (`0..639`), `a2` = current `y` (`0..479`).
* **Behavior:** Non-blocking.
* **Errors:** None.
* **Notes:** Live snapshot; does not dequeue any motion or button events. Convenient for updating a Sprite 0 mouse cursor (§5.4.3) once per frame.

#### `BIOS_MOUSE_SET_POS` (`0x3F`)
* **Inputs:** `a0` = `x` (`0..639`), `a1` = `y` (`0..479`).
* **Outputs:** `a0` = `ERR_OK` (`0`), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `x >= 640` or `y >= 480` (unsigned).
* **Notes:** Warps the BIOS-tracked mouse coordinates to `(x, y)` without enqueueing a motion event.

---

### 6.5 SD Card Block Storage (`BIOS_BLK_SD`, `0x40`–`0x4F`)

Oasis32 treats the SD card slot as a raw **512-byte Logical Block Address (LBA)** block device (`SD_SECTOR_SIZE = 512`), supporting both standard-capacity (`SDSC`) and high/extended-capacity (`SDHC`/`SDXC`) cards uniformly through 0-based LBA sector numbers.

* **Card Detection, Debouncing & Hot-Swap Invalidation:** Card presence is mechanically debounced (~`50 ms`) and backed by a hardware removal latch. Removing a card—even briefly between polls—automatically clears `SD_STATUS_READY`, resets reported capacity to `0`, and resets any active LBA window (§`BIOS_SD_NARROW`) back to the full physical card. After inserting or swapping a card, software must call `BIOS_SD_INIT` before issuing reads, writes, capacity queries, or narrowing calls.
* **Buffer & LBA Bounds:** All 512-byte sector buffers (`buf_ptr`) must lie completely within Public RAM (`[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE - 512]`, byte-aligned). Sector addresses must satisfy `lba < visible_sectors` (the narrowed window size if `BIOS_SD_NARROW` has been applied, or total physical sectors otherwise).
* **Monotonic LBA Windowing (`BIOS_SD_NARROW`):** A launcher or operating system can restrict the visible SD card to a contiguous sub-range of sectors via `BIOS_SD_NARROW` (`0x45`). Once narrowed, `BIOS_SD_CAPACITY` reports the window's sector count, and `BIOS_SD_READ`/`BIOS_SD_WRITE` transparently bounds-check and offset all LBAs relative to the window's base. Calling `BIOS_SD_INIT` while the same card remains physically seated preserves the active window; only a hardware reset or physical card removal restores full-card visibility.

#### `BIOS_SD_STATUS` (`0x40`)
* **Inputs:** None.
* **Outputs:** `a0` = `SD_STATUS_*` bitmask (`>= 0`):
  * `SD_STATUS_PRESENT` (`1 << 0`): `1` if a card is physically seated (debounced).
  * `SD_STATUS_READY` (`1 << 1`): `1` if the seated card has been initialized via `BIOS_SD_INIT` and has not been removed since.
  * `SD_STATUS_SDHC` (`1 << 2`): `1` = SDHC/SDXC card, `0` = SDSC card (valid when `SD_STATUS_READY = 1`).
* **Behavior:** Non-blocking.
* **Errors:** None.

#### `BIOS_SD_INIT` (`0x41`)
* **Inputs:** None.
* **Outputs:** `a0` = `ERR_OK` (`0`), `ERR_NO_DEVICE` (`-6`), or `ERR_IO` (`-5`).
* **Behavior:** **Blocking** (synchronous card power-up and identification handshake; bounded timeout).
* **Errors:**
  * `ERR_NO_DEVICE` (`-6`): No card is seated.
  * `ERR_IO` (`-5`): Card failed to respond or initialize.
* **Notes:** Must succeed before `BIOS_SD_READ`, `BIOS_SD_WRITE`, or `BIOS_SD_CAPACITY` can be used (note that if a program was auto-booted from SD, the card is already initialized unless subsequently removed).

#### `BIOS_SD_READ` (`0x42`)
* **Inputs:** `a0` = `lba` (32-bit unsigned 0-based sector index), `a1` = `buf_ptr` (512-byte destination buffer in Public RAM).
* **Outputs:** `a0` = `ERR_OK` (`0`) or negative error code.
* **Behavior:** **Blocking** (synchronous 512-byte sector transfer; bounded timeout).
* **Errors:**
  * `ERR_NO_DEVICE` (`-6`): No card seated or card not initialized (`SD_STATUS_READY = 0`).
  * `ERR_INVALID_ARG` (`-2`): `[buf_ptr, buf_ptr + 512)` extends outside Public RAM (`[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)`), or `lba >= total_sectors`.
  * `ERR_IO` (`-5`): Card read failure or timeout.

#### `BIOS_SD_WRITE` (`0x43`)
* **Inputs:** `a0` = `lba` (32-bit unsigned 0-based sector index), `a1` = `buf_ptr` (512-byte source buffer in Public RAM).
* **Outputs:** `a0` = `ERR_OK` (`0`) or negative error code.
* **Behavior:** **Blocking** (synchronous 512-byte transfer plus flash-programming busy wait; bounded timeout).
* **Errors:**
  * `ERR_NO_DEVICE` (`-6`): No card seated or card not initialized (`SD_STATUS_READY = 0`).
  * `ERR_INVALID_ARG` (`-2`): `[buf_ptr, buf_ptr + 512)` extends outside Public RAM (`[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)`), or `lba >= total_sectors`.
  * `ERR_IO` (`-5`): Card write rejected, flash error, or programming timeout.

#### `BIOS_SD_CAPACITY` (`0x44`)
* **Inputs:** None.
* **Outputs:** On success: `a0` = `ERR_OK` (`0`), `a1` = visible number of 512-byte sectors (unsigned 32-bit; returns the narrowed `sector_count` when an LBA window is active, or full physical card capacity otherwise). On error: `a0` = `ERR_NO_DEVICE` (`-6`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_NO_DEVICE` (`-6`) if no card is seated or `BIOS_SD_INIT` has not succeeded.

#### `BIOS_SD_NARROW` (`0x45`)
* **Inputs:** `a0` = `offset_lba` (unsigned 32-bit sector offset relative to the current window), `a1` = `sector_count` (unsigned 32-bit new window size in sectors).
* **Outputs:** `a0` = `ERR_OK` (`0`), `ERR_NO_DEVICE` (`-6`), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:**
  * `ERR_NO_DEVICE` (`-6`): No card seated or card not initialized (`SD_STATUS_READY = 0`).
  * `ERR_INVALID_ARG` (`-2`): `sector_count == 0`, `offset_lba >= current_limit`, or `sector_count > current_limit - offset_lba` (overflow-safe), where `current_limit` is the active window size (or physical card capacity if unnarrowed).
* **Notes:** Monotonically narrows the visible SD LBA window relative to the currently active window (`base += offset_lba`, `limit = sector_count`). Subsequent calls narrow further relative to the active window—there is no BIOS service to widen or un-narrow. Calling `BIOS_SD_INIT` on an already-seated card preserves the active window; hardware reset or physical SD card removal automatically resets the window to the full physical card.

---

### 6.6 Monotonic Microsecond Timer (`BIOS_BLK_TIME`, `0x50`–`0x5F`)

Oasis32 maintains a free-running **64-bit monotonic 1 MHz (1 µs resolution) clock** starting at `0` on power-on or hardware reset. A 64-bit microsecond counter does not wrap for over **584,000 years**; the low 32-bit word (`a0`) wraps every ~`71.58 minutes` (`2^32 µs`).

* **Short-Interval Idiom (≤ 71 minutes):** Save `start = a0`, then test `(now_lo - start) >= duration_us` using **unsigned** comparison (`bltu`/`bgeu`). Unsigned 32-bit modular subtraction is completely immune to 32-bit wrap-around.
* **Long-Interval Idiom (> 71 minutes):** Compare the full 64-bit `(a1:a0)` pair via 64-bit unsigned subtraction (`sub lo; sltu borrow; sub hi`).

#### `BIOS_TIME_US` (`0x50`)
* **Inputs:** None.
* **Outputs:** `a0` = `us_lo` (bits `[31:0]`), `a1` = `us_hi` (bits `[63:32]`) of the monotonic microsecond timestamp.
* **Behavior:** Non-blocking (atomic 64-bit snapshot; never tears across a 32-bit rollover).
* **Errors:** None (infallible unsigned counter; exempt from `a0 < 0` convention, §4.2).

---

### 6.7 Piezo Audio (`BIOS_BLK_AUDIO`, `0x60`–`0x6F`)

Oasis32 includes a single-channel piezo buzzer driven by a 50%-duty-cycle square wave with `1 µs` period resolution. The tone plays continuously in hardware until changed or silenced (`0`), incurring zero CPU overhead.

* **Frequency Range & Quantization:** Valid frequencies are `AUDIO_FREQ_MIN = 16` Hz through `AUDIO_FREQ_MAX = 20,000` Hz (plus `AUDIO_FREQ_OFF = 0` to silence). Because the hardware period is quantized to integer microseconds (`period_us = floor(1,000,000 / freq_hz)`), actual output pitch is `1,000,000 / period_us` Hz—essentially exact across musical notes (e.g., `440 Hz` → `2,272 µs` ≈ `440.14 Hz`), with coarser steps near `20 kHz`.

#### `BIOS_AUDIO_TONE` (`0x60`)
* **Inputs:** `a0` = `freq_hz` (`0` = silence, or `16..20000` Hz).
* **Outputs:** `a0` = `ERR_OK` (`0`), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `1 <= freq_hz <= 15` or `freq_hz > 20000` (leaves the previous tone unchanged).

---

### 6.8 Status LEDs (`BIOS_BLK_LED`, `0x70`–`0x7F`)

Oasis32 provides three discrete software-controllable status LEDs indexed `0..2` (`LED_COUNT = 3` in `include/abi/devices.h`): `LED_RED` (`0`), `LED_GREEN` (`1`), and `LED_BLUE` (`2`). All three start off (`0`) when a program is launched (§3.3).

#### `BIOS_LED_WRITE` (`0x70`)
* **Inputs:** `a0` = `idx` (`LED_RED = 0`, `LED_GREEN = 1`, `LED_BLUE = 2`), `a1` = `state` (`0` = off, any nonzero value = on).
* **Outputs:** `a0` = `ERR_OK` (`0`), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `idx >= 3` (unsigned).

#### `BIOS_LED_READ` (`0x71`)
* **Inputs:** `a0` = `idx` (`0..2`).
* **Outputs:** `a0` = `0` (off) or `1` (on), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `idx >= 3` (unsigned).

---

### 6.9 Text Console & Hardware Cursor (`BIOS_BLK_TEXT`, `0x80`–`0x8F`)

`BIOS_BLK_TEXT` provides a ready-to-use 80×60 text console layered directly on top of `TEXT_BUF` and `TEXT_ATTR` (§5.3), together with a BIOS-managed **non-destructive hardware text cursor**:

* **Non-Destructive Hardware Cursor:** Cursor coordinates (`col` `0..79`, `row` `0..59`), visibility, and blink half-period (in 60 Hz frames; `0` = solid, `1..255` = blinking, e.g., `30` = 0.5 s on / 0.5 s off) are managed by the BIOS and rendered by XOR-inverting (`^ 0xFF`) the active cell's 8×8 glyph before Layer 3 OR-compositing (§5.3). It never mutates `TEXT_BUF`, `TEXT_ATTR`, or `FONT_RAM`, and stays clearly visible over `TEXT_ATTR_REVERSE` cells because the two inversions cancel out via XOR.
* **Control Characters (`BIOS_TEXT_PUTC` / `BIOS_TEXT_PUTS`):**
  * `'\n'` (`0x0A`) — Unix newline: sets `col = 0`, increments `row`, and auto-scrolls up 1 line if `row` passes `59`.
  * `'\r'` (`0x0D`) — Carriage return: sets `col = 0` without advancing `row`.
  * `'\b'` (`0x08`) — Backspace (cursor left): moves `col` left by 1 (wrapping to `(79, row - 1)` when `col == 0` and `row > 0`; no-op at `(0, 0)`). Does **not** erase the cell; print `' '` + `'\b'` for destructive erase.
  * All other bytes (`0x00`–`0xFF`, including CP437 glyphs `0x80`–`0xFF`) write the glyph to `TEXT_BUF` and the current text attribute (`BIOS_TEXT_SET_ATTR`) to `TEXT_ATTR`, then advance `col` (wrapping to `(0, row + 1)` and auto-scrolling at column `80`).
* **Direct RAM Coexistence:** Because `BIOS_BLK_TEXT` operates directly on `TEXT_BUF` and `TEXT_ATTR`, programs may freely mix `BIOS_BLK_TEXT` calls with direct memory writes to `TEXT_BUF` and `TEXT_ATTR`.

#### `BIOS_TEXT_CLEAR` (`0x80`)
* **Inputs:** None.
* **Outputs:** `a0` = `ERR_OK` (`0`).
* **Behavior:** Non-blocking.
* **Errors:** None.
* **Notes:** Zero-fills both `TEXT_BUF` and `TEXT_ATTR` (leaving `FRAMEBUF` untouched) and resets cursor coordinates to `(0, 0)`. Preserves cursor visibility, blink rate, and current text attribute.

#### `BIOS_TEXT_PUTC` (`0x81`)
* **Inputs:** `a0` = `ch` (low 8 bits `a0 & 0xFF`).
* **Outputs:** `a0` = `ERR_OK` (`0`).
* **Behavior:** Non-blocking.
* **Errors:** None.
* **Notes:** Applies the control-character, attribute, wrapping, and auto-scroll rules summarized above.

#### `BIOS_TEXT_PUTS` (`0x82`)
* **Inputs:** `a0` = `cstr_ptr` (pointer to NUL-terminated string in Public RAM).
* **Outputs:** `a0` = `ERR_OK` (`0`), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `cstr_ptr` is outside Public RAM (`[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)`) or if the string reaches `VIDEO_RAM_BASE + VIDEO_RAM_SIZE` (`0x2008_0000`) without a NUL terminator.
* **Notes:** Prints each byte using `BIOS_TEXT_PUTC` semantics.

#### `BIOS_TEXT_SET_CURSOR_POS` (`0x83`)
* **Inputs:** `a0` = `col` (`0..79`), `a1` = `row` (`0..59`).
* **Outputs:** `a0` = `ERR_OK` (`0`), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `col >= 80` or `row >= 60` (unsigned).
* **Notes:** Preserves cursor visibility and blink rate.

#### `BIOS_TEXT_GET_CURSOR_POS` (`0x84`)
* **Inputs:** None.
* **Outputs:** `a0` = current `col` (`0..79`), `a1` = current `row` (`0..59`).
* **Behavior:** Non-blocking.
* **Errors:** None.

#### `BIOS_TEXT_SET_CURSOR_STATE` (`0x85`)
* **Inputs:** `a0` = `vis` (`0` = hidden, any nonzero value = visible), `a1` = `frames` (`0` = solid, `1..255` = blink half-period in 60 Hz frames).
* **Outputs:** `a0` = `ERR_OK` (`0`), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if `frames > 255` (unsigned).
* **Notes:** Preserves cursor `(col, row)`.

#### `BIOS_TEXT_SCROLL_UP` (`0x86`)
* **Inputs:** `a0` = `lines` (unsigned row count).
* **Outputs:** `a0` = `ERR_OK` (`0`).
* **Behavior:** Non-blocking.
* **Errors:** None.
* **Notes:** Shifts both `TEXT_BUF` and `TEXT_ATTR` up by `lines` rows in lockstep and zero-fills the vacated bottom rows. `lines == 0` is a no-op; `lines >= 60` zero-fills both buffers. Does **not** alter cursor coordinates or `FRAMEBUF`.

#### `BIOS_TEXT_SCROLL_DOWN` (`0x87`)
* **Inputs:** `a0` = `lines` (unsigned row count).
* **Outputs:** `a0` = `ERR_OK` (`0`).
* **Behavior:** Non-blocking.
* **Errors:** None.
* **Notes:** Shifts both `TEXT_BUF` and `TEXT_ATTR` down by `lines` rows in lockstep and zero-fills the vacated top rows. `lines == 0` is a no-op; `lines >= 60` zero-fills both buffers. Does **not** alter cursor coordinates or `FRAMEBUF`.

#### `BIOS_TEXT_SET_ATTR` (`0x88`)
* **Inputs:** `a0` = `attr` (`TEXT_ATTR_NORMAL = 0x00` or `TEXT_ATTR_REVERSE = 0x01`).
* **Outputs:** `a0` = `ERR_OK` (`0`), or `ERR_INVALID_ARG` (`-2`).
* **Behavior:** Non-blocking.
* **Errors:** `ERR_INVALID_ARG` (`-2`) if any reserved bit in `a0[31:1]` is nonzero.
* **Notes:** Sets the attribute byte written to `TEXT_ATTR` by subsequent `BIOS_TEXT_PUTC` / `BIOS_TEXT_PUTS` calls. Does not alter existing cells on screen.

#### `BIOS_TEXT_GET_ATTR` (`0x89`)
* **Inputs:** None.
* **Outputs:** `a0` = current text attribute (`0` or `1`).
* **Behavior:** Non-blocking.
* **Errors:** None.

---

## 7. Cross-Compiling & Deploying Disk Images

### 7.1 Toolchain & Required Flags

Oasis32 programs are cross-compiled on a host computer using any standard bare-metal 32-bit RISC-V GNU toolchain (`riscv32-unknown-elf-gcc`, `objcopy`, `objdump`, or an equivalent `riscv32-*-elf-` prefix). Assembly source files should use the uppercase `.S` extension so `gcc` runs the C preprocessor before assembling, allowing direct `#include "abi/..."` of the public headers (§2.4).

#### Required Compiler / Assembler Flags

| Flag | Purpose |
|:---|:---|
| `-march=rv32imac_zifencei` | Targets Oasis32's declared standard unprivileged RISC-V ISA (§1.1). |
| `-mabi=ilp32` | Selects the 32-bit integer calling convention (`ILP32`; §1.1, §4.1). |
| `-I<repo>/include` | Adds the public ABI header directory (`abi/memory_map.h`, `bios_abi.h`, `devices.h`, `keycodes.h`, `boot_header.h`). |

#### Required Linker Flags

| Flag | Purpose |
|:---|:---|
| `-nostdlib -nostartfiles -nodefaultlibs` | Produces a pure bare-metal image with zero C runtime or third-party startup code. |
| `-Wl,--build-id=none` | Suppresses ELF build-ID note sections so `.boot_header` and `.text` stay cleanly packed at their exact offsets. |
| `-Wl,-T,<sd_payload.ld>` | Links against the preprocessed `include/ld/sd_payload.ld.S` script (§2.4). |

Because `include/ld/sd_payload.ld.S` imports `abi/memory_map.h` and `abi/boot_header.h`, preprocess it into a `.ld` file with `gcc -E -P -x c` before passing it to the linker.

### 7.2 Building Disk Images (CMake & Manual CLI)

Remember two entry-point rules from §2.4 and §3.3 regardless of build method:
1. Place `_start` in `.section .text.entry, "ax"` with `.global _start` so it lands at `USER_RAM_BASE` (`0x2000_0000`) and populates `entry_addr`.
2. Zero `[__bss_start, __bss_end)` at the beginning of `_start` if your program uses `.bss` storage.

#### Option A: Project CMake Helper (`oasis32_add_disk_executable`)

For programs developed inside the Oasis32 repository (under `disks/`), `cmake/oasis32.cmake` provides a single-call helper:

```cmake
oasis32_add_disk_executable(my_app
    my_app.S
)
```

This helper automatically:
* Links strictly against the `oasis32_abi` interface target (`include/` only).
* Preprocesses `include/ld/sd_payload.ld.S` with header dependency tracking.
* Compiles and links with the exact flags in §7.1, emitting `my_app.elf`, `my_app.map`, and `my_app.dis`.
* Flattens the ELF via `objcopy -Obinary` into `my_app.oa32` and runs `cmake/patch_oa32_crc.py` to compute and stamp the IEEE 802.3 CRC-32 into header offset `0x10` (§3.1).
* Creates a convenience `send_my_app` target to stream `my_app.oa32` over the serial port (§7.3).

#### Option B: Standalone Manual CLI Workflow

To build a bootable `.oa32` disk image outside CMake (replace `riscv32-unknown-elf-` with your toolchain prefix if different):

```sh
# 1. Preprocess the shared linker script
riscv32-unknown-elf-gcc -E -P -x c -Iinclude \
    include/ld/sd_payload.ld.S -o my_app.ld

# 2. Assemble and link bare-metal ELF
riscv32-unknown-elf-gcc -march=rv32imac_zifencei -mabi=ilp32 -Iinclude \
    -nostdlib -nostartfiles -nodefaultlibs -Wl,--build-id=none \
    -Wl,-T,my_app.ld -Wl,-Map=my_app.map \
    my_app.S -o my_app.elf

# 3. Flatten to raw binary (32-byte "OA32" header + payload)
riscv32-unknown-elf-objcopy -Obinary my_app.elf my_app.oa32

# 4. Compute and patch the IEEE 802.3 CRC-32 at header offset 0x10
python3 cmake/patch_oa32_crc.py my_app.oa32
```

*(If writing your own CRC-32 patcher, compute standard IEEE 802.3 CRC-32—polynomial `0xEDB8_8320`, init `0xFFFF_FFFF`, final XOR `0xFFFF_FFFF`—over `my_app.oa32[32:]` and write the 32-bit little-endian result at byte offsets `0x10..0x13`.)*

### 7.3 Sending Disk Images Over Serial

Once you have a CRC-stamped `.oa32` file, select **Boot from serial** (RAM-only test) or **Write disk from serial** (write to SD card) from the Oasis32 boot menu (§3.2). When prompted, transmit the raw binary file over the serial port at **115,200 baud, 8N1, no flow control**.

#### Option A: Built-In Python Sender (`cmake/send_oa32.py`)

If `pyserial` is installed (`python3 -m pip install pyserial`), you can stream images directly from CMake or the command line:

```sh
# Via CMake convenience target (builds + sends)
cmake --build build --target send_my_app

# Or directly via the script (auto-detects port, or pass --port / OASIS32_PORT)
python3 cmake/send_oa32.py build/disks/my_app/my_app.oa32 --port COM3
```

#### Option B: Terminal Emulators & OS CLI

* **Windows (Tera Term / RealTerm):** Open the Oasis32 serial port at `115200` baud, `8` data bits, `None` parity, `1` stop bit, and **Flow control: None**. Choose **File → Send file...**, enable **Binary**, and select your `.oa32` file.
* **macOS / Linux:** Put the serial device into raw 115,200 8N1 mode and stream the file directly:
  ```sh
  stty -f /dev/cu.usbserial-XXXX 115200 cs8 -cstopb -parenb -ixon -ixoff -crtscts raw
  cat my_app.oa32 > /dev/cu.usbserial-XXXX
  ```
  *(On Linux, use `stty -F /dev/ttyUSB0 ...` instead of `-f`.)*

#### Troubleshooting Serial Transfers

* **Disable all flow control (especially XON/XOFF):** Raw binary `.oa32` images freely contain `0x11` (XON) and `0x13` (XOFF) bytes; software flow control will stall or corrupt the transfer.
* **Use raw binary mode only:** Do not use XMODEM/YMODEM wrappers, and ensure `LF` → `CRLF` newline translation is disabled.
* **Port contention:** Close any open serial terminal before running `send_oa32.py` or `send_<target>`.
* **Cancel vs. timeout:** Pressing **ESC** before byte 0 is transmitted cancels cleanly back to the boot menu; interrupting a transfer mid-image triggers an idle timeout halt (§3.2).

---

## Appendices

### Appendix A: Keyboard Keycodes & Modifier Reference

All keycode constants below are defined in `include/abi/keycodes.h`, and all modifier constants (`KEY_MOD_*`) are defined in `include/abi/devices.h`.

The **Unshifted** and **Shifted** columns list the exact printable ASCII byte (`0x20`–`0x7E`) returned by `BIOS_KEYBOARD_KEYCODE_TO_ASCII` (`0x34`; §6.4.2). A dash (`—`) indicates that the service returns `0` (non-printable). Only `KEY_MOD_LSHIFT | KEY_MOD_RSHIFT` affect translation (CapsLock and NumLock are not tracked by the BIOS, and numeric keypad keys return the same character regardless of Shift).

#### Modifier Bitmask (`include/abi/devices.h`)

| Bit | Mask | Constant | Key |
|:---:|:---:|:---|:---|
| `0` | `0x01` | `KEY_MOD_LCTRL` | Left Control |
| `1` | `0x02` | `KEY_MOD_LSHIFT` | Left Shift |
| `2` | `0x04` | `KEY_MOD_LALT` | Left Alt |
| `3` | `0x08` | `KEY_MOD_LGUI` | Left GUI / Super |
| `4` | `0x10` | `KEY_MOD_RCTRL` | Right Control |
| `5` | `0x20` | `KEY_MOD_RSHIFT` | Right Shift |
| `6` | `0x40` | `KEY_MOD_RALT` | Right Alt |
| `7` | `0x80` | `KEY_MOD_RGUI` | Right GUI / Super |

#### Letters (`0x04`–`0x1D`) & Top-Row Digits (`0x1E`–`0x27`)

| Code | Constant | Unshifted | Shifted | | Code | Constant | Unshifted | Shifted |
|:---:|:---|:---:|:---:|:---|:---:|:---|:---:|:---:|
| `0x00` | `KEY_NONE` | — | — | | `0x14` | `KEY_Q` | `q` | `Q` |
| `0x04` | `KEY_A` | `a` | `A` | | `0x15` | `KEY_R` | `r` | `R` |
| `0x05` | `KEY_B` | `b` | `B` | | `0x16` | `KEY_S` | `s` | `S` |
| `0x06` | `KEY_C` | `c` | `C` | | `0x17` | `KEY_T` | `t` | `T` |
| `0x07` | `KEY_D` | `d` | `D` | | `0x18` | `KEY_U` | `u` | `U` |
| `0x08` | `KEY_E` | `e` | `E` | | `0x19` | `KEY_V` | `v` | `V` |
| `0x09` | `KEY_F` | `f` | `F` | | `0x1A` | `KEY_W` | `w` | `W` |
| `0x0A` | `KEY_G` | `g` | `G` | | `0x1B` | `KEY_X` | `x` | `X` |
| `0x0B` | `KEY_H` | `h` | `H` | | `0x1C` | `KEY_Y` | `y` | `Y` |
| `0x0C` | `KEY_I` | `i` | `I` | | `0x1D` | `KEY_Z` | `z` | `Z` |
| `0x0D` | `KEY_J` | `j` | `J` | | `0x1E` | `KEY_1` | `1` | `!` |
| `0x0E` | `KEY_K` | `k` | `K` | | `0x1F` | `KEY_2` | `2` | `@` |
| `0x0F` | `KEY_L` | `l` | `L` | | `0x20` | `KEY_3` | `3` | `#` |
| `0x10` | `KEY_M` | `m` | `M` | | `0x21` | `KEY_4` | `4` | `$` |
| `0x11` | `KEY_N` | `n` | `N` | | `0x22` | `KEY_5` | `5` | `%` |
| `0x12` | `KEY_O` | `o` | `O` | | `0x23` | `KEY_6` | `6` | `^` |
| `0x13` | `KEY_P` | `p` | `P` | | `0x24` | `KEY_7` | `7` | `&` |
| | | | | | `0x25` | `KEY_8` | `8` | `*` |
| | | | | | `0x26` | `KEY_9` | `9` | `(` |
| | | | | | `0x27` | `KEY_0` | `0` | `)` |

#### Control, Whitespace & Punctuation (`0x28`–`0x39`)

| Code | Constant | Unshifted | Shifted | | Code | Constant | Unshifted | Shifted |
|:---:|:---|:---:|:---:|:---|:---:|:---|:---:|:---:|
| `0x28` | `KEY_ENTER` | — | — | | `0x31` | `KEY_BACKSLASH` | `\` | `\|` |
| `0x29` | `KEY_ESC` | — | — | | `0x32` | `KEY_NONUS_HASH` | `#` | `~` |
| `0x2A` | `KEY_BACKSPACE` | — | — | | `0x33` | `KEY_SEMICOLON` | `;` | `:` |
| `0x2B` | `KEY_TAB` | — | — | | `0x34` | `KEY_APOSTROPHE` | `'` | `"` |
| `0x2C` | `KEY_SPACE` | `' '` (`0x20`) | `' '` (`0x20`) | | `0x35` | `KEY_GRAVE` | `` ` `` | `~` |
| `0x2D` | `KEY_MINUS` | `-` | `_` | | `0x36` | `KEY_COMMA` | `,` | `<` |
| `0x2E` | `KEY_EQUAL` | `=` | `+` | | `0x37` | `KEY_DOT` | `.` | `>` |
| `0x2F` | `KEY_LBRACKET` | `[` | `{` | | `0x38` | `KEY_SLASH` | `/` | `?` |
| `0x30` | `KEY_RBRACKET` | `]` | `}` | | `0x39` | `KEY_CAPSLOCK` | — | — |

#### Function (`0x3A`–`0x45`), Navigation (`0x46`–`0x53`) & Modifier (`0xE0`–`0xE7`) Keys

All keys in this table return `0` from `BIOS_KEYBOARD_KEYCODE_TO_ASCII`:

| Code | Constant | | Code | Constant | | Code | Constant |
|:---:|:---|:---|:---:|:---|:---|:---:|:---|
| `0x3A` | `KEY_F1` | | `0x46` | `KEY_PRINTSCREEN` | | `0x52` | `KEY_UP` |
| `0x3B` | `KEY_F2` | | `0x47` | `KEY_SCROLLLOCK` | | `0x53` | `KEY_NUMLOCK` |
| `0x3C` | `KEY_F3` | | `0x48` | `KEY_PAUSE` | | `0xE0` | `KEY_LCTRL` |
| `0x3D` | `KEY_F4` | | `0x49` | `KEY_INSERT` | | `0xE1` | `KEY_LSHIFT` |
| `0x3E` | `KEY_F5` | | `0x4A` | `KEY_HOME` | | `0xE2` | `KEY_LALT` |
| `0x3F` | `KEY_F6` | | `0x4B` | `KEY_PAGEUP` | | `0xE3` | `KEY_LGUI` |
| `0x40` | `KEY_F7` | | `0x4C` | `KEY_DELETE` | | `0xE4` | `KEY_RCTRL` |
| `0x41` | `KEY_F8` | | `0x4D` | `KEY_END` | | `0xE5` | `KEY_RSHIFT` |
| `0x42` | `KEY_F9` | | `0x4E` | `KEY_PAGEDOWN` | | `0xE6` | `KEY_RALT` |
| `0x43` | `KEY_F10` | | `0x4F` | `KEY_RIGHT` | | `0xE7` | `KEY_RGUI` |
| `0x44` | `KEY_F11` | | `0x50` | `KEY_LEFT` | | | |
| `0x45` | `KEY_F12` | | `0x51` | `KEY_DOWN` | | | |

#### Numeric Keypad (`0x54`–`0x63`)

| Code | Constant | ASCII | | Code | Constant | ASCII |
|:---:|:---|:---:|:---|:---:|:---|:---:|
| `0x54` | `KEY_KP_DIVIDE` | `/` | | `0x5C` | `KEY_KP_4` | `4` |
| `0x55` | `KEY_KP_MULTIPLY` | `*` | | `0x5D` | `KEY_KP_5` | `5` |
| `0x56` | `KEY_KP_MINUS` | `-` | | `0x5E` | `KEY_KP_6` | `6` |
| `0x57` | `KEY_KP_PLUS` | `+` | | `0x5F` | `KEY_KP_7` | `7` |
| `0x58` | `KEY_KP_ENTER` | — | | `0x60` | `KEY_KP_8` | `8` |
| `0x59` | `KEY_KP_1` | `1` | | `0x61` | `KEY_KP_9` | `9` |
| `0x5A` | `KEY_KP_2` | `2` | | `0x62` | `KEY_KP_0` | `0` |
| `0x5B` | `KEY_KP_3` | `3` | | `0x63` | `KEY_KP_DOT` | `.` |

### Appendix B: ASCII & Default CP437 Character Set Reference

At boot (and after `BIOS_VIDEO_RESET_FONT`; §6.3), `FONT_RAM` contains the standard **IBM Code Page 437 (CP437)** 8×8 bitmap font.

* **Empty / Transparent Glyphs:** `0x00` (NUL), `0x20` (Space), and `0xFF` (NBSP) are all-zero bitmaps (`0x00` across all 8 rows), so they are completely transparent over `FRAMEBUF` and behind-text sprites (unless inverted by `TEXT_ATTR_REVERSE` or the hardware cursor; §5.3).
* **Control Characters in `BIOS_TEXT_PUTC` / `BIOS_TEXT_PUTS` (§6.9):** Only three codes have special cursor-control behavior—`0x08` (`\b` backspace/left), `0x0A` (`\n` Unix newline), and `0x0D` (`\r` carriage return). All other values (`0x00`–`0xFF`) are written directly to `TEXT_BUF`. To display the CP437 graphic glyphs at `0x08`, `0x0A`, or `0x0D`, write their byte values directly into `TEXT_BUF` (§5.3).

#### 7-Bit ASCII Printable Table (`0x20`–`0x7E`)

| Hex | +0 | +1 | +2 | +3 | +4 | +5 | +6 | +7 | +8 | +9 | +A | +B | +C | +D | +E | +F |
|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| **`0x20`** | `SP` | `!` | `"` | `#` | `$` | `%` | `&` | `'` | `(` | `)` | `*` | `+` | `,` | `-` | `.` | `/` |
| **`0x30`** | `0` | `1` | `2` | `3` | `4` | `5` | `6` | `7` | `8` | `9` | `:` | `;` | `<` | `=` | `>` | `?` |
| **`0x40`** | `@` | `A` | `B` | `C` | `D` | `E` | `F` | `G` | `H` | `I` | `J` | `K` | `L` | `M` | `N` | `O` |
| **`0x50`** | `P` | `Q` | `R` | `S` | `T` | `U` | `V` | `W` | `X` | `Y` | `Z` | `[` | `\` | `]` | `^` | `_` |
| **`0x60`** | `` ` `` | `a` | `b` | `c` | `d` | `e` | `f` | `g` | `h` | `i` | `j` | `k` | `l` | `m` | `n` | `o` |
| **`0x70`** | `p` | `q` | `r` | `s` | `t` | `u` | `v` | `w` | `x` | `y` | `z` | `{` | `\|` | `}` | `~` | *(⌂)* |

#### Low (`0x00`–`0x1F`) & High (`0x80`–`0xFF`) CP437 Glyph Groups

| Code Range | Group & Notable Glyphs |
|:---:|:---|
| `0x00` | Empty / transparent (`0x00` all-zero bitmap). |
| `0x01`–`0x1F` | CP437 symbols (smileys `0x01`–`0x02`, card suits `0x03`–`0x06`, bullets, musical notes `0x0D`–`0x0E`, arrows `0x18`–`0x1B`, triangles `0x10`–`0x11`/`0x1E`–`0x1F`). Note: `0x08` (`\b`), `0x0A` (`\n`), and `0x0D` (`\r`) act as control chars in `BIOS_TEXT_PUTC`. |
| `0x7F` | House / DEL glyph (`⌂`). |
| `0x80`–`0xAF` | Accented Latin characters, currency (`¢` `0x9B`, `£` `0x9C`, `¥` `0x9D`), fractions (`½` `0xAB`, `¼` `0xAC`), and guillemets (`«` `0xAE`, `»` `0xAF`). |
| `0xB0`–`0xDF` | **Block shading & Box Drawing:** light/medium/dark shade (`0xB0` `░`, `0xB1` `▒`, `0xB2` `▓`), full/half blocks (`0xDB` `█`, `0xDC` `▄`, `0xDD` `▌`, `0xDE` `▐`, `0xDF` `▀`), single-line box (`0xB3` `│`, `0xC4` `─`, `0xDA` `┌`, `0xBF` `┐`, `0xC0` `└`, `0xD9` `┘`), double-line box (`0xBA` `║`, `0xCD` `═`, `0xC9` `╔`, `0xBB` `╗`, `0xC8` `╚`, `0xBC` `╝`), plus T-junctions and intersections. |
| `0xE0`–`0xFE` | Greek letters and math/UI symbols (`α` `0xE0`, `β` `0xE1`, `π` `0xE3`, `Σ` `0xE4`, `µ` `0xE6`, `±` `0xF1`, `≥` `0xF2`, `≤` `0xF3`, `÷` `0xF6`, `°` `0xF8`, `·` `0xFA`, `√` `0xFB`, `²` `0xFD`, `■` `0xFE`). |
| `0xFF` | Non-breaking space (all-zero blank bitmap). |

---

### Appendix C: BIOS `ecall` Quick Reference Card

All 45 Resident BIOS services defined in ABI `0.1.0` (`include/abi/bios_abi.h`). Any unassigned ID in `0x00`–`0xFF` (or `>= 0x0100` with no OS handler registered) returns `ERR_UNSUPPORTED` (`-1`). **NB** = Non-Blocking, **B** = Blocking.

| `a7` | Service Constant | Inputs | Outputs | Mode | Possible Errors |
|:---:|:---|:---|:---|:---:|:---|
| `0x00` | `BIOS_SYS_VERSION` | — | `a0` = `(maj<<16)\|(min<<8)\|pat` | NB | — |
| `0x01` | `BIOS_SYS_REBOOT` | — | *(does not return)* | — | — |
| `0x02` | `BIOS_SYS_SET_OS_ECALL_HANDLER` | `a0` = `fn_ptr` (or `0`) | `a0` = `ERR_OK` | NB | `ERR_INVALID_ARG` |
| `0x10` | `BIOS_SERIAL_READ` | — | `a0` = byte (`0..255`) | B | — |
| `0x11` | `BIOS_SERIAL_TRY_READ` | — | `a0` = byte (`0..255`) | NB | `ERR_EMPTY` |
| `0x12` | `BIOS_SERIAL_WRITE` | `a0` = byte | `a0` = `ERR_OK` | B | — |
| `0x13` | `BIOS_SERIAL_TRY_WRITE` | `a0` = byte | `a0` = `ERR_OK` | NB | `ERR_BUSY` |
| `0x20` | `BIOS_VIDEO_FRAME_COUNT` | — | `a0` = `uint32_t` frames | NB | *(infallible unsigned)* |
| `0x21` | `BIOS_VIDEO_WAIT_VSYNC` | — | `a0` = `uint32_t` frames | B | *(infallible unsigned)* |
| `0x22` | `BIOS_VIDEO_RESET_FONT` | — | `a0` = `ERR_OK` | NB | — |
| `0x30` | `BIOS_KEYBOARD_READ` | — | `a0` = `key_event` | B | — |
| `0x31` | `BIOS_KEYBOARD_TRY_READ` | — | `a0` = `key_event` | NB | `ERR_EMPTY` |
| `0x32` | `BIOS_KEYBOARD_FLUSH` | — | `a0` = `ERR_OK` | NB | — |
| `0x33` | `BIOS_KEYBOARD_STATE` | `a0` = `dst_ptr` (8 B) | `a0` = `count` (`0..6`), `a1` = `mods` | NB | `ERR_INVALID_ARG` |
| `0x34` | `BIOS_KEYBOARD_KEYCODE_TO_ASCII` | `a0` = `keycode`, `a1` = `mods` | `a0` = ASCII (`0x20..0x7E`) or `0` | NB | — |
| `0x35` | `BIOS_KEYBOARD_SET_REPEAT` | `a0` = `delay_ms`, `a1` = `rate_ms` | `a0` = `ERR_OK` | NB | `ERR_INVALID_ARG` |
| `0x36` | `BIOS_KEYBOARD_GET_REPEAT` | — | `a0` = `delay_ms`, `a1` = `rate_ms` | NB | — |
| `0x38` | `BIOS_MOUSE_POS_READ` | — | `a0`=`0`, `a1`=`x`, `a2`=`y`, `a3`=`dx`, `a4`=`dy`, `a5`=`dw` | B | — |
| `0x39` | `BIOS_MOUSE_POS_TRY_READ` | — | same as `0x38` | NB | `ERR_EMPTY` |
| `0x3A` | `BIOS_MOUSE_POS_FLUSH` | — | `a0` = `ERR_OK` | NB | — |
| `0x3B` | `BIOS_MOUSE_BUTTON_READ` | — | `a0` = `btn_event`, `a1` = `x`, `a2` = `y` | B | — |
| `0x3C` | `BIOS_MOUSE_BUTTON_TRY_READ` | — | same as `0x3B` | NB | `ERR_EMPTY` |
| `0x3D` | `BIOS_MOUSE_BUTTON_FLUSH` | — | `a0` = `ERR_OK` | NB | — |
| `0x3E` | `BIOS_MOUSE_STATE` | — | `a0` = `buttons`, `a1` = `x`, `a2` = `y` | NB | — |
| `0x3F` | `BIOS_MOUSE_SET_POS` | `a0` = `x`, `a1` = `y` | `a0` = `ERR_OK` | NB | `ERR_INVALID_ARG` |
| `0x40` | `BIOS_SD_STATUS` | — | `a0` = `SD_STATUS_*` mask | NB | — |
| `0x41` | `BIOS_SD_INIT` | — | `a0` = `ERR_OK` | B | `ERR_NO_DEVICE`, `ERR_IO` |
| `0x42` | `BIOS_SD_READ` | `a0` = `lba`, `a1` = `buf_ptr` | `a0` = `ERR_OK` | B | `ERR_NO_DEVICE`, `ERR_INVALID_ARG`, `ERR_IO` |
| `0x43` | `BIOS_SD_WRITE` | `a0` = `lba`, `a1` = `buf_ptr` | `a0` = `ERR_OK` | B | `ERR_NO_DEVICE`, `ERR_INVALID_ARG`, `ERR_IO` |
| `0x44` | `BIOS_SD_CAPACITY` | — | `a0` = `ERR_OK`, `a1` = `sectors` | NB | `ERR_NO_DEVICE` |
| `0x45` | `BIOS_SD_NARROW` | `a0` = `off_lba`, `a1` = `count` | `a0` = `ERR_OK` | NB | `ERR_NO_DEVICE`, `ERR_INVALID_ARG` |
| `0x50` | `BIOS_TIME_US` | — | `a0` = `us_lo`, `a1` = `us_hi` | NB | *(infallible unsigned)* |
| `0x60` | `BIOS_AUDIO_TONE` | `a0` = `freq_hz` (`0`, `16..20000`) | `a0` = `ERR_OK` | NB | `ERR_INVALID_ARG` |
| `0x70` | `BIOS_LED_WRITE` | `a0` = `idx` (`0..2`), `a1` = `state` | `a0` = `ERR_OK` | NB | `ERR_INVALID_ARG` |
| `0x71` | `BIOS_LED_READ` | `a0` = `idx` (`0..2`) | `a0` = `0` or `1` | NB | `ERR_INVALID_ARG` |
| `0x80` | `BIOS_TEXT_CLEAR` | — | `a0` = `ERR_OK` | NB | — |
| `0x81` | `BIOS_TEXT_PUTC` | `a0` = `ch` | `a0` = `ERR_OK` | NB | — |
| `0x82` | `BIOS_TEXT_PUTS` | `a0` = `cstr_ptr` | `a0` = `ERR_OK` | NB | `ERR_INVALID_ARG` |
| `0x83` | `BIOS_TEXT_SET_CURSOR_POS` | `a0` = `col`, `a1` = `row` | `a0` = `ERR_OK` | NB | `ERR_INVALID_ARG` |
| `0x84` | `BIOS_TEXT_GET_CURSOR_POS` | — | `a0` = `col`, `a1` = `row` | NB | — |
| `0x85` | `BIOS_TEXT_SET_CURSOR_STATE` | `a0` = `vis`, `a1` = `frames` | `a0` = `ERR_OK` | NB | `ERR_INVALID_ARG` |
| `0x86` | `BIOS_TEXT_SCROLL_UP` | `a0` = `lines` | `a0` = `ERR_OK` | NB | — |
| `0x87` | `BIOS_TEXT_SCROLL_DOWN` | `a0` = `lines` | `a0` = `ERR_OK` | NB | — |
| `0x88` | `BIOS_TEXT_SET_ATTR` | `a0` = `attr` (`0` or `1`) | `a0` = `ERR_OK` | NB | `ERR_INVALID_ARG` |
| `0x89` | `BIOS_TEXT_GET_ATTR` | — | `a0` = `attr` (`0` or `1`) | NB | — |

---

### Appendix D: Public ABI Header (`include/abi/*.h`) Symbol Index

All public headers live under `include/abi/` and contain pure `#define` integer expressions safe for both `.S` assembly and `.ld.S` linker scripts.

* **`abi/memory_map.h`** — SRAM & Public Video RAM boundaries (§2.1–§2.3):
  * `USER_RAM_BASE`, `USER_RAM_SIZE`, `USER_RAM_END`, `USER_STACK_TOP`
  * `VIDEO_RAM_BASE`, `VIDEO_RAM_SIZE`, `VIDEO_RAM_END`
  * `VIDEO_FRAMEBUF_BASE`, `VIDEO_FRAMEBUF_SIZE`, `VIDEO_FRAMEBUF_END`
  * `VIDEO_FONT_RAM_BASE`, `VIDEO_FONT_RAM_SIZE`, `VIDEO_FONT_RAM_END`
  * `VIDEO_TEXT_BUF_BASE`, `VIDEO_TEXT_BUF_SIZE`, `VIDEO_TEXT_BUF_END`
  * `VIDEO_TEXT_ATTR_BASE`, `VIDEO_TEXT_ATTR_SIZE`, `VIDEO_TEXT_ATTR_END`
  * `VIDEO_CTRL_BASE`, `VIDEO_CTRL_SIZE`, `VIDEO_CTRL_END`
  * `VIDEO_SPRITE_OAM_BASE`, `VIDEO_SPRITE_OAM_SIZE`, `VIDEO_SPRITE_OAM_END`
  * `VIDEO_SPRITE_PAT_BASE`, `VIDEO_SPRITE_PAT_SIZE`, `VIDEO_SPRITE_PAT_END`
* **`abi/boot_header.h`** — `"OA32"` 32-byte Boot Image Header layout (§3.1):
  * `BOOT_HEADER_MAGIC`, `BOOT_HEADER_SIZE`, `BOOT_HEADER_LBA0_PAYLOAD_MAX`
  * `BOOT_HEADER_OFF_MAGIC`, `BOOT_HEADER_OFF_LOAD_ADDR`, `BOOT_HEADER_OFF_ENTRY_ADDR`, `BOOT_HEADER_OFF_PAYLOAD_SZ`, `BOOT_HEADER_OFF_CRC32`, `BOOT_HEADER_OFF_RESERVED`, `BOOT_HEADER_OFF_PAYLOAD`
* **`abi/bios_abi.h`** — Service partitions, error codes & `ecall` IDs (§4, §6, Appendix C):
  * Partitions: `BIOS_SVC_MIN`, `BIOS_SVC_MAX`, `OS_SVC_BASE`
  * Errors: `ERR_OK`, `ERR_UNSUPPORTED`, `ERR_INVALID_ARG`, `ERR_EMPTY`, `ERR_BUSY`, `ERR_IO`, `ERR_NO_DEVICE`
  * Blocks: `BIOS_BLK_SYS`, `BIOS_BLK_SERIAL`, `BIOS_BLK_VIDEO`, `BIOS_BLK_INPUT`, `BIOS_BLK_SD`, `BIOS_BLK_TIME`, `BIOS_BLK_AUDIO`, `BIOS_BLK_LED`, `BIOS_BLK_TEXT`
  * Service IDs: all 45 `BIOS_*` constants listed in Appendix C
* **`abi/devices.h`** — Device geometry, attributes, sprites, SD, audio, LED & HID event constants (§5, §6):
  * Video & Text: `VIDEO_WIDTH`, `VIDEO_HEIGHT`, `VIDEO_STRIDE_BYTES`, `VIDEO_STRIDE_WORDS`, `VIDEO_REFRESH_HZ`, `VIDEO_TEXT_COLS`, `VIDEO_TEXT_ROWS`, `VIDEO_FONT_GLYPHS`, `VIDEO_FONT_GLYPH_HEIGHT`, `TEXT_ATTR_NORMAL`, `TEXT_ATTR_REVERSE`, `VIDEO_CTRL_FLAGS_OFF`, `VIDEO_CTRL_LATCH_OAM_BIT`, `VIDEO_CTRL_DISABLE_BITMAP_BIT`, `VIDEO_CTRL_DISABLE_SPRITES_BEHIND_BIT`, `VIDEO_CTRL_DISABLE_TEXT_BIT`, `VIDEO_CTRL_DISABLE_SPRITES_FRONT_BIT`
  * Sprites: `SPRITE_OAM_COUNT`, `SPRITE_OAM_STRIDE`, `SPRITE_OAM_OFF_X`, `SPRITE_OAM_OFF_Y`, `SPRITE_OAM_OFF_PAT`, `SPRITE_OAM_OFF_FLAGS`, `SPRITE_FLAG_ENABLE`, `SPRITE_FLAG_HFLIP`, `SPRITE_FLAG_VFLIP`, `SPRITE_FLAG_BEHIND_TEXT`, `SPRITE_BLEND_SHIFT`, `SPRITE_BLEND_MASK`, `SPRITE_BLEND_OPAQUE`, `SPRITE_BLEND_OR`, `SPRITE_BLEND_XOR`, `SPRITE_PAT_COUNT`, `SPRITE_PAT_STRIDE`, `SPRITE_PAT_PIXEL_OFF`, `SPRITE_PAT_MASK_OFF`, `SPRITE_WIDTH`, `SPRITE_HEIGHT`
  * SD Card: `SD_SECTOR_SIZE`, `SD_STATUS_PRESENT`, `SD_STATUS_READY`, `SD_STATUS_SDHC`
  * Audio & LEDs: `AUDIO_FREQ_OFF`, `AUDIO_FREQ_MIN`, `AUDIO_FREQ_MAX`, `LED_RED`, `LED_GREEN`, `LED_BLUE`, `LED_COUNT`, `LED_BIT_RED`, `LED_BIT_GREEN`, `LED_BIT_BLUE`
  * Keyboard & Mouse Events: `KEY_MOD_LCTRL`..`KEY_MOD_RGUI`, `KEY_EVENT_CODE_MASK`, `KEY_EVENT_MOD_SHIFT`, `KEY_EVENT_MOD_MASK`, `KEY_EVENT_DOWN_BIT`, `KEY_EVENT_REPEAT_BIT`, `KEY_STATE_MAX_KEYS`, `KEY_STATE_BUF_SIZE`, `MOUSE_BTN_LEFT`, `MOUSE_BTN_RIGHT`, `MOUSE_BTN_MIDDLE`, `MOUSE_BTN_SIDE1`, `MOUSE_BTN_SIDE2`, `MOUSE_EVENT_BTN_MASK`, `MOUSE_EVENT_STATE_SHIFT`, `MOUSE_EVENT_STATE_MASK`, `MOUSE_EVENT_DOWN_BIT`
* **`abi/keycodes.h`** — All `KEY_*` constants (Appendix A).
* **`include/ld/sd_payload.ld.S`** — Exported linker symbols (§2.4): `__payload_start`, `__payload_end`, `__payload_size`, `__bss_start`, `__bss_end`, `__stack_top`.
