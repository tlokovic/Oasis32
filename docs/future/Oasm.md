# Oasm (`.oasm`) — Oasis32 Native Assembler Requirements & Open Questions

**Role:** Whole-program, multi-pass `RV32IMAC_Zifencei` assembler ("Oasis Assembler", file extension `.oasm` on both host and Oasis32) running natively under Oasis32 DOS. It serves both standalone assembly development and as the backend/layout engine for the Midway compiler (see [`Midway.md`](Midway.md)).

---

## 1. Core Architectural Premise

* **Whole-program assembly:** No ELF object files, no relocatable sections, and no separate linker. The entry `.oasm` source file (plus any imported/injected files) describes the complete memory layout and output image directly via scoped layout blocks.
* **Single source of truth for layout & encoding:** By placing instruction encoding, multi-pass address resolution, memory layout, and executable packaging entirely in Oasm, higher-level tools (like Midway) can emit readable `.oasm` assembly text and remain small, single-purpose, and streaming.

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
  * *Pass-1 rule:* Layout-affecting expressions (`start =`, `end =`, `align`, buffer sizes) must resolve on Pass 1 (constants and backward references only), while instruction immediates and emitted data values may reference forward symbols.
* **Assembly-time variables:** Non-layout-generating named values intermixed with code/data inside scopes (e.g., `x = 10 + pc()`), accessible outside via qualified scope paths (`foo.x`).
* **Hierarchical lexical scopes:** Every `{ ... }` layout block is also a lexical namespace (see §2.3). Pass 1 records every symbol under its fully qualified scope path; Pass 2 resolves unqualified names by walking outward up the active scope stack, ensuring stable forward-reference shadowing. Anonymous `{ ... }` scopes hide their inner names from outside.
* **Deterministic convergence:** Variable-width `RV32IMAC` instructions and multi-instruction pseudos (`li`, `la`, `call`) must not oscillate in size across passes.

### 2.3 Scoped-Block Memory Layout, `place`, `displace` & Virtual Regions
Instead of point-wise global `*=` cursors, memory layout is structured around hierarchical **layout blocks (scopes)** (`{ ... }`), which act simultaneously as layout regions and lexical namespaces:
* **Anchored vs. floating scopes:**
  * **Anchored scope:** Has a concrete address, either by declaring `start = <expr>` or by being nested directly inside an anchored scope. Within an anchored scope, children lay out contiguously, explicit `start`/`end` gaps zero-fill, and sibling overlap / `end < start` / containment violations are fatal errors. Independent anchored scopes (at top level, or nested inside an unplaced namespace scope) occupy independent address spaces and may appear in any order or overlap freely.
  * **Floating scope:** A top-level scope (or child of a floating scope) with no explicit `start`. It is location-agnostic and cannot be referenced in `output` until pulled into an anchored scope via `place`. A floating scope that is `place`d may not contain anchored children (scopes containing anchored children act as pure namespaces).
* **Optional `start`, `end`, and `align`:**
  * Every scope exposes `.start`, `.end`, and `.size` (defaulting to the enclosing `pc` before and after its content).
  * Optional `start = <expr>` (first statement) zero-pads forward to `<expr>` within an enclosing scope (or sets the base address of a top-level anchored scope). Optional `end = <expr>` (last statement) zero-pads trailing space up to `<expr>` and enforces an automatic overflow check (`pc <= end`).
  * Alignment control (`align <n>`) aligns `pc` to arbitrary power-of-two boundaries (2, 4, 16, 256 bytes, etc.), including RISC-V instruction alignment when code follows intermingled odd-length data.
* **Singleton `place` (binds address, preserves lexical path):**
  * `place <floating_scope>` pulls a floating scope into the enclosing scope at the current `pc` (anchoring it if the enclosing scope is anchored, or composing it into a larger floating scope otherwise).
  * A named floating scope may be `place`d **at most once**, and `place` binds its address **without changing its lexical path** (`strings.len` remains `strings.len` regardless of where `main` places `strings`). Unplaced floating scopes are simply not emitted. (To stamp out multiple copies of a fragment, use `inject` inside distinct scopes.)
