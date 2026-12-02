# OasisDOS Architecture & Design Specification (Draft)

**Single-Tasking / Cooperative Resident Operating System for Oasis32**

`OasisDOS` is the resident operating system and disk shell for Oasis32, layered directly on top of the Oasis32 BIOS ABI (`docs/ProgrammersReference.md`) and the `OAFLAT` filesystem (`docs/OasisFlatFS.md`).

> [!NOTE]
> **Status:** Early architecture draft. Exact binary headers, syscall numbers, and memory boundaries below are provisional until frozen for v0.1.

---

## 1. Design Philosophy

`OasisDOS` is designed as a clean, transparent, 1980s-style single-user microcomputer OS (in the spirit of CP/M, MS-DOS, and Project Oberon) built for top-to-bottom comprehension and self-hosted development (editing, assembling, compiling, and testing directly on Oasis32):

* **No MMU, No Preemption:** `OasisDOS` runs single-threaded in Oasis32's flat 456 KB User SRAM, using BIOS-buffered polling for interactive I/O.
* **Resides in `LBA 0..2047`:** Distributed as a standard bootable `"OA32"` image (`oasis32_dos.oa32`) installed into the reserved boot region of an `OAFLAT`-formatted SD card. Upgrading `OasisDOS` via the BIOS serial writer overwrites only `LBA 0..N` (`N < 2048`) and preserves all user files in `LBA 2048+`.
* **Unsandboxed Volume Access:** Programs launched under `OasisDOS` have full access to the SD card and follow standard `OAFLAT` volume conventions (reading and writing named files rather than raw hardcoded LBAs).
* **Multiple Executable Policies:** Supports both bare-metal take-over images (`"OA32"`) and resident-OS-hosted returning executables (`"OADX"`), with a clean path to relocatable executables later.

---

## 2. User SRAM Memory Map

`OasisDOS` reserves a fixed window at the **bottom** of User SRAM (`USER_RAM_BASE = 0x2000_0000`) for its resident code, data, directory cache, and private OS stack. OS-governed programs (`"OADX"`) load immediately above that window and keep the standard downward-growing user stack at `USER_STACK_TOP` (`0x2007_2000`).

```text
0x2007_2000  ── USER_STACK_TOP (= VIDEO_RAM_BASE) ─────────────────────
             │  User Program Stack (grows ↓)                           │
             │                                                         │
             │           (Free RAM / User Heap ↑)                      │
             │                                                         │
             │  Loaded "OADX" Program (.text, .rodata, .data, .bss)    │
0x2001_0000  ── OADX_RAM_BASE (provisional: 64 KB OS reservation) ─────
             │  OasisDOS Resident Region (64 KB, 0x2000_0000–0x2000_FFFF)
             │    • OasisDOS code, rodata, data, bss                   │
             │    • Cached OAFLAT directory / sector buffers           │
             │    • OasisDOS private stack                             │
0x2000_0000  ── USER_RAM_BASE ─────────────────────────────────────────
```

| Region | Address Range (Incl.) | Size | Owner |
| :--- | :--- | ---: | :--- |
| **OasisDOS Resident RAM** | `0x2000_0000`–`0x2000_FFFF` *(provisional)* | `64 KB` | `OasisDOS` kernel, shell, buffers, OS stack |
| **Transient Program Area (`OADX`)** | `0x2001_0000`–`0x2007_1FFF` *(provisional)* | `392 KB` | Loaded `"OADX"` executable, heap, and user stack |
| **Public Video RAM** | `0x2007_2000`–`0x2007_FFFF` | `56 KB` | Shared display memory (usable by active program; also VRAM trampoline space for `"OA32"` launch) |

> [!TIP]
> **Sizing Note:** A `64 KB` reservation (`OADX_RAM_BASE = 0x2001_0000`) leaves `392 KB` for user programs, though `OasisDOS` should be mindful of RAM usage if it caches the full 32 KB `OAFLAT` directory table in memory. If `OasisDOS` grows larger (e.g., rich UI assets or resident filesystem drivers), bumping the reservation to `96 KB` (`0x2001_8000`) or `128 KB` (`0x2002_0000`) before freezing v0.1 is trivial.

---

## 3. Executable Formats & Launch Policies

`OasisDOS` uses the `OAFLAT` directory entry's `OAFLAT_FLAG_EXEC` flag together with its `file_type` FourCC (verified against the file's in-file magic header) to select how to launch an executable:

| `file_type` FourCC | Policy | Memory Access | Exit Behavior |
| :---: | :--- | :--- | :--- |
| **`"OA32"`** (`0x3233_414F`) | **Trampoline & Vacate** (bare-metal take-over) | Full `456 KB` User SRAM (`0x2000_0000`–`0x2007_1FFF`) | Never returns; must reboot (`BIOS_SYS_REBOOT` or Reset). |
| **`"OADX"`** (`0x5844_414F`) | **Resident Launch** (OS-hosted executable) | Transient Program Area (`OADX_RAM_BASE`–`0x2007_1FFF`); must not overwrite `OasisDOS` | Returns cleanly to `OasisDOS` via `ret` (returning an exit code in `a0`) or a future `OS_EXIT` `ecall`. |
| *(Future)* | **Relocatable / Coexisting** | OS-allocated slab in User SRAM | Cooperative multitasking / `OS_YIELD` / `OS_EXIT`. |

