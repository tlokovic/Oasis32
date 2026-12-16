# Midway Language Specification (Draft v0.2)

Midway (`.mw`) is a whole-program `RV32IMAC_Zifencei` assembler with an embedded, statically typed function language. This specification defines the complete language across **Phase 1** (assembler and scoped-block layout core) and **Phase 2** (embedded `@fn`, `@asm_fn`, `@struct`, `@type`, and `@static` layer).

---

## 1. Overview, Target & Compilation Model

* **Target ISA:** `RV32IMAC_Zifencei` (32-bit little-endian RISC-V, hardware multiply/divide, compressed 16-bit instructions, `fence.i`), plus M-mode system/privileged instructions and Hazard3 `Xh3irq` CSRs.
* **Calling Convention:** Standard RISC-V **ILP32** ABI (`a0–a7` args, `a0` return, `ra` return address, 16-byte-aligned `sp`, callee-saved `s0–s11`/`sp`/`gp`/`tp`, caller-saved `t0–t6`/`a0–a7`/`ra`).
* **Whole-Program Compilation:** No `.o` object files, no ELF sections, no external linker, no heap runtime (`malloc`), and no stack unwinding.
* **Pass Model:**
  * **Pass 0 (Signatures & Types — Phase 2):** Walks the full `@import`/`@inject` DFS graph, collecting pure `@const`s, `@struct` layouts, `@type` aliases, `@static` types, and `@fn`/`@asm_fn` signatures while skipping `@fn` bodies.
  * **Pass 1 (Layout & Sizing):** Resolves scopes, `@start`/`@end`/`@align`, `@place`/`@displace`/`@tmpl`, layout `@const`s, and instruction byte sizes (including compiled `@fn` bodies). Layout may converge via **monotonic shrinking** (start pessimistic on Pass 1, only shrink in subsequent pass(es) until fixed point).
  * **Pass 2 (Emission & Patching):** Emits final bytes for every `@output` target and patches `@crc32` placeholders.

---

## 2. Lexical Structure

### 2.1 Source Encoding & Whitespace
* Source files use **CP437** 8-bit encoding.
* Whitespace: space (`0x20`), tab (`0x09`), carriage return (`0x0D`), newline (`0x0A`).
* **Statement terminators:**
  * **Outer layer (assembly & layout):** Statements are newline-terminated; `;` is optional (allows multiple statements on one line).
  * **Inner layer (inside `@fn`):** Statements are `;`-terminated; newlines are treated as ordinary whitespace.

### 2.2 Comments
Uniform across both outer and inner layers:
* Line comments: `//` to end of line.
* Block comments: `/* ... */` (non-nesting).

### 2.3 Identifiers, Sigils & Keywords
* **Identifiers:** `[A-Za-z_][A-Za-z0-9_]*`. Case-sensitive.
* **`@` sigil:** Reserved exclusively for compiler/assembler directives and expression builtins.
  * *Phase 1 outer directives:* `@start`, `@end`, `@align`, `@norvc`, `@u8`, `@i8`, `@u16`, `@i16`, `@u32`, `@i32`, `@text`, `@fill`, `@const`, `@tmpl`, `@place`, `@displace`, `@crc32`, `@output`, `@import`, `@inject`.
  * *Phase 2 outer/inner directives:* `@fn`, `@asm_fn`, `@struct`, `@type`, `@static`.
  * *Expression builtins:* `@pc`, `@sizeof`, `@zext`, `@sext`, `@trunc`, `@bitcast`, `@ptr_to_u32`, `@u32_to_ptr`.
* **Inner `@fn` bare keywords:** `let`, `const`, `if`, `else`, `while`, `for`, `loop`, `match`, `break`, `continue`, `return`, `null`, `true`, `false`, `fn`, `void`, `bool`, `u8`, `i8`, `u16`, `i16`, `u32`, `i32`.

### 2.4 Literals
* **Integer literals:** Untyped until constrained by context (compile-time range checked when narrowed; unary `-` negates any literal, e.g., `-0xFF`).
  * Decimal: `0`, `42`, `1_000`
  * Hexadecimal: `0x2001_0000`, `0XFF`
  * Binary: `0b1010_0101`, `0B11`
  * Optional `_` visual separators allowed within digits.
