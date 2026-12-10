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

*(None currently.)*

---

## TEXT_EDITOR: Oasis32 Text Editor (`ed`)

A DOS executable (`disks/dos/install/ed/`, installed as `/dos/bin/ed`, 392 KB executable RAM window) built on top of `oasis32_textbuf` (`lib/textbuf/README.md`, `help textbuf-api`), using only public BIOS, DOS, and `lib/` ABIs.

### UX & Behavior Spec (In Progress)
* **Screen layout (80×60 text mode):**
  * Rows `0..57`: 58-row editable text viewport.
  * Row `58`: reverse-video status/separator bar — normally displays filename (plus dirty indicator) and cursor row/col; temporarily displays command feedback, cleared on the next keypress.
  * Row `59`: 1-row command prompt.
* **Line rendering & special characters (v1):**
  * **Horizontal scrolling (non-wrapping) for v1:** Each visual row is one logical line (`\n`-delimited), with `view_col` auto-scrolling horizontally to keep the cursor in view on cursor movement/edits (avoids `col == 80` wrap-pending / visual-vs-logical-row ambiguity; character wrapping can be added later if desired).
  * **Manual viewport scrolling (without moving logical cursor):** `Ctrl+Up`/`Ctrl+Down` scroll the viewport 1 row vertically (like DOS), and `Ctrl+Left`/`Ctrl+Right` scroll horizontally 1 column (`Shift+Ctrl+Arrows` scroll by 8 rows/cols) without moving the logical text cursor location. (Because `KEY_LCTRL` tap-to-toggle only fires on clean press+release with no intervening key, `Ctrl+Arrow` chords do not toggle focus.)
  * **Single-cell glyphs (1:1 byte-to-column):** `\n` ends a line; `\t` (`0x1A`), `\r` (`0x19`), and other non-printable bytes (`?`) render as single-cell glyphs matching `page`.
* **RAM budget (easily tunable compile-time constants):**
  * Initial split out of 392 KB executable RAM: **256 KB text slab** + **64 KB undo/redo history ring** (~72 KB remaining for code, clipboard, scratch, and stack).
* **Interaction model ("instantaneous ops in editor, command-then-Enter in command bar"):**
  * Minimize modifier chording and special modes.
  * **Tap Left Ctrl** (press + release, rollover-tolerant: if `L-Ctrl` is released before an overlapping key is released, treat as tap + key; only an enclosed `L-Ctrl` hold counts as a modifier chord) toggles focus between the edit panel and the command bar; the blinking hardware cursor moves to the active panel (no placeholder cursor in the inactive panel for now). Partial command-bar input is preserved when toggling focus away.
  * Short verbs (`s`, `q`, `dl`, etc.) and parameterized commands (`gl 55`, `f <pattern>`) share the uniform `tap L-Ctrl → command [args] → Enter` flow. `s` saves, `q` quits only if there are no pending changes (prints `"s to save or qq to discard changes"` if there are), `qq` quits even if there are pending changes without asking for confirmation. `Esc` from either panel behaves identically to `q` (clearing any partial command and returning focus to the edit panel).
  * **Consistent focus return:** `Enter` in the command bar always returns focus to the edit panel (even on errors or dirty `q`), keeping any status-bar feedback visible until the next keypress so finger muscle memory stays consistent.
* **Edit-window controls:**
  * Typing, Enter, Backspace, Delete; standard navigation (arrows, Home/End, Page Up/Down).
  * Selection via light Shift-chording (`Shift+Arrows`, `Shift+Home/End`, etc.), rendered in reverse video (stays visible while command bar has focus).
  * Modified cursor keys (initial experiment): `Alt+Left` = undo, `Alt+Right` = redo, `Alt+Up` = previous search match, `Alt+Down` = next search match (moving cursor to and selecting the match for the most recent `f <pattern>`).
  * Keyboard-first; mouse support deferred to a later milestone.
* **File lifecycle (single-file, like `fontedit`):**
  * Target filename passed on the command line and fixed for the session (no file switching or multi-buffer).
  * Existing regular file → loads for editing; non-existent file in an existing directory → starts empty and creates on save; non-editable target (directory, missing parent dir, etc.) → fails before entering fullscreen GUI.

