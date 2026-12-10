# Oasis32 In-Flight Task Tracking

This document tracks ongoing and upcoming engineering improvements,
testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features for Oasis32.

Our guiding priorities are Reliability/Testability first, RAM code size a
close second, runtime third, and code reuse a distant fourth.

**Completed-item hygiene:** Keep `[x]` items only while actively working on related subsystems or when they provide useful ramp-up context for upcoming tasks. Prune them once they stop adding orientation value—completed items burn context, go stale quickly, and obscure where we're heading.

*(For completed test-suite architecture and conventions, see `disks/test_suite/README.md`; for on-system docs conventions, see `AGENTS.md`.)*

## BUGS: Known & Latent Bugs

Concrete defects, overflow/wrap-around hazards, and correctness issues:

*(None currently.)*

---

## FEATURES: Feature & Tooling TODOs

Short-term feature and tooling additions:

*(None currently.)*

---

## TEXT_BUFFER: Testable Library for Undo-Managed Text Edit Buffer

A self-contained, zero-`malloc`, Tier 1 RAM-testable RISC-V assembly library (`lib/textbuf`, working API prefix `tbuf_`) that backs a future Oasis32 text editor.

### Layered Architecture (`lib/textbuf`)

The library is deliberately decomposed into three cleanly separated, independently testable modules so that text storage, circular bytecode framing, and undo/redo orchestration stay orthogonal:

1. **Layer 1 — Backing Text Store (`gapbuf`):** A raw, unmanaged logical byte array exposing a public, directly testable logical-offset API (`init`, `clear`, `len`, `free`, `byte_at`, `read`, `peek_chunk`, `insert_byte`, `insert`, `delete`) with **zero** knowledge of undo/redo. Implemented first as an in-RAM gap buffer; swappable later for a larger-than-RAM disk-paged block cache behind the exact same logical-byte-offset interface.
2. **Layer 2a — Opcode Split-Ring Deque (`opring`):** An opcode-bookend-aware, business-logic-agnostic split ring with two symmetric sides (`side = 0` / `side = 1`). Owns all high-edge-case-density circular math — byte-wise unaligned `u16`/`u32` wrap-around access, bookend stepping from all four ends, whole-batch far-end eviction, circular arc-sliding (`gap_far` → `gap_now`), and zero-copy `OP_INS_RANGE` payload streaming — with **zero** knowledge of `gapbuf` or which opcodes invert which.
3. **Layer 2b — Undo-Managed Glue (`tbuf`):** Thin orchestration layer wiring `gapbuf` and `opring` together to implement the public `tbuf_*` API (`tbuf_undo` and `tbuf_redo` share one short loop parameterized by `(src_side, dst_side)`).

### Core Concept: Undo-Managed Arenas (Nouns, Not Verbs)

Robust undo/redo is often misframed around *verbs* ("which user operations are undoable?"). The sound framing is around *nouns*: draw a strict boundary defining **which state** lives inside the **undo-managed arena**.

* **Strict invertibility invariant:** *Every* mutation to state inside the undo-managed arena must pass through fine-grained primitive mutators (directly or via higher-level helpers). As each primitive executes, it dynamically emits one or more inverse instructions onto the near end of the active history deque whose combined effect negates what it just did. Performing an unmanaged mutation on arena state is a category error.
* **Logical vs. physical equivalence:** Undo/redo guarantees restoring the exact *logical* state of the arena, not necessarily its internal *memory layout* (e.g., where the gap sits). Consequently, history instructions must reference text locations using referentially stable **logical byte offsets** (`0..doc_len`), never raw pointers or internal buffer addresses.
* **Arena boundary for `tbuf`:**
  * **Inside the arena:** The logical byte sequence (`0..doc_len`) only.
  * **Outside the arena:** Editor/UI state (cursor, selection, viewport, active tab). Keeping the cursor outside the arena means pure navigation (arrow keys, scrolling to inspect after an Undo) never mutates undo-managed state and never obliterates the redo deque.
  * **Crossing the boundary:** Checkpoints capture the caller's cursor position as metadata (not as a state mutation), so undoing/redoing a batch still returns the exact historical cursor position to the UI.