* **Escape sequences:** `\0`, `\b`, `\t`, `\n`, `\r`, `\\`, `\xHH` (exact 2 hex digits), plus `\"` in strings and `\'` in character literals. All other backslash escapes are compile-time errors.
* **Character literals:** Single CP437 byte in single quotes (`'A'`, `'\n'`, `'\0'`, `'\''`, `'\x1B'`), typed as an untyped integer in `0..255`.
* **String literals:** Double-quoted CP437 byte sequence (`"hello\n"`).
  * In outer `@text "..."`: emits raw bytes with **no** automatic NUL terminator.
  * In `@static` `[u8; N]` / `[u8; _]` initializers: emits raw bytes inline (no automatic NUL). Bare string literals are not allowed as outer `*u8` pointer initializers (no hidden string pools in explicit layout blocks; declare `@static msg: [u8; _] = "hi\0"` and reference `msg` if a mutable `*u8` variable or pointer table is needed).
  * Inside `@fn`: evaluates to `*u8` pointing to a **NUL-terminated** byte sequence in the function's tail pool.

---

## 3. Scopes, Namespaces & Name Resolution

### 3.1 Scopes (`{ ... }`)
Every `{ ... }` layout block is simultaneously a **layout region** and a **lexical namespace**:
* **Named scope:** `name { ... }`
* **Anonymous scope:** `{ ... }` (receives an untypeable internal name, hiding its inner symbols from outside).
* **Scopes are not integers:** A scope name cannot be used directly where an integer/address is expected; use `name::start`, `name::end`, or `name::size`.

### 3.2 Anchored vs. Floating Scopes
* **Anchored scope:** Has a concrete address, either by declaring `@start <expr>` as its first statement or by being nested directly inside an anchored scope.
  * Within an anchored scope, children lay out contiguously.
  * Independent anchored scopes (at top level, or inside an unplaced namespace scope) occupy independent address spaces and may appear in any order or overlap freely.
* **Floating scope:** A top-level scope (or child of a floating scope) with no `@start`.
  * Location-agnostic; cannot be passed directly to `@output` until anchored via `@place`.
  * A floating scope that is `@place`d **may not contain anchored children**. (A top-level scope containing anchored children acts purely as a namespace container.)

### 3.3 `@start`, `@end`, `@align` & Layout Invariants
* Every anchored scope exposes three read-only compile-time properties (reserved member names `start`, `end`, `size`, `deployed`, `staged` inside scopes):
  * `<scope>::start` — starting address (defaults to enclosing `pc`).
  * `<scope>::end` — address immediately after the scope's content (defaults to final `pc`).
  * `<scope>::size` — byte length (`end - start`).
* **`@start <expr>`** (must be the first layout statement in a scope):
  * On a top-level scope: sets the base address of a new address space.
  * On a nested scope inside an anchored scope: requires `<expr> >= pc`; emits zero padding to advance `pc` to `<expr>`.
* **`@end <expr>`** (must be the last layout statement in a scope):
  * Requires `<expr> >= pc` (fatal overflow error if content exceeds `<expr>`); emits zero padding to advance `pc` to `<expr>`.
* **`@align <n>`:** `<n>` must be a Pass-1-resolvable power of two; advances `pc` (zero-padding if emitted) to the next multiple of `<n>`.
* **Enforced invariants (fatal errors on violation):**
  1. `end >= start` for every scope.
  2. Containment: every nested anchored scope satisfies `inner.start >= outer.start` and `inner.end <= outer.end`.
  3. Non-overlap: sibling anchored scopes inside the same parent scope may not overlap.

### 3.4 Qualified Paths & Lexical Lookup
* **`::` vs. `.` (strict compile-time vs. runtime separation):**
  * `::` traverses **all compile-time scope paths and properties** (`foo::bar`, `foo::start`, `foo::size`, `foo::x`, `strings::len`, `dos::deployed::tramp::staged::start`, `vram::ctrl`).
  * `.` is strictly for **runtime struct field access** (`vram::ctrl.flags`, `p.next`).
* **Name resolution (2-pass stable shadowing):**
  * Pass 1 records every symbol under its fully qualified scope path.
  * Pass 2 resolves an unqualified name `sym` by walking outward up the active scope stack from innermost to outermost, returning the first match. Because Pass 1 has already discovered all symbols in the program, an inner `sym` consistently shadows an outer `sym` regardless of declaration order.
* **No top-level emission:** Instructions, data directives, labels, `@place`, and `@displace` are forbidden outside of a scope. Top-level items are limited to scopes, `@tmpl`, `@const`, `@struct`, `@type`, `@import`, `@inject`, and `@output`.

