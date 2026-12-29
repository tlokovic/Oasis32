# Oasis32 In-Flight Task Tracking

This document tracks ongoing and upcoming engineering improvements,
testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features for Oasis32.

Our guiding priorities are Reliability/Testability first, RAM code size a
close second, runtime third, and code reuse a distant fourth.

**Completed-item hygiene:** Keep `[x]` items only while actively working on related subsystems or when they provide useful ramp-up context for upcoming tasks. Prune them once they stop adding orientation value—completed items burn context, go stale quickly, and obscure where we're heading.

*(For completed test-suite architecture and conventions, see `boot_images/test_suite/README.md`; for on-system docs conventions, see `AGENTS.md`.)*

*(Current baseline: legacy `gas`/`ld` retired and tagged `legacy-gas-ld-final`; zero external compilers (`project(Oasis32 LANGUAGES NONE)`). Flagless `mwa.py`/`mwc.py` with `--map`/`--size` layout/slack reports, static `@output` (`[E415]`/`[E416]`/`[E417]`/`[E501]`), strict 4-way `@import`/`@incbin`/`@output` paths (`./`/`../`, `//` via `ROOT`, `/`, bare via `MIDWAY_PATH` or `/lib` -> `/dos/lib`), and `<root>/build/<rel_dir>` parallel build trees are live. Spec locked for native parser: only the 33 RV32 registers reserved in outer layer (mnemonics/CSRs unreserved), zero `@` sigils in expressions (bare `sizeof`/`alignof`/`offsetof` everywhere, `@pc` removed), `@text` only, contextual untyped shift LHS (`1 << n`), and by-value struct copy (`a = b`, `let a = b`, nested literal fields; pass/return-by-value remains `[E707]`). `Oasis32/lib/` mirrors `/dos/lib/` 1-to-1 (`lib/bios/bios.mw`, `lib/dos/dos.mw`, `lib/bufio.mw`), 2-space indent across `.mw`, unified extensions (`.oex`, `.obt`, `.ofont`, `.opack`, `.cq`, `.mw`), host Oasis-CLI mirrors in `tools/oasis_cli/` (`bin_to_uf2.py`, `mkdos.py`), `//test_unit.cq` (24 Tier-1 suites), and `tools/dos_sim.py` (`VirtualOafsDisk` + `DosSim` headless DOS-CLI `.oex` runner with `/tmp/cmdqueue` chaining).)*

## BUGS: Known & Latent Bugs

Concrete defects, overflow/wrap-around hazards, and correctness issues:

*(None currently.)*

---

## OASIS32_NATIVE_MIDWAY: Native Oasis32 Compiler & Self-Hosting (`midway/oasis32/`)

Write the native Oasis32 Midway Core assembler (`mwa.oex`) and Midway Plus
front-end (`mwc.oex`) in Midway itself, cross-compile via Python Midway, deploy
with `/dos/lib/midway/errors.txt`, pass the shared `.mwtest` suites on host and
hardware, and self-host with bit-for-bit verification.