### Symmetric History Model & Whole-Batch Checkpoints

Instead of heap-allocated command closures, history is stored as compact, variable-length bytecode instructions in two double-ended queues (**deques**) — Undo and Redo — sharing a single fixed-size split ring centered conceptually around `NOW`. Each deque has a **near end** (facing `NOW`, where ops are pushed/popped) and a **far end** (furthest from `NOW`, where batches are evicted when full):

```text
  -------- UNDO SIDE --------   NOW   -------- REDO SIDE --------
  CP op op CP opC opB opA        |      op op op op CP op op CP
  (furthest)       (nearest)             (nearest)        (furthest)
```

* **Leading, idempotent checkpoints:** Only top-level UI code calls `tbuf_checkpoint(buf, cur_pos)`, dropping a boundary when *starting* a new kind of user action (lower-level helpers never touch checkpoints, so they compose freely without nesting counters or `begin`/`end` leak hazards). If the instruction at Undo's near end is already a checkpoint, `tbuf_checkpoint` updates its `cur_pos` in place rather than stacking a duplicate; a lone checkpoint at the near end with no ops after it is not an undoable batch.
* **Canonical batch shape (both sides):** Every batch on either deque has the exact same shape from far (furthest) to near (`NOW`):
  `[ CP(cursor_before_batch), inv_op_1, inv_op_2, ..., inv_op_k ]`
