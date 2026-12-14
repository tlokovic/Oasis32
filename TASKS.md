# Oasis32 In-Flight Task Tracking

This document tracks ongoing and upcoming engineering improvements,
testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features for Oasis32.

Our guiding priorities are Reliability/Testability first, RAM code size a
close second, runtime third, and code reuse a distant fourth.

**Completed-item hygiene:** Keep `[x]` items only while actively working on related subsystems or when they provide useful ramp-up context for upcoming tasks. Prune them once they stop adding orientation value—completed items burn context, go stale quickly, and obscure where we're heading.

*(For completed test-suite architecture and conventions, see `disks/test_suite/README.md`; for on-system docs conventions, see `AGENTS.md`.)*

## BUGS: Known & Latent Bugs

Concrete defects, overflow/wrap-around hazards, and correctness issues:

*(None currently.)*

---

## FEATURES: Feature & Tooling TODOs

Short-term feature and tooling additions:

- [ ] **Human-readable `mcause` names in BIOS `trap_fault` (`internal/bios/src/abi_dispatch.S`):** Decode common synchronous exception codes (`0`–`7`, `11`) to short descriptive strings alongside `mcause`/`mepc`/`mtval` (plenty of Flash available).

### Standard Error Log (`/tmp/error`), `ed --gotoline`, and `er` Browser
- [x] **Add `--gotoline <line>` option to `ed` (`disks/dos/install/ed/`, `docs/helpfiles/ed.txt`):**
  - Accept `--gotoline <line>` in any order with `--readonly` before `<file>`.
  - Validate `<line>` (decimal integer `>= 1`) before leaving the DOS shell.
  - Reuse `ed`'s existing `gl` logic on startup so viewport positioning and past-EOF clamping match in-editor `gl`.
- [x] **Standardize `/tmp/error` & add `er` error browser tool (`lib/dos/include/dos_abi.h`, `disks/dos/install/er/`, `disks/dos/CMakeLists.txt`, `docs/helpfiles/er.txt`, `commands.txt`, `dos.txt`):**
  - Define `DOS_ERROR_LOG_PATH "/tmp/error"` in `dos_abi.h` and document the end-of-line `at <file>:<line>` convention (`at` at start-of-line or preceded by whitespace, 1+ spaces/tabs, non-empty `<file>`, `:`, 1+ digits `>= 1` at EOL).
  - Read `/tmp/error`; if missing or empty, print a message to the DOS console and exit cleanly without leaving the shell.
  - Fullscreen 80×60 UI: rows 0..58 error viewport (no line wrapping, entire selected line highlighted in reverse video), row 59 reverse-video title bar `"Error browser (enter to edit, ESC to cancel)"`.
  - Uniform line-by-line navigation: user can visit any line (whether or not it has a `file:line`); auto-select the first line matching `at <file>:<line>` on startup (falling back to line 0).
  - Controls: Up/Down (and Page Up/Down, Home/End) move selection and scroll vertically; Left/Right (and Shift+Left/Right) scroll horizontally; Esc cancels back to DOS; Enter on a matching line appends `ed --gotoline <line> "<path>"\n` (properly quoted/escaped, checking the 127-char `/sys/cmdqueue` limit) to `/sys/cmdqueue` and exits 0.
  - Extract pure `er_parse_loc` and `er_format_ed_cmd` helpers and unit-test them in `test_suite`.

- [x] **Standardize `/tmp/clipboard` (`DOS_CLIPBOARD_PATH`) & migrate `ed` clipboard (`lib/dos/include/dos_abi.h`, `disks/dos/install/ed/`, `docs/helpfiles/ed.txt`, `docs/helpfiles/dos.txt`):**
  - Define `DOS_CLIPBOARD_PATH "/tmp/clipboard"` in `dos_abi.h` and document the convention in `dos.txt` (zero `DOS_RAM`, zero syscalls; any tool can read/write it directly).
  - Switch `ed` copy/cut/paste (`c`, `x`, `v`) to stream directly to/from `/tmp/clipboard` using `ed_io_buf`, enabling cross-file cut/paste, removing the 32 KB `ed_clip_buf` `.bss` buffer (reclaiming 32 KB of TPA slack in `ed`), and lifting the 32 KB clipboard size cap.
