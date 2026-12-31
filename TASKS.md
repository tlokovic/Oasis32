# Oasis32 In-Flight Task Tracking

This document tracks ongoing and upcoming engineering improvements,
testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features for Oasis32.

Our guiding priorities are Reliability/Testability first, RAM code size a
close second, runtime third, and code reuse a distant fourth.

**Completed-item hygiene:** Keep `[x]` items only while actively working on related subsystems or when they provide useful ramp-up context for upcoming tasks. Prune them once they stop adding orientation value—completed items burn context, go stale quickly, and obscure where we're heading.

*(For completed test-suite architecture and conventions, see `host/docs/test_suite_README.md`; for workspace layout, import discipline, and on-system docs conventions, see `AGENTS.md`.)*

*(Current baseline: Oasis-first repo layout live (`o32/`, `ws/`, `host/`) with direct-to-workspace CMake outputs (`o32/build/`, `ws/build/`), direct `oasis32_pack.py -e build` workspace packing (`build/o32.opack`, `build/ws.opack`), `main.mw` entrypoint convention, and standard `build.cq`/`test.cq`/`install.cq` scripts (`o32/test.cq`, `ws/test.cq`). Legacy `gas`/`ld` retired (`legacy-gas-ld-final`); zero external compilers (`project(Oasis32 LANGUAGES NONE)`). Idempotent `^` (`ROOT`), `%` (build mirror), and `$` (source mirror) path anchors are live across `o32/lib/path.mw`, DOS, Midway, and `run_cq.py` (retiring `//` and bare-`@output` magic), with the 3-layer import discipline enforced by `host/tools/test_import_discipline.py`. Native Oasis32 Midway (`mwa.oex`, `mwc.oex`, `mwtest.oex` in `o32/midway/`) passes all 238 `.mwtest` conformance tests, achieves Stage 1 -> 2 -> 3 bit-for-bit self-hosting (`mwa2 == mwa3`, `mwc2 == mwc3`) in `DosSim` under `/o32` + `/ws` + `/dos/lib`, and runs on real hardware. Host Oasis-CLI mirrors live in `host/tools/oasis_cli/`, and `host/tools/dos_sim.py` (`VirtualOafsDisk` + `DosSim`) provides headless DOS-CLI `.oex` testing with `/tmp/cmdqueue` chaining.)*

## BUGS: Known & Latent Bugs

Concrete defects, overflow/wrap-around hazards, and correctness issues:

*(None currently.)*

---

## SELF_HOSTING_REFINEMENTS: Self-Hosting Ergonomics & Polish

Follow-ups surfaced during real-hardware self-hosting on Oasis32:

- [x] **Steady-state native build-all `DosSim` gate (all `o32/` & `ws/` `@output` targets):**
  - Extended `host/midway/tools/run_self_host.py` in-place (standalone for now): runs Stage 1 -> Stage 2 -> Stage 3 self-hosting first (`mwa2 == mwa3`, `mwc2 == mwc3`), auto-discovers all 48 `@output` targets under `o32/` & `ws/` with automatic `%`-`@incbin` precursor wave ordering (`test_imod.imod` before `ittytest.oex`), compiles them in parallel (`ProcessPoolExecutor`) using steady-state `mwc2`/`mwa2` in a realistic SD layout (`/dos/{bin,lib}` + `/o32/ROOT` or `/ws/ROOT`), validates OAEX/OA32/IMOD/`.bin` artifacts, and prints informational host `build/` size/SHA parity.
  - *Baseline (62.8s total; 21.0s parallel sweep):* Stage 1->2->3 PASS (`mwa2==mwa3` 124,172 B; `mwc2==mwc3` 167,036 B); **41/48 targets PASS**, **7/48 FAIL** — all 7 are `mwc: limit exceeded`: `o32/midway/mwtest/mwtest.oex` (`tf=400`), `o32/test_suite/test_suite.obt` (`sc=192`), `o32/test_suite/unit_tests.oex` (`sy=1152`), `ws/itty/bindings/file.imod` (`sy=1152`), `ws/itty/ittyc/ittyc.oex` (`sy=1152`), `ws/itty/ittytest/ittytest.oex` (`sy=1152`), `ws/itty/vm_stub/itty_vm_stub.oex` (`sy=1152`).
