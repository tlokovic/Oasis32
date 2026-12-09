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

- [ ] **Control-character escape syntax in DOS shell or `touch` (`\n`, `\t`, etc.)**
  - Currently `str_tokenize_next` performs shell-style literal backslash escaping (`\x` → `x`, so `\n` becomes `n`). Consider adding `$'...'` ANSI-C quoting in the tokenizer or a `-e` flag in `touch` when multi-line inline strings are needed.

---

## CLEANUPS: Drift, Hygiene & Minor Polish

Code drift, doc/code mismatches, naming inconsistencies, and small non-behavioral cleanups:

*(None currently.)*

---

## PAGED_HELP: Pager, Command Queue & Help System Completion

On-system docs (`docs/helpfiles/`) are bulk-imported into `/dos/helpfiles/` and `/dos/bin/help` currently streams topics to the console. Remaining steps to finish the interactive viewing pipeline:

- [x] **`page` pure layout, wrapping & status-bar core (`disks/dos/install/page/page_layout.S` + Tier 1 unit tests)**
  - Pure zero-I/O, zero-`.bss` routines testable in `disks/test_suite` Tier 1:
    - `page_render_row(buf, buf_len, row_start, mode, hscroll, out_row80)` -> `next_row_offset` (`truncate`, `--wrap`, `--wordwrap`; `\n` ends line without drawing a glyph and an immediately following `\n` after an exact 80-col wrapped row is consumed; `\t` → `0x1A`, `\r` → `0x19`, other non-printable → `'?'`).
    - `page_prev_row(buf, buf_len, row_start, mode)` -> `prev_row_offset` (scans back to preceding `\n` and wraps forward to find exact previous visual-row start).
    - `page_format_status(out_row80, filename_cstr, shown_bytes, total_bytes)` (verbatim filename with left/right truncation, overflow-safe `N of M, Q%`, `0 of 0, 100%` for 0-byte files).
  - Add Tier 1 unit tests (`page_layout_test.S`) wired into `disks/test_suite/`.
- [x] **`page` cold DOS executable text pager utility (`/dos/bin/page`, Unix `less`-style with optional wrapping)**
  - **CLI & pre-flight validation:** `page [--wrap | --wordwrap] <file>`. Validates that `<file>` exists and is a regular file before disabling the DOS GUI; on error, prints a message to the DOS console and exits non-zero.
  - **Wrapping modes:**
    - **Default (truncate):** Lines extend past column 80 with `Left`/`Right` horizontal scrolling (`1` col per press; `Shift+Left`/`Shift+Right` `8` cols).
    - **`--wrap`:** Hard-wrap by character at column 80.
    - **`--wordwrap`:** Wrap on whitespace at column 80.
  - **UI (80×60 text mode, DOS GUI disabled):**
    - **Rows 0–58 (59 rows):** Scrollable file viewport. Standard `less` EOF clamping (stop scrolling down once the last visual row reaches row 58; `<= 59`-row files do not scroll).
    - **Row 59 (reverse-video status bar):** Displays the filename argument verbatim as passed (not normalized) and byte position `N of M, Q%`, where `N` is the last visible byte on screen (`0 of 0, 100%` for 0-byte files; EOF reaches `100%`) and `M` is total file size (via `oafs_file_stat`).
  - **Controls:** `Up`/`Down` (1 visual row), `Page Up`/`Page Down` (half screen), `Left`/`Right` (`1` col; `Shift+Left`/`Right` `8` cols in default mode), `Home`/`End` (top/bottom of file), `Esc` (quit and restore DOS GUI).
  - **Special character glyphs (configurable constants in `page_layout.h`):** `\n` ends line (no visible glyph so 80-col helpfiles don't wrap onto extra lines), `\t` → `0x1A` (26, right arrow), `\r` → `0x19` (25, down arrow), other non-printable bytes → `'?'`.
  - **Streaming & backward paging:** Maintain a multi-block sliding RAM window (e.g., 32–64 KB) over `OAFS` so files larger than RAM are supported, delegating visual-row breaks to `page_layout.S`.
- [x] **Add empty directories `/tmp` and `/bin` to the install filesystem**
  - Declared `/bin` and `/tmp` in `disks/dos/CMakeLists.txt` (`oasis32_add_install_bundle` `DIRS`) and updated `docs/helpfiles/reinstall.txt`.
- [x] **File-backed command queue (`/sys/cmdqueue`) in `Oasis32 DOS` (see `docs/future/Subprocess.md`)**
  - Add `/sys` to the install volume (`disks/dos/CMakeLists.txt` `DIRS`) and standardize the queue path at `/sys/cmdqueue` (`DOS_CMDQUEUE_PATH` in `dos_abi.h`; one fully resolved DOS command line per `\n`-terminated line; `<= 127` chars per line). Any DOS executable (e.g., `help`, a compiler chaining `asm` + `rm`, or a cold script runner) can create or append lines to `/sys/cmdqueue` at any time.
  - **Drain semantics:** Whenever a command/program completes (and the user volume is mounted), DOS checks for `/sys/cmdqueue`.
    - **On non-zero exit status:** Delete/clear `/sys/cmdqueue` and stop draining so a failed step (e.g., compile or assemble error) does not execute downstream commands.
    - **On zero exit status:** Pop the first non-empty line from `/sys/cmdqueue` (rewriting/shifting the remaining lines, or deleting `/sys/cmdqueue` once empty), echo/dispatch it through the normal DOS command executor, and repeat until the queue is empty.
  - **Safety & edge cases:** Missing or empty `/sys/cmdqueue` is a silent no-op; ignore blank/whitespace-only lines; clear any stale `/sys/cmdqueue` on fresh boot/mount and only drain after an interactive command executes; allow `Esc` key abort between queued steps so a runaway queue can be interrupted without hardware reset.
- [ ] **Switch `/dos/bin/help` to tail-call delegate to `page` via `/sys/cmdqueue`**
  - Once `page` and `/sys/cmdqueue` are in place, update `/dos/bin/help` to enqueue `page /dos/helpfiles/<topic>.txt` in `/sys/cmdqueue` instead of streaming to the console so users can scroll freely beyond the console scrollback buffer.
- [ ] *(Future / stretch — not needed initially)* **Interactive topic hyperlinks in `help`**
  - Someday replace tail-call delegation to `page` with a dedicated `help` viewer that lets the user select/click `help <other_topic>` references as hyperlinks, with a "back to previous topic" history key.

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

Optional DOS RAM reserves to pull from if 64 KB `DOS_RAM` slack gets tight again (currently **18,836 B / 28.7%** slack above the 4 KB minimum stack).

When working on RAM/code-size changes, be sure to use the build-time size reports (before and after) to give a breakdown of what savings were achieved in which areas.

- [ ] **Share transient `.bss` scratch buffers in DOS (~768 B reclaimable)**
  - `launch_io_buf` (512 B) + `launch_path_buf` (256 B) and `cmd_io_buf` (516 B) + `cmd_path_buf` (256 B) are never live simultaneously.
- [ ] **Revisit DOS scrollback buffer size (`dos_sb_buf`)**
  - Total DOS `.bss` is ~23.5 KB (`dos_sb_buf` alone is 16,000 B = 200 × 80 rows).
