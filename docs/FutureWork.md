# Oasis32 Future Work & Cleanup Roadmap

This document tracks remaining engineering improvements, testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features across the codebase—ordered in recommended execution sequence.

**Guiding priorities:** **Reliability/Testability > Code Size (512 KB RAM total; 64 KB DOS budget) >> Code Reuse.**

*(For completed test-suite architecture and conventions, see `disks/test_suite/README.md`; for on-system docs conventions, see `AGENTS.md`.)*

**Recommended sequence** (tackle incrementally, with manual verification after each step):
1. **Latent bugs** (Section 1): Fix the 4 remaining small bugs / validation drift items.
2. **Help system completion & command queue** (Section 2): Add `page`, `/tmp` + `/bin` dirs, `/tmp/cmdq.txt`, and wire `/dos/bin/help` to tail-call delegate to `page`.
3. **Remaining features & tooling** (Section 3): Add `sysinfo` and expanded BIOS digital audio ABI, plus the Windows serial console & OAXF companion (Section 4), pulling opportunistically from **Section 5** whenever modifying a subsystem.

---

## 1. Latent Bugs & Validation Drift

Concrete bugs, drift, or overflow hazards spotted during codebase audit:

- [ ] **OAFS directory-entry validation drift (`lib/oafs/src/oafs_dir.S`)**
  - Active directory entry validation is duplicated 4× (`.Ldir_find_entry`, `oafs_dir_read`, `oafs_dir_create`, `oafs_dir_rename`) and has already drifted: `oafs_dir_create` and `oafs_dir_rename` omit the reserved-flag check (`~(OAFS_FLAG_USED | OAFS_FLAG_DIR)`) that the other two perform. Consolidate into one helper.
- [ ] **SD CSD v1/v2 parser edge cases (`internal/bios/src/sd.S:585-626`)**
  - Unknown `CSD_STRUCTURE >= 2` falls through to `csd_v1` (L589).
  - In `csd_v1`, `READ_BL_LEN + C_SIZE_MULT - 7` (L623–625) can go negative on malformed CSD bytes, causing `sll` to shift by a garbage low-5-bit count.
- [ ] **32-bit unsigned wrap-around hazards in DOS (`disks/dos/launch.S`)**
  - `addi t1, s3, BOOT_HEADER_SIZE` (`launch.S:170`) and `addi t1, s3, DOS_EXE_HEADER_SIZE` (`launch.S:467`) wrap if `payload_size >= 0xFFFFFFE0`.
- [ ] **OAFS default log level doc/code mismatch (`lib/oafs/`)**
  - `oafs_log.S:11` documents default `OAFS_LOG_NONE (0)`, but `lib/oafs/include/oafs.h:90` sets `OAFS_DEFAULT_LOG_LEVEL` to `OAFS_LOG_ERROR (1)`, so DOS currently emits serial logs on OAFS errors.