- [x] **De-bloat `mwc.oex` & `mwa.oex` tables and raise real-program caps (`mwtest`, `file.imod`, `ittyc`, `itty_vm_stub`):**
  - Packed `o32/midway/common/intern.mw` (`InternEntry` 12 B -> 8 B with `len: u16` & `hash16: u16`; `buckets` `*u32` -> `*u16` with `0xFFFF` sentinel), packed `PlusSym` in `o32/midway/mwc/plus_outer.mw` (64 B -> 36 B: `u16` IDs, `u8` kind/flags, `b`/`c` reused for `@const` `val_lo`/`val_hi`, `span2` moved to a 768-entry side pool), raised `mwc` caps (`MWC_ARENA_SIZE = 190464`, `intern(2048, 4096)`, `max_scopes = 256`, `max_syms = 1920`, `ty_f_cap = 512`; stack slack 20.0 KB on `mwc1` / ~23.1 KB on `mwc2`), and in `mwa` shrank `li_cap` (16384 -> 4096, saving 12 KB), raised `MWA_ARENA_SIZE` (208 KB -> 214 KB), `intern(2560, 4096)`, `max_scopes = 256`, `max_syms = 2560` (keeping `>= 48 KB` stack `@assert` untouched; ~51.0 KB slack on `mwa2`).
  - *Verified:* Tier-1 `midway-mw` 9/9 PASS; `run_self_host.py` Stage 1->2->3 bit-for-bit PASS (`mwa2==mwa3` 124,456 B; `mwc2==mwc3` 168,368 B) and **45/48 targets PASS** (100% of real programs including `mwtest.oex`, `file.imod`, `itty_vm_stub.oex`, `ittyc.oex`; only the 3 monolithic test runners remain).
- [x] **Upgrade `host/tools/run_cq.py` `.oex` execution to persistent `DosSim`:**
  - Added `VirtualOafsDisk.snapshot_user_volume()` in `host/tools/dos_sim.py` and replaced `run_cq.py._run_oex`'s minimal `CONSOLE_PUTS`-only harness with a lazy-initialized, persistent `VirtualOafsDisk` + `DosSim` owned by `CqRunner` across all steps and nested `.cq` scripts. Incrementally overlays newly created/modified host workspace files before each `.oex` run while preserving `/tmp`, `/bin`, `/lib`, and files written by prior `.oex` runs.
  - *Verified:* `test_run_cq.py` (6/6 PASS including multi-step `.oex` persistence + incremental host sync), `run_cq.py o32/midway/test.cq` (`mwtest: 138 passed, 0 failed, 100 skipped`), `run_cq.py o32/test.cq` (21/21 PASS), and `run_cq.py ws/test.cq` (3/3 PASS).