---

## 4. Multi-File Composition

* **`@import "<path>"` (at-most-once):** Loads the referenced `.mw` file in deterministic DFS order, deduplicated by normalized path. Imported files are evaluated at top-level namespace scope.
* **`@inject "<path>"` (verbatim):** Unconditionally splices the referenced file's contents at the current lexical and layout position (guarded by a maximum nesting depth, e.g. 16, to catch cycles).

---

## 5. Layout Composition: `@place`, `@tmpl`, `@displace`, `@norvc` & `@output`

### 5.1 Singleton `@place` (Floating Scopes)
```text
@place <floating_scope_path>
```
* Incorporates a named floating scope at the enclosing scope's current `pc` (anchoring it if the enclosing scope is anchored, or composing it into a larger floating scope otherwise).
* **At-most-once & path-preserving:** Each named floating scope may be `@place`d at most once, and `@place` binds its address **without changing its lexical path** (e.g., `strings::len` remains `strings::len` regardless of where `main` places `strings`).
* Unplaced floating scopes are not emitted. Referencing a symbol inside an unplaced floating scope (from assembly or `@fn`) is a Pass-2 fatal error.

### 5.2 Scope Templates (`@tmpl`)
```text
@tmpl name(p1, p2, ...) {
    ...
}
```
Instantiated inside any scope via `@place`:
```text
@place name(arg1, arg2, ...)          // anonymous instantiation (inner names hidden)
inst @place name(arg1, arg2, ...)     // named instantiation (accessible via inst::...)
```
* Parameters are untyped and checked upon instantiation; arguments may be compile-time integer expressions, string literals, or scope references.
* A `@tmpl` is always **floating** (it may not declare `@start` directly; the enclosing scope controls anchoring).
* Unlike singleton floating scopes, a `@tmpl` may be instantiated multiple times.
* Arguments are evaluated in the **caller's** lexical scope before entering the template body.

### 5.3 Nested `@displace` (`::deployed` and `::staged`)
```text
@displace <anchored_scope_path>       // anonymous displace (emits bytes; no staged view)
d @displace <anchored_scope_path>     // named displace (exposes d::deployed and d::staged)
```
* Emits `<anchored_scope>`'s bytes physically at the enclosing scope's current `pc` with **no padding**, while assembling its code and internal references as if starting at its declared `@start` (**deployed** address).
* Both anonymous and named `@displace` may be applied to the same anchored scope multiple times (e.g., staging the same `app` into both a `.oasis32-boot` and a `.oasis32-exe` output).
* **Arbitrary nesting depth:** Each active scope frame tracks `{ deployed_start, staged_start, pc }`, where `staged_start` is always in the **immediate enclosing scope's coordinate system**. On exit, `parent.pc += child.size`.
* **Internal references:** Bare references inside a displaced scope to its own labels resolve to their **deployed** addresses; references to outside symbols resolve normally.
* **External views (`::deployed` and `::staged` exist only on named `d @displace` sites):**
  * The pre-displaced anchored scope `s` itself does **not** expose `::staged` or `::deployed` (it simply exposes its normal deployed addresses `s::start`, `s::size`, `s::sym`).
  * A named displace site `d @displace s` exposes `d::deployed` and `d::staged`, each with `::start`, `::end`, `::size`, and inner symbols (`view::sym`), where `staged_sym = staged_start + (deployed_sym - deployed_start)`.
* **Outer-to-inner monotonicity invariant:** Across nested named displaced scopes, valid view chains consist of **zero or more `::deployed`s followed by zero or more `::staged`s — never `::staged` before `::deployed`**:
  * `dos::deployed::tramp::deployed::start` — valid (both deployed).
  * `dos::deployed::tramp::staged::start` — valid (`dos` deployed, `tramp` still staged inside `dos`).
  * `dos::staged::tramp::staged::start` — valid (neither deployed; raw byte offset in `file`).
  * `dos::staged::tramp::deployed::start` — **fatal error** (inner cannot be deployed while outer is still staged).

### 5.4 Width Control (`@norvc`)
```text
@norvc {
    ...
}
```
Forces uncompressed 32-bit encodings for all RISC-V instructions inside the block (required e.g. for `mtvec` vectored trap tables). Automatically restores the enclosing `RVC` setting at `}`.

