# Oasis32 Scheme Interpreter — Design & Architecture Notes

**Checkpointable Design Document for an On-Machine Scheme Interpreter under `Oasis32 DOS`**

This document captures the goal, high-level architecture, agreed design decisions, and open questions for a Scheme interpreter running natively on Oasis32. It is intended as a living design checkpoint to be refined before breaking implementation work into staged tasks in `TASKS.md`.

---

## 1. The Goal & Context

With an interactive text editor (`ed`, see `docs/helpfiles/ed.txt`) now working on Oasis32, the long-term self-hosting roadmap in `docs/future/SelfHosting.md` calls for a bespoke RV32 assembler and medium-level compiled language. Designing those two tools carefully will take time.

In the meantime, a native **Scheme interpreter** provides an immediate, expressive, on-machine programming language for Oasis32—without being blocked on building the assembler first.

### System Envelope (under `Oasis32 DOS`)

| Resource | Specification | Scheme Interpreter Implication |
| :--- | :--- | :--- |
| **CPU** | 126 MHz `RV32IMAC_Zifencei` (hw `mul`/`div`) | Ample speed for tree-walking or bytecode interpretation; GC pauses are a few milliseconds. |
| **User RAM (TPA)** | **392 KB** (`0x2001_0000`–`0x2007_1FFF`) | After interpreter code, static buffers (`oafs_disk`, I/O), and stack reserve, **~300–340 KB** remains for the heap. |
| **Stack** | Grows down from `0x2007_2000`, **no hardware guard** | Tail-Call Optimization (TCO) / explicit evaluator stack is essential so Scheme loops do not overflow `sp`. |
| **Alignment** | `lw`/`sw` require 4-byte alignment (else trap) | 8-byte aligned heap allocations satisfy RV32 rules and yield 3 free low tag bits. |
| **Syscalls** | Synchronous BIOS & DOS `ecall`s (no callbacks) | A moving GC cannot trigger mid-`ecall`, so passing heap string/bytevector pointers to `ecall`s is safe. |

---

## 2. High-Level Concept

- **Execution Model:** A DOS executable (`OAEX`) that executes a `.scm` source file (with support for importing/loading other `.scm` files), rather than an interactive REPL.
- **Language:** Standard Scheme syntax and core primitives (`cons`, `car`, `cdr`, `append`, arithmetic, `lambda`, closures, lexical scoping, etc.).
- **System Integration:** Built-in Scheme procedures wrapping Oasis32's BIOS and DOS ABIs (console I/O, files, graphics/text/sprites, keyboard/mouse input, timers, audio, etc.), adapted to fit Scheme semantics cleanly.
- **Strict Public-ABI Compliance:** Implemented as a normal DOS executable using only public BIOS/DOS ABIs and libraries (`include/abi/`, `lib/dos/include/dos_abi.h`, `lib/`).

---

## 3. Agreed Design Decisions

### 3.1 Memory Management: Cheney Semi-Space Copying GC

Scheme has no manual `free()`; cons cells, closures, and environment frames allocate continuously, so garbage collection is required rather than a bare `malloc`/`free`.

