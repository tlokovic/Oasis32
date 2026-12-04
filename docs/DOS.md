# Oasis32 DOS Architecture & Design Specification (Draft)

**Single-Tasking / Cooperative Resident Operating System for Oasis32**

`Oasis32 DOS` is the resident operating system and disk shell for Oasis32, layered directly on top of the Oasis32 BIOS ABI (`docs/ProgrammersReference.md`) and the `OasisFS` (`OAFS`) filesystem (`docs/Filesystem.md`, library `oasis32_oafs`).

> [!NOTE]
> **Status:** Early architecture draft. Exact binary headers, syscall numbers, and memory boundaries are provisional until frozen for v0.1.

---

## 1. Design Philosophy

`Oasis32 DOS` is designed as a clean, transparent, 1980s-style single-user microcomputer OS (in the spirit of CP/M, MS-DOS, and Project Oberon) built for top-to-bottom comprehension and self-hosted development (editing, assembling, compiling, and testing directly on Oasis32):

* **No MMU, No Preemption:** `Oasis32 DOS` runs single-threaded in Oasis32's flat 456 KB User SRAM, using BIOS-buffered polling for interactive I/O.
* **Resides in `LBA 0..2047`:** Distributed as a standard bootable `"OA32"` image (`dos.oa32`, built from `disks/dos/`) installed into the 1 MiB reserved boot region of an `OasisFS`-formatted SD card. Upgrading `Oasis32 DOS` via the BIOS serial writer overwrites only `LBA 0..N` (`N < 2048`) and preserves all user files in `LBA 2048+`.
* **Unsandboxed Volume Access:** Programs launched under `Oasis32 DOS` have full access to the SD card and follow standard `OasisFS` volume conventions (reading and writing named files and subdirectories rather than raw hardcoded LBAs).
* **Multiple Executable Policies:** Supports both bare-metal take-over images (`"OA32"`) and resident-OS-hosted returning executables (`"OAEX"`, *Oasis Executable*), with a clean path to relocatable executables later.
* **Small Resident Footprint + Transient Built-In Commands:** Keeps only the core kernel, `OasisFS` driver, and essential commands resident in reserved RAM, while optionally smuggling less-frequently-used built-in utilities in the unused tail of the `LBA 0..2047` boot region and loading them transiently on demand.

---

## 2. User SRAM Memory Map

`Oasis32 DOS` reserves a fixed window at the **bottom** of User SRAM (`USER_RAM_BASE = 0x2000_0000`) for its resident code, data, `oafs_disk` context (`1,040` B), and private OS stack. OS-governed programs (`"OAEX"`) load immediately above that window and keep the standard downward-growing user stack at `USER_STACK_TOP` (`0x2007_2000`).

```text
0x2007_2000  ── USER_STACK_TOP (= VIDEO_RAM_BASE) ─────────────────────
             │  User Program Stack (grows ↓)                           │
             │                                                         │
             │           (Free RAM / User Heap ↑)                      │
             │                                                         │
             │  Loaded "OAEX" Program (.text, .rodata, .data, .bss)    │
0x2001_0000  ── OAEX_RAM_BASE (provisional: 64 KB OS reservation) ─────
             │  Oasis32 DOS Resident Region (64 KB, 0x2000_0000–0x2000_FFFF)
             │    • Oasis32 DOS kernel, core shell, `oasis32_oafs`     │
             │    • Resident `oafs_disk` context (1,040 B) & OS state  │
             │    • Oasis32 DOS private stack                          │
0x2000_0000  ── USER_RAM_BASE ─────────────────────────────────────────
```

| Region | Address Range (Incl.) | Size | Owner |
| :--- | :--- | ---: | :--- |
| **Oasis32 DOS Resident RAM** | `0x2000_0000`–`0x2000_FFFF` *(provisional)* | `64 KB` | `Oasis32 DOS` kernel, core commands, `oafs_disk`, OS stack |
| **Transient Program Area (`OAEX`)** | `0x2001_0000`–`0x2007_1FFF` *(provisional)* | `392 KB` | Loaded `"OAEX"` executable (or transient built-in command), heap, and user stack |
| **Public Video RAM** | `0x2007_2000`–`0x2007_FFFF` | `56 KB` | Shared display memory (usable by active program; also VRAM trampoline space for `"OA32"` launch) |

> [!TIP]
> **Sizing Note:** Because `OasisFS` only requires a `1,040`-byte `oafs_disk` context (two 512-byte sector buffers) rather than a large RAM directory table, `Oasis32 DOS`'s resident footprint can stay very compact. A `64 KB` reservation (`OAEX_RAM_BASE = 0x2001_0000`) leaves `392 KB` for user programs—and could even shrink to `32 KB` (`0x2000_8000`) if transient built-in commands keep the resident core small.

---

## 3. Boot-Region Bundle (`"OABU"`) & Smuggled Assets / Utilities

Because `LBA 0..2047` reserves a full **1 MiB** for the boot region while the resident `Oasis32 DOS` kernel occupies only tens of kilobytes, `Oasis32 DOS` keeps its resident RAM footprint small by smuggling read-only assets (such as `banner.txt` and `help.txt`) and cold transient utilities (`format.oaex`, `dl.oaex`, `ul.oaex`, etc.) in a tiny read-only mini-filesystem immediately following the resident `"OA32"` image inside `LBA 0..2047`:

