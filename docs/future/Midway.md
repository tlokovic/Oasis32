# Midway (`.mw`) — Medium-Level Language Vision & Open Questions

**Role:** A statically typed, `RV32IMAC`-targeted "medium-level language" for Oasis32 that sits halfway between raw RISC-V assembly and C. Designed to run natively under Oasis32 DOS as part of the self-hosted toolchain alongside the Oasm assembler (see [`Oasm.md`](Oasm.md)).

---

## 1. Motivation & Goal

Oasis32's BIOS, DOS, utilities, and `itty` were all written in raw RISC-V assembly cross-assembled from a host. While `itty` provides a high-level, garbage-collected language on Oasis32, systems and performance-sensitive software still need direct control over Oasis32's flat memory map, BIOS/DOS ABIs, and binary layout—without the tedium and error-proneness of hand-managing stack frames, register spills, and branch labels.

**Goal:** Provide a small, predictable, self-hostable language that:
* Keeps **memory layout explicit** (scoped-block whole-program layout, no linker, no ELF, no `malloc` or hidden runtime).
* Makes **function bodies structured and typed** (lexical scoping, stack locals, static primitive types, structured loops/conditionals, automatic RV32 ILP32 calling convention).
* Interoperates seamlessly with **raw RISC-V assembly** at the program-stream level so the entire Oasis32 stack—including OS and BIOS code—is in reach.

---

## 2. Core Architectural Approach

### 2.1 Two-Stage Pipeline (`Midway -> Oasm`)
Midway compiles `.mw` source into Oasm assembly text (`.oasm`) and delegates instruction encoding, multi-pass address resolution, scoped-block / `place` / `tmpl` / `displace` / `.crc32` / `output` layout, and binary emission to Oasm ([`Oasm.md`](Oasm.md)).

* **Whole-program compilation (no `.o` files, no `.h`/`.mw` split, no forward declarations):** Midway traverses the full program in two streaming passes over the DFS module graph:
  1. **Pass 0 (Signature & symbol scan):** Walks all imported/injected files, records constants, global data types, and function/`asm` signatures, and skips function bodies.
  2. **Pass 1 (Codegen):** Walks the same DFS order and emits `.oasm` one function at a time with full whole-program type knowledge.
* **Small, streaming compiler:** RAM holds only the global symbol/signature table, visited-import set, and the current function's locals—no whole-program AST is required in the 392 KB TPA.
* **Inspectable output:** Generated `.oasm` files can be read directly on Oasis32 (e.g., in `ed`) to debug codegen or inspect generated instruction sequences.

### 2.2 Outer Layer: Scoped-Block Layout & Program Stream
Outside of functions, `.mw` uses Oasm's **scoped-block layout model** ([`Oasm.md`](Oasm.md#23-scoped-block-memory-layout-place-displace--virtual-regions)):
* **Hierarchical layout blocks & lexical namespaces:** Every `{ ... }` block is both a layout region (with optional `start = <expr>`, `end = <expr>`, `align`, `.start`/`.end`/`.size`, and assembly-time variables like `x = 10 + pc()`) and a lexical namespace (`foo.bar`). Anonymous `{ ... }` blocks hide inner names.
* **Anchored vs. floating scopes & singleton `place`:**
  * Libraries define top-level **floating scopes** (no `start`), while the entry module anchors memory regions (`app: { start = 0x2001_0000; ... }`) and pulls floating scopes in via **`place`** (at most once).
  * `place` binds a floating scope's address **without changing its lexical path**, so libraries can reference each other by fixed module paths (`strings.len`) independently of final memory layout. Unplaced floating scopes are simply not emitted.
