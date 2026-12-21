# Midway Language Specification (v0.4)

Midway (`.mw`) is a whole-program `RV32IMAC_Zifencei` assembler and embedded systems language defined at two conformance levels:

* **Part I — Midway Core:** A complete, self-contained `RV32IMAC_Zifencei` assembler with scoped-block memory layout (`@at`, `@place`, `@displace`), templates (`@tmpl`/`@inst`), hermetic modules (`@import`, `@use`), compile-time expressions (`@const`), `@crc32`, and format-agnostic `@output`.
* **Part II — Midway Plus:** A **purely additive** superset of Midway Core adding a static type system (`@type`, `@struct`), typed static storage (`@static`), typed `@const`, and an embedded structured function language (`@fn`, `@asm_fn`). Every valid Midway Core program is a valid Midway Plus program with identical output.

---

# Part I — Midway Core

## 1. Overview & Target

* **Target ISA:** `RV32IMAC_Zifencei` (32-bit little-endian RISC-V, hardware multiply/divide, compressed 16-bit instructions, `fence.i`), plus M-mode system/privileged instructions and Hazard3 `Xh3irq` CSRs.
* **Whole-Program Assembly:** No `.o` object files, no ELF sections, and no external linker. The entry `.mw` file and its `@import`ed modules describe the complete memory map and output artifacts directly. *(For the reference streaming compilation strategy, see the Appendix.)*

---

## 2. Lexical Structure

### 2.1 Source Encoding, Whitespace & Terminators
* Source files use **CP437** 8-bit encoding.
* Whitespace: space (`0x20`), tab (`0x09`). Line endings are `\n` (`0x0A`) or `\r\n` (`0x0D 0x0A`).
* **Statement terminators:** Statements are newline-terminated; `;` is optional (allows multiple statements on one line). A `/* ... */` block comment spanning a newline acts as a statement terminator; single-line `/* ... */` acts as space.

### 2.2 Comments
* Line comments: `//` to end of line.
* Block comments: `/* ... */` (non-nesting; unterminated is `[E103]`).

### 2.3 Identifiers, `@` Sigil & Reserved Words
* **Identifiers:** `[A-Za-z_][A-Za-z0-9_]*`. Case-sensitive.
* **`@` sigil:** All Midway Core directives and builtins begin with `@`:
  `@at`, `@align`, `@norvc`, `@u8`, `@i8`, `@u16`, `@i16`, `@u32`, `@i32`, `@text`, `@fill`, `@const`, `@place`, `@displace`, `@tmpl`, `@inst`, `@if`, `@elif`, `@else`, `@use`, `@crc32`, `@output`, `@import`, `@line`, `@pc`.
* **Reserved words:** Lowercase RISC-V mnemonics, register names (`zero`..`t6`, `x0`..`x31`, `fp`), and CSR names are reserved.

### 2.4 Literals
* **Integer literals:** Untyped until constrained by context (compile-time range checked when narrowed; unary `-` negates any literal, e.g., `-0xFF`).
  * Decimal: `0`, `42`, `1_000` (leading zeros are decimal, e.g., `010 == 10`; no octal)
  * Hexadecimal: `0x2001_0000`, `0XFF`
  * Binary: `0b1010_0101`, `0B11`
  * Optional `_` visual separators allowed **only between digits** (not leading, trailing, consecutive `__`, or adjacent to `0x`/`0b`; invalid literals are `[E105]`).
* **Escape sequences:** `\0`, `\b`, `\t`, `\n`, `\r`, `\\`, `\xHH` (exact 2 hex digits), plus `\"` in strings and `\'` in character literals. All other backslash escapes are compile-time errors (`[E104]`).
* **Character literals:** Single CP437 byte in single quotes (`'A'`, `'\n'`, `'\0'`, `'\''`, `'\x1B'`), evaluating to an untyped integer in `0..255` (unterminated or multi-byte is `[E102]`).
* **String literals:** Double-quoted CP437 byte sequence (`"hello\n"`; unterminated is `[E101]`), valid in `@text "..."` (raw bytes with **no** automatic NUL terminator), `@import`/`@output` paths, and `@tmpl` arguments.

---

## 3. Scopes, Namespaces & Name Resolution

### 3.1 Scope Layout Types (`namespace`, `anchored`, `pending`)
Every `{ ... }` block is a lexical namespace with one of three static **layout types** (every `.mw` file/module root is always `namespace`):
* **`namespace`** — no layout, no `pc`, emits no bytes directly. Pure container for declarations (`@const`, `@tmpl`, `@use`, top-level `@import`, and child scopes).
* **`anchored`** — concrete layout specified up front (or inherited from an `anchored` parent).
* **`pending`** — location-pending (or inherited from a `pending` parent); awaits placement via `@place`.

**Scope header & transition rules:**
* **`[name] { ... }`** — introduces a new lexical scope that **inherits its parent's layout type**. Inside `anchored` or `pending`, lays out contiguously at the parent's `pc`. Anonymous `{ ... }` scopes hide their inner symbols from outside.
* **`name @at ? { ... }`** — valid **only** in a `namespace` scope; introduces a **`pending`** root scope (must be named, since it is the handle passed to `@place`; `[E401]`).
* **`[name] @at <range> { ... }`** — valid in a `namespace` or `anchored` scope (never in `pending`, `[E402]`); introduces an **`anchored`** scope. In a `namespace`, must specify a `start` (`[E403]`) and opens an independent address space (independent anchored scopes may appear in any order or overlap freely); in an `anchored` scope, pads/bounds within the parent's address space.

* **Scopes are not integers:** A scope name cannot be used directly where an integer/address is expected (`[E304]`); use `name::start`, `name::end`, or `name::size` (valid on **resolved** layout scopes; invalid on `namespace` `[E306]` or **unresolved** scopes `[E305]`).

### 3.2 Layout Resolution (`resolved` vs. `unresolved`)
Distinct from static layout type (`namespace` / `anchored` / `pending`), every layout scope (`anchored` or `pending`) has a **layout state**:
* **Resolved:** Every `anchored` scope is resolved. A `pending` scope (along with any nested `{ ... }` `pending` children) becomes **resolved** if and only if its enclosing `@at ?` root is `@place`d (directly or transitively through another `@at ?` scope) into a **resolved** scope (including unemitted virtual scopes such as `vram` or `bss`).
* **Unresolved:** An unplaced `@at ?` scope and its nested `pending` children. Declaring an `@at ?` scope does **not** require placing it: unresolved scopes are simply omitted from layout and output.
* **Unresolved-reference check:** Any reference to a symbol (or `::start`/`::end`/`::size`) inside an **unresolved** scope from any **resolved** scope is a **compile-time error** (`[E305]`). (`@use` declarations are compile-time aliases, not references, so `@use code::*` in an imported module does not trigger an error when `code` is unused.)

### 3.3 `@at`, `@align` & Layout Invariants
* **Built-in scope properties:** Every **resolved** layout scope exposes three read-only compile-time properties:
  * `<scope>::start` — starting address (defaults to enclosing `pc`).
  * `<scope>::end` — exclusive address immediately after the scope's content (defaults to final `pc`).
  * `<scope>::size` — byte length (`end - start`).
