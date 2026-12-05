# Oasis32 Future Work & Cleanup Roadmap

This document tracks cross-cutting engineering improvements, testability/decomposition refactorings, code-size optimizations, and latent bugs discovered across the codebase.

**Guiding priorities:** **Reliability/Testability > Code Size (512 KB RAM total; 64 KB DOS budget) >> Code Reuse.**

**Recommended foundation sequence** (tackle incrementally, with manual verification after each step):
1. **Build/ELF hygiene + DOS guard** (Section 2): Per-function `.text.<name>` sections, `-Wl,--gc-sections`, DOS 64 KB linker assert, and build-time size reporting. Enables clean linking of isolated DOS/BIOS seams into tests and immediately frees DOS RAM.
2. **Unified `disks/test_suite` foundation** (Section 3): Evolve `disks/oafs_test` into a single two-tier test disk image with a shared harness (ABI trampoline, buffer canaries, swappable BIOS/DOS output sink).
3. **Latent bugs & incremental subsystem side-quests** (Sections 1 & 4): Fix the 4 latent bugs, then extract and test one subsystem seam at a time.

---

## 1. Latent Bugs & Edge-Case Hazards (Fix Soon)

Concrete bugs, drift, or overflow hazards spotted during codebase audit:

- [ ] **OAFS directory-entry validation drift (`lib/oafs/src/oafs_dir.S`)**
  - Active directory entry validation is duplicated 4× (`.Ldir_find_entry:90-98`, `oafs_dir_read:199-207`, `oafs_dir_create:442-454`, `oafs_dir_rename:822-827`) and has already drifted: `oafs_dir_create` and `oafs_dir_rename` omit the reserved-flag check (`~(OAFS_FLAG_USED | OAFS_FLAG_DIR)`) that the other two perform. Consolidate into one helper.
- [ ] **SD CSD v1/v2 parser edge cases (`internal/bios/src/sd.S:585-626`)**
  - Unknown `CSD_STRUCTURE >= 2` falls through to `csd_v1` (L589).
  - In `csd_v1`, `READ_BL_LEN + C_SIZE_MULT - 7` (L623–625) can go negative on malformed CSD bytes, causing `sll` to shift by a garbage low-5-bit count.
- [ ] **32-bit unsigned wrap-around hazards in DOS (`disks/dos/launch.S`, `cmd.S`)**
  - `addi t1, s3, BOOT_HEADER_SIZE` (`launch.S:170`) and `addi t1, s3, OAEX_HEADER_SIZE` (`launch.S:467`) wrap if `payload_size >= 0xFFFFFFE0`.
  - `addi t0, s2, 495` (`cmd.S:1650-1658`, `cmd_dl` block count) wraps if `total_size > 0xFFFFFE10`.
- [ ] **OAFS default log level doc/code mismatch (`lib/oafs/`)**
  - `oafs_log.S:11` documents default `OAFS_LOG_NONE (0)`, but `lib/oafs/include/oafs.h:90` sets `OAFS_DEFAULT_LOG_LEVEL` to `OAFS_LOG_ERROR (1)`, so DOS currently emits serial logs on OAFS errors.

---

## 2. Build, Linker & 64 KB DOS RAM Hygiene (High Leverage)

- [ ] **Enable dead-code stripping (`--gc-sections` + per-function ELF sections)**
  - `cmake/oasis32.cmake` does not pass `-Wl,--gc-sections` for BIOS, Disk, or DOS OAEX targets, and every `.S` file in `lib/` and `internal/bios/` emits all routines into a single monolithic `.section .text`.
  - Move functions in `lib/` (and testable BIOS files) into `.section .text.<name>,"ax",@progbits` and enable `-Wl,--gc-sections` (verify linker-synthesized `.boot_header` / `.oaex_header` sections are retained).
  - **Impact:** Strips unused routines currently linked into DOS's 64 KB RAM (`oafs_dir_rename`, `oafs_dir_set_type`, `oafs_disk_set_label`, `oafs_disk_set_flags`, `oaxf_recv_begin`, `str_toupper`, `path_is_absolute`), strips dead BIOS code (`boot_probe_sd`, `boot_serial_read_buf`), and allows unit tests to link individual BIOS `.o` files cleanly without pulling in unrelated MMIO/ISR code.
- [ ] **Enforce the 64 KB DOS RAM ceiling at link time**
  - `disks/dos` currently links with `include/ld/sd_payload.ld.S` (`USER_RAM LENGTH = 456 KB`), while `main.S:32` sets `sp = OAEX_RAM_BASE` (`0x20010000`). Add a DOS-specific linker assertion (`ASSERT(__bss_end + MIN_STACK <= OAEX_RAM_BASE)`) so DOS cannot silently overflow into its own stack or OAEX RAM.
