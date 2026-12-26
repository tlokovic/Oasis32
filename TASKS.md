# Oasis32 In-Flight Task Tracking

This document tracks ongoing and upcoming engineering improvements,
testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features for Oasis32.

Our guiding priorities are Reliability/Testability first, RAM code size a
close second, runtime third, and code reuse a distant fourth.

**Completed-item hygiene:** Keep `[x]` items only while actively working on related subsystems or when they provide useful ramp-up context for upcoming tasks. Prune them once they stop adding orientation value—completed items burn context, go stale quickly, and obscure where we're heading.

**Legacy `gas`/`ld` freeze:** Do not port new features or behavior changes back to the legacy `gas`/`ld` (`.S`/`.ld.S`) implementations—the Midway versions are now authoritative and intentionally allowed to diverge. Keep the legacy targets building as a read-only reference until `RETIRE_GAS_LD` deletes them.

*(For completed test-suite architecture and conventions, see `boot_images/test_suite/README.md`; for on-system docs conventions, see `AGENTS.md`.)*

## BUGS: Known & Latent Bugs

Concrete defects, overflow/wrap-around hazards, and correctness issues:

*(None currently.)*

---

## ROOT_RELATIVE_PATHS: First-Class `//` & `ROOT` Tag-File Convention

Promote `ROOT` + leading `//` from a Midway-specific feature to a first-class
system-wide path resolution convention on Oasis32 (shared by DOS commands,
`.cq` scripts, Midway `@import`/`@incbin`, and future tools).

### Tasks
- [x] **Pure `lib/path` root-relative helpers & Tier-1 unit tests (`lib/path/path.mw`, `lib/path/path_test.mw`):**
  - Keep `lib/path` 100% hardware-free (zero SD/OAFS dependencies).
  - Add `PATH_ERR_NO_ROOT = -25` and `PATH_ERR_ESCAPES_ROOT = -26` (distinct from `OAFS_ERR_*` `-16..-23` and `GLOB_ERR_*` `-24`).
  - Add `path_is_root_relative(p)` (leading `//` only; mid-path `//` continues normal slash collapsing) and tighten `path_is_absolute(p)` to return `0` for `//...` (single leading `/` only).
  - Update `path_normalize` / 4-arg `path_resolve` so `//...` returns `PATH_ERR_NO_ROOT` (preventing silent collapse to `/...`).
  - Add `path_parent(abs, dst, dst_size)` (returns parent length, or `bios::ERR_EMPTY` at `"/"`, supporting in-place `abs == dst`) and `path_resolve_root(base_abs, root_abs, raw, dst, dst_size)` (resolves leading `//` against `root_abs`, returns `PATH_ERR_NO_ROOT` if `root_abs == null`, and returns `PATH_ERR_ESCAPES_ROOT` if `..` pops above `root_abs`).
- [x] **OAFS/DOS `ROOT` lookup wrapper & DOS integration (`dos/public/dos_util.mw`, `dos/private/`, `docs/helpfiles/paths.txt`, `docs/helpfiles/paths-api.txt`):**
  - Add a thin I/O wrapper (`dos_find_root`, `dos_resolve_path`) that only walks parent directories checking for a `ROOT` tag file when a path starts with `//` (zero extra SD reads for normal paths).
  - Wire into DOS shell/built-ins/tools so `ls //lib`, `ed //TASKS.md`, `cat //README.md`, etc. resolve `//` natively; document in `paths.txt` and `paths-api.txt`.

---

## CMDQUEUE_SCRIPTS: Prepend Semantics & Executable `.cq` Scripts

Turn `/tmp/cmdqueue` into a clean, composable tail-call and lightweight
script facility (useful for multi-step builds and on-device test suites well
before any dirty-checking build system exists).

### Tasks
- [x] **Shared `/tmp/cmdqueue` prepend helper & tool migration (`dos/public/dos_util.mw`, `dos/tools/{help,ed,er}/`, `docs/helpfiles/dos.txt`):**
  - Add `dos_cmdq_prepend` helper in `dos_util` so any tool tail-calling a helper inserts its step(s) *ahead* of any remaining queued commands.
  - Switch `help`, `ed`, and `er` from append/overwrite to `dos_cmdq_prepend`; document the prepend convention in `docs/helpfiles/dos.txt`.