* **Reserved scope member names:** `start`, `end`, and `size` are reserved as scope member names and may not be used to name any scope-level declaration (nested scope, label, `@const`, `@tmpl`, `@import`, `@use` alias, or named `@place`/`@displace`; `[E303]`).
* **`@at <range>` (scope header clause; half-open `[start, end)`; expressions resolve in the surrounding scope; valid in `namespace` or `anchored` scopes only, `[E402]`):**
  * `[name] @at <start> { ... }` (or `[name] @at <start>.. { ... }`): sets `start` with no fixed `end`. In a `namespace`, establishes a new independent `anchored` address space (must be named); in an `anchored` scope, requires `<start> >= pc` (`[E406]`) and zero-pads forward to `<start>`.
  * `[name] @at <start>..<end> { ... }`: sets both `start` and exclusive `end`; zero-pads trailing space up to `<end>` and enforces an automatic overflow check (`pc <= end`, `[E404]`). When `<end>` is given upfront, `<scope>::end` and `<scope>::size` are known at layout time before the body finishes.
  * `[name] @at ..<end> { ... }`: valid in an **`anchored`** scope only (`[E403]`); starts at the enclosing `pc` and zero-pads / overflow-checks up to `<end>` (`[E404]`; e.g., `hdr @at ..(@pc + 32) { ... }`).
* **`@align <n>`:** `<n>` must be a layout-time power of two (`[E407]`, §6.2); advances `pc` (zero-padding if emitted) to the next multiple of `<n>`.
* **Enforced invariants (fatal errors on violation):**
  1. `end >= start` for every resolved layout scope (`[E404]`).
  2. Containment: every nested layout scope satisfies `inner::start >= outer::start` and `inner::end <= outer::end` (`[E405]`).
  3. Non-overlap: sibling layout scopes inside the same parent layout scope may not overlap (`[E406]`). (Independent `anchored` scopes inside a `namespace` may overlap freely.)

### 3.4 Qualified Paths, Lexical Lookup & `@use`
* **Path separator (`::`):** `::` traverses all compile-time scope paths and properties (`foo::bar`, `foo::start`, `foo::size`, `foo::x`, `strings::len`, `file::d_dos::d_tramp::start`).
* **Name resolution & module root `::`:**
  * Duplicate declarations (any mix of scope, label, `@const`, `@tmpl`, `@import`, `@use` alias, or named `@place`/`@displace` with the same name in the same scope) are a **compile-time error** (`[E302]`).
  * For both unqualified `sym` and qualified `a::b`, lookup of the leading segment walks outward up the active scope stack from innermost to outermost; the first match wins (no backtracking if `a` exists but lacks `b`; unresolved paths are `[E301]`). Prefix `::a::b` forces lookup from **the current file's module root** to bypass local shadowing.
  * All declarations within a scope are visible throughout that scope regardless of declaration order, so inner declarations consistently shadow outer ones—including for forward references.
  * Layout-affecting directives (`@at`, `@align`, `@fill` count) require **layout-time expressions** (`[E601]`, §6.2).
* **Symbol aliasing & re-exporting (`@use`):**
  ```text
  @use <scope_path>::<sym>              // bind <sym> in the current scope
  alias @use <scope_path>::<sym>        // bind <sym> under <alias> in the current scope
  @use <scope_path>::*                  // bind all direct members of <scope_path>
  ```
  * Preserves the exact symbol kind (label, `@const`, `@tmpl`, or scope) with zero layout cost (missing/invalid target is `[E307]`).
  * `@use <scope_path>::*` excludes reserved scope properties (`start`, `end`, `size`) and private `@import` bindings of `<scope_path>`. Duplicate or conflicting names introduced by `@use` in the same scope are compile-time errors (`[E308]`).
  * `@use` is a compile-time alias, not a reference—it does not force an unused `@at ?` target to be placed.
* **Placement rules (by layout type; violations are `[E202]` or `[E501]`):**
  * **File top-level only:** `@import` (static; forbidden inside `@if`/`@tmpl`), `@output` (permitted inside top-level `@if`).
  * **Static declarations (any static outer scope; forbidden anywhere inside `@if` or `@tmpl`, including scopes nested within them):** `@const`, `@tmpl`, `@use`.
  * **Any scope (`namespace`, `anchored`, or `pending`):** `[name] { ... }`, `@inst` (when expanded items are legal at that site), `@if`/`@elif`/`@else`, `@line`.
  * **`namespace` only:** `name @at ? { ... }`.
  * **`namespace` or `anchored` only:** `[name] @at <range> { ... }`.
  * **Layout scopes only (`anchored` or `pending`):** instructions, labels, `@align`, `@norvc`, `@u8`..`@i32`, `@text`, `@fill`, `@crc32`, `@place`, `@displace`.

---

## 4. Multi-File Composition (`@import`)

```text
name @import "<path>"
```
* **Hermetic, module-scoped & deduplicated:** Top-level only. Loads the referenced `.mw` file as a **`namespace`** and binds it to `name` in the importing file's top-level namespace. Each module chooses its own local import names freely; import bindings are local to the importing file (not transitively exposed unless explicitly re-exported with `@use`).
* **Singleton per file & cyclic imports allowed:** Files are deduplicated by normalized path (collapsing `.`/`..`, `/` separators, case-sensitive), so multiple files importing the same path share one singleton module regardless of local alias name. **Cyclic `@import` graphs (`A -> B -> A`) are permitted**, while semantic cycles (`@const` `[E310]`, `@place`/`@displace`/`@at` `[E414]`) remain fatal errors.
* **Path resolution:** Absolute paths resolve on the filesystem; relative paths resolve relative to the importing file's directory first, and may fall back to implementation/system-defined search directories (e.g., standard library paths; missing/unreadable file is `[E309]`).
* **`@line` (diagnostic source/line tagging):**
  ```text
  @line <line_number> "<filename>"
  @line <line_number>
  ```
  Valid anywhere in the outer layer (top-level or inside any scope). Sets the logical line number (a positive integer literal) and optional filename reported in diagnostics for the following line. Emits zero bytes, introduces no symbols, and affects **diagnostics only** (it does not alter the physical file directory used to resolve relative `@import` or `@output` paths).

---

## 5. Layout Composition: `@place`, `@displace`, `@tmpl`/`@inst`, `@if`, `@norvc` & `@output`

### 5.1 `@place` (Positioning `@at ?` Pending Roots)
```text
@place <pending_root_path>              // anonymous placement
alias @place <pending_root_path>        // named placement (optional alias in enclosing scope)
```
* Target must be a `pending` root scope (declared with `@at ?`, not a nested `{ ... }` child inside one; `[E409]`). Incorporates it at the enclosing layout scope's current `pc` (resolving it if the enclosing scope is resolved, or composing it into a larger `pending` scope otherwise).
* **At-most-once & path-preserving:** Each `@at ?` scope may be `@place`d at most once (`[E410]`; placing it twice would create conflicting addresses through its original lexical path).
* **Equivalent paths:** Referring through the original lexical path (`strings::code::len`) or through an optional placed alias (`app::s::len`) resolves to the **exact same** addresses. If the enclosing scope is later `@displace`d (`body @displace app`), traversing through the displaced name (`body::s::len`) yields the displaced (effective) address.