- [x] **Add pure `ed_state` LRU cache & `ed_view_restore` helper (`disks/dos/install/ed/`, `disks/test_suite/`):**
  - Implement pure, zero-I/O `ed_state.h` / `ed_state.S`: fixed-format binary cache (`magic = "EDST"`, `version = 1`, `count <= 16`) holding up to 16 LRU entries of `{cursor_pos, top_pos, view_col, canonical_path[256]}` (~4.2 KB max).
  - Export `ed_state_init`, `ed_state_validate` (magic/version/count/size checks), `ed_state_serialized_size`, `ed_state_get` (lookup by canonical path), and `ed_state_put` (MRU upsert / LRU eviction).
  - Add `ed_view_restore(view, cur_pos, top_pos, view_col)` to `ed_view.S`: clamps `cur_pos` and `top_pos` to `tbuf_len`, snaps `top_pos` to its line start via `ed_line_start`, restores `view_col`, updates `desired_col`, and clears selection.
  - Add Tier 1 RAM-only unit tests (`ed_state_test.S` and `ed_view_restore` cases in `ed_view_test.S`) with ABI-trampoline & buffer-canary coverage in `test_suite`.
- [x] **Add `rev` (revert), `ed <file>` (file switch), and `/tmp/ed_state` view persistence to `ed` (`disks/dos/install/ed/`, `docs/helpfiles/ed.txt`):**
  - Replace `q` and `qq` with `rev` (reloads `<file>` from disk—allowed in `--readonly` mode as a disk reload—or clears buffer if new, resetting `dirty = 0`, undo history, and cursor/viewport to `(0, 0, 0)`); `Esc` remains the quit shortcut.
  - On a dirty file, `Esc` reports `"File has unsaved changes (s to save, rev to revert)"` and `ed <file>` refuses with the same save-or-revert guidance.
  - Wire `/tmp/ed_state` persistence (private to `ed`, documented in `ed.txt`) using `ed_state` + `ed_view_restore`: load on startup (`--gotoline` overrides saved position), and save on both `Esc` and `ed <file>` (including `--readonly`, skipping brand-new files never saved to disk; do not persist undo state or selection).
  - `ed <file>` (when clean) resolves `<file>` relative to the current file's parent directory, inherits `--readonly` when active, saves current view state to `/tmp/ed_state`, enqueues `ed [--readonly] "<abs_path>"\n` in `/sys/cmdqueue` (enforcing the 127-char limit via a testable `ed_format_switch_cmd` helper), and exits 0.
- [x] **Add pure modal `ls [dir]` directory browser to `ed` (`disks/dos/install/ed/`, `docs/helpfiles/ed.txt`):**
  - Command-bar `ls [dir]` opens a pure modal directory view (no command bar or edit/undo chords active while browsing): rows 0..57 listing (reverse-video highlight on selected row), row 58 reverse-video browsed directory path (or transient message), row 59 hint bar (`Enter: open  Esc: back`).
  - Bare `ls` starts in the parent directory of the currently edited file; optional `ls <dir>` resolves relative to that directory (not CWD).
  - Keep native OasisFS entry order (no sorting yet), capped at 128 entries (~7 KB `.bss`), with `../` at the top when not at `/`, trailing `/` on directories (left-aligned name, right-aligned file size at col 78; no horizontal scroll needed since OasisFS names <= 48 chars fit in 80 cols).
  - Controls: `Up`/`Down`, `Page Up`/`Page Down`, `Home`/`End` navigate; `Enter` on `../` or a directory navigates into it (allowed even when dirty); `Enter` on a file saves `/tmp/ed_state`, enqueues `ed [--readonly] "<abs_path>"\n` (inheriting `--readonly` via `ed_format_switch_cmd`) in `/sys/cmdqueue`, and exits 0 if clean (or shows `"Unsaved changes (Esc to return, then s or rev)"` on row 58 if dirty); `Esc` returns immediately to the edit viewport.
  - Unit-test `ed_cmd_parse` (`ls [dir]`), `ed_ls_format_row`, and `ed_ls_format_bar` in `ed_ui_test.S`.
