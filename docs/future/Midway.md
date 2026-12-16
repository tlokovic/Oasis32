# Midway (`.mdw`) — Medium-Level Language Vision & Open Questions

**Role:** A statically typed, `RV32IMAC`-targeted "medium-level language" for Oasis32 that sits halfway between raw RISC-V assembly and C. Designed to run natively under Oasis32 DOS as part of the self-hosted toolchain (see [`SelfHosting.md`](SelfHosting.md) and [`NativeAssembler.md`](NativeAssembler.md)).

---

## 1. Motivation & Goal

Oasis32's BIOS, DOS, utilities, and `itty` were all written in raw RISC-V assembly cross-assembled from a host. While `itty` provides a high-level, garbage-collected language on Oasis32, systems and performance-sensitive software still need direct control over Oasis32's flat memory map, BIOS/DOS ABIs, and binary layout—without the tedium and error-proneness of hand-managing stack frames, register spills, and branch labels.

**Goal:** Provide a small, predictable, self-hostable language that:
* Keeps **memory layout explicit** (ACME-style whole-program stream, no linker, no ELF, no `malloc` or hidden runtime).
* Makes **function bodies structured and typed** (lexical scoping, stack locals, static primitive types, structured loops/conditionals, automatic RV32 ILP32 calling convention).
* Interoperates seamlessly with **raw RISC-V assembly** at the program-stream level so the entire Oasis32 stack—including OS and BIOS code—is in reach.

---

## 2. Core Architectural Approach

### 2.1 Two-Stage Pipeline (`Midway -> Native Assembler`)
Midway compiles `.mdw` source into assembly text (`.s`) and delegates instruction encoding, multi-pass address resolution, sparse/BSS/`!pseudopc` layout, and `"OAEX"`/`"OA32"`/raw binary packaging to the native assembler ([`NativeAssembler.md`](NativeAssembler.md)).

* **Small, streaming compiler:** Midway generates code one function at a time, streaming `.s` output to `OAFS`. RAM holds only the global symbol/signature table and the current function's locals—no whole-program AST is required in the 392 KB TPA.
* **Inspectable output:** Generated `.s` files can be read directly on Oasis32 (e.g., in `ed`) to debug codegen or inspect generated instruction sequences.

### 2.2 Outer Layer: Whole-Program Assembler Stream
Outside of functions, a `.mdw` program behaves like a whole-program assembler:
* Explicit origin/location control (`*=` concept) and file includes.
* Static/persistent ("heap") data is declared directly in the stream (bytes, words, strings, buffers, unemitted BSS, or fixed-address hardware/RAM symbols) and referenced by symbol name.
* Declaring a function means **"emit this function's code here"** at the current `*` position.
* The programmer remains explicitly aware of Oasis32's memory map and BIOS/DOS constraints.

### 2.3 Inner Layer: Structured, Statically Typed Functions
Inside a function, code is written in a C-like structured language rather than raw instructions:
* **Static types** mapping directly to RV32 (primitive integer types, pointers, etc.).
* **Lexical scoping and automatic stack locals:** The compiler manages prologue/epilogue, stack frame layout, and local variable storage.
* **Structured control flow:** `if`/`else`, `while`, `for`, `return` (no `goto`, no jumping into or out of the middle of a function).
* **Strict function boundaries:** Every Midway function is a distinct region of instructions usable only by calling its entry point under the standard RV32 ILP32 calling convention.

### 2.4 Raw Assembly Interop (Top-Level Only)
To handle low-level patterns that do not fit standard-ABI functions without bloating Midway's core language:
* **No embedded `asm()` inside Midway functions.** Prohibiting inline assembly avoids complex coupling between raw instructions and Midway's stack frame, frame pointer, or temporary register allocation.
* **Top-level `asm` blocks are allowed anywhere in the program stream outside Midway functions.** Midway passes them verbatim into the emitted `.s` output.
* **Bidirectional calling contract:** Midway functions can call `asm` routines and `asm` code can call Midway functions whenever the `asm` routine obeys the standard RV32 ILP32 ABI:
  * Arguments in `a0–a7`, return value in `a0`, return address in `ra`.
  * `sp` is valid and 16-byte aligned on entry; callee-saved registers (`s0–s11`, `sp`, `gp`, `tp`) are preserved; caller-saved registers (`t0–t6`, `a0–a7`, `ra`) may be clobbered.
  * Midway functions never assume ownership of `mscratch` or privileged CSRs.
  * Midway and `asm` blocks share the same flat symbol namespace.

### 2.5 Intermingled & Function-Local Static ("Heap") Data
Because Oasis32 user RAM is flat and unprotected (no MMU or per-page W^X), Midway does not force static data into distant `.rodata`/`.bss` sections:
* **Adjacent to functions (module-local):** Static buffers, state variables, and lookup tables may be declared directly beside the functions that use them in the program stream. Midway/the assembler automatically re-aligns `*` to a valid RISC-V instruction boundary (2- or 4-byte) before emitting the next function.
* **Inside functions (lexically scoped static data & inline string literals):** Functions may declare their own local static data or inline string literals right where they are used. Midway can queue these declarations while emitting the function body and emit them immediately after the function's epilogue (`ret`) as a per-function literal/static pool—preserving both lexical and physical locality with zero runtime jump-over overhead.
* **Flash vs. SRAM note:** In SRAM (DOS, tools, `itty`), mutable static data and code intermingle freely. In Flash builds (BIOS at `0x1000_0000`), only read-only data can live alongside code; mutable static state must still be mapped to writable RAM (e.g., USB DPRAM or Scratchpad Banks 8/9).