### 5.2 `@displace` (Path-Based Coordinate Systems)
```text
@displace <resolved_scope_path>         // anonymous displace (emits bytes; no alias)
alias @displace <resolved_scope_path>   // named displace (alias yields effective addresses)
```
* Target must be a **resolved** layout scope (either `anchored` or a placed `@at ?` scope; `[E411]`). Emits the target scope's bytes physically at the enclosing layout scope's current `pc` with **no padding**, while assembling its code and internal references against its resolved **logical** address.
* **Repeatable:** The same resolved scope may be `@displace`d any number of times (e.g., staging `app` into both a `.oasis32-boot` and a `.oasis32-exe` output, or placing `tramp @at ?` inside virtual `vram` and `@displace`-ing `tramp` inside `dos`). Cyclic `@place`/`@displace` is a fatal error (`[E414]`).
* **Uniform path-offset rule (arbitrary nesting depth):** Every path `root::c1::c2::...::sym` resolves by starting at `root::start` and adding the relative byte offsets of each step along the path:
  * Referring through the scope's **original path** (`s::sym`, `s::start`) yields its **logical** ("as-if") addresses.
  * Referring through a **`@displace`d alias** (`d::sym`, `d::start`) yields its **effective** (physical / staged) addresses in the enclosing coordinate system.
  * Example (`file @at 0` → `d_dos @displace dos` where `dos @at 0x2000_0000` → `d_tramp @displace tramp` where `tramp @at 0x2007_E440`):
    * `tramp::start` → `0x2007_E440` (logical address of `tramp`).
    * `dos::d_tramp::start` → RAM address of `tramp` inside `dos`.
    * `file::d_dos::d_tramp::start` → raw byte offset of `tramp` inside `file`.
* **What shifts across `@displace` edges:** Only overtly location-bearing symbols shift (`::start`, `::end`, raw labels, and nested scopes). Pure values (`::size` and all `@const`s) never shift.
* **Internal references & `@crc32`:** Bare references inside a displaced scope to its own labels (and `@pc`) resolve to their **logical** addresses. A named displace site `d @displace s` is a valid target of `@crc32 d`.

### 5.3 Templates (`@tmpl`) & Instantiation (`@inst`)
```text
@tmpl name(p1, p2, ...) {
    ...
}
```
Instantiated in any scope via `@inst`:
```text
@inst name(arg1, arg2, ...)             // splices body directly into current scope
hdr { @inst name(arg1, arg2, ...) }     // wrap in a scope explicitly when a scope is wanted
```
* **No implicit scope creation:** `@inst` splices the template's body directly into the instantiating scope as structured statements (templates cannot manipulate unbalanced syntax). All declarations emitted by the template land directly in the instantiating scope and are subject to normal duplicate-name checks (wrap internal helper names in an anonymous `{ ... }` block inside the template if it must be `@inst`ed multiple times in the same scope).
* **Parameters, repeatability & recursion:** Parameters are untyped and checked at instantiation (0-arg `@tmpl name() { ... }` is permitted; non-`@tmpl` target is `[E503]`, arity mismatch is `[E504]`, invalid argument kind is `[E505]`); arguments may be compile-time integer expressions, string literals, or scope references. Pure-constant arguments are evaluated eagerly in the caller's frame. Templates may be instantiated any number of times and support both **direct and mutual recursion** (including across cyclically `@import`ed modules), terminating via `@if`:
  * **Tail-call reuse:** A `@inst` in tail position (the last statement of a `@tmpl` body, or the last statement of a taken `@if`/`@elif`/`@else` branch at the end of a `@tmpl`) reuses the active expansion frame and does not consume nesting depth.
  * **Implementation-defined limits:** Implementations enforce a maximum non-tail `@inst` nesting depth (at least **256**) and a maximum total expansion step count to catch non-terminating recursion as a fatal compile-time error (`[E506]`).
* **Lexical scoping (hermetic free variables):**
  * Call-site arguments always resolve in the **caller's** context (`@pc` in an argument captures the caller's `pc` at the `@inst` site; forward symbols resolve in the caller's lexical scope).
  * Unqualified identifiers inside the `@tmpl` body resolve in order: (1) template parameters, (2) declarations introduced by this `@tmpl` expansion itself, and (3) the template's **definition-site** lexical scope chain (with `::` meaning the template's own module root). Caller-side declarations outside the template can never accidentally shadow free variables inside the template.
* **Nested `@inst` & static-declaration ban:** A `@tmpl` may `@inst` any `@tmpl` in scope (forwarding its parameters), but may **not** declare `@import`, `@use`, `@const`, or `@tmpl` anywhere in its body (including inside nested scopes; `[E501]`).

### 5.4 Compile-Time Conditionals (`@if`, `@elif`, `@else`) & Stratification
```text
@if <pure_const_expr> {
    ...
} @elif <pure_const_expr> {
    ...
} @else {
    ...
}
```
* **Strict stratification (order-independent elaboration):** Static declarations (`@import`, `@use`, `@const`, `@tmpl`) are forbidden anywhere inside `@if` or `@tmpl` (including inside scopes nested within them; `[E501]`). Pure `@const`s and `@if`/`@elif` conditions resolve strictly against the **static (pre-elaboration) scope tree** (plus enclosing `@tmpl` parameters). Because neither `@if` nor `@inst` can write back into the static declaration layer, elaboration is **completely order-independent**—within a file and across cyclically `@import`ed modules. *(For conditional constant values, use the compile-time ternary operator `cond ? a : b` in `@const`; see §6.3.)*
* **Condition:** Must be a **pure constant** (`[E502]`, §6.2) where `0` is false and any non-zero value is true.
* **Formatting:** `@elif` and `@else` may follow `}` on the same line or on a subsequent line.
* **No implicit scope creation:** Declarations inside the taken branch belong directly to the enclosing scope. Untaken branches are skipped without evaluating expressions, registering symbols, or expanding nested `@inst` calls.
* **Placement:** Valid in any outer scope (`namespace`, `anchored`, `pending`) and inside `@tmpl` (never inside `@fn`). At file top-level, `@if` may wrap `@output` (and any other non-static top-level item), while `@import` is forbidden inside `@if` (`[E501]`).

### 5.5 Width Control (`@norvc`)
```text
@norvc {
    ...
}
```
Forces uncompressed 32-bit encodings for all RISC-V instructions inside the block (required e.g. for `mtvec` vectored trap tables); explicit `c.*` compressed mnemonics inside `@norvc { ... }` are a **compile-time error** (`[E607]`). Automatically restores the enclosing `RVC` setting at `}`. `@norvc { ... }` does **not** create an anonymous lexical scope (labels declared inside remain visible in the enclosing scope).

### 5.6 Output Packaging (`@output`)
```text
@output "<outfile>" <resolved_scope_path>
```
* One or more `@output` directives may appear in a program. Each writes the emitted bytes of `<resolved_scope>` verbatim to `<outfile>` (unresolved or non-layout target is `[E412]`). Relative `<outfile>` paths resolve relative to the containing source file's directory (with optional CLI output-directory override); two `@output` directives targeting the same normalized path in one build are a **compile-time error** (`[E413]`).
* Resolved scopes not referenced by any `@output` (directly or via `@displace`) emit zero bytes and act as zero-cost **virtual regions** (e.g., `vram`, `dpram`, `bss`).
* Binary formats (`"OAEX"`, `"OA32"`, multi-segment v2) are expressed in-language using `@tmpl`/`@inst`, nested `@displace`, `@crc32`, and virtual scopes. RP2350 `.uf2` packaging is handled by a separate host tool consuming Midway's raw Flash binary.

