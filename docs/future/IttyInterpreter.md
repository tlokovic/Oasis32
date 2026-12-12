# Oasis32 Itty Interpreter — Design & Architecture

**Design Document for a Bare-Metal RV32IMAC `itty` Interpreter under `Oasis32 DOS` and `disks/test_suite`**

This document specifies the architecture, data representations, compiler/VM design, garbage collector, host boundary, and conformance-testing strategy for implementing the `itty` programming language (defined in `../itty/README.md`, with reference implementation `../itty/itty.py` and data-driven conformance suite `../itty/itty_tests.txt`) natively on Oasis32.

---

## 1. Goal & System Envelope

### Goal
1. Build a conforming, bare-metal RV32IMAC assembly implementation of `itty` as a pure, RAM-testable core library (`lib/itty/`).
2. Run the exact `itty_tests.txt` conformance suite against that core inside `disks/test_suite` (**Tier 1 — pure RAM, zero SD I/O**).
3. Wrap the core in a thin `Oasis32 DOS` executable (`/dos/bin/itty`) using strictly public BIOS/DOS ABIs (`include/abi/`, `lib/dos/include/dos_abi.h`, `lib/oafs`, `lib/path`, `lib/strings`).

### System Envelope

| Resource | Specification | Itty Interpreter Implication |
| :--- | :--- | :--- |
| **CPU** | 126 MHz `RV32IMAC_Zifencei` (hw `mul`/`mulh`/`div`/`rem`) | Hardware `mulh` enables 3-instruction 32-bit overflow checks and exact 64-bit `muldiv`; `div`/`rem` match `itty` truncation-toward-zero semantics directly. |
| **DOS User RAM (TPA)** | **392 KB** (`0x2001_0000`–`0x2007_1FFF`) | After interpreter `.text`/`.rodata`/`.bss`, stacks, and compiled bytecode, **~280–320 KB** remains for the GC heap (~140–160 KB live semi-space). |
| **`test_suite` RAM** | **456 KB** (`0x2000_0000`–`0x2007_1FFF`) | Comfortably fits the existing test suite, `lib/itty`, `.incbin` of `itty_tests.txt` (~28 KB), and a dedicated test arena (~64–128 KB). |
| **Stack** | Grows down from `0x2007_2000`, **no hardware guard** | VM execution must be fully iterative (explicit `.bss` value & call stacks with bounds checks -> `ERR_RESOURCE`); parser recursion must enforce an explicit depth limit. |
| **Alignment** | `lw`/`sw` require 4-byte alignment (else trap) | 8-byte aligned heap objects satisfy RV32 rules and give 3 free low tag bits; fixed 4-byte bytecode instructions guarantee aligned 1-instruction fetch. |
| **Syscalls** | Synchronous BIOS & DOS `ecall`s (no callbacks) | Cheney GC cannot trigger mid-`ecall`, so passing pointers during `ecall`s is safe. |

---

## 2. High-Level Architecture: Bytecode Compiler + Iterative Stack VM

Unlike Scheme (where S-expressions serve directly as both data and AST, and evaluation is expression-oriented), `itty` is a **statically scoped imperative language** with hoisted block declarations, statement-level `if`/`while`/`ret`, and a requirement that **all reachable modules be lexed and parsed before any module executes**.

Because of these properties, `itty` is a much better fit for a **1-pass bytecode compiler + post-parse fixup resolver + iterative stack-based VM** than a tree-walking CEK evaluator:

1. **Zero runtime symbol tables or AST retention:** Once all modules are parsed and resolved, the entire compiler scratch arena (symbol table, scope trees, fixup list, source buffer) is discarded before execution begins, maximizing GC heap capacity.
2. **Flat, fast environment frames:** Every identifier resolves statically to a `(depth, slot_idx)` coordinate, a `(target_mod_id, slot_idx)` import reference, or a direct `Builtin` immediate ID. No runtime name lookups or `(sym . val)` alists.
3. **Simple iterative execution:** A flat fetch-decode-execute loop with explicit value and call stacks handles `if`, `while`, early `ret`, and arbitrary call depth with zero RISC-V `sp` growth.
4. **Compact footprint:** Fixed 4-byte instructions keep code density high (~8–16 KB for a 1,000-line program) while allowing 1-instruction aligned fetches and trivial in-place patching during fixup resolution.

### Three-Phase Execution Pipeline

```
Phase 1: Load, Lex, Parse & Emit (DFS over import graph)
  - Rejects ERR_LOAD (missing file, bad path, import cycle),
    ERR_LEX, and ERR_SYNTAX across ALL reachable modules
    before any semantic checks or execution begin.
  - Emits fixed-width 4-byte bytecode into the permanent Code Arena,
    recording unresolved identifier references in a temporary Fixup Table.
  - Records modules in DFS post-order.
        |
        v
Phase 2: Static Name Resolution & Validation
  - Wires direct imports per module (filtering `_`-prefixed privates,
    applying optional prefix, first-matching-import-wins).
  - Checks duplicate declarations/params, module-vs-import collisions,
    and read-only import assignments (ERR_NAME).
  - Patches every fixup in-place to OP_GET_LOCAL / OP_SET_LOCAL /
    OP_GET_UPVAL / OP_SET_UPVAL / OP_GET_MOD / OP_CONST_BUILTIN.
  - Discards the entire Compiler Scratch Arena.
        |
        v
Phase 3: VM Execution (DFS post-order over modules)
  - Splits remaining TPA into Cheney semi-spaces (from-space / to-space).
  - Allocates shared `argv` vector and per-module `Env` frames.
  - Executes each module's top-level bytecode in post-order.
  - Returns 0 on normal completion, `code` on `sys.exit(code)`,
    or `ERR_*` (1..8) on fatal error.
```

