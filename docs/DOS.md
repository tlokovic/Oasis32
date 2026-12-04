# Oasis32 DOS Architecture & Design Specification (Draft)

**Single-Tasking / Cooperative Resident Operating System for Oasis32**

`Oasis32 DOS` is the resident operating system and disk shell for Oasis32, layered directly on top of the Oasis32 BIOS ABI (`docs/ProgrammersReference.md`) and the `OasisFS` (`OAFS`) filesystem (`docs/Filesystem.md`, library `oasis32_oafs`).

> [!NOTE]
> **Status:** Early architecture draft. Exact binary headers, syscall numbers, and memory boundaries are provisional until frozen for v0.1.

---

## 1. Design Philosophy

`Oasis32 DOS` is designed as a clean, transparent, 1980s-style single-user microcomputer OS (in the spirit of CP/M, MS-DOS, and Project Oberon) built for top-to-bottom comprehension and self-hosted development (editing, assembling, compiling, and testing directly on Oasis32):

* **No MMU, No Preemption:** `Oasis32 DOS` runs single-threaded in Oasis32's flat 456 KB User SRAM, using BIOS-buffered polling for interactive I/O.
* **Resides in `LBA 0..65535` (`32 MiB`):** Distributed as a standard bootable `"OA32"` image (`dos.oa32_boot` on host, built from `disks/dos/`) installed into the `32 MiB` reserved system region ahead of the user `OasisFS` volume (`DOS_USER_FS_SUPER_LBA = 65536`). Upgrading `Oasis32 DOS` via the BIOS serial writer overwrites only `LBA 0..M` (`M < 65536`) and preserves all user files in `LBA 65536+`.
* **Unsandboxed Volume Access:** Programs launched under `Oasis32 DOS` have full access to the SD card and follow standard `OasisFS` volume conventions (reading and writing named files and subdirectories rather than raw hardcoded LBAs).
* **Multiple Executable Policies:** Supports both bare-metal take-over images (`"OA32"`) and resident-OS-hosted returning executables (`"OAEX"`, *Oasis Executable*), with a clean path to relocatable executables later.
* **Small Resident Footprint + Recovery Volume (`install`):** Keeps only the core kernel, `OasisFS` driver, and bootstrap commands (`format`, `install`, `restart`, core navigation) resident in reserved RAM, while packaging standard OS assets and cold utilities under a single `/dos` tree (`/dos/assets`, `/dos/bin`, etc.) in a read-only recovery `OasisFS` volume (`LBA 128..65535`) that `install` copies onto the user volume.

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
0x2001_0000  ── OAEX_RAM_BASE (= DOS OS Stack Top, 64 KB reservation) ─
             │  Oasis32 DOS Resident Region (64 KB, 0x2000_0000–0x2000_FFFF)
             │    • Oasis32 DOS private stack (sp = 0x2001_0000, grows ↓)
             │    • Resident `oafs_disk` context (1,040 B) & OS state  │
             │    • Oasis32 DOS kernel, core shell, `oasis32_oafs`     │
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

## 3. Boot-Region Recovery Volume (Embedded Read-Only `OasisFS`) & `install`

> [!NOTE]
> **Foundation Complete:** Position-agnostic `OasisFS` (`docs/Filesystem.md`), `sector_count` bounds, `OAFS_SUPER_FLAG_READONLY`, and `DOS_USER_FS_SUPER_LBA = 65536` are implemented and verified.

Because `LBA 0..65535` reserves **`32 MiB`** ahead of the user filesystem while the resident `Oasis32 DOS` kernel is bounded by its `64 KB` resident RAM window (`0x2000_0000`–`0x2000_FFFF`), `Oasis32 DOS` partitions the SD card into three fixed regions—placing a read-only **`OasisFS` (`OAFS` v1) recovery volume** at `LBA 128..65535` (≈ `31.94 MiB`) containing the full top-level `/dos` directory tree (initially `/dos`, `/dos/helpfiles`, `/dos/helpfiles/help.txt`, and empty `/dos/bin`):