- [ ] **Support `ed` (no file) and `ed <dir>` opening directly into the modal file browser (`disks/dos/install/ed/`, `docs/helpfiles/ed.txt`):**
  - Make `[path]` optional in `ed_parse_args` (still reject `--gotoline` without a file); `ed [--readonly]` with no path opens the modal browser on CWD.
  - When `[path]` resolves to an existing directory (including `/`), open the modal browser directly on that directory instead of failing with `"target is a directory"`.
  - In standalone browser mode, `Enter` on a file opens it via `/sys/cmdqueue` (inheriting `--readonly`), and `Esc` exits cleanly to DOS.

### OAXF Suggested Path & Interactive `dl`
- [ ] **Extend OAXF protocol with optional suggested path & `OAXF_CTRL_WAIT` (`lib/oaxf/`, `tools/oaxf_*.py`, `docs/helpfiles/oaxf-protocol.txt`, `docs/helpfiles/oaxf-api.txt`):**
  - Allocate a Start Packet flag bit (e.g., `OAXF_FLAG_HAS_PATH = 0x0001`) to carry an optional suggested destination path (relative or absolute); keep `flags == 0` 100% wire-compatible with v1 / BIOS bootloader (`oaxf_rx.S`).
  - Add non-terminal `OAXF_CTRL_WAIT` control byte so receivers can keep the sender's 5-second control timeout alive while waiting on interactive user prompts without losing dead-link detection.
  - Update `lib/oaxf`, `tools/oaxf_core.py`, `tools/oaxf_send.py`, `tools/oaxf_recv.py`, `tools/oasis_term.py`, `ul`, and tests/docs.
  - Auto-translate host vs. OasisFS extensions in `oaxf_send.py`, `oaxf_recv.py`, and `oasis_term.py` where appropriate (e.g., `.oasis32-<ext>` <-> `.<ext>` such as `.oasis32-pack` <-> `.pack`, `.oasis32-boot` <-> `.boot`, `.oasis32-font` <-> `.font`, and `.oasis32-exe` -> extensionless when suggesting an OasisFS path).
- [ ] **Optional `<path>` and interactive prompts in `dl` (`disks/dos/install/dl/`, `docs/helpfiles/dl.txt`):**
  - Make `<path>` optional on `dl` (and add `-f` to accept a suggested path without prompting):
    - CLI `<path>` provided: use it and ignore any OAXF suggestion.
    - No CLI `<path>` + OAXF suggests a path: print the target path (and overwrite note if applicable), send `OAXF_CTRL_WAIT` keepalives while prompting yes/no in the DOS response bar (unless `-f`).
    - No CLI `<path>` + no OAXF suggestion: notify the user and prompt for a destination path in the DOS response bar while sending `OAXF_CTRL_WAIT` keepalives.

---

## CLEANUPS: Drift, Hygiene & Minor Polish

Code drift, doc/code mismatches, naming inconsistencies, and small non-behavioral cleanups:

*(None currently.)*

---

## DECOMPOSITION: Subsystem Decomposition & Testability (Opportunistic)

Pull from these incrementally when actively modifying a subsystem (prioritizing active layers like `lib/oafs`, `lib/oaxf`, `launch.S`, and `syscall.S` over already-stable BIOS/UI code):

