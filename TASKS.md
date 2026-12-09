# Oasis32 In-Flight Task Tracking

This document tracks ongoing and upcoming engineering improvements,
testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features for Oasis32.

Our guiding priorities are Reliability/Testability first, RAM code size a
close second, runtime third, and code reuse a distant fourth.

**Completed-item hygiene:** Keep `[x]` items only while actively working on related subsystems or when they provide useful ramp-up context for upcoming tasks. Prune them once they stop adding orientation value—completed items burn context, go stale quickly, and obscure where we're heading.

*(For completed test-suite architecture and conventions, see `disks/test_suite/README.md`; for on-system docs conventions, see `AGENTS.md`.)*

## BUGS_AND_DRIFT: Latent Bugs & Validation Drift

Concrete bugs, drift, or overflow hazards spotted during codebase audit:

- [x] **OAFS directory-entry validation drift (`lib/oafs/src/oafs_dir.S`)**
  - Consolidated all 5 directory-entry scan/validation sites (`.Ldir_find_entry`, `oafs_dir_read`, `oafs_dir_create`, `oafs_dir_rename`, `oafs_dir_move`) into pure leaf helper `_oafs_validate_dir_entry` (`0` = tombstone, `1` = valid active entry with reserved flag bits `== 0` and `name[47] == 0`, `-22` = `OAFS_ERR_CORRUPT`), closing the missing reserved-flag check in `create`, `rename`, and `move`.
  - Added Tier 1 RAM-only unit test suite `lib/oafs/src/oafs_unit_test.S` (`test_oafs_unit`) wired into `disks/test_suite/`.
- [x] **SD CSD v1/v2 parser edge cases (`internal/bios/src/sd.S` → `sd_csd.S`)**
  - Extracted pure leaf `sd_parse_csd_sectors(csd16_ptr) -> sectors` into `internal/bios/src/sd_csd.S` (zero hardware headers), rejecting NULL, reserved `CSD_STRUCTURE >= 2` (Table 5-3), and CSD v1.0 `READ_BL_LEN` outside `9..11` (Table 5-8), and clamping CSD v2.0 `C_SIZE == 0x3FFFFF` to `0xFFFFFFFF`.
  - Added Tier 1 RAM-only unit tests in `internal/bios/src/sd_csd_test.S` (`test_sd_csd_unit`) wired into `disks/test_suite/`.
- [x] **32-bit unsigned wrap-around hazards in DOS (`disks/dos/launch.S`)**
  - Fixed `payload_size + 32` wrap-around via overflow-free `file_size - 32` subtraction and unified both boot-image (`"OA32"`) and DOS-executable (`"OAEX"`) header validation into pure leaf `dos_validate_img_header(hdr_ptr, file_size, is_exe)` (`lib/dos/src/dos_img_hdr.S`), with 20 Tier 1 unit tests in `lib/dos/src/dos_util_test.S`.
- [x] **OAFS default log level doc/code mismatch (`lib/oafs/`)**
  - Set `OAFS_DEFAULT_LOG_LEVEL` to `OAFS_LOG_NONE (0)` in `lib/oafs/include/oafs.h` (matching `oafs_log.S:11`) and documented the default in `docs/helpfiles/oafs-api.txt` so DOS and cold tools stay silent on serial unless a caller opts in via `oafs_set_log_level`.

---

## PAGED_HELP: Pager, Command Queue & Help System Completion

On-system docs (`docs/helpfiles/`) are bulk-imported into `/dos/helpfiles/` and `/dos/bin/help` currently streams topics to the console. Remaining steps to finish the interactive viewing pipeline:

- [ ] **`page` cold DOS executable text pager utility (`/dos/bin/page`, Unix `less`-style with optional wrapping)**
  - **CLI & pre-flight validation:** `page [--wrap | --wordwrap] <file>` *(note: revisit a shared CLI argument-parsing library across tools)*. Validate that `<file>` exists and is a regular file before disabling the DOS GUI; on error, print a message to the DOS console and exit non-zero.
  - **Wrapping modes:**
    - **Default (truncate):** Lines extend past column 80 with `Left`/`Right` horizontal scrolling.
    - **`--wrap`:** Hard-wrap by character at column 80.
    - **`--wordwrap`:** Wrap on whitespace at column 80.
  - **UI (80×60 text mode, DOS GUI disabled):**
    - **Rows 0–58 (59 rows):** Scrollable file viewport.
    - **Row 59 (reverse-video status bar):** Displays the filename argument verbatim as passed (`argv[1]`, not normalized) and byte position `N of M, Q%`, where `N` is the last visible byte on screen (so page 1 shows the percentage already on screen and EOF reaches `100%`) and `M` is total file size (via `oafs_file_stat`).
  - **Controls:** `Up`/`Down` (1 visual row), `Page Up`/`Page Down` (half screen), `Left`/`Right` (horizontal scroll in default mode), `Home`/`End` (top/bottom of file), `Esc` (quit and restore DOS GUI).
  - **Special character glyphs (all defined as configurable constants):** `\t` → `0x1A` (26, right arrow), `\r` → `0x19` (25, down arrow), `\n` → `0x1B` (27, left arrow at line end), other non-printable bytes → `'?'`.
  - **Streaming & backward paging:** Maintain a multi-block sliding RAM window (e.g., 32–64 KB) over `OAFS` so files larger than RAM are supported. When scrolling backward, scan back to the preceding `\n` within the window and wrap forward to determine exact visual-row breaks (falling back to the window boundary for pathologically long lines with no `\n`).