* **Resident Bootstrap Core:** Essential commands (`cd`, `ls`, `pwd`, `cls`, `restart`, `format`, `install`, plus a compact built-in fallback banner/help) live directly inside the resident `Oasis32 DOS` region (`0x2000_0000`–`OAEX_RAM_BASE - 1`) so a blank or `<unformatted>` SD card can always be bootstrapped from scratch.
* **Recovery Volume (`LBA 128..65535`):** OS assets and cold utilities live inside a standard read-only `OasisFS` volume *outside* the BIOS-loaded `"OA32"` `payload_size`—so the BIOS loads only the compact resident kernel at boot, and normal runtime shell operations never need to access `LBA 128`.
* **Explicit `install` to `/dos` on the User Volume:** Running `install` recursively copies the recovery volume's `/dos` tree onto the user volume (`LBA 65536+`), creating directories as needed and overwriting matching files while leaving `/bin` and all other user files untouched. After formatting a fresh card (`format`) or upgrading `Oasis32 DOS` over serial, running `install` populates or refreshes `/dos`.
* **Benefits:**
  * **Clean compartmentalization & radical transparency:** Everything installed by the OS lives neatly under `/dos` (`/dos/assets`, `/dos/bin`, etc.) as ordinary visible files—inspectable with `ls`/`cat`, customizable by the user, and restorable at any time by re-running `install` without touching `/bin` or user directories.
  * **One command-resolution path:** With fixed `PATH` resolution (`CWD` → `/bin` → `/dos/bin`), extensionless `"OAEX"` utilities in `/dos/bin` launch through the exact same mechanism as user-installed tools in `/bin`—and user tools in `/bin` naturally take precedence over `/dos/bin`.
  * **One filesystem format across the whole system:** Reuses `lib/oafs` directly with no custom archive/bundle format and ≈ `31.94 MiB` of room to grow.

### 3.1 Fixed Disk Partition Map (`Oasis32 DOS` Convention)

With `OasisFS` position-agnostic (`docs/Filesystem.md §10`), `Oasis32 DOS` defines two fixed volume start LBAs (`DOS_RECOVERY_FS_SUPER_LBA = 128` and `DOS_USER_FS_SUPER_LBA = 65536`):

```text
LBA 0 .. 127       (   128 sectors =   64 KB    ) : Resident Oasis32 DOS ("OA32" header + payload, zero-padded)
LBA 128            (     1 sector  =  512 B     ) : Recovery Volume Superblock ("OAFS" v1, READONLY,
                                                    sector_count <= 65408, root_dir_lba = 129, free_list_lba = 0)
LBA 129 .. M       (chained blocks              ) : Standard OAFS chained blocks (/dos/assets, /dos/bin, etc., M < 65536)
LBA M+1 .. 65535   (unused system space         ) : Unused tail of the ~31.94 MiB recovery region (not padded on disk)
LBA 65536 .. end   (user volume                 ) : Main User OasisFS Volume ("OAFS" v1, read/write) — untouched!
```

| Region | LBA Range (Incl.) | Sectors | Size | Owner / Notes |
| :--- | :---: | ---: | ---: | :--- |
| **Resident DOS Kernel (`"OA32"`)** | `0 .. 127` | `128` | `64 KB` | BIOS-loaded resident kernel (`32 + payload_size <= 65,536` B; `.bss` and stack also fit inside the `64 KB` RAM window). |
| **DOS Recovery Volume (`OAFS`)** | `128 .. 65535` | `65,408` | `~31.94 MiB` | Standard `OAFS` v1 volume with `OAFS_SUPER_FLAG_READONLY` set and `sector_count <= 65408` (`end_lba <= 65536`). |
| **User Volume (`OAFS`)** | `65536 .. card - 1` | remainder | rest of card | Read/write user `OasisFS` volume (`DOS_USER_FS_SUPER_LBA = 65536` = `32 MiB`). |

* **Graceful Degradation (Uninstalled / Boot from Serial):** On `help`, DOS reads `/dos/helpfiles/help.txt` from the mounted user volume via standard `dos_fs_*` calls. If the card is absent, `<unformatted>`, or `install` hasn't been run yet, DOS cleanly falls back to a compact built-in help summary. If `install` is run when no valid recovery volume exists at `LBA 128`, `oafs_disk_open` returns `OAFS_ERR_NOT_OAFS` and `install` reports the error cleanly.
* **Strict Region Isolation:** `OAFS_SUPER_FLAG_READONLY` prevents any accidental write into `LBA 128..65535`, and validating `sector_count <= 65408` after opening `LBA 128` guarantees that even a corrupt recovery superblock can never reference sectors in the user volume (`LBA 65536+`). Symmetrically, the user volume at `LBA 65536` enforces `lba >= 65537` and can never dip into `LBA 0..65535`.

### 3.2 Streaming BIOS Deployment & Host Packaging

Because a boot image + recovery volume can grow beyond `USER_RAM_SIZE` (`456 KB`, up to the full `32 MiB` reserved system region), the BIOS serial loader leverages OAXF v1's stop-and-wait flow control (`READY` per `<= 512`-byte chunk) rather than buffering the entire image in RAM:

