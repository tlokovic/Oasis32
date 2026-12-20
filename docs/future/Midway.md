# Midway (`.mw`) — Oasis32 Assembler & Embedded Function Language

**Role:** A whole-program `RV32IMAC_Zifencei` assembler with an embedded, statically typed, Rust-flavored function language. Midway combines the explicit memory-layout control and raw instruction expression of an assembler with structured functions, static types/structs, and automated stack/ABI management—running natively under Oasis32 DOS as well as on the host.

**Authoritative Specification:** [`MidwaySpec.md`](MidwaySpec.md) (v0.4) is the formal language specification; this document captures architecture rationale, Oasis32 stack fit, TPA/OAFS resource sizing, and development/bootstrapping strategy.

Midway is designed as **one unified language and tool**, built in two phases:
* **Phase 1 (Assembler & Layout Core):** Full `RV32IMAC_Zifencei` assembly, scoped-block memory layout, `@placeable`/`@place`/`@displace`, `@tmpl`/`@inst`, `@use`, `@const` expressions, `@crc32`, `@output`, and hermetic `@import`.
* **Phase 2 (Embedded Function & Type Layer):** `@fn`, `@asm_fn`, `@struct`, `@type`, and `@static` integrated directly into the same outer syntax, scope stack, and symbol table.

---

## 1. Motivation, Goal & Long-Term Trajectory

Oasis32's BIOS, DOS, utilities, and `itty` were all written in raw RISC-V assembly cross-assembled from a host (`gas`/`ld`). While `itty` provides a high-level, garbage-collected language on Oasis32, systems and performance-sensitive software still need direct control over Oasis32's flat memory map, BIOS/DOS ABIs, and binary layout—without the tedium and error-proneness of hand-managing stack frames, register spills, and branch labels.

* **No ELF, no `.o` files, no linker, no `malloc`:** The entry `.mw` file (plus `@import`ed modules) describes the complete memory map and output artifacts directly.
* **One mental model:** Keeping the assembler and structured function language unified eliminates syntax drift, `extern` signature duplication, and separate linker/layout files.
* **Long-term host-toolchain independence:** Once host Midway (Phase 1) is operational, CMake integration allows gradually porting Oasis32's existing `gas`/`ld` codebase (BIOS, DOS, libraries, tests, tools, `itty`) to `.mw`—reducing external host build dependencies toward just CMake/Ninja and Python (paired with a tiny host UF2 packager for RP2350 BIOS flashing).

---

## 2. Phase 1 — Assembler & Scoped-Block Layout Core

