# Midway on Oasis32 (`mwa.oex` & `mwc.oex`)

Self-hosting, bare-metal `RV32IMAC_Zifencei` implementation of Midway targeting
Oasis32 DOS (392 KB TPA, `OAFS` streaming I/O, `/tmp/cmdqueue` chaining).

For on-system CLI usage and system file locations, see
[`helpfiles/midway-oasis32.txt`](helpfiles/midway-oasis32.txt).

## Directory Layout

- `common/` — Shared pure `@at ?` infrastructure reused by `mwa`, `mwc`, and
  `mwtest`:
  - `arena.mw` — Bump allocator with mark/rewind (`arena_mark` / `arena_rewind`)
  - `intern.mw` — FNV-1a string interning table with backward-shift mark/rewind
  - `errors.mw` — Structured error state + `/lib/midway/errors.txt` sidecar lookup
  - `lexer.mw` — Streaming `lib/bufio::BufReader` lexer (`LEX_MODE_CORE`,
    `LEX_MODE_PLUS_OUTER`, `LEX_MODE_PLUS_FN`, `@line`/`@bigline`, balanced
    brace skipping)
  - `paths.mw` — Strict 4-way path + `ROOT` parallel `build/` tree resolver
- `mwa/` — Native Midway Core assembler (`mwa.oex`):
  - `rv32.mw` — Zero-BSS `RV32IMAC_Zifencei` + Zicsr + Hazard3 Xh3irq encoder
  - `expr.mw` — Zero-AST recursive-descent 64-bit compile-time evaluator
  - `core_asm.mw` — Single-handle streaming 3-pass Core engine (C0/C1/C2)
  - `mwa.mw` — DOS CLI wrapper, OAFS seek-bookmark reader, sidecar error lookup
- `mwc/` — Native Midway Plus front-end (`mwc.oex`):
  - `types.mw` — Canonical interned type table & C-layout `@struct` resolver
  - `plus_outer.mw` — Outer-layer pass (P0a/P0b/P1) & streaming `.core.mw` emitter
  - `fn_ast.mw` & `fn_parser.mw` — Per-expression AST & streaming expression parser
  - `fn_codegen.mw` — Statement-by-statement streaming `@fn` type-checker & RV32IMAC codegen
  - `mwc.mw` — DOS CLI (`mwc [--nocleanup] <entry.mw>`), 4-slot OAFS reader pool,
    `/tmp/<name>.core.mw` emission, and `/tmp/cmdqueue` chaining (`mwa` + `rm`)
- `mwtest/` — Native on-hardware `.mwtest` conformance runner (`mwtest.oex`,
  deployed on demand via `mwtest_installer.oex`)
- `tests/` — Tier-1 pure-RAM RV32 unit test suites (`*_test.mw`)
- `tools/` — Host-side Layer-1 and Layer-2 test & self-hosting harnesses
- `helpfiles/` — On-system 7-bit ASCII helpfile (`midway-oasis32.txt`)
- `selfhost.cq` — Oasis32 command-queue script for Stage 1 -> 2 -> 3 self-hosting

## Architecture & 392 KB TPA Memory Budget

### Two-Stage Pipeline (`mwc` -> `.core.mw` -> `mwa`)

`mwc.oex` lowers Midway Plus source into `/tmp/<name>.core.mw` (with `@line`
tags) and prepends `mwa /tmp/<name>.core.mw` (plus `rm /tmp/<name>.core.mw`
unless `--nocleanup` is passed) to `/tmp/cmdqueue`. Each stage therefore gets
the full **392 KB** DOS TPA independently. Error message text lives in
`/dos/lib/midway/errors.txt` (overrideable at `/lib/midway/errors.txt`) and is
scanned only on error so diagnostic strings consume zero resident TPA RAM.

| Binary | Stage 1 (`mwc.py --opt size`) | Stage 2/3 (native `mwc.oex`) | Arena Budget | Stack Headroom |
| :--- | ---: | ---: | :--- | :--- |
| `mwa.oex` | `118,832 B` | `139,720 B` | `208 KB` compiler arena | ~44–65 KB |
| `mwc.oex` | `165,388 B` | `180,092 B` | `176 KB` outer + `12 KB` per-fn | ~16–39 KB |