### Architecture & TPA Budget (392 KB per stage)
- **Two single-executable stages chained via `/tmp/cmdqueue`:** `mwc.oex` (~50–70 KB code) keeps outer declarations in RAM and lowers **one `@fn` body at a time** into `/tmp/<name>.core.mw` via `lib/bufio::BufWriter` (rewinding its per-function arena after each function), then prepends `mwa /tmp/<name>.core.mw` to `/tmp/cmdqueue`. `mwa.oex` (~40–60 KB code) streams `.core.mw` in passes via `lib/bufio::BufReader` over `(file_id, byte_offset)` seek/re-open with a small pool of `BufReader` slots (keeping source text out of TPA RAM so large builds — DOS, Midway, Itty, Lagoon — fit comfortably; only scopes, symbols, and fixups live in RAM). Each stage gets the full 392 KB TPA (`>200 KB` headroom); `/tmp/cmdqueue` chaining remains an escape hatch if post-self-hosting passes ever warrant splitting.
- **Directory layout & code sharing:** Structure `midway/oasis32/` with shared `common/` modules (`arena.mw`, `intern.mw`, `errors.mw`, `lexer.mw`, `paths.mw`), `mwa/`, `mwc/`, `tests/`, and `tools/run_mw_tests.py` (wired into `tools/run_all_tests.py`) so `mwc` reuses foundational modules directly.
- **Implementation style:** Prefer Midway Plus `@fn` (typed structs, readable control flow, easier maintenance) as the default; drop down to `@asm_fn` or raw assembly only where it makes a substantial difference in code size, performance, or low-level control.
- **Keep the bootstrap floor lean:** Start with flagless `mwa <entry.mw>` / `mwc <entry.mw>` (defer `--map`, `--size`, `--emit-expanded`, `--emit-core`, `-I`, `--out-dir`, `--opt size` backend optimizations, and larger language features in `MIDWAY_POLISH` until after Stage 3 bit-for-bit self-hosting); native `mwc.oex` can emit the compact 6-instruction loop unconditionally for by-value struct copies.

### Testing & Bit-for-Bit Self-Hosting Strategy
1. **Layer 1 — Tier-1 RAM unit tests (instant TDD):** Test pure compiler modules (`lexer`, `parser`, `expr`, `layout`, `encoder`, `lowerer`) in `rv32_sim.py` with zero `ecall`s using `lib/bufio::reader_init_mem` / `writer_init_mem`, enforcing 16-byte `sp`, callee-saved sentinels, and OOB/unaligned traps.
2. **Layer 2 — Host-side end-to-end execution via `tools/dos_sim.py` (`VirtualOafsDisk` + `DosSim`):** Run the real compiled `mwa.oex` and `mwc.oex` binaries inside `rv32_sim.py` against a sparse in-memory OAFS disk (executing their own linked `lib/oafs` + `lib/bufio` RV32 code and `/tmp/cmdqueue` chaining) to:
   - Execute the full shared `midway/tests/*.mwtest` conformance suites through the real RV32 binaries (exercising CLI parsing, `ROOT` walking, streaming I/O, `/tmp/cmdqueue`, and the 392 KB TPA ceiling).
   - Cross-check outputs on real Oasis32 targets (`hello_world.mw`, `ed.mw`, `dos_main.mw`, `bios_main.mw`) byte-for-byte against `mwc.py`/`mwa.py`.
   - Automate Stage 1 -> Stage 2 -> Stage 3 bit-for-bit self-hosting on host: `mwc.py` compiles `mwc.mw`/`mwa.mw` -> `mwc1.oex`/`mwa1.oex`; run `mwc1`/`mwa1` in `DosSim` -> `mwc2.oex`/`mwa2.oex`; run `mwc2`/`mwa2` -> `mwc3.oex`/`mwa3.oex`; assert `mwc2 == mwc3` and `mwa2 == mwa3` byte-for-byte.
   - *(Optional follow-on unlocked by `tools/dos_sim.py`: run Tier-2/3 SD tests and cross-check future `mkdos.oex` vs. `tools/oasis_cli/mkdos.py` on host with zero SD card wear.)*
3. **Layer 3 — Real Oasis32 hardware sign-off:** Run the `.mwtest` suites and self-hosting `.cq` script on real RP2350 hardware + SD card as the authoritative milestone gate (no manual copying of artifacts back to the host for diffing).

### Tasks
- [x] **Midway Core foundations & streaming lexer (`midway/oasis32/common/`):**
  - Implemented bump arena (`arena.mw`), FNV-1a string-interning table (`intern.mw`), error state + `/lib/midway/errors.txt` sidecar lookup (`errors.mw`), and streaming `lib/bufio::BufReader` Midway Core lexer (`lexer.mw`: `E101`–`E106`, `@line`/`@bigline`, statement terminators, CP437 strings/chars, 64-bit ints with `_` validation).
  - Added Tier-1 RV32 unit tests (`midway/oasis32/tests/{common_test,lexer_test}.mw`) + `midway/oasis32/tools/run_mw_tests.py` and wired `midway-mw` into `tools/run_all_tests.py` (4/4 passing across `--opt size` and `--opt basic`).