---

## 3. Memory Layout & Cheney Semi-Space GC

### TPA Arena Partitioning (Compile Time vs. Runtime)

The core library `itty_run()` operates entirely inside a single caller-provided **Arena** (`arena_base`, `arena_size`) plus a small fixed context struct. In DOS, the arena spans `[__bss_end, __stack_top - STACK_RESERVE)` (~320–340 KB); in `test_suite`, a fixed `.bss` buffer (e.g., 96–128 KB) is passed in.

```
During Phases 1 & 2 (Compile Time):
+-----------------------+---------------------------+-----------------------+
| Code & Const Arena -> |        (free gap)         | <- Compiler Scratch   |
| bytecode, const bytes,|                           | symbol table, scopes, |
| fn metadata, mod info |                           | fixups, file read buf |
+-----------------------+---------------------------+-----------------------+
^ arena_base                                                                ^ arena_end

During Phase 3 (Runtime):
+-----------------------+---------------------------+-----------------------+
| Code & Const Arena    |   Cheney From-Space (50%) |  Cheney To-Space (50%)|
| (immutable, non-GC)   |   8-byte aligned bump     |  8-byte aligned bump  |
+-----------------------+---------------------------+-----------------------+
^ arena_base            ^ heap_base (8-byte aligned)                        ^ arena_end
```

If the two pointers meet during Phases 1–2, compilation aborts cleanly with `ERR_RESOURCE`. Once Phase 2 finishes, the entire Compiler Scratch region is reclaimed for the Cheney semi-spaces.

### Cheney Collector Mechanics (Simplified for `itty`)
Because `itty` has no headerless cons pairs, **every object on the GC heap starts with a 32-bit header word**. This simplifies Cheney's `scan` loop compared to Scheme:
- **Allocation:** 8-byte aligned bump pointer (`alloc_ptr + aligned_size <= from_limit`). On exhaustion, trigger `itty_gc_collect()`; if still insufficient, abort with `ERR_RESOURCE`.
- **Forwarding:** When an object is evacuated to `to-space`, word 0 of the old object in `from-space` is overwritten with `(new_raw_ptr | 0x7)`. No live header ever ends in `111`, so `(w0 & 7) == 7` uniquely identifies a forwarded object.
- **Linear Scan (`O(1)` auxiliary stack):** Walk `scan` from `to_base` to `to_alloc`. Every word at `scan` is a valid Heap Object header:
  - Bit 6 (`P = 0`, Raw): payload is `count` raw bytes; advance `scan` by `align8(4 + count)`.
  - Bit 6 (`P = 1`, Traced): payload is `count` tagged 32-bit values; evacuate/rewrite each word, then advance `scan` by `align8(4 + 4 * count)`.
- **Root Set (all scanned and updated in place):**
  1. Fixed VM root block: `cur_env`, `argv_vec`, `mod_envs[0..num_mods-1]`, plus a small set of scratch root slots (`r0..r3`) used by multi-allocation builtins (e.g., `scat`, `fmt`, `vpush`, `spush`).
  2. Active Value Stack: `[vstack_base, vstack_ptr)`.
  3. Active Call Stack: `saved_env` word of every active frame in `[cstack_base, cstack_ptr)`.

---

## 4. Value Representation (32-Bit Tagged Words + Full 32-Bit Ints)

Every `itty` value fits in a single 32-bit register word. All heap allocations are **8-byte aligned** (low 3 bits `000`).

| Low 3 Bits | Kind | Payload / Meaning |
| :--- | :--- | :--- |
| `xx0` (bit 0 = `0`) | **Fixnum (31-bit signed)** | `val >> 1`, range `-1,073,741,824` (`-2^30`) to `+1,073,741,823` (`2^30 - 1`). |
| `011` (`3`) | **Heap Object** | Pointer to 8-byte aligned `{ header, payload... }`. |
| `101` (`5`) | **Immediate** | Non-pointer constants (`bit 7 = 0`, bits `[6:3]` = subtype, bits `[31:8]` = payload). |
| `111` (`7`) | **GC Forward** | `(new_raw_ptr \| 7)` written into word 0 during GC only; never visible to VM. |

*(Tag `001` is unused and reserved.)*

### Canonical Integer Invariant
`itty` requires full 32-bit signed two's-complement integers (`-2^31` to `2^31 - 1`). We combine **unboxed 31-bit fixnums** (fast path, zero allocation for loop counters, indices, bytes, and everyday integers) with **boxed 8-byte `BoxedInt` heap objects** for values outside `[-2^30, 2^30 - 1]`:

- **Canonical rule:** An integer in `[-2^30, 2^30 - 1]` is **always** represented as an unboxed fixnum; a `BoxedInt` is **only** allocated when bits 31 and 30 differ (`val < -2^30` or `val >= 2^30`).
- **Fast boxing check (4 instructions):**
  ```
  slli t0, a0, 1       # candidate tagged fixnum (bit 0 = 0)
  srai t1, t0, 1       # sign-extend bit 30 into bit 31
  bne  t1, a0, .box    # slow path: allocate 8-byte BoxedInt
  mv   a0, t0          # fast path: return tagged fixnum
  ```