- [ ] **Disable OAFS debug logging in DOS**
  - `OAFS_DISABLE_LOGGING` is never defined in the build. DOS links all of `oafs_log.S` (~260 lines + `.data`/`.rodata`) plus ~20 inline `OAFS_LOG0/1/2` expansions (11–18 instructions + `.rodata` string each). Provide a non-logging OAFS build/target for DOS.
- [ ] **Add build-time size reporting (0 bytes target RAM)**
  - `.map` and `.dis` files are generated, but builds do not print `--print-memory-usage` or a per-symbol size breakdown.
  - Add `-Wl,--print-memory-usage` for immediate per-region `Used / Total / %` console output on every build, plus a `POST_BUILD` `.size.txt` report (from `objdump -h` / `nm --size-sort`) showing `.text`/`.rodata`/`.data`/`.bss`, DOS stack headroom before `0x20010000`, and top largest symbols so before/after diffs are exact.
- [ ] **Reclaim additional DOS RAM if needed**
  - `disks/dos/banner.S` (`banner.txt`) keeps **4,299 B** in resident `.rodata` forever despite only printing once at boot.
  - Transient `.bss` buffers `launch_io_buf` (512 B) + `launch_path_buf` (256 B) and `cmd_io_buf` (516 B) + `cmd_path_buf` (256 B) are never live simultaneously (~1 KB reclaimable).
  - Total DOS `.bss` is ~23.6 KB (`dos_sb_buf` alone is 16,000 B).

---

## 3. Test Harness Architecture & Assembly Safety Net

- [ ] **Evolve `disks/oafs_test` into a unified `disks/test_suite` disk image**
  - Keep a **single bootable test disk image** (`disks/test_suite`) containing modular per-subsystem `*_test.S` files, structured in **two execution tiers**:
    1. **Tier 1 — Pure RAM-only suites (always run first):** `strings_test`, `path_test`, `oaxf_test`, pure `oafs` validators, and pure DOS/BIOS seams. Zero SD I/O, finishes in milliseconds, safe to boot over serial OAXF even when a DOS SD card is inserted.
    2. **Tier 2 — Destructive SD/hardware integration suites (safety-gated):** `oafs_sd_test` runs after Tier 1 *only* if the existing LBA-0 self-boot safety check (`verify_self_boot_image`) confirms the inserted SD card holds `test_suite`. Otherwise prints `[SKIP]` and exits cleanly with Tier 1 results without writing any sectors.
  - **Swappable output sink (BIOS vs. future DOS `.oaex`):** Route all test output through a shared `test_harness` backed by a tiny swappable sink module (`test_sink_bios.S` for raw BIOS console/serial today; future `test_sink_dos.S` for DOS console scrollback when building individual suites as `.oaex` executables).
  - Deduplicate the 3 copy-pasted assertion macro sets (`oafs_test.S:44-64`, `path_test.S:20-49`, `strings_test.S:16-45`) into `test_harness`, and remove `path_test.S`'s local `ptest_strcpy`/`ptest_strlen` copies.
- [ ] **Add an ABI-checking call trampoline to the test harness**
  - All tests currently invoke functions via bare `call <fn>`, and most test functions only use `s0`–`s4` (leaving `s6`–`s11` unguarded).
  - Add a shared trampoline that preloads `s0`–`s11` with sentinels and records `sp` before invoking the function under test, asserting all callee-saved registers and `sp` return unchanged.
- [ ] **Add buffer guard/canary bytes around test output buffers**
  - Output buffers in `oafs_test.S`, `path_test.S`, and `strings_test.S` are adjacent `.space` blocks in `.bss` with no pre/post canaries to catch off-by-one or NUL-terminator overwrites.
