# Oasis32 In-Flight Task Tracking

This document tracks ongoing and upcoming engineering improvements,
testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features for Oasis32.

Our guiding priorities are Reliability/Testability first, RAM code size a
close second, runtime third, and code reuse a distant fourth.

**Completed-item hygiene:** Keep `[x]` items only while actively working on related subsystems or when they provide useful ramp-up context for upcoming tasks. Prune them once they stop adding orientation value—completed items burn context, go stale quickly, and obscure where we're heading.

*(For completed test-suite architecture and conventions, see `boot_images/test_suite/README.md`; for on-system docs conventions, see `AGENTS.md`.)*

*(Current baseline: legacy `gas`/`ld` retired and tagged `legacy-gas-ld-final`; zero external compilers (`project(Oasis32 LANGUAGES NONE)`). Flagless `mwa.py`/`mwc.py` with `--map`/`--size` layout/slack reports, static `@output` (`[E415]`/`[E416]`/`[E417]`/`[E501]`), strict 4-way `@import`/`@incbin`/`@output` paths (`./`/`../`, `//` via `ROOT`, `/`, bare via `MIDWAY_PATH` or `/lib` -> `/dos/lib`), and `<root>/build/<rel_dir>` parallel build trees are live. Native Oasis32 Midway (`mwa.oex`, `mwc.oex`, `mwtest.oex` in `midway/oasis32/`, documented in `midway/oasis32/README.md`) is bootstrapped, passes all 237 `.mwtest` conformance tests, compiles large real targets (`golfpaint`, `ed`, `dos_main`, `bios_main`), and achieves Stage 1 -> 2 -> 3 bit-for-bit self-hosting (`mwa2 == mwa3`, `mwc2 == mwc3`) in `DosSim` and native self-build on real Oasis32 hardware. Spec locked for native parser: only the 33 RV32 registers reserved in outer layer (mnemonics/CSRs unreserved), zero `@` sigils in expressions (bare `sizeof`/`alignof`/`offsetof` everywhere, `@pc` removed), `@text` only, contextual untyped shift LHS (`1 << n`), and by-value struct copy (`a = b`, `let a = b`, nested literal fields; pass/return-by-value remains `[E707]`). `Oasis32/lib/` mirrors `/dos/lib/` 1-to-1 (`lib/bios/bios.mw`, `lib/dos/dos.mw`, `lib/bufio.mw`), 2-space indent across `.mw`, unified extensions (`.oex`, `.obt`, `.ofont`, `.opack`, `.cq`, `.mw`), host Oasis-CLI mirrors in `tools/oasis_cli/` (`bin_to_uf2.py`, `mkdos.py`), `//test_unit.cq` (24 Tier-1 suites), and `tools/dos_sim.py` (`VirtualOafsDisk` + `DosSim` headless DOS-CLI `.oex` runner with `/tmp/cmdqueue` chaining).)*

## BUGS: Known & Latent Bugs

Concrete defects, overflow/wrap-around hazards, and correctness issues:

*(None currently.)*

---

## REPO_WORKSPACE_REORG: Oasis-First Repo Layout & `^`/`%`/`$` Workspace Paths

Invert the repository so "how it looks on Oasis32" is the primary structure
and host cross-tooling operates *on* the Oasis32 trees rather than living
inside them (with `host/` growing only with core DOS-native bootstrap/tooling
surfaces, not with user programs in `ws/`).

### Workspace Disciplines & `^`/`%`/`$` Anchored Paths
- **Two sibling `ROOT`ed workspaces (1-to-1 with Oasis32 SD trees):**
  - `o32/` (`o32/ROOT`, `o32/{bios,dos,lib,midway,helpfiles,test_suite}/`,
    `o32/build/`): Hermetic system bootstrap monorepo. Contains *only*
    Oasis32-native, OAFS-legal (`<= 47`-char) files—zero `.py`, zero
    `CMakeLists.txt`, zero media/host artifacts. Never uses bare library
    imports; builds strictly against `^/lib/...` so it can self-evolve
    independently of whatever is currently installed in `/dos/lib/`.
  - `ws/` (`ws/ROOT`, `ws/{apps,boot_images,itty}/`, `ws/build/`): Optional
    user-workspace demo & starting point (plus future `lagoon/`). Never
    references `o32/` via `^` or `..`; consumes Oasis32 system libraries
    strictly via **bare imports** (`/lib` -> `/dos/lib` on Oasis32;
    `o32/lib` via host `builtin_lib_dirs()`). Installable user tools (e.g.
    `itty`) build into `ws/build/` and install into `/bin` and `/lib`
    (shadowing `/dos/`).
