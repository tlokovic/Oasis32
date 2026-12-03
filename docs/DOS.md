# OasisDOS Architecture & Design Specification (Draft)

**Single-Tasking / Cooperative Resident Operating System for Oasis32**

`OasisDOS` is the resident operating system and disk shell for Oasis32, layered directly on top of the Oasis32 BIOS ABI (`docs/ProgrammersReference.md`) and the `OasisFS` (`OAFS`) filesystem (`docs/Filesystem.md`, library `oasis32_oafs`).

> [!NOTE]
> **Status:** Early architecture draft. Exact binary headers, syscall numbers, memory boundaries, and user interface style (command line, interactive browser, etc.) are provisional until frozen for v0.1.

---

## 1. Design Philosophy

`OasisDOS` is designed as a clean, transparent, 1980s-style single-user microcomputer OS (in the spirit of CP/M, MS-DOS, and Project Oberon) built for top-to-bottom comprehension and self-hosted development (editing, assembling, compiling, and testing directly on Oasis32):

* **No MMU, No Preemption:** `OasisDOS` runs single-threaded in Oasis32's flat 456 KB User SRAM, using BIOS-buffered polling for interactive I/O.
* **Resides in `LBA 0..2047`:** Distributed as a standard bootable `"OA32"` image (`oasis32_dos.oa32`) installed into the 1 MiB reserved boot region of an `OasisFS`-formatted SD card. Upgrading `OasisDOS` via the BIOS serial writer overwrites only `LBA 0..N` (`N < 2048`) and preserves all user files in `LBA 2048+`.
* **Unsandboxed Volume Access:** Programs launched under `OasisDOS` have full access to the SD card and follow standard `OasisFS` volume conventions (reading and writing named files and subdirectories rather than raw hardcoded LBAs).
* **Multiple Executable Policies:** Supports both bare-metal take-over images (`"OA32"`) and resident-OS-hosted returning executables (`"OAEX"`, *Oasis Executable*), with a clean path to relocatable executables later.
* **Small Resident Footprint + Transient Built-In Commands:** Keeps only the core kernel, `OasisFS` driver, and essential commands resident in reserved RAM, while optionally smuggling less-frequently-used built-in utilities in the unused tail of the `LBA 0..2047` boot region and loading them transiently on demand.

---

## 2. User SRAM Memory Map

`OasisDOS` reserves a fixed window at the **bottom** of User SRAM (`USER_RAM_BASE = 0x2000_0000`) for its resident code, data, `oafs_disk` context (`1,040` B), and private OS stack. OS-governed programs (`"OAEX"`) load immediately above that window and keep the standard downward-growing user stack at `USER_STACK_TOP` (`0x2007_2000`).

```text
0x2007_2000  ── USER_STACK_TOP (= VIDEO_RAM_BASE) ─────────────────────
             │  User Program Stack (grows ↓)                           │
             │                                                         │
             │           (Free RAM / User Heap ↑)                      │
             │                                                         │
             │  Loaded "OAEX" Program (.text, .rodata, .data, .bss)    │
0x2001_0000  ── OAEX_RAM_BASE (provisional: 64 KB OS reservation) ─────
             │  OasisDOS Resident Region (64 KB, 0x2000_0000–0x2000_FFFF)
             │    • OasisDOS kernel, core shell, `oasis32_oafs`        │
             │    • Resident `oafs_disk` context (1,040 B) & OS state  │
             │    • OasisDOS private stack                             │
0x2000_0000  ── USER_RAM_BASE ─────────────────────────────────────────
```

| Region | Address Range (Incl.) | Size | Owner |
| :--- | :--- | ---: | :--- |
| **OasisDOS Resident RAM** | `0x2000_0000`–`0x2000_FFFF` *(provisional)* | `64 KB` | `OasisDOS` kernel, core commands, `oafs_disk`, OS stack |
| **Transient Program Area (`OAEX`)** | `0x2001_0000`–`0x2007_1FFF` *(provisional)* | `392 KB` | Loaded `"OAEX"` executable (or transient built-in command), heap, and user stack |
| **Public Video RAM** | `0x2007_2000`–`0x2007_FFFF` | `56 KB` | Shared display memory (usable by active program; also VRAM trampoline space for `"OA32"` launch) |

> [!TIP]
> **Sizing Note:** Because `OasisFS` only requires a `1,040`-byte `oafs_disk` context (two 512-byte sector buffers) rather than a large RAM directory table, `OasisDOS`'s resident footprint can stay very compact. A `64 KB` reservation (`OAEX_RAM_BASE = 0x2001_0000`) leaves `392 KB` for user programs—and could even shrink to `32 KB` (`0x2000_8000`) if transient built-in commands keep the resident core small.

---

## 3. Resident vs. Transient ("Smuggled") Built-In Commands

Because `LBA 0..2047` reserves a full **1 MiB** for the boot region while the resident `OasisDOS` kernel occupies only tens of kilobytes, `OasisDOS` can stay feature-rich without bloating its resident RAM reservation:

