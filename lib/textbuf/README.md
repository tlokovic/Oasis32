# Oasis32 Undo-Managed Text Edit Buffer (`lib/textbuf`)

`oasis32_textbuf` is a self-contained, zero-`malloc`, Tier 1 RAM-testable RISC-V assembly library that provides an undo/redo-managed text edit buffer (`tbuf_*`) for Oasis32 applications (such as a future text editor).

Callers interact **exclusively** with the public `tbuf_*` API (`#include "textbuf.h"`, documented in [`docs/helpfiles/textbuf-api.txt`](../../docs/helpfiles/textbuf-api.txt) / `` `help textbuf-api` ``). The lower layers (`gapbuf` and `opring`) are internal building blocks exposed with clean C-style assembly interfaces strictly for modularity and isolated Tier 1 unit testing.

---

## 1. Design Philosophy

### Undo-Managed Arenas (Nouns, Not Verbs)

Robust undo/redo is often misframed around *verbs* ("which user commands are undoable?"). The sound framing is around *nouns*: draw a strict boundary defining **which state lives inside the undo-managed arena**.

* **Definition of the arena:** Inside the arena is *all* state that is undo-managed.
* **Current `tbuf` arena boundary:**
  * **Inside the arena:** Only the logical byte sequence (`0..doc_len`).
  * **Outside the arena:** Editor/UI state (cursor, selection, viewport, active tab). Keeping the cursor outside the arena means pure navigation (arrow keys, scrolling to inspect after an Undo) never mutates undo-managed state and never wipes the Redo deque.
  * **Crossing the boundary:** Checkpoints capture the caller's cursor position as metadata (not as a state mutation), so undoing or redoing a batch still returns the exact historical cursor position (`out_curspos`) to the UI.
  * **Extending the arena later:** If additional undo-managed state is ever introduced (for example, undo-managed bookmarks), it would belong *inside* the arena and participate in `opring` by emitting and replaying its own inverse opcodes.
* **Strict invertibility invariant:** *Every* mutation to state inside the undo-managed arena must pass through fine-grained primitive mutators (directly or via higher-level helpers). As each primitive executes, it dynamically emits one or more inverse instructions onto the near end of the active history deque whose combined effect negates what it just did. Performing an unmanaged mutation on arena state is a category error.
* **Logical vs. physical equivalence:** Undo/redo guarantees restoring the exact *logical* state of the arena, not necessarily its internal *memory layout* (e.g., where the gap sits in RAM). Consequently, history instructions must reference undo-managed state with logically stable references. For text locations, we use referentially stable **logical byte offsets** (`u32`, `0..doc_len`), never raw pointers or internal buffer addresses.

### Symmetric History Model & Leading Idempotent Checkpoints

Instead of heap-allocated command closures, history is stored as compact, variable-length bytecode instructions in two double-ended queues (**deques**) — Undo (`Side 0`) and Redo (`Side 1`) — sharing a single fixed-size split ring centered conceptually around `NOW`. Each deque has a **near end** (facing `NOW`, where ops are pushed/popped) and a **far end** (furthest from `NOW`, where whole batches are evicted when full):

```text
  -------- UNDO SIDE --------   NOW   -------- REDO SIDE --------
  CP op op CP opC opB opA        |      op op op op CP op op CP
  (furthest)       (nearest)             (nearest)        (furthest)
```

* **Leading, idempotent checkpoints:** Only top-level UI code calls `tbuf_checkpoint(buf, cur_pos)`, dropping a boundary when *starting* a new user action. Lower-level helpers never touch checkpoints, so compound edits (e.g., "replace selection" = `tbuf_delete` + `tbuf_insert`) compose freely without nesting counters or `begin`/`end` leak hazards. If the instruction at Undo's near end is already a checkpoint, `tbuf_checkpoint` updates its `cur_pos` in place rather than stacking a duplicate; a lone trailing checkpoint with no ops "nearer than it" is not an undoable batch.
* **Canonical batch shape (both sides):** Every batch on either deque has the exact same shape from far (furthest) to near (`NOW`):
  ```text
  [ CP(cursor_before_batch), inv_op_1, inv_op_2, ..., inv_op_k ]
  ```