- **Universal 3-layer import discipline:**
  - *Hermetic system repo (`o32/`):* `./`, `../`, `^/...` only (zero bare
    imports).
  - *User monorepo (`ws/`):* `./`, `../`, `^/...` for in-workspace code;
    bare imports strictly for installed libraries in `/lib` -> `/dos/lib`.
  - *Publishable `.mw` library directories (`o32/lib/`, or future
    `ws/<pkg>/lib/` destined for `/lib/<pkg>/`):* `./` and `../` only for
    intra-library imports (never `^/...`, so the exact same files work
    relocated outside any `ROOT` in `/dos/lib/` or `/lib/`), and bare imports
    only for lower-layer installed libraries (none in `o32/lib/`).
- **Idempotent `^` / `%` / `$` workspace path anchors (retiring `//`):**
  - Every `ROOT`ed workspace keeps source directly under `<ROOT>/...` (no
    extra `src/` directory tax) with one reserved build-mirror subtree
    `<ROOT>/build/...`.
  - Three single-glyph, prefix-only anchors (bare glyph or `<glyph>/<rest>`,
    uniform with `.` and `..`, Shift-4/5/6):
    - `^` / `^/<rest>`: enclosing `ROOT` directory ("top of tree"), replacing
      `//` and eliminating `//` vs `/` normalization ambiguity.
    - `%` / `%/<rest>`: idempotent build-side mirror of CWD (`%` ~ `b`):
      `<ROOT>/<rel>` -> `<ROOT>/build/<rel>`, `<ROOT>` -> `<ROOT>/build`,
      `<ROOT>/build/<rel>` -> `<ROOT>/build/<rel>`.
    - `$` / `$/<rest>`: idempotent source-side mirror of CWD (`$` ~ `s`):
      `<ROOT>/build/<rel>` -> `<ROOT>/<rel>`, `<ROOT>/build` -> `<ROOT>`,
      `<ROOT>/<rel>` -> `<ROOT>/<rel>`.
  - Outside any `ROOT`, or if `..` in `<rest>` would escape above `<ROOT>`,
    all three error.
  - `@output "%/foo.oex"` removes the bare-`@output` asymmetry (`@output` in
    standalone non-`ROOT` files uses `"./foo.oex"`), while generated `.mw`
    files inside `<ROOT>/build/...` stay safely on the build side with `%`
    and can address source siblings with `$`.
- **First-class `.cq` test & install scripts:** Both `o32/` and `ws/` carry
  `.cq` scripts that run natively on Oasis32 DOS and via the host `.cq` runner
  (e.g. `DosSim` / host CLI). Rather than ad-hoc band-aids, these `.cq` scripts
  are the authoritative expression of how each subsystem is tested and
  installed from a `ROOT`ed workspace into the system tree (`/dos/...` for
  `o32`, `/bin` + `/lib` for `ws`).

### Proposed GitHub Repo Layout
- `o32/` — Hermetic Oasis32 system monorepo (`ROOT`, `{bios,dos,lib,midway,helpfiles,test_suite}/`; shared `midway/tests/*.mwtest` & `midway/helpfiles/` live here as the single source of truth).
- `ws/` — User workspace demo (`ROOT`, `{apps,boot_images,itty}/`; shared `itty` specs/tests live here).
- `host/` — Host-only tooling operating *on* `o32/` and `ws/` (`host/cmake/`, `host/midway/`, `host/itty/`, `host/tools/`, `host/docs/`).
- Top-level `CMakeLists.txt` (thin entrypoint into `host/cmake/`), `README.md`, `TASKS.md`.