### 2.1 Target ISA & Instruction Control
* **Full Oasis32 user ISA:** `RV32IMAC_Zifencei` (base 32-bit integer, multiply/divide, atomics if used, compressed 16-bit instructions, and `fence.i`).
* **System & privileged instructions (for BIOS/OS work):** `ecall`, `mret`, `wfi`, CSR instructions (`csrr`, `csrw`, `csrsi`, `csrci`, `csrrw`, etc.), standard M-mode CSR names (`mstatus`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`), Hazard3 `Xh3irq` CSRs, and architectural hint encodings (e.g., Hazard3 `h3.unblock` / `slt x0, x0, x1`).
* **Width control:** Ability to suppress compressed (`C`) encodings over a region where hardware requires fixed 4-byte instructions (e.g., the 256-byte-aligned vectored `mtvec` table).
* **Standard pseudoinstructions:** `li`, `la`, `mv`, `j`, `call`, `ret`, `not`, `neg`, branch helpers (`beqz`, `bnez`, `bltz`, `bgez`, `blez`, `bgtz`, `bgt`, `ble`, `bgtu`, `bleu`), etc., keeping standard RISC-V mnemonic syntax and operand order.

### 2.2 Syntax Convention (`@` Sigil), Constants & Multi-Pass Resolution
* **`@` sigil (outer layer only):** All Midway directives and builtins in the outer assembly/layout layer begin with `@` (`@start`, `@end`, `@align`, `@norvc`, `@u8`, `@i8`, `@u16`, `@i16`, `@u32`, `@i32`, `@text`, `@fill`, `@const`, `@placeable`, `@place`, `@displace`, `@tmpl`, `@inst`, `@use`, `@crc32`, `@output`, `@import`, `@pc`, plus Phase 2 `@fn`, `@asm_fn`, `@struct`, `@type`, `@static`, `@sizeof`, `@alignof`). Inside `@fn`, **zero `@` sigils appear**—all keywords and builtins (`let`, `const`, `static`, `sizeof`, `alignof`, `zext`, `sext`, `trunc`, `bitcast`, `ptr_to_u32`, `u32_to_ptr`) are bare.
* **Distinct scopes vs. labels:**
  * **Scopes (`foo { ... }`)** are strictly namespaces and/or layout regions (layout scopes expose `::start`, `::end`, `::size`, and inner symbols)—they are **not** implicitly integer addresses.
  * **Labels (`label:`)** are point addresses in the byte stream.
  * Prefix naming is used uniformly across outer constructs (`foo { ... }`, `code @placeable { ... }`, `s @place code`, `d @displace tramp`, `bios @import "bios.mw"`, `alias @use foo::bar`).
* **Assembly-time constants (`@const`) & basic expressions:**
  * Non-layout-generating compile/assembly-time constants intermixed with code/data inside scopes (e.g., `@const x = 10 + @pc`, accessible outside as `foo::x`).
  * Supports integer arithmetic (`+`, `-`, `*`, `/`), bitwise operators (`&`, `|`, `^`, `~`, `<<`, `>>`), unary negation, parentheses, and symbol/scope math (`end - start`, `BASE + OFFSET`).
  * **Optional `: Type` (Go-style):** `@const X = <expr>` is an untyped compile-time integer (Phase 1 & Phase 2; inside `@fn`, it behaves like an untyped integer literal that adopts contextual type with compile-time range checking). In Phase 2, `@const P: Type = <expr>` allows explicitly typed constants (including pointers).
  * **Pass-resolution tiers:**
    * *Pure constants* (literals, ops, other pure `@const`s, and `@sizeof(Struct)` in Phase 2): valid everywhere, including Pass-0 `@struct`/`@static` array bounds.
    * *Layout constants* (involving `@pc`, `::start`, `::end`, `::size`): valid in Pass-1/Pass-2 outer assembly and inside `@fn` expressions; layout-affecting directives (`@start`, `@end`, `@align`, `@fill` count) require Pass-1-resolvable values (constants and backward references only).
* **Hierarchical lexical scopes:** Every `{ ... }` layout block is also a lexical namespace. Pass 1 records every symbol under its fully qualified scope path; Pass 2 resolves unqualified names by walking outward up the active scope stack, ensuring stable forward-reference shadowing. Anonymous `{ ... }` scopes hide their inner names from outside.
* **Deterministic convergence:** Variable-width `RV32IMAC` instructions and multi-instruction pseudos (`li`, `la`, `call`) must not oscillate in size across passes.

### 2.3 Scoped-Block Memory Layout, `@placeable`, `@place`, `@displace`, `@tmpl`/`@inst` & Virtual Regions
Instead of point-wise global `*=` cursors, memory layout is structured around explicit, unambiguous scope kinds:
* **Namespaces, anchored scopes, `@placeable` scopes, and inline child scopes:**
  * **Namespace:** Every `.mw` file/module and any top-level or namespace-nested `{ ... }` without `@start` or `@placeable`. Pure container for declarations (`@const`, `@struct`, `@type`, `@tmpl`, `@use`, anchored scopes, `@placeable` scopes, nested namespaces); has no `pc` and emits no bytes directly.
  * **Anchored scope:** A top-level or namespace-nested scope whose first statement is `@start <expr>`. Within an anchored scope, inline children lay out contiguously, explicit `@start`/`@end` gaps zero-fill, and sibling overlap / `end < start` / containment violations are fatal errors. Independent anchored scopes occupy independent address spaces and may appear in any order or overlap freely.
  * **`@placeable` scope (`name @placeable { ... }`):** A location-agnostic layout unit whose address is pending until anchored via `@place`. Cannot contain `@start`, `@end`, or nested `@placeable` declarations. Unplaced `@placeable` scopes are skipped, and referencing into an unplaced `@placeable` from an anchored/emitted scope is a Pass-2 fatal error.
* **Optional `@start`, `@end`, and `@align`:**
  * Every anchored (or placed) layout scope exposes `::start`, `::end`, and `::size` (defaulting to the enclosing `pc` before and after its content).
  * Optional `@start <expr>` (first statement) sets the base address of a top-level/namespace-nested anchored scope, or zero-pads forward to `<expr>` within an enclosing anchored scope. Optional `@end <expr>` (last statement, anchored scopes only) zero-pads trailing space up to `<expr>` and enforces an automatic overflow check (`pc <= end`).
  * `@align <n>` aligns `pc` to arbitrary power-of-two boundaries (2, 4, 16, 256 bytes, etc.), including RISC-V instruction alignment when code follows intermingled odd-length data.
* **`@place` (binds address of a `@placeable`, preserves lexical path):**
  * `@place <placeable_scope>` (or `alias @place <placeable_scope>`) pulls a `@placeable` scope into the enclosing layout scope at the current `pc` (anchoring it if the enclosing scope is anchored, or composing it into a larger `@placeable` otherwise).
  * A `@placeable` scope may be `@place`d **at most once**. Referring through its original lexical path (`strings::code::len`) or through an optional placed alias (`app::s::len`) resolves to the **same** addresses.
* **Path-based `@displace` (embedding an anchored scope in another coordinate system):**
  * `@displace <anchored_scope>` (or `d @displace <anchored_scope>`) emits an anchored scope's bytes physically at the enclosing scope's current `pc` with no padding, while assembling its code and internal references as if starting at its declared `@start` (**logical** address). Repeatable any number of times.
  * **Uniform path-offset rule (arbitrary nesting depth, no view-adapter keywords):** Every path `root::c1::...::sym` resolves by starting at `root::start` and adding relative byte offsets along the path. Referring through a scope's **original path** (`tramp::start`) yields its **logical** address; referring through a **`@displace`d alias** (`dos::d_tramp::start`, `file::d_dos::d_tramp::start`) yields its **effective** (staged) address in the enclosing coordinate system. Invalid "outer staged / inner deployed" combinations are structurally unexpressible. Only overtly location-bearing symbols (`::start`, `::end`, labels, `@static`, `@fn`/`@asm_fn`, nested scopes) shift across `@displace` edges; `::size` and `@const`s never shift.
* **Templates (`@tmpl`) & non-scoping instantiation (`@inst`):**
  * `@tmpl name(p1, p2, ...) { ... }` defines a parameterized block of valid statements (accepting integer/string/scope arguments), instantiated in any outer scope via `@inst name(arg1, arg2)`.
  * Unlike syntactic token macros (C `#define` / `gas` `.macro`), `@tmpl` cannot splice arbitrary unbalanced syntax; unlike v0.3, `@inst` does **not** implicitly create a scope (wrap in `hdr { @inst ... }` when a scope is wanted). Free identifiers inside `@tmpl` resolve lexically in the template's definition scope (hermetic), while emitted declarations land in the instantiating scope.
* **Symbol aliasing & re-exporting (`@use`):**
  * `@use code::len`, `alias @use code::len`, or `@use code::*` exposes symbols from inner scopes (such as a module's `code @placeable` and `ram @placeable` blocks) directly in the enclosing namespace, preserving their exact symbol kind without forcing callers to know internal placement boundaries. `@use` is a compile-time alias, not a reference.
* **Virtual / unemitted regions (BSS, VRAM, DPRAM, MMIO):**
  * Defining an anchored scope does **not** automatically emit it into an output file. Top-level or namespace-nested anchored scopes omitted from `@output` (e.g., `vram` at `0x2007_2000`, BIOS `dpram` at `0x5010_0000`, Scratchpad Banks 8/9, or tail `bss` starting at `app::end`) act as zero-cost virtual regions with full label, `@const`, `@static`, `@place`, and overflow-check support.
* **Anonymous emitted data & post-assembly `@crc32`:**
  * Emit unnamed typed values directly into the byte stream via `@u8`, `@i8`, `@u16`, `@i16`, `@u32`, `@i32` (replacing `@byte`/`@word`), plus strings and zero-fill/padding.
  * **`@crc32 <scope[, scope2, ...]>`:** Fixed 4-byte data directive emitting the IEEE 802.3 CRC-32 of one or more emitted scopes, usable anywhere (including inside a `@tmpl`). Works via **reserve + patch-later** with zero extra disk reads:
    1. Pass 1 advances `pc += 4` and marks target scope(s) for CRC tracking (rejecting self-referential or nested CRCs).
    2. Pass 2 writes 4 placeholder zero bytes, records `{ patch_file_offset, target_scopes }` in a small fixup list, and feeds bytes emitted for tracked scopes into running 4-byte CRC accumulators.
    3. At the end of Pass 2, Midway seeks to each `patch_file_offset` and overwrites the 4 bytes with the finalized CRC-32.
* **Streaming note for `@place`/`@displace`/`@inst`:** On `OAFS`, Midway records each scope's and `@tmpl`'s `(file_id, file_offset)` during initial scan and seeks/re-streams the source inline when `@place`, `@displace`, or `@inst` is encountered (pushing a small parameter-binding frame for `@inst`), keeping RAM usage flat without an in-RAM AST.

### 2.4 Multi-File Composition (`@import`)
* **`name @import "<path>"` (hermetic, singleton per file, cycles permitted):** Top-level only. Loads the referenced `.mw` file as a namespace bound to `name` in the importing file (each module chooses its own local import names, and `::` inside any file refers to that file's own module root). Deduplicated by normalized path so diamond and cyclic `@import` graphs share one singleton module without duplicating code or symbols. Repeatable fragments or tables previously handled by `@inject` are expressed cleanly as `@tmpl`s in an `@import`ed module and spliced via `@inst`.
* *(Optional/future: binary inclusion such as `@incbin` for splicing raw assets like fonts or bitmaps directly into the output stream.)*

### 2.5 Format-Agnostic Output Packaging (`@output`)
Instead of hardcoding output format enums or header fields inside Midway, file formats are expressed **in-language** as bytes using `@tmpl`/`@inst`, nested `@displace`, `@crc32`, and virtual scopes:
* **Syntax shape:** `@output "<outfile>" <anchored_scope>`
* **One or more `@output` directives** may appear in a program, each writing the emitted bytes of a single anchored scope to `<outfile>` (e.g., emitting both a `.oasis32-boot` and a `.oasis32-exe` from the same build).
* **In-language Oasis32 formats:**
  * **DOS executables (`"OAEX"`) & boot images (`"OA32"`):** Expressed as whole-file `@tmpl`s instantiated via `@inst` inside an anchored scope at `@start 0`, emitting the header and `body @displace app` so `body::start` is the exact file offset and `app::start` is the RAM load address.
  * **Future multi-segment + loader-zeroed BSS formats:** Composed naturally from whole-file/segment `@tmpl`s that `@displace` each LOAD segment into the file scope (automatically yielding exact file offsets via the displaced alias's `::start`) while referencing unemitted virtual `bss` scopes' `::start`/`::size` in the segment table.
  * **Raw flat binary (e.g., BIOS Flash):** Simply `@output "bios.bin" flash`.
* **RP2350 `.uf2` packaging (host-only):** Because UF2 interleaves a 32-byte header and 224-byte trailer around every 256-byte slice of payload (requiring compile-time loops and byte-slicing) and is only ever needed on the host for USB BOOTSEL flashing (`rp2350-datasheet.pdf §5.5.2–§5.5.3, pp. 365–366, Table 469`), `.uf2` generation stays outside Midway—handled on the host by a small standalone packager (~30-line `bin2uf2.py`) or `picotool` consuming Midway's raw Flash binary.

---

## 3. Phase 2 — Embedded Structured Function & Type Layer

### 3.1 Whole-Program 3-Pass Streaming Compilation
No `.o` files, no `.h`/`.mw` split, and no forward declarations. Midway traverses the full DFS module graph in three streaming passes:
1. **Pass 0 (Index & signatures):** Walks all `@import`ed modules (deduplicated; cycles permitted), indexing scopes, `@placeable`s, `@tmpl`s, `@use` aliases, pure `@const`s, `@struct` layouts, `@type` aliases, `@static` types, and `@fn`/`@asm_fn` signatures—**skipping `@fn` bodies completely**.
2. **Pass 1 (Layout & sizing):** Lays out anchored scopes and `@place`d `@placeable`s, resolving `@start`/`@end`, `@align`, `@place`/`@displace`/`@inst`, layout `@const`s, and compiling `@fn` bodies to determine their exact instruction byte sizes (using fixed worst-case widths for unresolved forward references so sizes never oscillate).
3. **Pass 2 (Emission & `@crc32` patch):** Emits final machine code and static data directly to `@output` files, then patches `@crc32` fixups.
* **Inspectability:** An optional `--emit-asm` / disassembly debug flag can dump the expanded RV32 instructions generated for `@fn` bodies for on-machine inspection in `ed`.

### 3.2 Types, Conversions & Structs
Inside `@fn`, code is written in a structured, Rust-flavored LL(1) language with bare keywords (`let`, `const`, `if`, `else`, `while`, `for`, `return`):
* **Primitive types (RV32IMAC-native, every runtime value fits in one 32-bit register):**
  * Integers: `u8`, `i8`, `u16`, `i16`, `u32`, `i32` (no `f32`/`f64`, no `i64`/`u64` in v1).
  * `bool` (1 B, `0`/`1`, result of comparisons/logical ops), `void` (return type and untyped pointer `*void`).
  * Pointers (`*T`) and named **function-signature types** (e.g., `@type EntryFn = fn(u32, **u8) -> i32`) for function pointers / indirect calls (`jalr`).
* **No implicit conversions:** Operators require matching operand types. Explicit, semantically named conversion builtins make intent clear (`zext`, `sext`, `trunc`, `bitcast`, `ptr_to_u32`, `u32_to_ptr`). Untyped integer literals and untyped `@const`s adopt their contextual type with compile-time range checking.
* **Flat C-style structs (`@struct`):** Support primitive fields, pointers to primitives/structs, and fixed-size primitive arrays (with Pass-0 constant bounds), with natural C alignment (1/2/4 bytes). **Pass and return structs by pointer only** (no struct-by-value) so every runtime expression value remains a single 32-bit register.

### 3.3 The Data Triad & Symbol-Kind Contract Across the Boundary
Midway distinguishes three data/constant declarations cleanly:
* **`@u32 0xFF00`** (and `@u8`, `@i8`, `@u16`, `@i16`, `@i32`): Emit an anonymous value into the byte stream without introducing a named symbol.
* **`@static foo: u32 = 0xF00`**: Emit typed data into the byte stream *and* bind a typed name `foo` (or reserve typed storage in a virtual unemitted scope like `vram` or `bss`).
* **`@const foo = 0xF00`** (or `@const foo: u32 = 0xF00`): Compute a compile/assembly-time constant *without* emitting bytes.

Every non-local symbol has one of five unambiguous kinds across raw assembly and `@fn`:

| Outer Declaration | Symbol Kind | In **Raw Assembly** (outside `@fn`) | Inside **`@fn`** (typed Midway) |
| :--- | :--- | :--- | :--- |
| `foo { ... }` | **Scope** | Namespace / layout region (`foo.start`, `foo.size`, `foo.x`) | Namespace only (`foo.start`, `foo.x`, `foo.bar`). Not a value itself. |
| `@const x = 10 + @pc`<br>`foo::start`, `foo::size`, `dos::d_tramp::start` | **Compile/assembly-time constant** | Immediate integer (`li t0, x`, `@u32 x`) | **Read-only constant rvalue** (not assignable, cannot take `&x`). Untyped `@const` adopts contextual type; typed `@const` keeps its type. |
| `my_label:` *(raw label)* | **Raw address label** | Address (`la t0, my_label`, `j my_label`) | **`*void` read-only pointer** ("buyer beware"—requires explicit cast before dereferencing or arithmetic; never auto-dereferenced). |
| `@static count: u32 = 0`<br>`@static buf: u8[512]`<br>`@static ctrl: VideoCtrl` | **Typed static variable** | Its **address** (`la t0, count`, `la t0, vram.ctrl`) | **Typed mutable lvalue**: `count` reads/writes memory; `&count` yields `*u32`; `vram.ctrl.flags` accesses struct fields directly. |
| `@fn f(...) -> ...`<br>`@asm_fn g(...) -> ...` | **Typed function** | Entry-point **address** (`call f`, `la t0, f`) | **Callable function** (`f(...)` calls it; `f` as a value is a function pointer). |

### 3.4 Functions (`@fn`), Strict Boundaries & Intermingled Static Data
* **Structured control flow & stack locals:** Lexical scoping, automatic prologue/epilogue and stack locals, `if`/`else`, `while`, `for`, `return` (no `goto`, no jumping into or out of the middle of a function).
* **Opaque function boundaries:** Every `@fn` is usable only by calling its entry point under the standard RV32 ILP32 calling convention. Unlike layout scopes, `@fn` does **not** export internal labels, static data, or constants for outside dereferencing—anything shared belongs in an enclosing or nearby scope.
* **Intermingled & function-local static data:** Because Oasis32 SRAM is flat and unprotected (no MMU or per-page W^X), Midway does not force static data into distant `.rodata`/`.bss` sections:
  * **Adjacent to functions (module-local):** `@static` buffers, state variables, and tables may live right beside the `@fn`s that use them; Midway automatically re-aligns `pc` to a valid RISC-V instruction boundary (2- or 4-byte) before emitting the next function.
  * **Inside functions (private static data & inline string literals):** Functions may declare private local static data or inline string literals right where they are used. Midway queues these while emitting the function body and emits them immediately after the function's epilogue (`ret`) as a per-function literal/static pool—preserving both lexical and physical locality with zero runtime jump-over overhead.
  * **Flash vs. SRAM note:** In SRAM (DOS, tools, `itty`), mutable static data and code intermingle freely. In Flash builds (BIOS at `0x1000_0000`), only read-only data can live alongside code; mutable static state lives in virtual RAM scopes (USB DPRAM or Scratchpad Banks 8/9).

### 3.5 Raw Assembly Interop (`@asm_fn`, `ecall`, MMIO/`volatile`)
* **No embedded `asm()` inside `@fn`:** Prohibiting inline assembly avoids complex coupling between raw instructions and `@fn`'s stack frame, frame pointer, or temporary registers.
* **No `asm { ... }` wrapper needed outside `@fn`:** Everything outside `@fn` *is* already raw Midway assembly (`_start`, `mtvec_table`, IRQ/`ecall` trap wrappers, etc.).
* **Typed `@asm_fn` blocks:** Attach a Midway function signature directly to raw RV32 assembly (`@asm_fn name(a: u32) -> i32 { ...raw rv32... }`). Pass 0 records the signature; Pass 1/2 emit the label and assemble the body verbatim with no compiler prologue/epilogue, keeping signature and implementation glued together.
* **Bidirectional ILP32 calling contract:** `@fn` and raw assembly call each other freely whenever the assembly obeys standard RV32 ILP32 (`a0–a7` args, `a0` return, `ra` return address, 16-byte-aligned valid `sp`, callee-saved `s0–s11`/`sp`/`gp`/`tp`, caller-saved `t0–t6`/`a0–a7`/`ra`; `@fn` never assumes ownership of `mscratch` or privileged CSRs).
* **Syscalls (`ecall`) via `@asm_fn` wrappers (no compiler intrinsic):** BIOS and DOS syscalls are exposed through shared standard libraries (`bios.mw`, `dos.mw`). Single-return syscalls (~85% of BIOS, 100% of DOS) are 3-instruction `@asm_fn` wrappers (`li a7, ID; ecall; ret`) with zero register marshalling; multi-return BIOS syscalls (`a0–a5`, e.g., `BIOS_MOUSE_POS_READ`, `BIOS_TIME_US`) accept a `*Struct` or out-pointer and store `a1–a5` into it. On the callee side, single-return BIOS/DOS handlers are plain `@fn`s.
* **MMIO / `volatile` via `@asm_fn` (no `volatile` qualifier or builtin):** Userland rarely needs `volatile`. Where BIOS drivers or shared-memory code need guaranteed non-eliminated, non-hoisted, ordered accesses (MMIO polling loops, FIFOs, RP2350 APB write-flush reads), tiny 2-instruction `@asm_fn` helpers (`read_u32` / `write_u32`, etc.) act as opaque side-effecting calls—providing full `volatile` semantics even under future optimization with zero type-system complexity.

---

## 4. Expressiveness & Fit Across the Oasis32 Stack

| Oasis32 Layer | `@fn` Coverage | What Lives in Raw Assembly / `@asm_fn` | Practical Constraints |
| :--- | :--- | :--- | :--- |
| **DOS Utilities, Libraries, `itty`** | **~100%** | Thin `@asm_fn` `ecall` wrappers in `bios.mw` / `dos.mw`. | Runs in 392 KB TPA; initial 2×–3× codegen size vs. hand-tuned asm is comfortable. VM dispatch loops rewrite computed-goto as `switch` or function-pointer tables. |
| **Oasis32 DOS (`disks/dos/`)** | **~98%** | Stack-switching `dos_exe_invoke` shim, `fence.i`, VRAM boot trampoline entry/exit (`sp` switch + jump). (`dos_ecall_handler` fits ILP32 naturally since `a7` is the 8th arg register.) | Resident DOS must fit in its **64 KB** budget (`0x2000_0000–0x2000_FFFF`), so codegen compactness matters more here than in user tools. |
| **Oasis32 BIOS (`internal/bios/`)** | **~95%** | Reset `_start` (no valid `sp`), vectored `mtvec` table (uncompressed 4-byte `j` entries), IRQ & `ecall` trap wrappers (`mscratch` swap, 16-GPR save/restore, `mret`), CSR/hint helpers, and potentially Core 1's hot scanline loop. | Core 1's HSTX scanline compositor has a hard **31.75 µs (~4,000 cycle)** budget; unoptimized codegen may not meet timing there. Uses virtual RAM scopes for USB DPRAM and Scratchpad Banks 8/9. |

---

## 5. On-Machine Resource, I/O & Diagnostic Requirements

* **392 KB TPA budget (`0x2001_0000–0x2007_1FFF`) & multi-stage chaining option:**
  * Phase 1 (assembler core): ~25–45 KB code + tables, leaving ~320+ KB for symbols and buffers.
  * Phase 2 (unified single executable): ~85–105 KB combined code + tables, leaving **~280 KB** free for symbol/type/struct tables and current-function locals (even 4,000 symbols at ~32–48 bytes each is ~128–192 KB).
  * **Chained-executable escape valve (`mwc` -> Phase-1 backend):** If combined memory ever gets tight—or simply for cleaner modularity and inspectable output—the single user-facing compiler (`mwc`) does not have to stay one monolithic executable in RAM. It can lower `.mw` into an intermediate pure Phase-1 Midway file (all `@fn`/`@struct`/`@static` lowered to raw assembly, e.g., `/tmp/foo.minmw`) and chain-invoke the Phase-1 assembler executable via DOS command/response queuing (`/tmp/cmdqueue`). This gives each stage the full 392 KB TPA and provides an inspectable intermediate assembly artifact for free, while keeping the language and user-facing workflow completely unified.
* **Streaming inputs larger than RAM (`OAFS`):** Source files may exceed 392 KB; Midway streams source files from `OAFS` across passes rather than holding full source text or a whole-program AST in RAM.
  * *`OAFS` streaming fit:* `OAFS` v1's doubly-linked blocks embed `next_lba` in every 512 B sector (496 B payload), so sequential multi-pass streaming incurs zero separate table lookups (no FAT migration needed). At 12.60 MHz SPI0 (~0.5–0.7 ms/sector, ~700–950 KB/s), streaming 256 KB takes ~0.3 s and 1 MB (~30k lines) takes ~1.2–1.5 s per pass.
* **Buffered I/O (`lib/bufio`) & `oafs_disk` invariant:** Because `oafs_file_read`/`oafs_file_write` are strictly write-through over a single 512 B `sector_buf` per `oafs_disk`, Midway should use a shared buffered I/O library (`lib/bufio`) with 1–4 KB RAM buffers per open stream to avoid sector-cache thrashing and per-byte SD flushes. Always share **one `oafs_disk`** per writable volume across multiple `oafs_file` streams—never open two `oafs_disk` contexts on the same writable volume, as their cached superblocks would diverge on allocation.
* **Clear diagnostics:** Report file name, line number, and concise error messages for syntax errors, type mismatches, undefined symbols, out-of-range branches/immediates, and invalid layout overlaps/overflows.

---

## 6. Development, Verification & Bootstrapping Strategy

Following the spec-first discipline proven on `itty`, augmented with an independent ISA oracle and a self-hosting bootstrap path:

1. **Spec first**, then **data-driven compliance tests** (Phase 1: `.mw` assembly snippets -> expected hex bytes + negative error cases; Phase 2: `.mw` programs -> run binary -> expected output/exit code).
2. **Python reference implementation (host):** Built in Phase 1 (~600–1,000 lines for the assembler core), then extended with Phase 2 (`@fn`/`@struct`/`@type`/`@static`).
   * **GNU `gas` as ISA oracle (Phase 1):** Verify RV32IMAC instruction encodings, scrambled `RV32C` bit-fields, `lui`/`auipc` + `addi` `+0x800` rounding, and branch/jump ranges bit-for-bit against host `riscv32-unknown-elf-as` so spec-reading bugs cannot propagate into both implementations.
   * **Host cross-compiler & self-hosting bootstrap:** The Python Midway implementation is immediately a working host-side cross-assembler and cross-compiler for Oasis32. Once Phase 1 & Phase 2 stabilize in Python, **the native Oasis32 Midway compiler can be written in Midway itself**, cross-compiled on the host with Python Midway, deployed as an `"OAEX"` on Oasis32, and then self-hosted (compiling itself on Oasis32).
3. **Pure-module unit testing:** Decompose pure components (lexer, expression evaluator, symbol table, RV32 encoders, CRC-32) for fast RAM-only unit tests (`disks/test_suite`) alongside end-to-end compliance tests.

---

## 7. Optional Future Extension: `@constfn`

Not required for v1, but worth keeping the grammar clean for: **pure functional, compile/assembly-time functions** (e.g., `@constfn align_up(x, n) -> (x + n - 1) & ~(n - 1)`) to capture reusable constant math without syntactic macros.
* **Callable from both layers:** Invocable from outer assembly-time expressions (`@const`, `start =`, `@u32`, etc.) *and* from inside `@fn` bodies—when called inside `@fn`, all arguments must be compile-time resolvable (no runtime variables).
* **Namespace separation:** Outer-layer builtins use `@` (`@pc`, `@sizeof`, `@alignof`), while inside `@fn` all keywords and builtins are bare; user-defined `@constfn` calls use bare names in both layers.
* **Open design point:** Whether `@constfn` parameters/returns are untyped compile-time integers, optionally typed (like `@const`), or require Midway types.

---

## 8. Syntax Decisions (Checkpoint)

### 8.1 Decided — Phase 1 (Shared Lexical & Outer Assembler Layer)
1. **Comments & terminators:** `//` line comments and `/* ... */` block comments everywhere. Outer assembly statements are newline-terminated (optional `;` for multiple items on one line); inner `@fn` statements are `;`-terminated (newline-insensitive).
2. **Encoding, literals & data directives:**
   * `.mw` source files use **CP437** encoding.
   * Numeric literals (decimal, hex, binary) and string literals (including escape sequences) follow **`itty`'s** syntax; char literals follow the same escape rules with `\'` instead of `\"`.
   * Anonymous numeric data: `@u8`, `@i8`, `@u16`, `@i16`, `@u32`, `@i32` (numeric values only).
   * Anonymous string data: `@text "..."` (no `@textz`; users include `\0` explicitly when NUL termination is wanted).
   * Zero-fill / space reservation: `@fill <count>, <byte>` (e.g., `@fill 500, 0`).
3. **Scope bounds:** `@start <expr>` and `@end <expr>` (consistent `@` prefix across all outer directives; `foo::start`, `foo::end`, `foo::size` remain compile-time scope properties).
4. **Width control (`RV32C` suppression):** Block-scoped `@norvc { ... }` (auto-restores on `}`; does not create a lexical scope).
5. **Scoped path separator:** **`::`** for all compile-time scope paths and properties (`foo::bar`, `foo::start`, `file::d_dos::d_tramp::start`, `strings::len(...)`, `bios::vram::ctrl`) and **`.`** strictly for runtime struct fields (`bios::vram::ctrl.flags`, `p.next`).
6. **`@tmpl` & `@inst`:** Untyped parameters (`@tmpl oaex_file(app, entry)`), checked at `@inst` instantiation; accepts integer expressions, strings, and scope references. `@inst` splices directly into the enclosing scope without implicitly creating a scope, with lexical free-variable lookup in the template's definition scope.
7. **Scopes, `@placeable`, `@place`, `@displace`, `@import`, `@use`:** Files and non-`@start` outer `{ ... }` blocks are pure namespaces; `@placeable` marks relocatable layout units anchored at most once via `[alias] @place`; `[alias] @displace` embeds anchored scopes with path-based coordinate systems (no `::deployed`/`::staged`); `name @import "<path>"` is hermetic, deduplicated, and allows cycles (replacing `@inject`); `@use` aliases/re-exports symbols across scope boundaries preserving symbol kind.
8. **RISC-V instructions:** Standard `gas` operand order and ABI/x register names (`addi rd, rs1, imm`, `lw rd, offset(rs1)`), supporting full assembly-time expressions including parenthesized expressions (`(BASE + 4)(s0)`, `addi t0, t1, (A + B) * 2`).

### 8.2 Decided — Phase 2 (Embedded Function & Type Layer)
1. **Type spelling:** Prefix pointers (`*u8`, `**u8`, `*VideoCtrl`), Rust fixed-size arrays (`[u8; 512]`, `[u8; _]` for length-inferred string arrays), and omitted return type for void functions (`@fn init(x: u32) { ... }`; `void` used only for `*void`).
2. **`@struct` & `@static`:**
   * `@struct` fields are comma-separated (trailing comma allowed): `@struct DirEntry { name: [u8; 32], size: u32, flags: u8 }`.
   * `@static` keeps byte arrays vs. pointers explicit (`@static msg: [u8; _] = "hi\0"` emits bytes inline; `@static p: *u8 = ...` emits a 4-byte pointer). Omitted initializers zero-fill in emitted scopes and reserve space in virtual scopes.
   * Struct initializers: spec both **default field initializers in `@struct` definitions** and **struct instance literals** (Rust-style) upfront, even if implemented incrementally.
3. **Statements & control flow inside `@fn`:**
   * `let` is **mutable by default** (`const` for compile-time constants); `: Type` is optional when the RHS has a concrete type, required for untyped literals/constants.
   * Conditionals & loops: `if`/`else`, `while`, `loop`, `break`/`continue`, **C-style `for`** (`for let i: u32 = 0; i < n; i += 1 { ... }`), compound assignment (`+=`, `-=`, `&=`, `|=`, `^=`, `<<=`, `>>=`; no `++`/`--`), and **non-fallthrough integer `match`** (`match expr { 0 => { ... }, _ => { ... } }`).

4. **Pointers, arrays, indexing, `null`, and struct field access:**
   * Auto-deref `.` on single-level struct pointers (`p.field` works for both struct lvalues and `*Struct`; no `->` operator).
   * Fixed-size arrays (`[T; N]`, whether `@static`, struct field, or stack `let`) evaluate to a non-assignable `*T` rvalue pointer to element 0 in expressions (allowing `buf[i]` and passing `buf` directly as `*T`), while `sizeof(buf)` returns the full array byte size (`N * sizeof(T)`).
   * Pointer indexing (`p[i]`) and arithmetic (`p + off`, `p - off`, `p += off`) accept `u32`, `i32`, or untyped integer literals, automatically scaled by `sizeof(T)` (`*void` cannot be indexed/offset). `p1 - p2` (same `*T`) yields `i32` element difference.
   * Untyped `null` pointer literal (value `0`) adopting any `*T` or function-pointer type, supporting `==` / `!=`.
5. **Operators & conversion builtins (bare inside `@fn`):**
   * Short-circuiting `&&` / `||` and logical `!` on `bool`; bitwise `~` on integers.
   * Target-type-first conversion builtins: `zext(T, x)`, `sext(T, x)`, `trunc(T, x)`, `bitcast(T, x)` (same-width int/pointer/fn-ptr reinterpret), `ptr_to_u32(p)`, `u32_to_ptr(T, addr)`.
6. **Function-local static data & string literals inside `@fn`:**
   * String literals inside `@fn` evaluate to `*u8` pointing to a **NUL-terminated** CP437 byte sequence in the function's tail pool (no cross-function deduplication in v1; outer `@text` stays raw bytes with no auto-NUL).
   * Function-local static storage uses bare `static` inside `@fn` (matching bare `let` and `const`, with zero `@` sigils inside `@fn`).

*(All §8 syntax questions are now resolved.)*

---

## 9. Architectural Decisions & Implementation Planning Notes

* **No language-level stack unwinding (settled):** Midway does not support exceptions or stack unwinding. Programs use explicit return codes, plus a future `DOS_SYS_EXIT(code)` syscall for clean fatal aborts from deeply nested callers (such as recursive-descent parsers).
* **`RV32C` & pseudo-instruction relaxation (planning note):** The spec allows **monotonic shrinking** (start pessimistic on Pass 1, only shrink in subsequent pass(es) until fixed point, guaranteeing convergence without oscillation). Implementation may start with fixed pessimistic widths on forward references for v1 and enable monotonic shrinking later without changing the language.
* **Codegen optimization (planning note):** Code size matters (especially for DOS's 64 KB budget), so the end goal is a reasonably compact code generator (e.g., a small `t0–t5` expression register stack spilling only on overflow/calls, pinning hot non-address-taken locals in `s1–s9`, and basic local optimizations). Implementation may start with a simpler stack-oriented evaluator in v1 as long as it leaves the door open—and because MMIO/`volatile` already uses opaque `@asm_fn` calls, future optimizations remain safe.
* **`OAFS` in-place `@crc32` patching (implementation detail):** Does not affect the language spec; if `OAFS` needs a helper for seeking back and overwriting 4 bytes in place at Pass-2 `@crc32` fixup offsets (or temp buffering), we will add it at implementation time.