- [x] **Executable `.cq` scripts & `tpa_scratch` queue buffer in DOS (`dos/private/disk.mw`, `dos/private/dos_kernel_util.mw`, `dos/private/launch.mw`, `docs/helpfiles/dos.txt`):**
  - Use idle `tpa_scratch` (392 KB between child commands) in `dos_cmdq_pop` and `.cq` prepending to lift the 1 KB stack-buffer truncation cap at zero resident `DOS_RAM` cost.
  - Support `#` comment lines alongside blank lines in `dos_cmdq_pop_line` (with Tier-1 tests).
  - Treat `.cq` files as executable in DOS: when invoked, prepend `cd "<cq_dir>"` + the `.cq` file's contents + `cd "<prev_cwd>"` (using the live `cwd` captured at invocation time) to `/tmp/cmdqueue`, so `./` and `//` paths inside a `.cq` file always resolve relative to the script itself, nested `.cq` calls compose as a directory stack with zero extra state, and failures leave `cwd` in the failing directory; document in `docs/helpfiles/dos.txt`.  Omit pre- and post- `cd` if the `.cq` file is in `cwd`.
- [x] **Host `.cq` runner (`tools/run_cq.py`) & portable `//test_all.cq` pattern:**
  - Add a small host-side `.cq` runner supporting `//` (`ROOT`) paths, `#` comments, `cd` push/pop bracketing around nested `.cq` scripts, fail-fast exit handling, and a minimal Oasis32 command vocabulary (`mwc`, `mwa`, `echo`, etc.) so build/test `.cq` scripts (such as a future `//test_all.cq` driving DOS-runnable `unit_tests`, `mwtest`, and `ittytest`) work on both host and Oasis32.

---

## FILE_MANAGEMENT: Self-Describing Modules, Path Resolution & Parallel Build Trees

Prerequisite for `REORGANIZE_REPO_AROUND_MIDWAY` and `OASIS32_NATIVE_MIDWAY`: make `.mw` programs self-describing build units with zero `-I` scaffolding and identical source/build layout on host and Oasis32, embodying Oasis32's standard `ROOT` + `//` path convention from `ROOT_RELATIVE_PATHS`.

### Tasks
- [ ] **Rename `midway/python/mw_core.py` -> `mwa.py` and `mw_plus.py` -> `mwc.py`:**
  - Rename the CLI entry points to match their on-device names (`mwa`/`mwc`), and update references in `cmake/midway.cmake`, `midway/README.md`, `midway/docs/`, `midway/helpfiles/`, and tests; verify full CMake build + `tools/run_all_tests.py`.
- [ ] **`.mw` / `.mwi` module split & static `@output` (`midway/helpfiles/`, `midway/errors.txt`, `midway/python/`, `midway/tests/`):**
  - **File-role distinction (case-sensitive extensions):**
    - Entry points must end in `.mw` (including lowered `.core.mw`), cannot be `@import`ed, and must declare `>= 1` `@output` (`[E416]`).
    - Importable modules must end in `.mwi` (explicit extension in `@import "foo.mwi"`), cannot be passed as the CLI entry point, and are prohibited from containing `@output` (`[E415]`).
    - Wrong extension on entry or `@import` is `[E311]`.
    - Make `@output` strictly static (file top-level only, forbidden inside `@if` and `@tmpl` `[E501]`, matching `@import`) so the entire file I/O graph is statically discoverable without constant evaluation.