- [x] **RV32IMAC_Zifencei instruction table & encoder (`midway/oasis32/mwa/rv32.mw`):**
  - Implemented pure, zero-BSS register/CSR/fence/mnemonic lookup, `rv32_insn_size()`, and `rv32_encode()` covering RV32IMAC_Zifencei, Zicsr, M-mode, Hazard3 Xh3irq CSRs, pseudoinstructions, `@norvc` (`E607`), alignment (`E606`), and range checks (`E608`/`E609`).
  - Added Tier-1 RV32 unit test suite (`midway/oasis32/tests/rv32_test.mw`) cross-checking 79 golden encodings from `midway/python/midway_core/rv32.py` plus `E604`–`E609` error paths (6/6 `midway-mw` passing).
- [x] **Compile-time expression parser & 64-bit evaluator (`midway/oasis32/mwa/expr.mw`):**
  - Implemented zero-AST streaming recursive-descent parser & 64-bit signed evaluator over `common/lexer.mw` (12 precedence levels, short-circuit `&&`/`||`/`?:`, truncating 64-bit `/` and `%`, arithmetic `>>`, pluggable `ResolveFn` with `RES_OK`/`RES_DEFERRED`/`RES_ERR`, `E602`/`E603` checks).
  - Added Tier-1 RV32 unit test suite (`midway/oasis32/tests/expr_test.mw`, 8/8 `midway-mw` passing across `--opt size` and `--opt basic`).
- [x] **Midway Core assembler engine (`midway/oasis32/common/paths.mw`, `midway/oasis32/mwa/core_asm.mw`):**
  - Implemented 4-way path + `ROOT` parallel `build/` tree resolver (`common/paths.mw` on `lib/path.mw`) and single-handle streaming 3-pass Core engine (`mwa/core_asm.mw`: Pass C0 `@import` graph + static index, Pass C1 layout/sizing of anchored + `@place`d `@at ?` scopes + `@displace`/`@tmpl`/`@inst`/`@if`, Pass C2 streaming emission + `@assert` + `@crc32` back-patching) over pluggable `FileOps`.
  - Added Tier-1 RV32 unit test suite (`midway/oasis32/tests/core_asm_test.mw`) covering paths, basic assembly, multi-module `@import`/`@use`, `@place`/`@displace`, `@tmpl`/`@inst`, `@if`, `@incbin`, `@crc32`, and `E305`/`E410`/`E416`/`E501`/`E614` errors (10/10 `midway-mw` passing across `--opt size` and `--opt basic`).