### Rollout Stages
- [x] **Stage A — Hermetic `lib/` & system imports:**
  - *Motivation:* When an Oasis32 checkout lives in a subdirectory (e.g. `/o32/` with `/o32/ROOT`) alongside `/dos/lib/`, mixing `//lib/...` in system code with bare `"..."` inside `lib/` or `common/` resolves the same library to two canonical paths (`/o32/lib/...` vs `/dos/lib/...`), loading modules twice and causing symbol-cap overflow or `[E802]` nominal struct mismatches.
  - Ensure intra-library imports inside `lib/**/*.mw` are strictly relative (`./` / `../`) and replace remaining bare library imports in system code (`midway/oasis32/`, `dos/`, `bios/`) with `//lib/...`.
  - Enforce the 3-layer import discipline flaglessly via `tools/test_import_discipline.py` (run by `run_all_tests.py`) rather than adding compiler flags or repo-specific special cases in `midway/python/`.
  - Update `midway/oasis32/tools/run_self_host.py` to mimic the real SD layout: populated `/dos/bin/` and `/dos/lib/`, system targets & Stage 1 -> 2 -> 3 self-hosting mounted under `/o32/` (with `/o32/ROOT`), and `golfpaint` mounted under `/ws/` (with `/ws/ROOT`, resolving bare imports from `/dos/lib/`).
  - Verify all Tier-1, Layer-2 (`mwa`, `mwc`, `dos_tools_sweep`, `run_self_host`), and `run_all_tests.py` suites pass.
- [x] **Stage B — `^` / `%` / `$` workspace path anchors & `@output` cleanup:**
  - Spec `^`, `%`, and `$` (retiring `//`) in `docs/helpfiles/paths.txt` and `midway/helpfiles/midway-core.txt`.
  - Implement `^`, `%`, and `$` in `lib/path.mw`, DOS (`cd ^`, `cd %`, `cd $`, `%/<exe>`), `midway/python/midway_core/paths.py`, `midway/oasis32/common/paths.mw`, and `tools/run_cq.py` / `tools/test_import_discipline.py`, with full unit tests (`lib/path_test.mw`, `dos/tools/tests/07_root_paths.script`, `midway/tests/*.mwtest`, `tools/test_run_cq.py`).
  - Migrate all `//...` references across `.mw`, `.cq`, and docs to `^/...` and migrate `@output`s to `"%/..."` (retiring the bare-`@output` magic `"build"` rule and `//` in one clean sweep).
  - Verify `cmake --build build`, `run_all_tests.py`, Layer-2 conformance (`mwa`, `mwc`, `dos_tools_sweep`), and `run_self_host.py`.
