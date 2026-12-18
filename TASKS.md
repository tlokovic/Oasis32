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

### DOS Semicolon-Separated Multi-Commands (`;`)
- [x] **Fail-fast semicolon command chaining in Oasis32 DOS (`lib/dos/src/dos_cmdq.S`, `lib/dos/include/dos_util.h`, `lib/dos/src/dos_util_test.S`, `disks/dos/cmd.S`, `disks/dos/main.S`, `docs/helpfiles/dos.txt`):**
  - Extract pure leaf `dos_cmdq_split_semi` in `lib/dos/src/dos_cmdq.S` (quote-aware splitting on unquoted `;`, respecting `\"`/`\\` inside `"..."`, skipping empty/whitespace-only segments) with Tier 1 RAM-only unit tests in `lib/dos/src/dos_util_test.S`.
  - When an interactive prompt line contains an unquoted `;`, eagerly write the split segments to `/tmp/cmdqueue` (requiring a mounted disk) and let DOS's existing `.Lmain_drain` loop echo, execute, support Esc cancellation, and abort on first non-zero exit status; keep the full line as a single command-history entry.
  - Propagate non-zero exit status from DOS built-in commands (`cd`, `pwd`, `format`, `unformat`, `reinstall`, `restart`) through `dos_cmd_exec` so fail-fast chaining works consistently for both built-ins and executables.
  - Document `;` chaining (including fail-fast semantics and quoting rules) in `docs/helpfiles/dos.txt`.

### `oasis_term.py` CMake Build & Send Targets Panel
- [x] **Built-in CMake targets sidebar in `tools/oasis_term.py` (`tools/cmake_targets.py`, `tools/oasis_term.py`, `tools/test_oasis_term.py`):**
  - Auto-discover enclosing `Oasis32` repo and optional sibling `itty/oasis32` repo relative to `oasis_term.py`; show a resizable, collapsible left-hand panel by default when one or both repos are found (hidden otherwise), toggleable from the right-click context menu.
  - Discover configured targets purely via CMake File API (`build/.cmake/api/v1/reply/index-*.json` → `codemodel-v2` → target JSONs), never auto-configuring or auto-building on launch; display an empty list when unconfigured.
  - Passively poll `reply/index-*.json` (filename + `mtime_ns`, or absence) on a ~2 s timer to automatically detect configure creation, updates, and build-dir removal without a Refresh button.
  - Display two collapsible sections: **Send Targets** (`send_*`) and **All Targets**, with `[Oasis32]` / `[itty]` prefix and target type suffix (e.g. `(utility)`, `(executable)`).
  - Single-click a target to run `cmake --build <build_dir> --target <target>` on a dedicated background thread (returning keyboard focus to the terminal immediately), streaming output into the console view with distinct styling and propagating `OASIS32_PROXY_PORT` so `send_*` targets transparently delegate through `oasis_term`'s own OAXF loopback proxy.
  - Provide **Configure** (runs sequentially on whichever of `Oasis32` and `itty` are present, writing `client-oasis-term/query.json` first and streaming output to the console), **Clean** (`cmake --build <dir> --target clean` on configured repos), and **Cancel** buttons at the top of the panel.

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

## GOLFPAINT: GolfPaint DOS Game & Course Editor (`disks/golfpaint/`)

Turn `disks/golfpaint` from a standalone physics sandbox into a DOS-hosted 2D golf course editor & game with `.gfp` course persistence, three modes (`PLAY` / `EDIT` / `TEST`), and victory audio.