* **1-level `displace` (staging an anchored scope elsewhere):**
  * `displace <anchored_scope>` (at most once) emits an anchored scope's bytes physically at the enclosing scope's current `pc` with no padding, while assembling its code and internal references as if starting at its declared `start` ("logical" address).
  * Inside the displaced scope, bare references to its own labels resolve to their **logical** ("as-if") addresses; references to outside symbols resolve normally.
  * Outside code explicitly distinguishes the two views via `<scope>.logical.<sym>` (execution address) and `<scope>.effective.<sym>` (staged load address), including `.start` and `.end` on each view.
* **Virtual / unemitted regions (BSS, VRAM, DPRAM, MMIO):**
  * Defining an anchored scope does **not** automatically emit it into the output file. Top-level anchored scopes omitted from `output` (e.g., `vram` at `0x2007_2000`, BIOS `dpram` at `0x5010_0000`, Scratchpad Banks 8/9, or tail `bss` starting at `app.end`) act as zero-cost virtual regions with full label, assembly-time variable, and overflow-check support.
* **Emitted static data:** Emit bytes, halfwords, words, NUL-terminated and raw strings, and zero-filled/repeated padding into the current scope.
* **Streaming note for `place`/`displace`:** On `OAFS`, Oasm records each scope's `(file_id, file_offset)` during initial scan and seeks/re-streams the scope's source inline when `place` or `displace` is encountered, keeping RAM usage flat without an in-RAM AST.

### 2.4 Multi-File Composition (`import` and `inject`)
* **`import "<path>"` (at-most-once):** Predictable DFS module inclusion, deduplicated by normalized path so shared libraries, ABI constants, and hardware definitions are loaded at most once in diamond dependency graphs.
* **`inject "<path>"` (verbatim):** Unconditionally splices the target file's contents right at the current position (with a max nesting depth guard to catch cycles), for repeatable data tables or assembly fragments.
* *(Optional/future: binary inclusion such as `incbin` for splicing raw assets like fonts or bitmaps directly into the output stream.)*

### 2.5 Output Packaging (`output`)
Exactly one `output` block appears across the whole program (typically in the entry module), explicitly selecting which anchored scopes to assemble into the final binary:
* Syntax shape: `output "<outfile>" <FORMAT> { entry = <expr>; <scope1>; <scope2>; ... }`
* All listed scopes must be **anchored** and **pairwise disjoint** (any order, gaps allowed).
* Format-specific metadata (such as `entry = <expr>` for `"OAEX"` and `"OA32"`) is expressed as assembly-time variables inside the `output` block, able to reference labels or variables from any scope.
* Target formats:
  * **DOS executable (`"OAEX"`):** 32-byte header (`load_addr`, `entry_addr`, `payload_size`, IEEE 802.3 CRC-32) + payload.
  * **Boot image (`"OA32"`):** 32-byte header + payload.
  * **Raw flat binary:** Headerless byte stream (for Flash/BIOS images or raw data artifacts).
  * *(Future format note: `"OAEX"` and `"OA32"` v1 describe a single contiguous payload; the `output` model naturally scales if those formats are later extended to support multiple disjoint segments and loader-zeroed BSS regions.)*