### Architectural Guardrails (from `oasis32_textbuf`)
* Keep UI state (cursor, selection, viewport) outside the undo-managed arena; call `tbuf_checkpoint(buf, cur_pos)` only at top-level UI action boundaries; snap/scroll to `out_curspos` returned by `tbuf_undo` / `tbuf_redo`.
* Stay forward-compatible with a future disk-paged backing store: handle `< 0` (`ERR_IO`) on reads and undo/redo, anchor the viewport locally with `tbuf_peek_chunk` (avoid scanning from byte `0`), and gate edits on `TBUF_ERR_NO_SPACE`.

### Implementation Milestones (Proposed)
- [x] **Milestone 1 — Pure viewport & line-navigation core (Tier 1 unit-tested):** Decompose `tbuf`-backed line/column navigation (line start/end, prev/next line, `desired_col`, viewport scroll clamping anchored at `top_pos`, and whole-line byte range query) with zero BIOS/DOS/VRAM dependencies and full Tier 1 RAM tests.
- [x] **Milestone 2 — Interactive `textbuf` prototype MVP (no status/command bar yet):** Minimal fullscreen DOS executable wiring Milestone 1 + `oasis32_textbuf` with upfront file validation/load, typing/Enter/Backspace/Delete, arrows/Home/End/PgUp/PgDn, `Alt+Left`/`Alt+Right` undo/redo, and temporary prototype keys (e.g., `F2` delete-whole-line, `F5` save, `Esc` quit) to interactively validate `textbuf` on hardware.
- [x] **Milestone 3 — Status bar, command bar & tap-Left-Ctrl focus:** Extract & Tier-1-test the rollover-tolerant Left-Ctrl tap state machine, 1-row command-bar line editor (preserving draft on focus toggle) + command parser, and 80-byte status-bar formatter; wire rows `0..57` / `58` / `59` and core commands (`s`, `q`/`qq`, `gl <line>`, `dl`) with consistent `Enter` focus return to the edit panel.
- [x] **Milestone 4 — Selection & clipboard:** Add `sel_anchor` + `Shift+Nav` selection (reverse-video highlight), selection-replacing edits (single `tbuf_checkpoint` batch), in-RAM clipboard, and `c`/`x`/`v` commands with Tier 1 tests.
- [x] **Milestone 5 — Find & match navigation:** Extract & Tier-1-test forward/backward `tbuf_peek_chunk` pattern search; wire `f <pattern>` (case-insensitive) / `F <pattern>` (case-sensitive) with automatic backward fallback, `"Found match N chars forward/backward"` status feedback, and `Alt+Up` / `Alt+Down` match navigation + selection.
- [x] **Milestone 6 — Command history:** Add DOS-style command history in the command bar (`ED_CMD_HIST_ENTRIES = 16` internal ring buffer, non-wrapping `Up`/`Down` navigation: `Up` clamps at oldest, `Down` stops at live draft; records all non-empty/non-whitespace commands including typos/unknowns while skipping consecutive exact duplicates; preserves draft on first `Up`, places cursor at end of recalled/restored line, preserves browsing state across focus toggle, resets browsing on `Enter`/`Esc`), implemented as pure `ed_hist_*` routines in `ed_ui.S` with Tier 1 unit tests in `ed_ui_test.S`.
- [ ] **Milestone 7 — Docs & polish:** Finalize RAM budget/edge cases, add `docs/helpfiles/` entry, and update `commands.txt` / `toc.txt`. *(Mouse support deferred to a future milestone.)*
- [ ] **Milestone 8 — Read-only mode & subsume `page`:** Add `--readonly` flag to `ed`, delete `page` entirely, and update `help` to command-queue-chain to `ed --readonly <file>`.

---

## CLEANUPS: Drift, Hygiene & Minor Polish

Code drift, doc/code mismatches, naming inconsistencies, and small non-behavioral cleanups:

- [ ] **`ed.S`: Defer `ed_cmd_clear` until after command dispatch** — removes the pre-clear pattern-copy ordering dependency in `.Lcmd_exec`.
- [ ] **`ed.S`: Refresh top-of-file header comment** — bring the controls/commands list in `disks/dos/install/ed/ed.S` up to date with `c`/`x`/`v`, `f`/`F`, `Esc`, `Shift+Nav`, and `Alt+Up/Down`.