### Architecture & Key Details
- **DOS-only executable:** Drop `golfpaint_boot`; build `golfpaint.oasis32-exe` requiring a `<file.gfp>` CLI argument (like `fontedit`). Existing `.gfp` files load and start in `PLAY`; non-existent paths start in `EDIT` with a blank 2-px-bordered canvas and are created on first save.
- **`.gfp` binary format (`docs/helpfiles/gfp-format.txt`):** Modeled on `docs/future/img-format.txt` with a 40-byte little-endian header (`magic = "OGFP"`, `version = 1`, `width = 640`, `height = 480`, signed `tee_x`, `tee_y`, `pin_x`, `pin_y` where `< 0` = undefined, `par` where `0` = TBD, `best` where `0` = not yet completed) followed at `+0x28` by 38,400 B of 1bpp row-major LSB-left pixel data (38,440 B total; full rewrite on save is instantaneous).
- **Modes (cycled via `m`; `s` saves from any mode):**
  - **PLAY:** Crosshair cursor (center hotspot). If Tee or Pin is undefined, prints a centered error and waits for `m` (cycle mode) or `ESC` (quit). Otherwise, ball spawns just above Tee and drops in place; while sleeping, draws a dotted aim line (`DRAW_GLYPH_DITHER25`) from ball to cursor (which also serves as the sleep indicator) and left-click hits (`+1` Stroke); while moving, no aim line and no hitting. Minimal HUD: `Par: $PAR  Strokes: $STROKES  Best: $BEST` (`?` when 0; no title/mode banner, no debug telemetry). Ball contacting Pin triggers a non-blocking victory tune, updates `Best` in memory (and rewrites `.gfp` on disk iff `file_exists && !dirty`), and displays `` `r` to restart ``. `r` restarts at any time; `ESC` quits to DOS immediately.
  - **EDIT:** Brush cursor; **left-click paints**, **right-click erases** (both with Bresenham drag and Left-Shift dotted guide line + straight-line draw/erase). Shows Tee & Pin sprites when defined (editable `brush_row` ASCII art in `golfpaint.S`: little post-with-rectangle sign and little post-with-triangle flag). `t` places Tee, `p` places Pin, `+`/`-` adjust `Par`, `s` saves. HUD: `Par: $PAR  Best: $BEST` (`?` when 0). Any edit other than changing `Par` clears `Best` to `0` and marks dirty (changing `Par` marks dirty without clearing `Best`). `ESC` prompts to save if dirty.
  - **TEST:** Same crosshair/aim-line/left-click hit physics as PLAY, plus `d` to drop ball at cursor; does not track `Strokes` or update `Best`.

### Tasks
- [x] **`.gfp` format spec & pure codec (`docs/helpfiles/gfp-format.txt`, `docs/helpfiles/toc.txt`, `disks/golfpaint/gfp_format.h`, `gfp_format.S`, `gfp_format_test.S`):**
  - Write `docs/helpfiles/gfp-format.txt` (pure 7-bit ASCII, `<= 80` cols, linked from `toc.txt`, passes `dos_audit_helpfiles`).
  - Implement pure RV32IMAC header encode/decode/validate helpers in `gfp_format.S` with Tier 1 RAM unit tests wired into `disks/test_suite`.
- [x] **DOS-only conversion, CLI `<file.gfp>` load/save & dirty prompt (`disks/golfpaint/CMakeLists.txt`, `disks/golfpaint/golfpaint.S`):**
  - Remove `golfpaint_boot` target and `#ifdef GOLFPAINT_DOS_EXE` conditionals.
  - Require `<file.gfp>` on the command line (print usage and return non-zero if missing); load existing `.gfp` (starting in `PLAY`) or initialize blank 2-px-bordered canvas (starting in `EDIT`, `file_exists = 0`).
  - Implement `s` save from any mode (full `.gfp` write, clear `dirty`, set `file_exists = 1`) and `ESC` dirty-save prompt in `EDIT` mode (following `fontedit` UX).
- [x] **Mode framework (`m` cycle), editable sprites (crosshair/tee/pin), & mode HUDs (`disks/golfpaint/golfpaint.S`):**
  - Add `PLAY` / `EDIT` / `TEST` mode state cycled with `m`; if Tee or Pin is undefined in `PLAY`, display centered error and wait for `m` or `ESC`.
  - Add editable 16×16 `brush_row` ASCII-art sprites for crosshair, Tee (little post with rectangle sign — ball spawns just above it), and Pin (little post with triangle flag). Sprite 0 = crosshair (`PLAY`/`TEST`) or brush (`EDIT`); Sprite 1 = ball; Sprites 2–3 = Tee & Pin when defined.
  - Render mode-appropriate row-58 HUDs (`Par`/`Strokes`/`Best` with `?` for 0; no title/mode text in `PLAY`) and remove the old debug telemetry HUD.