* **`boot_write_sd` (Streaming OAXF → SD):**
  1. Validates `total_size >= 32` and `ceil(total_size / 512) <= sd_capacity` (no `USER_RAM_SIZE` cap on `total_size`).
  2. Buffers the first `32 + payload_size` bytes (the resident `"OA32"` image) into `USER_RAM_BASE`, validates the `"OA32"` header (`total_size >= 32 + payload_size`) and IEEE CRC-32 **before writing a single sector to SD** (cancelling via `OAXF_CTRL_CANCEL` on any mismatch).
  3. Writes the resident sectors from `USER_RAM_BASE` to `LBA 0..K-1`, then streams all remaining OAXF chunks (`total_size - (32 + payload_size)` bytes—including the zero-padding through `LBA 127` and the recovery `OAFS` volume starting at `LBA 128`, stopping at `LBA M` with no padding out to `65535`) through a 512-byte sector accumulator directly to `BIOS_SD_WRITE` between `READY` ACKs (zero UART FIFO overrun risk).
* **`boot_from_serial` (RAM-Only Compatibility):**
  * Buffers and verifies the first `32 + payload_size` bytes into `USER_RAM_BASE`, then cleanly drains and discards any trailing recovery-volume chunks (sending `READY` so `oaxf_send.py` succeeds) before jumping to `entry_addr`. Thus the same packaged `dos.oa32_boot` works with both `Write disk from serial` and `Boot from serial`.
* **Declarative CMake Manifest & Host Packager (`cmake/pack_boot_bundle.py`):**
  * Rather than scanning a physical host staging folder (which struggles with empty directories in Git and risks stale files across incremental builds), `disks/dos/CMakeLists.txt` declares the recovery volume tree directly via a CMake helper supporting explicit directories (including empty ones like `/dos/bin`), static source files (`<oasis32_path>` → `<host_file>`), and CMake-built target outputs (`<oasis32_path>` → `<target_artifact>`, handling host `.oa32_exe` → Oasis32 extensionless renames).
  * CMake emits a build-dir manifest via `file(GENERATE ...)` and wires `cmake/pack_boot_bundle.py` through `add_custom_command(OUTPUT dos.oa32_boot DEPENDS ...)` against the intermediate unbundled resident kernel (e.g. `dos_kernel.oa32_boot`), all declared source files, and all referenced build targets—so editing `help.txt` or rebuilding a utility automatically repacks `dos.oa32_boot` (keeping `send_dos` unchanged).
  * `pack_boot_bundle.py` asserts `32 + payload_size <= 65,536` (`128` sectors), zero-pads the CRC-32-stamped resident kernel to `LBA 128`, builds a standard `OAFS` v1 volume starting at `LBA 128` in memory from the manifest (`OAFS_SUPER_FLAG_READONLY` set, `root_dir_lba = 129`, `free_list_lba = 0`, `first_unchained_lba = M + 1`, `sector_count = M + 1 - 128`, real absolute SD LBAs in all headers and directory entries), and asserts `M < 65536`.

### 3.3 The `install` Command & Runtime Strategy

* **Zero Extra Permanent `.bss` (Borrowing `OAEX_RAM_BASE`):** Because `install` is a resident shell command and no `"OAEX"` program is loaded while it runs, the entire `392 KB` Transient Program Area (`OAEX_RAM_BASE = 0x2001_0000`) is idle. `install` temporarily borrows scratch memory at `OAEX_RAM_BASE` for a second `oafs_disk` (`1,040` B), a multi-kilobyte copy buffer, and a small directory-traversal stack—allowing the recovery volume (`LBA 128`) and the mounted user volume (`dos_oafs_disk` at `LBA 65536`) to stay open **simultaneously** with zero volume-switching overhead and zero extra resident `.bss`.
* **Copy Semantics:**
  1. Verifies the user volume is mounted (`dos_disk_ensure_mounted`) and opens `DOS_RECOVERY_FS_SUPER_LBA` (`128`) into the temporary `src_disk` at `OAEX_RAM_BASE`, validating `sector_count <= 65408`.
  2. Walks the recovery volume's directory tree starting from root:
     * **Subdirectory (`OAFS_FLAG_DIR`):** Opens the matching directory on the user volume—or creates it (`oafs_dir_create`) if `OAFS_ERR_NOT_FOUND`—and descends into it.
     * **Regular file:** Opens the matching file on the user volume (creating it if absent, or truncating it to `0` if it already exists) and streams the file's contents from `src_disk` to `dos_oafs_disk`.
  3. Never deletes existing user files or directories that are not present in the recovery volume.
