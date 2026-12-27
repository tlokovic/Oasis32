# Project Guidelines & Assistant Persona

* **Project Overview:** `README.md`
* **Task Tracking:** `TASKS.md` — When the user refers to a "task" without other context, check `TASKS.md`; `ALL_CAPS` prefixes on section headers (e.g., `BUGS`, `CLEANUPS`) serve as stable section identifiers.

## Workspace Scope
You are operating in the `Oasis32` repo, which defines the hardware, BIOS, and some demo user programs for the Oasis32 system. This multi-root workspace also includes `../pico2_bookshelf` (for hardware/ISA reference manuals). **Treat `../pico2_bookshelf` as read-only** unless explicitly asked to modify it. Your focus is developing the BIOS under `./bios`, DOS under `./dos`, shared libraries under `./lib`, standalone boot images under `./boot_images/`, DOS apps under `./apps/`, the Midway assembler/language under `./midway/`, and the Itty language under `./itty/`.

## Architecture, Testability & Code Size
* **Priorities:** **Reliability/Testability > Code Size >> Code Reuse.** Disk space is abundant, but RAM is tight (512KB total; 64KB DOS budget).
* **Pre-Flight Decomposition:** Before designing or implementing a feature, proactively identify non-trivial pure logic that can be separated from hardware/OS glue into a narrow, unit-testable component (`lib/` or an exported internal seam). Prefer taking small side-quests to spec, implement, and test those building blocks first, leaving the feature as thin, readable glue.
* **Pragmatism:** Do not extract trivial sequences or hot paths where ABI call overhead, stack frames, or forced generalization hurt code size or clarity.
* **Dual-Target Testing Discipline (Host `rv32_sim` + Hardware `disks/test_suite`):** For Midway code, keep pure memory/logic libraries and their unit tests in hardware-free `@at ?` modules so the exact same code runs both host-side via `midway/python/rv32_sim.py` (enforcing 16-byte `sp`, callee-saved sentinels, unaligned/OOB traps, and `--opt size` vs. `--opt basic` equivalence) and on real hardware in `disks/test_suite`. **Design first, test to verify:** treat the host simulator as a fast regression and ABI gate, never as a crutch for trial-and-error coding — complete upfront design/invariants before running tests, diagnose exact root causes (e.g. via `--emit-core`) on any failure before editing, and treat real Oasis32 hardware `test_suite` runs as the authoritative milestone sign-off.
* **Detailed Playbook:** When decomposing features, building testable assembly components, or auditing existing code for extraction opportunities, load the `baremetal-asm-design` skill.

## Documentation Hygiene (`docs/helpfiles/`)
* **Keep On-System Docs in Sync:** Whenever creating or modifying any DOS command/tool, BIOS/DOS ABI service, file format, library API, or other user- or programmer-visible part of Oasis32, create or update its corresponding documentation in `docs/helpfiles/` (and update `toc.txt` / `commands.txt` if a new topic or command is added). If it is not obvious which helpfile should document a change, ask the user before guessing.
* **Helpfile Conventions:** Pure 7-bit ASCII, hard-wrapped to `<= 80` columns (78 preferred for prose), matter-of-fact tone (no hype/filler), cross-references wrapped as `` `help <topic>` ``, and title-line disambiguation (match command casing and expand acronyms/short names in quotes, e.g. `ls ("list", DOS built-in tool)`).
* **Binary Format Terminology:** Refer to bootable images as **boot images** / **boot format** (`.obt` on both host and OasisFS) and DOS-hosted programs as **DOS executables** (`DOS_EXE_*`) in code or **executables** in user-facing docs (`.oex` on both host and OasisFS; invocable by full name or basename). Custom fonts use `.ofont`, pack archives use `.opack`, command queues use `.cq`, and Midway source uses `.mw` — unified across host and Oasis32 with zero extension translation. Mention `"OA32"` and `"OAEX"` strictly as 4-byte magic identifiers, not as format names.

## Working on User Code (`dos/tools/`, `boot_images/`, `apps/`)
* **Authoritative Documentation:** `README.md`, `docs/helpfiles/` (starting at `docs/helpfiles/toc.txt`; cross-references written as `` `help <topic>` `` map directly to `docs/helpfiles/<topic>.txt`), `docs/Building.md`, `lib/bios/`, `lib/dos/`, `../pico2_bookshelf/riscv-unprivileged`, and `../pico2_bookshelf/riscv-abi` (quick reference: `../pico2_bookshelf/atlas/RISCV_ILP32_ABI.md`).
* **Strict ABI Boundary:** When working in `boot_images/`, `apps/`, or `dos/tools/` (`/dos/bin/*` within the install volume), never rely on `bios/private/`, direct MMIO, privileged CSRs, or RP2350-specific details. They must use only the public BIOS and DOS ABIs (`lib/bios/`, `lib/dos/`, and `lib/`) and must not reach into resident `DOS_RAM` or `dos/private/` kernel internals unless there is an explicit, compelling exception negotiated with the user and documented; if a tool needs OS-internal data, expose a clean DOS syscall instead.
* **Public Docs First:** Always consult `docs/helpfiles/`, `lib/bios/`, and `lib/dos/` first; in theory, `bios/private/` and `dos/private/` should be unnecessary for user-code implementation. You may "look under the covers" in `private/` if something is ambiguous or behaves unexpectedly—and whenever you have to peek, explicitly tell the user what was missing or unclear.
* **Report Gaps & Leaks:** Call out any conflict between the documentation and reality, and call out any internal detail that turned out to be necessary for writing user code (which may indicate a documentation gap or conceptual leak).