- [ ] **Close edge-case gaps in existing tests**
  - `strings_test.S`: `str_copy` empty `""` / `dst_size == 1` / truncated prefix content; `str_toupper`/`str_tolower` ASCII boundary chars (`@`, `[`, `` ` ``, `{`, `0x80+`); `str_u32_to_dec` `dst_size == 1`/`2`, powers of 10, `0x7FFFFFFF`/`0x80000000`; `str_tokenize_next` exact-fit `out_size == len + 1`, `out_size == 1`, adjacent `""""`, trailing whitespace.
  - `path_test.S`: exact `PATH_MAX` (255-char) valid path, `dst_size == 1`, `src == NULL` on `path_normalize`, empty `""` and in-place aliasing on `path_resolve`, relative paths without leading `'/'` on `path_next_component`.
  - `oafs_test.S`: `OAFS_ERR_CORRUPT` (currently 0 occurrences), `ERR_IO`/`ERR_NO_DEVICE` propagation, `oafs_file_seek` `INT32_MIN`/`INT32_MAX` overflow, exact 31-char `OAFS_LABEL_MAX_LEN`, zero-length read/write on writable file.

---

## 4. Decomposition & Testability Opportunities by Subsystem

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
  - Active directory entry validation (copied 4× in `oafs_dir.S`, see Section 1).
  - LBA range check (`data_lba <= lba < first_unchained_lba`, repeated ~8×).
- [ ] **Optional block-device ops seam / mock backend:** Allows fault injection (`OAFS_ERR_CORRUPT`, `ERR_IO`, `ERR_NO_DEVICE`) without wearing or corrupting a physical SD card.
- [ ] **Minor cleanups:** Remove redundant double `_oafs_validate_copy_str` call in `oafs_disk_set_label` (`oafs_disk.S:383-401`); evaluate replacing private `_oafs_streq` (`oafs_internal.S:622-640`) with `lib/strings:str_eq`; drop unnecessary `ra` save/restore on `_oafs_cache_read`/`_flush` when logging is disabled.

### `disks/dos` (Currently ZERO Automated Tests; Tight 64 KB RAM Budget)
- [ ] **Unify & test OA32/OAEX header validation (`launch.S:158-186`, `455-484`)** — single pure leaf validator parameterized by magic, `min_ram_base`, and size rule. Improves safety *and* saves code bytes.
- [ ] **Extract & test `argv` arena + 16-byte `user_sp` layout math (`launch.S:485-510, 554-579`)** — high blast radius (stack alignment & payload overlap).
- [ ] **Export syscall validators as zero-cost internal testable seams (`syscall.S:38-77`)** — `dos_validate_ro_cstr` and `dos_validate_oaex_buf` are already pure leaves; unit-test wrap-around, `size == 0`, and `OAEX_RAM_BASE - 1` boundaries.
- [ ] **Unit-test `dos_crc32_update` (`launch.S:44-64`)** — already a pure leaf.
- [ ] **Separate pure state mutations from VRAM rendering in interactive UI components:**
  - `prompt.S`: line-editor insert/backspace/delete + 16-entry circular history, duplicate suppression, draft save/restore, and response-mode state swap.
  - `console.S`: 200-row scrollback ring buffer, pending-wrap (`col == 80`) semantics, and scroll-pinning math.
  - `ui.S:dos_ui_render_sep` (L46–123): pure 80-byte separator line formatter with left-truncation (`"..."`) testable with buffer canaries.
- [ ] **Code-size & duplication cleanups inside DOS:**
  - Replace `prompt.S:dos_streq` (L44–58) and `dos_strcpy_len` (L23–38) with `lib/strings` (`str_eq`, `str_copy`, already linked).
  - Deduplicate `cmd_help`/`cmd_cat` file-to-console streaming (`cmd.S:308-341` & `1437-1473`, saves ~100+ B).
  - Deduplicate `cmd_format`/`cmd_unformat` `"yes"` confirmation (`cmd.S:1182-1213` & `1302-1333`), `cmd_df` row formatting (3× at `cmd.S:697-734`), and `dos_console_render` row-copy loop (`console.S:219-224` & `251-256`).
  - Remove dead/duplicate `.rodata` strings (`cmd.S:1943` `str_unknown_cmd` is unused; `disk.S:551,553` duplicate `cmd.S:1955-1956`; `ui.S:429` duplicates `disk.S:546`).
  - Lower-priority pure seams: `cmd_format` flag parser (`cmd.S:1098-1131`) and `dos_disk_poll` 5-state transition logic (`disk.S:167-253`).

### `internal/bios` (Currently ZERO Automated Tests)
- [ ] **`input.S` — Extract HID protocol & diff state machines:**
  - Extract pure `hid_feed_byte(state_ptr, byte)` from `input_uart1_irq_handler` (L193–275) so the UART1 ISR becomes a thin FIFO-drain loop.
  - Decouple `hid_process_kbd` (L319–490) from direct `TIMER0_BASE` MMIO pokes (return repeat action for ISR glue to apply) and pass `state_ptr` in `a0`.
  - Pass `a0 = state_ptr` to `hid_process_mouse` (L497–597, already 100% pure) and export as an internal testable seam.
  - Unit-test `input_kbd_keycode_to_ascii` (L923–957, already a pure leaf).
- [ ] **`sd.S` — Extract CSD parser & LBA window math:**
  - Extract pure leaf `sd_parse_csd_sectors(csd16_ptr)` from `sd_init` (L585–626) and fix the CSD v1/v2 edge cases noted in Section 1.
  - Extract and deduplicate LBA window narrowing and read/write bounds + translation (`sd_narrow:922-944`, duplicated in `sd_read:692-715` and `sd_write:773-795`).
- [ ] **`bootloader.S` — Unit-test existing pure leaves & clean up duplication:**
  - Unit-test `boot_validate_header` (L996–1038), `boot_crc32` (L1076–1100), and `boot_memmove` (L1106–1131).
  - Replace 7 inline 8-instruction byte-copy loops with `boot_memmove`.
  - Remove dead unreferenced functions `boot_probe_sd` (L192–236) and `boot_serial_read_buf` (L1185–1230).
  - Consider factoring the shared arbitrary-chunk 32-byte header / sector accumulator between `boot_from_serial` (L498–602) and `boot_write_sd` (L714–937).
- [ ] **`video.S` — Test pure sprite blitter in-place:**
  - `core1_draw_sprite_list` (L757–907) and `core1_rev16_pair_t6` (L915–949) are 100% pure with high clipping/flip/blend edge-case density. Test them in-place via a small trampoline that initializes pinned `s5`/`s11` and fake buffers—**do not** change their calling convention.
- [ ] **Minor BIOS cleanups:**
  - Consolidate identical `main.S:boot_text_puts` (L318–337) and `bootloader.S:boot_dvi_puts` (L1327–1345).
  - Add missing `.type`/`.size` directives to internal helpers in `oaxf_rx.S`.
  - Low priority: `text.S` 80×60 console state machine (`text_putc`, `text_scroll_up`/`down`) could be decoupled from hardcoded buffer addresses if we ever want isolated tests.

---

## 5. Feature & Tooling TODOs

- [ ] **`sysinfo` cold `.oaex` utility (on-machine version & memory layout inspector)**
  - Implement `sysinfo.oaex` as a cold executable on disk (0 bytes of resident DOS RAM for formatting/display code).
  - Expose a minimal read-only DOS info struct (~20–24 bytes of raw linker-computed symbols: `__text_end`, `__rodata_end`, `__bss_end`, `OAEX_RAM_BASE`, DOS version—no strings) via a syscall; `sysinfo.oaex` queries BIOS version, DOS info/memory layout, and disk capacity and renders the summary.
- [x] **Custom font format (`.font`), `lib/font`, `font` loader, and `fontedit` editor (cold `.oaex` utilities in install partition)**
  - **`.font` file format (`docs/FontFormat.md`):** 8-byte header (`"FONT"` magic `0x544E4F46` LE at `+0x00`, `uint8_t version = 1` at `+0x04`, 3 reserved zero bytes at `+0x05..+0x07`) followed by the raw 2,048-byte (256 glyphs × 8 bytes) font table at `+0x08` matching Video RAM (`FONT_RAM`) layout (total `2,056` bytes, 4-byte aligned).
  - **`lib/font` (`oasis32_font`) + unit tests:** Shared `font_format.h` header and pure `.font` header writer / buffer validator (`font_format.S`), plus a unit test suite (`lib/font/src/font_test.S`) covering positive and negative cases linked into `disks/oafs_test` (not into the tools).
  - **`font` tool (`disks/dos/install/font/`, packaged to `/dos/bin/font`):**
    - `font <file>`: validates a `.font` file and writes it to Video RAM as the active font.
    - `font --reset`: restores the BIOS-default font (via `BIOS_VIDEO_RESET_FONT`).
  - **`fontedit <file>` tool (`disks/dos/install/fontedit/`, packaged to `/dos/bin/fontedit`):**
    - Validates `<file>` up front before entering full-screen mode: if `<file>` exists and fails `.font` validation (or cannot be read), prints an error to the DOS console and exits non-zero immediately.
    - On startup, resets to the BIOS-standard font (keeping a copy in RAM for the reference grid). If `<file>` exists, loads it as the working font; if not, edits a copy of the BIOS-standard font and only creates `<file>` on save. The working font is live in Video RAM so every pixel edit updates the whole screen immediately (including glyph `0x00`, which is editable freely).
    - **UI (80×60 text mode; char `0x00` and reverse char `0x00` for pixel cells and 1-cell solid reverse-video borders around each pane; Hardware Sprite 0 mouse cursor; title and region labels rendered in the live edited font for real-time legibility feedback):**
      - Centered header `"Oasis32 Font Editor"` (row 1).
      - **Top-left — `"Choose glyph to edit"` / `"(Left-Click or cursor keys)"`:** 16×16 overview grid of all 256 characters with blinking cursor inside an 18×18 bordered box (border cols 13–30, rows 6–23; interior cols 14–29, rows 7–22). Arrow keys or left-click selects the active glyph.
      - **Top-right (upper) — `"Edit Glyph"` / `"(Left-click draw, Right-click erase)"`:** 8×8 editable pixel grid inside a 10×10 bordered box (border cols 51–60, rows 6–15; interior cols 52–59, rows 7–14). Left-click/drag sets pixels, right-click/drag clears pixels.
      - **Top-right (lower) — `"Reference Glyph"` / `"(From standard font in BIOS)"`:** 8×8 read-only reference grid showing the BIOS-standard glyph inside a 10×10 bordered box (border cols 51–60, rows 20–29; interior cols 52–59, rows 21–28); mouse ignored.
      - **Bottom — `"Example text (Mouse wheel to scroll)"`:** 74×23 scrollable sample-text pane embedded via `.incbin` from `disks/dos/install/fontedit/sample_text.txt` inside a 76×25 bordered box (border cols 2–77, rows 33–57; interior cols 3–76, rows 34–56); mouse wheel scrolls.
      - **Hint/status bar (row 59):** Key hints (`s: Save   Esc: Quit`) and transient save/error status; when unsaved changes exist, pressing `Esc` prompts `"Save changes? (y/n)"` (`y` saves and quits, `n` quits without saving, `Esc` cancels). Quitting leaves the edited font active in Video RAM and cleans up Sprite 0 / cursor state.
  - **Install partition cleanup:** Remove `/dos/bin/paint` and `/dos/bin/paint.boot` from `disks/dos/CMakeLists.txt` when adding `/dos/bin/font` and `/dos/bin/fontedit`.
      - <details>
        <summary>80×60 UI layout mockup (<code>.</code> = empty space, <code>#</code> = reverse empty space)</summary>

        ```text
        ................................................................................
        ............................Oasis32 Font Editor.................................
        ................................................................................
        .............Choose glyph to edit..................Edit Glyph...................
        .........(Left-Click or cursor keys).....(Left-click draw, Right-click erase)...
        ................................................................................
        .............##################....................##########...................
        .............#................#....................#........#...................
        .............#................#....................#........#...................
        .............#................#....................#........#...................
        .............#................#....................#........#...................
        .............#................#....................#........#...................
        .............#................#....................#........#...................
        .............#................#....................#........#...................
        .............#................#....................#........#...................
        .............#................#....................##########...................
        .............#................#.................................................
        .............#................#..................Reference Glyph................
        .............#................#............(From standard font in BIOS).........
        .............#................#.................................................
        .............#................#....................##########...................
        .............#................#....................#........#...................
        .............#................#....................#........#...................
        .............##################....................#........#...................
        ...................................................#........#...................
        ...................................................#........#...................
        ...................................................#........#...................
        ...................................................#........#...................
        ...................................................#........#...................
        ...................................................##########...................
        ................................................................................
        ......................Example text (Mouse wheel to scroll)......................
        ................................................................................
        ..############################################################################..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..#..........................................................................#..
        ..############################################################################..
        ................................................................................
        ................................................................................
        ```

        </details>

---

## 6. Intentionally Kept Inline / Out of Scope

Audited and deliberately **not** candidates for extraction (abstraction would hurt code size, timing, or clarity):
- **BIOS linear hardware bringup & thin MMIO drivers:** `boot.S`, `clocks.S`, `timer.S`, `leds.S`, `piezo.S`, `uart0.S`, `sys.S`, `font.S`, `splash.S`, `boot_menu_background.S`, `startup_tune.S`, `sd_spi_*`.
- **Hard real-time / special-ABI paths:** Core 1 scanline hot path (`video.S:core1_video_entry`), trap/IRQ entry glue (`abi_dispatch.S`), DOS VRAM PIC trampoline (`launch.S:dos_tramp_start..end`), and `dos_oaex_invoke`.
- **Small specialized formatters & thin glue:** `main.S:boot_text_print_u8_dec`, `abi_dispatch.S:trap_print_hex32` (fault handler must not `ecall`), `disks/dos/main.S`, `syscall.S` dispatch table, `ui.S` key-event router, simple `cmd.S` built-ins (`cls`, `pwd`, `cd`, `mkdir`, `rmdir`, `rm`), and trivial inline bounds checks / leaf copy loops.