* **Undo and Redo are identical:** Flipping a batch across `NOW` pushes `CP(cur_pos)` onto the destination's near end, pops and executes instructions from the source's near end (each dynamically emitting its inverse onto the destination's near end), and finally pops the source's `CP` to return `out_curspos`. `tbuf_undo` and `tbuf_redo` are the same single operation (`_tbuf_flip_batch`) with `(src_side, dst_side)` swapped.
* **Whole-batch-only eviction:** When the fixed-size history ring fills up, the furthest *whole batch* is discarded from the far end. Every batch remaining in the ring is guaranteed complete, so Undo always lands on a real checkpointed state with its exact historical cursor position.

---

## 2. Layered Architecture

The library is decomposed into three orthogonal, independently testable modules so text storage, circular bytecode framing, and undo/redo orchestration stay decoupled:

1. **Layer 1 — Backing Text Store (`gapbuf`):**
   * Files: `include/gapbuf.h`, `src/gapbuf.S`, `src/gapbuf_test.S`
   * A raw, unmanaged logical byte array with **zero** knowledge of undo/redo.
   * Implemented as an in-RAM gap buffer; designed behind a logical-byte-offset + `peek_chunk` + `u32 pos` interface so it can be swapped later for a larger-than-RAM disk-paged block cache without changing Layers 2a/2b.
2. **Layer 2a — Opcode Split-Ring Deque (`opring`):**
   * Files: `include/opring.h`, `src/opring.S`, `src/opring_test.S`
   * An opcode-bookend-aware, business-logic-agnostic split ring with two symmetric sides (`OPRING_SIDE_UNDO = 0`, `OPRING_SIDE_REDO = 1`).
   * Owns all high-edge-case-density circular math: byte-wise unaligned `u16`/`u32` wrap-around access, bookend stepping from all four ends, whole-batch far-end eviction, circular arc-sliding (`gap_far` → `gap_now`), and zero-copy `OP_INS_RANGE` payload reservation — with **zero** knowledge of `gapbuf` or which opcodes invert which.
3. **Layer 2b — Undo-Managed Glue (`textbuf`):**
   * Files: `include/textbuf.h`, `src/textbuf.S`, `src/tbuf_test.S`
   * Thin orchestration layer wiring `gapbuf_*` and `opring_*` strictly through their public APIs.
   * `tbuf_t` (40 B, 4-byte aligned) embeds `gapbuf_t` (16 B) at offset `0x00` and `opring_t` (24 B) at offset `0x10`, allowing all five read-only queries (`tbuf_len`, `tbuf_free`, `tbuf_byte_at`, `tbuf_read`, `tbuf_peek_chunk`) to be 4-byte tail-jumps (`j gapbuf_*`) with zero overhead.

---

## 3. Caller Contract (`tbuf_*`)

* **Memory ownership:** Zero `malloc`, zero `.data`/`.bss`. The caller owns the 4-byte-aligned `TBUF_SIZE` (40 B) control struct, the text slab, and the history ring slab.
* **Initial loading:** Use `tbuf_load_append` to stream initial file contents in arbitrary chunks (e.g., 512 B sectors) without recording undo history.
* **Checkpoints:** Only top-level UI code calls `tbuf_checkpoint(buf, cur_pos)` at the start of a user action. Do not call it inside helper routines. If a mutation occurs when Undo is empty (without an explicit leading checkpoint), `tbuf` inserts an implicit `OP_CHECKPOINT(pos)` so the edit remains undoable.
* **Cursor handoff:** Pass the current cursor position `cur_pos` to `tbuf_undo` / `tbuf_redo` (saved into the destination side's checkpoint) and move the editor cursor to the returned `a1 = out_curspos`.
* **Error semantics:**
  * *Doing mode (`tbuf_insert*`, `tbuf_delete`):* Text-slab `-ENOSPC` (`TBUF_ERR_NO_SPACE`) and bounds errors (`ERR_INVALID_ARG`) are atomic — the document and Undo/Redo history are left completely untouched. If a single `tbuf_delete`'s `OP_INS_RANGE` inverse exceeds `hist_cap` (or `len > 65535`), the delete still succeeds and the history ring resets to empty.
  * *Undo/Redo mode:* For an in-RAM `gapbuf`, `TBUF_ERR_NO_SPACE` during Undo or Redo is mathematically impossible because every replayed intermediate state is an exact historical state that already fit in `text_cap`. Layer 2b still propagates any `< 0` error from Layer 1 so a future disk-paged backend (`TBUF_ERR_NO_SPACE` / `ERR_IO`) works cleanly.

---

## 4. Bytecode Framing & Split-Ring Mechanics

### Symmetric-Bookend Opcode Set

To support $O(1)$ stepping from all four ends of the split ring while keeping payloads in normal forward/little-endian order, every instruction has identical leading and trailing bookends (`0` is reserved as `OPRING_OP_NONE`):

| Opcode | ID | Layout (left → right) | Total Size | Inverse Emitted on Replay |
| :--- | :---: | :--- | :---: | :--- |
| `OPRING_OP_CHECKPOINT` | `1` | `[1] [cur_pos: u32] [1]` | **6 B** | *(Boundary marker; returns `cur_pos`)* |
| `OPRING_OP_DEL_BYTE` | `2` | `[2] [pos: u32] [2]` | **6 B** | `OP_INS_BYTE(pos, deleted_byte)` |
| `OPRING_OP_INS_BYTE` | `3` | `[3] [pos: u32] [byte: u8] [3]` | **7 B** | `OP_DEL_BYTE(pos)` |
| `OPRING_OP_DEL_RANGE` | `4` | `[4] [pos: u32] [len: u16] [4]` | **8 B** | `OP_INS_RANGE(pos, len, deleted_bytes)` |
| `OPRING_OP_INS_RANGE` | `5` | `[5] [len: u16] [pos: u32] [bytes: len] [len: u16] [5]` | **10 + `len` B** | `OP_DEL_RANGE(pos, len)` |

* **Alignment & wrap-around (Hazard3):** Records are byte-packed in a circular ring, so `u16`/`u32` fields may be unaligned or straddle the ring wrap boundary. Because the RP2350 Hazard3 core traps on misaligned `lh`/`lw`/`sh`/`sw`, all multi-byte ring accesses go through byte-wise helpers (`_or_rd_u16`, `_or_rd_u32`, `_or_wr_u16`, `_or_wr_u32`), handling both alignment and wrap-around uniformly with zero scratch copies.
* **Future peephole collapsing:** Merging adjacent composable instructions at Undo's near end (e.g., consecutive typing/backspacing into `OP_DEL_RANGE` / `OP_INS_RANGE`) layers cleanly on top of these 5 opcodes without changing the wire format.

### Split-Ring Geometry & Invariants

```text
  ──▶ [ s0_far ── SIDE 0 (UNDO) ──▶ s0_near ] ── gap_now ── [ s1_near ◀── SIDE 1 (REDO) ── s1_far ] ── gap_far ──▶ (wraps)
```

* **Control state (`opring_t`, 24 B):** `base`, `cap`, `s0_far`, `s0_len` (so `s0_near = (s0_far + s0_len) mod cap`), `s1_near`, `s1_len` (so `s1_far = (s1_near + s1_len) mod cap`). Storing `(anchor, len)` eliminates empty-vs-full ambiguity and uses 100% of `cap` bytes (`total_free = cap - s0_len - s1_len`).
* **Empty-side normalization invariants:**
  * Both empty (`s0_len == 0 && s1_len == 0`): `s0_far = 0`, `s1_near = 0`.
  * Only Side 0 non-empty (`s1_len == 0`): `s1_near = s0_far` (`gap_far == 0`).
  * Only Side 1 non-empty (`s0_len == 0`): `s0_far = s1_far` (`gap_far == 0`).
* **Doing mode (common path):** Redo is cleared (`s1_len = 0`, `s1_near = s0_far`), leaving one arc (`Undo`) and one gap (`gap_now == total_free`). Overflow evicts whole batches from `s0_far` in $O(1)$ with zero shifting.
* **Undo / Redo mode & asymmetric inverse growth:**
  * Popping from the source's near end grows `gap_now`; pushing the inverse onto the destination's near end shrinks `gap_now`. Symmetric or shrinking inverses never collide.
  * When an inverse grows (e.g., `OP_DEL_RANGE` → `OP_INS_RANGE`) and `gap_now < needed`:
    1. `_or_ensure_space` checks `total_free >= needed`. If free space is split across `gap_now` and `gap_far`, it slides the **shorter** arc around the ring (`s0` counter-clockwise if `s0_len <= s1_len`, else `s1` clockwise) to close `gap_far` and coalesce all free space into `gap_now`.
    2. If `total_free < needed`, Layer 2b (`_tbuf_flip_evict`) evicts whole batches from `src_side`'s far end first (stopping before the active batch via `opring_has_multi_batches`), and if still needed from `dst_side`'s far end (stopping before the batch being built).
    3. **Oversized single-batch escape hatch:** If a single flipped batch's inverse still cannot fit in `cap` (e.g., undoing a 10 KB paste in a 4 KB ring), `_tbuf_flip_batch` clears `dst_side` (`s5 = 0`) and finishes replaying the rest of the batch so the Undo itself still succeeds and restores the document.

---

## 5. Internal Layer APIs (For Maintainers & Tests)

All functions follow the RISC-V ILP32 ABI (`a0`–`a4` inputs, `a0` primary return, secondary outputs in `a1`–`a3`, `s0`–`s11`/`sp`/`ra` preserved).

### Layer 1: `gapbuf_*` (`include/gapbuf.h`, `src/gapbuf.S`)

Control struct `gapbuf_t` (`GAPBUF_SIZE = 16 B`, 4-byte aligned): `base` (`0x00`), `cap` (`0x04`), `gap_start` (`0x08`), `gap_end` (`0x0C`). Invariants: `0 <= gap_start <= gap_end <= cap`, `gap_len = gap_end - gap_start`, `doc_len = cap - gap_len`.

| Function | Inputs | Outputs | Notes |
| :--- | :--- | :--- | :--- |
| `gapbuf_init` | `a0=gb`, `a1=mem`, `a2=cap` | `a0=ERR_OK` / `ERR_INVALID_ARG` | `cap == 0` allowed even if `mem == 0`. |
| `gapbuf_clear` | `a0=gb` | *(void)* | Resets `gap_start = 0`, `gap_end = cap`. |
| `gapbuf_len` | `a0=gb` | `a0=doc_len` | Logical document length. |
| `gapbuf_free` | `a0=gb` | `a0=free_bytes` | Remaining gap capacity (`gap_end - gap_start`). |
| `gapbuf_byte_at` | `a0=gb`, `a1=pos` | `a0=byte (0..255)` / `ERR_INVALID_ARG` | Logical byte lookup. |
| `gapbuf_peek_chunk` | `a0=gb`, `a1=pos` | `a0=len (0 EOF, <0 err)`, `a1=ptr` | Longest contiguous in-RAM run at `pos` (at most 2 chunks). |
| `gapbuf_read` | `a0=gb`, `a1=pos`, `a2=dst`, `a3=len` | `a0=bytes_read` / `ERR_INVALID_ARG` | Clamps at EOF; spans the gap transparently. |
| `gapbuf_insert_byte` | `a0=gb`, `a1=pos`, `a2=byte` | `a0=ERR_OK` / `ERR_INVALID_ARG` / `TBUF_ERR_NO_SPACE` | Fast path when `pos == gap_start`. |
| `gapbuf_insert` | `a0=gb`, `a1=pos`, `a2=src`, `a3=len` | `a0=ERR_OK` / `ERR_INVALID_ARG` / `TBUF_ERR_NO_SPACE` | Atomic on `-ENOSPC`; `len == 0` is a no-op. |
| `gapbuf_delete` | `a0=gb`, `a1=pos`, `a2=len` | `a0=ERR_OK` / `ERR_INVALID_ARG` | Fast paths for forward delete (`pos == gap_start`) and backspace (`pos + len == gap_start`). |

### Layer 2a: `opring_*` (`include/opring.h`, `src/opring.S`)

Control struct `opring_t` (`OPRING_SIZE = 24 B`, 4-byte aligned): `base` (`0x00`), `cap` (`0x04`), `s0_far` (`0x08`), `s0_len` (`0x0C`), `s1_near` (`0x10`), `s1_len` (`0x14`).

| Function | Inputs | Outputs | Notes |
| :--- | :--- | :--- | :--- |
| `opring_init` | `a0=r`, `a1=mem`, `a2=cap` | `a0=ERR_OK` / `ERR_INVALID_ARG` | Initializes both sides empty. |
| `opring_clear` | `a0=r` | *(void)* | Clears both sides (`s0_far = s1_near = 0`). |
| `opring_clear_side` | `a0=r`, `a1=side` | *(void)* | Clears one side and restores empty-side normalization. |
| `opring_side_len` | `a0=r`, `a1=side` | `a0=bytes` | Byte length of `side`. |
| `opring_free` | `a0=r` | `a0=total_free` | `cap - s0_len - s1_len`. |
| `opring_write_bytes` | `a0=r`, `a1=ring_off`, `a2=src`, `a3=len` | `a0=next_ring_off` | Wrap-safe raw copy into ring (used to stream `OP_INS_RANGE` payloads). |
| `opring_read_bytes` | `a0=r`, `a1=ring_off`, `a2=dst`, `a3=len` | `a0=next_ring_off` | Wrap-safe raw copy out of ring. |
| `opring_evict_far_batch` | `a0=r`, `a1=side` | `a0=bytes_evicted` (`0` if empty) | Steps from far end past first op until next op is `OP_CHECKPOINT` or side empties. |
| `opring_has_multi_batches` | `a0=r`, `a1=side` | `a0=1` if `>= 2` batches, else `0` | Non-mutating far-end walk to protect the active batch from eviction. |
| `opring_peek_near` | `a0=r`, `a1=side` | `a0=op`, `a1=pos`, `a2=val_or_len`, `a3=payload_off` | Decodes near-end record (`a0 = OPRING_OP_NONE` if empty). |
| `opring_update_near_cp` | `a0=r`, `a1=side`, `a2=cur_pos` | `a0=ERR_OK` / `ERR_INVALID_ARG` | Updates `cur_pos` in place if near-end record is `OP_CHECKPOINT`. |
| `opring_push_fixed` | `a0=r`, `a1=side`, `a2=op`, `a3=pos`, `a4=val` | `a0=ERR_OK` / `ERR_INVALID_ARG` / `TBUF_ERR_NO_SPACE` | Pushes opcodes `1..4`; slides shorter arc if needed to coalesce `gap_far`. |
| `opring_push_ins_range_reserve` | `a0=r`, `a1=side`, `a2=pos`, `a3=len` | `a0=status`, `a1=payload_off` | Writes `OP_INS_RANGE` header + footer and reserves `len` payload bytes for streaming. |
| `opring_pop_near` | `a0=r`, `a1=side` | `a0=op`, `a1=pos`, `a2=val_or_len` | Pops near-end record and normalizes anchors if side becomes empty. |

---

## 6. Build & Testing

* **CMake target:** `oasis32_textbuf` (static library, `-march=rv32imac_zifencei -mabi=ilp32`). Every function sits in its own `.section .text.<name>` for `--gc-sections` dead-code elimination (~4.5 KB combined across all three layers).
* **Tier 1 unit tests** (linked into `disks/test_suite`, never into production binaries):
  * `src/gapbuf_test.S` (`test_gapbuf_unit`) — boundary offsets, overlapping left/right gap moves, `peek_chunk`, `-ENOSPC`/`-EINVAL`, canaries, and 250-step PRNG fuzzing against a flat-array oracle.
  * `src/opring_test.S` (`test_opring_unit`) — all 5 opcodes on both sides at unaligned/wrap offsets, `len=260` & `len=0` `OP_INS_RANGE`, far-end batch eviction, circular arc slides in both directions, and canaries.
  * `src/tbuf_test.S` (`test_tbuf_unit`) — streaming `load_append`, multi-batch compound edit/undo/redo + `out_curspos`, idempotent/trailing checkpoints, Redo-clearing, atomic `-ENOSPC`, >64 B chunked `OP_INS_RANGE` replay, oversized-batch escape hatch, tiny-ring eviction oracle, and canaries.

---

## 7. Future Extensions & Forward-Compatibility Discipline

### Layer 2 Optimization: Peephole Collapsing of Adjacent Composable Instructions

Currently, every `tbuf_insert_byte` pushes a 6-byte `OP_DEL_BYTE` onto Undo's near end. A future optimization pass can collapse consecutive composable operations at Undo's near end in place — for example, merging sequential typing (`OP_DEL_BYTE` at `pos` followed by `pos + 1`) into a single 8-byte `OP_DEL_RANGE` (and similarly coalescing sequential backspaces/deletes) — multiplying effective undo history depth per KB of ring RAM without changing the 5-opcode wire format or the public `tbuf_*` API.

### Layer 1 Swap: Larger-than-RAM Disk-Backed Backing Store

The library is intentionally layered so an in-RAM `gapbuf` can later be swapped for a disk-paged block cache (or piece table) without rewriting `opring`, the editing/undo core of `textbuf`, or the editor itself:

* **Swap boundary (link-time seam):** A paged backend (`pagedbuf.S`) implements the same 10-function logical-byte-offset contract as `gapbuf.S` (plus teardown) and links into an alternate static library target (e.g., `oasis32_textbuf_paged`) with zero indirect-call overhead. `tbuf_peek_chunk(buf, pos)` pins the resident block containing `pos` into the RAM cache and returns `(bytes_left_in_block, cache_ptr)` — valid until the next `tbuf_*` call, so the backend is free to evict pages on subsequent calls. `opring.S` and the editing/undo loops in `textbuf.S` remain unchanged (history can stay in RAM; whole-batch eviction and the oversized-batch escape hatch already handle bounded history).
* **Expected lifecycle-only API deltas:**
  * `tbuf_init`: takes a disk/swap handle (e.g., `oafs_disk *` or swap-file descriptor) alongside the RAM cache slab `(cache_mem, cache_cap)`.
  * `tbuf_close` *(new)*: tears down/deletes any temporary swap file on editor exit/file close.
  * `tbuf_open_file` *(optional)*: fast lazy-open path alongside `tbuf_load_append` so huge files do not need to be copied into swap up front.
  * `TBUF_SIZE`: grows behind the constant to hold page-table/file-handle state.
* **Caller disciplines to follow now (so editors stay backend-agnostic):**
  1. **Always check `< 0` (`ERR_IO`) on reads and undo/redo**, not just mutations (`tbuf_byte_at`, `tbuf_read`, `tbuf_peek_chunk`, `tbuf_undo`, `tbuf_redo`).
  2. **Anchor the viewport locally** (e.g., track `top_of_screen_pos`) and stream via `tbuf_peek_chunk` instead of scanning from byte `0` on every keypress/frame.
  3. **Treat `tbuf_free` as informational** (remaining gap in RAM, or swap budget on disk) and gate edits on `TBUF_ERR_NO_SPACE` returned by mutations.