- [ ] **Strict `@import` & `@incbin` path resolution & library search path (`MIDWAY_PATH`):**
  - Anchored paths follow Oasis32's standard path semantics (`ROOT_RELATIVE_PATHS`) and resolve to **one exact file** (zero dual-root fallback magic):
    - Paths starting with `./` or `../` resolve **strictly relative to the containing file's directory**. Never searches `<root>/build/` or library paths.
    - Paths starting with `//` (leading `//` only, checked before single `/`) resolve **strictly relative to the enclosing `ROOT`** (error if no `ROOT` tag file is found or if normalized path escapes `<root>`). Generated artifacts under the parallel build tree are referenced explicitly via `"//build/..."` (e.g. `"//build/bios/boot_menu_background.bin"`). Never searches library paths.
    - Paths starting with a single `/` resolve as **filesystem-absolute paths** (never searching library paths).
    - Bare paths (no leading `./`, `../`, `//`, or `/`, e.g. `"oafs.mwi"`, `"bios/bios.mwi"`, `"dos/default.font"`) resolve **strictly via the library search path** (never checking the containing file's directory or `<root>`).
  - **Self-contained built-in library lookup (no `-I` wiring required):**
    - On Oasis32 (`mwa`/`mwc`), built-in default search path is `/lib`, then `/dos/lib`.
    - On host (`mwa.py`/`mwc.py`), built-in default search path resolves `<repo_root>/lib` relative to the tool itself (when present), with `MIDWAY_PATH` env var (OS path-list separator) and optional `-I` prepended if explicitly supplied.
- [ ] **Parallel build tree via `ROOT` tag file (default `--out-dir`):**
  - When `--out-dir` is not explicitly passed, walk upward from `dirname(entry.mw)` looking for a `ROOT` tag file.
  - If found at `<root>`, resolve relative `@output` paths against `<root>/build/<rel_dir>` (creating directories as needed); otherwise default to `dirname(entry.mw)`.
  - Explicit `--out-dir` always overrides. In two-stage `mwc`/`mwc.py`, resolve `ROOT` from the original `entry.mw` before invoking Stage B (`mwa`/`mwa.py`).
- [ ] **Migrate `midway/tests/*.mwtest` fixtures:** Update conformance tests for `.mw`/`.mwi`, static `@output`, `MIDWAY_PATH`, and `ROOT` (repo-wide Oasis32 + `itty/oasis32` migration follows in `REORGANIZE_REPO_AROUND_MIDWAY`).

---

## REORGANIZE_REPO_AROUND_MIDWAY: Embrace `.mw`/`.mwi` & Remaining Midway Cleanups

Follow-up cleanups building on `FILE_MANAGEMENT` and the Midway-idiomatic repository layout (`bios/`, `dos/`, `lib/`, `boot_images/`, `apps/`, `midway/`, `itty/`, `docs/internal/`):

- [ ] **Mirror `/dos/lib/` in `Oasis32/lib/` & migrate Oasis32 + `itty/oasis32` to `.mw`/`.mwi` + strict `@import` paths:**
  - Add `ROOT` tag file at repo root and move `bios/public/*` -> `lib/bios/*` and `dos/public/*` -> `lib/dos/*` so `Oasis32/lib/` is a 1-to-1 mirror of on-device `/dos/lib/` (single `MIDWAY_PATH` root on host, zero path remapping when packaging).
  - Flatten single-file libraries directly under `lib/` (`draw.mwi`, `font.mwi`, `heap.mwi`, `oafs.mwi`, `oaxf.mwi`, `pack.mwi`, `path.mwi`, `rand.mwi`, `stack.mwi`, `strings.mwi`, keeping `*_test.mwi` alongside them in the repo); keep multi-file libraries in subdirectories (`lib/bios/`, `lib/dos/`, `lib/glob/`, `lib/textbuf/`, `lib/test_harness/`).
  - Rename all importable modules and `*_test` files across `Oasis32` and `itty/oasis32` to `.mwi`, and adopt the strict import conventions:
    - Inside `lib/`: use `./` and `../` only (never `//`), so `lib/` stays 100% self-contained when packaged into `/dos/lib/` outside any `ROOT`.
    - Inside OS internals (`bios/`, `dos/`, `boot_images/test_suite/`): use `./`/`../` for local peers and `//` for cross-tree repo imports and generated artifacts (`"//lib/oafs.mwi"`, `"//build/bios/boot_menu_background.bin"`, `"//bios/private/sd_csd.mwi"`), preventing accidental binding to stale installed `/dos/lib/` when self-hosting.
    - Standalone examples & apps (`boot_images/hello_world/`, `apps/golfpaint/`, `itty/oasis32/`): use bare library paths (`"bios/bios.mwi"`, `"dos/dos.mwi"`, `"oafs.mwi"`) so they stay portable and exercise the system library path (and explicit `"//build/..."` for generated intra-tree artifacts like `"//build/itty/oasis32/test_imod.imod"`).
  - Remove `-I` / `INCLUDE_DIRS` path-wiring from `cmake/midway.cmake`, `itty/oasis32/cmake/imod.cmake`, `bios/CMakeLists.txt`, `itty/oasis32/CMakeLists.txt`, `tools/run_mw_tests.py`, and `itty/oasis32/tools/run_mw_tests.py` so `mwc.py`/`mwa.py` bring their own lookup strategy and CMake is reduced to a thin build invoker.
  - Package `lib/` (excluding `*_test.mwi` and `test_harness/`) into `/dos/lib/` in `dos.oasis32-boot`.
- [ ] **Optional BIOS/DOS Midway module consolidations:**
  - Evaluate merging `bios_syscalls.mwi` into `lib/bios/bios.mwi` and `dos_syscalls.mwi` into `lib/dos/dos.mwi`.
  - Absorb `bios_flash.mwi` into `bios/private/bios_main.mw`, dissolve `bios_config.mwi` into `clocks.mwi`, and convert `bios_ram.mwi` to typed driver `@static`s.
- [ ] **Replace `picotool` with a pure-Python `.bin` → `.uf2` converter (`cmake/bin_to_uf2.py` or Midway UF2 output):**
  - Eliminates the last Pico SDK binary dependency for Midway builds (`bios.uf2`).
  - Spec (`rp2350-datasheet.pdf` §5.5.2–§5.5.3, Table 469, pp. 365–366; Appendix D.2.1 RP2350-E10, pp. 1351–1352; standard Microsoft 512-byte UF2 block layout):
    - 512-byte little-endian blocks: `magicStart0 = 0x0A324655`, `magicStart1 = 0x9E5D5157`, `magicEnd = 0x0AB16F30`.
    - Payload blocks: `flags = 0x00002000` (`UF2_FLAG_FAMILY_ID_PRESENT`, with `UF2_FLAG_NOT_MAIN_FLASH = 0`), `targetAddr = 0x10000000 + blockNo * 256` (256-byte aligned in `0x10000000..0x12000000`), `payloadSize = 256` (zero-pad final partial block), `familyID = 0xE48BFF5A` (`rp2350_riscv`).
    - Prepend 1 RP2350-E10 `--abs-block` compatibility block for A2 silicon with partition tables: `familyID = 0xE48BFF57` (`absolute`), `blockNo = 0`, `numBlocks = 2`, `payloadSize = 256`, targeting end of Flash, tagged with `UF2_EXTENSION_RP2_IGNORE_BLOCK` (`0x9957E304`) so RP2350 A3+ ignores it.
  - Verify output byte-for-byte against `picotool uf2 convert ... --family rp2350-riscv --platform rp2350 --abs-block` on `bios.bin`, plus unit tests.

---

## OASIS32_NATIVE_MIDWAY: Native Oasis32 Compiler & Self-Hosting (`midway/oasis32/`)

Write the native Oasis32 Midway Core assembler (`mwa`) and Midway Plus
front-end (`mwc`) in Midway itself, cross-compile via Python Midway, deploy
with `/lib/midway/errors.txt`, pass the shared `.mwtest` suites on hardware,
and self-host on Oasis32.

### Tasks
- [ ] **Native Midway Core (`mwa`) & `.mwtest` runner on Oasis32:**
  - Streaming OAFS multi-pass implementation using `lib/bufio` (single shared
    `oafs_disk` per writable volume) within the 392 KB TPA.
  - Package `/lib/midway/errors.txt` and `midway/oasis32/helpfiles/midway-oasis32.txt`.
  - Add `midway/oasis32/CMakeLists.txt` (or `.mw`/`.p` targets) to build `mwa`/`mwc` within Oasis32.
  - Run all Midway Core `.mwtest` suites natively on Oasis32 hardware.
- [ ] **Native Midway Plus (`mwc`) & self-hosting bootstrap:**
  - Implement `mwc` lowering `.mw` -> `/tmp/<name>.core.mw` and chaining to
    `mwa` via `/tmp/cmdqueue` so each stage gets the full 392 KB TPA.
  - Verify Midway Plus `.mwtest` suites and self-host (`mwc` compiling itself
    on Oasis32 with bit-for-bit identical output).

---

## RETIRE_GAS_LD: Retire Legacy `gas`/`ld` Toolchain

Once Midway-built BIOS, DOS, tools, `test_suite`, `apps`, and `itty` have
soaked on hardware (independent of Stage 3 self-hosting):

- [ ] **Remove legacy `gas`/`ld` sources and CMake plumbing:**
  - Remove `bios/legacy*`, `dos/legacy*`, `lib/*/include`, `lib/*/src`,
    legacy `.S`/`.ld.S` sources across `boot_images/`, `apps/`, and
    `itty/oasis32/`, plus `_legacy_*` CMake targets and `riscv32_toolchain.cmake`.
  - Update `docs/Building.md` and `Oasis32.code-workspace` to drop RISC-V
    GCC/binutils prerequisites.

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
    precursors run (a rebuilt precursor may change a generated `.mwi`'s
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
    codegen.mw`, `IN $gen: codegen`, `OUT $out: gen.mwi`, `CMD: ...`).
    Helper binaries that aren't RAM-constrained can also optionally implement
    the `--depfile` (`PRE`/`IN`/`OUT`) protocol directly (via a shared
    library) to avoid needing a `.p` wrapper.
  - **Phony / aggregator targets:** A `.p` file with zero `OUT:` entries runs
    `CMD:` unconditionally (if present) or acts as a pure dependency-grouping
    target (if `CMD:` is omitted).
- **Generic driver (`p`) with phased elaboration:** Even when each individual
  file's metadata is statically discoverable, the full graph may be dynamic
  (e.g., a precursor generating an `.mwi` with transitive `@import`s, or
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
  - Oasis32 DOS already supports continuation-style prepending with **zero
    DOS changes**: `dos_cmdq_pop` (`dos/private/disk.mw`) removes the next
    command and rewrites/truncates `/tmp/cmdqueue` *before* launching it, and
    `dos_main` (`dos/private/dos_main.mw`) clears `/tmp/cmdqueue` on any
    non-zero exit status (or `Esc`).
  - Therefore any program (`mwc` chaining to `mwa`, or `p` scheduling
    `<tool> --depfile` + `p --resume` or `p --sub P1` + `p --sub P2` +
    `p --sub target`) can simply read the current `/tmp/cmdqueue`, prepend
    its commands ahead of any remaining tail, and write it back.
  - Top-level `p <target>` resets `/tmp/p_state` (`visited`/`active`);
    `--sub`/`--resume` invocations read/update it so aborted builds never
    poison subsequent runs.
  - *Caveat:* `dos_cmdq_pop` currently reads at most 1,024 B (`qbuf: [u8;
    1024]`) and truncates `/tmp/cmdqueue` to that slice; if deep/wide `p`
    graphs ever approach 1 KB of queued continuations, widen or stream
    `dos_cmdq_pop`.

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
- [ ] **Layout map & size report (`--map` / `--size`):** Emit scope addresses,
  byte sizes, and RAM slack summary from `midway/python/mw_core.py` (bringing
  build-report parity with `gas`/`ld`'s `.map` and `.size.txt`).
- [ ] **Monotonic shrinking, RVC compression & `--opt size` codegen tightening (reclaiming 64 KB DOS headroom):**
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
- [ ] **Spec ergonomics follow-ups:**
  - Decide whether RV32 mnemonics and CSR names (`sub`, `sh`, `or`, `mtvec`,
    etc.) need to be globally reserved in outer declaration positions, or
    only registers (registers must stay reserved so `@tmpl` register
    arguments remain unambiguous).
  - Decide whether a NUL-terminated Core string directive (e.g. `@cstr`) is
    worth adding, or if Midway Plus's auto-NUL `@fn` strings suffice.
  - Support array literal initializers (`[1, 2, 3]`) for inner `@fn` `static`
    (and optionally stack `let`) declarations, matching outer `@static`.
  - Support by-value struct assignment (`a = b`, lowering to word/byte copy)
    and evaluate by-value struct passing/returning.
  - Evaluate unifying `@sizeof`/`sizeof` & `@offsetof`/`offsetof` sigils and
    smoothing narrow-integer shift/bit-mask ergonomics (e.g. untyped `1 << n`
    inference).

---

## FEATURES: Feature & Tooling TODOs

Short-term feature and tooling additions:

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
  - Allocate a Start Packet flag bit (e.g., `OAXF_FLAG_HAS_PATH = 0x0001`) to carry an optional suggested destination path (relative or absolute); keep `flags == 0` 100% wire-compatible with v1 / BIOS bootloader (`oaxf_rx.S`).
  - Add non-terminal `OAXF_CTRL_WAIT` control byte so receivers can keep the sender's 5-second control timeout alive while waiting on interactive user prompts without losing dead-link detection.
  - Update `lib/oaxf`, `tools/oaxf_core.py`, `tools/oaxf_send.py`, `tools/oaxf_recv.py`, `tools/oasis_term.py`, `ul`, and tests/docs.
  - Auto-translate host vs. OasisFS extensions in `oaxf_send.py`, `oaxf_recv.py`, and `oasis_term.py` where appropriate (e.g., `.oasis32-<ext>` <-> `.<ext>` such as `.oasis32-pack` <-> `.pack`, `.oasis32-boot` <-> `.boot`, `.oasis32-font` <-> `.font`, and `.oasis32-exe` -> extensionless when suggesting an OasisFS path).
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

*(None currently.)*

---

## DECOMPOSITION: Subsystem Decomposition & Testability (Opportunistic)

Pull from these incrementally when actively modifying a subsystem (prioritizing active layers like `lib/oafs`, `lib/oaxf`, `launch.S`, and `syscall.S` over already-stable BIOS/UI code):

### `lib/oaxf` (Currently ZERO Automated Tests — Planned `oaxf_test` Tier 1 Suite)
- [ ] **Unit-test `_oaxf_crc16_update` (`oaxf_internal.S:41-70`)** — standard vectors, incremental chaining, `len == 0`, upper-16-bit masking.
- [ ] **Add pure framing + link-time I/O mock seam for self-contained RAM tests:**
  - Extract pure Start/Data packet encode/validate helpers (`"OAXF"` magic, `flags`, `pkt_len` bounds, CRC).
  - Isolate the ~3 UART/timer primitives (`tx_buf`, `rx_byte_timeout`, `time_us`) into `oaxf_io_bios.S` so `test_suite` can link a RAM-backed `oaxf_io_mock.S` instead—zero runtime overhead in DOS, while enabling scripted-byte-stream tests of multi-chunk transfers, 0-byte transfers, CRC → NAK → retry recovery, 16-bit `seq` wrap-around, timeouts, and peer cancels without a host-side script.
- [ ] **Decide on `bios/private/oaxf_rx.mw` duplication:** `oaxf_rx.mw` is a near line-for-line duplicate of `lib/oaxf` and already uses only public `ecall`s. Either (a) add `oaxf_recv_begin_with_byte0` to `lib/oaxf` and share it, or (b) keep separate for BIOS/user build-boundary purity and share wire-format test vectors.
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

### `dos/private` (Tight 64 KB RAM Budget)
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

### `bios/private` (Currently ZERO Automated Tests)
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

Optional Oasis32-side DOS RAM reserves to pull from for the 64 KB `DOS_RAM` window (`0x2000_0000..0x2001_0000`, 4,096 B minimum stack). Under Midway Plus `--opt size`, `dos` currently uses **58,848 B** (`38,112 B` payload + `20,736 B` BSS = **+6,688 B** stack headroom / **+2,592 B** slack above minimum stack; compiler-side `--opt size` codegen wins are tracked under `MIDWAY_POLISH`).

When working on RAM/code-size changes, be sure to use the build-time size reports (before and after) to give a breakdown of what savings were achieved in which areas.

- [ ] **Move `format`, `reinstall` (and optionally `unformat`) out of resident DOS into the install partition (~4,400–5,600 B reclaimable)**
  - Run them directly from the LBA 128 install volume (paired with a disk-swap pause convention for formatting/cloning other SD cards).
  - Moving `format` + `reinstall` reclaims ~3,440 B of `cmd.mw` code/strings plus ~972 B of `oafs::code` (`oafs_disk_format`, `oafs_disk_get_info`, `oafs_dir_read`, `oafs_file_open_lba` -> `oafs::extra`) = **~4,400 B**; also moving `unformat` reclaims another **~1,100–1,200 B**.
- [ ] **Split `bios/public/bios_syscalls.mw` into per-subsystem scopes (~400 B reclaimable)**
  - `bsys::code` is 528 B (40 wrappers), of which resident DOS calls 12 (~100 B).
- [x] **Revisit DOS scrollback buffer size (`dos_sb_buf`):** Reduced from 200 rows (16,000 B) to 128 rows (10,240 B), reclaiming **5,760 B** of resident `DOS_RAM`.
- [ ] **Revisit DOS history buffer (`dos_hist_buf`: 2,048 B = 16 × 128 B)**
  - Reducing to 8 entries saves 1,024 B.

---

## LAGOON: Statically Typed, Garbage-Collected Language (Future)

Long-term successor to dynamic `itty` (living in its own downstream repo): **Lagoon** (`.lg` entry points / `.lgi` importable modules), a memory-safe, garbage-collected high-level language with Midway-Plus-style static types, targeting Oasis32 via Midway Core (`.core.mw` -> `mwa`). Applies Midway's ergonomics and self-describing build model with a focus on **memory safety** rather than memory-intimacy (closest relatives: Go / Oberon).

### Core Design
- **Self-describing & Midway-aligned file conventions:**
  - `.lg` entry points / `.lgi` importable modules, hermetic modules (with defined initialization semantics since Lagoon is side-effectful), and strict local vs. library path resolution.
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