- [x] **`mwa.oex` CLI, OAFS integration, bundling & Layer 2 `.mwtest` gate:**
  - Implemented flagless `mwa <entry.mw>` (`midway/oasis32/mwa/mwa.mw`, ~109 KB on disk with 196 KB compiler arena + ~88 KB stack in 392 KB TPA) using OAFS `lib/bufio` with same-file seek caching, `ROOT` walking, and `/lib/midway/errors.txt` -> `/dos/lib/midway/errors.txt` sidecar fallback.
  - Bundled `mwa.oex` into `/dos/bin/mwa.oex` (via `dos/dos.manifest` + `dos/CMakeLists.txt`), `errors.txt` into `/dos/lib/midway/errors.txt`, and `midway/oasis32/helpfiles/midway-oasis32.txt` into `/dos/helpfiles/`; added `midway/oasis32/CMakeLists.txt` + `midway/oasis32/mwa/CMakeLists.txt` (`cmake --build build` green).
  - Added `midway/oasis32/tools/run_mwa_conformance.py`: **137/137** shared Midway Core `.mwtest` conformance tests pass on real compiled RV32 `mwa.oex` in `tools/dos_sim.py`, and real Oasis32 `cls.mw` matches `mwa.py` byte-for-byte.
  - *Self-hosting headroom note for later (`mwa.mw`/`mwc.mw`/`dos_main.mw` ~5,000–8,000 labels):* current static caps are `256` scopes / `3,072` symbols / `2,048` interned strings (`196 KB` arena + `88 KB` stack, sized for 256 non-tail `@inst` frames). Before self-hosting huge builds, reclaim ~70–80 KB for arena capacity cleanly without splitting `mwa.oex` by: (1) moving `Scope`'s `@at`/`@align` spans to a small side table (`136 B -> ~64 B`), and (2) trimming `_exec_inst`/`_run_block` stack frame size (or explicit frame stack) so 256 non-tail frames need ~24 KB instead of ~80 KB.
- [x] **Native `mwtest.oex` runner & Layer 3 hardware sign-off:**
  - Implemented pure `@at ?` streaming `.mwtest` engine (`midway/oasis32/mwtest/mwtest_core.mw`) + DOS CLI (`mwtest.mw`, `mwtest [-v] [<path_or_glob ...>]`, defaulting to `/lib/midway/tests/*.mwtest`) with native `0x2006_0000` `@RUN` trampoline, plus self-extracting `mwtest_installer.oex` (kept out of `/dos/`).
  - Verified Layer 1 (`mw_mwtest_core`, 12/12 `midway-mw`), Layer 2 (`run_mwtest_conformance.py`, 137/137 Core passed, 100 Plus skipped in `DosSim`), and Layer 3 real Oasis32 hardware sign-off.
- [x] **Midway Plus type system & lexer extensions (`midway/oasis32/mwc/types.mw`, `common/lexer.mw`):**
  - Extended `common/lexer.mw` with `LEX_MODE_PLUS_OUTER` (`@fn`, `@asm_fn`, `@struct`, `@type`, `@static`, `[`, `]`, `->`), `LEX_MODE_PLUS_FN` (newline skipping, `.`, `=>`, `+=`..`>>=`, `@` -> `E106`), and streaming `lex_skip_balanced_braces` with zero regressions to Midway Core.
  - Implemented pure `@at ?` canonical type table (`mwc/types.mw`: primitives, interned `*T`/`[T; N]`/`fn(...) -> R`, nominal `@struct` natural C layout/padding & cycle checks, `ty_int_fits`, assignability, pointer-eq compatibility, `E702`–`E704`).
  - Added Tier-1 RV32 unit test suite (`tests/types_test.mw`, 14/14 `midway-mw` passing across `--opt size` and `--opt basic`).
- [x] **Midway Plus outer-layer pass & `.core.mw` emitter (`midway/oasis32/mwc/plus_outer.mw`):**
  - Implemented pure `@at ?` streaming outer-layer compiler (`plus_outer.mw`): Pass P0a multi-module `@import` graph & outer indexing (`@type`, `@struct`, `@const`, `@static`, `@fn`/`@asm_fn`, `@tmpl`/`@inst`, `@if`, `@use`, `@output`), Pass P0b `@use`/type/`@struct`/signature resolution, and Pass P1 streaming `.core.mw` emission (`__mods::mN` multi-module wrapping, `@line`/`@bigline`, lowered `@static` data with defaults/literals/padding, `sizeof`/`alignof`/`offsetof` folding, Core pass-through, and pluggable `FnLowerFn` seam).
  - Added end-to-end Tier-1 RV32 unit suite (`tests/plus_outer_test.mw`: `plus_compile` -> `.core.mw` -> `core_asm` -> exact bytes, plus `E708`/`E710`/`E711`; 16/16 `midway-mw` passing across `--opt size` and `--opt basic`).