### `lib/oaxf` (Currently ZERO Automated Tests — Planned `oaxf_test` Tier 1 Suite)
- [ ] **Unit-test `_oaxf_crc16_update` (`oaxf_internal.S:41-70`)** — standard vectors, incremental chaining, `len == 0`, upper-16-bit masking.
- [ ] **Add pure framing + link-time I/O mock seam for self-contained RAM tests:**
  - Extract pure Start/Data packet encode/validate helpers (`"OAXF"` magic, `flags`, `pkt_len` bounds, CRC).
  - Isolate the ~3 UART/timer primitives (`tx_buf`, `rx_byte_timeout`, `time_us`) into `oaxf_io_bios.S` so `test_suite` can link a RAM-backed `oaxf_io_mock.S` instead—zero runtime overhead in DOS, while enabling scripted-byte-stream tests of multi-chunk transfers, 0-byte transfers, CRC → NAK → retry recovery, 16-bit `seq` wrap-around, timeouts, and peer cancels without a host-side script.
- [ ] **Decide on `internal/bios/src/oaxf_rx.S` duplication:** `oaxf_rx.S` (421 lines) is a near line-for-line duplicate of `lib/oaxf` and already uses only public `ecall`s. Either (a) add `oaxf_recv_begin_with_byte0` to `lib/oaxf` and share it, or (b) keep separate for BIOS/user build-boundary purity and share wire-format test vectors.
- [ ] **Drop unnecessary `ra` save/restore** on `ecall`-only leaf functions (`_oaxf_tx_buf`, `_oaxf_rx_byte_timeout`).

### `lib/oafs` (SD-Only Integration Tests; No Isolated Pure Unit Tests)
- [ ] **Extract pure validators & math for RAM-only unit testing:**
  - `_oafs_validate_superblock` from `oafs_disk_open` (`oafs_disk.S:82-120`).
  - `_oafs_validate_block_header` from `_oafs_read_block` (`oafs_internal.S:213-244`).
  - Unit-test existing `_oafs_validate_copy_str` (`oafs_internal.S:542-608`).
  - Isolate `oafs_file_seek` signed/unsigned target, wrap, and clamping math (`oafs_file.S:684-756, 798-808`).
- [ ] **Deduplicate internal invariants:**
  - Canonical Cursor Invariant check (copied 3× in `oafs_file.S:308-320, 466-481, 892-904`).
  - LBA range check (`data_lba <= lba < first_unchained_lba`, repeated ~8×).
- [ ] **Optional block-device ops seam / mock backend:** Allows fault injection (`OAFS_ERR_CORRUPT`, `ERR_IO`, `ERR_NO_DEVICE`) without wearing or corrupting a physical SD card.
- [ ] **Minor cleanups:** Remove redundant double `_oafs_validate_copy_str` call in `oafs_disk_set_label` (`oafs_disk.S:383-401`); evaluate replacing private `_oafs_streq` (`oafs_internal.S:622-640`) with `lib/strings:str_eq`; drop unnecessary `ra` save/restore on `_oafs_cache_read`/`_flush` when logging is disabled.

### `disks/dos` (Tight 64 KB RAM Budget)
- [ ] **Export syscall validators as zero-cost internal testable seams (`syscall.S:38-77`)** — `dos_validate_ro_cstr` and `dos_validate_exe_buf` are already pure leaves; unit-test wrap-around, `size == 0`, and `DOS_EXE_RAM_BASE - 1` boundaries.
- [ ] **Unit-test `dos_crc32_update` (`launch.S:44-64`)** — already a pure leaf.
- [ ] **Separate pure state mutations from VRAM rendering in interactive UI components:**
  - `prompt.S`: line-editor insert/backspace/delete + 16-entry circular history, duplicate suppression, draft save/restore, and busy/response prompt state.
  - `console.S`: 200-row scrollback ring buffer, pending-wrap (`col == 80`) semantics, and scroll-pinning math.
  - `ui.S:dos_ui_render_sep` (L46–123): pure 80-byte separator line formatter with left-truncation (`"..."`) testable with buffer canaries.