- [x] **Stale UART0 RX FIFO bytes poison `dl` (`disks/dos/install/dl/dl.S`, `lib/oaxf/src/oaxf_recv.S`)**
  - `dl` did not drain stale bytes from the 32-byte PL011 UART0 RX FIFO before entering `oaxf_recv_try_begin` (whereas `oaxf_send_begin` used by `ul` and BIOS `bootloader.S` already did). Any leftover bytes (e.g., a timed-out `oaxf_send.py` Start Packet sent while Oasis32 wasn't listening) were immediately consumed as byte 0 of a Start Packet.
  - Additionally, `.Lrb_cancel_retries` and `.Lrc_cancel_retries` in `lib/oaxf/src/oaxf_recv.S` aborted without calling `_oaxf_drain_idle`, leaving trailing packet bytes in the RX FIFO to poison the *next* `dl` invocation.
  - Fixed by draining pending UART0 RX bytes (`BIOS_SERIAL_TRY_READ` until `ERR_EMPTY`) in `dl.S` before prompting `"Start transmitting now..."` and calling `_oaxf_drain_idle` on `.Lrb_cancel_retries` / `.Lrc_cancel_retries` in `oaxf_recv.S`.

---

## 2. Pager, Command Queue & Help System Completion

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
- [ ] **File-backed command queue (`/tmp/cmdq.txt`) in `Oasis32 DOS` (see `docs/Subprocess.md`)**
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

## 3. Feature & Tooling TODOs

- [ ] **Remove `BIOS_SD_NARROW` (`0x45`) from the BIOS SD ABI**
  - Vestige of the earlier multiboot prototype; no longer needed under Oasis32 DOS (which uses explicit LBA regions and `test_suite`'s LBA-0 safety signature).
  - Remove `BIOS_SD_NARROW` from `include/abi/bios_abi.h`, `internal/bios/src/abi_dispatch.S`, and `internal/bios/src/sd.S` (simplifying `sd_read`/`sd_write` and removing the LBA-window state), and update `docs/helpfiles/bios-sd.txt`, `bios.txt`, and `internal/docs/`.
- [ ] **`sysinfo` cold DOS executable (on-machine version & memory layout inspector)**
  - Implement `/dos/bin/sysinfo` as a cold executable on disk (0 bytes of resident DOS RAM for formatting/display code).
  - Expose a minimal read-only DOS info struct (~20–24 bytes of raw linker-computed symbols: `__text_end`, `__rodata_end`, `__bss_end`, `DOS_EXE_RAM_BASE`, DOS version—no strings) via a syscall; `sysinfo` queries BIOS version, DOS info/memory layout, and disk capacity and renders the summary.
- [ ] **Design expanded BIOS ABI calls for audio (`BIOS_BLK_AUDIO`, `0x60`–`0x6F`, see `docs/DigitalAudio.md`)**
  - Currently only `BIOS_AUDIO_TONE` (`0x60`, single square-wave piezo frequency) exists. Implement 8-bit PWM-DAC digital PCM playback (one-shot and/or streaming) per `docs/DigitalAudio.md`.

---

## 4. Host Serial Console & OAXF Companion (`tools/oasis_term.py`)

A lightweight Windows desktop serial terminal + OAXF transfer companion (`Python` + `pyserial` + stdlib `tkinter` + `tkinterdnd2`) that replaces PuTTY for Oasis32 development and coexists seamlessly with CMake `send_*` targets:

- [x] **Extract shared OAXF transfer core (`tools/oaxf_core.py`)**
  - Factor the OAXF v1 protocol constants, table-driven CRC-16/CCITT-FALSE, pure packet encode/parse helpers (`encode_start_packet`, `parse_start_packet`, `encode_data_packet`), and send/receive state machines out of `tools/oaxf_send.py` and `tools/oaxf_recv.py` into `tools/oaxf_core.py` (duck-typing `ser` with no `pyserial` import and leaving buffer resets to callers).
  - Use a two-phase receive API (`recv_start_packet` + `recv_payload`, plus `send_cancel`) so `oaxf_recv.py` can check `--max-size` and open its output file before sending `READY` and `oasis_term.py` can jump straight into `recv_payload` after its sliding-window Start Packet detector matches.
  - Expose structured exceptions (`OaxfError` / `OaxfTimeoutError` / `OaxfCancelledError` / `OaxfRetryLimitError` / `OaxfProtocolError`), `OaxfTransferStats`, and optional `on_progress`, `on_retry`, and `cancel_check` callbacks.
  - Keep `oaxf_send.py` and `oaxf_recv.py` as thin CLI wrappers with identical behavior; unit-test framing, CRC, retries, timeouts, and cancel paths against an in-memory mock serial stream in `tools/test_oaxf_core.py` (`unittest`).
- [x] **CP437 terminal window, auto-reconnect, right-click menu & status bar (`tools/oasis_term.py`)**
  - Resizable `tkinter` window (`python tools/oasis_term.py [--port COM3] [--baud N]`) with a dark monospace CP437 `Text` widget (`BIOS_SERIAL_BAUD`, 8N1, no flow control, no local echo; RX handles `\r\n`, `\n`, bare `\r` overwrite, `\t`, `\b`, ignores `\x00`, and decodes other bytes via Python's `cp437` codec; TX sends `\n` on `Enter`, `\x08` on `Backspace`, `\x09` on `Tab`, `\x1b` on `Esc`, and encodes printable keys/pastes via `cp437`; 5,000-line scrollback cap with bottom-pinned auto-scroll).
  - Dedicated serial worker thread with explicit state machine (`Disconnected` / `Terminal` / `Sending` / `Receiving` / `Waiting to Save`) and command/event queues drained by the GUI on a ~40 Hz timer so 921,600 baud bursts never stall widget redraws.
  - Extract a non-exiting `detect_oasis32_port` helper in `tools/oaxf_detect.py` for CP2102N auto-detection and ~1 s auto-reconnect polling on USB unplug/replug; manual **Disconnect / Reconnect** pauses/resumes auto-reconnect as an escape hatch for external tools.
  - Right-click context menu on the terminal (**Copy**, **Paste**, **Clear terminal**, **Disconnect / Reconnect**), plus `Ctrl+C` (copy if selection, else send `0x03`) and `Ctrl+V` paste.
  - Bottom status bar showing port, baud rate, current state, cumulative bytes sent/received, and TX/RX retry counts.
- [x] **Drag-and-drop OAXF Send (`tkinterdnd2`)**
  - Dropping a single file onto the window (with `tkinterdnd2` when installed, plus a right-click **Send file...** fallback and **Cancel transfer** menu item) switches the serial worker from `Terminal` to `Sending`, drains pending RX bytes, and runs `oaxf_core.send_bytes(...)`.
  - Updates live status-bar progress (`State: Sending (N%)`), `TX:` byte counter, and `tx_retries`; logs transfer start, retries, completion stats, or clean errors (e.g., 5 s timeout if Oasis32 is not listening) in the terminal and returns to `Terminal` mode without dropping the COM port.
  - Unit-test drop-path parsing and `SerialWorker.request_send_file` (success, retry counter, timeout recovery, and local cancel) against a mock OAXF receiver in `tools/test_oasis_term.py`.
- [x] **Auto-detected OAXF Receive with RAM buffering & native Save As dialog**
  - Sliding-window detector (`StartPacketDetector`) in the RX stream watching for a valid 12-byte Start Packet (`"OAXF"` + `total_size` + `flags == 0` + `crc16`), with fast-path pass-through when `'O'` is absent, overlapping-prefix handling, and a 150 ms timeout so literal `"OAXF"` in debug output flushes normally to the terminal.
  - Reject incoming transfers exceeding a 64 MiB RAM-buffer safety cap with `OAXF_CTRL_CANCEL` (`0x18`) + a notice.
  - On valid Start Packet: immediately reply `OAXF_CTRL_READY` (`0x06`) and stream the payload into an in-memory `BytesIO` buffer on the worker thread while opening the native Windows Save As dialog (`tkinter.filedialog.asksaveasfilename`, blank initial filename, remembering the last Save As directory within the session)—avoiding Oasis32's 5-second `OAXF_CTRL_TIMEOUT_US` Start Packet timeout so the user can pick a filename at leisure.
  - On **Save**: write the buffer to the chosen path (immediately if already complete, or automatically on completion if still streaming) and log `"OAXF Receive: wrote <file>..."`. On **Cancel**: send `OAXF_CTRL_CANCEL` (`0x18`) if still receiving and discard the buffer.
  - While a received file is buffered/unsaved (`Waiting to Save`), keep normal terminal RX flowing and reject any new incoming OAXF Start Packet with `OAXF_CTRL_CANCEL` (`0x18`) and a notice in the terminal.
  - Unit-test `StartPacketDetector` and `SerialWorker` auto-receive flows (save after completion, save while streaming, cancel while streaming, 64 MiB cap rejection, and second-transfer rejection while unsaved) in `tools/test_oasis_term.py`.
- [x] **`serialterm` cold DOS executable (fullscreen Oasis32 serial terminal, `/dos/bin/serialterm`)**
  - Packaged in the DOS install volume (`disks/dos/install/serialterm/`, registered in `disks/dos/CMakeLists.txt`), using strictly public BIOS and DOS ABIs.
  - **Entry / exit:** Accepts no arguments (reject extra args with usage message before leaving DOS GUI). Disables DOS GUI (`DOS_SET_GUI_ENABLED(0)`), clears the 80×60 BIOS text console (`BIOS_TEXT_CLEAR`, blank screen, no banner), resets text attribute to normal, enables a blinking hardware cursor (`BIOS_TEXT_SET_CURSOR_STATE`), drains stale keyboard events (`BIOS_KEYBOARD_FLUSH`, leaving stale UART0 RX bytes to print), and restores the DOS GUI (`DOS_SET_GUI_ENABLED(1)`) on `Esc` before returning 0.
  - **RX path (Serial → Screen):** Tightly drains `BIOS_SERIAL_TRY_READ` and passes every received byte directly to `BIOS_TEXT_PUTC` (which handles `\n`, `\r`, `\b`, wrapping, scrolling, and raw CP437 glyphs).
  - **TX path (Keyboard → Serial, no local echo):** Polls `BIOS_KEYBOARD_TRY_READ` on press/repeat events (`KEY_EVENT_MAKE` / `KEY_EVENT_REPEAT`):
    - `KEY_ESC` → quit back to DOS.
    - `KEY_ENTER` / `KEY_KP_ENTER` → `\n` (`0x0A`), `KEY_BACKSPACE` → `\b` (`0x08`), `KEY_TAB` → `\t` (`0x09`).
    - Printable keys translated via `BIOS_KEYBOARD_KEYCODE_TO_ASCII` (ASCII subset of CP437; ignores non-printable keys) and transmitted via `BIOS_SERIAL_WRITE`.
  - **On-system docs:** Add `docs/helpfiles/serialterm.txt` and register `serialterm` in `docs/helpfiles/toc.txt` and `docs/helpfiles/commands.txt`.
- [x] **Localhost TCP proxy for `oaxf_send.py` (CMake `send_*` coexistence) & blinking terminal cursor**
  - Run a loopback TCP listener (`127.0.0.1:15668` by default, overridable via `OASIS32_PROXY_PORT` or `--proxy-port`, `0` to disable; stdlib `socket` + NDJSON) inside `oasis_term.py` that accepts delegated send requests (`path`, `chunk_size`), executes them over the already-open serial handle via `SerialWorker`, logs the transfer in the terminal, and streams `start`/`retry`/`done` events + exit status back to the caller (replying `fallback: true` when manually disconnected, and cancelling on client socket close).
  - Update `tools/oaxf_send.py` to try the proxy first (~150 ms connect timeout, unless `--direct` or explicit `--port`/`--baud` override) and fall back transparently to opening the serial port directly when `oasis_term.py` is not running.
  - Enable Tk's built-in blinking block cursor (`blockcursor=True`) at the terminal insertion point while keeping the `Text` widget read-only to user edits.
  - Unit-test the proxy server + client end-to-end on an ephemeral loopback port (happy path, retry streaming, error propagation, and transparent fallback) in `tools/test_oasis_term.py`.

---

## 5. Subsystem Decomposition & Testability (Opportunistic)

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
  - Active directory entry validation (copied 4× in `oafs_dir.S`, see Section 1).
  - LBA range check (`data_lba <= lba < first_unchained_lba`, repeated ~8×).
- [ ] **Optional block-device ops seam / mock backend:** Allows fault injection (`OAFS_ERR_CORRUPT`, `ERR_IO`, `ERR_NO_DEVICE`) without wearing or corrupting a physical SD card.
- [ ] **Minor cleanups:** Remove redundant double `_oafs_validate_copy_str` call in `oafs_disk_set_label` (`oafs_disk.S:383-401`); evaluate replacing private `_oafs_streq` (`oafs_internal.S:622-640`) with `lib/strings:str_eq`; drop unnecessary `ra` save/restore on `_oafs_cache_read`/`_flush` when logging is disabled.

### `disks/dos` (Currently ZERO Automated Tests; Tight 64 KB RAM Budget)
- [ ] **Unify & test boot/executable header validation (`launch.S:158-186`, `455-484`)** — single pure leaf validator parameterized by magic, `min_ram_base`, and size rule. Improves safety *and* saves code bytes.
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
- [ ] **`sd.S` — Extract CSD parser & LBA window math:**
  - Extract pure leaf `sd_parse_csd_sectors(csd16_ptr)` from `sd_init` (L585–626) and fix the CSD v1/v2 edge cases noted in Section 1.
  - Extract and deduplicate LBA window narrowing and read/write bounds + translation (`sd_narrow:922-944`, duplicated in `sd_read:692-715` and `sd_write:773-795`).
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

## 6. Additional Memory Savings (If Needed)

Optional DOS RAM reserves to pull from if 64 KB `DOS_RAM` slack gets tight again (currently **17,848 B / 27.2%** slack above the 4 KB minimum stack).

When working on RAM/code-size changes, be sure to use the build-time size reports (before and after) to give a breakdown of what savings were achieved in which areas.

- [ ] **Disable OAFS debug logging in DOS (~2.2 KB reclaimable)**
  - Kept compiled in for now so toggling `_oafs_log_level` doesn't shift memory layout while `OAFS` changes soak. Once soaked, defining `OAFS_DISABLE_LOGGING` for a non-logging `oasis32_oafs` target reclaims `oafs_log.S` (311 B) + 29 `.rodata.oafs_log.*` strings (734 B) + inline `OAFS_LOG0/1/2` expansions (~1.15–1.2 KB `.text`).
- [ ] **Share transient `.bss` scratch buffers in DOS (~768 B reclaimable)**
  - `launch_io_buf` (512 B) + `launch_path_buf` (256 B) and `cmd_io_buf` (516 B) + `cmd_path_buf` (256 B) are never live simultaneously.
- [ ] **Revisit DOS scrollback buffer size (`dos_sb_buf`)**
  - Total DOS `.bss` is ~23.5 KB (`dos_sb_buf` alone is 16,000 B = 200 × 80 rows).

---

## 7. Intentionally Kept Inline / Out of Scope

Audited and deliberately **not** candidates for extraction (abstraction would hurt code size, timing, or clarity):
- **BIOS linear hardware bringup & thin MMIO drivers:** `boot.S`, `clocks.S`, `timer.S`, `leds.S`, `piezo.S`, `uart0.S`, `sys.S`, `font.S`, `boot_menu_background.S`, `startup_tune.S`, `sd_spi_*`.
- **Hard real-time / special-ABI paths:** Core 1 scanline hot path (`video.S:core1_video_entry`), trap/IRQ entry glue (`abi_dispatch.S`), DOS VRAM PIC trampoline (`launch.S:dos_tramp_start..end`), and `dos_exe_invoke`.
- **Small specialized formatters & thin glue:** `main.S:boot_text_print_u8_dec`, `abi_dispatch.S:trap_print_hex32` (fault handler must not `ecall`), `disks/dos/main.S`, `syscall.S` dispatch table, `ui.S` key-event router, simple `cmd.S` built-ins (`pwd`, `cd`, `restart`), and trivial inline bounds checks / leaf copy loops.