- [x] **Modularize `o32/` tests into hierarchical `.cq` executables & create unified `o32/hw_test` boot image:**
  - Replaced monolithic `o32/test_suite/unit_tests.mw` with co-located subsystem runners & scripts: `o32/bios/{unit_tests.mw,test.cq}` (1 suite), `o32/lib/{unit_tests.mw,test.cq}` (14 suites, strictly relative `./` imports), `o32/dos/{unit_tests.mw,test.cq}` (6 suites), plus existing `o32/midway/test.cq`, all rolled up by `o32/test.cq`.
  - Created `o32/hw_test/{main.mw,hw_demo.mw,churn_vram.mw}` (`%/hw_test.obt`) merging `test_suite`, `hardware_demo`, and `churn_vram`: runs foundational Tier-1 smoke tests + LBA-0 safety-gated Tier-2/3 SD/DOS tests, then shows the interactive 1/2/3 menu (with ESC returning cleanly to the menu and resetting video/font/audio/sprites). Retired `o32/test_suite/`, `ws/boot_images/churn_vram/`, and `ws/boot_images/hardware_demo/`, and updated `host/cmake/{o32,ws}.cmake` + `host/tools/test_import_discipline.py`.
  - Also added a 15-line inline-spill fallback in `o32/midway/mwc/fn_codegen.mw` (`_intern_str_pool`) so large `@fn` bodies with > 96 strings / > 2 KB string data spill overflow strings inline around a `j` with zero extra RAM (keeping `MWC_FN_ARENA_SIZE = 12288` / 19.6 KB stack on `mwc1`).
  - *Verified:* `host/tools/test_*.py` 85/85 PASS; `run_cq.py o32/test.cq` PASS across all 4 subsystems (`bios`, `lib`, `dos`, `midway`); `run_self_host.py` Stage 1->2->3 bit-for-bit PASS and **47/48 targets PASS** (100% of `o32/` targets pass natively; only `ws/itty/ittytest/ittytest.oex` remains for Step 3).
- [x] **Modularize `ws/itty/` tests & reclaim `mwc` struct padding for conformance-only `ittytest.oex`:**
  - Reclaimed struct padding in `o32/midway/mwc/` (`types.mw`: `TypeEntry` 28->20 B, `StructField` 28->20 B, `fn_params` `*u16`; `plus_outer.mw`: `PlusSym` 36->32 B, `UseEntry` 40->24 B, `param_names` `*u16`; `MAX_USES = 256`), tuned `MWC_ARENA_SIZE = 194560` (`CORE_WBUF_SIZE = 1024`, keeping >= 16 KB stack on `mwc1` / ~19 KB on `mwc2`) with `intern(2688, 4096)`, `max_scopes = 224`, `max_syms = 2560`. In `mwa`, raised `MWA_ARENA_SIZE = 241664` (~28 KB stack on `mwa2`, `@assert >= 24 KB`), `intern(2816, 4096)`, `max_syms = 2816`, `use_cap = 256`, and fixed `DIR_TEXT` in `core_asm.mw` to use `STR_SCRATCH_CAP` (512) instead of 256.
  - Split `ws/itty/ittytest/` into `itty_unit_comp.oex` (`arith`/`lex`/`compile`), `itty_unit_gc.oex` (`gc`/`imod`), `itty_unit_vm.oex` (`vm`), and conformance-only `ittytest.oex` (removing `itty_compile_test` cross-imports from `itty_conformance` and `itty_vm_test`); split hardware-only `hw/*.ittytest` into `ws/itty/test_hw.cq`; added `ws/apps/golfpaint/test.cq`; rolled up `ws/test.cq`; added `BIOS_SERIAL_WRITE`/`BIOS_TIME_US` to `DosSim` and `/lib/itty/*.imod` mirroring in `run_cq.py`; updated `host/cmake/ws.cmake`.
  - *Verified:* `run_all_tests.py --fast` 9/9 PASS (`cq-unit-o32` 7.1s, `cq-unit-ws` 4.8s with 317/317 Itty conformance); `run_self_host.py` Stage 1->2->3 bit-for-bit PASS (`mwa2==mwa3` 124,624 B; `mwc2==mwc3` 169,440 B) and **51/51 targets PASS (100% green)** in 68.6s.