---

## 6. Compile-Time Constants & Expressions

### 6.1 `@const` Declarations
```text
@const NAME = <const_expr>
```
* Emits no bytes and has no memory address.
* Evaluates in **signed 64-bit** integer arithmetic at compile time (avoiding intermediate 32-bit overflow in expressions like `0x2008_0000 - 0x2001_0000`) and range-checks when materialized into a concrete 8/16/32-bit width:
  * `/` and `%` **truncate toward zero** (matching C and RV32 `div`/`rem`; divide-by-zero is a compile-time error, `[E602]`).
  * `>>` is **arithmetic** (sign-extending) on negative 64-bit values; shift counts `< 0` or `>= 64` are compile-time errors (`[E603]`).
  * 64-bit intermediate arithmetic wraps in two's complement.

### 6.2 Expression Resolution Tiers
Compile-time expressions fall into three causal tiers based on what information they depend on:
1. **Pure constants:** Depend only on literals, operators, and other pure `@const`s (never on addresses, `@pc`, or scope layout). Order-independent (forward references allowed; dependency cycles are compile-time errors). Valid everywhere, and **required** in `@if`/`@elif` conditions.
2. **Layout-time expressions:** Pure constants plus previously laid-out addresses, `@pc`, and scope properties (`::start`, `::end`, `::size`), with **no forward references** to not-yet-laid-out symbols. **Required** in directives that determine memory layout itself (`@at`, `@align`, `@fill` count).
3. **Final expressions:** Any compile-time expression, including forward references to labels, `@const`, and resolved scope properties anywhere in the program. Valid in all non-layout contexts (instruction operands and data directives `@u8`..`@i32`).

### 6.3 Compile-Time Operators & Precedence (Highest to Lowest)
1. Primary: literals, `@pc`, identifiers / `::` paths, `(expr)`
2. Unary: `-`, `+`, `~`, `!` (logical NOT: `0` → `1`, non-zero → `0`)
3. Multiplicative: `*`, `/`, `%`
4. Additive: `+`, `-`
5. Shift: `<<`, `>>`
6. Bitwise AND: `&`
7. Bitwise XOR: `^`
8. Bitwise OR: `|`
9. Comparison: `==`, `!=`, `<`, `<=`, `>`, `>=` (signed 64-bit, yielding `1` or `0`)
10. Logical AND: `&&` (short-circuiting, yielding `1` or `0`)
11. Logical OR: `||` (short-circuiting, yielding `1` or `0`)
12. Ternary conditional: `cond ? a : b` (right-associative, short-circuiting; `0` = false, non-zero = true)

---

## 7. Instructions, Labels & Data Directives

### 7.1 RISC-V Instructions & Pseudoinstructions
* **Base & Standard Extensions:** Full `RV32IMAC_Zifencei` (`RV32I`, `M`, `A`, explicit `c.*` compressed mnemonics, `fence`, `fence.i`).
* **System & CSR Instructions:** `ecall`, `ebreak`, `mret`, `wfi`, `csrrw`, `csrrs`, `csrrc`, `csrrwi`, `csrrsi`, `csrrci`, plus CSR pseudoinstructions `csrr`, `csrw`, `csrs`, `csrc`, `csrwi`, `csrsi`, `csrci`.
* **CSR Names:** Standard M-mode CSRs (`mstatus`, `misa`, `mie`, `mtvec`, `mscratch`, `mepc`, `mcause`, `mtval`, `mip`, `mcycle`, `mcycleh`, `minstret`, `minstreth`, `mhartid`), Hazard3 `Xh3irq` CSRs (`meie`, `meip`, `meinext`, `meicontext`, `meiprio`), and raw 12-bit numeric CSR IDs (`0x000..0xFFF`).
* **Registers & Memory Operands:** Standard `gas` operand order (`rd, rs1, rs2`), ABI register names (`zero`, `ra`, `sp`, `gp`, `tp`, `t0–t6`, `s0–s11`, `a0–a7`, `fp`) and `x0–x31`. Memory operands use `offset(rs1)` where `offset` is any assembly-time expression, including parenthesized expressions (`lw t0, (BASE + 4)(s0)`).
* **Standard Pseudoinstructions & Canonical Expansions (matching GNU `gas`):**
  * 1-instruction: `mv`, `nop`, `not`, `neg`, `seqz`, `snez`, `sltz`, `sgtz`, `j`, `jr`, `ret`, 1-operand `jal`/`jalr`, `beqz`, `bnez`, `blez`, `bgez`, `bltz`, `bgtz`, `bgt`, `ble`, `bgtu`, `bleu`.
  * Multi-instruction:
    * `li rd, imm` — `addi rd, zero, imm` if `-2048 <= imm <= 2047`; else `lui rd, hi20` (if `lo12 == 0`); else `lui rd, hi20; addi rd, rd, lo12` where `hi20 = (imm + 0x800) >> 12`.
    * `la rd, sym` — `auipc rd, hi20; addi rd, rd, lo12` relative to the `auipc` PC.
    * `call sym` — `auipc ra, hi20; jalr ra, ra, lo12` relative to the `auipc` PC.
    * `tail sym` — `auipc t1, hi20; jalr zero, t1, lo12` relative to the `auipc` PC.
* **Determinism & Alignment (v1):** No silent auto-compression of 32-bit mnemonics into 16-bit `RV32C` (use explicit `c.*` when 16-bit encoding is desired). Unknown mnemonics/registers/CSRs are `[E604]`; invalid operand forms are `[E605]`. Out-of-range conditional branches or jumps are compile-time errors (`[E608]`; no silent branch relaxation); out-of-range immediates are `[E609]`. Emitting an instruction at an unaligned (odd) `pc` is a fatal error (`[E606]`; use explicit `@align 2` or `@align 4`). When `li`'s immediate is not yet known at layout time (e.g., a forward reference), it uses a fixed 2-instruction width (`lui` + `addi`), unless monotonic shrinking is enabled identically across implementations.

### 7.2 Labels
* `label:` defines a point address at the current `pc` inside the active layout scope.
* Accessible outside the scope as `scope::label`.

### 7.3 Anonymous Data Directives & `@crc32`
* `@u8 <expr>[, <expr> ...]` — emit 1-byte unsigned value(s) (range `0..255`; out-of-range is `[E609]`).
* `@i8 <expr>[, <expr> ...]` — emit 1-byte signed value(s) (range `-128..127`; `[E609]`).
* `@u16 <expr>[, <expr> ...]` / `@i16 <expr>[, <expr> ...]` — emit 2-byte little-endian value(s) (`[E609]`).
* `@u32 <expr>[, <expr> ...]` / `@i32 <expr>[, <expr> ...]` — emit 4-byte little-endian value(s) (`[E609]`).
* `@text "<str>"` — emit raw CP437 string bytes (no automatic NUL); accepts a string literal or a `@tmpl` parameter bound to a string literal.
* `@fill <count>, <byte>` — emit `<count>` copies of `<byte>` (or advance `pc` by `<count>` in virtual scopes). `<count>` must be a layout-time expression (§6.2, `[E601]`); `<count> == 0` is a valid no-op, and `<count> < 0` is a compile-time error (`[E408]`).
* **`@crc32 <scope>[, <scope2> ...]`:** Emits a fixed 4-byte little-endian IEEE 802.3 CRC-32 (reflected polynomial `0xEDB88320`, init `0xFFFFFFFF`, final XOR `0xFFFFFFFF`) computed over the emitted bytes of the listed scope(s) in order.
  * Target scope(s) must be emitted in the same `@output` file (`[E610]`).
  * Self-referential or nested `@crc32` (a target scope containing `@crc32`) is a fatal error (`[E611]`).

