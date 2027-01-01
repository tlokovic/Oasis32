# Oasis32 In-Flight Task Tracking

This document tracks ongoing and upcoming engineering improvements,
testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features for Oasis32.

Our guiding priorities are Reliability/Testability first, RAM code size a
close second, runtime third, and code reuse a distant fourth.

**Completed-item hygiene:** Keep `[x]` items only while actively working on related subsystems or when they provide useful ramp-up context for upcoming tasks. Prune them once they stop adding orientation value—completed items burn context, go stale quickly, and obscure where we're heading.

*(For test-suite architecture, `hw_test.obt`, and how to run tests on host and Oasis32, see `host/docs/Testing.md`; for workspace layout, import discipline, and on-system docs conventions, see `AGENTS.md`.)*

*(Current baseline: Oasis-first repo layout live (`o32/`, `ws/`, `host/`) with direct-to-workspace CMake outputs (`o32/build/`, `ws/build/`), direct `oasis32_pack.py -e build` workspace packing (`build/o32.opack`, `build/ws.opack`), `main.mw` entrypoint convention, and hierarchical `build.cq`/`test.cq`/`install.cq` scripts (`o32/test.cq` -> `bios`/`lib`/`dos`/`midway`, `ws/test.cq` -> `apps/golfpaint`/`itty`, plus `ws/itty/test_hw.cq` and unified bare-metal `o32/hw_test/main.mw` -> `hw_test.obt` with post-test interactive `hw_demo`/`churn_vram` menu — all verified green on real Oasis32 hardware with serial-mirrored output). Legacy `gas`/`ld` retired (`legacy-gas-ld-final`); zero external compilers (`project(Oasis32 LANGUAGES NONE)`). Idempotent `^` (`ROOT`), `%` (build mirror), and `$` (source mirror) path anchors are live across `o32/lib/path.mw`, DOS (`mkdir -p`, etc.), Midway, and `run_cq.py`, with 3-layer import discipline enforced by `host/tools/test_import_discipline.py`. Native Oasis32 Midway (`mwa.oex`, `mwc.oex`, `mwtest.oex` in `o32/midway/`) passes Stage 1 -> 2 -> 3 bit-for-bit self-hosting (`mwa2 == mwa3` 126,060 B, `mwc2 == mwc3` 170,596 B) both in `DosSim` (`host/tools/run_all_tests.py` now includes `self-host` as its 10th suite, 51/51 build-all targets) and on real Oasis32 hardware (`o32/midway/selfhost.cq`, `o32/bios/build.cq`, `o32/dos/build.cq`). `mwc.oex` writes `<stem>.core.mw` to the `%` build mirror when `ROOT` exists (else `/tmp` with `rm`), `mwa.oex` prints `Wrote output <abs_path>.`, both write `er`-compatible `/tmp/error` logs (including up to 8 `@inst` expansion frames), and `mwc`/`mwa`/`dl`/`unpack` yield cooperatively during I/O.)*

## BUGS: Known & Latent Bugs

Concrete defects, overflow/wrap-around hazards, and correctness issues:

*(None currently.)*

---

## REMAINING_USER_TESTING: Batched On-Device Hardware Verification

Hardware tests queued from recent host-verified work (batch-run after transferring updated `dos.obt` + `o32_src.opack` / `ws_src.opack` and running `reinstall`):

- [ ] **DOS Tier-1 unit tests (`o32/dos/test.cq`):** Verify all 9 Tier-1 suites pass on hardware (including new `uf2_core`, `mkdos_core`, and `write_obt_core`).
- [ ] **Native `bin_to_uf2` & `o32/bios/build.cq`:** Verify `help bin_to_uf2` renders cleanly and `^/bios/build.cq` builds `^/build/bios/bios.bin` and `^/build/bios/bios.uf2` end-to-end on Oasis32 (plus `^/bios/build_image.cq` standalone).
- [ ] **Native `mkdos` & `o32/dos/build.cq`:** Verify `help mkdos` renders cleanly, `^/dos/build_kernel.cq` works standalone, and `^/dos/build.cq` builds all 24 DOS tools, `mwa`/`mwc`, kernel, and `^/build/dos/dos.obt` end-to-end on Oasis32.
- [ ] **Native `pack -e` & workspace archives:** Verify `help pack` shows `-e <pattern>` and `^/pack_src.cq` builds `%/o32_src.opack` and `%/ws_src.opack` cleanly on Oasis32.
- [ ] **Native `write_obt` (in-place & `-s` swapped card):**
  - Verify `help write_obt` renders cleanly.
  - Test in-place update (`write_obt ^/build/dos/dos.obt`), then `reinstall` and `restart` to confirm Oasis32 boots the natively built `dos.obt` with user volume (`LBA 65536+`) intact.
  - Test swapped-card mode (`write_obt -s`) on a spare SD card (both a small `<= 320 KiB` image like `hw_test.obt` and a multi-pass image like `dos.obt`), confirming the removal-latch guardrail catches forgetting to swap cards and the target card boots cleanly.
