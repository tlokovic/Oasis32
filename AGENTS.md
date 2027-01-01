# Project Guidelines & Assistant Persona

* **Project Overview:** `README.md`
* **Task Tracking:** `TASKS.md` — When the user refers to a "task" without other context, check `TASKS.md`; `ALL_CAPS` prefixes on section headers (e.g., `BUGS`, `CLEANUPS`) serve as stable section identifiers.
* **Testing Guide:** `host/docs/Testing.md` — Covers the `o32/hw_test` boot image, hierarchical `.cq` test suites, host gates (`run_all_tests.py`, `run_self_host.py`), and how to run or add tests on host and Oasis32.

## Workspace Scope & Repo Layout
You are operating in the `Oasis32` repo, which defines the hardware, BIOS, DOS, libraries, Midway assembler/compiler, Itty language, and demo programs for the Oasis32 system. This multi-root workspace also includes `../pico2_bookshelf` (for hardware/ISA reference manuals). **Treat `../pico2_bookshelf` as read-only** unless explicitly asked to modify it.

The repository is organized **Oasis-first** around two self-contained, `ROOT`-anchored Oasis32 workspaces plus `host/`:
* **`o32/`** (`o32/ROOT`, `o32/{bios,dos,helpfiles,hw_test,lib,midway}/`, `o32/build/`): Hermetic system bootstrap monorepo. Contains *only* Oasis32-native, OAFS-legal (`<= 47`-char) files—zero `.py`, zero `CMakeLists.txt`, zero media/host artifacts. Never uses bare library imports; builds strictly against `^/lib/...` so it can self-evolve independently of `/dos/lib/`.
* **`ws/`** (`ws/ROOT`, `ws/{apps,boot_images,itty}/`, `ws/build/`): Optional user workspace demo. Contains *only* Oasis32-native files; never references `o32/` via `^` or `..`; consumes Oasis32 system libraries strictly via **bare imports** (`/lib` -> `/dos/lib` on Oasis32; `o32/lib` via host `builtin_lib_dirs()`).
* **`host/`** (`host/{assets,bin,docs,itty,midway,tools}/`): Host-only cross-tooling operating *on* `o32/` and `ws/` (`mwc.py`/`run_cq.py` write outputs directly into `o32/build/` and `ws/build/`, and `pack_src.cq` packs `o32/` and `ws/` directly into `%/o32_src.opack` and `%/ws_src.opack`).
* **Universal 3-layer import discipline** (enforced flaglessly by `host/tools/test_import_discipline.py`):
  * *Publishable libraries (`o32/lib/`):* strictly relative `./` and `../` only (never `^`/`%`/`$` or bare, so files work relocated in `/dos/lib/`).
  * *Hermetic system code (`o32/{bios,dos,hw_test,midway}/`):* `./`, `../`, and `^`/`%`/`$` only (zero bare or filesystem-absolute imports).
  * *User workspace (`ws/`):* `./`, `../`, `^`/`%`/`$` for in-workspace code; bare imports for system libraries.
* **Workspace path anchors & conventions:** `^` = enclosing `ROOT`, `%` = idempotent build-side mirror (`<ROOT>/build/<rel>`), `$` = idempotent source-side mirror (`<ROOT>/<rel>`); `@output "%/<artifact>"` in workspace files. Single-entry non-test `@output` files are named `main.mw`, and subsystem scripts follow `build.cq` / `test.cq` / `install.cq`.

## Architecture, Testability & Code Size
* **Priorities:** **Reliability/Testability > Code Size >> Code Reuse.** Disk space is abundant, but RAM is tight (512KB total; 64KB DOS budget).
* **Pre-Flight Decomposition:** Before designing or implementing a feature, proactively identify non-trivial pure logic that can be separated from hardware/OS glue into a narrow, unit-testable component (`o32/lib/` or an exported internal seam). Prefer taking small side-quests to spec, implement, and test those building blocks first, leaving the feature as thin, readable glue.
* **Pragmatism:** Do not extract trivial sequences or hot paths where ABI call overhead, stack frames, or forced generalization hurt code size or clarity.
* **Dual-Target Testing Discipline (Host `rv32_sim`/`DosSim` + Hardware; see `host/docs/Testing.md`):** For Midway code, keep pure memory/logic libraries and their unit tests in hardware-free `@at ?` modules so the exact same code runs both host-side via `host/midway/python/rv32_sim.py` / `host/tools/run_cq.py` (enforcing 16-byte `sp`, callee-saved sentinels, unaligned/OOB traps, and `--opt size` vs. `--opt basic` equivalence) and on real hardware via `o32/test.cq`, `ws/test.cq`, and `o32/hw_test`. **Design first, test to verify:** treat the host simulator as a fast regression and ABI gate, never as a crutch for trial-and-error coding — complete upfront design/invariants before running tests, diagnose exact root causes (e.g. via `--emit-core`) on any failure before editing, and treat real Oasis32 hardware runs (`o32/test.cq`, `ws/test.cq`, `o32/hw_test`) as the authoritative milestone sign-off.
* **Detailed Playbook:** When decomposing features, building testable assembly components, or auditing existing code for extraction opportunities, load the `baremetal-asm-design` skill.