### 5.5 Output Packaging (`@output`)
```text
@output "<outfile>" <anchored_scope_path>
```
* One or more `@output` directives may appear in a program. Each writes the emitted bytes of `<anchored_scope>` verbatim to `<outfile>`.
* Anchored scopes not referenced by any `@output` (directly or via `@displace`) emit zero bytes and act as zero-cost **virtual regions** (e.g., `vram`, `dpram`, `bss`).
* Binary formats (`"OAEX"`, `"OA32"`, multi-segment v2) are expressed in-language using `@tmpl`, nested `@displace`, `@crc32`, and virtual scopes. RP2350 `.uf2` packaging is handled by a separate host tool consuming Midway's raw Flash binary.

---

## 6. Compile-Time Constants & Expressions

### 6.1 `@const` Declarations
```text
@const NAME = <const_expr>            // untyped compile-time integer (Phase 1 & 2)
@const NAME: Type = <const_expr>      // explicitly typed constant (Phase 2)
```
* Emits no bytes and has no memory address (`&NAME` and assignment to `NAME` are errors).
* Untyped `@const`s evaluate in signed 64-bit integer arithmetic at compile time (to avoid intermediate 32-bit overflow in expressions like `(0x2008_0000 - 0x2001_0000)`) and range-check when materialized into a concrete 8/16/32-bit width.

### 6.2 Resolution Tiers
1. **Pure constants:** Literals, arithmetic/bitwise operators, other pure `@const`s, and `@sizeof(Type)` (Phase 2). Valid everywhere, including Pass-0 `@struct` and `@static` array bounds.
2. **Layout constants:** Expressions involving `@pc`, `<scope>::start`, `<scope>::end`, `<scope>::size`, `::staged`, or `::deployed`.
   * Valid in Pass-1/Pass-2 outer assembly and inside `@fn` expressions.
   * Invalid in Pass-0 `@struct`/`@static` array sizes.
   * Directives that alter layout (`@start`, `@end`, `@align`, `@fill` count) require **Pass-1-resolvable** expressions (constants and backward references only).

### 6.3 Compile-Time Operators & Precedence (Highest to Lowest)
1. Primary: literals, `@pc`, `@sizeof(...)`, identifiers / `::` paths, `(expr)`
2. Unary: `-`, `+`, `~`
3. Multiplicative: `*`, `/`, `%`
4. Additive: `+`, `-`
5. Shift: `<<`, `>>`
6. Bitwise AND: `&`
7. Bitwise XOR: `^`
8. Bitwise OR: `|`

---

## 7. Outer Assembly Layer (Phase 1)

### 7.1 RISC-V Instructions & Pseudoinstructions
* Standard `gas` mnemonics, operand order (`rd, rs1, rs2`), ABI register names (`zero`, `ra`, `sp`, `gp`, `tp`, `t0–t6`, `s0–s11`, `a0–a7`, `fp`), `x0–x31`, and M-mode / Hazard3 `Xh3irq` CSR names.
* Memory operands use `offset(rs1)` where `offset` is any assembly-time expression, including parenthesized expressions (`lw t0, (BASE + 4)(s0)`).
* Standard pseudoinstructions: `li`, `la`, `mv`, `nop`, `not`, `neg`, `seqz`, `snez`, `sltz`, `sgtz`, `j`, `jr`, `call`, `tail`, `ret`, `beqz`, `bnez`, `blez`, `bgez`, `bltz`, `bgtz`, `bgt`, `ble`, `bgtu`, `bleu`.

### 7.2 Labels
* `label:` defines a point address at the current `pc` inside the active scope.
* Accessible outside the scope as `scope::label`.

### 7.3 Anonymous Data Directives & `@crc32`
* `@u8 <expr>[, <expr> ...]` — emit 1-byte unsigned value(s) (range `0..255`).
* `@i8 <expr>[, <expr> ...]` — emit 1-byte signed value(s) (range `-128..127`).
* `@u16 <expr>[, <expr> ...]` / `@i16 <expr>[, <expr> ...]` — emit 2-byte little-endian value(s).
* `@u32 <expr>[, <expr> ...]` / `@i32 <expr>[, <expr> ...]` — emit 4-byte little-endian value(s).
* `@text "<str>"` — emit raw CP437 string bytes (no automatic NUL).
* `@fill <count> <byte>` — emit `<count>` copies of `<byte>` (or advance `pc` by `<count>` in virtual scopes). `<count>` must be Pass-1-resolvable.
* **`@crc32 <scope>[, <scope2> ...]`:** Reserves 4 bytes in Pass 1 (`pc += 4`); in Pass 2, writes 4 placeholder zeros, feeds emitted bytes of the listed scope(s) in order into an IEEE 802.3 CRC-32 accumulator, and back-patches the 4-byte little-endian CRC at end of Pass 2.
  * Target scope(s) must be emitted in the same `@output` file.
  * Self-referential or nested `@crc32` (a target scope containing `@crc32`) is a fatal error.

