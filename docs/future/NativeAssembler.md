# Oasis32 Native Assembler — Requirements & Open Questions

**Role:** Whole-program, multi-pass `RV32IMAC_Zifencei` assembler running natively on Oasis32 (under Oasis32 DOS). It serves both standalone assembly development and as the backend/layout engine for the Midway compiler (see [`Midway.md`](Midway.md) and [`SelfHosting.md`](SelfHosting.md)).

---

## 1. Core Architectural Premise

* **Whole-program assembly (ACME-style):** No ELF object files, no relocatable sections, and no separate linker. The entry source file (plus any included files) describes the complete memory layout and output image directly.
* **Single source of truth for layout & encoding:** By placing instruction encoding, multi-pass address resolution, memory layout, and executable packaging entirely in the assembler, higher-level tools (like Midway) can emit readable assembly text and remain small, single-purpose, and streaming.

---

## 2. Required Capabilities

### 2.1 Target ISA & Instruction Control
* **Full Oasis32 user ISA:** `RV32IMAC_Zifencei` (base 32-bit integer, multiply/divide, atomics if used, compressed 16-bit instructions, and `fence.i`).
* **System & privileged instructions (for BIOS/OS work):** `ecall`, `mret`, `wfi`, CSR instructions (`csrr`, `csrw`, `csrsi`, `csrci`, `csrrw`, etc.), standard M-mode CSR names (`mstatus`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`), Hazard3 `Xh3irq` CSRs, and architectural hint encodings (e.g., Hazard3 `h3.unblock` / `slt x0, x0, x1`).
* **Width control:** Ability to suppress compressed (`C`) encodings over a region where hardware requires fixed 4-byte instructions (e.g., the 256-byte-aligned vectored `mtvec` table).
* **Standard pseudoinstructions:** `li`, `la`, `mv`, `j`, `call`, `ret`, `not`, `neg`, zero/branch helpers (`beqz`, `bnez`, `bltz`, `bgez`, `blez`, `bgtz`, `bgt`, `ble`, `bgtu`, `bleu`), etc., so both human authors and Midway's code generator can emit clean, idiomatic assembly.

### 2.2 Multi-Pass Symbol Resolution & Basic Assembly-Time Expressions
* **Forward and backward references:** Labels for functions, branch targets, and data may be referenced before or after their definition anywhere in the program.
* **Basic assembly-time integer expressions:** Support integer arithmetic (`+`, `-`, `*`, `/`), bitwise operators (`&`, `|`, `^`, `~`, `<<`, `>>`), unary negation, parentheses, and symbol-offset calculations (e.g., `end - start`, `BASE + OFFSET`) for constants, table sizes, and layout math.
  * *Pass-1 rule:* Layout-affecting expressions (`*=`, unemitted/BSS sizes, alignment) must resolve on Pass 1 (constants and backward references only), while instruction immediates and emitted data values may reference forward symbols.
* **Scoped / local labels:** A lightweight mechanism for local branch targets (e.g., per-function/local labels cleared at each global label) so Midway can generate loop and conditional labels without bloating the global symbol table in RAM.
* **Deterministic convergence:** Variable-width `RV32IMAC` instructions and multi-instruction pseudos (`li`, `la`, `call`) must not oscillate in size across passes.

### 2.3 Memory Layout, Emitted Data & Sparse/Unemitted Regions
* **Explicit origin / location counter (`*=` concept):** Place code and data at explicit addresses within Oasis32's flat address space.
* **Alignment control:** Align the location counter to arbitrary power-of-two boundaries (2, 4, 16, 256 bytes, etc.), including ensuring RISC-V instruction alignment (2- or 4-byte) when code follows intermingled odd-length data.
* **Emitted static data:** Emit bytes, halfwords, words, NUL-terminated and raw strings, and zero-filled/repeated padding into the output image.
* **Unemitted / BSS / fixed-address regions:** Define symbols and reserve storage at arbitrary addresses *without* emitting bytes into the output binary. This is required for:
  * Large uninitialized scratch buffers (BSS) in DOS executables so binaries on `OAFS` do not bloat with zeros.
  * Disjoint hardware/RAM regions in BIOS/OS builds (e.g., Flash code at `0x1000_0000` referencing mutable driver state in USB DPRAM at `0x5010_0000`, Scratchpad Banks 8/9 at `0x2008_0000`, or fixed MMIO/VRAM addresses).
* **Separate emit address vs. execution address (ACME `!pseudopc` concept):** Assemble a block of code/data so its internal labels and PC-relative references resolve for a runtime destination address while its bytes are emitted inline at the current output address (e.g., DOS's VRAM boot trampoline copied to `0x2007_E440`).

### 2.4 Multi-File Composition (`import` and `inject`)
* **`import "<path>"` (at-most-once):** Predictable DFS module inclusion, deduplicated by normalized path so shared libraries, ABI constants, and hardware definitions are emitted at most once in diamond dependency graphs.
* **`inject "<path>"` (verbatim):** Unconditionally splices the target file's contents right at the current `*` position (with a max nesting depth guard to catch cycles), for repeatable data tables or assembly fragments.
* *(Optional/future: binary inclusion such as `incbin` for splicing raw assets like fonts or bitmaps directly into the output stream.)*

### 2.5 Output Packaging
Direct generation of Oasis32's binary formats without an external linker or post-processor:
* **DOS executable (`"OAEX"`):** 32-byte header (`load_addr`, `entry_addr`, `payload_size`, IEEE 802.3 CRC-32) + contiguous payload.
* **Boot image (`"OA32"`):** 32-byte header + contiguous payload.
* **Raw flat binary:** Headerless byte stream (for Flash/BIOS images or raw data artifacts).

### 2.6 On-Machine Resource & Diagnostic Requirements
* **Streaming inputs larger than RAM:** Source files (especially Midway-generated `.s` files) may exceed Oasis32 DOS's 392 KB TPA. The assembler must stream source files from `OAFS` across passes rather than holding full source text in RAM, keeping only the symbol table (and any constants/macros) resident in RAM.
* **Clear diagnostics:** Report file name, line number, and concise error messages for syntax errors, undefined symbols, out-of-range branches/immediates, and invalid layout overlaps.

---

## 3. Development & Verification Strategy

Following the discipline that worked well for `itty`—augmented with an independent ISA oracle:

1. **Spec first**, then **data-driven compliance tests** (source snippets -> expected hex bytes, plus negative error cases).
2. **Python reference implementation (host):** Implements the full assembler spec (~600–1,000 lines), validating syntax, expressions, `*=` / BSS / `!pseudopc` layout, and `"OAEX"`/`"OA32"` headers + CRC-32.
   * **GNU `gas` as ISA oracle:** Verify the Python assembler's RV32IMAC instruction encodings, scrambled `RV32C` bit-fields, `lui`/`auipc` + `addi` `+0x800` rounding, and branch/jump ranges bit-for-bit against host `riscv32-unknown-elf-as` so spec-reading bugs cannot propagate into both implementations.
   * **Host cross-assembler bonus:** The Python implementation doubles as a host cross-assembler in our native syntax and produces bit-for-bit golden binaries for testing the Oasis32 build.
3. **Oasis32 native implementation:** Decompose pure modules (lexer, expression evaluator, symbol table, encoders, CRC-32) for fast RAM-only unit tests (`disks/test_suite`), then validate end-to-end against the data-driven suite and golden outputs from the Python reference implementation.

---

## 4. Open Questions

1. **Syntax family:** Should directives and syntax follow GNU `gas` conventions (familiar from existing Oasis32 `.S` files) or an ACME-style syntax (`*=`, `!byte`, `!pseudopc`), or a minimal hybrid?
2. **`RV32C` and pseudo-instruction relaxation policy:** For v1, should any instruction/pseudo depending on an unresolved forward reference emit a fixed pessimistic 32-bit (or 2-instruction) sequence to guarantee 2-pass convergence, or should we support monotonic shrinking across multiple passes for tighter code size?
3. **Contiguous vs. sparse `*=` semantics:** When `*=` jumps forward in an emitted region, should that emit zero padding, be rejected as an error, or require an explicit directive to switch between emitted output and unemitted/BSS/fixed-address declarations?
4. **Target format & header declaration:** Should output format (`"OAEX"`, `"OA32"`, raw), `load_addr`, and `entry_addr` be declared via source directives, CLI flags, or a combination (e.g., source directives with CLI override)?
5. **Macros:** Does the assembler need a macro facility if Midway handles higher-level abstractions, or are simple text/parameterized macros still worthwhile for standalone assembly?
6. **Source-line mapping for Midway:** Should the assembler support a lightweight line-marker directive (e.g., `.line` / source file + line) so errors in Midway-emitted `.s` files can point back to the originating `.mw` line?
7. **`OAFS` header patching:** How Pass 2 writes the 32-byte `"OAEX"`/`"OA32"` header once the final payload CRC-32 is known (in-place seek/overwrite of byte 0 on `OAFS` vs. temp/buffered output).