- **Fast unboxing (`itty_unbox_int`):** If `(val & 1) == 0`, return `val >>_arith 1`. Else if `(val & 7) == 3` and header subtype is `SUB_BOXED_INT`, return `lw a0, 1(val)` (offset `+1` cancels tag `3` to reach payload word 0 at `+4`). Else raise `ERR_TYPE`.
- **Canonical equality win:** Because fixnum and `BoxedInt` ranges are strictly disjoint, a fixnum and a `BoxedInt` are *never* equal. `eq(fixnum, fixnum)` is a single `beq`.

### Header & Immediate Bit Layout

```
Immediate (tag 101, bit 7 = 0):
 31                         8   7   6..3   2..0
+----------------------------+---+------+------+
|     payload (24 bits)      | 0 | sub  | 101  |
+----------------------------+---+------+------+

Heap Object Header (tag 101, bit 7 = 1, stored at -3(ptr)):
 31                         8   7   6   5..3   2..0
+----------------------------+---+---+------+------+
|   length / count (24 bits) | 1 | P | sub  | 101  |
+----------------------------+---+---+------+------+
                               ^   ^     ^      ^
                               |   |     |      +-- 101 (never 111)
                               |   |     +--------- 3-bit subtype
                               |   +--------------- P: 0 = raw bytes, 1 = traced words
                               +------------------- 1 = header marker
```

### Complete Type Table

#### Immediates (`tag = 101`, `bit 7 = 0`) — 0 Heap Bytes
| Encoding | Name | Meaning |
| :--- | :--- | :--- |
| `0x05` | `VAL_UNINIT` | Uninitialized `var` slot sentinel (triggers `ERR_NAME` on read/assign). |
| `0x0D` | `VAL_EMPTY_BUF` | Sentinel for 0-capacity `Str`/`Vec` backing buffer (avoids allocating a buffer for `""` or `vec()`). |
| `(id << 8) \| 0x15` | `VAL_BUILTIN` | Standard library function ID (`0..N-1`); indexes a jump table in `.rodata`. |

#### Heap Objects (`tag = 011`, Header at `-3(p)`, Payload Word 0 at `+1(p)`)
| Class (`P`) | Subtype | Name | Payload Layout | Aligned Size | Notes |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Raw (`0`)** | `0` | **`BoxedInt`** | `int32_val` (4 B) | `8 B` | Canonical overflow fallback for ints outside `[-2^30, 2^30 - 1]`. |
| **Raw (`0`)** | `1` | **`RawBuf`** | `cap` raw mutable bytes | `align8(4 + cap)` | Backing byte array for `Str`; `cap` is `header >> 8`. Supports all bytes `0x00..0xFF`. |
| **Traced (`1`)** | `0` | **`Str`** | `buf_ptr`, `len_fixnum` (2 W) | `16 B` | Mutable, resizable string. Preserves reference identity across `spush` reallocations. |
| **Traced (`1`)** | `1` | **`Vec`** | `buf_ptr`, `len_fixnum` (2 W) | `16 B` | Mutable, resizable heterogeneous vector. Reference identity (`eq` is `beq`). |
| **Traced (`1`)** | `2` | **`ValBuf`** | `cap` tagged value words | `align8(4 + 4*cap)` | Backing element array for `Vec`; `cap` is `header >> 8`. Popped slots are cleared to `0` so GC reclaims dead refs. |
| **Traced (`1`)** | `3` | **`Closure`** | `env_ptr`, `fn_id_fixnum` (2 W) | `16 B` | User function closure; `fn_id` indexes the immutable `FnMeta` table in the Code Arena. |
| **Traced (`1`)** | `4` | **`Env`** | `parent_env`, `slot[0..n-1]` | `align8(4 + 4*(1+n))` | Lexical scope frame (`parent_env` is `VAL_EMPTY_BUF` at module scope). |

**Resizable Buffer Growth (`spush` / `vpush`):**
When `len == cap`, allocate a new `RawBuf` (min 8 bytes, else `cap * 2`) or `ValBuf` (min 4 words, else `cap * 2`), copy `len` items, and update `obj.buf_ptr`. The old buffer is left for Cheney GC. All live values (`obj` and pushed element) are rooted before allocation.

---

## 5. Lexer, Parser, Module Loader & Bytecode Compiler

### 5.1 Lexer (`itty_lex`)
Operates over a module's raw byte buffer (CP437) while tracking `(line, col)` for diagnostics:
- **Whitespace:** `0x09` (TAB), `0x0A` (LF), `0x0D` (CR), `0x20` (SPACE).
- **Comments:** `//` skips any bytes until `0x0A` or EOF. A lone `/` produces `ERR_LEX`.
- **Allowed bytes:** Outside strings and comments, any byte outside `0x21..0x7E` (and allowed whitespace) produces `ERR_LEX`.
- **Keywords vs. Identifiers:** Match `letter { letter | digit }` (`A-Z`, `a-z`, `_`, `0-9`), then check against the 7 keywords (`imp`, `fun`, `var`, `ret`, `if`, `else`, `while`).
- **Integer literals (`[ "-" ] digit { digit }`):**
  - `-` must be immediately followed by a digit (`ERR_LEX` otherwise).
  - Base 10 only (leading zeros allowed, e.g. `007`, `-0`).
  - **Overflow-safe unsigned accumulation:** Accumulate `acc` as `uint32_t` with limit `2147483647` (positive) or `2147483648` (`0x80000000`, negative). Before each digit `d`: check `acc > 214748364` or `(acc == 214748364 && d > limit_last_digit)` -> `ERR_LEX`. This handles `-2147483648` cleanly without 64-bit arithmetic.