### 2.6 On-Machine Resource, I/O & Diagnostic Requirements
* **Streaming inputs larger than RAM:** Source files (especially Midway-generated `.oasm` files) may exceed Oasis32 DOS's 392 KB TPA. Oasm must stream source files from `OAFS` across passes rather than holding full source text in RAM, keeping only the symbol table (and any constants/macros) resident in RAM.
  * *RAM sizing check:* Even 4,000 symbols at ~32–48 bytes each is only ~128–192 KB—comfortably inside the 392 KB TPA.
  * *`OAFS` streaming fit:* `OAFS` v1's doubly-linked blocks work well here without needing a FAT—`next_lba` is embedded in every 512 B sector (496 B payload), so sequential multi-pass streaming incurs zero separate table lookups. At 12.60 MHz SPI0 (~0.5–0.7 ms/sector, ~700–950 KB/s), streaming 256 KB takes ~0.3 s and 1 MB (~30k lines) takes ~1.2–1.5 s per pass.
* **Buffered I/O (`lib/bufio`) & `oafs_disk` invariant:** Because `oafs_file_read`/`oafs_file_write` are strictly write-through over a single 512 B `sector_buf` per `oafs_disk`, Oasm (and Midway) should use a shared buffered I/O library (`lib/bufio`) with 1–4 KB RAM buffers per open stream to avoid sector-cache thrashing and per-byte SD flushes. Always share **one `oafs_disk`** per writable volume across multiple `oafs_file` streams—never open two `oafs_disk` contexts on the same writable volume, as their cached superblocks would diverge on allocation.
* **Clear diagnostics:** Report file name, line number, and concise error messages for syntax errors, undefined symbols, out-of-range branches/immediates, and invalid layout overlaps.

---

## 3. Development & Verification Strategy

Following the discipline that worked well for `itty`—augmented with an independent ISA oracle:

1. **Spec first**, then **data-driven compliance tests** (source snippets -> expected hex bytes, plus negative error cases).
2. **Python reference implementation (host):** Implements the full Oasm spec (~600–1,000 lines), validating syntax, expressions, scoped-block / `place` / `displace` / `output` layout, and `"OAEX"`/`"OA32"` headers + CRC-32.
   * **GNU `gas` as ISA oracle:** Verify the Python Oasm reference implementation's RV32IMAC instruction encodings, scrambled `RV32C` bit-fields, `lui`/`auipc` + `addi` `+0x800` rounding, and branch/jump ranges bit-for-bit against host `riscv32-unknown-elf-as` so spec-reading bugs cannot propagate into both implementations.
   * **Host cross-assembler bonus:** The Python implementation doubles as a host cross-assembler for `.oasm` sources and produces bit-for-bit golden binaries for testing the Oasis32 build.
3. **Oasis32 native implementation:** Decompose pure modules (lexer, expression evaluator, symbol table, encoders, CRC-32) for fast RAM-only unit tests (`disks/test_suite`), then validate end-to-end against the data-driven suite and golden outputs from the Python reference implementation.

---

## 4. Open Questions

1. **Directive & expression syntax details:** Exact spelling for data directives (`.byte`/`.word` vs. keyword forms), comment style, and `pc()` expression syntax.
2. **`RV32C` and pseudo-instruction relaxation policy:** For v1, should any instruction/pseudo depending on an unresolved forward reference emit a fixed pessimistic 32-bit (or 2-instruction) sequence to guarantee 2-pass convergence, or should we support monotonic shrinking across multiple passes for tighter code size?
3. **Disjoint segments in `"OAEX"` / `"OA32"`:** Whether v1 rejects multiple disjoint scopes in `"OAEX"`/`"OA32"` `output` blocks (until/unless those formats gain multi-segment + zero-fill support) or zero-fills gaps automatically.
4. **Macros:** Does Oasm need a macro facility if Midway handles higher-level abstractions, or are simple text/parameterized macros still worthwhile for standalone assembly?
5. **Source-line mapping for Midway:** Should Oasm support a lightweight line-marker directive (e.g., `.line` / source file + line) so errors in Midway-emitted `.oasm` files can point back to the originating `.mw` line?
6. **`OAFS` header patching:** How Pass 2 writes the 32-byte `"OAEX"`/`"OA32"` header once the final payload CRC-32 is known (in-place seek/overwrite of byte 0 on `OAFS` vs. temp/buffered output).