---

## TEST_HARDENING: Assembly Test Suite Hardening & API Contract Alignment

Remaining non-test-only / deferred items from the black-box audit of all 16 `*_test.S` files (all pure-test Priority 1, Priority 2, and Priority 3 items have been implemented and verified via `disks/test_suite`):

- [ ] **`page_layout_test.S`: Verify word-wrap trailing padding (`cols 76..79`) & missing modes** (`disks/dos/install/page/page_layout_test.S:237-248, 348-399`) *(Skip if `TEXT_EDITOR` Milestone 8 deletes `page` first.)*
  - Word-wrap row 0 never checks cols `76..79 == ' '` (speculative-write rewind bugs pass). Also poison `pl_ut_out80` between tests and add `'\t'` word-wrap delimiter (`page.txt:20`), lines > 80 chars in `PAGE_MODE_TRUNCATE`, and `0x00`/`0x80..0xFF` non-printables (keep `page_format_status` checks semantic rather than full-row golden).
- [ ] **Resolve `path_resolve` aliasing contradiction** (`lib/path/src/path_test.S:448-477` vs. `docs/helpfiles/paths-api.txt:57-58`)
  - `paths-api.txt` explicitly forbids `dst_buf` overlapping `base_abs_cstr` or `path_cstr`, yet `path_test.S` tests and asserts both. Decide whether to guarantee aliasing in `paths-api.txt` (and `path.h`) or remove/tag the white-box tests.
- [ ] **Create `lib/dos/include/dos_util.h` & document register/edge-case contracts:**
  - Declare `oasis32_dos_util` functions (`dos_util_*`, `dos_validate_img_header` with symbolic status codes instead of magic `0..4`, `dos_cmdq_pop_line`) in `lib/dos/include/dos_util.h`.
  - Document function register signatures and `out == NULL` dry-run modes in `disks/dos/install/ed/ed_ui.h` and `ed_view.h` (without freezing volatile status-bar column spacing).
  - Align `lib/oafs/include/oafs.h` with `docs/helpfiles/oafs-format.txt` §6 (`OAFS_BLOCK_DATA_SIZE` / `OAFS_ENTRY_SIZE` are currently only in `oafs_internal.h`, forcing `oafs_sd_test.S` to duplicate them) and document `oafs_file_write` partial-write-on-`NO_SPACE` semantics in `docs/helpfiles/oafs-api.txt`.
  - Document `str_eq` NULL handling, `str_copy`/`str_u32_to_dec` error & truncation guarantees, and adjacent-quote joining in `lib/strings/include/strings.h`; document byte-alignment support in `lib/font/include/font_format.h` / `font-format.txt`.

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

### `disks/dos` (Currently ZERO Automated Tests; Tight 64 KB RAM Budget)
- [x] **Unify & test boot/executable header validation (`launch.S` → `lib/dos/src/dos_img_hdr.S`)** — unified into pure leaf `dos_validate_img_header` with Tier 1 unit tests in `dos_util_test.S`.
- [ ] **Extract & test `argv` arena + 16-byte `user_sp` layout math (`launch.S:485-510, 554-579`)** — high blast radius (stack alignment & payload overlap).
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
- [x] **`sd.S` — Extract CSD parser:** Extracted pure leaf `sd_parse_csd_sectors` into `internal/bios/src/sd_csd.S` with Tier 1 unit tests (`sd_csd_test.S`) and fixed all CSD v1/v2 edge cases.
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

Optional DOS RAM reserves to pull from if 64 KB `DOS_RAM` slack gets tight again (currently **18,640 B / 28.4%** slack above the 4 KB minimum stack).

When working on RAM/code-size changes, be sure to use the build-time size reports (before and after) to give a breakdown of what savings were achieved in which areas.

- [ ] **Share transient `.bss` scratch buffers in DOS (~768 B reclaimable)**
  - `launch_io_buf` (512 B) + `launch_path_buf` (256 B) and `cmd_io_buf` (516 B) + `cmd_path_buf` (256 B) are never live simultaneously.
- [ ] **Revisit DOS scrollback buffer size (`dos_sb_buf`)**
  - Total DOS `.bss` is ~23.5 KB (`dos_sb_buf` alone is 16,000 B = 200 × 80 rows).