## Documentation Hygiene (`o32/helpfiles/`)
* **Keep On-System Docs in Sync:** Whenever creating or modifying any DOS command/tool, BIOS/DOS ABI service, file format, library API, or other user- or programmer-visible part of Oasis32, create or update its corresponding documentation in `o32/helpfiles/` (and update `toc.txt` / `commands.txt` if a new topic or command is added). If it is not obvious which helpfile should document a change, ask the user before guessing.
* **Helpfile Conventions:** Pure 7-bit ASCII, hard-wrapped to `<= 80` columns (78 preferred for prose), matter-of-fact tone (no hype/filler), cross-references wrapped as `` `help <topic>` ``, and title-line disambiguation (match command casing and expand acronyms/short names in quotes, e.g. `ls ("list", DOS built-in tool)`).
* **Binary Format Terminology:** Refer to bootable images as **boot images** / **boot format** (`.obt` on both host and OasisFS) and DOS-hosted programs as **DOS executables** (`DOS_EXE_*`) in code or **executables** in user-facing docs (`.oex` on both host and OasisFS; invocable by full name or basename). Custom fonts use `.ofont`, pack archives use `.opack`, command queues use `.cq`, and Midway source uses `.mw` — unified across host and Oasis32 with zero extension translation. Mention `"OA32"` and `"OAEX"` strictly as 4-byte magic identifiers, not as format names.

## Working on User Code (`o32/dos/tools/`, `ws/boot_images/`, `ws/apps/`)
* **Authoritative Documentation:** `README.md`, `o32/helpfiles/` (starting at `o32/helpfiles/toc.txt`; cross-references written as `` `help <topic>` `` map directly to `o32/helpfiles/<topic>.txt`), `host/docs/Building.md`, `o32/lib/bios/`, `o32/lib/dos/`, `../pico2_bookshelf/riscv-unprivileged`, and `../pico2_bookshelf/riscv-abi` (quick reference: `../pico2_bookshelf/atlas/RISCV_ILP32_ABI.md`).
* **Strict ABI Boundary:** When working in `ws/` or `o32/dos/tools/` (`/dos/bin/*` within the install volume), never rely on `o32/bios/private/`, direct MMIO, privileged CSRs, or RP2350-specific details. They must use only the public BIOS and DOS ABIs (`o32/lib/bios/`, `o32/lib/dos/`, and `o32/lib/`) and must not reach into resident `DOS_RAM` or `o32/dos/private/` kernel internals unless there is an explicit, compelling exception negotiated with the user and documented; if a tool needs OS-internal data, expose a clean DOS syscall instead.
* **Public Docs First:** Always consult `o32/helpfiles/`, `o32/lib/bios/`, and `o32/lib/dos/` first; in theory, `private/` should be unnecessary for user-code implementation. You may "look under the covers" in `private/` if something is ambiguous or behaves unexpectedly—and whenever you have to peek, explicitly tell the user what was missing or unclear.
* **Report Gaps & Leaks:** Call out any conflict between the documentation and reality, and call out any internal detail that turned out to be necessary for writing user code (which may indicate a documentation gap or conceptual leak).

## Working on System Internals (`o32/bios/private/` & Hardware)
* **Internal System Documentation (`host/docs/internal/`):**
  * Hardware Details: `host/docs/internal/Hardware.md`
  * Boot Behavior: `host/docs/internal/BootBehavior.md`
  * Execution Model & `ecall` ABI: `host/docs/internal/ExecutionModel.md`
  * Video Architecture (Core 1 Coprocessor): `host/docs/internal/VideoArchitecture.md`
  * Memory Map: `host/docs/internal/MemoryMap.md`