- [ ] **Code-size & duplication cleanups inside DOS:**
  - Replace `prompt.S:dos_streq` (L44–58) and `dos_strcpy_len` (L23–38) with `lib/strings` (`str_eq`, `str_copy`, already linked).
  - Deduplicate `cmd_format`/`cmd_unformat` `"yes"` confirmation and `dos_console_render` row-copy loop (`console.S:219-224` & `251-256`).
  - Remove dead/duplicate `.rodata` strings (`cmd.S` unused `str_unknown_cmd`; `disk.S`/`ui.S` duplicates).
  - Lower-priority pure seams: `cmd_format` flag parser and `dos_disk_poll` 5-state transition logic (`disk.S:167-253`).

### `internal/bios` (Currently ZERO Automated Tests)
- [ ] **`input.S` — Extract HID protocol & diff state machines:**
  - Extract pure `hid_feed_byte(state_ptr, byte)` from `input_uart1_irq_handler` (L193–275) so the UART1 ISR becomes a thin FIFO-drain loop.
  - Decouple `hid_process_kbd` (L319–490) from direct `TIMER0_BASE` MMIO pokes (return repeat action for ISR glue to apply) and pass `state_ptr` in `a0`.
  - Pass `a0 = state_ptr` to `hid_process_mouse` (L497–597, already 100% pure) and export as an internal testable seam.
  - Unit-test `input_kbd_keycode_to_ascii` (L923–957, already a pure leaf).
- [ ] **`bootloader.S` — Unit-test existing pure leaves & clean up duplication:**
  - Unit-test `boot_validate_header` (L996–1038), `boot_crc32` (L1076–1100), and `boot_memmove` (L1106–1131).
  - Replace 7 inline 8-instruction byte-copy loops with `boot_memmove`.
  - Remove dead unreferenced functions `boot_probe_sd` (L192–236) and `boot_serial_read_buf` (L1185–1230).
  - Consider factoring the shared arbitrary-chunk 32-byte header / sector accumulator between `boot_from_serial` and `boot_write_sd`.
- [ ] **`video.S` — Test pure sprite blitter in-place:**
  - `core1_draw_sprite_list` (L757–907) and `core1_rev16_pair_t6` (L915–949) are 100% pure with high clipping/flip/blend edge-case density. Test them in-place via a small trampoline that initializes pinned `s5`/`s11` and fake buffers—**do not** change their calling convention.
- [ ] **Minor BIOS cleanups:**
  - Consolidate identical `main.S:boot_text_puts` (L318–337) and `bootloader.S:boot_dvi_puts` (L1327–1345).
  - Add missing `.type`/`.size` directives to internal helpers in `oaxf_rx.S`.
  - Low priority: `text.S` 80×60 console state machine (`text_putc`, `text_scroll_up`/`down`) could be decoupled from hardcoded buffer addresses if we ever want isolated tests.

---

## MEMORY_SAVINGS: Additional Memory Savings (If Needed)

Optional DOS RAM reserves to pull from if 64 KB `DOS_RAM` slack gets tight again (currently **18,544 B / 28.3%** slack above the 4 KB minimum stack).

When working on RAM/code-size changes, be sure to use the build-time size reports (before and after) to give a breakdown of what savings were achieved in which areas.

- [ ] **Share transient `.bss` scratch buffers in DOS (~768 B reclaimable)**
  - `launch_io_buf` (512 B) + `launch_path_buf` (256 B) and `cmd_io_buf` (516 B) + `cmd_path_buf` (256 B) are never live simultaneously.
- [ ] **Revisit DOS scrollback buffer size (`dos_sb_buf`)**
  - Total DOS `.bss` is ~23.5 KB (`dos_sb_buf` alone is 16,000 B = 200 × 80 rows).