* **Normal Runtime Simplicity:** Outside of `install`, `dos_oafs_disk` remains parked exclusively on `DOS_USER_FS_SUPER_LBA` (`65536`). Reading `/dos/helpfiles/help.txt` on `help` uses standard user-volume file reads with a compact built-in fallback.

---

## 4. Executable Formats & Launch Policies

`Oasis32 DOS` separates non-returning bare-metal take-over images (`"OA32"`) from ordinary returning executables (`"OAEX"`):

* **Built-in commands and `"OAEX"` executables** are run directly by naming them at the prompt. `"OAEX"` files use **no filename extension** on Oasis32 (e.g., `dl`, `ul`, `edit`; built on the host as `.oa32_exe`); DOS resolves bare command names (containing no `/`) via the fixed search order **built-ins → `CWD` → `/bin` (user-installed tools) → `/dos/bin` (OS-installed tools)**, rejects directories (`OAFS_FLAG_DIR`), and verifies the `"OAEX"` magic header at offset `0` before loading.
* **`"OA32"` bare-metal boot images** use the **`.boot`** extension on Oasis32 (built on the host as **`.oa32_boot`**) and are launched explicitly via **`restart <path>`** (while bare **`restart`** resets the machine via `BIOS_SYS_REBOOT`)—modeling a non-returning machine take-over as resetting into a specific boot image rather than executing a hosted program.
* `Oasis32 DOS` leaves the advisory `OasisFS` `file_type` field set to `0`.

| Naming / Magic | Invocation | Policy | Memory Access | Exit Behavior |
| :---: | :--- | :--- | :--- | :--- |
| **`.boot`** on Oasis32 / **`.oa32_boot`** on host (`"OA32"`, `0x3233_414F`) | `restart <path>` | **Trampoline & Vacate** (bare-metal take-over) | Full `456 KB` User SRAM (`0x2000_0000`–`0x2007_1FFF`) | Never returns; must reboot (`BIOS_SYS_REBOOT` or Reset). |
| **No extension** on Oasis32 / **`.oa32_exe`** on host (`"OAEX"`, `0x5845_414F`) | `<cmd>` (via `PATH`) or `<path>` | **Resident Launch** (OS-hosted executable) | Transient Program Area (`OAEX_RAM_BASE`–`0x2007_1FFF`); must not overwrite `Oasis32 DOS` | Returns cleanly to `Oasis32 DOS` via `ret` (returning an exit code in `a0`) or a future `OS_EXIT` `ecall`. |
| *(Future)* | `<cmd>` | **Relocatable / Coexisting** | OS-allocated slab in User SRAM | Cooperative multitasking / `OS_YIELD` / `OS_EXIT`. |

### 4.1 Launching `"OA32"` (Trampoline & Vacate)

1. Read and validate the 32-byte `"OA32"` header at offset `0` of the file against User SRAM bounds and the file's length (`oafs_file_stat`).
2. Copy a small position-independent loader trampoline into `VIDEO_SPRITE_PAT_BASE` (`0x2007_E440`), passing it the file's `head_lba` and header metadata.
3. The trampoline walks the `OasisFS` block chain (`next_lba`, copying 496-byte payloads via `BIOS_SD_READ`) directly into User SRAM (overwriting `Oasis32 DOS`), verifies the CRC-32, performs a clean peripheral handoff (`ProgrammersReference.md §3.3`), executes `fence.i`, sets `sp = USER_STACK_TOP`, and jumps to `entry_addr`.

### 4.2 Launching `"OAEX"` (Resident-OS Executable)

* **Header Format:** Structurally identical to the 32-byte `"OA32"` header (`include/abi/boot_header.h`) with a distinct magic word:
  * `+0x00`: `magic` = `0x5845_414F` (ASCII `"OAEX"`)
  * `+0x04`: `load_addr` (`>= OAEX_RAM_BASE`)
  * `+0x08`: `entry_addr` (2-byte aligned, within `[load_addr, load_addr + payload_size)`)
  * `+0x0C`: `payload_size` (`> 0`, `file_size == 32 + payload_size`, and `[load_addr, load_addr + payload_size) ⊆ [OAEX_RAM_BASE, USER_STACK_TOP)`)
  * `+0x10`: `crc32` (IEEE 802.3 CRC-32 over the `payload_size` payload bytes)
  * `+0x14..+0x1F`: `reserved` (`12` bytes, zeroed)
  * `.bss` is not encoded in the header; just like `"OA32"`, an `"OAEX"` program's `_start` zeroes its own `[__bss_start, __bss_end)` if it uses `NOLOAD` `.bss`.