- [ ] **Try PATH-based shortcuts in host/bin.**

---

## SELF_HOSTING_REFINEMENTS: Self-Hosting Ergonomics & Polish

Follow-ups surfaced during real-hardware self-hosting on Oasis32:

- [ ] **Detect & diagnose duplicate-module-path collisions in `mwc`/`mwa`:** When the same logical library is loaded twice via two different canonical paths (e.g. `^/lib/bufio.mw` -> `/o32/lib/bufio.mw` and bare `"bufio.mw"` -> `/dos/lib/bufio.mw`), emit a clear diagnostic instead of hitting an opaque `limit exceeded` or risking duplicate-static / nominal-type UB.
- [ ] **Design Itty installation & self-contained `ws/itty/test.cq` (`ws/itty/install.cq`, `ws/itty/test.cq`, `ws/itty/ittytest/`):** Decide how `ws/itty/install.cq` (building and installing `ittyc`, `vm_stub`, `.imod` bindings, and helpfiles into `/bin`, `/lib/itty`, `/lib/helpfiles` with `mkdir -p`) relates to `ws/itty/test.cq` so `ws/test.cq` just works on a freshly formatted SD card without unwanted installation side-effects (e.g., whether `test.cq` calls `install.cq` / a minimal `.imod` staging step, or `ittytest` accepts an `.imod` directory flag pointing at `^/build/itty/bindings`).
- [ ] **Run `@LEVEL plus` `.mwtest` cases natively on Oasis32 (`o32/midway/mwtest/`, `o32/midway/test.cq`):** Factor native Midway conformance into a two-executable pipeline so all 238 `.mwtest` cases (138 core + 100 plus) run on hardware without exceeding the 392 KB TPA: a `mwtest_plus.oex` (linking `mwc`) checks `@LEVEL plus` `@EXPECT_ERR` cases directly and lowers positive `@LEVEL plus` cases into a synthetic `@LEVEL core` `.mwtest` file, which `mwtest.oex` then assembles and `@RUN`s in a fresh TPA.

---

## FULL_SELF_HOSTING: Native `.obt` Disk Writer

Final native Oasis32 tool needed for 100% end-to-end self-hosting (rebuilding, bundling, and installing BIOS, DOS, and boot images entirely on Oasis32 hardware with zero host build tools; `bin_to_uf2` and `mkdos` are tracked in `INCREMENTAL_BUILDS` below):

- [x] **Native `.obt` disk writer (`write_obt`, `o32/dos/tools/write_obt/`):** Validate an `.obt` boot image (`"OA32"` magic, load/entry bounds, payload size, streaming CRC-32, `<= 65536` sectors) and write it to LBA `0+` of either (a) the current SD card in place (default, streaming, guarding user OAFS at LBA `65536+` with `"yes"` confirmation) or (b) a swapped-in second SD card (`-s` / `--swap`, 320 KiB chunked multi-pass buffer with hardware removal-latch verification, `BIOS_DISK_INIT`, and reinsert-source prompt), plus Tier-1 unit tests, `DosSim` tests, and `o32/helpfiles/write_obt.txt`.

---

## INCREMENTAL_BUILDS: Host-First Incremental Builds, CMake/Ninja Retirement & `OAFS_WRITE_SEQ`

Simple, low-ceremony incremental builds for both host and Oasis32 without a separate build-graph DSL: `.cq` scripts express precursor order, compilers skip up-to-date outputs by default (`-f` or deleting `build/` forces a clean rebuild), and `b` provides a convenient single-command launcher. Prove the model on host first (using OS `mtime`) to retire CMake/Ninja, then bring the exact same model to Oasis32 via `OAFS_WRITE_SEQ`.