* **Authoritative Hardware Bookshelf (`../pico2_bookshelf`):** Primary sources of truth are stored as PDFs in `../pico2_bookshelf`, with distilled Markdown digests linked from `../pico2_bookshelf/README.md`. The PDFs are for the user; the Markdown digests are for you, the agent.
* **Corpus Precedence:** Always consult `../pico2_bookshelf` before searching the web. Only use external search if a component or tool is completely absent from the bookshelf.
* **Efficient Lookup Strategy:**
  1. First consult the dense, token-efficient summaries in `../pico2_bookshelf/atlas/` (`REGISTERS_AND_CSRS.md`, `MEMORY_MAP.md`, `ERRATA_AND_PITFALLS.md`, `PROTOCOL_CHEATSHEETS.md`, `PINOUT_AND_POWER.md`, `RISCV_ILP32_ABI.md`).
  2. If deeper detail is needed, check the subsystem's `index.md` before reading specific modular chapter files to avoid overloading context.
* **Copious Citations:** Anchor all technical claims, hardware details (registers, bit fields, timing requirements, memory maps), and protocol behaviors in these documents. Always cite the specific PDF filename, section heading, page number, and table/figure number to the user.

## Working on the Itty Programming Language

Itty is a programming language that has an Oasis32 implementation.
Native Oasis32 sources, specs, and tests live under `./ws/itty/`; Python
reference tooling and host runners live under `./host/itty/`.
See `host/itty/README.md` and `host/itty/OASIS32_README.md` for details.

Changes to the Itty language should proceed as follows:
*  Align on intended changes, capture those in the spec in
   `ws/itty/helpfiles/`.
*  Update the data-driven tests in `ws/itty/ittytests/*.ittytest` (and
   `ws/itty/ittytests/hw/*.ittytest` for Oasis32-specific tests).
*  Update the Python implementation in `host/itty/python`, confirm it
   passes the compliance tests (`python host/itty/python/itty_test.py`).
*  Update the Oasis32 implementation in `ws/itty/`, confirm host tests
   pass (`python host/tools/run_all_tests.py`), then ask the user to confirm
   that `ittytest` passes on hardware.

After aligning on the intended changes with the user, the changes
can be done in a single step, or in multiple steps tracked in `TASKS.md`.

## Working on the Midway Assembler & Language

Midway is a whole-program `RV32IMAC_Zifencei` assembler (**Midway Core**)
and purely additive embedded function language (**Midway Plus**) targeting
both Python (`host/midway/python/`) and Oasis32 (`o32/midway/`).
See `host/midway/README.md`, `host/midway/OASIS32_README.md`, `TASKS.md`, and
`host/midway/docs/GasToMidway.md` for details.

Changes to Midway should proceed as follows:
*  Align on intended changes and capture them in the pure 7-bit ASCII,
   `<= 80`-column spec under `o32/midway/helpfiles/` (plus
   `o32/midway/tests/README.txt`, and `o32/midway/errors.txt` when error
   codes change; keep all `.txt` docs in `o32/midway/` pure 7-bit ASCII,
   `<= 80` cols, 78 preferred for prose).
*  Update the shared data-driven conformance tests in `o32/midway/tests/*.mwtest`
   (asserting commented `EXPECT_HEX` bytes and normative `(error_code, line)`
   errors used by all implementations).
*  Update the Python reference implementation in `host/midway/python/` and
   confirm it passes the compliance tests (preserving the Normative Lowerability
   Invariant: Midway Plus lowers to Midway Core without layout passes).
*  Update the native Oasis32 implementation in `o32/midway/`, verify host
   Layer-2 conformance and self-hosting (`host/midway/tools/run_*.py`), and
   ask the user to confirm on hardware.
*  **Code formatting:** Use **2-space indentation** (spaces only, no tabs) in
   all `.mw` source files so code fits comfortably on Oasis32's 80-column
   screen and is ergonomic to edit in `ed`.
*  **Spec hardening during bring-up:** Treat `midway/helpfiles/` as living
   until Stage 3 self-hosting is complete—actively call out spec gaps,
   ambiguities, contradictions, or ergonomic friction discovered during
   implementation or porting, and fold agreed fixes back into `helpfiles/`
   and `tests/*.mwtest` rather than silently working around them.

After aligning on the intended changes with the user, the changes
can be done in a single step, or in multiple steps tracked in `TASKS.md`.
