# Oasis32 Self-Hosting Roadmap & Architecture Notes

**Vision, Feasibility Analysis, and System-Preparation Notes for On-Machine Development**

This document captures the long-term goal of making Oasis32 self-hosted for simple development—editing, assembling, and compiling programs directly on the machine under `Oasis32 DOS`—along with viability notes, key risks, and lightweight system preparations to keep in mind before detailed design begins.

---

## 1. The Goal & Machine Baseline

The destination is a self-hosted development loop on Oasis32 built around three DOS executables:

1. **Interactive Text Editor**
2. **Whole-Program Multi-Pass RISC-V Assembler**
3. **Medium-Level Language Compiler**

### System Envelope (under `Oasis32 DOS`)

| Resource | Oasis32 Specification | Context |
| :--- | :--- | :--- |
| **CPU** | 126 MHz `RV32IMAC_Zifencei` (32-bit, hw `mul`/`div`) | 15×–100× faster than classic 1980s self-hosted microcomputers. |
| **User RAM (TPA)** | **392 KB** (`0x2001_0000`–`0x2007_1FFF`) | Plenty of working RAM (64 KB–640 KB was the entire machine for CP/M, Atari ST, and early DOS toolchains). |
| **Display & Input** | 80×60 text + reverse attr, hw blink cursor, Sprite 0 mouse, BIOS HID queues | Direct-mapped Video RAM (`TEXT_BUF`, `TEXT_ATTR`); zero polling burden for scanout or HID capture. |
| **Storage (`OAFS` v1)** | Doubly-linked 512 B sectors (496 B payload/block) over 12.60 MHz SPI0 | ~0.5–0.7 ms/sector (~700–950 KB/s sequential). Strictly write-through, 1-sector cache per `oafs_disk`. |

**Overall Feasibility:** Very high. Neither CPU speed nor the 392 KB TPA is a fundamental blocker. The primary architectural constraints to respect across all three tools are **`OAFS`'s sequential, write-through I/O model** and a few **RISC-V-specific encoding/relaxation details**.

---

## 2. Component 1: Interactive Editor

### Target Scope
- Full-screen 80×60 text-mode editor (super-light text-mode Emacs feel).
- Status bar, simple command system, cursor / `Page Up` / `Page Down` navigation, mouse selection, and cut/paste.
- **Non-negotiable constraint:** Must gracefully edit text files **larger than user RAM** by paging file contents in and out of a bounded RAM window (either directly against the target file or via editor-owned cache/spill files on `OAFS`).

### Implementation Notes & Risks
- **RAM Reality Check:** With ~320–340 KB of free TPA after code and stack, most source files written on Oasis32 (~8,000–12,000 lines) will fit entirely in RAM, so paging will only kick in on genuinely large files.
- **Two `OAFS`-Friendly Paging Models (No `malloc` Required):**
  1. **RAM Gap Buffer + Twin Sequential Spill Files** *(classic WordStar / Turbo Editor style)*: Maintain a "before-window" spill file, an in-RAM gap buffer, and an "after-window" spill file. Local scrolling and editing are 100% sequential on `OAFS`; jumping from line 1 to EOF of a 1 MB file streams the file once (~1.3 s).
  2. **Piece Table + Sparse RAM LBA Index:** Keep edits in an append-only buffer/journal while referencing unchanged spans from the original file. Scanning the original file once on open and recording 1 LBA every 16 blocks (~8 KB) requires only **512 bytes of RAM per 1 MB of file**. Paired with a small `oafs_file_seek_lba` helper in `lib/oafs`, jumping *anywhere* in a 1 MB file takes at most 8 sector reads (~5 ms).
- **Avoid Unbuffered Small Writes:** Never write individual keystrokes or tiny chunks directly through `oafs_file_write`; every mutating `OAFS` call flushes synchronously to SD.
- **Crash-Safe Saving:** `oafs_dir_rename` fails with `OAFS_ERR_EXISTS` if the destination exists. Safe saving requires writing the new file to a temporary name, deleting the original, and renaming the temp file into place.

---

## 3. Component 2: Multi-Pass Assembler