- **String literals:** Reject unescaped `0x0A`/`0x0D` and unterminated strings (`ERR_LEX`). Support exact escapes `\"`, `\\`, `\n`, `\r`, `\t`, `\b`, `\xHH` (2 hex digits); any other escape -> `ERR_LEX`. Decoded bytes are stored directly into the permanent Constant Pool (with `len`, supporting embedded `0x00`).

### 5.2 Module Graph Loader (`itty_load`)
1. Normalize entry path to a canonical absolute path via `lib/path:path_resolve`.
2. Perform DFS starting from the entry module, tracking per-module state (`VISITING` / `VISITED`) keyed by canonical absolute path:
   - Re-entering a `VISITING` module -> `ERR_LOAD` (import cycle).
   - Re-entering a `VISITED` module -> reuse its `mod_id`.
3. For each module:
   - Read source bytes via the host `read_file` callback (`ERR_LOAD` on failure).
   - Lex and parse the entire file (`ERR_LEX`, `ERR_SYNTAX`).
   - For each `imp [prefix] "path";` in order:
     - Reject any path containing `0x00` (`ERR_LOAD`).
     - If `path` matches a language-provided module name (`"sys"`, `"val"`, or future Oasis32 modules), record a stdlib import `(prefix, STDLIB_ID)`.
     - Otherwise resolve `path` relative to the importing module's parent directory via `lib/path:path_resolve` (which lexically normalizes `.` and `..`, handling paths like `"./sub/../a.ity"` even if `sub/` does not exist) and recursively visit it.
4. Append the finished module to the post-order list.

### 5.3 Parser & Single-Pass Bytecode Emitter (`itty_parse`)
Recursive descent matching the EBNF in `itty/README.md` (`file`, `import`, `stmts`, `stmt`, `expr`, `funcall`, `funexpr`), with an explicit `parse_depth` counter capped at `MAX_PARSE_DEPTH` (e.g., 64 -> `ERR_RESOURCE`).

**Handling Hoisted `var` Declarations & Deferred Resolution:**
Because `var x = ...;` is hoisted to the start of its enclosing block (and may be referenced by earlier statements or inner closures before its declaration line):
1. Maintain a compile-time **Scope Tree** in the Scratch Arena: each scope records `parent_scope_id`, `is_fun_scope`, `first_var_idx`, `var_count`, and its list of `(sym_id, slot_idx, line)` declarations.
2. Entering a block (`if`, `else`, `while`) emits a placeholder `OP_PUSH_ENV 0`; exiting patches the count to `var_count` (or patches `OP_PUSH_ENV` to `OP_NOP` and omits `OP_POP_ENV` if `var_count == 0`).
3. Function expressions (`fun(p1, p2) { ... }`) emit a `OP_JMP` over the function body (or emit into a separate/contiguous code stream), create a `FnMeta { entry_ip, param_count, var_count }` entry in the Code Arena, and emit `OP_MAKE_CLOSURE fn_id`. At the end of every function body, emit `OP_FALLOFF` (raises `ERR_CALL` if reached without `ret`).
4. Identifier reads (`id`) and assignments (`id = expr;`) emit a 4-byte placeholder (`OP_UNRES_GET` / `OP_UNRES_SET`) and append a fixup `{ bc_offset, scope_id, sym_id, is_assign, line }` to the Scratch Arena's Fixup Table.
5. `ret expr;` outside a function records a deferred `ERR_CALL` (or emits `OP_ERR_CALL`) so Phase 1 never masks a later `ERR_LEX`/`ERR_SYNTAX` with `ERR_CALL`.

**Phase 2 (Resolve & Validate):**
After ALL reachable modules succeed in Phase 1:
1. Validate duplicate parameters / duplicate `var`s in each scope (`ERR_NAME`) and `ret` outside function (`ERR_CALL`).
2. For each module, build its effective import bindings by walking its `imp` list in order:
   - Skip target symbols starting with `_`.
   - Prepend `prefix` (if any) to form `eff_name`.
   - If `eff_name` collides with any module-level `var` in this module -> `ERR_NAME`.
   - First matching import wins if multiple `imp`s expose `eff_name`.
3. Walk every fixup `{ bc_offset, scope_id, sym_id, is_assign }`:
   - Search `scope_id` outward (`depth = 0, 1, ...`) up to module scope:
     - Found at `depth == 0`: patch to `OP_GET_LOCAL slot` / `OP_SET_LOCAL slot`.
     - Found at `depth > 0`: patch to `OP_GET_UPVAL (depth, slot)` / `OP_SET_UPVAL (depth, slot)`.
   - Else search the module's direct imports:
     - Found in stdlib: if `is_assign` -> `ERR_NAME`; else patch to `OP_CONST_BUILTIN builtin_id`.
     - Found in imported user module `(target_mod_id, slot)`: if `is_assign` -> `ERR_NAME`; else patch to `OP_GET_MOD (target_mod_id, slot)`.
   - Else (undeclared): `ERR_NAME`.
4. Discard the entire Compiler Scratch Arena.

### 5.4 Fixed-Width 32-Bit Bytecode ISA

Every instruction is a single 4-byte word (`bits [7:0]` = opcode, `bits [31:8]` = operands):
- **Format A (`imm24`):** `[imm24 : 24 | op : 8]` (signed or unsigned 24-bit operand)
- **Format B (`a8, b16`):** `[b16 : 16 | a8 : 8 | op : 8]` (e.g., `depth:8`, `slot:16`)