- [x] **Inner `@fn` parser, type-checker & compact RV32 codegen (`midway/oasis32/mwc/fn_ast.mw`, `fn_parser.mw`, `fn_codegen.mw`):**
  - Implemented rewindable per-function AST (`fn_ast.mw`), streaming `LEX_MODE_PLUS_FN` recursive-descent parser (`fn_parser.mw`), and zero-buffer streaming RV32IMAC codegen (`fn_codegen.mw`) using `@const __F` at scope end, RVC prologues/epilogues (`c.addi16sp`, `c.swsp`/`c.lwsp`, `c.jr ra`, `c.li`/`c.mv`/`c.add`), compact 6-instruction by-value struct copy loop, and tail pools for strings and local `static`s.
  - Added Tier-1 end-to-end compile-assemble-execute RV32 test suite (`tests/fn_codegen_test.mw`, 18/18 `midway-mw` passing across `--opt size` and `--opt basic`).
- [x] **`mwc.oex` CLI, `/tmp/cmdqueue` chaining, bundling & Layer 2 `.mwtest` gate:**
  - Implemented `mwc [--nocleanup] <entry.mw>` (`midway/oasis32/mwc/mwc.mw`, ~154 KB on disk, 184 KB outer arena + 24 KB rewindable per-fn arena + ~35 KB stack in 392 KB TPA) with a 4-slot OAFS `BufReader` handle pool + slot-0 same-file seek cache, `/lib/midway/errors.txt` -> `/dos/lib/midway/errors.txt` sidecar lookup, DFS post-order module emission, bare `@output` absolute resolution, `SrcSpan` compaction (20 B -> 12 B), `ST_LOOP` definite-return analysis, lowering `.mw` -> `/tmp/<name>.core.mw` and prepending `mwa /tmp/<name>.core.mw` + `rm /tmp/<name>.core.mw` (omitting `rm` when `--nocleanup` is passed) to `/tmp/cmdqueue` via `dos_util::cmdq`.
  - Bundled `mwc.oex` into `/dos/bin/mwc.oex` (via `dos/dos.manifest` + `midway/oasis32/mwc/CMakeLists.txt`, shadowable by `/bin/mwc.oex`), updated `midway/oasis32/helpfiles/midway-oasis32.txt`, and added `midway/oasis32/tools/run_mwc_conformance.py`: **100/100** Midway Plus `.mwtest` tests (including `@RUN` execution tests and `--nocleanup`/`rm` cleanup checks) pass through `mwc.oex` -> `mwa.oex` -> `rm.oex` in `DosSim`, and `cls.mw` compiles cleanly (`284 B` `.oex`).
- [x] **`mwc.oex` outer memory scaling: rewindable `InternTable` & wildcard `@use` scope links (`midway/oasis32/common/intern.mw`, `mwc/plus_outer.mw`, `mwc/fn_codegen.mw`):**
  - Added `intern_mark` / `intern_rewind` (backward-shift deletion preserving linear-probing chains + arena rewind) to `common/intern.mw`, tested probe-chain preservation in `tests/common_test.mw`, and wired `fn_lower_cb` to rewind `pc.it` after each `@fn` so `InternTable` holds only outer declarations.
  - Replaced wildcard `@use` symbol duplication (`PSYM_USE_ALIAS`) with `target_scope` links on `UseEntry` traversed on demand in `_find_member` (direct members first, then wildcard links with depth cap 8); verified with chained wildcard + shadowing test in `tests/plus_outer_test.mw` (18/18 Tier-1, 100/100 Layer-2 `mwc.oex` conformance).