* **1-level `displace`:** Stages an anchored scope physically inside another scope while assembling it for its logical `start`, exposing `<scope>.logical.*` and `<scope>.effective.*` outside (bare names inside the displaced scope resolve to logical addresses).
* **Virtual / unemitted regions:** Top-level anchored scopes omitted from `output` (such as `vram` at `0x2007_2000`, BIOS `dpram` at `0x5010_0000`, or tail `bss`) incur zero emitted bytes and zero runtime cost, while providing typed symbols, assembly-time variables, and compile-time size/overflow checks.
* **Explicit, format-agnostic `output` block:** A single `output "<outfile>" { <scope1>; ... }` block concatenates the listed anchored scopes back-to-back into the final binary. File formats (`"OAEX"`, `"OA32"`, and future multi-segment + loader-zeroed BSS formats) are expressed in-language via reusable `tmpl`s and `.crc32` rather than hardcoded in Oasm.
* **Multi-file composition (`import` and `inject`):** `import "foo.mw"` for at-most-once DFS module loading (deduplicated by normalized path), and `inject "bar.inj"` for verbatim splicing right at the current position. *(Midway performs `import`/`inject` traversal itself for `.mw` sources during Pass 0 and Pass 1 and emits a flattened `.oasm` stream; Oasm provides the same directives for standalone `.oasm` assembly.)*
* Static/persistent ("heap") data and functions are emitted directly inside their enclosing block at the current `pc`. The programmer remains explicitly aware of Oasis32's memory map and BIOS/DOS constraints.

### 2.3 Inner Layer: Structured, Statically Typed Functions
Inside a function, code is written in a structured, Rust-flavored LL(1) language (`fn`, `struct`, `type`, `let`, `name: Type`) rather than raw instructions:
* **Primitive types (RV32IMAC-native, every value fits in one 32-bit register):**
  * Integers: `u8`, `i8`, `u16`, `i16`, `u32`, `i32` (no `f32`/`f64`, no `i64`/`u64` in v1).
  * `bool` (1 B, `0`/`1`, result of comparisons/logical ops), `void` (return type / untyped pointer).
  * Pointers (`*T`) and named **function-signature types** (e.g., `type EntryFn = fn(u32, **u8) -> i32`) for function pointers / indirect calls (`jalr`).
* **No implicit conversions:** Operators require matching operand types. Explicit, semantically named conversion builtins make intent clear (`zext`, `sext`, `trunc`, same-width `as_signed`/`as_unsigned` or `bitcast`, and `ptr_to_u32`/`u32_to_ptr`). Untyped integer literals adopt their contextual type with compile-time range checking.
* **Flat C-style structs:** Support primitive fields, pointers to primitives/structs, and fixed-size primitive arrays, with natural C alignment (1/2/4 bytes). **Pass and return structs by pointer only** (no struct-by-value) so every runtime expression value remains a single 32-bit register.
* **Lexical scoping and automatic stack locals:** The compiler manages prologue/epilogue, stack frame layout, and local variable storage.
* **Structured control flow:** `if`/`else`, `while`, `for`, `return` (no `goto`, no jumping into or out of the middle of a function).
* **Strict function boundaries (opaque from outside):** Every Midway function is a distinct region of instructions usable only by calling its entry point under the standard RV32 ILP32 calling convention. Unlike layout scopes, a Midway function does **not** export internal labels, static data, or assembly-time variables for outside dereferencing—anything shared with other code belongs in an enclosing or nearby scope. (This also lets Pass 0 skip function bodies completely.)

### 2.4 Raw Assembly Interop (Top-Level Only)
To handle low-level patterns that do not fit standard-ABI functions without bloating Midway's core language:
* **No embedded `asm()` inside Midway functions.** Prohibiting inline assembly avoids complex coupling between raw instructions and Midway's stack frame, frame pointer, or temporary register allocation.
* **Two top-level forms allowed anywhere in the program stream outside Midway functions:**
  1. **Typed `asm fn` blocks** (the common case): Attach a Midway function signature directly to a raw assembly block. Pass 0 records the signature; Pass 1 emits the label and passes the body verbatim to `.oasm` (no compiler prologue/epilogue), keeping signature and implementation glued together.
  2. **Plain `asm { ... }` + optional `extern` declarations** (for non-callable blocks like `_start`, `mtvec_table`, IRQ wrappers, or multi-label blocks): Midway passes the block verbatim and uses `extern` declarations for any labels Midway code needs to call or reference by type.