### Target Scope
- Targets Oasis32's `RV32IMAC_Zifencei` subset, plus essential pseudoinstructions and standard addressing modes.
- **Whole-program assembler** (ACME-style rather than separate compilation + linker): explicit origin / current-address control (e.g., `* = 0x20010000`) and assembly-time math expressions.
- **Multi-pass** to support forward references.
- **Input files may be much larger than RAM**; output binaries will generally fit within user RAM.

### Implementation Notes & Risks
- **No On-Disk IR Required for >RAM Inputs:** An ACME-style multi-pass assembler does not need to hold source text or a full intermediate representation in RAM. Simply **re-stream the source file(s) from SD on each pass** through a 4–8 KB read buffer:
  - Only the **symbol table** (and any macro definitions) needs to persist in RAM across passes. Even 4,000 symbols at ~32–48 bytes each is only ~128–192 KB—comfortably inside 392 KB TPA.
  - Because `OAFS` embeds `next_lba` inside every sector, sequential multi-pass streaming incurs zero extra table lookups (~1.3 s per pass for a massive 1 MB / ~30k-line source file).
- **Direct Executable / Boot Image Emission:** Generating the 32-byte Oasis32 header (magic `"OAEX"` or `"OA32"`, `load_addr`, `entry_addr`, `payload_size`, IEEE CRC-32; see `docs/helpfiles/exe-format.txt` and `boot-format.txt`) plus flat binary payload directly avoids needing an ELF linker altogether.
- **Key Risk — RISC-V Variable-Width Instructions & Relaxation:**
  - Unlike 6502 (where instruction widths rarely change across passes), `RV32IMAC` mixes 16-bit (`C`) and 32-bit instructions, and pseudoinstructions (`li`, `la`, `call`) expand to 1 or 2 instructions depending on immediate/offset range.
  - If a forward-referenced symbol causes an instruction to shrink or grow between passes, downstream addresses shift and can oscillate unless widths change monotonically (start pessimistic, only shrink) or are fixed.
  - **Pragmatic v1 Strategy:** Emit fixed-width 32-bit encodings whenever an instruction or pseudoinstruction depends on an unresolved forward reference (and emit `C` instructions only when explicitly written or locally resolved). This guarantees clean 2-pass convergence at a modest code-size cost.
- **Explicit `* = addr` vs. Contiguous Executable Payloads:** Executable headers describe a single contiguous `[load_addr, load_addr + payload_size)` image at `>= 0x2001_0000`. Distinguish clearly between advancing `*` with zero-padded emitted bytes vs. reserving uninitialized `.bss` space so output binaries don't bloat with empty gaps.

---

## 4. Component 3: Medium-Level Language

### Target Scope
- Halfway between assembly and C: C-like function definitions, primitive types only (no structs, no classes), basic type checking, local variables, and C-style lexical scoping.
- **No `malloc` and no flat-memory abstraction:** Outside functions, memory layout remains explicit (e.g., `* = ...`), and the programmer reasons directly about Oasis32's flat address space.
- **Code sharing / imports:** Either explicit headers like C, or implicitly generated / scanned signatures so the author doesn't have to maintain separate headers.
- **Input files may be much larger than RAM**; output binaries generally smaller than RAM.
- **Minimal optimization at first:** Accepting larger, less optimal codegen initially in exchange for simplicity and achieving a real, working self-hosted environment.