* **Resident Core Commands:** A small set of fast, always-needed operations (e.g., `cd`, `ls`, basic navigation/launch) live directly inside the resident `Oasis32 DOS` region (`0x2000_0000`–`OAEX_RAM_BASE - 1`).
* **Smuggled Assets & Transient Utilities (`LBA N..2047`):** Large static text (`banner.txt`, `help.txt`) and less-frequently-used utilities are packaged in `LBA 0..2047` *outside* the BIOS-loaded `"OA32"` `payload_size`—so the BIOS loads only the compact resident kernel at boot.
* **On-Demand Access:** At runtime, `Oasis32 DOS` streams smuggled text straight from SD sectors to the console (using zero permanent RAM) and, once `"OAEX"` launching exists, loads transient `.oaex` utilities into `OAEX_RAM_BASE`, runs them, and discards them on return.
* **Benefits:**
  * Maximizes free RAM for user `"OAEX"` programs that coexist with `Oasis32 DOS`.
  * Built-in assets and utilities remain available even on a freshly formatted or empty `OasisFS` volume, never clutter the user's filesystem, and upgrade atomically with `Oasis32 DOS`.

### 3.1 On-Disk Layout (`"OABU"` v1)

```text
LBA 0 .. N-1     : Resident Oasis32 DOS ("OA32" header + resident payload, zero-padded to 512 B)
LBA N            : Boot Bundle Directory Sector ("OABU" header + up to 15 × 32-byte entries)
LBA N+1 .. M     : Contiguous, sector-aligned embedded file payloads (each starts on a 512 B LBA)
LBA M+1 .. 2047  : Unused reserved boot space (M < 2048)
LBA 2048         : OasisFS Superblock ("OAFS") — untouched!
```

* **Locating `LBA N` Without Hardcoded Offsets:** `Oasis32 DOS` computes `bundle_dir_lba = (32 + __payload_size + 511) >> 9` directly from its own linker-exported `__payload_size` symbol. If DOS was booted via **Boot from serial** with no matching SD card seated (or a different card), `LBA N` fails the `"OABU"` magic check and DOS gracefully degrades (skipping the startup banner and printing a compact fallback help line).

#### Directory Sector Header (`LBA N`, Bytes `0x00..0x0F`)

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `magic` | Magic identifier `0x5542_414F` (ASCII `"OABU"`, little-endian). |
| `0x04` | 4 B | `uint32_t` | `version` | Bundle format version (`1`). |
| `0x08` | 4 B | `uint32_t` | `entry_count` | Number of active entries (`0..15` in a single-sector directory). |
| `0x0C` | 4 B | `uint32_t` | `reserved` | Reserved (`0` in v1). |

#### Directory Entry Layout (`LBA N`, Bytes `0x10..0x1FF`, `32` Bytes Each)

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `start_lba` | Absolute SD LBA of the first 512-byte sector of this file (`N+1 <= start_lba <= 2047`). |
| `0x04` | 4 B | `uint32_t` | `size_bytes` | Exact file length in bytes (trailing bytes in the final sector are zero-padded). |
| `0x08` | 4 B | `uint32_t` | `crc32` | IEEE 802.3 CRC-32 over the `size_bytes` payload (or `0` if unchecked). |
| `0x0C` | 20 B | `char[20]` | `name` | NUL-terminated ASCII asset name (`1..19` chars, case-sensitive, zero-padded; e.g., `"banner.txt"`, `"help.txt"`, `"format.oaex"`). |

### 3.2 Streaming BIOS Deployment & Host Packaging

Because a boot bundle can grow beyond `USER_RAM_SIZE` (`456 KB`, up to the full `1 MiB` reserved boot region), the BIOS serial loader leverages OAXF v1's stop-and-wait flow control (`READY` per `<= 512`-byte chunk) rather than buffering the entire bundle in RAM:

* **`boot_write_sd` (Streaming OAXF → SD):**
  1. Validates `total_size >= 32` and `ceil(total_size / 512) <= sd_capacity` (no `USER_RAM_SIZE` cap on `total_size`).
  2. Buffers the first `32 + payload_size` bytes (the resident `"OA32"` image) into `USER_RAM_BASE`, validates the `"OA32"` header (`total_size >= 32 + payload_size`) and IEEE CRC-32 **before writing a single sector to SD** (cancelling via `OAXF_CTRL_CANCEL` on any mismatch).
  3. Writes the resident sectors from `USER_RAM_BASE` to `LBA 0..K-1`, then streams all remaining OAXF chunks (`total_size - (32 + payload_size)` bytes) through a 512-byte sector accumulator directly to `BIOS_SD_WRITE` between `READY` ACKs (zero UART FIFO overrun risk).
* **`boot_from_serial` (RAM-Only Compatibility):**
  * Buffers and verifies the first `32 + payload_size` bytes into `USER_RAM_BASE`, then cleanly drains and discards any trailing bundle chunks (sending `READY` so `oaxf_send.py` succeeds) before jumping to `entry_addr`. Thus the same bundled `dos.oa32` works with both `Write disk from serial` and `Boot from serial`.
* **Host Packager (`cmake/pack_boot_bundle.py`):**
  * Runs as a `POST_BUILD` step on `dos.oa32`: pads the CRC-32-stamped resident `.oa32` to `LBA N`, appends the `"OABU"` directory sector and each sector-aligned asset (`banner.txt`, `help.txt`, etc.), and asserts `M < 2048`.

### 3.3 Proposed DOS Runtime Bundle API (`disks/dos/bundle.S`)

Internal RISC-V `ILP32` API (zero permanent `.bss`; uses caller-supplied 512-byte sector buffers or `cmd_io_buf`):