| Opcode | Format | Semantics |
| :--- | :--- | :--- |
| `OP_NOP` | — | No operation (used when eliding 0-var block `OP_PUSH_ENV`). |
| `OP_CONST_FIX` | `s24` | Push signed 24-bit integer as unboxed fixnum (`val << 1`). Covers ~99.9% of int literals in 1 word. |
| `OP_CONST_INT` | `u24` | Push 32-bit integer from `const_ints[idx]` (canonicalized to fixnum or `BoxedInt`). |
| `OP_CONST_STR` | `u24` | Allocate fresh mutable `Str` + `RawBuf` copying `const_strs[idx]` bytes; push onto stack. |
| `OP_CONST_BUILTIN` | `u24` | Push immediate `VAL_BUILTIN(id)`. |
| `OP_MAKE_CLOSURE` | `u24` | Allocate `Closure(cur_env, fn_id)`; push onto stack. |
| `OP_POP` | — | Discard top of value stack (for `ExprStmt`). |
| `OP_INIT_LOCAL` | `u24` | Pop value, store into `cur_env.slot[idx]` (no `UNINIT` check). |
| `OP_GET_LOCAL` | `u24` | Load `cur_env.slot[idx]`; if `VAL_UNINIT` -> `ERR_NAME`; push. |
| `OP_SET_LOCAL` | `u24` | Check `cur_env.slot[idx] != VAL_UNINIT` (else `ERR_NAME`); pop & store. |
| `OP_GET_UPVAL` | `d8, s16` | Walk `d` parents from `cur_env`, load `slot[s]`; check `!= VAL_UNINIT`; push. |
| `OP_SET_UPVAL` | `d8, s16` | Walk `d` parents from `cur_env`, check `slot[s] != VAL_UNINIT`; pop & store. |
| `OP_GET_MOD` | `m8, s16` | Load `mod_envs[m].slot[s]`; check `!= VAL_UNINIT`; push. |
| `OP_PUSH_ENV` | `u24` | Allocate `Env(parent=cur_env, n_slots)` initialized to `VAL_UNINIT`; set `cur_env`. |
| `OP_POP_ENV` | — | `cur_env = cur_env.parent`. |
| `OP_JMP` | `s24` | `ip += s24` (word offset). |
| `OP_JMP_IF_FALSE` | `s24` | Pop cond; unbox int (`ERR_TYPE` if non-int); if `cond == 0`, `ip += s24`. |
| `OP_CALL` | `u24` | Call with `argc` args on stack above `callee` (see §6.1). |
| `OP_RET` | — | Pop return value, pop `CallFrame`, restore `ip`/`cur_env`, push return value. |
| `OP_FALLOFF` | — | Fatal `ERR_CALL` (function reached end without `ret`). |
| `OP_HALT_MOD` | — | End of module top-level code; return to module runner. |

*(Placeholders `OP_UNRES_GET` / `OP_UNRES_SET` exist only during Phase 1 and are overwritten in Phase 2.)*

---

## 6. VM Execution & Standard Library

### 6.1 VM Loop, Stacks & Calls
- **Dedicated `.bss` stacks (in VM context):**
  - **Value Stack (`vstack`):** e.g., 2,048 entries (8 KB) of tagged 32-bit values; explicit overflow check before every push -> `ERR_RESOURCE`.
  - **Call Stack (`cstack`):** e.g., 512 frames × 8 bytes = 4 KB (`{ saved_ip, saved_env }`); explicit overflow check on `OP_CALL` -> `ERR_RESOURCE`.
- **`OP_CALL argc` sequence (GC-safe):**
  1. Peek `callee = vstack[sp - argc - 1]`.
  2. If `callee` is `VAL_BUILTIN(id)`: dispatch to builtin handler with `(ctx, args_ptr = &vstack[sp - argc], argc)`. Handler validates arity (`ERR_CALL`) and types (`ERR_TYPE`), computes result (rooting any temporaries; `args` remain rooted on `vstack` throughout!), then VM pops `argc + 1` words and pushes result.
  3. If `callee` is `Closure`:
     - Look up `FnMeta` via `fn_id`. Check `argc == param_count` (else `ERR_CALL`).
     - Check `cstack` space (else `ERR_RESOURCE`).
     - Allocate `new_env` with `param_count + var_count` slots (**while `callee` and `args` are still rooted on `vstack`!**).
     - Reload `callee` from `vstack` (in case GC moved it!), set `new_env.parent = callee.env`, copy `args[0..argc-1]` into `new_env.slot[0..argc-1]`, fill remaining `var_count` slots with `VAL_UNINIT`.
     - Pop `argc + 1` words from `vstack`, push `{ ip, cur_env }` to `cstack`, set `cur_env = new_env`, `ip = meta.entry_ip`.
  4. Otherwise: raise `ERR_TYPE`.
- **Cooperative DOS Yielding:** Decrement a step counter on backward jumps (`OP_JMP`) and `OP_CALL`; every ~1,024 steps invoke the host `yield(ctx)` callback (which calls `DOS_SYS_YIELD` under DOS, or is a no-op in `test_suite`).

### 6.2 `val` Module Implementation Notes (RV32IM)

All `val` primitives are `VAL_BUILTIN` immediates (0 heap bytes). Key RV32IM derivations:

| Operation | Exact RV32IM Implementation & Edge Cases |
| :--- | :--- |
| **`add(a, b, ...)`** | Fold left-to-right. `sum = a + b`; overflow iff `((a ^ sum) & (b ^ sum)) < 0` -> `ERR_DOMAIN`. |
| **`sub(a, b, ...)`** | Fold left-to-right. `diff = a - b`; overflow iff `((a ^ b) & (a ^ diff)) < 0` -> `ERR_DOMAIN`. |
| **`mul(a, b, ...)`** | Fold left-to-right. `lo = mul(a, b); hi = mulh(a, b)`; overflow iff `hi != (lo >>_arith 31)` -> `ERR_DOMAIN`. |
| **`div(a, b)`** | If `b == 0` or `(a == 0x80000000 && b == -1)` -> `ERR_DOMAIN`. Else RV32 `div a, b` (hardware truncates toward zero). |
| **`mod(a, b)`** | If `b == 0` -> `ERR_DOMAIN`. Else RV32 `rem a, b` (hardware matches `div` sign and returns `0` for `INT32_MIN % -1`). |
| **`neg(a)`** | If `a == 0x80000000` -> `ERR_DOMAIN`. Else `sub zero, a`. |
| **`muldiv(a, b, c)`** | If `c == 0` -> `ERR_DOMAIN`. Compute signed 64-bit `(hi, lo) = (mulh(a,b), mul(a,b))`. Record `neg = (hi ^ c) < 0`. Convert `(hi, lo)` and `c` to unsigned magnitudes `(u_hi, u_lo)` and `u_c`. If `u_hi >= u_c` -> `ERR_DOMAIN` (quotient >= `2^32`). Run 32-iteration restoring unsigned 64/32 division -> `q`. Check `q <= 0x7FFFFFFF` (if `!neg`) or `q <= 0x80000000` (if `neg`), else `ERR_DOMAIN`. Apply sign if `neg`. |
| **`shl`/`shr_s`/`shr_u`** | Unsigned check `bgeu n, 32, err_domain` catches both `n < 0` and `n > 31` in one instruction; then `sll`/`sra`/`srl`. |
| **`band`/`bor`/`bxor`/`bnot`** | Fold left-to-right on raw 32-bit two's-complement bits (`and`/`or`/`xor`/`not`), no overflow. |
| **`lt`/`le`/`gt`/`ge`** | Signed `slt` comparisons, returning fixnum `0` (`0x00`) or `1` (`0x02`). |
| **`and`/`or`/`not`** | Eager (all args already evaluated); validate EVERY arg is int (`ERR_TYPE` even if an earlier arg already determined the result, e.g. `and(0, "x")` -> `ERR_TYPE`). |
| **`eq`/`ne`** | Ints: canonicalized (fixnum == fixnum via `beq`; `BoxedInt` == `BoxedInt` via payload compare). Strings: compare `len`, then byte-for-byte over `RawBuf`. Vectors: reference identity (`beq`). Functions (`Closure`/`VAL_BUILTIN`) or mismatched types: always `0`. |
| **`str`/`slen`/`sget`/`sset`/`spush`/`spop`** | `str(len, b)`: `len < 0` -> `ERR_DOMAIN`. Index checks: unsigned `bgeu idx, len, err_domain` catches negative and OOB in one branch. `sget`/`spop` return `0..255`; `sset`/`spush` mask `byte & 0xFF` and return `0`. |
| **`scat`/`fmt`** | Min 1 arg (`ERR_CALL`). Two-pass or growing `Str` into a fresh allocation (always returns a new `Str` even for 1 arg). `fmt` formats ints in base 10, strings as raw bytes, vectors as `<vec>`, functions as `<fun>`. |
| **`vec`/`vlen`/`vget`/`vset`/`vpush`/`vpop`** | `vec(...)` accepts 0+ args. `vget`/`vset` use unsigned `bgeu idx, len, err_domain`. `vpop` clears the vacated `ValBuf` slot to `0` before returning. |

### 6.3 `sys` Module
- **`argv()`:** 0 args (`ERR_CALL` otherwise). Returns the pre-built, GC-rooted `argv_vec` (a shared `Vec` of shared `Str`s, where element `0` is the canonical absolute entry path).
- **`exit(code)`:** 1 int arg (`ERR_CALL`/`ERR_TYPE`). Unwinds cleanly out of `itty_run()` returning `code` (the DOS executable returns `a0 = code` to DOS; `test_suite` compares `code` against `@EXPECT_RC`).
- **`print(...)`:** Min 1 arg (`ERR_CALL`). Formats each argument with the same rules as `fmt(...)` and emits raw bytes via the host `write_stdout(ctx, ptr, len)` callback. Returns `0`.

### 6.4 Fatal Error Unwinding
All errors (`ERR_LOAD = 1` .. `ERR_RESOURCE = 8`) call a single `itty_fatal(ctx, code, msg_cstr, file_cstr, line)` helper:
1. Formats `ERROR: <file>:<line>: <msg>\n` (or `ERROR: <msg>\n` when no source location applies) and invokes `host_ops->write_error(...)`.
2. Restores the saved `sp` and callee-saved registers (`s0`–`s11`, `ra`) from `ctx->abort_jmpbuf` and returns `a0 = code` directly from `itty_run()`.
This guarantees clean return to both `disks/test_suite` (which runs ~100 tests sequentially in one boot) and `Oasis32 DOS` (which reclaims the TPA and restores the UI).

---

## 7. Host Boundary, DOS Executable & `disks/test_suite` Integration

### 7.1 Pure Core vs. Thin Host Glue