### 7.4 Midway Core Illustrative Example
```text
@tmpl oaex_v1_file(app, entry) {
    @text "OAEX"
    @u32 1
    @u32 app::start
    @u32 entry
    @u32 app::size
    @crc32 body
    @fill 8, 0
    body @displace app
}

bios {
    @const SYS_TEXT_PUTS = 0x82
    vram @at 0x2007_2000..0x2008_0000 {
        framebuf: @fill 38400, 0
        text_buf: @fill 4800, 0
    }
    code @at ? {
        text_puts:
            li a7, SYS_TEXT_PUTS
            ecall
            ret
    }
    @use code::*
}

main @at ? {
    entry:
        addi sp, sp, -16
        sw ra, 12(sp)
        la a0, msg
        call bios::text_puts
        li a0, 0
        lw ra, 12(sp)
        addi sp, sp, 16
        ret
    msg:
        @text "Hello from Midway Core!\n\0"
}

app @at 0x2001_0000 {
    @place main
    @place bios::code
}

exe_file @at 0 {
    @inst oaex_v1_file(app, main::entry)
}

@output "hello.oasis32-exe" exe_file
```

### 7.5 Midway Core Error Codes (Normative)
Conformant Midway Core implementations report the normative error codes referenced throughout Part I (`E1xx`–`E6xx`). Human-readable message text is non-normative (reference wording lives in [`midway_error_codes.txt`](midway_error_codes.txt)).

| Range | Category | Codes |
| :--- | :--- | :--- |
| **`E1xx`** | Lexical | `E101` unterminated string, `E102` invalid char literal, `E103` unterminated comment, `E104` invalid escape, `E105` invalid number/`_`, `E106` unexpected character |
| **`E2xx`** | Syntax *(coarse)* | `E200` syntax error, `E201` unexpected EOF, `E202` directive/statement not allowed in scope kind |
| **`E3xx`** | Names, Scopes, `@use`, `@import` | `E301` undefined symbol/path, `E302` duplicate declaration, `E303` reserved member name, `E304` scope used as integer, `E305` unresolved-scope reference, `E306` property on `namespace`, `E307` invalid `@use` target, `E308` `@use` conflict, `E309` import file missing, `E310` `@const` cycle |
| **`E4xx`** | Layout, `@at`, `@place`, `@displace`, `@output` | `E401` invalid `@at ?`, `E402` `@at <range>` in `pending`, `E403` `@at ..<end>` outside `anchored`, `E404` overflow/`end < start`, `E405` containment violation, `E406` overlap/`start < pc`, `E407` invalid `@align`, `E408` negative `@fill`, `E409` `@place` target not `@at ?` root, `E410` duplicate `@place`, `E411` `@displace` target unresolved, `E412` `@output` target unresolved, `E413` duplicate `@output` path, `E414` layout/placement cycle |
| **`E5xx`** | `@tmpl`/`@inst`, `@if` | `E501` static decl inside `@if`/`@tmpl`, `E502` `@if` condition not pure constant, `E503` `@inst` target not `@tmpl`, `E504` `@inst` arity mismatch, `E505` `@inst` invalid arg kind, `E506` `@inst` depth/step limit exceeded |
| **`E6xx`** | Expr, ISA, Data, `@crc32` | `E601` forward ref in layout expr, `E602` div/rem by zero, `E603` shift out of range, `E604` unknown mnemonic/reg/CSR, `E605` invalid operands, `E606` unaligned instruction `pc`, `E607` `c.*` inside `@norvc`, `E608` branch/jump out of range, `E609` imm/data out of range, `E610` `@crc32` target not in same `@output`, `E611` self/nested `@crc32` |

---

# Part II — Midway Plus

Midway Plus is a **purely additive** extension to Midway Core. Every Midway Core rule in Part I remains unchanged; Part II adds static types, typed static storage, typed constants, and embedded structured functions obeying the standard RISC-V **ILP32** calling convention (`a0–a7` args, `a0` return, `ra` return address, 16-byte-aligned `sp`, callee-saved `s0–s11`/`sp`/`gp`/`tp`, caller-saved `t0–t6`/`a0–a7`/`ra`, no heap runtime, no stack unwinding).

* **Normative Lowerability Invariant:** Every valid Midway Plus program must be type-checkable and lowerable into a valid **Midway Core** program without performing any address assignment, instruction sizing, or layout passes. Any Midway Plus construct that would require layout-time addresses to type-check or lower is invalid by design.

---

## 8. Additive Lexical & Scope Extensions

### 8.1 Additional Directives, Keywords & Terminators
* **Additional outer `@` directives & builtins:** `@fn`, `@asm_fn`, `@struct`, `@type`, `@static`, `@sizeof`, `@alignof`.
* **Inner `@fn` lexical rules (zero `@` sigils inside `@fn`):**
  * Statements inside `@fn` are `;`-terminated; newlines and comments (`//`, `/* ... */`) are treated as ordinary whitespace.
  * **Inner `@fn` bare keywords & builtins:** `let`, `const`, `static`, `if`, `else`, `while`, `for`, `loop`, `match`, `break`, `continue`, `return`, `null`, `true`, `false`, `fn`, `void`, `bool`, `u8`, `i8`, `u16`, `i16`, `u32`, `i32`, `sizeof`, `alignof`, `zext`, `sext`, `trunc`, `bitcast`, `ptr_to_u32`, `u32_to_ptr`.
  * **Reserved-word separation:** Outer reserved words (RISC-V mnemonics, registers, CSRs) are reserved only in the outer assembly layer; inner `@fn` bare keywords are reserved only inside `@fn` (so `loop:` remains a valid assembly label, and `let a0: u32 = 0;` is valid inside `@fn`).
* **`.` operator (runtime struct field access):** Strictly separated from `::` (compile-time scope paths), e.g., `bios::vram::ctrl.flags`, `p.next`.

### 8.2 Additional Scope, `@use`, `@displace` & `@const` Rules
* **Placement rules:**
  * `@struct` and `@type` are valid in **any outer scope** (`namespace`, `anchored`, or `pending`), including inside `@if` and `@tmpl` (enabling conditional types and templated structs). Direct value cycles in `@struct` are fatal errors.
  * `@static`, `@fn`, and `@asm_fn` are valid in **layout scopes only** (`anchored` or `pending`).
  * `start`, `end`, and `size` remain reserved scope member names (cannot name `@static`, `@fn`, `@asm_fn`, `@struct`, or `@type`), but are freely usable as local variables inside `@fn` or as `@struct` field names.
* **`@use` & `@displace`:**
  * `@use` preserves `@fn`, `@asm_fn`, `@static`, `@struct`, and `@type` symbol kinds.
  * `@static`, `@fn`, and `@asm_fn` are overtly location-bearing symbols and shift across `@displace` edges identically to raw labels.