| Function | Arguments (`a0`–`a3`) | Returns (`a0`–`a3`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`dos_bundle_find`** | `a0 = name_cstr`<br>`a1 = sector_buf` (`512` B) | `a0 = ERR_OK` or `< 0`<br>`a1 = start_lba`<br>`a2 = size_bytes`<br>`a3 = crc32` | Computes `bundle_dir_lba`, reads `LBA N` into `sector_buf` via `BIOS_SD_READ`, validates `"OABU"` v1 header and bounds (`start_lba + ceil(size/512) <= 2048`), and searches `entry_count` entries for `name_cstr`. Returns `ERR_NO_DEVICE`, `ERR_IO`, or `OAFS_ERR_NOT_FOUND` on miss/absent bundle. |
| **`dos_bundle_read`** | `a0 = start_lba`<br>`a1 = dst_buf`<br>`a2 = size_bytes`<br>`a3 = sector_buf` (`512` B) | `a0 = ERR_OK` or `< 0` | Streams `size_bytes` from contiguous sectors starting at `start_lba` into `[dst_buf, dst_buf + size_bytes)` (used later to load transient `.oaex` commands into `OAEX_RAM_BASE`). |
| **`dos_bundle_cat`** | `a0 = name_cstr` | `a0 = ERR_OK` or `< 0` | Convenience helper: calls `dos_bundle_find(name_cstr, cmd_io_buf)` and streams `size_bytes` in 512-byte chunks straight to `dos_console_puts` (used for startup `banner.txt` and `help` command `help.txt`). |

---

## 4. Executable Formats & Launch Policies

`Oasis32 DOS` is opinionated about file extensions: it selects the launch policy from the filename extension (`.oa32` vs. `.oaex`, rejecting subdirectories with `OAFS_FLAG_DIR`) and verifies the matching in-file magic header at offset `0` before loading. `Oasis32 DOS` leaves the advisory `OasisFS` `file_type` field set to `0`.

| Extension / Magic | Policy | Memory Access | Exit Behavior |
| :---: | :--- | :--- | :--- |
| **`.oa32`** (`"OA32"`, `0x3233_414F`) | **Trampoline & Vacate** (bare-metal take-over) | Full `456 KB` User SRAM (`0x2000_0000`–`0x2007_1FFF`) | Never returns; must reboot (`BIOS_SYS_REBOOT` or Reset). |
| **`.oaex`** (`"OAEX"`, `0x5845_414F`) | **Resident Launch** (OS-hosted executable) | Transient Program Area (`OAEX_RAM_BASE`–`0x2007_1FFF`); must not overwrite `Oasis32 DOS` | Returns cleanly to `Oasis32 DOS` via `ret` (returning an exit code in `a0`) or a future `OS_EXIT` `ecall`. |
| *(Future)* | **Relocatable / Coexisting** | OS-allocated slab in User SRAM | Cooperative multitasking / `OS_YIELD` / `OS_EXIT`. |

### 4.1 Launching `"OA32"` (Trampoline & Vacate)

1. Read and validate the 32-byte `"OA32"` header at offset `0` of the file against User SRAM bounds and the file's length (`oafs_file_stat`).
2. Copy a small position-independent loader trampoline into `VIDEO_SPRITE_PAT_BASE` (`0x2007_E440`), passing it the file's `head_lba` and header metadata.
3. The trampoline walks the `OasisFS` block chain (`next_lba`, copying 496-byte payloads via `BIOS_SD_READ`) directly into User SRAM (overwriting `Oasis32 DOS`), verifies the CRC-32, performs a clean peripheral handoff (`ProgrammersReference.md §3.3`), executes `fence.i`, sets `sp = USER_STACK_TOP`, and jumps to `entry_addr`.

### 4.2 Launching `"OAEX"` (Resident-OS Executable)

1. Validate the `"OAEX"` header (format TBD: magic `"OAEX"`, load address `>= OAEX_RAM_BASE`, entry address, payload size, `.bss` size, CRC-32, flags).
2. Read the payload through `oafs_file_read` into `[load_addr, load_addr + payload_size)` (strictly above `OAEX_RAM_BASE`), zero its `.bss` (or delegate to `_start`), and execute `fence.i`.
3. Save `Oasis32 DOS`'s own callee-saved registers and OS stack pointer (`sp`), switch `sp = USER_STACK_TOP`, and `jalr` (call) the program's `entry_addr`.
4. When the program executes `ret`, `Oasis32 DOS` restores its own stack and callee-saved state, inspects the return code in `a0`, and resumes `Oasis32 DOS`—no reset required.

---

## 5. Split-Pane Shell UI & Cooperative Concurrency

When `Oasis32 DOS` starts, it takes over the `80×60` text display and partitions it into two panes separated by a single status/divider row:

```text
Row 00  ┌──────────────────────────────────────────────────────────────────────┐
        │                                                                      │
        │  Console Output Pane (57 rows: rows 0..56)                           │
        │    • Scrollable `stdout`-style output backed by a scrollback buffer  │
        │    • Scrollable independently without losing sight of the prompt     │
        │                                                                      │
Row 56  ├──────────────────────────────────────────────────────────────────────┤
Row 57  │ /placeholder/directory                              Oasis32 DOS v1.0 │
Row 58  │> command prompt pane (2 rows: rows 58..59)                           │
Row 59  └──────────────────────────────────────────────────────────────────────┘
```

### 5.1 UI Features & Controls
* **Scrollable Console Pane (Rows `0..56`):** Displays command output and `"OAEX"` program console output, backed by a **200-line ring buffer of pre-wrapped 80-column visual rows** (`200 × 80 = 16,000` bytes; character data only—`TEXT_ATTR` is not retained in scrollback, avoiding bulk memory shifts as lines scroll).
  * **Scroll-Pinning Behavior:** If the viewport is already at the bottom, new output follows the tail naturally. If the user has scrolled up into history, `dos_console_puts` appends to the buffer **without** snapping the viewport back to the bottom. Executing a non-empty command always snaps the console viewport to the bottom.
* **Separator Bar (Row `57`):** A full-width **reverse-video** (`TEXT_ATTR_REVERSE`) status/divider bar filled with spaces (`0x20`):
  * **Left side (starting at column `1`):** Current working directory (CWD). If the CWD is too long to fit with a gap before the title, it is truncated **on the left** with an ellipsis (`"..."`) so the trailing directory path remains visible.
  * **Right side (ending at column `78`):** System title/version label (e.g., `"Oasis32 DOS v1.0"`), leaving a 1-column margin on both edges (columns `0` and `79`).
* **Command Prompt Pane (Rows `58..59`):** A dedicated 2-row input area with a configurable prompt prefix string (default `"> "`, may be empty) for entering commands (up to **127 characters** + NUL = `128` bytes), with a blinking edit cursor (always **insert** semantics) and a **16-entry** command history buffer (`16 × 128 = 2,048` bytes).
  * **History Draft Preservation:** Pressing `Up` preserves the current in-progress command line (empty or partially typed); pressing `Down` past the newest history entry restores that saved draft.
  * **Type-Ahead & Program Response Input:** While a program is running, the command prompt stays active for typing and editing the next DOS command, with `Enter` disabled by default. A running program (whether a resident built-in like `format` or an `"OAEX"` executable via §6 syscalls) can opt in to **response input mode**:
    1. Enabling response input with an optional custom prompt prefix (e.g., `"Label: "`, `"Confirm: "`) saves the user's in-progress shell type-ahead line, clears the prompt pane, and enables `Enter`.
    2. While enabled, empty `Enter` is allowed (returning `""`, length `0`), `Up`/`Down` history browsing is disabled, and submitted responses are **not** added to DOS's 16-entry shell history.
    3. A 1-line pending latch buffers a submitted response if the user presses `Enter` before the program calls read/try-read (pausing `Enter` until the pending response is consumed).
    4. Disabling response input (or exiting the program) restores the shell's original prompt prefix and saved type-ahead line.
* **Mouse Cursor (Planned):** Optional pointer tracking and scroll-wheel support managed by `Oasis32 DOS` while the UI is active.

#### Keyboard Controls (DOS UI Active)

| Key | Action |
| :--- | :--- |
| **`Left` / `Right`** | Move the blinking edit cursor through the current command (insert mode). |
| **`Home` / `End`** | Jump the edit cursor to the start / end of the current command. |
| **`Backspace`** | Delete the character immediately to the left of the cursor. |
| **`Delete`** | Delete the character under the cursor. |
| **`Esc`** | Clear the current command line. |
| **`Up` / `Down`** | Navigate the 16-entry command history (preserving/restoring the in-progress draft). |
| **`Page Up` / `Page Down`** | Scroll the console pane half a page at a time (`28` rows). |
| **`Ctrl+Up` / `Ctrl+Down`** | Scroll the console pane one line at a time. |
| **`Enter`** | Execute the current non-empty command and snap console scroll to the bottom; no-op on an empty line *(disabled while an `"OAEX"` program is running)*. |

### 5.2 Behavioral Coexistence & Cooperative Servicing
While an `"OA32"` launch vacates RAM and surrenders the entire machine, an `"OAEX"` executable coexists with `Oasis32 DOS` both **spatially** (above `OAEX_RAM_BASE`) and, by default, **behaviorally** (with the DOS UI still active):

* **Cooperative Model (No Preemption):** Because the BIOS owns all hardware interrupts and buffers device events without userspace IRQ callbacks, `Oasis32 DOS` services its UI cooperatively via a single internal polling pass (`dos_poll_ui`). There is no async preemption, no reentrancy hazard, and no locking required on DOS UI or scrollback state.
* **Automatic + Explicit Servicing:** `Oasis32 DOS` runs its UI polling pass automatically inside DOS syscalls (such as `dos_console_puts` or future blocking input/file calls). Compute-heavy `"OAEX"` programs that go long stretches without calling other DOS syscalls can call `dos_yield` periodically to keep scrolling and pointer tracking responsive.
* **Display & Input Ownership Boundary:**
  * **DOS UI Enabled (Default):** `Oasis32 DOS` owns `TEXT_BUF`, `TEXT_ATTR`, and BIOS input polling. `"OAEX"` programs write output through DOS console syscalls rather than modifying text VRAM or draining BIOS input queues directly.
  * **DOS UI Disabled (Full-Screen Mode):** An `"OAEX"` program that wants direct control of Video RAM (graphics, sprites, custom text layouts) or raw BIOS keyboard/mouse queues calls `dos_set_gui_enabled(0)`. When the program re-enables the UI—or returns to `Oasis32 DOS`—the OS automatically restores and redraws the split-pane UI from its resident scrollback and prompt state.

---

## 6. Resident OS Syscall Interface (`a7 >= 0x0100`, Draft)

`Oasis32 DOS` registers its syscall dispatcher with the BIOS via `BIOS_SYS_SET_OS_ECALL_HANDLER` (`include/abi/bios_abi.h`), handling `ecall` service IDs in the OS extension range (`a7 >= 0x0100`). Calls follow the standard Oasis32 `ecall` calling convention (`a0`–`a5` arguments, signed return code in `a0`, callee-saved registers preserved). Shared public DOS ABI headers (syscall IDs, `"OAEX"` header format, and `OAEX_RAM_BASE`) will live under `lib/dos/`. Exact service ID numbers are TBD.

| Syscall (Provisional) | Arguments | Return (`a0`) | Behavior |
| :--- | :--- | :--- | :--- |
| **`dos_yield`** | *(none)* | `ERR_OK` (`0`) | Runs one cooperative UI servicing pass (drains buffered UI input, updates scrollback viewport and mouse cursor if UI is enabled). No-op when the DOS UI is disabled. |
| **`dos_console_puts`** | `a0 = cstr_ptr` | `ERR_OK` or `ERR_INVALID_ARG` | Appends a NUL-terminated string to the 200-line scrollback buffer (updating visible rows `0..56` when UI is enabled without snapping back to the bottom if scrolled up) and services pending UI events. |
| **`dos_set_gui_enabled`** | `a0 = enabled` (`0` = off, nonzero = on) | `ERR_OK` (`0`) | Disables or enables the `Oasis32 DOS` split-pane UI. Disabling hands display/input ownership to the active `"OAEX"` program; enabling redraws the split-pane UI from resident state. |
| **`dos_set_response_enabled`** | `a0 = enabled` (`0` = off, nonzero = on)<br>`a1 = prompt_cstr` (`0` = keep default) | `ERR_OK` or `ERR_INVALID_ARG` | Enables or disables interactive response input in the command pane (§5.1). Enabling saves the user's shell type-ahead line, sets the optional custom prompt prefix, and enables `Enter`; disabling restores the shell prompt and saved type-ahead line. |
| **`dos_read_response`** | `a0 = dst_buf`<br>`a1 = dst_size` | `a0 = len` (`>= 0`) or `< 0` | Blocking: services UI until the user submits a response (allowing empty `Enter`, `len = 0`), copies the NUL-terminated string into `dst_buf`, and clears the pending latch. Requires response input to be enabled. |
| **`dos_try_read_response`** | `a0 = dst_buf`<br>`a1 = dst_size` | `a0 = len` (`>= 0`), `ERR_EMPTY`, or `< 0` | Non-blocking: services UI once; if a pending response is latched, copies it into `dst_buf` and returns its length (`>= 0`), otherwise returns `ERR_EMPTY`. |

*(Built-in commands such as `format` call the same internal response-input functions directly before the `ecall` dispatcher is exposed in Milestone 5. Future expansion: `dos_console_putc`, `OasisFS` file-handle services, `dos_get_cwd`/`dos_set_cwd`, and `dos_exit`.)*

---

## 7. Startup Flow, Disk Lifecycle & CWD Ownership

### 7.1 Startup Flow

On power-on or reset (booted from SD `LBA 0` or loaded over serial without a card inserted):

1. `Oasis32 DOS` initializes the split-pane UI and registers its `ecall` dispatcher (`BIOS_SYS_SET_OS_ECALL_HANDLER`, Milestone 5).
2. `Oasis32 DOS` probes `BIOS_SD_STATUS` and performs an initial mount pass (§7.2):
   * If a valid `OasisFS` volume is present at `LBA 2048`, CWD starts at `"/"`.
   * If no card is inserted (e.g., Boot from serial) or the card is unformatted (`OAFS_ERR_NOT_OAFS`), the shell starts cleanly with `<no disk>` or `<unformatted>` in the separator bar (ready for card insertion or `format`).
3. `Oasis32 DOS` enters its interactive 60 Hz command loop.

### 7.2 Disk State Machine & Hot-Swap Behavior

Because `OasisFS` (`oafs_disk`) is strictly write-through and `BIOS_SD_STATUS` (`0x40`) provides a non-blocking hardware removal latch (`SD_STATUS_READY` clears automatically on any card pull—even a rapid A→B swap), `Oasis32 DOS` tracks disk state proactively:

| State | Separator Bar (Col `1`) | Condition / Behavior |
| :--- | :--- | :--- |
| **`DISK_NONE`** | `<no disk>` | `SD_STATUS_PRESENT == 0`. Unmounted; CWD cleared. |
| **`DISK_MOUNTED`** | Live CWD (e.g., `/`, `/docs`) | `BIOS_SD_INIT` + `oafs_disk_open` succeeded. Starts at `"/"` on every fresh mount. |
| **`DISK_UNFORMATTED`** | `<unformatted>` | `BIOS_SD_INIT` succeeded; `oafs_disk_open` returned `OAFS_ERR_NOT_OAFS`. Ready for `format`. |
| **`DISK_ERROR`** | `<disk error>` | `BIOS_SD_INIT` or `oafs_disk_open` failed with `ERR_IO` / `OAFS_ERR_CORRUPT`. Does not spam-retry every frame; resets on card removal (`PRESENT == 0`) or explicit command. |

*(While an `"OAEX"` program is running, if a card is removed and re-inserted before the program exits, DOS displays `<unmounted>` until control returns to the shell.)*

### 7.3 `BIOS_SD_INIT` & CWD Ownership Rules

* **Idle at the DOS Prompt:** `Oasis32 DOS` owns `BIOS_SD_INIT` and `oafs_disk`. The shell's 60 Hz idle loop polls `BIOS_SD_STATUS`: pulling a card immediately invalidates `oafs_disk`, resets CWD to `"/"`, and displays `<no disk>`; inserting a card automatically runs `BIOS_SD_INIT` + `oafs_disk_open` and mounts it at `"/"` (or `<unformatted>`). Every filesystem command also validates disk state before executing.
* **While an `"OAEX"` Program Runs (GUI Enabled or Disabled):**
  * `Oasis32 DOS` **never** calls `BIOS_SD_INIT` inside `dos_yield`, `dos_console_puts`, or `dos_set_gui_enabled`—preventing unexpected blocking stalls and ensuring DOS never clears the BIOS removal latch (`SD_STATUS_READY`) out from under an `"OAEX"` program holding its own `oafs_disk`.
  * When the DOS GUI is enabled, `dos_poll_ui` may still check non-blocking `BIOS_SD_STATUS`: if `SD_STATUS_READY == 0`, DOS marks itself unmounted, resets its CWD to `"/"`, and updates the separator bar to `<no disk>` / `<unmounted>`. *(Thus a physical card removal is the only event that can change DOS's CWD during a DOS syscall while an `"OAEX"` program runs.)*
* **On Return (`ret`) from an `"OAEX"` Program:**
  * `Oasis32 DOS` **always re-syncs its disk state**—even if `SD_STATUS_READY` stayed `1`—because an unsandboxed `"OAEX"` program may have mutated the volume (invalidating DOS's cached superblock/sector in `oafs_disk`) or deleted DOS's CWD.
  * DOS checks `BIOS_SD_STATUS`, runs `BIOS_SD_INIT` if `PRESENT && !READY`, re-opens `oafs_disk` via `oafs_disk_open`, verifies its saved CWD still exists as a directory (falling back to `"/"` if not or if the card was removed during execution), and redraws the separator bar.

---

## 8. Artifacts & Roadmap

### Completed Foundations
- [x] **`docs/Filesystem.md`:** `OasisFS` (`OAFS`) v1 on-disk format and library specification.
- [x] **`lib/oafs/` (`oasis32_oafs`):** Reusable RISC-V `OasisFS` static library, hardware-verified by `disks/oafs_test`.
- [x] **`docs/Paths.md` & `lib/path/` (`oasis32_path`):** Reusable POSIX-style path validation, normalization, resolution, and component iteration library, hardware-verified by `disks/oafs_test` (Phase 7).

### Implementation Milestones

- [x] **Milestone 1 — GUI Proof of Concept (`disks/dos/`, bare-metal RISC-V assembly):**
   * Render the `80×60` split-pane UI on startup, allocate the 200-row visual scrollback ring buffer and 16-entry command history buffer, and implement all interactive GUI behaviors (configurable prompt prefix, insert-mode cursor editing, `Backspace`/`Delete`/`Home`/`End`/`Esc`, command history with draft preservation, half-page and single-line console scrolling, scroll-pinning).
   * No command dispatch, filesystem, launching, or OS syscalls yet: entering a non-empty command prints `<prompt><cmd>\n` followed by a random number of lines of random printable characters to validate the interactive workflow (empty `Enter` is a no-op).
- [x] **Milestone 2a — String & Command-Line Tokenization Library (`lib/strings/`, `oasis32_strings`):**
   * Implement `lib/strings/` (documented in `lib/strings/include/strings.h`, no separate spec doc) with streaming command-line tokenization (`str_tokenize_next`, supporting double quotes `"..."`, backslash escaping `\"`/`\\`/`\ `, empty quoted tokens `""`, and unclosed-quote error reporting), `str_len`, `str_eq`, `str_copy`, `str_toupper`, `str_tolower`, and `str_u32_to_dec`.
   * Add unit tests for `oasis32_strings` to `disks/oafs_test`.
- [x] **Milestone 2b — Filesystem MVP, Disk Lifecycle & Built-In Commands (`disks/dos/`):**
   * Display live CWD (or `<no disk>` / `<unformatted>` / `<disk error>`) in the reverse-video row-57 separator bar using the §7.2–§7.3 disk state machine and 60 Hz `BIOS_SD_STATUS` polling.
   * Implement the internal prompt response-input mechanism (§5.1: save/restore type-ahead, custom prompt prefix, 1-line pending latch, empty `Enter` allowed, no shell history pollution) as the shared foundation for Milestone 5's `dos_*_response` syscalls.
   * Implement resident built-in commands:
     * `pwd`: Print current CWD (or disk status if unmounted).
     * `cd <path>`: Change CWD (no argument prints usage).
     * `ls [path]`: List directory entries, or print the single file's line when given a regular file.
     * `mkdir <path>`: Create a single subdirectory.
     * `rmdir <path>`: Remove an empty subdirectory (rejecting regular files).
     * `rm <path>`: Remove a regular file (rejecting directories).
     * `cat <path>`: Print the contents of a regular file to the console.
     * `format [-f] [-label <name>]`: Format the `OasisFS` volume (`LBA 2048+`). Prompts interactively for the volume label when `-label` is omitted, and requires case-insensitive `"yes"` confirmation when `-f` is omitted.
     * `unformat [-f]`: Zeroes `LBA 0..2048` (both the boot region and the `OasisFS` superblock), returning the card to `<unformatted>`. Requires case-insensitive `"yes"` confirmation when `-f` is omitted.
     * `cls`: Clear the console scrollback buffer and screen.
     * `df`: Print volume label and total/used/free space statistics.
     * `help`: Print a summary of built-in commands (exercising scrollback).
- [x] **Milestone 3 — Serial Transfer (`OAXF`):**
   * Implement `dl` and `ul` built-in commands (named from the **Oasis32 point of view**) over `OAXF` (`docs/SerialTransfer.md`):
     * `dl <filename>`: Receive a file from the host (`Host → Oasis32`, paired with `oaxf_send.py` on the host) and store it in `OasisFS` (`file_type = 0`).
     * `ul <filename>`: Send a file from `OasisFS` to the host (`Oasis32 → Host`).
- [x] **Milestone 4 — `"OA32"` Launching:**
   * Check built-in commands first; otherwise resolve the command token as an explicit path (relative to CWD, or absolute if starting with `/`) requiring the `.oa32` extension (no search path or tab completion yet) and verify the `"OA32"` in-file magic header.
   * Launch `"OA32"` executables via the VRAM trampoline in take-over-the-machine mode (§4.1). Requires no OS syscalls.
- [ ] **Milestone 5 — Boot-Region Bundle (`"OABU"`) & Streaming BIOS Serial Writer:**
   * Upgrade BIOS `oaxf_rx.S` / `bootloader.S` to stream OAXF transfers larger than `USER_RAM_SIZE` in `boot_write_sd` (validating the resident `"OA32"` header + CRC-32 before writing `LBA 0`, then streaming trailing bundle sectors directly to SD between `READY` ACKs) and drain trailing bundle bytes cleanly in `boot_from_serial` (§3.2).
   * Add `cmake/pack_boot_bundle.py` to package sector-aligned assets into an `"OABU"` v1 bundle appended to `dos.oa32` within `LBA 0..2047` (§3.1).
   * Implement `disks/dos/bundle.S` (`dos_bundle_find`, `dos_bundle_read`, `dos_bundle_cat`; §3.3) and move `banner.txt` and `help.txt` out of resident `.rodata` into the boot bundle.
- [ ] **Milestone 6 — `"OAEX"` Launching & Resident OS Syscalls:**
   * Finalize the `"OAEX"` binary header format, publish shared OS ABI definitions under `lib/dos/`, and add a host CMake/linker-script helper targeting `OAEX_RAM_BASE` alongside `oasis32_add_disk_executable`.
   * Implement the `BIOS_SYS_SET_OS_ECALL_HANDLER` dispatcher (`a7 >= 0x0100`) with the §6 syscalls (`dos_yield`, `dos_console_puts`, `dos_set_gui_enabled`, `dos_set_response_enabled`, `dos_read_response`, `dos_try_read_response`) and `.oaex` resident launch/return (§4.2).

### Post-MVP Enhancements
- [ ] **Transient ("Smuggled") Built-In Commands:** Move cold built-ins (`format`, `dl`, `ul`, etc.) out of resident RAM into `LBA 0..2047` using the `"OAEX"` loader (§3).
- [ ] **Shell Ergonomics:** Executable search path (`/bin`), tab completion, and mouse cursor / scroll-wheel support.
- [ ] **Expanded OS `ecall` ABI:** `dos_console_putc`, prompt/line input syscalls for `"OAEX"` programs, `OasisFS` file-handle services, and `dos_exit`.

---

## 9. Revised Bundling Plan (Embedded Mini-`OAFS`)

> [!NOTE]
> **Supersedes §3 (`"OABU"` v1):** Rather than introducing a second on-disk mini-filesystem format (`"OABU"`), Milestone 5 should store the boot-region bundle as a standard miniature **`OasisFS` (`OAFS` v1)** volume immediately following the resident `"OA32"` image inside `LBA 0..2047`, reusing `lib/oafs` directly. Once adopted, §3 and Milestone 5 above should be updated to match this design.

### 9.1 On-Disk Layout

```text
LBA 0 .. N-1     : Resident Oasis32 DOS ("OA32" header + resident payload, zero-padded to 512 B)
LBA N            : Mini-OAFS Superblock ("OAFS" v1, root_dir_lba = N+1, free_list_lba = 0,
                   first_unchained_lba = M+1, total_sectors = M+1)
LBA N+1 .. M     : Standard OAFS chained blocks (root directory + optional subdirs + bundled files)
LBA M+1 .. 2047  : Unused reserved boot space (M < 2048)
LBA 2048         : Main user OasisFS Superblock ("OAFS") — untouched!
```

* **Locating `LBA N`:** Computed at runtime as `bundle_super_lba = (32 + __payload_size + 511) >> 9` (unchanged from §3.1).
* **Why a superblock at `LBA N`:**
  * Provides `"OAFS"` magic + version validation for graceful degradation when booted via **Boot from serial** with no matching SD card seated (a raw chained block has no magic number).
  * Supplies `first_unchained_lba` and `total_sectors` for standard `lib/oafs` LBA bounds validation and cycle-guard hop budgets.
  * Guarantees no collision with the OAFS null-LBA sentinel `0` (`LBA 0` holds the `"OA32"` header, so `N >= 1` and `data_lba = N + 1 >= 2`).
* **Absolute SD LBAs (zero translation):** Because `cmake/pack_boot_bundle.py` runs as a `POST_BUILD` step on `dos.oa32`, it knows `N` at build time and stamps real absolute SD LBAs into the mini-superblock, block headers (`prev_lba`, `next_lba`), and directory entries (`head_lba`).
* **BIOS streaming loader unchanged:** `boot_write_sd` and `boot_from_serial` (§3.2) treat trailing sectors in `LBA N..M` as opaque data and require no changes for this revision.

### 9.2 Required Changes to `lib/oafs` (and `docs/Filesystem.md`)

`oafs_disk` (`1,040` B = `0x410`) already has 12 bytes of reserved padding at `0x404..0x40F` (`OAFS_DISK_OFF_RESERVED`), so these changes preserve `OAFS_DISK_SIZE` and keep full ABI compatibility with existing callers:

1. **Store per-context bounds in `oafs_disk` (`lib/oafs/src/oafs_internal.h`):**
   * `0x404`: `super_lba` (`2048` for a standard volume; `N` for the boot bundle).
   * `0x408`: `data_lba` (`super_lba + 1`, stored directly so hot block loops avoid extra arithmetic).
   * `0x40C`: reserved (`0`).
2. **Add `oafs_disk_open_at(a0 = disk, a1 = super_lba, a2 = max_sectors)` (`oafs_disk.S` & `docs/Filesystem.md`):**
   * Validates `super_lba >= 1` (ensuring `data_lba >= 2`).
   * Queries `BIOS_SD_CAPACITY` and computes `limit = (max_sectors == 0) ? card_sectors : min(max_sectors, card_sectors)`.
   * Reads `super_lba` into `disk->superblock` and validates `magic == "OAFS"`, `version == 1`, `total_sectors > data_lba`, `total_sectors <= limit`, `first_unchained_lba` in `[data_lba + 1, total_sectors]`, `root_dir_lba` in `[data_lba, first_unchained_lba)`, and `free_list_lba == 0` or in `[data_lba, first_unchained_lba)`.
   * Records `super_lba` and `data_lba` in `oafs_disk` and initializes `cached_lba = OAFS_NO_CACHED_LBA`.
   * Keep `oafs_disk_open(disk)` as a thin wrapper calling `oafs_disk_open_at(disk, OAFS_SUPER_LBA, 0)`.
3. **Replace hardcoded `OAFS_SUPER_LBA` / `OAFS_DATA_LBA` with `disk->super_lba` / `disk->data_lba`:**
   * `lib/oafs/src/oafs_disk.S`: `oafs_disk_open` (delegate to `oafs_disk_open_at`) and `oafs_disk_stat_space` (use `disk->data_lba`).
   * `lib/oafs/src/oafs_internal.S`: `_oafs_super_flush` (use `disk->super_lba`); `_oafs_read_block`, `_oafs_alloc_block`, and `_oafs_free_chain` (use `disk->data_lba`).
   * `lib/oafs/src/oafs_file.S`: `oafs_file_stat`, `oafs_file_read`, and `oafs_file_seek` (use `disk->data_lba` for the cycle-guard hop budget `first_unchained_lba - data_lba`).
   * `lib/oafs/src/oafs_dir.S`: **No changes required** (layers purely on `oafs_file_*` and `_oafs_*`).
4. **Isolation without library-wide read-only plumbing:**
   * No read-only flag is wired through `lib/oafs`; `Oasis32 DOS` is trusted not to invoke mutating `oafs_*` calls on the boot bundle.
   * Spatial isolation is still strictly enforced by `oafs_disk_open_at` + `_oafs_read_block`: bundle chains are bounded to `[N + 1, 2048)` and main-volume chains to `[2049, card_capacity)`, so the two regions can never intermingle.
5. **Tests:** Add `oafs_disk_open_at` coverage (alternate `super_lba`, `max_sectors` cap enforcement, out-of-bounds link rejection) to `disks/oafs_test`.

### 9.3 DOS Runtime Strategy (`disks/dos/bundle.S`)

* **Reuse `dos_oafs_disk` (0 bytes extra RAM):** Because DOS holds no persistent `oafs_file` handles across commands (CWD is stored as a path string `dos_cwd_buf`) and `oafs_disk` is strictly write-through, bundle helpers temporarily reinitialize `dos_oafs_disk` in place via `oafs_disk_open_at(&dos_oafs_disk, bundle_super_lba, OAFS_SUPER_LBA)`.
* **Mandatory restore-on-exit invariant:** Because read-only enforcement is omitted, leaving `dos_oafs_disk` pointed at `LBA N` would cause subsequent main-FS commands to operate on (and potentially mutate) the boot bundle. Every bundle wrapper **must** have a single exit path that checks `if (dos_disk_state == DOS_DISK_MOUNTED)` and calls `oafs_disk_open(&dos_oafs_disk)` to reload `LBA 2048`—without calling `dos_disk_mount_now()`, so `dos_cwd_buf` is preserved. When `dos_disk_state == DOS_DISK_UNFORMATTED`, no restore is needed and the bundle remains fully accessible.
* **Startup ordering:** Run `dos_disk_init` *before* printing `banner.txt` from the boot bundle so `BIOS_SD_INIT` has already run and `SD_STATUS_READY` indicates whether `LBA N` can be read.
* **Host packager (`cmake/pack_boot_bundle.py`):** Pads `dos.oa32` to `LBA N`, writes the mini-`OAFS` v1 superblock at `LBA N`, writes the chained root directory (`64`-byte `OAFS` entries) starting at `LBA N+1` followed by chained file blocks (`16` B header + `496` B payload), sets `free_list_lba = 0` and `first_unchained_lba = total_sectors = M + 1`, and asserts `M < 2048`.
* **Future note:** If DOS later exposes persistent `oafs_file` handles to `"OAEX"` programs via OS syscalls, revisit giving the bundle its own `oafs_disk` context (or disallowing bundle access while main-volume handles are live).