- [ ] **Detect & diagnose duplicate-module-path collisions in `mwc`/`mwa`:** When the same logical library is loaded twice via two different canonical paths (e.g. `//lib/bufio.mw` -> `/o32/lib/bufio.mw` and bare `"bufio.mw"` -> `/dos/lib/bufio.mw`), emit a clear diagnostic instead of hitting an opaque `limit exceeded` or risking duplicate-static / nominal-type UB.
- [ ] **Write `mwc` intermediate `.core.mw` alongside build outputs:** Place the lowered `<name>.core.mw` in the build directory when outputs go there instead of always using `/tmp` (decide between: (a) always writing `.core.mw` next to the output file and keeping it without `rm`, or (b) writing to the parallel `build/` dir and keeping it when `ROOT` / `build/` is in use, else `/tmp/<name>.core.mw` with `rm` cleanup unless `--nocleanup`).
- [ ] **`er`-compatible error reporting in `mwc.oex` / `mwa.oex`:** On compilation/assembly errors, write the formatted `file:line` diagnostic (and any error context / `@inst` expansion stack) following `er`'s `/tmp/last_error` conventions (`docs/helpfiles/er.txt`) so `er` can jump straight to the offending file and line in `ed`.
- [ ] **Call DOS yield more often in `mwc`, `mwa`, and `dl`:** All three can spend long stretches unresponsive with the busy spinner frozen; add periodic `dos::YIELD` calls in hot loops.
- [ ] **`mkdir` should optionally tolerate existing dirs:** Add an option (e.g., `-p` / tolerate-existing behavior) so scripts like `selfhost.cq` don't abort when target directories already exist.
- [ ] **Fix and test `selfhost.cq`:** Update `midway/oasis32/selfhost.cq` to use `//` paths (so it works regardless of where the repo is unpacked, not only at `/`) and tolerant `mkdir`, then run and verify full Stage 1 -> Stage 2 -> Stage 3 via `selfhost.cq` on real hardware.

---

## BUILD_GRAPH_PROCESSING: Self-Describing Pull-Based Build System (`p` & `.p`)

Speculative follow-on building on `FILE_MANAGEMENT` (and replacing CMake +
Ninja post-`RETIRE_GAS_LD` / `picotool` retirement) to eliminate separate
build specifications (`CMakeLists.txt`, `Makefile`, etc.) in favor of
self-describing, flagless processable files orchestrated by a generic
pull-based driver (`process`, invoked as `p` on Oasis32).

### Architecture & Invariants
- **Flagless, self-describing build units:** Every processable file (`.mw`,
  `.p`, future compilers/transformers) is invoked simply as `<tool> <file>`
  with zero build-system flags; build variants/flavors are distinct top-level
  entry points rather than flag permutations. Ambient context comes from
  `ROOT`, parallel `build/` trees, and standard library search paths.
- **Extension-to-tool registry & uniform protocol:** A registry maps file
  extensions to their processing tool. Every registered tool supports:
  - **Process:** `<tool> <file>` — runs the build/transformation.
  - **Inspect (`--depfile`):** statically reports one line per `PRE: <path>`,
    `IN: <path>`, and `OUT: <path>` without doing build work:
    - **Precursors (`PRE`):** ordered list of other *processable files* that
      must be processed before this file runs.
    - **Inputs (`IN`):** files the tool will read when it runs (used for
      staleness checks).
    - **Outputs (`OUT`):** files the tool will produce (resolved into
      `<ROOT>/build/<rel_dir>`).
  - **Best-effort missing-input handling (no "incomplete" flag needed):** If
    `--depfile` encounters a missing `@import`/`@incbin`, it emits `IN:
    <path>` without recursing into it and continues collecting all
    `PRE`/`IN`/`OUT` lines. Because `p` always re-runs `--depfile` after
    precursors run (a rebuilt precursor may change a generated `.mw`'s
    transitive imports), no separate "incomplete" marker is needed; if an
    `IN` is still missing after all precursors are in `visited`, `p` treats
    the target as stale and invokes `<tool> <file>` so the tool emits its
    authoritative diagnostic with exact file/line info.
  - **No in-tool dirty checking:** Individual tools (`mwc`/`mwa`, etc.)
    always run unconditionally when invoked directly; all dirty checking
    lives in `p` (so `mwc foo.mw` is a forced build, while `p foo.mw` is
    incremental).
- **Midway `@pre` directive:** Add an ordered, strictly static top-level
  `@pre "<path>"` directive (forbidden inside `@if`/`@tmpl`, matching
  `@import` and `@output`) declaring precursors to process before the `.mw`
  file. Uses the same explicit path resolution as `@import`/`@incbin` (`./`,
  `../`, `//`, `/`, with generated artifacts addressed explicitly via
  `"//build/..."`).