* **`@if` / `@inst`:** Valid in any outer scope (never inside `@fn`).
* **Extended `@const` & pure constants:**
  ```text
  @const NAME: Type = <const_expr>      // explicitly typed constant
  ```
  * Supports any primitive type (`u8`..`i32`, `bool`, `*T`, or function pointer); in outer assembly (`li`, `@u32`, etc.), typed `@const`s evaluate to their underlying integer value (`false` = `0`, `true` = `1`). `&NAME` and assignment to `NAME` are errors.
  * **Type-level constants (`@sizeof` / `@alignof`):** `@sizeof(...)` and `@alignof(...)` are added to primary compile-time expressions and form a **type-level constant** tier between Core pure constants and layout-time expressions (§6.2). Type-level constants (pure constants plus `@sizeof`/`@alignof`) are evaluated after `@if`/`@inst` elaboration and before layout: they are valid in `[T; N]` array bounds, `@struct` field arrays, `match` patterns, `@const`, layout-time expressions (`@at`, `@align`, `@fill`), data directives, `@static` initializers, and inside `@fn`—and are **not** pure constants (so any expression depending on `@sizeof`/`@alignof`, directly, via `@const`, or via a `@tmpl` parameter, is invalid in `@if`/`@elif` conditions; `[E711]`).
  * **Untyped constants inside `@fn`:** Untyped **pure** and **type-level** constants adopt their contextual integer type with compile-time range checking. Untyped **layout-dependent** constants (involving `@pc`, `::start`, `::end`, or `::size`) have concrete type **`u32`** inside `@fn` (use `trunc(...)` or `bitcast(...)` if another type is needed), preserving layout-independent type-checking.

---

## 9. Type System & Static Data

### 9.1 Primitive & Compound Types
Every runtime expression value fits in a single 32-bit register:
* **Integers:** `u8`, `i8` (1 B, align 1); `u16`, `i16` (2 B, align 2); `u32`, `i32` (4 B, align 4). *(No `f32`/`f64`, no `i64`/`u64` in v1.)*
* **Boolean:** `bool` (1 B, align 1; values `false` = `0`, `true` = `1`).
* **Void:** `void` (valid only in `*void` `[E712]`; void functions omit `-> Type`).
* **Pointers:** `*T` (4 B, align 4), where `T` is any primitive, `void`, struct, or pointer type (unknown type name is `[E701]`). *(Taking `&arr` on a fixed-size array is disallowed `[E713]`; use `arr` directly or `&arr[0]` to obtain `*T`.)*
* **Fixed-size arrays:** `[T; N]` (size `N * @sizeof(T)`, align `@alignof(T)`), where `N` is a type-level constant `> 0` (`[E703]`, §8.2).
  * In expressions, an array (`@static`, struct field, or stack `let`) evaluates to a non-assignable `*T` rvalue pointing to element `0`.
  * `@sizeof` / `@alignof` (outer layer) and `sizeof` / `alignof` (inside `@fn`) accept either a **Type** (`sizeof(DirEntry)`) or a **named variable/field** (`sizeof(vram::text_buf)`), rejecting arbitrary runtime expressions (`sizeof(a + b)`, `sizeof("abc")`; `[E710]`). `sizeof(arr)` returns the full byte size `N * sizeof(T)`, not `4`.
* **Type aliases (`@type`):** Transparent/structural aliases for **any** type (including function-signature types; inline `fn(...)` types are also valid anywhere a type is expected):
  ```text
  @type EntryFn = fn(u32, **u8) -> i32
  @type Callback = fn(u32)
  @type NameBuf = [u8; 32]
  ```
  Function pointers are 4 B (align 4) and invoked via `fp(args...)` (`jalr`).

### 9.2 Structs (`@struct`)
```text
@struct DirEntry {
    name: [u8; 32],
    size: u32 = 0,
    flags: u8 = 0,
}
```
* Fields may be primitives, pointers (including self-referential `*Node`), function pointers, nested `@struct`s, or fixed-size arrays (`[T; N]` for primitives, pointers, or structs, with type-level constant lengths). Empty `@struct {}` (`[E704]`), duplicate/unknown field names (`[E706]`), and direct value cycles (`A` containing `B` containing `A`, `[E705]`) are fatal errors.
* **Layout:** Natural C alignment (1/2/4 B per field; total struct size rounded up to maximum field alignment). Emitted padding bytes in `@static` structs are guaranteed `0x00`.
* **Pointer-only ABI:** Structs may **not** be passed or returned by value, nor assigned wholesale (`s1 = s2`; `[E707]`); pass and return `*Struct`.
* **Initializers:** Fields may declare default compile-time initializers in `@struct`.
  * `@static s: Cfg` (omitted initializer): applies `@struct` defaults (and zeros for remaining fields) at compile time in emitted scopes; reserves space without emitting bytes in virtual scopes (`vram`, `bss`).
  * Stack `let s: Cfg;` (omitted initializer): reserves stack space **uninitialized** with zero runtime cost (ideal before passing `&s` as an out-parameter).
  * Stack `let s = Cfg {};` or `let s = Cfg { flags: 3, .. };`: explicitly emits initialization stores using specified fields + `@struct` defaults (and zero for any remaining fields). Omitting `..` requires all fields to be specified (`[E708]`); `Cfg {}` is shorthand for `Cfg { .. }`. Struct literals are valid only in `let` and `@static` initializers (`[E708]`).

