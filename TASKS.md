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

### Self-Extracting Archives (`cat`, `OAEX`, `.pack`, `pack`/`unpack`)
Ordered precursor chain culminating in single-file self-extracting executables:

- [x] **Multi-arg `cat` with `-o` / `-a` file output (`lib/dos/src/tool_cat.S`, `docs/helpfiles/cat.txt`):** *(implemented; Tier 3.6 script `lib/dos/tests/06_cat.script` + Tier 3.7 raw `-o` NUL-preservation check; pending on-device test run)*
  - Usage: `cat [-o <outfile> | -a <outfile>] <src> [src ...]` (options must come first, consistent with other tools' leading-flag convention).
  - Sources accept `*` wildcards with the same `oasis32_glob` semantics as `cp` (fail on unmatched pattern); multiple sources are concatenated in argument order (glob matches in directory order).
  - Add mutually exclusive `-o <outfile>` (create/overwrite) and `-a <outfile>` (append; creates the file if missing, like a shell's `>>`).
  - Stream raw unmodified bytes in `-o`/`-a` mode (no `0x00` -> space substitution, which applies only to console output).
  - In `-o`/`-a` mode, run a validation pass over all sources first (each must exist, be a regular file, and not be the output file) so a typo never clobbers the outfile; console mode just streams and stops at the first error.
  - Self-aliasing check compares normalized absolute paths (`str_eq`, as `cp` does) rather than `head_lba`: OasisFS has no hard links, so path equality is equivalent, and `head_lba` is not exposed through the public `dos_util` helpers.
  - Output `file_type`: a newly created or overwritten (`-o`) outfile inherits the first source's FourCC; `-a` onto an existing file keeps its type.
- [x] **Extract & unit-test `argv` arena + 16-byte `user_sp` layout/packing (`lib/dos/src/dos_argv_pack.S`, `disks/dos/launch.S`, `lib/dos/src/dos_util_test.S`):** *(verified on-device: 162 B pure leaf + Tier 1 tests pass)*
  - Extract a pure, overflow-free leaf routine `dos_argv_pack(src_ptrs, argc, stack_top, min_addr)` into `lib/dos/` that computes `arena_base` (4-byte aligned), `argv_table` (4-byte aligned, NULL-terminated), and `user_sp` (16-byte aligned), rejects overlap (`user_sp < min_addr`) without writing any bytes, and populates the packed string arena + pointer table.
  - Add Tier 1 unit tests in `dos_util_test.S` (alignment, `argc = 0..8`, 255-byte `argv[0]`, exact-fit vs. 1-byte overlap, bogus `argc` / `min_addr > stack_top`, buffer canaries, ABI preservation) and wire `disks/dos/launch.S` to use it (preserving current behavior).
- [x] **Canonical absolute `argv[0]` for DOS executables (`disks/dos/`, `docs/helpfiles/dos-abi.txt`):** *(verified on-device)*
  - Pass the resolved canonical absolute path of the launched executable in `argv[0]` instead of the verbatim typed token, so executables can reliably locate themselves on OasisFS.
  - Update docs and any affected tests/tools.
- [x] **Allow trailing payload bytes on DOS executables (`lib/dos/src/dos_img_hdr.S`, `disks/dos/`, `docs/helpfiles/exe-format.txt`):** *(implemented; pending on-device test run)*
  - Relax the `"OAEX"` validation check from `file_size == 32 + payload_size` to `file_size >= 32 + payload_size` (CRC-32 remains computed strictly over the `payload_size` executable bytes; `"OA32"` boot images already allowed `file_size >= 32 + payload_size` for install bundles, so both now share one check).
  - Update Tier 1 unit tests (`dos_util_test.S`) and `exe-format.txt`.
- [x] **Design the `.pack` archive format (`docs/helpfiles/pack-format.txt`, `lib/pack/`):** *(verified on-device: 534 B pure library + Tier 1 `pack_test.S` pass)*
  - Little-endian, streaming-friendly archive format with whole-stream compression layering (`method == 0` stored in v1; `1..255` reserved for future capped-RAM streaming compression).
  - 32-byte `"OAPK"` header (`magic`, `version=1`, `method`, `flags`, `stored_size`, `uncomp_size`, `payload_crc32` over stored payload bytes, `entry_count`, 4 B reserved, `header_crc32` over bytes `0x00..0x1B`); exact file extent `archive_offset + 32 + stored_size == file_size` (no trailing bytes); empty archives (`entry_count == 0`) allowed.
  - **One archive = one captured directory:** every `.pack` holds the transitive contents of exactly one source directory. All entry paths are stored **relative to that captured directory** (no absolute paths in entries; the captured directory's own name is not recorded).
  - 12-byte entry header (`entry_type` file=0/dir=1, `entry_flags=0`, `path_len` 1..255, OasisFS 4-byte `file_type` FourCC, `data_size`; no per-file CRC), path-safety validation (reject absolute paths, `.`/`..`, empty components, NUL, component > 47 B), strict DFS pre-order preserving on-disk OasisFS directory order (dirs before children; no auto-creating missing intermediates).
  - Archive header carries an **`unpack_at_root` flag bit** (`flags` bit 0): a *default-destination hint* only ("extract at `/` rather than PWD"); it never changes how entry paths are encoded and can always be overridden at unpack time.
  - Factor pure header encode/decode, entry header encode/decode, and path validation into a unit-testable `lib/pack` library.
- [x] **DOS installed tools `pack` and `unpack` (`disks/dos/install/`, `docs/helpfiles/`):** *(implemented & packaged in `dos.oasis32-boot`; pending on-device test run)*
  - `pack [-r] [-x] <dir> <archive.pack>`:
    - `<dir>` is required and must be an existing directory (relative forms like `.` and `..` are permitted). Packs exactly its contents, recursively, including empty subdirectories.
    - Consequence of the outfile rule below: on DOS, `/` (or `.` when PWD is `/`) is never eligible, since every OasisFS path lies inside it. `.` is fine whenever the archive is written outside PWD.
    - `<archive.pack>` is required.
    - `-r` sets the `unpack_at_root` header bit.
    - `-x` prepends `/dos/bin/unpack` and emits a self-extracting executable in one step.
    - It is an **error** for `<archive.pack>` to resolve anywhere inside `<dir>`'s tree (e.g., `pack . foo.pack`). Mental model: directories are deliberately crafted for capture; silently writing (or excluding) cruft inside them is confusing and not idempotent.
  - `unpack`: opens `argv[0]`, reads its own 32-byte `"OAEX"` header to compute `exe_end = 32 + payload_size`, and compares against `oafs_file_stat`:
    - `file_size == exe_end` (normal mode): `unpack [-f | -l] <archive.pack> [<dest_dir>]` — one required arg, one optional (`-l` prints archive contents without extracting or prompting).
    - `file_size > exe_end` (self-extracting mode): `unpack [-f | -l] [<dest_dir>]` — reads the appended `.pack` payload at `exe_end`; does **not** accept an archive argument, only the optional `<dest_dir>`.
  - Destination resolution (both modes):
    - `<dest_dir>` given: extract there, overriding `unpack_at_root`.
    - No `<dest_dir>` + `unpack_at_root` set: extract at `/`.
    - No `<dest_dir>` + `unpack_at_root` clear: extract at PWD.
    - A nonexistent `<dest_dir>` is created, provided its parent exists (no `mkdir -p`); otherwise it is an error.
  - Before extracting, `unpack` scans the archive, lists all target paths (marking existing targets with `[OVERWRITE]`), and prompts yes/no in the DOS response bar unless `-f` is passed.
    - If the destination came from `unpack_at_root` (no explicit `<dest_dir>`) and `-f` was not passed, print `WARNING: Unpacking into root directory!` after the list, immediately before the confirmation prompt.
- [x] **Host-side `tools/oasis32_pack.py` and `tools/oasis32_unpack.py`:** *(implemented with `tools/pack_core.py` and `tools/test_pack.py` — 4/4 tests + real `unpack.oasis32-exe` SFX cross-test passing)*
  - Host Python tools creating and extracting `.oasis32-pack` archives (with unit tests), with the **same CLI shape and destination semantics** as the DOS `pack`/`unpack` above (one captured directory, relative entry paths, `-r` / `unpack_at_root` hint, `-l` list-only mode, optional `<dest_dir>` override, error if the output archive is inside the captured tree, create missing `<dest_dir>` if its parent exists, root-directory warning).
  - Support `-x <unpack.oasis32-exe>` in `oasis32_pack.py` to build self-extracting `.oasis32-exe` installers on the host.
- [x] **Self-extracting `itty_installer-oasis32-exe` target (`itty/oasis32/CMakeLists.txt`):** *(implemented & verified with `oasis32_unpack.py -l`; pending on-device run)*
  - Stages `dos/assets/itty_tests.txt`, `dos/bin/ittyc`, `dos/bin/ittytest`, and `dos/helpfiles/*.txt` (from both `itty/helpfiles/` and `itty/oasis32/helpfiles/`) in a temporary build directory.
  - Packs into `itty_install_files.oasis32-pack` via `oasis32_pack.py -r` (`unpack_at_root`), concatenates `unpack.oasis32-exe` + `itty_install_files.oasis32-pack` into `itty_installer.oasis32-exe`, and provides `send_itty_installer-oasis32-exe` over serial.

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

### `disks/dos` (Currently ZERO Automated Tests; Tight 64 KB RAM Budget)
- [x] **Unify & test boot/executable header validation (`launch.S` → `lib/dos/src/dos_img_hdr.S`)** — unified into pure leaf `dos_validate_img_header` with Tier 1 unit tests in `dos_util_test.S`.
- [x] **Extract & test `argv` arena + 16-byte `user_sp` layout math (`launch.S` → `lib/dos/src/dos_argv_pack.S`)** — extracted pure overflow-free leaf `dos_argv_pack` (162 B) with Tier 1 unit tests in `dos_util_test.S`.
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