- **`.p` declarative wrapper files:** Lightweight shell scripts with enough
  metadata to participate in the same `PRE`/`IN`/`OUT` protocol (parsed
  directly in-process by `p`, avoiding extra spawns):
  - `PRE:` ordered precursor(s) (`./`, `../`, `//`, `/`).
  - `IN $var:` input(s) (`./`, `../`, `//`, `/`, bound to `$var`; generated
    inputs written explicitly as `//build/...`).
  - `OUT $var:` output(s) (resolved into the parallel `build/` dir,
    auto-creating parent directories, and bound to `$var` so `CMD:` stays
    location-independent).
  - `CMD:` command(s) to run once precursors have completed.
  - **Generated tools & portability:** `.p` files may invoke any command on
    the current machine, and stay effectively portable when restricted to
    wrapping helper programs built in the same source tree (e.g., `PRE:
    codegen.mw`, `IN $gen: codegen`, `OUT $out: gen.mw`, `CMD: ...`).
    Helper binaries that aren't RAM-constrained can also optionally implement
    the `--depfile` (`PRE`/`IN`/`OUT`) protocol directly (via a shared
    library) to avoid needing a `.p` wrapper.
  - **Phony / aggregator targets:** A `.p` file with zero `OUT:` entries runs
    `CMD:` unconditionally (if present) or acts as a pure dependency-grouping
    target (if `CMD:` is omitted).
- **Generic driver (`p`) with phased elaboration:** Even when each individual
  file's metadata is statically discoverable, the full graph may be dynamic
  (e.g., a precursor generating a `.mw` with transitive `@import`s, or
  generating another precursor). `p` elaborates lazily in two phases per node:
  1. Inspect node -> if unvisited precursors exist, process them in order
     before finalizing the node's full `IN` set.
  2. Re-inspect after precursors complete -> check `all(exists(OUT))` and
     recency (`min(recency(OUT)) > max(recency(IN))`, using file `mtime` on
     host and monotonic `mtime_seq` on Oasis32 — see `OAFS_WRITE_SEQ`) ->
     run `<tool> <file>` if stale.
  - **Rebuild semantics:** Precursors trigger downstream rebuilds indirectly
    via updated `IN` file recency (avoiding unnecessary cascades when outputs
    are unchanged).
  - **Graph safety:** Track `visited` (deduplicating diamonds) and an `active`
    stack (detecting cycles cleanly).
- **Oasis32 single-residency execution via `/tmp/cmdqueue`:**
  - Oasis32 DOS supports continuation-style prepending (via `dos_cmdq_prepend`
    in `dos_util::cmdq`) and a 64 KB `tpa_scratch::cmdq_buf` queue buffer:
    `dos_cmdq_pop` (`dos/private/disk.mw`) removes the next command and
    rewrites/truncates `/tmp/cmdqueue` *before* launching it, and `dos_main`
    (`dos/private/dos_main.mw`) clears `/tmp/cmdqueue` on any non-zero exit
    status (or `Esc`).
  - Therefore any program (`mwc` chaining to `mwa`, or `p` scheduling
    `<tool> --depfile` + `p --resume` or `p --sub P1` + `p --sub P2` +
    `p --sub target`) can simply call `dos_cmdq_prepend` ahead of any
    remaining tail.
  - Top-level `p <target>` resets `/tmp/p_state` (`visited`/`active`);
    `--sub`/`--resume` invocations read/update it so aborted builds never
    poison subsequent runs.

### Tasks
- [ ] **Spec `@pre` & `--depfile` protocol (`midway/helpfiles/`, `midway/errors.txt`, `midway/tests/`):**
  - Specify `@pre` syntax, static-only rules, path resolution, and the
    `PRE:` / `IN:` / `OUT:` line-based `--depfile` format (including
    best-effort missing-`IN` handling).