- **Chosen Collector:** **Cheney's semi-space copying GC** over ~320 KB total heap (**~160 KB** `from-space`, **~160 KB** `to-space`).
  - **Live capacity:** ~160 KB (~20,480 live cons pairs, or a mix of pairs, strings, vectors, closures, and symbols).
  - **Why Cheney first:** Simplest allocator (~3–4 instruction bump pointer) and collector (~100–150 lines of RV32 assembly) for a heap mixing fixed-size pairs with variable-length strings, vectors, and bytevectors; zero fragmentation; **O(1) GC auxiliary stack** (no mark stack that could overflow Oasis32's unguarded stack); pause times of ~1–3 ms for typical live sets.
  - **Swappable without lock-in:** User-facing Scheme semantics never expose raw addresses, and Cheney enforces the *strictest* root discipline (every live pointer across an allocation is rooted and reloaded). Isolating the heap behind a narrow seam (`gc_alloc_pair`, `gc_alloc_obj`, root block / root stack) makes switching to a non-moving collector (e.g., Mark-and-Sweep for ~300 KB live capacity) straightforward later if needed, without changing the reader, evaluator, or builtins.
- **Root Discipline:** All live Scheme values across any allocation live in a known root set (fixed interpreter root block + explicit Scheme/root stack).

### 3.2 Value Representation: 32-Bit Tagged Values (8-Byte Aligned Heap)

Every Scheme value is a single 32-bit register word. All heap allocations are **8-byte aligned**, guaranteeing low bits `[2:0] == 000` on every raw heap address.

| Low 3 Bits | Kind | Payload / Meaning |
| :--- | :--- | :--- |
| `xx0` (bit 0 = `0`) | **Fixnum** | 31-bit signed integer (`val >> 1`, range `-1,073,741,824` to `+1,073,741,823`) |
| `001` (`1`) | **Pair (Cons)** | Pointer to 8-byte `{ car, cdr }` cell — **no header word** |
| `011` (`3`) | **Heap Object** | Pointer to `{ header, payload... }` |
| `101` (`5`) | **Immediate** | Non-pointer constants (`bit 7 = 0`, bits `[6:3]` = subtype, bits `[31:8]` = payload) |
| `111` (`7`) | **GC Forward** | Forwarding pointer `(new_ptr \| 7)` written into word 0 during GC only; never visible to user code |

#### RV32 & Cheney Bit-Layout Properties
- **Zero-cost tag cancellation on loads/stores:** RV32 signed 12-bit byte offsets cancel pointer tags directly without masking:
  - Pair (`tag = 1`): `lw a0, -1(s0)` loads `car`; `lw a1, 3(s0)` loads `cdr`.
  - Heap Object (`tag = 3`): `lw t0, -3(s0)` loads `header`; `lw a0, 1(s0)` loads payload word 0.
- **Unboxed fixnum arithmetic:** With `bit 0 = 0`, `add`, `sub`, and signed branches work directly on tagged values; `mul` shifts one operand right by 1 (`srai`), and `div` shifts the quotient left by 1 (`slli`). All Oasis32 Public RAM and Video RAM addresses (`0x2000_0000`–`0x2007_FFFF`) fit in positive 31-bit fixnums.
- **Unambiguous word-0 dispatch during Cheney `scan`:** Reserving `bit 7 = 1` inside the `101` tag space exclusively for Heap Object headers lets `scan` walk a single mixed `to-space` linearly with no side tables:

```
Immediate value (tag 101, bit 7 = 0):
 31                         8   7   6..3   2..0
+----------------------------+---+------+------+
|     payload (24 bits)      | 0 | sub  | 101  |
+----------------------------+---+------+------+

Heap Object header (tag 101, bit 7 = 1):
 31                         8   7   6   5..3   2..0
+----------------------------+---+---+------+------+
|   length / count (24 bits) | 1 | P | sub  | 101  |
+----------------------------+---+---+------+------+
                               ^   ^     ^      ^
                               |   |     |      +-- 101 (never 111 forwarding)
                               |   |     +--------- 3-bit subtype (0..7 per class)
                               |   +--------------- P: 0 = raw bytes (skip), 1 = tagged values (scan)
                               +------------------- 1 = Header marker (disjoint from all Immediates)
```

Three word-0 invariants hold simultaneously:
1. `(word0 & 7) == 7` iff **forwarded** (neither a live `car` nor a live `header` ever ends in `111`).
2. `(word0 & 0x87) == 0x85` iff **Heap Object header**; otherwise the object at `scan` is an 8-byte **Pair**.
3. Bit 6 (`P`) of the header tells `scan` in one test whether to trace `count` 32-bit payload words (`P = 1`) or skip raw bytes (`P = 0`).

### 3.3 Type Table

#### Immediates (`tag = 101`, `bit 7 = 0`) — 0 Heap Bytes
| Encoding | Value | Notes |
| :--- | :--- | :--- |
| `0x05` | `'()` (nil) | Empty list |
| `0x0D` | `#f` | Boolean false (single constant for truthiness test) |
| `0x15` | `#t` | Boolean true |
| `0x1D` | `#<void>` | Unspecified return value (`define`, `set!`, `display`, etc.) |
| `0x25` | `#<eof>` | End-of-file sentinel |
| `(ch << 8) \| 0x2D` | Character | 8-bit ASCII / CP437 byte |
| `(id << 8) \| 0x35` | Built-in Primitive | Jump-table index; 0 heap cost for all builtins & BIOS/DOS wrappers |
| `0x3D` | `#<unbound>` | Sentinel for uninitialized `Symbol.global_val` slots |

#### Pairs (`tag = 001`) — 8 Bytes, No Header
- Word 0 (`-1(p)`): `car`
- Word 1 (`+3(p)`): `cdr`

#### Heap Objects (`tag = 011`, Header at `-3(p)`, Payload at `+1(p)`)
| Class (`P`) | Subtype | Payload | Aligned Size | Notes |
| :--- | :--- | :--- | :--- | :--- |
| **Raw (`0`)** | `0`: **String** | `len` bytes + NUL | `align8(4 + len + 1)` | Trailing NUL allows passing `ptr + 1` directly to `DOS_CONSOLE_PUTS` and `oafs` path calls without copying. |
| **Raw (`0`)** | `1`: **Bytevector** | `len` raw mutable bytes | `align8(4 + len)` | Contiguous buffer for `oafs_file_read`/`write`, framebuffer/sprite blits, binary data. |
| **Raw (`0`)** | `2`: **Port / File** | Handle index (4 B) | `8 B` | Indexes a small fixed `.bss` table of open `oafs_file` contexts (e.g., 4–8 slots) so `oafs_file` structs stay outside the copying heap and can be closed on exit. |
| **Traced (`1`)** | `0`: **Vector** | `n` tagged 32-bit values | `align8(4 + 4*n)` | O(1) indexed arrays (`make-vector`, `vector-ref`, `vector-set!`). |
| **Traced (`1`)** | `1`: **Symbol** | `name_str`, `global_val` (2 words) | `16 B` | Interned (`eq?` is a single compare); `global_val` provides O(1) lookup for built-in primitives shared across all modules. |
| **Traced (`1`)** | `2`: **Closure** | `params`, `body`, `env` (3 words) | `16 B` | Exact 8-byte multiple; captures lexical environment. |
| **Traced (`1`)** | `3`: **SrcLoc** | `expr`, `packed_loc` (2 words) | `16 B` | Reader-only wrapper around parsed list forms; `packed_loc` is a 31-bit fixnum `(file_id << 20) \| line`. |
| **Traced (`1`)** | `4`: **Module** | `path_str`, `exports` (2 words) | `16 B` | Callable 1-arg lookup object (`(m 'sym)`); `exports` is the module's own top-level `(sym . val)` alist. |

### 3.4 Symbol Interning & Numbers
- **Symbol Interning:** Rooted Scheme Vector hash table (e.g., 64–128 buckets of symbol lists) traced directly by Cheney GC—zero special-case GC code.
- **Numbers (v1):** **31-bit signed fixnums only** (no floats, no bignums, no boxed 32-bit ints for now). For `BIOS_TIME_GET_US` (unsigned 32-bit microseconds), expose `(time-ms)` (wraps every ~12.4 days in 31 bits) and/or 30-bit wrapping `(time-us)` (wraps every ~17.8 min).

### 3.5 Evaluator Architecture, Environments & Error Handling
- **Evaluator:** **Tree-walker** operating directly on GC-heap S-expressions (no bytecode compiler in v1).
- **Iterative CEK Loop & TCO:** `eval` runs as a flat iterative loop over a fixed root set (`expr`, `env`, `val`, etc.) backed by a **dedicated 4–8 KB control stack in `.bss`** (outside the semi-space, scanned by Cheney as GC roots).
  - Tail calls overwrite `expr`/`env` and loop without pushing a frame → **100% proper TCO** with zero RISC-V `sp` growth and zero heap allocation churn for eval frames.
  - Explicit bounds check on `cstack_ptr` catches stack overflow cleanly as a fatal error.
- **Environments:**
  - **Local lexical frames (`lambda`, `let`):** Linked list of `(sym . val)` pairs. Linear search uses single-instruction `beq` on interned symbols; `set!` mutates the binding's `cdr` in place.
  - **Module environments:** Each `.scm` file runs in an isolated two-frame chain `(own_bindings . imported_bindings)` so top-level `define`s never collide across modules and imports are non-transitive.
  - **Built-in primitives:** Stored directly in each `Symbol`'s `global_val` slot (initialized to `#<unbound>`). After walking the local/module chain, built-in lookup is **O(1)** (one `lw`) and consumes zero cons cells across all modules.
- **Fatal Errors & Source Locations:**
  - **Die-right-away fatal errors for v1** (no exceptions/handlers): print the error and backtrace via `DOS_CONSOLE_PUTS`, close open `oafs_file` handles in the `.bss` port table, restore the saved `_start` `sp`/`ra`, and return `a0 = 1` to DOS (which restores the UI automatically).
  - **Read / syntax errors:** Tracked directly by the buffered reader (`file_id`, `line`, `col` in `.bss`)—exact, 0 heap cost.
  - **Runtime errors & backtraces:** The reader wraps parsed list forms in 16-byte `SrcLoc` objects (`expr`, `packed_loc = (file_id << 20) | line`, supporting up to 1,024 files × 1,048,575 lines). `eval` updates `cur_loc` and unwraps `SrcLoc` transparently; saving `cur_loc` in call frames on the control stack yields a `file:line` backtrace on fatal errors. `quote` strips `SrcLoc` wrappers so quoted data and runtime `cons` cells stay pure 8-byte Pairs.

### 3.6 Scheme Language Subset (v1)
- **Special Forms:** `quote` (`'x`), `define` (variable + function shorthand), `lambda` (fixed + rest args), `if`, `cond` (with `else`), `case` (with `else`), `and`, `or`, `begin`, `set!`, `let` (including **named `let`** for TCO loops), `let*`, `letrec`, `import`, `import-as`.
- **Deferred from v1:** macros, `call/cc`, `quasiquote`, `do`.
- **Strings:** **Immutable** in v1 (`symbol->string` can return a symbol's internal `name_str` directly with zero copying).
- **Core Builtins:**
  - *Pairs & Lists:* `cons`, `car`, `cdr`, `set-car!`, `set-cdr!`, `list`, `length`, `append`, `reverse`, `list-ref`, `list-tail`, `memq`/`member`, `assq`/`assoc`.
  - *Higher-Order:* `apply`, `map`, `for-each`.
  - *Predicates & Equality:* `eq?`, `eqv?`, `equal?`, `not`, `null?`, `pair?`, `boolean?`, `integer?`, `symbol?`, `char?`, `string?`, `vector?`, `bytevector?`, `procedure?`, `port?`, `eof-object?`.
  - *Arithmetic (31-bit signed):* `+`, `-`, `*`, `quotient`, `remainder`, `modulo`, `=`, `<`, `>`, `<=`, `>=`, `zero?`, `abs`, `min`, `max`.
  - *Bitwise:* `bit-and`, `bit-or`, `bit-xor`, `bit-not`, `bit-shl`, `bit-shr` (logical), `bit-ashr` (arithmetic).
  - *Strings & Chars:* `string-length`, `string-ref`, `substring`, `string-append`, `string=?`, `string<?`, `string->list`, `list->string`, `string->symbol`, `symbol->string`, `number->string`, `string->number`, `char=?`, `char<?`, `char->integer`, `integer->char`.
  - *Vectors & Bytevectors (mutable):* `make-vector`, `vector`, `vector-length`, `vector-ref`, `vector-set!`, `make-bytevector`, `bytevector-length`, `bytevector-u8-ref`, `bytevector-u8-set!`.
  - *Output & Diagnostics:* `display`, `write`, `newline`, `error`.

### 3.7 CLI, File Loading & Module System
- **Command & Extension:** DOS executable named `scheme` (installed under `/dos/bin/scheme`), running `.scm` files: `scheme <file.scm> [args...]`.
- **Arguments & Exit:** `(command-line)` returns `(script-path arg1 ...)` from DOS `argv[1..argc-1]`. Reaching EOF returns `0`; `(exit)` / `(exit code)` closes open ports and returns cleanly; fatal errors return `1`.
- **Path Resolution:**
  - Built-in virtual modules (`"oasis/*"`, e.g., `"oasis/dos"`, `"oasis/file"`) resolve directly in-memory (lazily instantiated and cached in `loaded_modules`, no stub files required).
  - Absolute paths (`/foo/bar.scm`) resolve from filesystem root via `lib/path`.
  - Relative paths search in order: (1) directory of the currently loading `.scm` file, (2) `/lib/scheme`, (3) `/dos/lib/scheme`.
- **Load-Once Modules & Lexical Imports:**
  - Every imported file or virtual module is evaluated/instantiated **once** and cached by canonical path/name in a rooted `loaded_modules` table (with a loading-in-progress marker to report circular imports cleanly).
  - **`(import "path")`:** Special form that binds the module's own top-level definitions into the **calling lexical scope** (mutating only the current head frame—at file top-level, the `imported_bindings` frame; inside `let`/`lambda`, that local frame). **Non-transitive:** symbols that a module itself imported are not re-exported unless explicitly `define`d in that module.
  - **`(import-as sym "path")`:** Special form that binds `sym` to the `Module` object in the **calling lexical scope**. `Module` objects are **callable** 1-argument lookup functions (`(m 'foo)`, `((m 'add) 1 2)`). Reader sugar like `m:foo` is deferred to post-v1.
- **Streaming Reader & Single `oafs_disk`:** `.scm` files stream one top-level form at a time through a small per-level read buffer (512 B–1 KB, bounded nesting depth ~4–8) over one shared `oafs_disk` context in `.bss`.

### 3.8 Oasis32 BIOS & DOS ABI Surface (`"oasis/*"` Virtual Modules)
- **Virtual Module Organization:** Oasis32 system bindings are exposed as lazily instantiated `"oasis/*"` virtual modules rather than polluting the global namespace—usable via `(import-as dos "oasis/dos")` (`((dos 'puts) "hi\n")`) or `(import "oasis/dos")`. Modules can be implemented incrementally (starting with `oasis/dos`, `oasis/file`, and `oasis/time`).
- **Cross-Cutting Conventions:**
  - *Type/arity errors:* Fatal error with `file:line` backtrace.
  - *Non-blocking polls (`try-read` etc.):* Return `#f` on `ERR_EMPTY` / `ERR_BUSY`.
  - *Fallible I/O:* Return `#f` on error, with `(last-error)` returning the negative `ERR_*` / `OAFS_ERR_*` code.
  - *Multi-value BIOS returns:* Return small lists (e.g., `(buttons x y)`, `(col row)`).
  - *Cooperative DOS yielding:* While DOS GUI is enabled, `eval` automatically invokes `DOS_SYS_YIELD` every ~1,024 steps (plus explicit `yield`).
  - *Safe exit cleanup:* Normal exit, `(exit code)`, and fatal errors all close open `oafs_file` ports in the `.bss` table before returning to DOS (which restores the UI automatically).
  - *Omitted for safety:* Raw `BIOS_DISK_WRITE` / `BIOS_DISK_INIT` and `BIOS_SYS_SET_OS_ECALL_HANDLER`.
- **Planned Virtual Modules:**
  - **`"oasis/dos"`:** `puts`, `clear`, `yield`, `gui-set!`, `busy-prompt!`, `prompt`, `response-set!`, `response-read`, `response-try-read`, `cwd`, `cd`, `last-error` (`display`/`write`/`newline` also route to `DOS_CONSOLE_PUTS` by default).
  - **`"oasis/file"`:** `open` (`'read`/`'write`/`'append`), `close`, `read-bytes`, `read-line`, `write`, `exists?`, `size`, `delete`, `rename`, `dir-list`, `mkdir` (over the single shared `oafs_disk`).
  - **`"oasis/time"`:** `ms` (31-bit wrapping ms from 64-bit `BIOS_TIME_US`), `us` (30-bit wrapping µs), `sleep-ms` (yields cooperatively when DOS UI is enabled).
  - **`"oasis/video"`:** `vsync`, `frame-count`, `ctrl-set!`, `reset-font`, `text-clear`, `text-put-char`, `text-puts`, `text-cursor-set!`, `text-cursor-state!`.
  - **`"oasis/fb"`:** `clear`, `pixel!`, `pixel?`, `line!`, `rect!`, `blit!`.
  - **`"oasis/sprite"`:** `set!`, `load-pat!`.
  - **`"oasis/input"`:** `key-read`, `key-try-read` (returns `(keycode mods pressed? char-or-#f)` or `#f`), `key-flush`, `mouse-state`, `mouse-pos-try-read`, `mouse-button-try-read`, `mouse-set-pos!`.
  - **`"oasis/hw"` *(or separate `audio`/`led`/`serial`)*:** `audio-tone`, `led-set!`, `led-get`, and optionally `serial-read` / `serial-try-read` / `serial-write`.

### 3.9 Module Decomposition & Testing Strategy
Following Oasis32's **Reliability/Testability > Code Size** priority, the interpreter separates a **100% RAM-testable pure core** (zero BIOS/DOS/OAFS dependencies, testable in `disks/test_suite`) from a **thin DOS/BIOS shell**:

```
Pure Core (RAM Unit-Testable in disks/test_suite)
  +------------------+     +------------------+     +------------------+
  |  1. scm_gc       | <-- |  2. scm_sym /    | <-- |  3. scm_read     |
  |  Cheney GC,      |     |     scm_print    |     |  streaming S-expr|
  |  tagged values,  |     |  intern table,   |     |  parser via byte |
  |  root stack      |     |  sink-based fmt  |     |  callback + loc  |
  +------------------+     +------------------+     +------------------+
           ^                                                  ^
           |               +------------------+               |
           +-------------- |  4. scm_eval +   | --------------+
                           |     scm_prim     |
                           |  CEK loop, TCO,  |  (pluggable hooks:
                           |  envs, core      |   output sink, loader,
                           |  builtins, mods  |   yield callback)
                           +------------------+
                                    ^
Thin DOS / BIOS Glue (disks/dos/install/scheme/)
  +--------------------------------------------------------------------+
  |  5. DOS entry (argv/exit), shared oafs_disk + port table,          |
  |     streaming oafs reader, lib/path resolver, DOS_CONSOLE_PUTS,    |
  |     periodic DOS_SYS_YIELD, and "oasis/*" virtual modules          |
  +--------------------------------------------------------------------+
```

- **`scm_gc`:** Semi-space allocator, root-block + control-stack tracing, forwarding invariants, cyclic structures (`set-cdr!`), mixed object sizes, and OOM handling.
- **`scm_sym` / `scm_read` / `scm_print`:** Driven in tests by an in-RAM string byte-source and output buffer; verifies interning across GC, syntax edge cases, `SrcLoc` line/col tracking, and syntax error reporting.
- **`scm_eval` / `scm_prim`:** Driven in tests by an in-RAM mock module loader; verifies closures, 100k+ iteration TCO loops across multiple GCs, `letrec`, `case`, lexical `import`/`import-as`, non-transitivity, and `file:line` runtime backtraces before touching SD or DOS.

---

## 4. Staged Implementation Roadmap (for `TASKS.md`)

1. **Stage 1 — Heap & Cheney GC (`scm_gc`):** 3-bit value representation, semi-space allocator/collector, root block + control stack scanning, and RAM unit tests.
2. **Stage 2 — Interner, Reader & Printer (`scm_sym`, `scm_read`, `scm_print`):** Rooted hash-vector symbol table, streaming S-expression reader with `SrcLoc` and `file:line:col` syntax errors, sink-based `display`/`write`, and RAM unit tests.
3. **Stage 3 — CEK Evaluator & Core Builtins (`scm_eval`, `scm_prim`):** Iterative CEK loop with TCO, local + module environments, v1 special forms (`define`, `lambda`, `if`, `cond`, `case`, `let`/`let*`/`letrec`, `import`/`import-as`, etc.), core math/bitwise/list/string/vector/bytevector builtins, fatal error backtraces, and RAM unit + GC-stress tests.
4. **Stage 4 — `scheme` DOS Executable & Core Virtual Modules:** DOS `OAEX` wrapper (`/dos/bin/scheme`), `argv`/`exit`, shared `oafs_disk` + `.bss` port table, streaming `oafs` file loader, path resolution, cooperative `DOS_SYS_YIELD`, and initial `"oasis/dos"`, `"oasis/file"`, `"oasis/time"` virtual modules.
5. **Stage 5 — Full Hardware Virtual Modules & Docs:** `"oasis/video"`, `"oasis/fb"`, `"oasis/sprite"`, `"oasis/input"`, `"oasis/hw"`, demo `.scm` programs, and `docs/helpfiles/scheme.txt` (+ `toc.txt` / `commands.txt`).

---

## 5. Deferred / Post-v1 Ideas

- `m:foo` reader sugar for `(m 'foo)` module member access.
- Macros (`syntax-rules` or `define-macro`) and `quasiquote` (`` ` `` / `,` / `,@`).
- First-class continuations (`call/cc`) via `.bss` control-stack capture/restore.
- Optional non-moving GC swap (e.g., Mark-and-Sweep) behind the `scm_gc` seam if >160 KB of simultaneously live data is ever needed.
- Boxed 32-bit integers, floats/fixed-point, or hash-table objects if workloads call for them.