---

## 8. Type System & Static Data (Phase 2)

### 8.1 Primitive & Compound Types
Every runtime expression value fits in a single 32-bit register:
* **Integers:** `u8`, `i8` (1 B, align 1); `u16`, `i16` (2 B, align 2); `u32`, `i32` (4 B, align 4). *(No `f32`/`f64`, no `i64`/`u64` in v1.)*
* **Boolean:** `bool` (1 B, align 1; values `false` = `0`, `true` = `1`).
* **Void:** `void` (valid only in `*void`; void functions omit `-> Type`).
* **Pointers:** `*T` (4 B, align 4), where `T` is any primitive, `void`, struct, pointer, or array type.
* **Fixed-size arrays:** `[T; N]` (size `N * @sizeof(T)`, align `@alignof(T)`), where `N` is a Pass-0 pure constant `> 0`.
  * In expressions, an array (`@static`, struct field, or stack `let`) evaluates to a non-assignable `*T` rvalue pointing to element `0`.
  * `@sizeof(arr)` returns the full byte size `N * @sizeof(T)`, not `4`.
* **Named function-signature types:**
  ```text
  @type EntryFn = fn(u32, **u8) -> i32
  @type Callback = fn(u32)
  ```
  Function pointers are 4 B (align 4) and invoked via `fp(args...)` (`jalr`).

### 8.2 Structs (`@struct`)
```text
@struct DirEntry {
    name: [u8; 32],
    size: u32 = 0,
    flags: u8 = 0,
}
```
* Fields may be primitives, pointers, function pointers, or fixed-size primitive arrays (with Pass-0 constant lengths).
* **Layout:** Natural C alignment (1/2/4 B per field; total struct size rounded up to maximum field alignment).
* **Pointer-only ABI:** Structs may **not** be passed or returned by value, nor assigned wholesale (`s1 = s2`); pass and return `*Struct`.
* **Initializers:** Fields may declare default compile-time initializers in `@struct`.
  * `@static s: Cfg` (omitted initializer): applies `@struct` defaults (and zeros for remaining fields) at compile time in emitted scopes; reserves space without emitting bytes in virtual scopes (`vram`, `bss`).
  * Stack `let s: Cfg;` (omitted initializer): reserves stack space **uninitialized** with zero runtime cost (ideal before passing `&s` as an out-parameter).
  * Stack `let s = Cfg {};` or `let s = Cfg { flags: 3, .. };`: explicitly emits initialization stores using specified fields + `@struct` defaults (and zero for any remaining fields).