* **Undo and Redo are identical:** Flipping a batch across `NOW` pushes `CP(cur_pos)` onto the destination's near end, pops and executes instructions from the source's near end (each dynamically emitting its inverse onto the destination's near end), and finally pops the source's `CP` to return `out_curspos`. `tbuf_undo` and `tbuf_redo` are the same single operation with `(src, dst)` swapped.
* **Whole-batch-only eviction:** When the fixed-size history ring fills up, the furthest *whole batch* is discarded from the far end. Every batch remaining in the ring is guaranteed complete, so Undo always lands on a real checkpointed state with its exact historical cursor position.

### Bytecode Framing & Proposed Opcode Set

To support $O(1)$ stepping from all four ends of the split ring (near-end pop and far-end whole-batch eviction on both Undo and Redo) while keeping payloads in normal forward/little-endian order, every instruction uses **symmetric bookends** (identical layout on both Undo and Redo, reserving `0` as an invalid sentinel):

| Opcode | ID | Layout (left → right) | Total Size | Inverse Emitted on Replay |
| :--- | :---: | :--- | :---: | :--- |
| `OP_CHECKPOINT` | `1` | `[1] [cur_pos: u32] [1]` | **6 B** | *(Boundary marker; returns `cur_pos`)* |
| `OP_DEL_BYTE` | `2` | `[2] [pos: u32] [2]` | **6 B** | `OP_INS_BYTE(pos, deleted_byte)` |
| `OP_INS_BYTE` | `3` | `[3] [pos: u32] [byte: u8] [3]` | **7 B** | `OP_DEL_BYTE(pos)` |
| `OP_DEL_RANGE` | `4` | `[4] [pos: u32] [len: u16] [4]` | **8 B** | `OP_INS_RANGE(pos, len, deleted_bytes)` |
| `OP_INS_RANGE` | `5` | `[5] [len: u16] [pos: u32] [bytes: len] [len: u16] [5]` | **10 + `len` B** | `OP_DEL_RANGE(pos, len)` |

* **Design notes:**
  * `pos` is `u32` (future-proof for larger-than-RAM documents up to 4 GB).
  * `len` is `u16` (up to 65,535 B — larger than any in-RAM history ring on Oasis32).
  * Because instructions are byte-packed in a ring, `u16`/`u32` fields may be unaligned or straddle the ring wrap boundary; Hazard3 traps on misaligned `lh`/`lw`/`sh`/`sw`, so all multi-byte reads/writes go through tiny byte-wise ring helpers (`lbu`/`sb` + shifts), handling both alignment and wrap-around uniformly with zero scratch copies.
  * Peephole collapsing (e.g., merging consecutive typing into `OP_DEL_RANGE`) can be layered on top of these 5 opcodes.

### Shared Split-Ring Layout & Eviction Mechanics

The split-ring geometry and opcode layer live together in one cohesive Layer 2 module (avoiding intermediate scratch buffers so `OP_INS_RANGE` streams deleted bytes directly from `gapbuf_peek_chunk` into the ring, while keeping internal helpers for wrap-safe reads/writes and arc-sliding).

```text
  ──▶ [ undo_far ── UNDO ──▶ undo_near ] ── gap_now ── [ redo_near ◀── REDO ── redo_far ] ── gap_far ──▶ (wraps)
```

* **Control state (4 words + `base`/`cap`):** `undo_far`, `undo_len` (so `undo_near = (undo_far + undo_len) mod cap`), and `redo_near`, `redo_len` (so `redo_far = (redo_near + redo_len) mod cap`). Using `(anchor, len)` eliminates empty-vs-full ambiguity and uses 100% of `cap` bytes (`total_free = cap - undo_len - redo_len`).
* **Doing mode (99% of edits):** Redo is cleared (`redo_len = 0`, `redo_near = undo_far`), leaving one arc (`Undo`) and one gap (`gap_now == total_free`). Overflow evicts whole batches from `undo_far` in $O(1)$ with zero shifting.
* **Undo / Redo mode:** Popping from the source's near end immediately grows `gap_now`; pushing the inverse onto the destination's near end shrinks `gap_now`. Symmetric/shrinking inverses never collide.
* **Asymmetric inverse growth (`gap_now < k`, e.g., `OP_DEL_RANGE` → `OP_INS_RANGE`):**
  1. Evict furthest whole batch(es) from the source's far end (stopping before the active batch), then if still needed from the destination's far end (stopping before the batch being built), until `total_free >= k`.
  2. Slide the shorter arc (`Undo` or `Redo`) around the ring to close `gap_far`, coalescing all free space into `gap_now`.
  3. **Oversized single-batch escape hatch:** If a single flipped batch's inverse exceeds the entire ring `cap` (e.g., undoing a 10 KB paste in a 4 KB ring), the Undo itself still succeeds and restores the document, while the destination deque resets to empty.
* **`-ENOSPC` & error semantics:**
  * *Doing mode:* `tbuf_insert*` calls Layer 1 first; on `TBUF_ERR_NO_SPACE`, nothing in the document changed, so no inverse is emitted and Undo/Redo are untouched. If a single `tbuf_delete` has an `OP_INS_RANGE` inverse larger than `hist_cap`, the delete still succeeds and the history ring resets to empty.
  * *Undo/Redo mode:* For a fixed-capacity in-RAM `gapbuf`, `TBUF_ERR_NO_SPACE` during Undo or Redo is mathematically impossible because every replayed intermediate state is an exact historical state that already fit in `text_cap`. Layer 2 still propagates any `< 0` error from Layer 1 so a future disk-paged backend (`TBUF_ERR_NO_SPACE` / `ERR_IO`) works cleanly.

### Implemented RISC-V ILP32 API (`oasis32_textbuf` / `lib/textbuf/include/textbuf.h`)

Link against CMake target `oasis32_textbuf` (`#include "textbuf.h"`). Caller owns all memory (zero `malloc`): a 4-byte-aligned `TBUF_SIZE` (40 B) control struct (embedding `GAPBUF_SIZE` 16 B + `OPRING_SIZE` 24 B), a text buffer slab, and a history ring slab. Error codes reuse `ERR_OK (0)`, `ERR_INVALID_ARG (-2)`, `ERR_IO (-5)` from `abi/bios_abi.h`, plus `TBUF_ERR_NO_SPACE (-16)` and `TBUF_UNDO_EMPTY (1)`.

#### Lifecycle & Streaming Load (Non-Undoable)
| Function | Arguments | Returns | Notes |
| :--- | :--- | :--- | :--- |
| `tbuf_init` | `a0=buf`, `a1=text_mem`, `a2=text_cap`, `a3=hist_mem`, `a4=hist_cap` | `a0=0` (or err) | Initializes empty buffer and empty history ring. *(A disk-paged backend would also take an I/O ops/handle struct.)* |
| `tbuf_clear` | `a0=buf` | `a0=0` (or `-EIO`) | Resets document to empty and clears undo/redo history. |
| `tbuf_load_append` | `a0=buf`, `a1=src`, `a2=len` | `a0=0` / `-ENOSPC` / `-EIO` | Appends initial file bytes in arbitrary chunks (e.g., 512 B sectors) without recording undo history; establishes baseline state without requiring the whole file in a contiguous RAM buffer. |

#### Read-Only Queries & View Access
| Function | Arguments | Returns | Notes |
| :--- | :--- | :--- | :--- |
| `tbuf_len` | `a0=buf` | `a0=doc_len` | Current logical byte length (`uint32_t`). |
| `tbuf_free` | `a0=buf` | `a0=free_bytes` | Remaining writable capacity (gap bytes in RAM, or backing-store budget). |
| `tbuf_byte_at` | `a0=buf`, `a1=pos` | `a0=byte` (`0..255`) or `< 0` (`-EINVAL` / `-EIO`) | Logical byte lookup (hides internal layout/paging). |
| `tbuf_read` | `a0=buf`, `a1=pos`, `a2=dst`, `a3=len` | `a0=bytes_read` or `< 0` (`-EIO`) | Copies logical slice `[pos, pos+len)` into `dst`, spanning gaps or page boundaries. |
| `tbuf_peek_chunk` | `a0=buf`, `a1=pos` | `a0=len` (`0` at EOF, `< 0` err), `a1=ptr` | Zero-copy resident window: returns the longest contiguous in-RAM run starting at `pos` (at most 2 chunks for a gap buffer; 1 chunk per resident block for a paged cache). Pointer is valid until the next `tbuf_*` call. |

#### Undo-Managed Mutations
All mutations take a **logical byte offset** `pos`, lower into invertible primitive instructions (recording inverses onto Undo and clearing Redo):

| Function | Arguments | Returns | Notes |
| :--- | :--- | :--- | :--- |
| `tbuf_insert_byte` | `a0=buf`, `a1=pos`, `a2=byte` | `a0=0` / `-ENOSPC` / `-EINVAL` / `-EIO` | Compact fast path for single-char typing. |
| `tbuf_insert` | `a0=buf`, `a1=pos`, `a2=src`, `a3=len` | `a0=0` / `-ENOSPC` / `-EINVAL` / `-EIO` | Bulk insert (paste, newline, etc.). |
| `tbuf_delete` | `a0=buf`, `a1=pos`, `a2=len` | `a0=0` / `-EINVAL` / `-EIO` | Deletes `[pos, pos+len)`. Inverse captures the deleted bytes. |

*(Compound edits like "replace selection" compose `tbuf_delete` + `tbuf_insert` after a leading `tbuf_checkpoint`.)*

#### Checkpoints & Undo / Redo
| Function | Arguments | Returns | Notes |
| :--- | :--- | :--- | :--- |
| `tbuf_checkpoint` | `a0=buf`, `a1=cur_pos` | `a0=0` | Drops a batch boundary capturing `cur_pos` (updates `cur_pos` in place if Undo's near end is already a checkpoint). |
| `tbuf_undo` | `a0=buf`, `a1=cur_pos` | `a0=0` (ok) / `1` (empty) / `< 0` (err), `a1=out_curspos` | Replays one whole batch from Undo → Redo, recording `cur_pos` on Redo's new checkpoint. |
| `tbuf_redo` | `a0=buf`, `a1=cur_pos` | `a0=0` (ok) / `1` (empty) / `< 0` (err), `a1=out_curspos` | Replays one whole batch from Redo → Undo, recording `cur_pos` on Undo's new checkpoint. |
| `tbuf_can_undo` / `tbuf_can_redo` | `a0=buf` | `a0=0` or `1` | Reports whether at least one complete batch is available on that side. |

### Staged Implementation & Design TODOs
- [x] **Layer 1 — Implement & Tier 1 unit-test `gapbuf` (raw in-RAM backing store in `lib/textbuf`):**
  - Implemented public `gapbuf_*` API (`init`, `clear`, `len`, `free`, `byte_at`, `read`, `peek_chunk`, `insert_byte`, `insert`, `delete`) in `lib/textbuf/src/gapbuf.S` (672 B total `.text`, `--gc-sections` friendly).
  - Added Tier 1 RAM-only unit tests in `lib/textbuf/src/gapbuf_test.S` (`test_gapbuf_unit`, passing on hardware: gap movement, boundary offsets `0`/`len`, split & clamped reads, `peek_chunk` traversal, `-ENOSPC`/`-EINVAL`, canaries, and 250-step PRNG fuzzing against a flat-array oracle).
- [x] **Layer 2 (Design) — Finalize bytecode framing, split-ring layout & edge semantics:**
  - Symmetric bookends, 5-opcode set, two-arc/two-gap split-ring layout, asymmetric-growth coalescing, oversized-batch escape hatch, and `-ENOSPC` semantics captured above; peephole collapsing deferred to a follow-up pass.
- [x] **Layer 2a — Implement & Tier 1 unit-test `opring` (opcode-aware split-ring deque in `lib/textbuf`):**
  - Implemented public `opring_*` API (`init`, `clear`, `clear_side`, `side_len`, `free`, `write_bytes`, `read_bytes`, `evict_far_batch`, `has_multi_batches`, `peek_near`, `update_near_cp`, `push_fixed`, `push_ins_range_reserve`, `pop_near`) in `lib/textbuf/src/opring.S` (~2.2 KB total `.text`, `--gc-sections` friendly).
  - Added Tier 1 RAM-only unit tests in `lib/textbuf/src/opring_test.S` (`test_opring_unit`, passing on hardware: all 5 opcodes on both sides at unaligned/wrap offsets, `len=260` high-byte `u16` & `len=0` `OP_INS_RANGE`, far-end batch eviction over `OP_INS_RANGE`, wrap-straddling circular arc slides in both directions, error paths, and canaries).
- [x] **Layer 2b — Implement & Tier 1 unit-test `tbuf` (undo/redo glue on top of `gapbuf` + `opring`):**
  - Implemented public `tbuf_*` API in `lib/textbuf/include/textbuf.h` and `lib/textbuf/src/textbuf.S` (1,680 B `.text`; ~4.5 KB combined across all three layers of `oasis32_textbuf`). Read-only queries are 4-byte tail-jumps to `gapbuf_*`; `tbuf_undo`/`tbuf_redo` share one symmetric `_tbuf_flip_batch`.
  - Added Tier 1 RAM-only unit tests in `lib/textbuf/src/tbuf_test.S` (`test_tbuf_unit`, passing on hardware: streaming `load_append`, 3-batch compound edit/undo/redo + `out_curspos` round-trips, trailing idempotent checkpoints, Redo-clearing on new edit, atomic `-ENOSPC`, 80-byte `> 64 B` chunked `OP_INS_RANGE` replay, oversized-batch escape hatch, tiny 48 B ring asymmetric eviction/redo, and canaries).
- [ ] **Layer 2 (Optimization) — Peephole collapsing of adjacent composable instructions:**
  - Collapse consecutive typing/backspacing at Undo's near end (e.g., merging sequential `OP_DEL_BYTE` / `OP_DEL_RANGE` ops in place) to multiply effective undo history depth per KB of ring RAM.
- [ ] **Next — Build the Oasis32 Text Editor on top of `oasis32_textbuf`:**
  - Design and build the editor UI/application as a DOS executable linking `oasis32_textbuf` (keeping cursor, selection, and viewport outside the undo-managed arena; calling `tbuf_checkpoint(buf, cur_pos)` only at top-level UI action boundaries; snapping/scrolling to `out_curspos` returned by `tbuf_undo` / `tbuf_redo`).

---

## CLEANUPS: Drift, Hygiene & Minor Polish

Code drift, doc/code mismatches, naming inconsistencies, and small non-behavioral cleanups:

*(None currently.)*

---

## DECOMPOSITION: Subsystem Decomposition & Testability (Opportunistic)

Pull from these incrementally when actively modifying a subsystem (prioritizing active layers like `lib/oafs`, `lib/oaxf`, `launch.S`, and `syscall.S` over already-stable BIOS/UI code):

### `lib/oaxf` (Currently ZERO Automated Tests — Planned `oaxf_test` Tier 1 Suite)
- [ ] **Unit-test `_oaxf_crc16_update` (`oaxf_internal.S:41-70`)** — standard vectors, incremental chaining, `len == 0`, upper-16-bit masking.
- [ ] **Add pure framing + link-time I/O mock seam for self-contained RAM tests:**
  - Extract pure Start/Data packet encode/validate helpers (`"OAXF"` magic, `flags`, `pkt_len` bounds, CRC).
  - Isolate the ~3 UART/timer primitives (`tx_buf`, `rx_byte_timeout`, `time_us`) into `oaxf_io_bios.S` so `test_suite` can link a RAM-backed `oaxf_io_mock.S` instead—zero runtime overhead in DOS, while enabling scripted-byte-stream tests of multi-chunk transfers, 0-byte transfers, CRC → NAK → retry recovery, 16-bit `seq` wrap-around, timeouts, and peer cancels without a host-side script.
- [ ] **Decide on `internal/bios/src/oaxf_rx.S` duplication:** `oaxf_rx.S` (421 lines) is a near line-for-line duplicate of `lib/oaxf` and already uses only public `ecall`s. Either (a) add `oaxf_recv_begin_with_byte0` to `lib/oaxf` and share it, or (b) keep separate for BIOS/user build-boundary purity and share wire-format test vectors.
- [ ] **Drop unnecessary `ra` save/restore** on `ecall`-only leaf functions (`_oaxf_tx_buf`, `_oaxf_rx_byte_timeout`).

### `lib/oafs` (SD-Only Integration Tests; No Isolated Pure Unit Tests)
- [ ] **Extract pure validators & math for RAM-only unit testing:**
  - `_oafs_validate_superblock` from `oafs_disk_open` (`oafs_disk.S:82-120`).
  - `_oafs_validate_block_header` from `_oafs_read_block` (`oafs_internal.S:213-244`).
  - Unit-test existing `_oafs_validate_copy_str` (`oafs_internal.S:542-608`).
  - Isolate `oafs_file_seek` signed/unsigned target, wrap, and clamping math (`oafs_file.S:684-756, 798-808`).
- [ ] **Deduplicate internal invariants:**
  - Canonical Cursor Invariant check (copied 3× in `oafs_file.S:308-320, 466-481, 892-904`).
  - LBA range check (`data_lba <= lba < first_unchained_lba`, repeated ~8×).
- [ ] **Optional block-device ops seam / mock backend:** Allows fault injection (`OAFS_ERR_CORRUPT`, `ERR_IO`, `ERR_NO_DEVICE`) without wearing or corrupting a physical SD card.
- [ ] **Minor cleanups:** Remove redundant double `_oafs_validate_copy_str` call in `oafs_disk_set_label` (`oafs_disk.S:383-401`); evaluate replacing private `_oafs_streq` (`oafs_internal.S:622-640`) with `lib/strings:str_eq`; drop unnecessary `ra` save/restore on `_oafs_cache_read`/`_flush` when logging is disabled.

### `disks/dos` (Currently ZERO Automated Tests; Tight 64 KB RAM Budget)
- [x] **Unify & test boot/executable header validation (`launch.S` → `lib/dos/src/dos_img_hdr.S`)** — unified into pure leaf `dos_validate_img_header` with Tier 1 unit tests in `dos_util_test.S`.
- [ ] **Extract & test `argv` arena + 16-byte `user_sp` layout math (`launch.S:485-510, 554-579`)** — high blast radius (stack alignment & payload overlap).
- [ ] **Export syscall validators as zero-cost internal testable seams (`syscall.S:38-77`)** — `dos_validate_ro_cstr` and `dos_validate_exe_buf` are already pure leaves; unit-test wrap-around, `size == 0`, and `DOS_EXE_RAM_BASE - 1` boundaries.
- [ ] **Unit-test `dos_crc32_update` (`launch.S:44-64`)** — already a pure leaf.
- [ ] **Separate pure state mutations from VRAM rendering in interactive UI components:**
  - `prompt.S`: line-editor insert/backspace/delete + 16-entry circular history, duplicate suppression, draft save/restore, and busy/response prompt state.
  - `console.S`: 200-row scrollback ring buffer, pending-wrap (`col == 80`) semantics, and scroll-pinning math.
  - `ui.S:dos_ui_render_sep` (L46–123): pure 80-byte separator line formatter with left-truncation (`"..."`) testable with buffer canaries.
- [ ] **Code-size & duplication cleanups inside DOS:**
  - Replace `prompt.S:dos_streq` (L44–58) and `dos_strcpy_len` (L23–38) with `lib/strings` (`str_eq`, `str_copy`, already linked).
  - Deduplicate `cmd_format`/`cmd_unformat` `"yes"` confirmation and `dos_console_render` row-copy loop (`console.S:219-224` & `251-256`).
  - Remove dead/duplicate `.rodata` strings (`cmd.S` unused `str_unknown_cmd`; `disk.S`/`ui.S` duplicates).
  - Lower-priority pure seams: `cmd_format` flag parser and `dos_disk_poll` 5-state transition logic (`disk.S:167-253`).

### `internal/bios` (Currently ZERO Automated Tests)
- [ ] **`input.S` — Extract HID protocol & diff state machines:**
  - Extract pure `hid_feed_byte(state_ptr, byte)` from `input_uart1_irq_handler` (L193–275) so the UART1 ISR becomes a thin FIFO-drain loop.
  - Decouple `hid_process_kbd` (L319–490) from direct `TIMER0_BASE` MMIO pokes (return repeat action for ISR glue to apply) and pass `state_ptr` in `a0`.
  - Pass `a0 = state_ptr` to `hid_process_mouse` (L497–597, already 100% pure) and export as an internal testable seam.
  - Unit-test `input_kbd_keycode_to_ascii` (L923–957, already a pure leaf).
- [x] **`sd.S` — Extract CSD parser:** Extracted pure leaf `sd_parse_csd_sectors` into `internal/bios/src/sd_csd.S` with Tier 1 unit tests (`sd_csd_test.S`) and fixed all CSD v1/v2 edge cases.
- [ ] **`bootloader.S` — Unit-test existing pure leaves & clean up duplication:**
  - Unit-test `boot_validate_header` (L996–1038), `boot_crc32` (L1076–1100), and `boot_memmove` (L1106–1131).
  - Replace 7 inline 8-instruction byte-copy loops with `boot_memmove`.
  - Remove dead unreferenced functions `boot_probe_sd` (L192–236) and `boot_serial_read_buf` (L1185–1230).
  - Consider factoring the shared arbitrary-chunk 32-byte header / sector accumulator between `boot_from_serial` and `boot_write_sd`.
- [ ] **`video.S` — Test pure sprite blitter in-place:**
  - `core1_draw_sprite_list` (L757–907) and `core1_rev16_pair_t6` (L915–949) are 100% pure with high clipping/flip/blend edge-case density. Test them in-place via a small trampoline that initializes pinned `s5`/`s11` and fake buffers—**do not** change their calling convention.
- [ ] **Minor BIOS cleanups:**
  - Consolidate identical `main.S:boot_text_puts` (L318–337) and `bootloader.S:boot_dvi_puts` (L1327–1345).
  - Add missing `.type`/`.size` directives to internal helpers in `oaxf_rx.S`.
  - Low priority: `text.S` 80×60 console state machine (`text_putc`, `text_scroll_up`/`down`) could be decoupled from hardcoded buffer addresses if we ever want isolated tests.

---

## MEMORY_SAVINGS: Additional Memory Savings (If Needed)

Optional DOS RAM reserves to pull from if 64 KB `DOS_RAM` slack gets tight again (currently **18,640 B / 28.4%** slack above the 4 KB minimum stack).

When working on RAM/code-size changes, be sure to use the build-time size reports (before and after) to give a breakdown of what savings were achieved in which areas.

- [ ] **Share transient `.bss` scratch buffers in DOS (~768 B reclaimable)**
  - `launch_io_buf` (512 B) + `launch_path_buf` (256 B) and `cmd_io_buf` (516 B) + `cmd_path_buf` (256 B) are never live simultaneously.
- [ ] **Revisit DOS scrollback buffer size (`dos_sb_buf`)**
  - Total DOS `.bss` is ~23.5 KB (`dos_sb_buf` alone is 16,000 B = 200 × 80 rows).