### 9.3 Typed Static Storage (`@static`)
```text
@static count: u32 = 0
@static lut: [u8; 4] = [1, 2, 3, 4]
@static msg: [u8; _] = "Hello\n\0"
@static buf: [u8; 512]
@static ctrl: VideoCtrl
```
* Emits typed storage at `pc` (automatically aligning `pc` to the type's natural alignment first) and binds a typed symbol.
* Initializers support scalar constants, final addresses (`@static p: *u8 = msg`, `@static fp: EntryFn = main::entry`, `@static q: *u32 = &count`), array literals (`[1, 2, 3]`), string literals for `[u8; N]` / `[u8; _]` (raw bytes with no automatic NUL; exact length match required when `N` is explicit), and struct literals (`Cfg { flags: 3, .. }`). Bare string literals are not allowed as outer `*u8` pointer initializers (no hidden string pools in explicit layout blocks; declare `@static msg: [u8; _] = "hi\0"` and reference `msg` if a mutable `*u8` variable or pointer table is needed). Invalid `@static` initializers are `[E709]`.
* Omitted initializers emit `@struct` default field values / zero bytes in output scopes. In scopes omitted from `@output` (virtual regions like `vram`, `bss`), initializers are syntactically permitted for reusability, and no bytes are written to disk.
* `[T; _]` infers array length `N` from any array or string literal initializer.

### 9.4 Symbol-Kind Contract Across Assembly and `@fn`

| Outer Declaration | Symbol Kind | In Raw Assembly | Inside `@fn` |
| :--- | :--- | :--- | :--- |
| `foo { ... }` | Scope | Namespace / region (`foo::start`, `foo::size`) | Namespace (`foo::bar`, `foo::start`). Not a value. |
| `@const x = ...` / `foo::start` | Compile-time constant | Immediate integer (`li t0, x`) | Read-only rvalue (not assignable; `&x` invalid). |
| `lbl:` | Raw address label | Address (`la t0, lbl`, `j lbl`) | Read-only **`*void`** ("buyer beware"; cast before use). |
| `@static v: T` (scalar) | Typed static scalar | Address (`la t0, v`) | Mutable `T` lvalue (`v` reads/writes; `&v` is `*T`). |
| `@static a: [T; N]` | Typed static array | Address (`la t0, a`) | Non-assignable `*T` rvalue (`a[i]`; `sizeof(a)` = `N * sizeof(T)`). |
| `@static s: Struct` | Typed static struct | Address (`la t0, s`) | Struct lvalue (`s.field`; `&s` is `*Struct`). |
| `@fn f` / `@asm_fn g` | Typed function | Entry address (`call f`, `la t0, f`) | Callable (`f(...)`); value is function pointer. |

---

## 10. Embedded Functions (`@fn` & `@asm_fn`)

### 10.1 `@fn` and `@asm_fn`
```text
@fn add(a: u32, b: u32) -> u32 {
    return a + b;
}

@asm_fn bios_disk_read(lba: u32, buf: *u8) -> i32 {
    li a7, 0x42
    ecall
    ret
}
```
* **Alignment:** Automatically aligns `pc` to a **4-byte** boundary before emitting `@fn` or `@asm_fn`.
* **ABI & Parameter Rules:**
  * Maximum **8 parameters** in v1 (`[E801]`; passed in `a0–a7`; pass a `*Struct` if more are needed; extensible to ILP32 stack args later).
  * Sub-word values (`u8`/`u16`/`bool` zero-extended, `i8`/`i16` sign-extended to 32 bits) follow RV32 ILP32 register conventions across `a0–a7` and `a0`. Call target/argument errors are `[E812]` / `[E802]`.
* **`@fn` opacity:** Exposes only its callable entry point. Internal labels, locals, `const`s, and `static`s are strictly private and cannot be referenced from outside.
* **`@fn` restrictions:** No `goto`, no inline `asm()`, no jumping across function boundaries. Assumes a valid, 16-byte-aligned `sp` on entry and obeys standard RV32 ILP32.
* **`@asm_fn`:** Attaches a Midway Plus type signature to a raw RV32 assembly body and emits the label + body verbatim with no compiler prologue/epilogue. Labels inside `@asm_fn` are **private** to that function (write raw outer assembly if you need exported inner labels). An enclosing `@norvc { ... }` applies to `@asm_fn` (and `@fn`) bodies, and `@norvc { ... }` may also be used inside an `@asm_fn` body. Used for BIOS/DOS `ecall` wrappers, MMIO/`volatile` helpers (`read_u32`/`write_u32`), and special low-level routines.

### 10.2 Declarations Inside `@fn`
* **`let` (stack local, mutable by default):**
  * `let x: u32 = 0;` (explicit type required when RHS is untyped or omitted; `[E811]`).
  * `let p = &buf[0];` (type inferred when RHS has a concrete type).
  * `let tmp: [u8; 64];` (stack-allocated array or struct).
* **`const` (local compile-time constant):** `const N = 16;` or `const N: u32 = 16;`.
* **`static` (private persistent static storage):** `static state: u32 = 0;` — queued and emitted into the function's **tail pool** in deterministic source order immediately after `ret` (aligned), with zero runtime jump-over overhead.
* **Inner `{ ... }` blocks & shadowing:** Bare `{ ... }` blocks inside `@fn` create lexical scopes. Duplicate declarations in the same block are compile-time errors; inner blocks may shadow outer locals, parameters, or outer-scope symbols.

### 10.3 Statements & Control Flow
All statements inside `@fn` are `;`-terminated except block-ending control flow:
* Expression statements: `<expr>;` (discarding non-`void` return values, e.g. `bios::text_puts("hi\n");`, is permitted).
* Assignment & compound assignment: `=`, `+=`, `-=`, `*=`, `/=`, `%=`, `&=`, `|=`, `^=`, `<<=`, `>>=`. *(No `++` or `--`.)* Evaluation is **left-to-right**, and compound assignments evaluate the LHS address **once** (non-lvalue LHS is `[E807]`).
* Conditionals: `if cond { ... } else if cond2 { ... } else { ... }` (`cond` must have type `bool` `[E805]`; braces required).
* Loops:
  * `while cond { ... }` (`cond` must have type `bool`, `[E805]`)
  * `loop { ... }`
  * `for <init>; <cond>; <step> { ... }` *(C-style; `<init>` is a `let`, assignment, or empty, scoped to the loop; omitted `<cond>` means `true`, i.e., runs until `break`/`return`, otherwise `bool` `[E805]`; `<step>` is an assignment/call or empty; `continue;` executes `<step>` before re-testing `<cond>`; braces required)*
  * `break;` and `continue;` (affect innermost enclosing loop; outside a loop is `[E804]`).
* Integer/`bool` `match` (non-fallthrough):
  ```text
  match svc_id {
      0x0100 => { return 0; }
      0x0101 | 0x0102 => { return dos_version(); }
      _ => { return -1; }
  }
  ```
  * Scrutinee may be any integer type (`u8`..`i32`) or `bool`; patterns are compile-time literals or type-level `@const`s (including negative literals for signed types), with `a | b` multi-patterns and duplicate-pattern errors (`[E806]`).
  * `_` default arm is optional (if omitted and no arm matches, execution continues after `match`; required if `match` is relied on for definite return). `break;` inside `match` targets the enclosing loop.
* `return;` (void `@fn`) or `return expr;` (value-returning `@fn`). No implicit tail-expression return. Falling off the end of a non-`void` `@fn` without a definite `return` (structural check over `if`/`else`, exhaustive `match`, and `loop` without `break`), or returning a mismatched value, is a compile-time error (`[E803]`).

### 10.4 Expressions, Conversions & Runtime Semantics
* **Evaluation order:** **Left-to-right** for binary operators, function call arguments, and assignments.
* **No implicit integer conversions:** Binary operators require identical operand types (`[E702]`; untyped integer literals and untyped pure/type-level `@const`s adopt the sibling operand's type with compile-time range checking `[E609]`; untyped layout-dependent constants have type `u32`). Unary `-` on unsigned integer types is a compile-time error (`[E809]`).
* **Pointer operations:**
  * Dereference `*p`, address-of `&lvalue` (non-lvalue is `[E807]`), auto-deref `p.field` (single-level `*Struct`).
  * `p[i]`, `p + off`, `p - off`, `p += off`, `p -= off` accept `u32`, `i32`, or untyped integer literals and scale by `sizeof(T)`. (`*void` cannot be indexed or offset, `[E808]`.)
  * `p1 - p2` (same `*T`) yields `i32` element difference (`*void - *void` or mismatched `*T` is `[E808]`).
  * `<`, `<=`, `>`, `>=` are allowed on identical `*T` (unsigned address order); `==` and `!=` are allowed on identical `*T`, identical function-pointer types, or `*T` with `null` (comparing `*T` with `*void` requires `bitcast`; mismatched pointers are `[E808]`).
  * `null` adopts any `*T` or function-pointer type.
* **Conversion builtins (bare inside `@fn`; invalid target/source width or kind is `[E810]`):**
  * `zext(T, x)` — zero-extend unsigned integer to strictly wider unsigned integer (also permits `bool` -> any unsigned integer).
  * `sext(T, x)` — sign-extend signed integer to strictly wider signed integer.
  * `trunc(T, x)` — truncate integer to strictly narrower integer of the same signedness. *(Same-width `zext`/`sext`/`trunc` is a compile-time error.)*
  * `bitcast(T, x)` — same-width reinterpret between any two types of identical byte size (`u32 <-> i32`, `*T <-> *U`, `fn_ptr <-> *void`, etc.; not `bool`).
  * `ptr_to_u32(p)` — pointer / function pointer to `u32`.
  * `u32_to_ptr(T, addr)` — `u32` to `*U` or function-pointer type `T`.
* **Operator precedence (highest to lowest):**
  1. Primary, `()`, `[]`, `.`, `::`, calls
  2. Unary: `+`, `-`, `!` (logical on `bool`), `~` (bitwise on int), `*` (deref), `&` (addr-of)
  3. `*`, `/`, `%`
  4. `+`, `-`
  5. `<<`, `>>`
  6. `&`
  7. `^`
  8. `|`
  9. `==`, `!=`, `<`, `<=`, `>`, `>=` (yield `bool`)
  10. `&&` (short-circuiting on `bool`)
  11. `||` (short-circuiting on `bool`)
* **RV32IMAC hardware arithmetic semantics:**
  * Integer `+`, `-`, `*` wrap in two's complement at the **operand's declared width** (`u8`/`i8`/`u16`/`i16` results are masked/sign-extended back to 8 or 16 bits after narrow ALU ops; `u32`/`i32` pay zero extra masking cost).
  * `/` and `%` use RV32M `div`/`divu`/`rem`/`remu` hardware semantics (no trap on divide-by-zero).
  * `<<` and `>>` accept any **unsigned** integer (`u8`, `u16`, `u32`, or untyped non-negative literal) on the RHS regardless of LHS width, masking the shift count to the low 5 bits (`shamt & 31`); `>>` is arithmetic (`sra`) on signed types and logical (`srl`) on unsigned types, and narrow `<<` masks/sign-extends the result back to 8 or 16 bits.
* **String literals inside `@fn`:** Emit NUL-terminated CP437 bytes into the function's tail pool (in deterministic source order; no string deduplication in v1) and evaluate to `*u8`.

### 10.5 Midway Plus Illustrative Example
```text
@tmpl oaex_v1_file(app, entry) {
    @text "OAEX"
    @u32 1
    @u32 app::start
    @u32 entry
    @u32 app::size
    @crc32 body
    @fill 8, 0
    body @displace app
}

bios {
    vram @at 0x2007_2000..0x2008_0000 {
        @static framebuf: [u8; 38400]
        @static text_buf: [u8; 4800]
    }

    code @at ? {
        @asm_fn text_puts(s: *u8) -> i32 {
            li a7, 0x82
            ecall
            ret
        }
    }

    @use code::*
}

main @at ? {
    @fn entry(argc: u32, argv: **u8) -> i32 {
        bios::text_puts("Hello from Midway Plus!\n");
        bios::vram::text_buf[0] = '!';
        return 0;
    }
}

app @at 0x2001_0000 {
    @place main
    @place bios::code
}

exe_file @at 0 {
    @inst oaex_v1_file(app, main::entry)
}

@output "hello.oasis32-exe" exe_file
```

### 10.6 Midway Plus Error Codes (Normative)
In addition to all Midway Core error codes (§7.5), conformant Midway Plus implementations report the normative `E7xx`–`E8xx` error codes (reference wording in [`midway_error_codes.txt`](midway_error_codes.txt)):

| Range | Category | Codes |
| :--- | :--- | :--- |
| **`E7xx`** | Types, `@struct`, `@type`, `@static`, Typed `@const` | `E701` unknown type, `E702` type mismatch, `E703` invalid array length, `E704` empty `@struct`, `E705` `@struct` value cycle, `E706` unknown/duplicate field, `E707` struct by value, `E708` invalid struct literal, `E709` invalid `@static` initializer, `E710` invalid `@sizeof`/`@alignof` arg, `E711` `@sizeof`/`@alignof` in `@if`, `E712` bare `void`, `E713` `&arr` disallowed |
| **`E8xx`** | `@fn` & `@asm_fn` | `E801` `> 8` parameters, `E802` call arg mismatch, `E803` missing/mismatched `return`, `E804` `break`/`continue` outside loop, `E805` non-`bool` condition, `E806` invalid/duplicate `match`, `E807` non-lvalue/`@const` assign or `&`, `E808` invalid pointer op, `E809` unary `-` on unsigned, `E810` invalid conversion builtin, `E811` missing `let` type annotation, `E812` invalid call target |

---

# Appendix — Reference Compilation Strategy (Non-Normative)

Parts I and II define Midway's language semantics independent of compiler internals. Because Midway Plus is guaranteed lowerable to Midway Core without running any layout passes, the reference compiler is structured as a clean **two-stage streaming pipeline** (`Midway Plus → .core.mw → Midway Core → binary`) so each stage fits comfortably in Oasis32's 392 KB TPA without holding full source text or a whole-program AST in RAM:

### Stage A — Midway Plus Front-End (Lowers `.mw` → `.core.mw`)
* **Pass P0 (Static Index & Elaboration):** Walks the `@import` module graph once (deduplicated by normalized file path; cyclic `@import`s terminate via a visited-files set), indexing Stratum-1 static declarations (`@const`, `@tmpl`, `@use`, static scopes), evaluating pure `@const`s, and elaborating `@if`/`@elif`/`@else` and `@inst` (which can optionally be dumped as valid, `@if`-free, `@tmpl`-free Midway source via `--emit-expanded`, with `@line` tags and qualified module paths for debugging). Harvests `@type` aliases, `@struct` layouts, `@static` types, and `@fn`/`@asm_fn` signatures while skipping `@fn` bodies.
* **Pass P1 (Type-Check & Lower):** Streams the elaborated program, emitting `@line` tags for diagnostics, passing Midway Core constructs through verbatim, and lowering `@static`, `@asm_fn`, `@fn`, typed `@const`, and `@sizeof`/`@alignof` into pure Midway Core (`.core.mw`, inspectable via `--emit-core`).

### Stage B — Midway Core Back-End (Assembles `.core.mw` → `@output`)
* **Pass C0 (Static Index & Elaboration):** Walks the `@import` module graph once (visited-files set), indexing Stratum-1 static declarations (`(file_id, file_offset)` of scopes and `@tmpl`s, `@use` aliases, pure `@const`s) and supporting `--emit-expanded` for standalone Midway Core programs containing `@if`/`@inst`.
* **Pass C1 (Layout & Sizing):** Lays out `anchored` scopes (and `@at ?` scopes reached transitively via `@place`, seeking/re-streaming their source inline), resolving `@at`/`@align`, `@place`/`@displace`/`@inst`, layout-time expressions, `@crc32` 4-byte reservations, and instruction byte sizes. Unresolved `@at ?` scopes are skipped. Layout may optionally converge via **monotonic shrinking** (start pessimistic, only shrink in subsequent pass(es) until fixed point).
* **Pass C2 (Emission & Patching):** Emits final bytes for every `@output` target, resolves all final expressions (reporting an error on any reference from a resolved scope into an unresolved scope), writes 4 placeholder zero bytes for each `@crc32` while feeding tracked scope bytes into running 4-byte CRC accumulators, and seeks back to patch each `@crc32` placeholder at the end of emission.