- [x] **`mwc.oex` statement-by-statement `@fn` streaming (`midway/oasis32/mwc/`):**
  - Replaced whole-function AST buffering in `fn_ast.mw`/`fn_parser.mw`/`fn_codegen.mw` with statement-by-statement streaming: kept `ExprNode`/`FieldInit` per-expression, dropped `StmtNode`/`MatchArm`, drove statement parsing & codegen directly in `fn_codegen.mw`, and rewound `fn_ar` after every statement (`MWC_FN_ARENA_SIZE = 24 KB`).
  - Handled lifetime/ordering invariants: copied interned string literal bytes into `FnCg.str_bytes` (`4096 B`, `MAX_STR_POOL = 96`), evaluated local `static` initializers immediately via `_try_eval_const`, used a nested `fn_ar` watermark for stack-held `ForStep`, and tracked definite-return / `loop`-break / `match` exhaustiveness on the fly; verified with a 40-statement tight-arena (`sizeof(FnCg) + 512 B`) streaming stress test (18/18 Tier-1, 100/100 Layer-2 `mwc.oex` conformance).
- [x] **Small-to-medium real-binary sweep in `DosSim` (`dos/tools/*`):**
  - Added `dos::CONSOLE_CLEAR` (`0x112`) stub to `tools/dos_sim.py`, optional zero-dependency C99 RV32IMC accelerator `midway/python/rv32_sim_fast.c` (`rv32_sim_fast.dll` loaded via `ctypes` in `rv32_sim.py` with `RV32_SIM_PY=1` pure-Python fallback, ~270M steps/s, ~212× speedup), and parallel Layer-2 sweep harness `midway/oasis32/tools/run_dos_tools_sweep.py`.
  - Fixed real-code edge cases & hotspots uncovered by the sweep:
    - `mwc/plus_outer.mw`: keep private labels inside anonymous `@asm_fn` scopes bare (`_has_anon_ancestor`), and add intrusive `first_sym`/`next_in_scope` + `first_wild_use`/`next_wild_use` lists for O(scope_size) lookup.
    - `mwa/core_asm.mw` & `mwa/mwa.mw`: cache pure `@const` evaluations across all tiers (`eval_dep_layout`) + pre-evaluate pure `@const`s sequentially after Pass C0 (`_c0_pre_eval_consts`), add 32×16 KB `OafsFile` seek bookmarks in `mwa.mw` (cutting OAFS sector reads on `df.core.mw` 41× from 350,398 to 8,552), and bump `const_cap` (`512`) / `li_cap` (`4096`) / `use_cap` (`96`) (`MWA_ARENA_SIZE = 204 KB`).
  - Verified **13/13** DOS tools (`cls`, `touch`, `mkdir`, `rmdir`, `cat`, `rm`, `cp`, `mv`, `ls`, `df`, `pack`, `unpack`, `help`) plus native `pack` -> `unpack` roundtrip, **137/137** `mwa.oex` Core conformance, **100/100** `mwc.oex` Plus conformance, and **18/18** Tier-1 unit tests (all running in ~20s total).
- [x] **`mwa.oex` structural headroom & anonymous-scope scaling (`midway/oasis32/mwa/`):**
  - Implemented ephemeral anonymous `{ ... }` scopes (`_exec_anon_block` with `dry_run` micro-C1 in Pass C2 and O(1) table rewind) so private `@fn` labels (`__L*`, `__epilogue`, `__F`, `__str_*`, `__st_*`) never accumulate globally across 200+ functions.
  - Extracted `_parse_inst_args` from recursive `_exec_inst` (reclaiming ~20 KB of 256-deep `@inst` stack), and sized `mwa.oex` caps for self-hosting (`192` scopes / `2048` syms / `1024` consts / `16384` `li`s / `128` uses / `3072` interns in `224 KB` arena + ~60 KB stack, keeping compact caps for `<= 1024`-sym Tier-1 test arenas).
  - Verified **18/18** Tier-1, **137/137** `mwa.oex` Core conformance (including 256-deep `E506`), **100/100** `mwc.oex` Plus conformance, **13/13** DOS tools sweep, and **byte-for-byte exact match** assembling the 68,200-line / 1.56 MB `mwc.core.mw` (398 `@fn`s, 4,499 labels) -> `154,600 B` `mwc.oex` in 11s in `DosSim`.