* **Command & `PATH` Resolution:**
  * **Bare command names** (`argv[0]` contains no `/`): check **built-ins → `CWD` → `/bin` → `/dos/bin`**. Missing `/bin` or `/dos/bin` directories are skipped silently.
  * **Explicit paths** (`argv[0]` contains any `/`, relative or absolute): skip built-ins and `PATH`, resolving strictly against `CWD` (or `/` if absolute).
  * **First-match stops:** Resolution stops at the first matching filesystem entry; if it is a directory (`OAFS_FLAG_DIR`) or lacks the `"OAEX"` magic header at offset `0`, DOS reports an error rather than continuing the search.
  * **Unmounted disk:** Non-built-in commands (and explicit paths) fail immediately with the standard disk-status message without running `PATH` probes.
  * **`argv[0]` preservation:** `argv[0]` is passed verbatim as typed by the user, not rewritten to the resolved path.
* **Argument Passing (`argc` / `argv`):**
  * DOS tokenizes the command line (`str_tokenize_next`) into a packed flat string arena (`<= 128` bytes for a 127-character prompt line, with no per-argument length cap) and a `NULL`-terminated pointer table `argv[0..argc]` (`argv[0]` = invoked command token, `argv[argc] == 0`), placed at the top of the user stack just below `USER_STACK_TOP`.
  * `sp` is set below the `argv` block on a 16-byte-aligned boundary (`ILP32`), and entry receives standard C/RISC-V arguments in registers: **`a0 = argc`**, **`a1 = argv`**.
* **Launch & Return Sequence:**
  1. Validate the 32-byte `"OAEX"` header against `OAEX_RAM_BASE`, `USER_STACK_TOP`, and `oafs_file_stat` file length.
  2. Read the payload through `oafs_file_read` into `[load_addr, load_addr + payload_size)`, verify its CRC-32, and execute `fence.i`.
  3. Build the packed `argv` string arena and pointer table below `USER_STACK_TOP`, compute the 16-byte-aligned initial user `sp`, and verify the loaded image does not overlap the `argv` block.
  4. Save `Oasis32 DOS`'s own callee-saved registers (`ra`, `s0`–`s11`) on DOS's private OS stack and store DOS's current `sp` into a resident static word (e.g., `dos_saved_os_sp`), then load `sp` (16-byte-aligned user stack below `argv`), `a0 = argc`, `a1 = argv`, and `jalr` (call) the program's `entry_addr`.
  5. When the program executes `ret`, `Oasis32 DOS` stashes `a0` (exit code), reloads `sp` from `dos_saved_os_sp`, restores its callee-saved state from the OS stack, automatically disables response input mode (restoring the shell prompt and saved type-ahead line) and re-enables/redraws the DOS UI if disabled (§5.2), re-syncs disk state (§7.3), prints `"Exited with non-zero error status <val>"` if `a0 != 0`, and resumes `Oasis32 DOS`—no reset required.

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

## 6. Resident OS Syscall Interface (`a7 >= 0x0100`)

`Oasis32 DOS` registers its syscall dispatcher with the BIOS via `BIOS_SYS_SET_OS_ECALL_HANDLER` (`include/abi/bios_abi.h`), handling `ecall` service IDs in the OS extension range (`a7 >= 0x0100`). Calls follow the standard Oasis32 `ecall` calling convention (`a0`–`a5` arguments, signed return code in `a0`, callee-saved registers preserved).

Shared public DOS ABI definitions live in **`lib/dos/include/dos_abi.h`** (pure `#define` constants usable from both `.S` assembly and `.ld.S` linker scripts: `OAEX_RAM_BASE`, `OAEX_RAM_SIZE`, `OAEX_HEADER_MAGIC`, `DOS_USER_FS_SUPER_LBA`, and the `DOS_*` syscall IDs below) alongside the `"OAEX"` linker script template **`lib/dos/ld/oaex_payload.ld.S`**.

Service IDs are grouped in 16-ID subsystem blocks mirroring `include/abi/bios_abi.h`:

| ID (`a7`) | Syscall Constant | Arguments | Return (`a0`) | Behavior |
| :---: | :--- | :--- | :--- | :--- |
| `0x0100` | **`DOS_SYS_YIELD`** | *(none)* | `ERR_OK` (`0`) | Runs one cooperative UI servicing pass (drains buffered UI input, updates scrollback viewport and mouse cursor if UI is enabled). No-op when the DOS UI is disabled. |
| `0x0110` | **`DOS_CONSOLE_PUTS`** | `a0 = cstr_ptr` | `ERR_OK` or `ERR_INVALID_ARG` | Appends a NUL-terminated string to the 200-line scrollback buffer (updating visible rows `0..56` when UI is enabled without snapping back to the bottom if scrolled up) and services pending UI events. |
| `0x0111` | **`DOS_SET_GUI_ENABLED`** | `a0 = enabled` (`0` = off, nonzero = on) | `ERR_OK` (`0`) | Disables or enables the `Oasis32 DOS` split-pane UI. Disabling hands display/input ownership to the active `"OAEX"` program; enabling redraws the split-pane UI from resident state. |
| `0x0120` | **`DOS_RESPONSE_SET_ENABLED`** | `a0 = enabled` (`0` = off, nonzero = on)<br>`a1 = prompt_cstr` (`0` = keep default) | `ERR_OK` or `ERR_INVALID_ARG` | Enables or disables interactive response input in the command pane (§5.1). Enabling saves the user's shell type-ahead line, sets the optional custom prompt prefix, and enables `Enter`; disabling restores the shell prompt and saved type-ahead line. |
| `0x0121` | **`DOS_RESPONSE_READ`** | `a0 = dst_buf`<br>`a1 = dst_size` | `a0 = len` (`>= 0`) or `< 0` | Blocking: services UI until the user submits a response (allowing empty `Enter`, `len = 0`), copies the NUL-terminated string into `dst_buf`, and clears the pending latch. Requires response input to be enabled. |
| `0x0122` | **`DOS_RESPONSE_TRY_READ`** | `a0 = dst_buf`<br>`a1 = dst_size` | `a0 = len` (`>= 0`), `ERR_EMPTY`, or `< 0` | Non-blocking: services UI once; if a pending response is latched, copies it into `dst_buf` and returns its length (`>= 0`), otherwise returns `ERR_EMPTY`. Requires response input to be enabled. |
| `0x0130` | **`DOS_GET_CWD`** | `a0 = dst_buf`<br>`a1 = dst_size` | `a0 = len` (`>= 0`) or `< 0` | Copies the current working directory (NUL-terminated) into `dst_buf`. Returns `ERR_NO_DEVICE` if no volume is mounted, or `ERR_INVALID_ARG` if `dst_buf` is invalid or too small. |
| `0x0131` | **`DOS_SET_CWD`** | `a0 = path_cstr` | `ERR_OK` or `< 0` | Resolves `path_cstr` (relative to current CWD or absolute), verifies it exists as a directory on the mounted user volume (without calling `BIOS_SD_INIT`), updates DOS's CWD, and refreshes the row-57 separator bar when the DOS UI is enabled. |

#### Validation, Error & Cleanup Contract
* **Unknown Service IDs:** Any unrecognized `a7 >= 0x0100` returns `ERR_UNSUPPORTED` (`-1`).
* **Pointer Bounds:** All caller pointers are validated before dereferencing (`NULL` or out-of-range pointers return `ERR_INVALID_ARG`). Read-only string inputs (`cstr_ptr`, `prompt_cstr`, `path_cstr`) must lie within Public RAM (`[USER_RAM_BASE, VIDEO_RAM_BASE + VIDEO_RAM_SIZE)`); writable caller output buffers (`dst_buf` with `dst_size > 0`) must lie strictly within `[OAEX_RAM_BASE, USER_STACK_TOP)` so a buggy `"OAEX"` program cannot ask DOS to overwrite its own resident RAM.
* **Response-Input Edge Cases:** Calling `DOS_RESPONSE_READ` or `DOS_RESPONSE_TRY_READ` while response mode is disabled returns `ERR_INVALID_ARG`. If `dst_size` is too small to hold the submitted response plus its NUL terminator, DOS returns `ERR_INVALID_ARG` (leaving the pending latch intact or cleared consistently without overflowing `dst_buf`).
* **Dispatcher Stack Convention:** The registered `ecall` dispatcher runs directly on the caller's (user) stack as a standard `ILP32` function (`ProgrammersReference.md §4.4`), preserving `s0`–`s11`, `gp`, `tp`, and restoring `sp` before `ret`—no stack switch is performed on `ecall` entry/exit, keeping nested BIOS/OS `ecall`s naturally re-entrant.
* **Automatic Cleanup on Exit:** When an `"OAEX"` program returns (`ret`), DOS unconditionally disables response input mode (restoring the shell prompt and saved type-ahead line) and re-enables/redraws the DOS UI if it was left disabled.