### 8.3 Typed Static Storage (`@static`)
```text
@static count: u32 = 0
@static lut: [u8; 4] = [1, 2, 3, 4]
@static msg: [u8; _] = "Hello\n\0"
@static buf: [u8; 512]
@static ctrl: VideoCtrl
```
* Emits typed storage at `pc` (automatically aligning `pc` to the type's natural alignment first) and binds a typed symbol.
* Omitted initializers emit default field values / zero bytes in output scopes, and reserve space without emitting bytes in virtual scopes (`vram`, `bss`).
* `[u8; _]` infers array length `N` from the string or array literal initializer.

### 8.4 Symbol-Kind Contract Across Assembly and `@fn`

| Outer Declaration | Symbol Kind | In Raw Assembly | Inside `@fn` |
| :--- | :--- | :--- | :--- |
| `foo { ... }` | Scope | Namespace / region (`foo::start`, `foo::size`) | Namespace (`foo::bar`, `foo::start`). Not a value. |
| `@const x = ...` / `foo::start` | Compile-time constant | Immediate integer (`li t0, x`) | Read-only rvalue (not assignable; `&x` invalid). |
| `lbl:` | Raw address label | Address (`la t0, lbl`, `j lbl`) | Read-only **`*void`** ("buyer beware"; cast before use). |
| `@static v: T` (scalar) | Typed static scalar | Address (`la t0, v`) | Mutable `T` lvalue (`v` reads/writes; `&v` is `*T`). |
| `@static a: [T; N]` | Typed static array | Address (`la t0, a`) | Non-assignable `*T` rvalue (`a[i]`; `@sizeof(a)` = `N * @sizeof(T)`). |
| `@static s: Struct` | Typed static struct | Address (`la t0, s`) | Struct lvalue (`s.field`; `&s` is `*Struct`). |
| `@fn f` / `@asm_fn g` | Typed function | Entry address (`call f`, `la t0, f`) | Callable (`f(...)`); value is function pointer. |

---

## 9. Embedded Function Layer (Phase 2)

### 9.1 `@fn` and `@asm_fn`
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
* **Alignment:** Midway automatically aligns `pc` to a valid RISC-V instruction boundary (2- or 4-byte) before emitting `@fn` or `@asm_fn`.
* **`@fn` opacity:** Exposes only its callable entry point. Internal labels, locals, `const`s, and `@static`s are strictly private and cannot be referenced from outside.
* **`@fn` restrictions:** No `goto`, no inline `asm()`, no jumping across function boundaries. Assumes a valid, 16-byte-aligned `sp` on entry and obeys standard RV32 ILP32.
* **`@asm_fn`:** Registers the Midway type signature in Pass 0 and emits the label + raw RV32 body verbatim with no compiler prologue/epilogue. Used for BIOS/DOS `ecall` wrappers, MMIO/`volatile` helpers (`read_u32`/`write_u32`), and special low-level routines.

### 9.2 Declarations Inside `@fn`
* **`let` (stack local, mutable by default):**
  * `let x: u32 = 0;` (explicit type required when RHS is untyped or omitted).
  * `let p = &buf[0];` (type inferred when RHS has a concrete type).
  * `let tmp: [u8; 64];` (stack-allocated array or struct).
* **`const` (local compile-time constant):** `const N = 16;` or `const N: u32 = 16;`.
* **`@static` (private persistent static storage):** `@static state: u32 = 0;` — queued and emitted into the function's **tail pool** immediately after `ret` (aligned), with zero runtime jump-over overhead.

### 9.3 Statements & Control Flow
All statements inside `@fn` are `;`-terminated except block-ending control flow:
* Assignment & compound assignment: `=`, `+=`, `-=`, `&=`, `|=`, `^=`, `<<=`, `>>=`. *(No `++` or `--`.)*
* Conditionals: `if cond { ... } else if cond2 { ... } else { ... }` (`cond` must have type `bool`; braces required).
* Loops:
  * `while cond { ... }`
  * `loop { ... }`
  * `for <init>; <cond>; <step> { ... }` *(C-style; `<init>`, `<cond>`, `<step>` each optional; braces required)*
  * `break;` and `continue;` (affect innermost enclosing loop).
* Integer `match` (non-fallthrough):
  ```text
  match svc_id {
      0x0100 => { return 0; }
      0x0101 => { return dos_version(); }
      _ => { return -1; }
  }
  ```
* `return;` (void `@fn`) or `return expr;` (value-returning `@fn`). No implicit tail-expression return.

### 9.4 Expressions, Conversions & Runtime Semantics
* **No implicit integer conversions:** Binary operators require identical operand types (untyped integer literals and untyped `@const`s adopt the sibling operand's type with compile-time range checking).
* **Pointer operations:**
  * Dereference `*p`, address-of `&lvalue`, auto-deref `p.field` (single-level `*Struct`).
  * `p[i]`, `p + off`, `p - off`, `p += off`, `p -= off` accept `u32`, `i32`, or untyped integer literals and scale by `@sizeof(T)`. (`*void` cannot be indexed or offset.)
  * `p1 - p2` (same `*T`) yields `i32` element difference.
  * `null` adopts any `*T` or function-pointer type; supports `==` and `!=`.
* **Conversion builtins:**
  * `@zext(T, x)` — zero-extend unsigned integer to wider unsigned integer.
  * `@sext(T, x)` — sign-extend signed integer to wider signed integer.
  * `@trunc(T, x)` — truncate integer to narrower integer.
  * `@bitcast(T, x)` — same-width reinterpret (`u32 <-> i32`, `*T <-> *U`, `fn_ptr <-> *void`, etc.).
  * `@ptr_to_u32(p)` — pointer / function pointer to `u32`.
  * `@u32_to_ptr(T, addr)` — `u32` to `*U` or function-pointer type `T`.
* **Operator precedence (highest to lowest):**
  1. Primary, `()`, `[]`, `.`, `::`, calls
  2. Unary: `-`, `!` (logical on `bool`), `~` (bitwise on int), `*` (deref), `&` (addr-of)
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
  * `<<` and `>>` mask shift counts to the low 5 bits (`shamt & 31`); `>>` is arithmetic (`sra`) on signed types and logical (`srl`) on unsigned types.
* **String literals inside `@fn`:** Emit NUL-terminated CP437 bytes into the function's tail pool and evaluate to `*u8`.

---

## 10. Illustrative Example (Phase 1 + Phase 2 Together)

```text
@tmpl oaex_v1_file(app, entry) {
    @text "OAEX"
    @u32 1
    @u32 app::start
    @u32 entry
    @u32 app::size
    @crc32 body
    @fill 8 0
    body @displace app
}

bios {
    @asm_fn text_puts(s: *u8) -> i32 {
        li a7, 0x82
        ecall
        ret
    }
}

vram {
    @start 0x2007_2000
    @static framebuf: [u8; 38400]
    @static text_buf: [u8; 4800]
    @end 0x2008_0000
}

main {
    @fn start(argc: u32, argv: **u8) -> i32 {
        bios::text_puts("Hello from Midway!\n");
        vram::text_buf[0] = '!';
        return 0;
    }
}

app {
    @start 0x2001_0000
    @place main
    @place bios
}

exe_file {
    @start 0
    @place oaex_v1_file(app, main::start)
}

@output "hello.oasis32-exe" exe_file
```

---

## 11. Spec Audit Findings (Implementability Review)

Issues surfaced by a fresh-eyes review checking whether two independent implementers (Python host + Oasis32 native) could build compliant, bit-identical implementations from this spec alone.

### 11.1 Blockers & Contradictions (Must Resolve First)
1. **Reserved `start` property vs. §10 `@fn start` (§3.3 vs. §10):** §3.3 reserves `start`, `end`, `size`, `deployed`, `staged` inside scopes, but §10 declares `@fn start(...)` inside `main { ... }` and references `main::start`.
2. **`@fill <count> <byte>` grammar ambiguity (§7.3, §10):** Without a comma, `@fill 8 - 1` is ambiguous between `<count>=8, <byte>=-1` and `<count>=7` missing `<byte>`. Needs `@fill <count>, <byte>`.
3. **Pass 0 / Pass 1 ordering with `@tmpl` (§1, §5.2):** If `@tmpl` can contain Phase-2 declarations (`@fn`, `@static`, `@struct`, `@type`), Pass 0 must expand `@tmpl` to discover instantiated symbols—or `@tmpl` must be restricted to Phase-1 items only.
4. **ISA, CSR, RVC & pseudo-instruction determinism (§1, §5.4, §7.1):**
   * Must enumerate exact M-mode instructions, CSR names/numbers (including Hazard3 `Xh3irq`), CSR pseudos (`csrr`/`csrw`/`csrs`/`csrc`/`csrwi`/`csrsi`/`csrci`), and numeric CSR IDs.
   * Must specify canonical RVC compression & monotonic-shrinking rules (whether explicit `c.*` is supported and whether auto-compression is deterministic) so Python and native builds produce identical addresses and `@crc32` hashes.
   * Must specify exact expansions for `li`, `la`, `call`, `tail` (scratch reg `t1`?), 1-operand `jal`/`jalr`, and out-of-range branches (error vs. relaxation).
5. **Compile-time `/` and `%` rounding & `>>` on signed 64-bit ints (§6.1, §6.3):** Python `//`/`%` floors toward $-\infty$ (`-7 // 2 == -4`), whereas C/RV32 `div`/`rem` truncates toward zero (`-7 / 2 == -3`). Must specify truncation-toward-zero (or floor), `>>` signedness, shift-range checks, and 64-bit overflow behavior.
6. **Nested floating scopes (§3.2):** Clarify whether `inner { ... }` inside floating `outer { ... }` lays out inline when `outer` is `@place`d, or is itself an independent unplaced floating scope.
7. **Missing `@alignof` builtin (§2.3, §6.2, §8.1):** §8.1 references `@alignof(T)`, which is missing from §2.3 and §6.2/§6.3.
8. **Sibling non-overlap invariant qualification (§3.2 vs. §3.3):** §3.3 Invariant #3 must qualify "sibling anchored scopes inside the same **anchored** parent scope" (since unplaced namespace containers permit overlapping anchored children).
9. **`@crc32` target on named `@displace` sites (§5.3, §7.3, §10):** §10 writes `@crc32 body` where `body` is a named displace site (`body @displace app`); §5.3 must state explicitly whether `body` (or `body::staged`) is valid in `@crc32`.

### 11.2 Underspecified Semantics (Divergence Risks)
* **Lexical (§2):** Block comments spanning newlines in outer layer (newline or space?); standalone `\r` handling; identifier collisions with registers (`a0`, `sp`), mnemonics (`add`, `ret`), and inner keywords (`loop`, `return`) in outer assembly; case sensitivity of mnemonics/registers/CSRs; `_` separator edge cases (`0x_FF`, `1__000`, leading `010`).
* **Scopes, `@import`/`@inject`, `@tmpl`, `@displace` (§3–§5):**
  * Relative vs. root-anchored lookup for leading segment of `a::b`; Pass-1 forward-reference & shadowing rules for `@const`/`@place`/`@displace`.
  * `@import`/`@inject` path base (importing file vs. root vs. CWD), path normalization, cyclic `@import` behavior (no-op vs. error), and allowed syntactic positions.
  * `@tmpl` argument binding (lexical/deferred, not eager Pass-1 value eval), free-variable scoping (lexical vs. dynamic), cycle prohibition, and 0-arg templates.
  * `@norvc { ... }` must explicitly **not** create an anonymous lexical scope; exact alignment rule for outer instructions at odd `pc` and `@fn`/`@asm_fn` (2-byte vs. 4-byte).
  * Recursive address formula for nested `@displace` depth $\ge 2$, `@pc` inside displaced scopes, cycle prohibition, and `@end` in floating scopes.
* **Type System & `@static` (§8):**
  * Whether nested `@struct` fields, `[Struct; N]`, `[*T; N]`, `[[T; M]; N]`, empty `@struct`, and self-referential pointer fields (`next: *Node`) are permitted.
  * `@type` scope (fn-types only or general aliases? structural vs. nominal? inline `fn(...)` types?).
  * `@sizeof` operand grammar (types + identifiers vs. arbitrary unevaluated expressions; `@sizeof("abc")`).
  * `@static` Pass-2 address initializers (`p = msg`, `fp = main::start`, `q = &count`), struct-literal initializers, `[T; _]` for non-`u8`, string length mismatch in `[u8; N]`, explicit initializers in virtual scopes, guaranteed `0x00` struct padding, and `&arr` type/legality.
* **`@fn` & `@asm_fn` (§9):**
  * Calls with $>8$ arguments (ILP32 stack slots vs. forbidden); sub-word (`u8`/`i8`/`u16`/`i16`/`bool`) register extension convention across `@fn` $\leftrightarrow$ `@asm_fn`; visibility of labels inside `@asm_fn`.
  * Evaluation order (binary ops, call args, assignment LHS vs. RHS; single-eval LHS for compound assignments).
  * Inner `{ ... }` block scoping, local/parameter/outer shadowing rules, `for` init/step grammar & `continue` semantics.
  * `match` scrutinee types, pattern forms (negatives, `@const`, `|`, ranges, duplicates), exhaustiveness (`_` required?), arm delimiters, `break` target.
  * Definite-return checking for non-`void` `@fn`.
  * Shift RHS type (`u8 << u32` vs. `u8 << u8`), unary `-` on unsigned, pointer `<`/`<=`/`>`/`>=` & `*void` equality, conversion corner cases (`bool`, same-width, `@bitcast` with `*T`/`bool`, compile-time use), struct literal `..` rules, and tail-pool ordering/deduplication.

### 11.3 Minor Clarifications
* Duplicate declaration errors in the same scope (§3.4).
* Typed `@const` usage in outer assembly & allowed types (`bool`, `*u8`) (§6.1).
* Confirm unary `+` asymmetry (§6.3 vs. §9.4) and omission of `*=`, `/=`, `%=` (§9.3).
* Expression statements discarding non-`void` return values (§9.3, §10).
* Exact IEEE 802.3 CRC-32 parameters: poly `0xEDB88320` (reflected), init `0xFFFFFFFF`, final XOR `0xFFFFFFFF` (§7.3).
* `@output` relative path base and duplicate filename collisions (§5.5).
* Top-level vs. nested placement rules for `@struct`, `@type`, `@tmpl`, `@output`, `@import` (§3.4).
* `@fill 0, <byte>` as valid no-op and `@text` accepting `@tmpl` string parameters (§7.3).