### Design
- **Host-first validation (OS `mtime`):**
  - `mwc.py` / `mwa.py` check `all(exists(OUT))` and `min(out.mtime) > max(in.mtime)` across entry + transitive `@import` + `@incbin` inputs (bypassed on `-f`/`--force`, `--emit-core`, `--emit-expanded`, `--map`, `--size`).
  - **Self-describing `.cq` headers (`# @output "<path>"` / optional `# @input "<path>"`):** Leading `# @output "<path>"` comment lines in `.cq` scripts (matching Midway's `@output` syntax) let `oasis_term.py` auto-discover non-Midway buildable artifacts (e.g., `bios.uf2`, `dos.obt`, `.opack` archives) alongside `.mw` `@output` files — eliminating any separate target registry. When a `.cq` script also declares `# @input "<path>"` lines, the `.cq` runner (`run_cq.py` on host, and optionally Oasis32 DOS once `OAFS_WRITE_SEQ` lands) can treat `@input`/`@output` as authoritative and skip the entire `.cq` script when up to date — giving dirty-checking to arbitrary tools without needing a per-tool `--depfile` protocol.
  - Host builds run `.cq` scripts (`o32/build.cq`, `ws/build.cq`) via `run_cq.py` + `host/tools/oasis_cli/` mirrors (`mkdos.py`, `bin_to_uf2.py`, `oasis32_pack.py`), retiring `CMakeLists.txt` and `host/cmake/` completely once `oasis_term.py` no longer depends on CMake and `audit_helpfiles.py` lives in `host/tools/test_*.py`.
- **On-device parity (`OAFS_WRITE_SEQ`):**
  - Store `uint32_t write_seq` in the OAFS superblock reserved area (`0x3C`) with RAM lease batching (e.g., `+64` per superblock flush, crash-safe) and stamp each 64-byte directory entry `reserved` field (`0x0C`) with `uint32_t mtime_seq` on create/write/truncate.
  - Because `format` and `reinstall` copy `/dos/*` onto the user partition, `/dos/lib/*` receives the user partition's `write_seq` when copied (`reinstall` automatically invalidates stale builds); stamp read-only LBA 128 fallback entries with `mtime_seq = 0`.
  - Native `mwc.oex`/`mwa.oex` check `min(out.mtime_seq) > max(in.mtime_seq)` after Pass P0a/C0 (opening `.core.mw` lazily before Pass P1) with `-f` to force rebuild.

### Tasks (Host-First Sequence)
- [x] **Split `host/tools/run_cq.py` into explicit host mode (default) and emulated mode (`--emu`):**
  - **Host mode (default):** Runs strictly against the real host filesystem (built-ins including `mkdir -p`, nested `.cq`, and `OASIS_CLI_REGISTRY` host Python mirrors) with zero `DosSim`; cleanly rejects `.oex` execution with a hint to pass `--emu`.
  - **Emulated mode (`--emu`):** Initializes a `VirtualOafsDisk` upfront (seeded with `/dos/bin/*.oex`, `/dos/lib/*`, and the target workspace tree) and executes the entire `.cq` tree inside `DosSim` with zero host filesystem writes. Update `run_all_tests.py` (`cq-unit-o32`/`cq-unit-ws`), `test_run_cq.py`, and `host/docs/Testing.md`.
- [x] **Add `# @output "<path>"` `.cq` build scripts for non-Midway artifacts (`bios.uf2`, `dos.obt`, `o32_src.opack`, `ws_src.opack`):**
  - **BIOS:** Move the existing `mwc`-only script to `o32/bios/build_image.cq` (staying runnable natively on Oasis32 until native `bin_to_uf2.oex` exists); make `o32/bios/build.cq` declare `# @output "%/bios.uf2"`, call `./build_image.cq`, and run `bin_to_uf2 %/bios.bin %/bios.uf2`.
  - **DOS:** Move the existing kernel-only script to `o32/dos/build_kernel.cq` (staying runnable natively on Oasis32 until native `mkdos.oex` exists); add `o32/dos/tools/build.cq` for the 21 DOS tools; make `o32/dos/build.cq` declare `# @output "%/dos.obt"`, call `./build_kernel.cq`, `./tools/build.cq`, `mwc ^/midway/mwa/main.mw`, `mwc ^/midway/mwc/main.mw`, and `mkdos ./dos.manifest`.
  - **Workspace source archives:** Add `o32/pack_src.cq` (`# @output "%/o32_src.opack"`, `mkdir -p %`, `pack -e build ^ %/o32_src.opack`) and `ws/pack_src.cq` (`# @output "%/ws_src.opack"`, `mkdir -p %`, `pack -e build ^ %/ws_src.opack`), keeping all outputs inside each workspace's `build/` with zero top-level `build/` directory.
  - Verify all four scripts run cleanly in `run_cq.py` host mode so `oasis_term.py` needs zero separate target registry.
- [x] **Implement native `bin_to_uf2` (`o32/dos/tools/bin_to_uf2/`):**
  - Pure `@at ?` UF2 encoder/validator (`uf2_core.mw` + `uf2_core_test.mw`) and streaming DOS executable (`main.mw` -> `/dos/bin/bin_to_uf2.oex`), matching `host/tools/oasis_cli/bin_to_uf2.py` byte-for-byte (`RP2350_RISCV` family + RP2350-E10 `--abs-block`) so `o32/bios/build.cq` runs identically on host and Oasis32.
  - Wire into `o32/dos/tools/build.cq`, `o32/dos/dos.manifest`, `o32/dos/unit_tests.mw`, `host/tools/run_mw_tests.py`, `DosSim` parity test, and `o32/helpfiles/bin_to_uf2.txt` + `commands.txt`.
- [x] **Implement native `mkdos` (`o32/dos/tools/mkdos/`):**
  - Two-pass streaming DOS bundler (`mkdos_core.mw` + `mkdos_core_test.mw` + `main.mw` -> `/dos/bin/mkdos.oex`) matching `host/tools/oasis_cli/mkdos.py` byte-for-byte within the 392 KB TPA so `o32/dos/build.cq` runs identically on host and Oasis32.
  - Wire into `o32/dos/tools/build.cq`, `o32/dos/dos.manifest`, `o32/dos/unit_tests.mw`, `host/tools/run_mw_tests.py`, `DosSim` parity test, and `o32/helpfiles/mkdos.txt` + `commands.txt`.
- [x] **Add `-e <pattern>` exclude flag to native `pack` (`o32/dos/tools/pack/main.mw`, `o32/helpfiles/pack.txt`):** Match `host/tools/oasis32_pack.py -e` (including allowing output inside source tree when excluded) so `o32/pack_src.cq` and `ws/pack_src.cq` run identically on Oasis32.
- [x] **Decouple `oasis_term.py` from CMake:**
  - Extract shared target discovery (`host/tools/oasis_targets.py`, shared with `run_self_host.py`) that scans `.mw` files for `@output` (with `%`-`@incbin` precursors) and `.cq` files for leading `# @output "<path>"` headers.
  - Update `host/tools/oasis_term.py`: run discovery on startup, replace **Configure** with **Refresh Targets**, make **Clean** delete `o32/build/` and `ws/build/` directly in Python, and run `mwc.py` / `run_cq.py` directly for **Build** / **Build & Send**.
- [x] **Default `mtime` dirty-checking in `mwc.py` & `mwa.py` (with `-f`):** Skip lowering/assembly when all `@output`s exist and are newer than all static inputs (`@import`/`@incbin`, optionally compiler `.py` sources); bypass on `-f`/`--force` or inspection flags.
- [x] **Replace CMake/Ninja with `.cq` scripts & host tooling:** Add/complete `o32/build.cq` and `ws/build.cq` (with `# @output "<path>"` / optional `# @input "<path>"` headers and host-side dirty-checking in `run_cq.py`), add a `host/bin/` folder of 1-line `.cmd` shims (`mwc`, `mwa`, `cq`, `mkdos`, `oasis_term`, etc.) for optional `PATH` ergonomics, move `audit_helpfiles.py` into `host/tools/test_*.py` (`run_all_tests.py tools`), retire `CMakeLists.txt` and `host/cmake/`, and update `host/docs/Building.md`.
- [ ] **Wire incremental `o32/build.cq` pre-step into `run_all_tests.py` & missing-`/dos/bin` hint in `run_cq.py --emu`:** Keep `run_cq.py --emu` strictly read-only on host (printing a hint to run `o32/build.cq` if a `/dos/bin/*.oex` is missing), and have `run_all_tests.py` run a fast incremental host-mode `o32/build.cq` step before `cq-unit-o32`, `cq-unit-ws`, and `self-host` so tests work from a clean checkout.
- [ ] **Validate host incremental workflow:** Road-test full, incremental, clean, and `oasis_term.py` build-and-send workflows to confirm the model handles all cases cleanly before porting to Oasis32.
- [ ] **Implement `OAFS_WRITE_SEQ` (`o32/lib/oafs.mw`, `host/tools/oasis_cli/mkdos.py`, `host/tools/dos_sim.py`, `o32/helpfiles/oafs-*.txt`):** Add superblock `write_seq` with lease batching, directory-entry `mtime_seq` stamping, `mtime_seq = 0` for read-only install volumes, programmatic stat exposure, and unit/SD tests.
- [ ] **Incremental dirty-checking in native `mwc.oex`/`mwa.oex` (and `ittyc` / optional `.cq` `# @input`/`# @output`):** Check `min(out.mtime_seq) > max(in.mtime_seq)` over `@import`/`@incbin`/`@output` (opening `.core.mw` lazily in `mwc`), add `-f` force flag, evaluate `.cq` `# @input`/`# @output` checking in DOS `launch.mw`, update `o32/midway/helpfiles/midway-oasis32.txt`, and add `DosSim` tests.
- [ ] **Simple extension-based build launcher (`b`):** Accepts one or more buildable files, looks up extension-to-tool mappings in `/lib/build_tools` then `/dos/lib/build_tools` (e.g. `.mw: mwc`, `.ity: ittyc`), and queues the matching build command(s) via `/tmp/cmdqueue`, plus `o32/helpfiles/b.txt`.

---

## MIDWAY_POLISH: Midway Tooling, Build Ergonomics & Spec Follow-Ups

Items surfaced while road-testing Midway Core/Plus on real Oasis32 targets:

- [ ] **Monotonic shrinking, RVC compression & `--opt size` codegen tightening (reclaiming 64 KB DOS headroom; defer until post-self-hosting):**
  - Pass C1 monotonic shrinking for forward `li` across Python and Oasis32;
    evaluate opt-in RVC auto-compression for hand-written Core assembly
    (beyond `@fn` codegen's direct `c.*` emission).
  - Direct call-argument lowering in `--opt size` `@fn` codegen: load simple
    local/constant/register arguments directly into `a0`–`a7` instead of
    spilling every multi-argument call to `sp` via `c.swsp` and immediately
    reloading via `c.lwsp`.
  - Eliminate redundant expression-stack/branch register shuffles (`c.mv t1, t0;
    c.mv t0, t3; op t0, t0, t1` -> `op t0, t3, t0`; `c.mv t0, t3; bne t0, t1`
    -> `bne t3, t1`) and emit `c.li rd, -1` for `0xFFFF_FFFF`.
  - Evaluate whole-program (cross-scope) static string literal deduplication
    beyond the existing per-scope `str_pool` dedup under `--opt size`.
- [ ] **Deferred language ergonomics (post-self-hosting):**
  - Support array literal initializers (`[1, 2, 3]`) for inner `@fn` `static`
    (and optionally stack `let`) declarations, matching outer `@static`.
  - Evaluate by-value struct passing/returning.

---

## FEATURES: Feature & Tooling TODOs

Short-term feature and tooling additions:

- [ ] **O(1) `df` via `free_list_count` in OAFS superblock (`lib/oafs.mw`, `tools/oasis_cli/mkdos.py`, `docs/helpfiles/oafs-*.txt`):** Track the number of sectors currently on `free_list_lba` in the OAFS superblock (incremented on free, decremented on alloc) so `oafs_disk_stat_space` and `df` are O(1) instead of walking tens of thousands of freed SPI sectors after large deletions.
- [ ] **(Optional / Future) Midway compiler `--stack-check` prologue bounds checking:** Automatically emit `stack::check()` (or inline `sp` bounds check) in `@fn` prologues when `--stack-check` is enabled.
- [ ] **Human-readable `mcause` names in BIOS `trap_fault` (`bios/private/abi_dispatch.mw`):** Decode common synchronous exception codes (`0`–`7`, `11`) to short descriptive strings alongside `mcause`/`mepc`/`mtval` (plenty of Flash available).
- [ ] **`ed` editor "Recent Files" panel (`Ctrl-R`) (`dos/tools/ed/`, `docs/helpfiles/ed.txt`):**
  - Similar UX to the `list files` (`Ctrl-L`) panel, but lets the user cursor through the N most recent edits recorded in `/tmp/ed_state` rather than browsing directory structure.
  - Listed most-recent-first with the currently open file omitted, so `Ctrl-R` then `Enter` quickly toggles between the two most recent files.
  - Pressing `Enter` on a recent file checks dirty state (same as `list files`): refuses if dirty, otherwise opens that file *at its saved view location*.
  - `Esc` exits the recent files panel back to the editor.
  - `Ctrl-R` opens the recent files panel from the editor window (paralleling `Ctrl-L` for `list files`); `Ctrl-R` is also allowed inside `list files`, and `Ctrl-L` is allowed inside `recent files` to switch panels directly.
  - `Ctrl-S` is allowed inside both `list files` and `recent files` to save the current buffer when dirty state prevents switching (update the dirty-file status message to mention `Ctrl-S`).

### OAXF Suggested Path & Interactive `dl`
- [ ] **Extend OAXF protocol with optional suggested path & `OAXF_CTRL_WAIT` (`lib/oaxf/`, `tools/oaxf_*.py`, `docs/helpfiles/oaxf-protocol.txt`, `docs/helpfiles/oaxf-api.txt`):**
  - Allocate a Start Packet flag bit (e.g., `OAXF_FLAG_HAS_PATH = 0x0001`) to carry an optional suggested destination path (relative or absolute); keep `flags == 0` 100% wire-compatible with v1 / BIOS bootloader (`bios/private/oaxf_rx.mw`).
  - Add non-terminal `OAXF_CTRL_WAIT` control byte so receivers can keep the sender's 5-second control timeout alive while waiting on interactive user prompts without losing dead-link detection.
  - Update `lib/oaxf`, `tools/oaxf_core.py`, `tools/oaxf_send.py`, `tools/oaxf_recv.py`, `tools/oasis_term.py`, `ul`, and tests/docs.
- [ ] **Optional `<path>` and interactive prompts in `dl` (`dos/tools/dl/`, `docs/helpfiles/dl.txt`):**
  - Make `<path>` optional on `dl` (and add `-f` to accept a suggested path without prompting):
    - CLI `<path>` provided: use it and ignore any OAXF suggestion.
    - No CLI `<path>` + OAXF suggests a path: print the target path (and overwrite note if applicable), send `OAXF_CTRL_WAIT` keepalives while prompting yes/no in the DOS response bar (unless `-f`).
    - No CLI `<path>` + no OAXF suggestion: notify the user and prompt for a destination path in the DOS response bar while sending `OAXF_CTRL_WAIT` keepalives.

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
- **Zero scanline timing cost:** Core 1 latches the active base pointer(s) once per frame during VBLANK (~180,000 idle cycles) into Scratchpad Bank 9, preserving the full ~440-cycle worst-case scanline headroom (`docs/internal/VideoArchitecture.md §5.4`). Because Main SRAM (`0x2000_0000..0x2007_FFFF`) is 4-way word-striped across Banks 0–7, a relocated framebuffer has identical AHB5 bandwidth to `0x2007_2000`.
- **BIOS validation & storage:** Expose a BIOS video syscall (e.g., `BIOS_VIDEO_SET_FB_BASE(addr)` / `BIOS_VIDEO_GET_FB_BASE()`, and optionally other regions) that validates 4-byte alignment and strict Main SRAM bounds (`addr >= 0x2000_0000` and `addr + size <= 0x2008_0000`, checking wrap-around) before writing to BIOS-private USB DPRAM so a buggy user program cannot fault Core 1.
- **DOS / exit cleanup:** Reset video base pointer(s) back to the default `0x2007_2000..0x2007_FFFF` addresses on child executable exit/crash in DOS and on BIOS boot/reset.
- **Scope note:** Relocating `FRAMEBUF` alone gives true zero-copy graphics double buffering without touching `BIOS_BLK_TEXT`; relocating `TEXT_BUF`/`TEXT_ATTR`/`FONT_RAM` is a straightforward follow-on if `BIOS_BLK_TEXT` reads active base pointers from USB DPRAM.

### Tasks
- [ ] **Decide scope & BIOS ABI:** Confirm `FRAMEBUF`-only vs. all video regions and allocate syscall ID(s) in `BIOS_BLK_VIDEO` (`bios/public/bios.mw`, `docs/helpfiles/bios-video.txt`).
- [ ] **Implement BIOS syscalls & Core 1 VBLANK latch:** Add bounds-checked setter/getter storing pending base(s) in USB DPRAM; update Core 1 VBLANK handler to latch base pointer(s) into Bank 9 and scan from them.
- [ ] **DOS lifecycle reset:** Ensure DOS restores default video base pointer(s) when a child executable exits or traps.
- [ ] **Tests & docs:** Add BIOS bounds-validation and page-flipping tests (verifying tear-free swap and resilience invariant), and update `docs/internal/VideoArchitecture.md`, `docs/helpfiles/video.txt`, and `docs/helpfiles/bios-video.txt`.

---

## CLEANUPS: Drift, Hygiene & Minor Polish

Code drift, doc/code mismatches, naming inconsistencies, and small non-behavioral cleanups:

- [ ] **Omit redundant `cd` bracketing when a `.cq` script is already in `cwd` (`dos/private/launch.mw`, `tools/run_cq.py`):** Skip injecting the pre- and post-`cd` lines when `cq_dir == prev_cwd` (saves two echoed lines and two SD rewrites).
- [ ] **Add unit tests for `tools/oasis_cli/mkdos.py` (`tools/test_mkdos.py`):** Cover declarative manifest parsing (`DIR`/`FILE`/`TEXTFILE`/`TEXTGLOB`/`TEXTTREE`), `//` `ROOT` path resolution + escape rejection, CRLF normalization, and valid OAFS superblock/bundle output.

---

## DECOMPOSITION: Subsystem Decomposition & Testability (Opportunistic)

Pull from these incrementally when actively modifying a subsystem (prioritizing active layers like `lib/oafs`, `lib/oaxf`, `launch.mw`, and `syscall.mw` over already-stable BIOS/UI code):

### `lib/oaxf` (Currently ZERO Automated Tests — Planned `oaxf_test` Tier 1 Suite)
- [ ] **Unit-test `oaxf_crc16_update` (`lib/oaxf/oaxf.mw`)** — standard vectors, incremental chaining, `len == 0`, upper-16-bit masking.
- [ ] **Add pure framing + mockable I/O seam for self-contained RAM tests:**
  - Extract pure Start/Data packet encode/validate helpers (`"OAXF"` magic, `flags`, `pkt_len` bounds, CRC).
  - Isolate the ~3 UART/timer primitives (`tx_buf`, `rx_byte_timeout`, `time_us`) behind a swappable I/O seam so `test_suite` / `unit_tests` can run scripted-byte-stream tests of multi-chunk transfers, 0-byte transfers, CRC → NAK → retry recovery, 16-bit `seq` wrap-around, timeouts, and peer cancels without a host-side script.
- [ ] **Decide on `bios/private/oaxf_rx.mw` duplication:** `oaxf_rx.mw` is a near line-for-line duplicate of `lib/oaxf` and already uses only public `ecall`s. Either (a) add `oaxf_recv_begin_with_byte0` to `lib/oaxf` and share it, or (b) keep separate for BIOS/user build-boundary purity and share wire-format test vectors.
- [ ] **Drop unnecessary `ra` save/restore** on `ecall`-only leaf functions (`oaxf_tx_buf`, `oaxf_rx_byte_timeout`).

### `lib/oafs` (SD-Only Integration Tests; No Isolated Pure Unit Tests)
- [ ] **Extract pure validators & math for RAM-only unit testing:**
  - `validate_superblock` from `oafs_disk_open` (`lib/oafs/oafs_disk.mw`).
  - `validate_block_header` from `read_block` (`lib/oafs/oafs_internal.mw`).
  - Unit-test existing `validate_copy_str` (`lib/oafs/oafs_internal.mw`).
  - Isolate `oafs_file_seek` signed/unsigned target, wrap, and clamping math (`lib/oafs/oafs_file.mw`).
- [ ] **Deduplicate internal invariants:**
  - Canonical Cursor Invariant check (copied 3× in `lib/oafs/oafs_file.mw`).
  - LBA range check (`data_lba <= lba < first_unchained_lba`, repeated ~8×).
- [ ] **Optional block-device ops seam / mock backend:** Allows fault injection (`OAFS_ERR_CORRUPT`, `ERR_IO`, `ERR_NO_DEVICE`) without wearing or corrupting a physical SD card.
- [ ] **Minor cleanups:** Remove redundant double `validate_copy_str` call in `oafs_disk_set_label` (`lib/oafs/oafs_disk.mw`); evaluate replacing private `streq` (`lib/oafs/oafs_internal.mw`) with `lib/strings:str_eq`; drop unnecessary `ra` save/restore on `cache_read`/`flush` when logging is disabled.

### `dos/private` (Tight 64 KB RAM Budget)
- [ ] **Export syscall validators as zero-cost internal testable seams (`dos/private/syscall.mw`)** — `dos_validate_ro_cstr` and `dos_validate_exe_buf` are already pure leaves; unit-test wrap-around, `size == 0`, and `DOS_EXE_RAM_BASE - 1` boundaries.
- [ ] **Unit-test `dos_crc32_update` (`dos/private/launch.mw`)** — already a pure leaf.
- [ ] **Separate pure state mutations from VRAM rendering in interactive UI components:**
  - `dos/private/prompt.mw`: line-editor insert/backspace/delete + 16-entry circular history, duplicate suppression, draft save/restore, and busy/response prompt state.
  - `dos/private/console.mw`: scrollback ring buffer, pending-wrap (`col == 80`) semantics, and scroll-pinning math.
  - `dos/private/ui.mw` (`dos_ui_render_sep`): pure 80-byte separator line formatter with left-truncation (`"..."`) testable with buffer canaries.
- [ ] **Code-size & duplication cleanups inside DOS:**
  - Replace `prompt.mw:dos_streq` and `dos_strcpy_len` with `lib/strings` (`str_eq`, `str_copy`, already linked).
  - Deduplicate `cmd_format`/`cmd_unformat` `"yes"` confirmation and `dos_console_render` row-copy loop (`console.mw`).
  - Remove dead/duplicate `.rodata` strings (`cmd.mw` unused `str_unknown_cmd`; `disk.mw`/`ui.mw` duplicates).
  - Lower-priority pure seams: `cmd_format` flag parser and `dos_disk_poll` 5-state transition logic (`disk.mw`).

### `bios/private` (Currently ZERO Automated Tests)
- [ ] **`bios/private/input.mw` — Extract HID protocol & diff state machines:**
  - Extract pure `hid_feed_byte(state_ptr, byte)` from `input_uart1_irq_handler` so the UART1 ISR becomes a thin FIFO-drain loop.
  - Decouple `hid_process_kbd` from direct `TIMER0_BASE` MMIO pokes (return repeat action for ISR glue to apply) and pass `state_ptr` in `a0`.
  - Pass `a0 = state_ptr` to `hid_process_mouse` (already 100% pure) and export as an internal testable seam.
  - Unit-test `input_kbd_keycode_to_ascii` (already a pure leaf).
- [ ] **`bios/private/bootloader.mw` — Unit-test existing pure leaves & clean up duplication:**
  - Unit-test `boot_validate_header`, `boot_crc32`, and `boot_memmove`.
  - Replace inline byte-copy loops with `boot_memmove`.
  - Remove dead unreferenced functions `boot_probe_sd` and `boot_serial_read_buf`.
  - Consider factoring the shared arbitrary-chunk 32-byte header / sector accumulator between `boot_from_serial` and `boot_write_sd`.
- [ ] **`bios/private/video.mw` — Test pure sprite blitter in-place:**
  - `core1_draw_sprite_list` and `core1_rev16_pair_t6` are 100% pure with high clipping/flip/blend edge-case density. Test them in-place via a small trampoline that initializes pinned `s5`/`s11` and fake buffers—**do not** change their calling convention.
- [ ] **Minor BIOS cleanups:**
  - Consolidate identical `main.mw:boot_text_puts` and `bootloader.mw:boot_dvi_puts`.
  - Low priority: `text.mw` 80×60 console state machine (`text_putc`, `text_scroll_up`/`down`) could be decoupled from hardcoded buffer addresses if we ever want isolated tests.

---

## MEMORY_SAVINGS: Additional Memory Savings (If Needed)

Optional Oasis32-side DOS RAM reserves to pull from for the 64 KB `DOS_RAM` window (`0x2000_0000..0x2001_0000`, 4,096 B minimum stack). Under Midway Plus `--opt size` (with 128-row scrollback), `dos` currently uses **56,232 B** (`41,256 B` payload + `~14,976 B` BSS = **~9,304 B** stack headroom / **+5,208 B** slack above minimum stack; compiler-side `--opt size` codegen wins are tracked under `MIDWAY_POLISH`).

When working on RAM/code-size changes, be sure to use the build-time size reports (before and after) to give a breakdown of what savings were achieved in which areas.

- [ ] **Move `format`, `reinstall` (and optionally `unformat`) out of resident DOS into the install partition (~4,400–5,600 B reclaimable)**
  - Run them directly from the LBA 128 install volume (paired with a disk-swap pause convention for formatting/cloning other SD cards).
  - Moving `format` + `reinstall` reclaims ~3,440 B of `cmd.mw` code/strings plus ~972 B of `oafs::code` (`oafs_disk_format`, `oafs_disk_get_info`, `oafs_dir_read`, `oafs_file_open_lba` -> `oafs::extra`) = **~4,400 B**; also moving `unformat` reclaims another **~1,100–1,200 B**.
- [ ] **Split `lib/bios/bios.mw::syscalls` into per-subsystem scopes (~400 B reclaimable)**
  - `bios::syscalls` is 528 B (40 wrappers), of which resident DOS calls 12 (~100 B).
- [ ] **Revisit DOS history buffer (`dos_hist_buf`: 2,048 B = 16 × 128 B)**
  - Reducing to 8 entries saves 1,024 B.

---

## LAGOON: Statically Typed, Garbage-Collected Language (Future)

Long-term successor to dynamic `itty` (living in its own downstream repo): **Lagoon** (`.lg`), a memory-safe, garbage-collected high-level language with Midway-Plus-style static types, targeting Oasis32 via Midway Core (`.core.mw` -> `mwa`). Applies Midway's ergonomics and self-describing build model with a focus on **memory safety** rather than memory-intimacy (closest relatives: Go / Oberon).

### Core Design
- **Self-describing & Midway-aligned file conventions:**
  - Single `.lg` extension for all Lagoon files, hermetic modules (with defined initialization semantics since Lagoon is side-effectful), and strict local vs. library path resolution.
  - Respects the same `ROOT` tag file and parallel `build/` directory conventions as Midway, avoiding external build-system scaffolding.
- **Unboxed value types (zero tag bits):** Full-width fixed-size primitives (`u8`/`i8`, `u16`/`i16`, `u32`/`i32`, `bool`) and value structs stored inline on the stack or in structs/arrays — eliminating Itty's 31-bit tagged-integer hack.
- **GC-managed reference types (heap, bounds-checked):** Strings, growable slices/arrays (`[T]`), and heap-allocated objects (`ref struct` / `class`) for recursive data structures.
- **Exact (precise) GC without pointer tagging:**
  - Static `.rodata` type descriptors (size + pointer bitmask) indexed by a 4-byte object header; scalar arrays (`[u8]`, `[i32]`) skip GC payload scanning entirely.
  - Shadow stack for exact root tracking of GC-reference locals (scalar locals stay in registers and the normal RV32 stack).
  - Prefer a ~100%-RAM collector over Cheney 2-space (avoiding the 50% semispace tax in a 392 KB TPA, since value types cut allocation churn sharply and native RV32 makes pauses tiny): either **Lisp 2 sliding mark-compact** (O(1) bump alloc, zero fragmentation) or **coalescing mark-sweep** (minimal code size, non-moving pointers for trivial BIOS/DOS syscall interop). Both share the exact same compiler root/descriptor contract and are swappable later.
- **Lexical lambdas & selective capture (zero-cost normal frames):** Static name-resolution marks only variables actually captured by inner lambdas; uncaptured locals and non-capturing functions stay 100% on the RV32 stack/registers with zero heap allocation. Captured variables live in a small GC-managed scope-env struct (or flat closure + mutable cells), and closures are ordinary GC objects (`{ header, code_ptr, env/captures... }`) with a static `.rodata` type descriptor; direct calls emit plain `call`, and top-level callbacks use static `.rodata` closures (zero heap alloc).
- **Lowering & compiler budget:** Lowers to Midway Core (`.core.mw`) and chains to `mwa` via `/tmp/cmdqueue` (same two-stage pipeline as `mwc`). Keep the type system Midway-Plus-simple (explicit local/param types, concrete structs, built-in polymorphic `string`/`[T]`; no general user-defined generics or Hindley-Milner inference) so the native compiler fits comfortably in 392 KB TPA while delivering near-C runtime speed.

---

## ITTY: Deferred Itty Items (On Ice Pending `LAGOON`)

Itty is frozen as Oasis32's current high-level prover while `LAGOON` is planned, but its host and hardware tests remain active regression gates. Deferred items preserved from `itty/TASKS.md`:

- [ ] **Future Oasis32 VM optimizations (`itty/oasis32/core/`):** Inline hot arithmetic/comparison opcodes (`+`, `-`, `<`, `<=`, `==`, `!=`), non-escaping `vstack` call frames, non-escaping string literal avoidance, and streaming `.ittytest` reading in `itty_conformance`.
- [ ] **Native unboxed fixed-point (`fixp` module):** Precision-tagged 32-bit `001`-tag values with 2 lazy precision slots (`P` in `1..27`) in `VmCtx` padding `0x6C..0x6F` (spec, compiler/VM support, `fixp.imod`, tests, docs).