*(Future expansion: `DOS_SYS_EXIT`, `DOS_SYS_VERSION`, `DOS_CONSOLE_PUTC`, and `OasisFS` file-handle services.)*

---

## 7. Startup Flow, Disk Lifecycle & CWD Ownership

### 7.1 Startup Flow

On power-on or reset (booted from SD `LBA 0` or loaded over serial without a card inserted):

1. `Oasis32 DOS` switches `sp` to its private OS stack (`sp = OAEX_RAM_BASE` = `0x2001_0000`, growing downward inside `0x2000_0000`–`0x2000_FFFF`), zeroes `.bss`, initializes the split-pane UI, and registers its `ecall` dispatcher (`BIOS_SYS_SET_OS_ECALL_HANDLER`, Milestone 6).
2. `Oasis32 DOS` probes `BIOS_SD_STATUS` and performs an initial mount pass (§7.2):
   * If a valid `OasisFS` volume is present at `DOS_USER_FS_SUPER_LBA` (`65536`), CWD starts at `"/"`.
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
  * `Oasis32 DOS` **never** calls `BIOS_SD_INIT` inside any DOS syscall (`DOS_SYS_YIELD`, `DOS_CONSOLE_PUTS`, `DOS_SET_GUI_ENABLED`, `DOS_SET_CWD`, etc.)—preventing unexpected blocking stalls and ensuring DOS never clears the BIOS removal latch (`SD_STATUS_READY`) out from under an `"OAEX"` program holding its own `oafs_disk`.
  * When the DOS GUI is enabled, `dos_poll_ui` may still check non-blocking `BIOS_SD_STATUS`: if `SD_STATUS_READY == 0`, DOS marks itself unmounted, resets its CWD to `"/"`, and updates the separator bar to `<no disk>` / `<unmounted>`. *(Thus a physical card removal or an explicit `DOS_SET_CWD` call are the only events that can change DOS's CWD while an `"OAEX"` program runs.)*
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
- [x] **Milestone 4b — Explicit `restart [path]` Command & `.boot` / `.oa32_boot` Extensions:**
   * Remove direct command-line execution of `"OA32"` boot images; reserve direct command invocation for built-ins and `"OAEX"` executables (§4).
   * Add a built-in `restart [path]` command: without arguments, reboots Oasis32 (`BIOS_SYS_REBOOT`); with `<path>`, requires the `.boot` extension on Oasis32, validates the `"OA32"` header and CRC-32, and boots it via the existing VRAM trampoline (§4.1).
   * Rename the host CMake output extension for `"OA32"` boot images from `.oa32` to `.oa32_boot` (reserving `.oa32_exe` on host / no extension on Oasis32 for `"OAEX"` executables).
- [x] **Milestone 5 — Boot-Region Recovery Volume (Embedded Read-Only `OAFS`), `install` & Streaming BIOS Serial Writer:**
   * Upgrade BIOS `oaxf_rx.S` / `bootloader.S` to stream OAXF transfers larger than `USER_RAM_SIZE` in `boot_write_sd` (validating the resident `"OA32"` header + CRC-32 before writing `LBA 0`, then streaming trailing sectors through `LBA 128..M` directly to SD between `READY` ACKs) and drain trailing recovery-volume bytes cleanly in `boot_from_serial` (§3.2).
   * Add a declarative CMake recovery-bundle helper (emitting a build-dir manifest via `file(GENERATE ...)` with `add_custom_command(OUTPUT dos.oa32_boot DEPENDS ...)` over an intermediate unbundled resident kernel, declared directories including empty ones, static files, and future CMake-built `"OAEX"` targets) and `cmake/pack_boot_bundle.py` to pad the resident kernel to `LBA 128` and append the read-only `OAFS` v1 recovery volume within `LBA 128..65535` (§3.1–§3.2).
   * Populate the initial recovery volume mirroring the target output tree: `/dos`, `/dos/helpfiles`, `/dos/helpfiles/help.txt` (default `help` text), and `/dos/bin` (empty directory ready for Milestone 6 `"OAEX"` utilities).
   * Implement the resident `install` command (borrowing `OAEX_RAM_BASE` for a second `oafs_disk` + copy buffer to recursively merge `/` from `LBA 128` → `LBA 65536` with create-dirs / overwrite-files semantics; §3.3), and update `help` to read `/dos/helpfiles/help.txt` from the user volume with a compact built-in fallback.
- [ ] **Milestone 6 — `"OAEX"` Launching, `PATH` Resolution & Resident OS Syscalls:**
   * Publish shared OS ABI definitions in `lib/dos/include/dos_abi.h` (`OAEX_RAM_BASE`, `OAEX_RAM_SIZE`, `OAEX_HEADER_MAGIC` = `0x5845_414F`, `DOS_USER_FS_SUPER_LBA` = `65536`, and `DOS_*` syscall IDs `0x0100`–`0x0131`) and linker script template `lib/dos/ld/oaex_payload.ld.S` (structurally identical to `"OA32"` with 12 reserved zero bytes and `_start`-owned `.bss` zeroing; §4.2), plus a host CMake helper targeting `OAEX_RAM_BASE` (producing `.oa32_exe` on the host) alongside `oasis32_add_disk_executable`.
   * Switch DOS's boot stack in `disks/dos/main.S` to its private OS stack (`sp = OAEX_RAM_BASE` = `0x2001_0000`, growing downward strictly inside DOS's 64 KB window; §2, §7.1).
   * Implement the `BIOS_SYS_SET_OS_ECALL_HANDLER` dispatcher (`a7 >= 0x0100`, running directly on the caller's stack per `ProgrammersReference.md §4.4`) with the §6 syscalls (`DOS_SYS_YIELD`, `DOS_CONSOLE_PUTS`, `DOS_SET_GUI_ENABLED`, `DOS_RESPONSE_SET_ENABLED`, `DOS_RESPONSE_READ`, `DOS_RESPONSE_TRY_READ`, `DOS_GET_CWD`, `DOS_SET_CWD`) and pointer/error validation.
   * Implement `"OAEX"` resident launch/return (§4.2): save DOS's callee-saved registers on the OS stack and store OS `sp` in a resident static word (`dos_saved_os_sp`), pass `argc`/`argv` in registers (`a0 = argc`, `a1 = argv`) backed by a packed string arena (`<= 128` B) and `NULL`-terminated pointer table at the top of the user stack below `USER_STACK_TOP` (with 16-byte-aligned `sp`), reload `dos_saved_os_sp` on `ret`, perform automatic UI/response-mode cleanup and disk re-sync (§7.3), and print `"Exited with non-zero error status <val>"` when `a0 != 0`.
   * Use **no filename extension** on Oasis32 for `"OAEX"` executables (relying on the in-file `"OAEX"` magic header at offset `0` to verify file type) and implement fixed executable `PATH` resolution (§4.2):
     * Bare command names (no `/`) search **built-ins → `CWD` → `/bin` → `/dos/bin`** (silently skipping missing `/bin` or `/dos/bin` directories); any `/` in `argv[0]` disables built-in and `PATH` lookup and resolves strictly as a path.
     * Resolution stops at the first matching entry and reports an error if it is a directory or not a valid `"OAEX"` executable; unmounted disks fail immediately on non-built-in commands; `argv[0]` is passed verbatim as typed.
   * Build an `"OAEX"` variant of `paint_demo` (sharing as much code as practical with the bootable `"OA32"` `paint_demo` target via conditional assembly or a thin entry/exit wrapper): disable the DOS UI via `DOS_SET_GUI_ENABLED(0)` on entry, initialize/clean up display/sprite state as needed, and return cleanly to DOS (`ret`, `a0 = 0`) on exit so DOS restores the split-pane UI. Package it into the recovery volume as `/dos/bin/paint` to exercise both `"OAEX"` launching and `PATH` resolution end-to-end.

### Post-MVP Enhancements
- [ ] **Externalized `/dos/bin` Utilities:** Move cold built-in commands (`dl`, `ul`, `df`, etc.) out of resident RAM into extensionless `"OAEX"` binaries under `/dos/bin`, packaged in the recovery volume and deployed by `install` (§3).
- [ ] **Interactive Recovery-Volume Browsing / Volume Switching:** Add a shell command (e.g., `sys:` / `usr:` or `vol sys` / `vol user`) to switch the active shell volume between the user volume (`LBA 65536`) and the read-only recovery volume (`LBA 128`), indicating the active volume in the row-57 separator bar (e.g., `sys:/...`). Existing read commands (`ls`, `cd`, `pwd`, `cat`, `df`, `ul`, executable launch) work transparently, while mutating commands (`rm`, `mkdir`, `rmdir`, `dl`) surface `OAFS_ERR_READ_ONLY` cleanly—useful for browsing, debugging, and demonstrating the recovery volume.
- [ ] **Shell Ergonomics:** Tab completion and mouse cursor / scroll-wheel support.
- [ ] **Expanded OS `ecall` ABI:** `dos_console_putc`, prompt/line input syscalls for `"OAEX"` programs, `OasisFS` file-handle services, and `dos_exit`.