- [ ] **Add empty directories `/tmp` and `/bin` to the install filesystem**
  - Declare `/tmp` and `/bin` in `disks/dos/CMakeLists.txt` (`oasis32_add_install_bundle` `DIRS`) so `format`/`reinstall` ensures both standard directories exist on the user volume without touching any existing files inside them.
- [ ] **File-backed command queue (`/tmp/cmdq.txt`) in `Oasis32 DOS` (see `docs/future/Subprocess.md`)**
  - Standard queue file at `/tmp/cmdq.txt` (one fully resolved DOS command line per `\n`-terminated line; `<= 127` chars per line). Any DOS executable (e.g., a compiler chaining `asm` + `rm`, or a cold script runner) can create or append lines to `/tmp/cmdq.txt` at any time.
  - **Drain semantics:** Whenever a command/program completes (and the user volume is mounted), DOS checks for `/tmp/cmdq.txt`.
    - **On non-zero exit status:** Delete/clear `/tmp/cmdq.txt` and stop draining so a failed step (e.g., compile or assemble error) does not execute downstream commands.
    - **On zero exit status:** Pop the first non-empty line from `/tmp/cmdq.txt` (rewriting/shifting the remaining lines, or deleting `/tmp/cmdq.txt` once empty), echo/dispatch it through the normal DOS command executor, and repeat until the queue is empty.
  - **Safety & edge cases:** Missing or empty `/tmp/cmdq.txt` is a silent no-op; ignore blank/whitespace-only lines; guard against stale `/tmp/cmdq.txt` on fresh boot/mount (only drain after an interactive command executes, or delete/ignore on boot) and allow `Esc`/key abort between queued steps so a runaway queue can be interrupted without hardware reset.
- [ ] **Switch `/dos/bin/help` to tail-call delegate to `page` via `/tmp/cmdq.txt`**
  - Once `page` and `/tmp/cmdq.txt` are in place, update `/dos/bin/help` to enqueue `page /dos/helpfiles/<topic>.txt` in `/tmp/cmdq.txt` instead of streaming to the console so users can scroll freely beyond the console scrollback buffer.
- [ ] *(Future / stretch — not needed initially)* **Interactive topic hyperlinks in `help`**
  - Someday replace tail-call delegation to `page` with a dedicated `help` viewer that lets the user select/click `help <other_topic>` references as hyperlinks, with a "back to previous topic" history key.

---

## FEATURES: Feature & Tooling TODOs

- [x] **Remove `BIOS_SD_NARROW` (`0x45`) & rename public disk ABI (`BIOS_SD_*` → `BIOS_DISK_*`)**
  - Removed `BIOS_SD_NARROW` and LBA-window state (`BIOS_SD_LBA_BASE_ADDR`/`LIMIT_ADDR`), privatized `SD_FLAG_SDHC` inside `internal/bios/src/sd.S`, renamed `BIOS_BLK_SD`/`BIOS_SD_*`/`SD_SECTOR_SIZE`/`SD_STATUS_*` → `BIOS_BLK_DISK`/`BIOS_DISK_*`/`DISK_SECTOR_SIZE`/`DISK_STATUS_*`, renamed `include/ld/sd_payload.ld.S` → `include/ld/boot_image.ld.S`, and renamed `docs/helpfiles/bios-sd.txt` → `bios-disk.txt`.
- [ ] **`sysinfo` cold DOS executable (on-machine version & memory layout inspector)**
  - Implement `/dos/bin/sysinfo` as a cold executable on disk (0 bytes of resident DOS RAM for formatting/display code).
  - Expose a minimal read-only DOS info struct (~20–24 bytes of raw linker-computed symbols: `__text_end`, `__rodata_end`, `__bss_end`, `DOS_EXE_RAM_BASE`, DOS version—no strings) via a syscall; `sysinfo` queries BIOS version, DOS info/memory layout, and disk capacity and renders the summary.
- [ ] **Design expanded BIOS ABI calls for audio (`BIOS_BLK_AUDIO`, `0x60`–`0x6F`, see `docs/future/DigitalAudio.md`)**
  - Currently only `BIOS_AUDIO_TONE` (`0x60`, single square-wave piezo frequency) exists. Implement 8-bit PWM-DAC digital PCM playback (one-shot and/or streaming) per `docs/future/DigitalAudio.md`.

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

Optional DOS RAM reserves to pull from if 64 KB `DOS_RAM` slack gets tight again (currently **17,848 B / 27.2%** slack above the 4 KB minimum stack).

When working on RAM/code-size changes, be sure to use the build-time size reports (before and after) to give a breakdown of what savings were achieved in which areas.

- [ ] **Disable OAFS debug logging in DOS (~2.2 KB reclaimable)**
  - Kept compiled in for now so toggling `_oafs_log_level` doesn't shift memory layout while `OAFS` changes soak. Once soaked, defining `OAFS_DISABLE_LOGGING` for a non-logging `oasis32_oafs` target reclaims `oafs_log.S` (311 B) + 29 `.rodata.oafs_log.*` strings (734 B) + inline `OAFS_LOG0/1/2` expansions (~1.15–1.2 KB `.text`).
- [ ] **Share transient `.bss` scratch buffers in DOS (~768 B reclaimable)**
  - `launch_io_buf` (512 B) + `launch_path_buf` (256 B) and `cmd_io_buf` (516 B) + `cmd_path_buf` (256 B) are never live simultaneously.
- [ ] **Revisit DOS scrollback buffer size (`dos_sb_buf`)**
  - Total DOS `.bss` is ~23.5 KB (`dos_sb_buf` alone is 16,000 B = 200 × 80 rows).