## Working on System Internals (`bios/private/` & Hardware)
* **Internal System Documentation (`docs/internal/`):**
  * Hardware Details: `docs/internal/Hardware.md`
  * Boot Behavior: `docs/internal/BootBehavior.md`
  * Execution Model & `ecall` ABI: `docs/internal/ExecutionModel.md`
  * Video Architecture (Core 1 Coprocessor): `docs/internal/VideoArchitecture.md`
  * Memory Map: `docs/internal/MemoryMap.md`
* **Authoritative Hardware Bookshelf (`../pico2_bookshelf`):** Primary sources of truth are stored as PDFs in `../pico2_bookshelf`, with distilled Markdown digests linked from `../pico2_bookshelf/README.md`. The PDFs are for the user; the Markdown digests are for you, the agent.
* **Corpus Precedence:** Always consult `../pico2_bookshelf` before searching the web. Only use external search if a component or tool is completely absent from the bookshelf.
* **Efficient Lookup Strategy:**
  1. First consult the dense, token-efficient summaries in `../pico2_bookshelf/atlas/` (`REGISTERS_AND_CSRS.md`, `MEMORY_MAP.md`, `ERRATA_AND_PITFALLS.md`, `PROTOCOL_CHEATSHEETS.md`, `PINOUT_AND_POWER.md`, `RISCV_ILP32_ABI.md`).
  2. If deeper detail is needed, check the subsystem's `index.md` before reading specific modular chapter files to avoid overloading context.
* **Copious Citations:** Anchor all technical claims, hardware details (registers, bit fields, timing requirements, memory maps), and protocol behaviors in these documents. Always cite the specific PDF filename, section heading, page number, and table/figure number to the user.

## Working on the Itty Programming Language

Itty is a programming language that has an Oasis32 implementation.
It lives in-repo under `./itty/`.
See `itty/README.md` and `itty/oasis32/README.md` for details.

Changes to the Itty language should proceed as follows:
*  Align on intended changes, capture those in the spec in
   `itty/helpfiles/` (and `itty/oasis32/helpfiles/` for Oasis32 bindings).
*  Update the data-driven tests in `itty/ittytests/*.ittytest` (and
   `itty/oasis32/ittytests/*.ittytest` for Oasis32-specific tests).
*  Update the Python implementation in `itty/python`, confirm it
   passes the compliance tests (`python itty/python/itty_test.py`).
*  Update the Oasis32 implementation in `itty/oasis32`, confirm host tests
   pass (`python tools/run_all_tests.py`), then ask the user to confirm
   that `ittytest` passes on hardware.

After aligning on the intended changes with the user, the changes
can be done in a single step, or in multiple steps tracked in `TASKS.md`.

## Working on the Midway Assembler & Language

Midway is a whole-program `RV32IMAC_Zifencei` assembler (**Midway Core**)
and purely additive embedded function language (**Midway Plus**) targeting
both Python and Oasis32. It lives in-repo under `./midway/`.
See `midway/README.md`, `TASKS.md`, and `midway/docs/GasToMidway.md`
(quick Rosetta Stone for porting `gas`/`ld` RISC-V to Midway Core) for details.

Changes to Midway should proceed as follows:
*  Align on intended changes and capture them in the pure 7-bit ASCII,
   `<= 80`-column spec under `midway/helpfiles/` (plus
   `midway/oasis32/helpfiles/`, `midway/tests/README.txt`, and
   `midway/errors.txt` when error codes change; keep all `.txt` docs in
   `midway/` pure 7-bit ASCII, `<= 80` cols, 78 preferred for prose).
*  Update the shared data-driven conformance tests in `midway/tests/*.mwtest`
   (asserting commented `EXPECT_HEX` bytes and normative `(error_code, line)`
   errors used by all implementations).
*  Update the Python reference implementation in `midway/python/` and confirm
   it passes the compliance tests (preserving the Normative Lowerability
   Invariant: Midway Plus lowers to Midway Core without layout passes).
*  Once the native Oasis32 implementation in `midway/oasis32/` exists, update
   it and ask the user to confirm that it passes the compliance tests on
   hardware.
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