```
Pure Core — lib/itty/ (Zero BIOS/DOS/OAFS Dependencies; 100% RAM Unit-Testable)
  +------------------+     +------------------+     +------------------+
  | 1. itty_gc       | <-- | 2. itty_lex /    | <-- | 3. itty_parse /  |
  | Cheney GC,       |     |    itty_load     |     |    itty_resolve  |
  | tagged values,   |     | CP437 lexer,     |     | RD parser, 4B    |
  | boxed int32      |     | DFS graph + path |     | emitter, fixups  |
  +------------------+     +------------------+     +------------------+
           ^                                                  ^
           |               +------------------+               |
           +-------------- | 4. itty_vm +     | --------------+
                           |    itty_stdlib   |
                           | iterative VM,    |  <-- Host Ops Vtable:
                           | val & sys mods   |      read_file, write_stdout,
                           +------------------+      write_error, yield
                                    ^
          +-------------------------+-------------------------+
          |                                                   |
          v                                                   v
Thin DOS Shell (disks/dos/install/itty/)      Conformance Runner (disks/test_suite)
  - DOS OAEX entry (argv, DOS_GET_CWD)          - Tier 1 pure RAM (zero SD I/O)
  - lib/oafs file loader (single oafs_disk)     - .incbin of itty_tests.txt
  - DOS_CONSOLE_PUTS + DOS_SYS_YIELD            - In-RAM mock VFS from @FILE blocks
  - Installed at /dos/bin/itty                  - Exact RC + raw stdout verification
```

### 7.2 Host Ops Vtable (`itty_host_ops`)
Passed into `itty_run(host_ops, host_ctx, entry_abs_path, argc, argv, arena_base, arena_size)`:
1. `read_file(host_ctx, abs_path_cstr, dst_buf, max_bytes) -> bytes_read | -1`
   - Reads the full module file into the compiler's temporary scratch buffer.
   - Returns `-1` if missing/unreadable (`ERR_LOAD`), or `-2` if larger than `max_bytes` (`ERR_RESOURCE`).
2. `write_stdout(host_ctx, bytes_ptr, len)`
   - Emits exact raw bytes from `sys.print(...)`.
3. `write_error(host_ctx, cstr)`
   - Emits diagnostic lines prefixed with `"ERROR: "`.
4. `yield(host_ctx)`
   - Periodic cooperative yield hook (may be `0` / no-op).

### 7.3 Running `itty_tests.txt` Inside `disks/test_suite` (Tier 1 — Pure RAM)
Following the existing `.incbin` pattern used by `dos_tools_test.S`:
1. `lib/itty/src/itty_conformance_test.S` embeds `itty_tests.txt` via `.incbin` (with `OBJECT_DEPENDS` in `disks/test_suite/CMakeLists.txt`).
2. The runner iterates through every `@TEST <name>` record directly in the `.incbin` memory image (zero file-content copying):
   - Parses optional `@ARGS` into a small `argv` table (e.g., up to 16 args).
   - Parses `@FILE <rel_path>` sections (defaulting to `main.ity`), normalizing each path against `/` via `lib/path:path_resolve` into a small in-RAM file table `(abs_path, content_ptr, content_len)` (e.g., up to 16 files per test).
   - Parses `@EXPECT_RC` (decimal or symbolic `ERR_LOAD`..`ERR_RESOURCE`) and records the `@EXPECT_OUTPUT` byte slice.
3. Invokes `itty_run()` with:
   - Mock `read_file`: looks up `abs_path` in the current test's `@FILE` table and copies its bytes (normalizing `\r\n` -> `\n` to match `itty_test.py`).
   - Mock `write_stdout`: appends raw bytes into a canary-guarded 4 KB `.bss` capture buffer.
   - Mock `write_error`: captures into a small diagnostic buffer (printed only if the test fails, never mixed into `stdout`).
   - `yield`: `0` (no-op).
4. Verifies `actual_rc == expected_rc` and exact byte-for-byte `actual_stdout == expected_output` (normalizing `\r\n` -> `\n` in `@EXPECT_OUTPUT`), using `TEST_CALL` to verify ILP32 register/stack preservation across every test!
5. Prints a summary (`[PASS] itty_conformance (N tests)`) or halts on the first failure with the failing `@TEST` name, expected/actual RC, and expected/actual output.

In addition to the end-to-end conformance runner, we keep focused Tier 1 unit tests alongside each internal seam (`itty_gc_test.S`, `itty_arith_test.S`, `itty_lex_test.S`) so GC edge cases (cyclic vectors, forwarding across `vpush`/`spush` growth, OOM) and 64-bit `muldiv` corner cases are tested in isolation.

### 7.4 `Oasis32 DOS` Executable (`/dos/bin/itty`)
- **Invocation:** `itty <file.ity> [args...]` (missing `<file.ity>` -> `ERROR: usage: itty <file.ity> [args...]\n`, exit `ERR_LOAD = 1`).
- **Entry Path:** Resolve `argv[1]` against `DOS_GET_CWD` via `lib/path:path_resolve` to produce the canonical absolute path used as `argv()[0]` and for relative imports.
- **File Loading:** Single shared `oafs_disk` in `.bss`, opened once before Phase 1 (`oafs_disk_open`), read via `oafs_file_open` + `oafs_file_read`, and closed before Phase 3 (or kept open if future file-I/O stdlib modules are added).
- **Console Output:** `write_stdout` and `write_error` route to `DOS_CONSOLE_PUTS` (using a small chunk buffer to guarantee NUL termination; see Open Question 3 for embedded `0x00` bytes).
- **Documentation:** Add `docs/helpfiles/itty.txt` and register it in `docs/helpfiles/toc.txt` and `docs/helpfiles/commands.txt`.

