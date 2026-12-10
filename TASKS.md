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
- [ ] **Milestone 6 — Command history:** Add DOS-style circular command history in the command bar (`Up`/`Down` to recall previous commands, preserving current draft), with Tier 1 unit tests.
- [ ] **Milestone 7 — Docs & polish:** Finalize RAM budget/edge cases, add `docs/helpfiles/` entry, and update `commands.txt` / `toc.txt`. *(Mouse support deferred to a future milestone.)*
- [ ] **Milestone 8 — Read-only mode & subsume `page`:** Add `--readonly` flag to `ed`, delete `page` entirely, and update `help` to command-queue-chain to `ed --readonly <file>`.

---

## CLEANUPS: Drift, Hygiene & Minor Polish

Code drift, doc/code mismatches, naming inconsistencies, and small non-behavioral cleanups:

- [ ] **`ed.S`: Defer `ed_cmd_clear` until after command dispatch** — removes the pre-clear pattern-copy ordering dependency in `.Lcmd_exec`.
- [ ] **`ed.S`: Refresh top-of-file header comment** — bring the controls/commands list in `disks/dos/install/ed/ed.S` up to date with `c`/`x`/`v`, `f`/`F`, `Esc`, `Shift+Nav`, and `Alt+Up/Down`.

---

## TEST_HARDENING: Assembly Test Suite Hardening & API Contract Alignment

Findings from a black-box audit of all 16 `*_test.S` files against their public headers and `docs/helpfiles/` (without inspecting implementation `.S` files). Grouped by priority so any item can be picked up independently.

### Priority 1 — Bug-Hiding & "Cheating" Tests (Pass Even When Broken)
- [ ] **`opring_test.S`: Add overlapping circular arc-slide tests & verify stationary side** (`lib/textbuf/src/opring_test.S:406-955`)
  - All 4 arc-slide tests (Sections 5A, 5B, 7A, 7B) slide a `12 B` arc across a `12 B` `gap_far` (zero overlap), so a slide loop copying in the wrong direction passes all 4 tests. Add cases with `gap_far < arc_len` (e.g., 20 B arc slid by 6 B) for both S0 CCW and S1 CW, including across ring wrap, and verify the stationary side and newly pushed `OP_INS_RANGE` in 7A/7B.
- [ ] **`sd_csd_test.S`: Populate realistic non-zero adjacent bits in CSD v1.0 vectors** (`internal/bios/src/sd_csd_test.S:86-131`)
  - Tests 7–9 zero all neighboring fields in shared bytes (`csd[5][7:4]` `CCC`, `csd[6][7:2]` `READ_BL_PARTIAL` — always `1` on real SDSC cards, `csd[8][5:0]`, `csd[9][7:2]`, `csd[10][6:0]`), so omitting `& 0x0F` / `& 0x03` masks passes 100% of tests while failing on real SDSC cards. Set non-zero/realistic neighboring bits in v1.0 vectors (and `csd[0]` low bits), and also test v1.0 unaligned `+1`, `READ_BL_LEN = 15`, min valid shift (4 sectors), and v2.0 SDXC min (`0x00FFFF`).
- [ ] **`font_test.S`: Poison buffer before `font_write_header` & assert payload untouched** (`lib/font/src/font_test.S:39-96`)
  - Because `font_test_buf` is `.bss`-zeroed, `dst[6]` is already `0` before every single `font_write_header` call (10.2, 10.4 `+1`, 10.4 restore), so failing to zero reserved byte `[6]` passes silently. Pre-fill `font_test_buf[0..15]` with `0xAA` before 10.2, assert bytes `[0..7]` match the header and `[8] == 0xAA`, and add `0xFFFFFFFF` length / `version == 0xFF` checks for `font_validate_buf`.
- [ ] **`oafs_sd_test.S`: Fix misdirected cross-dir `EXISTS` and vacuous `NO_SPACE` no-leak assertions** (`lib/oafs/src/oafs_sd_test.S:1299-1311, 2284-2289`)
  - Phase 10.4 (`str_p10_exists`) calls `oafs_dir_move(file_b, "h.txt", file_b, "sub_mv")` (`src_dir == dst_dir`, exercising rename instead of cross-dir move) — test cross-dir `OAFS_ERR_EXISTS` between distinct dirs.
  - Phase 5.5 (`str_p5_5_noleak`) asserts `total_free == 0` when `total_free` was already `0` prior to the failing `oafs_dir_create` — test with 1 free block remaining when `dir_create` needs 2 blocks (1 file + 1 dir growth) and assert `total_free` remains `1`.
  - Also read back `reuse1`/`reuse2` in Phase 3.4 (L1037–1057) and check `oafs_file_tell` in Phase 2.5 zero-length read/write (L653–670).