---

## 3. Expressiveness & Fit Across the Oasis32 Stack

Restricting Midway functions to structured control flow and standard ILP32 ABI trades some micro-level assembly expressiveness/efficiency for simplicity—without blocking any major part of Oasis32:

| Oasis32 Layer | Midway Coverage | What Lives in Top-Level `asm` | Practical Constraints |
| :--- | :--- | :--- | :--- |
| **DOS Utilities, Libraries, `itty`** | **~100%** | Thin `ecall` stubs (unless `ecall` is an intrinsic). | Runs in 392 KB TPA; initial 2×–3× codegen size vs. hand-tuned asm is comfortable. VM dispatch loops rewrite computed-goto as `switch` or function-pointer tables. |
| **Oasis32 DOS (`disks/dos/`)** | **~98%** | Stack-switching `dos_exe_invoke` shim, `fence.i`, VRAM boot trampoline entry/exit (`sp` switch + jump). (`dos_ecall_handler` fits ILP32 naturally since `a7` is the 8th arg register.) | Resident DOS must fit in its **64 KB** budget (`0x2000_0000–0x2000_FFFF`), so codegen compactness matters more here than in user tools. |
| **Oasis32 BIOS (`internal/bios/`)** | **~95%** | Reset `_start` (no valid `sp`), vectored `mtvec` table (uncompressed 4-byte `j` entries), IRQ & `ecall` trap wrappers (`mscratch` swap, 16-GPR save/restore, `mret`), CSR/hint helpers, and potentially Core 1's hot scanline loop. | Core 1's HSTX scanline compositor has a hard **31.75 µs (~4,000 cycle)** budget; unoptimized codegen may not meet timing there. Requires unemitted/fixed-address symbols for USB DPRAM and Scratchpad Banks 8/9. |

---

## 4. Development, Verification & Bootstrapping Strategy

Following the spec-first discipline proven on `itty`, with an added bootstrapping advantage:

1. **Spec -> data-driven compliance tests -> Python reference compiler:** Every language feature is specified first, covered by executable compliance tests (`.mdw` -> assemble -> run -> verify output/exit code), and implemented in a host Python reference compiler that emits `.s` for the native assembler.
2. **Host cross-compiler & self-hosting bootstrap:** Unlike an interpreted reference VM, the Python Midway compiler is immediately a working host-side cross-compiler for Oasis32. Once the language and Python compiler stabilize, **the native Oasis32 Midway compiler can be written in Midway itself**, cross-compiled on the host with Python Midway + the Python reference assembler, deployed as an `"OAEX"` on Oasis32, and then self-hosted (compiling itself on Oasis32).

---

## 5. Open Questions

1. **Forward type references:** The assembler handles forward *address* references, but Midway still needs a function's or global's *type* before generating a call or access. Should Midway:
   * Be strictly single-pass and require forward declarations/prototypes (like C), or
   * Run a lightweight **Pass 0** over the `.mdw` stream to harvest top-level function signatures and global types (no AST, minimal RAM) so forward calls work without manual prototypes?
2. **Typing symbols defined in `asm` blocks:** Since Midway passes top-level `asm` blocks verbatim to the assembler, how does Midway know the signature/type of an `asm` function or data label that Midway code wants to call or reference (e.g., explicit `extern` / signature declarations alongside or attached to the `asm` block)?
3. **Type system scope (v1):**
   * Exact primitive types (`i8`/`u8`/`i16`/`u16`/`i32`/`u32` vs. C names, `void`, `bool`?).
   * Pointers, pointer arithmetic, arrays, and indexing.
   * Function pointers / indirect calls (needed for callbacks, VM dispatch tables, and DOS's executable launcher).
   * `volatile` semantics (or explicit MMIO load/store builtins) if the compiler ever optimizes—critical for MMIO polling and RP2350 APB write-flush reads.
   * Whether flat structs / record field offsets are included in v1 or deferred (keeping v1 primitive-only as in [`SelfHosting.md`](SelfHosting.md)).
4. **`ecall` ergonomics:** Should BIOS/DOS syscalls be invoked via a dedicated compiler intrinsic (zero call overhead) or via tiny top-level `asm` wrapper functions?
5. **Surface syntax:** C-like declarations vs. a cleaner LL(1) syntax (e.g., `fn name(x: u32) -> i32`, `let`, explicit `*=` and `asm { ... }` blocks) that is easier to parse with a small recursive-descent parser.
6. **Codegen strategy:** Start with a simple stack-oriented expression evaluator (`s0`-relative locals, `t0`/`t1` + stack) for v1, and evaluate later whether lightweight register allocation is needed (e.g., if targeting DOS's 64 KB budget).
7. **Error recovery & non-local exit:** Whether programs rely purely on return codes + `DOS_SYS_EXIT` (see [`SelfHosting.md`](SelfHosting.md#L118-L119)) rather than any language-level unwinding.