* **Bidirectional calling contract:** Midway functions can call `asm` routines and `asm` code can call Midway functions whenever the `asm` routine obeys the standard RV32 ILP32 ABI:
  * Arguments in `a0–a7`, return value in `a0`, return address in `ra`.
  * `sp` is valid and 16-byte aligned on entry; callee-saved registers (`s0–s11`, `sp`, `gp`, `tp`) are preserved; caller-saved registers (`t0–t6`, `a0–a7`, `ra`) may be clobbered.
  * Midway functions never assume ownership of `mscratch` or privileged CSRs.
  * Midway and `asm` blocks share the same hierarchical scoped symbol namespace.
* **Syscalls (`ecall`) via `asm fn` wrappers (no compiler intrinsic):** BIOS and DOS syscalls are exposed through shared standard libraries (`bios.mw`, `dos.mw`) using typed `asm fn` wrappers rather than a dedicated `ecall` intrinsic. Single-return syscalls (~85% of BIOS, 100% of DOS) are 3-instruction wrappers (`li a7, ID; ecall; ret`) with zero register marshalling; multi-return BIOS syscalls (`a0–a5`, e.g., `BIOS_MOUSE_POS_READ`, `BIOS_TIME_US`) accept a `*Struct` or out-pointer and store `a1–a5` into it. On the callee side, single-return BIOS/DOS handlers are plain Midway functions.
* **MMIO / `volatile` via `asm fn` (no `volatile` qualifier or builtin):** Userland rarely needs `volatile` (hardware I/O goes through BIOS `ecall`s). Where BIOS drivers or shared-memory code need guaranteed non-eliminated, non-hoisted, ordered accesses (e.g., MMIO polling loops, FIFOs, RP2350 APB write-flush reads), tiny 2-instruction `asm fn` helpers (`read_u32` / `write_u32`, etc.) act as opaque side-effecting calls—providing full `volatile` semantics even under future optimization with zero type-system or compiler complexity.

### 2.5 Intermingled & Function-Local Static ("Heap") Data
Because Oasis32 user RAM is flat and unprotected (no MMU or per-page W^X), Midway does not force static data into distant `.rodata`/`.bss` sections:
* **Adjacent to functions (module-local):** Static buffers, state variables, and lookup tables may be declared directly beside the functions that use them in the program stream. Midway/Oasm automatically re-aligns `pc` to a valid RISC-V instruction boundary (2- or 4-byte) before emitting the next function.
* **Inside functions (private, lexically scoped static data & inline string literals):** Functions may declare their own local static data or inline string literals right where they are used; these are strictly private to the function (not referenceable from outside). Midway can queue these declarations while emitting the function body and emit them immediately after the function's epilogue (`ret`) as a per-function literal/static pool—preserving both lexical and physical locality with zero runtime jump-over overhead.
* **Flash vs. SRAM note:** In SRAM (DOS, tools, `itty`), mutable static data and code intermingle freely. In Flash builds (BIOS at `0x1000_0000`), only read-only data can live alongside code; mutable static state must still be mapped to writable RAM (e.g., USB DPRAM or Scratchpad Banks 8/9).

---

## 3. Expressiveness & Fit Across the Oasis32 Stack

Restricting Midway functions to structured control flow and standard ILP32 ABI trades some micro-level assembly expressiveness/efficiency for simplicity—without blocking any major part of Oasis32:

| Oasis32 Layer | Midway Coverage | What Lives in Top-Level `asm` | Practical Constraints |
| :--- | :--- | :--- | :--- |
| **DOS Utilities, Libraries, `itty`** | **~100%** | Thin `asm fn` `ecall` wrappers in `bios.mw` / `dos.mw`. | Runs in 392 KB TPA; initial 2×–3× codegen size vs. hand-tuned asm is comfortable. VM dispatch loops rewrite computed-goto as `switch` or function-pointer tables. |
| **Oasis32 DOS (`disks/dos/`)** | **~98%** | Stack-switching `dos_exe_invoke` shim, `fence.i`, VRAM boot trampoline entry/exit (`sp` switch + jump). (`dos_ecall_handler` fits ILP32 naturally since `a7` is the 8th arg register.) | Resident DOS must fit in its **64 KB** budget (`0x2000_0000–0x2000_FFFF`), so codegen compactness matters more here than in user tools. |
| **Oasis32 BIOS (`internal/bios/`)** | **~95%** | Reset `_start` (no valid `sp`), vectored `mtvec` table (uncompressed 4-byte `j` entries), IRQ & `ecall` trap wrappers (`mscratch` swap, 16-GPR save/restore, `mret`), CSR/hint helpers, and potentially Core 1's hot scanline loop. | Core 1's HSTX scanline compositor has a hard **31.75 µs (~4,000 cycle)** budget; unoptimized codegen may not meet timing there. Requires unemitted/fixed-address symbols for USB DPRAM and Scratchpad Banks 8/9. |

---

## 4. Development, Verification & Bootstrapping Strategy

Following the spec-first discipline proven on `itty`, with an added bootstrapping advantage:

1. **Spec -> data-driven compliance tests -> Python reference compiler:** Every language feature is specified first, covered by executable compliance tests (`.mw` -> Oasm -> run -> verify output/exit code), and implemented in a host Python reference compiler that emits `.oasm` for Oasm.
2. **Host cross-compiler & self-hosting bootstrap:** Unlike an interpreted reference VM, the Python Midway compiler is immediately a working host-side cross-compiler for Oasis32. Once the language and Python compiler stabilize, **the native Oasis32 Midway compiler can be written in Midway itself**, cross-compiled on the host with Python Midway + the Python Oasm reference assembler, deployed as an `"OAEX"` on Oasis32, and then self-hosted (compiling itself on Oasis32).

---

## 5. Open Questions & Design Gotchas

1. **Static data initialization & syntax:** Typed static declarations vs. raw `.byte`/`.word` inside blocks, string literal deduplication, and whether unemitted BSS is caller-zeroed vs. loader-zeroed (if `"OAEX"`/`"OA32"` are extended).
2. **Exact surface syntax & Oasm alignment:** Finalizing the Rust-flavored LL(1) grammar (statements, expressions, conversion builtin names, and `.` vs. `::` for scoped paths vs. struct fields) while keeping Midway's outer layout syntax (scopes, `place`, `displace`, `output`, `import`, `inject`) a **strict superset of Oasm's** so the two languages mesh seamlessly. Also nail down ergonomic rules for `null`, `ptr[i]`, and `ptr + offset` so strict no-implicit-conversion integer rules don't turn everyday loops into cast soup.
3. **Symbol-as-address vs. symbol-as-value across the Midway/Oasm boundary:** Make the rule completely unambiguous for when a name denotes a constant/address (e.g., an Oasm assembly-time variable `x = 10 + pc()`, `tramp.effective.start`, or a raw label in an `asm` block) vs. a typed mutable lvalue (e.g., a static global or virtual `vram`/`bss` variable whose address is taken with `&`).
4. **Pass-0 type sizing vs. Oasm layout expressions:** Midway needs `sizeof(Struct)` and field offsets in Pass 0/1 to emit stack frames and `lw`/`sw` offsets. Fixed array lengths in structs must therefore be restricted to pure Pass-0 compile-time constants (never dependent on `pc()` or Oasm layout-time `.size` values).
5. **Codegen strategy:** Start with a simple stack-oriented expression evaluator (`s0`-relative locals, `t0`/`t1` + stack) for v1, or step directly to a slightly smarter tree-walk evaluator (a small `t0–t5` expression register stack spilling only on overflow/calls, plus pinning the first few non-address-taken locals in `s1–s9`)—which adds modest compiler complexity while cutting code size significantly if targeting DOS's 64 KB budget.
6. **Error recovery & non-local exit:** Whether programs rely purely on return codes + a future `DOS_SYS_EXIT(code)` syscall (currently DOS executables exit only by returning from `_start`; adding `DOS_SYS_EXIT` would let deeply nested recursive-descent parsers or error handlers abort cleanly without manual stack unwinding) rather than any language-level unwinding.