- [x] **EDIT mode controls (`disks/golfpaint/golfpaint.S`):**
  - Switch to left-click = paint, right-click = erase (including drag and Left-Shift straight-line draw/erase), with a dotted (`DRAW_GLYPH_DITHER25`) Shift guide line.
  - Add `t` (place Tee), `p` (place Pin), `+`/`-` (adjust `Par`), and dirty/`Best`-clearing rules (clear `Best` on any edit other than `Par`).
- [x] **PLAY & TEST gameplay, dotted aim line, pin goal & victory tune (`disks/golfpaint/golfpaint.S`):**
  - In `PLAY`/`TEST`, spawn ball just above Tee; draw dotted (`DRAW_GLYPH_DITHER25`) aim line from ball to crosshair only while ball is sleeping, and bind left-click hit exclusively to that sleeping state; support `r` restart anytime and `d` drop in `TEST`.
  - Add Pin contact detection (small bounding box around Pin), extend the non-blocking piezo state machine to play a short victory tune, update `Best` (persisting to disk iff `file_exists && !dirty`), and show `` `r` to restart ``.
- [x] **Update `disks/golfpaint/README.md` and `F1` help screen:**
  - Sync `F1` help and `disks/golfpaint/README.md` with the final DOS-hosted 3-mode game and `.gfp` format.

---

## OFFSITE_BACKUPS: One-Command Serial Backups to Host

Low-friction way to copy non-trivial user programs and data off Oasis32 onto the host Windows machine (e.g., into a local private GitHub repo for periodic commits) so accidental wipes during rapid iteration never lose work.

### Idea
- **Oasis32 DOS command (e.g., `backup <dir>`):** Packs the target directory into a `.pack` archive and sends it over serial (OAXF) with a preamble identifying it as a backup transfer.
- **`oasis_term.py` auto-receive:** Recognize the backup preamble on the serial stream and automatically save the incoming `.pack` file (or unpack/save it) into a configured host backup directory (e.g., a private GitHub repo working copy ready to commit/push later).

### Tasks
- [ ] **Design protocol & UX:** Settle command name/flags, backup preamble (or OAXF flag/suggested path), host backup directory config in `oasis_term.py`, and whether to store `.pack` files directly or auto-unpack them into the backup repo.
- [ ] **Implement Oasis32 backup tool:** Pack directory and stream over serial with the backup preamble, plus `docs/helpfiles/` entry.
- [ ] **Implement `oasis_term.py` backup receiver:** Detect preamble, receive and save backup automatically with clear console feedback, plus unit tests in `tools/test_oasis_term.py`.

---

## CONFIGURABLE_VRAM: VBLANK-Latched Relocatable Video Buffer Bases

Optional BIOS/Core 1 enhancement allowing user programs to redirect `FRAMEBUF` (and optionally other video buffers) to arbitrary valid addresses in Main SRAM (`0x2000_0000..0x2007_FFFF`) for zero-copy double buffering (page flipping), while preserving `0x2007_2000..0x2007_FFFF` as the 100% backwards-compatible boot/DOS default.