* **Resident Core Commands:** A small set of fast, always-needed operations (e.g., `cd`, `ls`, basic navigation/launch) live directly inside the resident `OasisDOS` region (`0x2000_0000`–`OAEX_RAM_BASE - 1`).
* **Transient Built-In Commands (Smuggled in `LBA 0..2047`):** Less-frequently-used OS utilities (e.g., `format`, `copy`, `stat`, serial uploader, hex dump, disk checker) can be packaged in the boot region *outside* the BIOS-loaded `"OA32"` payload size—so the BIOS only loads the small resident kernel at boot.
* **On-Demand Execution:** When a transient built-in command is invoked, `OasisDOS` reads it from the boot region into the Transient Program Area (`OAEX_RAM_BASE`, using the same launch path as a regular `"OAEX"` executable), runs it, and discards it on return.
* **Benefits:**
  * Maximizes free RAM for user `"OAEX"` programs that coexist with `OasisDOS`. *(For `"OA32"` launches, the OS vacates User SRAM completely regardless.)*
  * Built-in utilities remain available even on a freshly formatted or empty `OasisFS` volume, without cluttering the user's filesystem, and upgrade atomically with `OasisDOS`.

*(Exact boot-region bundle layout and build packaging details are TBD.)*

---

## 4. Executable Formats & Launch Policies

`OasisDOS` inspects an `OasisFS` directory entry's `file_type` FourCC (verified against the file's in-file magic header; entries with `OAFS_FLAG_DIR` are subdirectories, not executables) to select how to launch an executable:

| `file_type` FourCC | Policy | Memory Access | Exit Behavior |
| :---: | :--- | :--- | :--- |
| **`"OA32"`** (`0x3233_414F`) | **Trampoline & Vacate** (bare-metal take-over) | Full `456 KB` User SRAM (`0x2000_0000`–`0x2007_1FFF`) | Never returns; must reboot (`BIOS_SYS_REBOOT` or Reset). |
| **`"OAEX"`** (`0x5845_414F`) | **Resident Launch** (OS-hosted executable) | Transient Program Area (`OAEX_RAM_BASE`–`0x2007_1FFF`); must not overwrite `OasisDOS` | Returns cleanly to `OasisDOS` via `ret` (returning an exit code in `a0`) or a future `OS_EXIT` `ecall`. |
| *(Future)* | **Relocatable / Coexisting** | OS-allocated slab in User SRAM | Cooperative multitasking / `OS_YIELD` / `OS_EXIT`. |

### 4.1 Launching `"OA32"` (Trampoline & Vacate)

1. Read and validate the 32-byte `"OA32"` header at offset `0` of the file against User SRAM bounds and the file's length (`oafs_file_stat`).
2. Copy a small position-independent loader trampoline into `VIDEO_SPRITE_PAT_BASE` (`0x2007_E440`), passing it the file's `head_lba` and header metadata.
3. The trampoline walks the `OasisFS` block chain (`next_lba`, copying 496-byte payloads via `BIOS_SD_READ`) directly into User SRAM (overwriting `OasisDOS`), verifies the CRC-32, performs a clean peripheral handoff (`ProgrammersReference.md §3.3`), executes `fence.i`, sets `sp = USER_STACK_TOP`, and jumps to `entry_addr`.

### 4.2 Launching `"OAEX"` (Resident-OS Executable)

1. Validate the `"OAEX"` header (format TBD: magic `"OAEX"`, load address `>= OAEX_RAM_BASE`, entry address, payload size, `.bss` size, CRC-32, flags).
2. Read the payload through `oafs_file_read` into `[load_addr, load_addr + payload_size)` (strictly above `OAEX_RAM_BASE`), zero its `.bss` (or delegate to `_start`), and execute `fence.i`.
3. Save `OasisDOS`'s own callee-saved registers and OS stack pointer (`sp`), switch `sp = USER_STACK_TOP`, and `jalr` (call) the program's `entry_addr`.
4. When the program executes `ret`, `OasisDOS` restores its own stack and callee-saved state, inspects the return code in `a0`, and resumes `OasisDOS`—no reset required.

---

## 5. Startup Flow

On power-on or reset (booted by the BIOS from `LBA 0`):

1. `OasisDOS` initializes the SD card (`BIOS_SD_INIT`) and opens the `OasisFS` volume via `oafs_disk_open` (`LBA 2048`).
   * If no valid `"OAFS"` superblock is present (`OAFS_ERR_NOT_OAFS`), `OasisDOS` offers to format the disk via `oafs_disk_format` (an $O(1)$ write of `LBA 2048` and `LBA 2049` that leaves `LBA 0..2047` untouched).
2. `OasisDOS` opens the root directory (`oafs_file_open_root`) and enters its interactive shell / interface *(exact UI style TBD—command line, interactive browser, or hybrid)*.

---

## 6. Artifacts & Roadmap

### Completed Foundations
- [x] **`docs/Filesystem.md`:** `OasisFS` (`OAFS`) v1 on-disk format and library specification.
- [x] **`lib/oafs/` (`oasis32_oafs`):** Reusable RISC-V `OasisFS` static library, hardware-verified by `disks/oafs_test`.

### Upcoming `OasisDOS` Work
- [ ] **Finalize `OasisDOS` UI & `"OAEX"` Binary Format:** Decide on the shell/browser interface, `"OAEX"` header layout, and boot-region packaging for transient built-in commands.
- [ ] **Host Build Integration (`cmake/`):** Add a CMake helper and linker script for building `"OAEX"` executables targeting `OAEX_RAM_BASE` alongside `oasis32_add_disk_executable` (`"OA32"`).
- [ ] **`disks/oasis32_dos/`:** Implement the bootable `oasis32_dos.oa32` system image on top of `oasis32_oafs` with `"OA32"` / `"OAEX"` loaders and transient built-in utilities.
- [ ] **Phase 2 — Resident OS `ecall` ABI (`a7 >= 0x0100`):** Register `OasisDOS` via `BIOS_SYS_SET_OS_ECALL_HANDLER` so `"OAEX"` programs can call `OS_*` filesystem/exit services without statically linking `oasis32_oafs` into every binary.