- [ ] **Implement `@pre` & `--depfile` in Midway (`midway/python/`, `midway/oasis32/`):**
  - Support `@pre` and `--depfile` in `mw_plus`/`mw_core` and native
    `mwc`/`mwa`.
- [ ] **Spec & implement `.p` format, tool registry, and `process` (`p`) driver:**
  - Implement host (`process.py`) and native Oasis32 (`p`) drivers with
    extension registry, `.p` parser, phased precursor elaboration,
    `/tmp/p_state` cycle/diamond tracking, and `/tmp/cmdqueue` prepend
    scheduling.

---

## MIDWAY_POLISH: Midway Tooling, Build Ergonomics & Spec Follow-Ups

Items surfaced while road-testing Midway Core/Plus on real Oasis32 targets:

- [ ] **Optional incremental skip flag (`mwc`/`mwa --if-stale`):** Using the
  strictly static `@import`/`@incbin`/`@output` graph from `FILE_MANAGEMENT`,
  skip compilation when all outputs exist and are newer than all inputs
  (`mtime` on host, `mtime_seq` from `OAFS_WRITE_SEQ` on Oasis32) — gives
  plain `.cq` build/test scripts most of the speed of an incremental build
  system without requiring `BUILD_GRAPH_PROCESSING`.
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

## OAFS_WRITE_SEQ: Monotonic File Write-Sequencing for Dirty Checking (Future Optimization)

Optional OAFS enhancement to support exact `make`-style build dirty-checking on Oasis32 without adding RTC hardware or suffering from clock skew/granularity ties. Purely a build-speed optimization — defer until needed.

### Design
- **Per-volume counter in OAFS superblock:** Store a `uint32_t write_seq` in the superblock's 452-byte reserved area (`0x3C`) and stamp each file's 64-byte directory entry `reserved` field (`0x0C`) with a `uint32_t mtime_seq` on file creation/modification. Keeps sequence numbers portable with the SD card (including host-built images via `oafs_tool`).
- **Lease batching to minimize SD writes:** On mount / first write, advance and flush `super.write_seq` by a batch (e.g. `+64`) and dispense sequence numbers from RAM until exhausted. Cuts superblock writes by 64× while remaining crash-safe (after a power loss, next boot strictly exceeds all on-disk sequence numbers).
- **Programmatic API only:** Expose `mtime_seq` via `lib/oafs` stat / recency-comparison APIs (and DOS ABI if needed for native Midway `mwa`/`mwc`). `ls -l` does not need to display raw sequence numbers unless desired later.

---

## SELF_HOST_DOS: Native On-Device DOS Bundler & Installer (Future)

Enable modifying, rebuilding, and reinstalling Oasis32 DOS entirely on Oasis32 hardware (once native `mwa`/`mwc` are running) without host tools or compiler post-processing hooks.

### Design
- **Kernel & tools:** Compiled directly on Oasis32 with `mwc` (`dos_main.mw` -> 64 KB-ceiling kernel `.boot`, `dos/tools/*/*.mw` -> `/dos/bin/*`).
- **On-device bundler/installer tool (e.g. `mkdos`):** Uses `lib/oafs` (position-agnostic volume formatting/population) and `BIOS_DISK_WRITE` to:
  1. Write the compiled kernel `.boot` image to LBA `0..127`.
  2. Format and populate LBA `128..65535` as a read-only OAFS install volume from a staging directory (`/dos/{bin,lib,helpfiles,assets}`), or emit a standalone `dos.boot` bundle file for cloning/uploading.
  3. Support updating either the current disk in place (leaving the user volume at LBA `65536+` untouched, followed by `reboot`) or a swapped-in target SD card.
- **BIOS boundary:** BIOS remains host-flashed (`.bin` can be rebuilt natively via `mwc` and uploaded over serial to a host for `.uf2` conversion + `BOOTSEL` flashing); Midway `@output` stays strictly raw-bytes-out with no external encoder hooks.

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