### Architecture
- **Zero scanline timing cost:** Core 1 latches the active base pointer(s) once per frame during VBLANK (~180,000 idle cycles) into Scratchpad Bank 9, preserving the full ~440-cycle worst-case scanline headroom (`internal/docs/VideoArchitecture.md §5.4`). Because Main SRAM (`0x2000_0000..0x2007_FFFF`) is 4-way word-striped across Banks 0–7, a relocated framebuffer has identical AHB5 bandwidth to `0x2007_2000`.
- **BIOS validation & storage:** Expose a BIOS video syscall (e.g., `BIOS_VIDEO_SET_FB_BASE(addr)` / `BIOS_VIDEO_GET_FB_BASE()`, and optionally other regions) that validates 4-byte alignment and strict Main SRAM bounds (`addr >= 0x2000_0000` and `addr + size <= 0x2008_0000`, checking wrap-around) before writing to BIOS-private USB DPRAM so a buggy user program cannot fault Core 1.
- **DOS / exit cleanup:** Reset video base pointer(s) back to the default `0x2007_2000..0x2007_FFFF` addresses on child executable exit/crash in DOS and on BIOS boot/reset.
- **Scope note:** Relocating `FRAMEBUF` alone gives true zero-copy graphics double buffering without touching `BIOS_BLK_TEXT`; relocating `TEXT_BUF`/`TEXT_ATTR`/`FONT_RAM` is a straightforward follow-on if `BIOS_BLK_TEXT` reads active base pointers from USB DPRAM.

### Tasks
- [ ] **Decide scope & BIOS ABI:** Confirm `FRAMEBUF`-only vs. all video regions and allocate syscall ID(s) in `BIOS_BLK_VIDEO` (`include/abi/bios_abi.h`, `docs/helpfiles/bios-video.txt`).
- [ ] **Implement BIOS syscalls & Core 1 VBLANK latch:** Add bounds-checked setter/getter storing pending base(s) in USB DPRAM; update Core 1 VBLANK handler to latch base pointer(s) into Bank 9 and scan from them.
- [ ] **DOS lifecycle reset:** Ensure DOS restores default video base pointer(s) when a child executable exits or traps.
- [ ] **Tests & docs:** Add BIOS bounds-validation and page-flipping tests (verifying tear-free swap and resilience invariant), and update `internal/docs/VideoArchitecture.md`, `docs/helpfiles/video.txt`, and `docs/helpfiles/bios-video.txt`.

---

## DRAW_LIBRARY: 2D Framebuffer Drawing Library (`lib/draw/`)

Pure RV32IMAC user-space static library (`oasis32_draw`) for 1bpp 640×480 graphics with screen-aligned 8×8 glyph fill patterns. Shared by native Oasis32 programs and Itty's `draw.imod`.

### Architecture
- **Pure, RAM-testable core (`draw_ctx`):** All public functions take a caller-owned, 4-byte-aligned 8-byte `draw_ctx` (`{ fb_base, font_base }`, `DRAW_CTX_SIZE = 8`) in `a0` (zero BIOS/DOS dependencies, zero `.data`/`.bss`), keeping every signature—including 8-arg `draw_trifill`—entirely in `a0`–`a7` with no stack arguments. `fb_base` (38,400 B) must be 4-byte aligned; `font_base` is 2,048 B (256 × 8 B glyph-major). Runs directly against `VIDEO_FRAMEBUF_BASE`/`VIDEO_FONT_RAM_BASE`, arbitrary RAM test buffers, or future relocated framebuffers (`CONFIGURABLE_VRAM`).
- **Screen-aligned 8×8 glyph patterns:** `glyph` is masked with `& 0xFF` and indexes `font_base[(glyph & 0xFF) * 8 + (y & 7)]` once per scanline; opaque overwrite (`dst = (dst & ~mask) | (pat & mask)`), blasting interior 32-bit words (`pat * 0x01010101`) so solid (`0x00`/`0xDB`) and dithered/custom glyphs run at identical speed.
- **Clipping, safe range, & primitives:** All coordinates clip silently to `[0..639] × [0..479]`; documented safe signed coordinate range is `[-16384, 16383]` (guarantees overflow-free 32-bit integer arithmetic in `draw_trifill` and `draw_line`):
  - `draw_pixel(ctx, x, y, on)` (`on == 0` black, `on != 0` white) / `draw_get_pixel(ctx, x, y)` (`0` or `1`; `0` out-of-bounds)
  - `draw_hline(ctx, x0, x1, y, glyph)` (half-open `[x0, x1)`, `x1 <= x0` is a no-op; core word-aligned span filler)
  - `draw_rectfill(ctx, x, y, w, h, glyph)` (covers `[x, x+w) × [y, y+h)`; `w <= 0` or `h <= 0` is a no-op)
  - `draw_trifill(ctx, x1, y1, x2, y2, x3, y3, glyph)` (exact integer top-left fill rule: `y in [y_min, y_max)`, `x in [ceil(x_left(y)), ceil(x_right(y)))`, guaranteeing zero gaps and zero overlaps on shared complementary edges)
  - `draw_line(ctx, x1, y1, x2, y2, width, glyph)` (`width <= 0` no-op; `width == 1` patterned thin Bresenham; `width > 1` butt-capped perpendicular quad via integer `draw_isqrt` → 2× `draw_trifill`, with zero-length fallback to centered `width × width` `draw_rectfill`)