- [x] **Large real targets & Stage 1 -> Stage 2 -> Stage 3 bit-for-bit self-hosting (Layer 2 `DosSim`):**
  - Tightened `mwc/fn_codegen.mw` (bottom-anchored `s0 = sp` frames with 2-byte `c.lw`/`c.sw`, folded `EX_FIELD` loads/stores, direct local assignments & `x += imm`, leaf call args & binary RHS, `c.and`/`c.or`/`c.xor`, pure `@const` `c.li` folding, direct conditional-branch folding `_gen_cond_branch_false`, long-range `_em_beqz_far`, `u32_to_ptr` contextual `TY_U32`) and converted `mwa/core_asm.mw` wildcard `@use` to scope links (shrinking native output by ~31–43%, bringing `mwc2` within 1.09× of `mwc.py --opt size`).
  - Added `midway/oasis32/tools/run_self_host.py` and verified all large Oasis32 targets (`golfpaint.mw` `41,940 B`, `ed.mw` `66,992 B`, `dos_main.mw` `50,500 B` within 64 KB ceiling, `bios_main.mw` `69,840 B`) plus full Stage 1 -> Stage 2 -> Stage 3 bit-for-bit self-hosting in `DosSim` (`mwa2 == mwa3` at `139,720 B`, `mwc2 == mwc3` at `180,092 B`), along with 18/18 Tier-1, 137/137 `mwa.oex` Core, 100/100 `mwc.oex` Plus, and 13/13 DOS tools sweep.
  - Added `midway/oasis32/selfhost.cq` for Layer-3 real Oasis32 hardware sign-off.
- [x] **Layer-3 real Oasis32 hardware sign-off (`mwc`/`mwa` self-build & real targets):**
  - Verified on real RP2350 Oasis32 hardware: built and ran `golfpaint` and `hello_world` boot image with `mwc`/`mwa`, rebuilt `mwc.oex` natively on Oasis32 (with temporary bare imports; `165,388 B` Stage-1 DOS-installed `mwc` -> exact `180,092 B` Stage-2 `mwc` matching `DosSim`), and used the natively built `mwc`/`mwa` to rebuild and run `golfpaint`.

---

## SELF_HOSTING_REFINEMENTS: Self-Hosting Ergonomics & Polish

Follow-ups surfaced during real-hardware self-hosting on Oasis32:

- [ ] **Figure out `//lib` vs. bare imports for `mwc` and `mwa`:** Discuss and decide how in-repo tools (`mwc`, `mwa`, etc.) should import standard libraries when a repo checkout lives in a subdirectory (e.g., `/o32/` with `/o32/ROOT`) alongside `/dos/lib/` without duplicating `lib/` modules or causing nominal struct mismatches.
- [ ] **Write `mwc` intermediate `.core.mw` alongside build outputs:** Place the lowered `<name>.core.mw` in the build directory when outputs go there instead of always using `/tmp` (decide between: (a) always writing `.core.mw` next to the output file and keeping it without `rm`, or (b) writing to the parallel `build/` dir and keeping it when `ROOT` / `build/` is in use, else `/tmp/<name>.core.mw` with `rm` cleanup unless `--nocleanup`).
- [ ] **`er`-compatible error reporting in `mwc.oex` / `mwa.oex`:** On compilation/assembly errors, write the formatted `file:line` diagnostic (and any error context / `@inst` expansion stack) following `er`'s `/tmp/last_error` conventions (`docs/helpfiles/er.txt`) so `er` can jump straight to the offending file and line in `ed`.
- [ ] **Call DOS yield more often in `mwc` and `mwa`:** Both spend long stretches unresponsive with the busy spinner frozen; add periodic `dos::YIELD` calls in hot compilation/assembly loops.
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