### Key Scaling Invariants (What Makes Self-Hosting Fit)

1. **Statement-by-statement `@fn` streaming (`mwc/fn_codegen.mw`):** Only one
   expression AST exists at a time; `fn_ar` (12 KB) is rewound after every
   statement, so 800-line functions (e.g. `golfpaint`'s `main_entry`) use flat
   O(1) arena memory. String literal bytes are copied into `FnCg.str_bytes`,
   local `static` initializers are evaluated immediately, and definite-return /
   `loop`-break / `match` exhaustiveness are tracked on the fly.
2. **Rewindable `InternTable` (`common/intern.mw`):** `mwc` snapshots `pc.it`
   before each `@fn` and rewinds it (with backward-shift linear-probe deletion)
   afterward, keeping only outer declarations interned across the whole build.
3. **Wildcard `@use` scope links (`mwc/plus_outer.mw` & `mwa/core_asm.mw`):**
   `@use foo::*` records a single intrusive link (`first_wild_use` /
   `next_wild_use` -> `target_scope`) traversed on lookup instead of cloning
   every imported symbol as an alias entry.
4. **Ephemeral anonymous `{ ... }` scopes (`mwa/core_asm.mw`):** Each lowered
   `@fn` body lives in an anonymous `{ ... }` scope whose private labels
   (`__L*`, `__epilogue`, `__F`, `__str_*`, `__st_*`) are sized in Pass C1,
   re-derived via a dry-run micro-C1 in Pass C2, and rewound in O(1) so
   thousands of function-local labels never accumulate globally.
5. **Pure `@const` caching & OAFS seek bookmarks (`mwa/core_asm.mw`, `mwa/mwa.mw`):**
   Pure `@const`s are pre-evaluated sequentially after Pass C0 and cached across
   all evaluation tiers (`eval_dep_layout`), and `mwa.mw` caches 32×16 KB
   `OafsFile` seek bookmarks—eliminating quadratic OAFS sector re-reads during
   multi-pass streaming.

## Native vs. Python Codegen Comparison

- **`mwa.oex` vs. `mwa.py` — Bit-for-bit identical:** Midway Core has a
  normative, deterministic encoding spec. Given the same `.core.mw` input,
  `mwa.oex` and `mwa.py` emit exact byte-for-byte identical binaries (verified
  across all 137 Core `.mwtest` cases and the 68,200-line / 1.56 MB
  `mwc.core.mw`).
- **`mwc.oex` vs. `mwc.py` — Neither `--opt basic` nor `--opt size` (by design):**
  Midway Plus specifies semantics and the RV32 ABI, not one canonical lowering.
  Native `mwc.oex` sits cleanly between the two Python backends, within
  **~1.09×–1.18× of `mwc.py --opt size`**:
  - *Smaller than `mwc.py --opt basic`*: `--opt basic` (`fn_codegen.py`) is an
    intentionally unoptimized `-O0` oracle. Native `mwc.oex` uses a
    bottom-anchored `s0 = sp` frame (giving 2-byte `c.lw`/`c.sw` on the first
    32 locals), folded struct-field loads/stores, direct local assignments and
    `x += imm`, leaf binary RHS and call arguments without stack spills,
    `c.and`/`c.or`/`c.xor` and immediate ALU ops, pure `@const` `c.li`, and
    direct compare-and-branch folding (`_gen_cond_branch_false`).
  - *Slightly larger than `mwc.py --opt size`*: `--opt size` (`fn_codegen_o1.py`)
    buffers the entire `@fn` AST in RAM for whole-function analysis (zero-frame
    leaf detection, `s0`–`s11` register allocation, `t3`–`t6` temp pooling).
    Native `mwc.oex` streams one statement at a time in 12 KB of RAM, trading
    ~9–18% code size for flat, bounded memory usage.

## 3-Layer Testing & Self-Hosting Verification

### Layer 1 — Tier-1 Pure-RAM RV32 Unit Tests (`run_mw_tests.py`)
Pure `@at ?` compiler modules are tested in isolation with zero `ecall`s using
`lib/bufio::reader_init_mem` / `writer_init_mem` inside `midway/python/rv32_sim.py`
(enforcing 16-byte `sp`, callee-saved sentinels, unaligned/OOB traps, and
`--opt size` vs. `--opt basic` equivalence). Wired into `tools/run_all_tests.py`.

```sh
python midway/oasis32/tools/run_mw_tests.py
```

*(Note: `rv32_sim.py` automatically loads an optional zero-dependency C99
accelerator `midway/python/rv32_sim_fast.c` -> `rv32_sim_fast.dll` when built,
giving ~270M steps/s / ~212× speedup over pure Python with exact step-count
parity; set `RV32_SIM_PY=1` to force the pure-Python simulator.)*

### Layer 2 — Host-Side End-to-End Execution in `DosSim`
Runs the real compiled RV32 `mwa.oex` and `mwc.oex` binaries (including their
linked `lib/oafs` + `lib/bufio` code and `/tmp/cmdqueue` chaining) against an
in-memory `VirtualOafsDisk` inside `tools/dos_sim.py`:

```sh
# 137/137 shared Midway Core .mwtest conformance suite on mwa.oex
python midway/oasis32/tools/run_mwa_conformance.py

# 100/100 shared Midway Plus .mwtest conformance suite on mwc.oex -> mwa.oex -> rm.oex
python midway/oasis32/tools/run_mwc_conformance.py

# Native mwtest.oex conformance runner
python midway/oasis32/tools/run_mwtest_conformance.py

# 13/13 real DOS tools (cls..help) + native pack -> unpack roundtrip
python midway/oasis32/tools/run_dos_tools_sweep.py

# 4 large targets (golfpaint, ed, dos_main, bios_main) + Stage 1 -> 2 -> 3 self-hosting
python midway/oasis32/tools/run_self_host.py
```

### Stage 1 -> Stage 2 -> Stage 3 Bit-for-Bit Self-Hosting

```text
                Python compiler                 Native Stage 1                  Native Stage 2
               (mwc.py --opt size)              (mwc1 + mwa1)                   (mwc2 + mwa2)
  mwa.mw ─────────────────────────► mwa1.oex ─────────────────► mwa2.oex ─────────────────► mwa3.oex
  mwc.mw ─────────────────────────► mwc1.oex ─────────────────► mwc2.oex ─────────────────► mwc3.oex
                                    (Stage 1)                   (Stage 2)                   (Stage 3)
                                 118,832 / 165,388 B         139,720 / 180,092 B         139,720 / 180,092 B
                                                                     │                           │
                                                                     └─── bit-for-bit equal ─────┘
```

- **Stage 1** (`mwa1.oex`, `mwc1.oex`) is cross-compiled by Python (`mwc.py --opt size`).
- **Stage 2** (`mwa2.oex`, `mwc2.oex`) is compiled by Stage 1 running as RV32
  binaries; its machine code reflects native `mwc.mw`'s streaming codegen.
- **Stage 3** (`mwa3.oex`, `mwc3.oex`) is compiled by Stage 2 running as RV32
  binaries.

**What `Stage 2 == Stage 3` proves:** Because Stage 2 was emitted by native
`mwc.mw` and executes across billions of RV32 instructions to produce
byte-for-byte identical Stage 3 binaries (`mwa2 == mwa3` at `139,720 B`,
`mwc2 == mwc3` at `180,092 B`), it verifies both codegen self-consistency
(calling conventions, frames, branches, shifts, struct copies, OAFS/arena/hash
logic) and full determinism (no pointer-order or uninitialized-memory leaks),
while proving the self-compiled `mwc2.oex` itself fits in the 392 KB TPA.

### Layer 3 — Real Oasis32 Hardware Sign-Off
Real RP2350 hardware + SD card verification:
- `mwtest` executes the shared `.mwtest` suites natively on hardware.
- Native `mwc` + `mwa` on Oasis32 have built and run `golfpaint`, `hello_world`
  boot image, and rebuilt `mwc.oex` to the exact `180,092 B` Stage-2 binary
  (which in turn rebuilt and ran `golfpaint`).