- [ ] **`dos_tools_test.S`: Harden Tier 3 script harness (`t3_next_line`) & script assertions** (`lib/dos/src/dos_tools_test.S:115-130, 198-203, 344-377, 469-584`)
  - `t3_next_line` treats `'\n'` and `NUL` identically, strips `'\r'` from *actual* captured output (`t3_cap_buf`), and silently truncates lines >= 255 B — hiding missing trailing newlines, stray `\r` bytes, and long-line mismatches. Separate script-reading from captured-output verification (only strip `\r` from `.script` files, distinguish missing final `\n`, fail on >= 255 B truncation, and don't let empty actual output skip expected blank/`#` lines).
  - Clarify or remove `cd`/`pwd` error tests in `lib/dos/tests/03_errors.script` (currently testing runner-local `t3_cmd_cd`/`t3_cmd_pwd` stubs rather than DOS built-ins).
  - In `lib/dos/tests/04_recursive_multi.script:70-77`, assert that `del1.txt` was actually deleted during the fail-fast `rm del1.txt /missing keep.txt` test.
- [ ] **`glob_test.S`: Test `glob_has_wildcard` with `'*'` at index > 0 & trailing `'*'` in `glob_match`** (`lib/glob/src/glob_test.S:40-46, 51-173`)
  - Both positive `glob_has_wildcard` inputs (`"*"`, `"*.txt"`) place `'*'` at byte 0, so a non-looping `str[0] == '*'` bug passes. Add `"a*b"`, `"foo*"`, plus `glob_match` trailing `'*'` (`"foo*"`, `"a*b*"`), middle `'**'`, `(NULL, NULL)`, case sensitivity, high-bit bytes (`0x80..0xFF`), and false-prefix backtracking (`"*ab"` vs `"abxab"`/`"abxac"`).
- [ ] **`tbuf_test.S`: Verify `tbuf_checkpoint` in-place update & stop masking negative `tbuf_redo` errors** (`lib/textbuf/src/tbuf_test.S:278-298, 346-355, 409-423, 525-533`)
  - Section 3 calls `tbuf_checkpoint(99)` then `tbuf_checkpoint(77)` with no intervening edit before `tbuf_undo`, so `77` is never observed — perform an edit after `tbuf_checkpoint(77)` and assert `tbuf_undo` returns `out_curspos == 77`.
  - Section 7 redo loop exits on `bnez a0` instead of checking `TBUF_UNDO_EMPTY` (silently passes on negative errors).
  - Section 4 `-ENOSPC` should assert document contents remain `"ABCD"`; Section 5 80-byte undo should verify the full 90-byte doc (not just 3 spot-checked bytes, which skip chunk boundary byte 69).
- [ ] **`ed_ui_test.S` & `ed_view_test.S`: Replace sparse/unpoisoned checks and close comment-claimed gaps** (`disks/dos/install/ed/ed_ui_test.S:222-380`, `ed_view_test.S:236-395, 554-632`)
  - `ed_ui_test.S`: Poison `ed_ui_ut_fmsg` / `ed_ui_ut_out80` before calls and use `test_assert_streq` / full-row checks (currently `ed_fmt_find_msg` backward checks 1 byte on an unpoisoned buffer, `ed_format_status` checks 2–3 bytes, `ed_cmd_render` at max len 77 checks 0 bytes, and `ed_focus_feed` skips several `a0`/`a1` checks). Add `dirty == 0` test for `ed_format_status`.
  - `ed_view_test.S`: Actually test the behaviors claimed in comments at L386 (in-range mid-line `top_pos` re-sanitization, not just `top_pos = 999`) and L554 (`ed_view_render_row_sel` with `view_col > 0` and backward selection); assert `a0 == ERR_OK` across §§4–5 and verify `ed_ut_out` + `a1` (`has_next`) on `render_row_sel`.
- [ ] **`page_layout_test.S`: Verify word-wrap trailing padding (`cols 76..79`) & full status bar** (`disks/dos/install/page/page_layout_test.S:237-248, 348-399`) *(Skip if `TEXT_EDITOR` Milestone 8 deletes `page` first.)*
  - Word-wrap row 0 never checks cols `76..79 == ' '` (speculative-write rewind bugs pass); `page_format_status` large-file test checks only 3 of 80 bytes (`"25%"`). Also add `'\t'` word-wrap delimiter (`page.txt:20`), lines > 80 chars in `PAGE_MODE_TRUNCATE`, `0x00`/`0x80..0xFF` non-printables, and buffer poisoning between tests.
- [ ] **Minor overfitting fixes in `dos_util_test.S`, `strings_test.S`, `path_test.S`, `glob_sd_test.S`, `oafs_unit_test.S`:**
  - `dos_util_test.S`: Assert `a1 == 15` and string contents on `dos_cmdq_pop_line` exact-fit (L454–459); isolate `load_addr` vs `entry_addr` in subtest 5.11 (L365–374) and reset `dos_ut_hdr` per subtest.
  - `strings_test.S`: Poison `stest_buf` and check `stest_buf[0] == 0` on `""` with `out_size == 1` (L625–637); assert `"foo"` at L483–490; add `'a'` to `str_toupper` input; test asymmetric bad hex (`\x1G`, `\xG1`) instead of only `\xGG`.
  - `path_test.S`: Assert `comp_buf[0] == 0` on `path_next_component("")` (L585–590, poisoned first), assert string contents on 47-char component (L615–627), and assert `a1` on `"//a///b//"`.
  - `glob_sd_test.S`: Assert `g_out == "/"` and second `glob_next == 0` in T1 literal `/` (L235–249); test `PATH_ERR_TOO_LONG` on a wildcard match (not only literal path).
  - `oafs_unit_test.S`: Populate non-zero `head_lba` in valid active-entry fixtures (1.4–1.6, L69–115) so they satisfy `oafs-format.txt` §3 Invariant 1, and clear `name` between 1.6 and 1.7–1.11.

### Priority 2 — Untested Public Functions & High-Value Semantic Gaps
- [ ] **`lib/textbuf` untested public functions & edge cases:**
  - `opring_test.S`: Add tests for **`opring_clear_side`** and **`opring_has_multi_batches`** (both currently never called despite header comment), `opring_write_bytes`/`read_bytes` chaining (`a0 = next_ring_off`), `opring_evict_far_batch` on `OP_DEL_RANGE`/`OP_INS_BYTE`/>2-op batches, `opring_peek_near` on all opcodes, and `opring_push_ins_range_reserve` `len + 10` u32 wrap.
  - `tbuf_test.S`: Add tests for **`tbuf_clear`**, **`tbuf_free`**, and **`tbuf_peek_chunk`** (all currently never called), `tbuf_init` error/zero-cap cases, implicit & lone checkpoint on empty Undo, `tbuf_redo` empty contract (`a1 == cur_pos`), oversized Doing-mode `tbuf_delete`, `tbuf_insert` `-ENOSPC`, and dst-side eviction during Undo/Redo.
  - `gapbuf_test.S`: Add `0x80..0xFF` and `0x00` byte tests (catches `lb` sign-extension in `gapbuf_byte_at`), assert `peek_chunk` returns longest contiguous run (at most 2 chunks) and `a1 == 0` on EOF/error, and cover `ERR_INVALID_ARG` / `len == 0` / `NULL` paths.
- [ ] **`lib/dos` untested helpers & tool edge cases:**
  - `dos_util_test.S`: Add unit tests for `dos_util_putc`, `dos_util_print_u32`, `dos_util_open_path`, and `dos_util_print_err`; cover `dos_validate_img_header` non-zero reserved bytes, DOS exe `payload_size == 0` / truncated / upper-RAM wrap / odd `entry_addr` / `a2` & `a4` outputs, and `OAFS_ERR_NOT_OAFS` vs `PATH_ERR_TOO_LONG` (`-16`) collision.
  - `dos_tools_test.S`: Add Tier 3 coverage for `ls -l` `'x'` executable indicator (`"OAEX"` magic), `cat` >512 B streaming & embedded NUL-to-space, `rmdir /`, `mv` dir/file collision matrix (`mv dir file`, `mv dir existing_dir`, `mv file existing_dir`), `yield_fn`/`set_busy_fn` callback checks, and read-only / disk-full volume states.
- [ ] **`lib/oafs`, `lib/glob`, `lib/path`, `ed_view` semantic gaps:**
  - `oafs_sd_test.S`: Add `oafs_dir_move` to Phase 6 invalid-arg sweep + descendant/cross-volume/`OAFS_FLAG_DIR` checks; add partial read at EOF, mid-file overwrite extending past EOF, truncate at `496`/EOF, `file_stat` cursor preservation, `dir_read(name_buf=0)` on non-empty dir, and volume-boundary sentinel checks.
  - `glob_sd_test.S`: Assert `a3` (`head_lba`) and wildcard `a1`/`a2` outputs; add leaf wildcard matching *both* files and dirs (claimed at L10), `/top.txt/*` (literal prefix hitting file), and `oafs_dir_move` mutation safety.
  - `path_test.S`: Test `path_resolve` with invalid `base_abs` + valid absolute `path` (`paths-api.txt:56` requires validating `base_abs` even when `path` is absolute) and `path_validate` > `PATH_MAX` (255).
  - `ed_view_test.S`: Add `ed_find_backward` miss (`ERR_EMPTY`) and invalid-arg tests, `ensure_visible` scroll-up, `cursor_screen` below/right-of viewport, and `ed_view_init` post-condition checks.

### Priority 3 — API / Header Contract Gaps & Unnecessary Reaching Under the Covers
- [ ] **Resolve `path_resolve` aliasing contradiction** (`lib/path/src/path_test.S:448-477` vs. `docs/helpfiles/paths-api.txt:57-58`)
  - `paths-api.txt` explicitly forbids `dst_buf` overlapping `base_abs_cstr` or `path_cstr`, yet `path_test.S` tests and asserts both. Decide whether to guarantee aliasing in `paths-api.txt` (and `path.h`) or remove/tag the white-box tests.
- [ ] **Resolve `glob_next` ordering assumption** (`lib/glob/src/glob_sd_test.S:300-470` vs. `docs/helpfiles/glob-api.txt`)
  - T3/T4/T7 assert exact match order not guaranteed by `glob-api.txt`. Either document DFS directory-entry order in `glob-api.txt` or assert unordered set membership via bitmask (as `oafs_sd_test.S` P3.2 does).
- [ ] **Create `lib/dos/include/dos_util.h` & document internal/tool header contracts:**
  - Declare `oasis32_dos_util` functions (`dos_util_*`, `dos_validate_img_header` with symbolic status codes instead of magic `0..4`, `dos_cmdq_pop_line`) in `lib/dos/include/dos_util.h`.
  - Document function prototypes, register contracts, `out == NULL` dry-run modes, and formatting contracts in `disks/dos/install/ed/ed_ui.h`, `ed_view.h`, and `disks/dos/install/page/page_layout.h` (if kept).
  - Align `lib/oafs/include/oafs.h` with `docs/helpfiles/oafs-format.txt` §6 (`OAFS_BLOCK_DATA_SIZE` / `OAFS_ENTRY_SIZE` are currently only in `oafs_internal.h`, forcing `oafs_sd_test.S` to duplicate them) and document `oafs_file_write` partial-write-on-`NO_SPACE` semantics in `docs/helpfiles/oafs-api.txt`.
  - Document `str_eq` NULL handling, `str_copy`/`str_u32_to_dec` error & truncation guarantees, and adjacent-quote joining in `lib/strings/include/strings.h`; document byte-alignment support in `lib/font/include/font_format.h` / `font-format.txt`.
- [ ] **Clean up small unnecessary test-site leaks:**
  - `gapbuf_test.S:55`: Pass `cap` in `a3` to `verify_matches_oracle` instead of reading `GAPBUF_OFF_CAP(s0)` directly.
  - `ed_view_test.S:597-632`: Use `TEXT_ATTR_NORMAL`/`TEXT_ATTR_REVERSE` from `abi/devices.h` instead of magic `0`/`1`.
  - `dos_util_test.S:316-393`: Use `DOS_EXE_HEADER_OFF_*` instead of `BOOT_HEADER_OFF_*` in DOS exe subtests.
  - `tbuf_test.S:472-537`: Explicitly comment Section 7's `hist_cap = 48` -> exact `3` undos/redos as a white-box test tied to current op encoding (or make it assert monotonic eviction without hardcoding `3` ahead of future peephole collapsing).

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