### Tasks
- [x] **Public API & docs:** Define `lib/draw/include/draw.h` and write `docs/helpfiles/draw-api.txt` (add to `docs/helpfiles/toc.txt`).
- [x] **Implement `oasis32_draw`:** Implement `draw_pixel`, `draw_get_pixel`, `draw_hline`, `draw_rectfill`, `draw_trifill`, `draw_isqrt`, and `draw_line` in `lib/draw/src/` (per-function `.text.<fn>` sections for `--gc-sections`) and register in `lib/CMakeLists.txt`.
- [x] **Tier 1 RAM unit tests:** Add `draw_test` to `disks/test_suite` covering clipping (negative/off-screen), word/byte boundary alignment, glyph patterns, thin vs. wide lines, `draw_isqrt`, and triangle shared edges (zero gaps, zero overlaps).

---

## RAND_LIBRARY: Pseudorandom Number Generator Library (`lib/rand/`)

Pure RV32IMAC user-space static library (`oasis32_rand`) providing fast, high-quality, deterministic PRNG streams over caller-owned state. Shared by native Oasis32 programs and Itty's `rand.imod`.

### Architecture
- **Algorithm & state:** Canonical Blackman & Vigna `xoshiro128++` (`rotl(s[0]+s[3], 7) + s[0]`, `t = s[1] << 9`, `rotl(s[3], 11)`, $2^{128}-1$ period) stored in a caller-owned, 4-byte-aligned 16-byte `rand_state` struct (`uint32_t s[4]`, little-endian), seeded from a 32-bit integer via bijective `SplitMix32` (`seed += 0x9E3779B9`; `z = (seed ^ (seed >> 16)) * 0x85EBCA6B`; `z = (z ^ (z >> 13)) * 0xC2B2AE35`; `out = z ^ (z >> 16)` — guarantees non-zero state for all $2^{32}$ seeds including `0`).
- **API (zero BIOS/DOS deps, zero `.data`/`.bss`, per-function `.text.<name>` sections):**
  - `rand_seed(state_ptr, seed32)` — pure leaf; initialize 16-byte `rand_state` via 4 `SplitMix32` steps.
  - `rand_next_u32(state_ptr)` — pure leaf; advance state and return next `uint32_t`.
  - `rand_range(state_ptr, lo, hi)` — signed `int32_t` half-open `[lo, hi)` via unbiased rejection sampling (`span = (uint32_t)hi - (uint32_t)lo`, `threshold = (-span) % span`); returns `lo` without advancing state if `hi <= lo`.

### Tasks
- [x] **Public API & docs:** Define `lib/rand/include/rand.h` (including `RAND_STATE_SIZE = 16`) and write `docs/helpfiles/rand-api.txt` (add to `docs/helpfiles/toc.txt`).
- [x] **Implement `oasis32_rand`:** Implement `rand_seed`, `rand_next_u32`, and `rand_range` in `lib/rand/src/` (per-function `.text.<fn>` sections for `--gc-sections`) and register in `lib/CMakeLists.txt`.
- [x] **Tier 1 RAM unit tests:** Add `rand_test` to `disks/test_suite` verifying exact reference `xoshiro128++`/`SplitMix32` test vectors, seed independence, and `rand_range` bounds/edge cases.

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