### Implementation Notes & Risks
- **Strong Historical Precedent:** Dropping structs, heap management, and heavy optimization removes ~80% of modern compiler complexity. This puts the language squarely in the lineage of BCPL, B, Small-C, Action!, and Wirth's Oberon/PL/0—all of which self-hosted in far less than 392 KB.
- **Pipeline Through Assembler (#2):** Emitting assembly text to an `OAFS` file and invoking Assembler (#2) is a major win:
  - Reuses all forward-reference resolution, addressing, CRC-32, and executable packaging.
  - Makes compiler debugging straightforward because the generated `.s` file can be opened and inspected in Editor (#1).
- **Naturally Streams >RAM Inputs:** With recursive-descent parsing and **one-function-at-a-time** code generation:
  - RAM holds only the **global symbol / function-signature table** (tens of KB) plus the **current function's locals and expression state** (a few KB, discarded at `}`).
  - No whole-program AST in RAM and no paged IR on disk are needed.
- **Implicit Headers / Forward Calls:** If calling functions defined later in the file without prototypes is desired, a lightweight **Pass 0** that streams the source to collect function signatures and global addresses keeps memory usage flat and avoids manual header maintenance.
- **Code Bloat vs. 392 KB TPA:** Even a simple stack-oriented code generator (locals on an `s0`-relative stack frame, expression evaluation via `t0`/`t1` + stack) typically produces ~2×–3× the size of hand-written assembly. Inside 392 KB of TPA, that still leaves ample room for substantial programs.

---

## 5. Storage Question: Does `OAFS` Need to Become FAT / Block-Table Based?

**No.** `OAFS` v1's doubly-linked chained blocks do not need to be replaced with a FAT or extent table for these tools.

### SPI0 Throughput Derivation
From `internal/bios/include/bios_config.h`, `SPI0` runs at **12.60 MHz** (`126 MHz / 10`):
- Wire time for one 512-byte sector: `4,096 bits / 12.6 MHz ≈ 325 µs`.
- With `CMD17` framing, SD flash read latency (~50–200 µs), and byte-polling overhead, one sector read takes roughly **~0.5–0.7 ms** (~700–950 KB/s effective sequential throughput).
- At 496 payload bytes per `OAFS` block:
  - **256 KB file** (~530 blocks) ≈ **~0.3 s** to stream end-to-end.
  - **1 MB file** (~2,115 blocks) ≈ **~1.2–1.5 s** to stream end-to-end.

### Why Chained Blocks Fit Well Here
- **Assembler & Compiler** are ~100% sequential: `OAFS` is arguably *better* than FAT here because `next_lba` is embedded in the block already read (no separate FAT-sector fetches).
- **Editor** can either stay sequential (twin spill files) or achieve FAT-like random seek times (~5 ms anywhere in a 1 MB file) using a tiny in-RAM sparse LBA index plus an optional `oafs_file_seek_lba` helper—with **zero on-disk format changes**.
- **Where `OAFS` would eventually pinch** (outside this goal): multi-megabyte random-access databases, or running `oafs_file_stat` (which walks to the tail block) on multi-megabyte files. Meanwhile, replacing `OAFS` with a FAT would add substantial assembly complexity and RAM/code pressure inside DOS's 64 KB budget for little gain.

---

## 6. System Preparations Worth Doing First

**BIOS ABI (`docs/ProgrammersReference.md`):** Already complete for self-hosting. No BIOS changes are needed.

**Small, high-leverage preparations on the DOS / library side:**

1. **Shared Buffered I/O Library (`lib/bufio`):**
   - Because `oafs_file_read`/`oafs_file_write` are write-through over a single 512 B `sector_buf` per `oafs_disk`, all three tools will need 1–4 KB RAM buffers per open stream to avoid sector-cache thrashing and per-byte SD writes.
   - *Important `OAFS` invariant:* Use **one `oafs_disk`** per writable volume with multiple buffered `oafs_file` streams—never two `oafs_disk` contexts on the same writable volume, as their cached superblocks would diverge on allocation.
2. **`DOS_SYS_EXIT` Syscall:**
   - Currently DOS executables exit by returning (`ret`) from `_start`. Adding `DOS_SYS_EXIT(code)` lets deeply nested recursive-descent parsers or command handlers abort cleanly on fatal errors without manual stack unwinding.
3. **Temp-File Convention (`/tmp`):**
   - Establish a standard scratch directory (e.g., `/tmp`) for editor spill files and compiler intermediate `.s` outputs so working directories stay clean.
4. **Optional `oafs_file_seek_lba` Helper in `lib/oafs` (defer until needed):**
   - Only needed if the editor adopts a piece-table + sparse-LBA-index design; `oafs_file_open_lba` currently requires `prev_lba == 0 && file_offset == 0`.
5. **High-Payoff Items Already in `docs/FutureWork.md`:**
   - **Unified `disks/test_suite` + ABI-checking trampoline (§3):** Fast RAM-only unit tests will be invaluable once building lexers, expression evaluators, symbol tables, and RV32 encoders in assembly.
   - **64 KB DOS RAM hygiene & link-time guard (§2):** Keeps DOS lean and guarantees the full 392 KB TPA remains protected.