### 3.1 Launching `"OA32"` (Trampoline & Vacate)

1. Validate the 32-byte `"OA32"` header against User SRAM bounds and the file's `size_bytes`.
2. Copy a position-independent loader trampoline into `VIDEO_SPRITE_PAT_BASE` (`0x2007_E440`), load and CRC-32-verify the payload into User SRAM (overwriting `OasisDOS`), perform a clean peripheral handoff (`ProgrammersReference.md §3.3`), execute `fence.i`, set `sp = USER_STACK_TOP`, and jump to `entry_addr`.

### 3.2 Launching `"OADX"` (Resident-OS Executable)

1. Validate the `"OADX"` header (format TBD: magic `"OADX"`, load address `>= OADX_RAM_BASE`, entry address, payload size, `.bss` size, CRC-32, flags).
2. Load the payload into `[load_addr, load_addr + payload_size)` (strictly above `OADX_RAM_BASE`), zero its `.bss` (or delegate to `_start`), and execute `fence.i`.
3. Save `OasisDOS`'s own callee-saved registers and OS stack pointer (`sp`), switch `sp = USER_STACK_TOP`, and `jalr` (call) the program's `entry_addr`.
4. When the program executes `ret`, `OasisDOS` restores its own stack and callee-saved state, inspects the return code in `a0`, and resumes the `OasisDOS` shell—no reset required.

---

## 4. Startup, Auto-Boot & Recovery

On power-on or reset (booted by the BIOS from `LBA 0`):

1. `OasisDOS` initializes the SD card (if needed) and reads the `OAFLAT` superblock at `LBA 2048`.
   * If no valid `"OAFL"` superblock is present, `OasisDOS` offers to format the disk (writing `LBA 2048` and zeroing the directory table without touching `LBA 0..2047`).
2. **Auto-Boot Check (`boot_entry`):**
   * If `boot_entry != 0xFFFF_FFFF` and refers to a valid active executable, `OasisDOS` waits for a brief OS-defined grace period (e.g., ~500–1000 ms) polling `BIOS_KEYBOARD_TRY_READ` for an override key (such as `ESC`). *(Note: Oasis32 keyboard hardware reports key transitions rather than keys already held at power-on, so tapping the override key during the grace window interrupts auto-boot.)*
   * If not interrupted, `OasisDOS` launches `boot_entry` using its normal `"OA32"` or `"OADX"` launch policy.
3. **Interactive Shell / File Manager:**
   * Lists the ordered `OAFLAT` directory entries (`name`, `file_type`, `size_bytes`, flags).
   * Supports launching executables, receiving files over serial into new or existing `OAFLAT` entries, renaming, deleting, reordering, toggling `boot_entry` ("make selected file bootable"), and formatting/compacting the volume.
4. **Recovery From a Broken Auto-Boot Entry:**
   * If `boot_entry` launches a broken image that cannot be interrupted, reflashing `oasis32_dos.oa32` into `LBA 0..2047` (or booting a recovery utility over serial from the BIOS menu) recovers cleanly without touching any files in `LBA 2048+`.

---

## 5. Planned Artifacts & Roadmap

1. **`docs/OasisFlatFS.md`:** Formal, OS-agnostic specification of the `OAFLAT` on-disk format.
2. **`docs/OasisDos.md` (this document):** `OasisDOS` memory map, `"OADX"` executable format, and future OS `ecall` ABI (`a7 >= 0x0100`).
3. **Public Headers & Library (`include/` / `lib/`):** Pure `#define` constants for `OAFLAT` and `OADX` layouts plus reusable RISC-V helper routines for scanning, reading, creating, updating, and deleting `OAFLAT` files.
4. **`disks/oasis32_dos/`:** The bootable `oasis32_dos.oa32` system image implementing the `OasisDOS` shell, serial file uploader, and `"OA32"` / `"OADX"` loaders.
5. **Host Build Integration (`cmake/`):** Separate CMake helper and linker script for building `"OADX"` executables targeting `OADX_RAM_BASE` alongside the existing `oasis32_add_disk_executable` helper for `"OA32"` images.
6. **Phase 2 — Resident OS `ecall` ABI (`a7 >= 0x0100`):** Register `OasisDOS` via `BIOS_SYS_SET_OS_ECALL_HANDLER` so `"OADX"` programs can call `OS_OPEN`, `OS_READ`, `OS_WRITE`, `OS_EXIT`, etc., without statically linking filesystem code into every binary.