---

## 8. Staged Implementation Roadmap

1. **Stage 1 — Value Representation, Cheney GC & Pure Arithmetic (`itty_val.h`, `itty_gc.S`, `itty_arith.S`):**
   - 3-bit tags, canonical fixnum/`BoxedInt`, `RawBuf`, `Str`, `Vec`, `ValBuf`, `Closure`, `Env`, Cheney semi-space collector, overflow-checked `add`/`sub`/`mul`/`div`/`mod`/`neg`/`muldiv`.
   - Tier 1 unit tests (`itty_gc_test.S`, `itty_arith_test.S`) covering GC forwarding, cyclic vectors, resizable `Str`/`Vec` growth, OOM, and 64-bit `muldiv` edge cases.
2. **Stage 2 — Lexer, Module Loader, Parser & Bytecode Compiler (`itty_lex.S`, `itty_parse.S`, `itty_resolve.S`):**
   - CP437 lexer with exact escape & `int32` range rules, DFS module loader with `lib/path` + cycle detection, recursive-descent parser emitting 4-byte bytecode, Phase 2 static resolver & scratch-arena reclamation.
   - Tier 1 unit tests (`itty_lex_test.S`, `itty_parse_test.S`).
3. **Stage 3 — Bytecode VM & `val`/`sys` Standard Library (`itty_vm.S`, `itty_val_mod.S`, `itty_sys_mod.S`):**
   - Iterative fetch-decode-execute loop, `vstack`/`cstack` bounds checks, `OP_CALL`/`OP_RET`, all `val` and `sys` builtins, clean `itty_fatal` unwinding.
4. **Stage 4 — Conformance Suite Integration (`itty_conformance_test.S` in `disks/test_suite`):**
   - Embed `itty_tests.txt` via `.incbin`, run all ~100 conformance tests in Tier 1 pure RAM, verify 100% pass parity with `itty.py`.
5. **Stage 5 — `itty` DOS Executable & Docs (`disks/dos/install/itty/`):**
   - `/dos/bin/itty` `OAEX` wrapper, `oafs` loader, `DOS_CONSOLE_PUTS`, cooperative `DOS_SYS_YIELD`, demo `.ity` programs, and `docs/helpfiles/itty.txt`.

---

## 9. Open Questions

1. **Location of `itty_tests.txt` in the build:**
   `itty_tests.txt` currently lives in the sibling repo `../itty/itty_tests.txt`. Should `disks/test_suite/CMakeLists.txt` reference `../itty/itty_tests.txt` directly (keeping a single source of truth across both repos), or should we copy/vendor `itty_tests.txt` into `Oasis32` (e.g., `lib/itty/tests/itty_tests.txt`) so `Oasis32` builds hermetically without requiring `../itty` to be checked out?
2. **Static vs. dynamic reporting of `ERR_NAME` / `ERR_CALL` in unreachable code:**
   The `itty` spec permits reporting semantic errors either statically (Phase 2) or only when reached at runtime, as long as `ERR_LEX`/`ERR_SYNTAX` across all reachable modules are always reported first. In our design, Phase 2 reports undeclared identifiers, duplicate declarations, module/import collisions, read-only import assignments, and top-level `ret` statically after Phase 1 finishes. Is static Phase 2 rejection preferred (simpler, catches bugs early), or do you want any of those deferred to runtime?
3. **Embedded `0x00` bytes in `sys.print(...)` on Oasis32 DOS:**
   `itty` strings may contain raw `0x00` bytes, and `sys.print` outputs raw bytes. In `disks/test_suite`, our length-aware `write_stdout` captures `0x00` bytes verbatim. Under `Oasis32 DOS`, `DOS_CONSOLE_PUTS` takes a NUL-terminated C string. When `sys.print` encounters a `0x00` byte under DOS, should it:
   - (a) skip `0x00` bytes and continue printing the remaining chunks of the string (simplest, no DOS ABI change),
   - (b) print a space (`0x20`) for `0x00` (CP437 blank glyph), or
   - (c) add a length-aware `DOS_CONSOLE_WRITE(ptr, len)` syscall to DOS later?
4. **Implementation limits (`ERR_RESOURCE`):**
   Are these initial defaults reasonable for the 392 KB TPA?
   - `MAX_PARSE_DEPTH = 64`
   - `VSTACK_CAP = 2048` words (8 KB)
   - `CSTACK_CAP = 512` frames (4 KB)
   - `MAX_MODULES = 64`
   - `MAX_IMPORT_DEPTH = 32`
5. **Naming of future Oasis32-specific stdlib modules:**
   `itty` specifies that language-provided module names are single-word names with no extension (e.g., `"sys"`, `"val"`), unlike Scheme's `"oasis/dos"`. When we later expose Oasis32 hardware/OS services (file I/O, video/framebuffer/sprites, input, timers, audio, DOS console), should they be named e.g. `"file"`, `"video"`, `"fb"`, `"input"`, `"time"`, `"dos"` (or `"oasis_dos"`, `"oasis_file"`, etc.)?
6. **Cleanup of `TASKS.md` and `docs/future/SchemeInterpreter.md`:**
   Should we replace the Scheme Stage 1 tasks in `TASKS.md` with Itty Stage 1 tasks and mark `docs/future/SchemeInterpreter.md` as superseded (or remove it)?