- [x] **Stage C — Repo inversion (`o32/`, `ws/`, `host/`):**
  - *Build-output convention:* Host CMake writes outputs directly into `o32/build/` and `ws/build/` (mirroring Oasis32 exactly so `mwc.py`, `mkdos.py`, `dos.manifest`, and `.cq` scripts need no `--out-dir` translation; CMake's own `build/` holds only Ninja/cache/File-API metadata, `o32/build/` and `ws/build/` are gitignored, and packing skips only `-e build`).
  - Shorten the few `midway/tests/*.mwtest` filenames exceeding OasisFS's 47-char component limit so `o32/` is 100% OAFS-valid with zero exclusions.
  - `git mv` native trees into `o32/` and `ws/` with sibling `o32/ROOT` and `ws/ROOT`, pull `CMakeLists.txt` definitions and Python/host tooling into `host/`, update `builtin_lib_dirs()` to `o32/lib`, split `golfpaint` tests out of `o32/test_suite/`, and retire `pack_oasis32_src.py`'s exclusion list.
  - Rename non-test `@output` entry-point `.mw` files that own their directory to `main.mw` (`bios/private/main.mw`, `dos/private/main.mw`, all 21 `dos/tools/<tool>/main.mw`, `midway/oasis32/{mwa,mwc,mwtest}/main.mw`, `apps/golfpaint/main.mw`, all 6 demo `boot_images/<demo>/main.mw`, `itty/oasis32/{ittyc,vm_stub}/main.mw`); keep distinct names where multiple `@output`s share a directory or are test suites (`itty/oasis32/bindings/itty_mod_*.mw`, `itty/oasis32/ittytest/{ittytest,test_imod}.mw`, `test_suite/{test_suite,unit_tests}.mw`).
  - Retire `mwtest_installer.oex` and `itty_installer.oex` once native `.cq` test/install scripts in `o32/` and `ws/` replace them as the canonical way to test and install from workspaces.
  - Verify full `cmake --build build`, `run_all_tests.py`, `run_self_host.py`, and packing `o32/` & `ws/` directly with `oasis32_pack.py`.

---

## SELF_HOSTING_REFINEMENTS: Self-Hosting Ergonomics & Polish

Follow-ups surfaced during real-hardware self-hosting on Oasis32:

- [ ] **Raise `mwc.oex` & `mwa.oex` symbol/scope/arena capacities for large multi-module targets (`unit_tests`, `test_suite`, `ittyc`, `ittytest`):**
  - *Observed on hardware:* Both `ws/itty/test.cq` (`mwc ^/itty/ittytest/ittytest.mw`: `sc=120 sy=1152 us=66 it=1338 ar=171944`) and `o32/test.cq` (`mwc ^/test_suite/unit_tests.mw`: `sc=176 sy=1152 us=31 it=1426 ar=171382`) hit `mwc.oex`'s current `max_syms = 1152` cap (and `unit_tests`/`test_suite` also exceed `max_scopes = 192`).
  - *Measured unique declared counts (host `PlusCompiler`):*
    - `o32/midway/mwc/main.mw`: 21 mods, 1,061 syms (baseline; currently fits).
    - `ws/itty/ittyc/main.mw`: 19 mods, 1,583 syms (764 const, 598 labels, 64 asm_fn, 62 fn).
    - `o32/test_suite/unit_tests.mw`: 52 mods, 333 scopes, 1,658 syms (494 const, 392 labels, 288 fn, 95 asm_fn).
    - `o32/test_suite/test_suite.mw`: 58 mods, 366 scopes, 1,941 syms (518 const, 505 labels, 345 fn, 94 asm_fn).
    - `ws/itty/ittytest/ittytest.mw`: 35 mods, 3,066 syms (823 const, 1,904 labels, 77 asm_fn, 64 fn).
  - *Current caps & TPA headroom:*
    - `o32/midway/mwc/main.mw`: `MWC_ARENA_SIZE = 180224` (176 KB), `intern(1792, 2048)`, `plus_init(..., max_scopes=192, max_syms=1152)`; ~31.5 KB TPA stack slack (with `@assert >= 16 KB`). `PlusSym` (`o32/midway/mwc/plus_outer.mw`) is currently **64 B** (`scope_id`/`next_in_scope`/`name_id`/`kind`/`flags` are all `u32`, plus every symbol carries a 12-byte `span2` only used by `@fn`).
    - `o32/midway/mwa/main.mw`: `MWA_ARENA_SIZE = 212992` (208 KB), `intern(3072, 4096)`, `asm_init(..., max_scopes=192, max_syms=1536)`; **~76 KB** TPA stack slack. `Symbol` (`o32/midway/mwa/core_asm.mw`) is already compact at **24 B**.
  - *Proposed fix:*
    - **In `mwc.oex`:** Pack `PlusSym` from 64 B -> ~32–40 B (`u16` for `scope_id`/`next_in_scope`/`name_id` with `0xFFFF` sentinel, `u8` for `kind`/`flags`, and move `@fn`-only `span2` to a small side table or reuse `val_lo`/`val_hi`/`c`), raise `MWC_ARENA_SIZE` to ~192 KB (keeping >= 16 KB stack), and raise `max_scopes` (192 -> ~384), `max_syms` (1152 -> ~3584–4096), and `intern` (1792 -> ~2560) — also check `MAX_MODS = 64` (fine for 58 mods, or bump to 72).
    - **In `mwa.oex`:** Raise `MWA_ARENA_SIZE` (208 KB -> ~256 KB, leaving ~28 KB stack), `max_scopes` (192 -> ~400), `max_syms` (1536 -> ~4096), and `intern` (3072 -> ~4096).
    - Add `unit_tests`, `ittyc`, and `ittytest` to `host/midway/tools/run_self_host.py` so `DosSim` gates all large multi-module targets natively.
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
