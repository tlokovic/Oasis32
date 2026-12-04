# OasisFS (`OAFS`) Filesystem Specification (v1)

**Block-Chained Hierarchical Filesystem for Oasis32 Storage Media**

| | |
| :--- | :--- |
| **Filesystem Name** | `OAFS` (Oasis32 Filesystem) |
| **Format Version** | `1` |
| **Superblock Magic** | `0x5346_414F` (ASCII `"OAFS"`, little-endian) |
| **Block Size** | `512` bytes (`SD_SECTOR_SIZE`: `16` B header + `496` B payload) |
| **Directory Model** | Hierarchical subdirectories stored as regular chained files |

This document defines the OS-agnostic on-disk binary layout, structural invariants, block-chain allocation semantics, and RISC-V `ILP32` library API for the **OasisFS (`OAFS`)** filesystem on Oasis32 storage media.

---

## 1. Design Philosophy & Goals

`OasisFS` is a minimal, uniform, block-chained filesystem designed to be simple to implement in bare-metal RISC-V assembly while supporting dynamic file growth, subdirectories, and $O(1)$ formatting:

* **Coexists Cleanly With `"OA32"` Boot Images:** Reserves `LBA 0..2047` (1 MiB) ahead of the filesystem for an optional bootable `"OA32"` system image. Upgrading the boot image via the BIOS serial writer overwrites only `LBA 0..N` (`N < 2048`), leaving the filesystem untouched. Auto-boot conventions belong to the boot image, not the filesystem.
* **Uniform Block-Chained Representation:** Every allocated 512-byte sector after the superblock shares one 16-byte doubly-linked header and 496-byte payload. Regular files, directories (root and subdirectories), and the free-block list are all represented as chains of these identical blocks.
* **Lazy High-Water Mark Allocation:** Formatting does not touch the entire SD card. The superblock tracks `first_unchained_lba`; blocks below it belong to a chain (file, directory, or free list), while blocks at or above it are untamed and claimed on demand.
* **Two-Sector Resident Context:** The library requires no large RAM tables, FATs, bitmaps, or 4 KB stack sort buffers. Each `oafs_disk` holds two 512-byte buffers: a resident write-through copy of the superblock (`LBA 2048`) and a single-sector write-through cache for chained blocks (`LBA 2049+`), avoiding superblock/data cache thrashing.
* **Divorced File Handles:** An `oafs_file` handle is a thin, directory-agnostic stream cursor (`disk *`, `cur_lba`, `cursor`). Reading, writing, seeking, and truncating operate purely on the block chain without synchronizing back to any directory entry.

---

## 2. Document Conventions

* **Endianness:** All multi-byte integers are **little-endian**.
* **Addressing:** All disk locations are 0-based **Logical Block Addresses (LBAs)** of `512`-byte sectors.
* **Intervals:** `[A, B)` is half-open (includes `A`, excludes `B`); `A..B` is inclusive of both endpoints.
* **Reserved Fields:** Reserved fields must be written as `0x00` when creating or formatting structures and ignored by v1 readers.

---

## 3. Volume Layout Overview

An `OasisFS`-formatted SD card is divided into four contiguous LBA regions:

```text
LBA 0 .. 2047                          (2,048 sectors = 1 MiB)
  ┌──────────────────────────────────────────────────────────────────────┐
  │ Reserved Boot Region                                                 │
  │   • Optional "OA32" bootable system image at LBA 0..N                │
  │   • Left blank / non-OA32 on data-only disks                         │
  │   • Never allocated by OasisFS                                       │
  └──────────────────────────────────────────────────────────────────────┘
LBA 2048                               (1 sector = 512 B)
  ┌──────────────────────────────────────────────────────────────────────┐
  │ OasisFS Superblock ("OAFS", version 1)                               │
  │   • Magic, version, total_sectors, root_dir_lba, free_list_lba,      │
  │     first_unchained_lba, volume_label                                │
  └──────────────────────────────────────────────────────────────────────┘
LBA 2049 .. first_unchained_lba - 1    (chained blocks)
  ┌──────────────────────────────────────────────────────────────────────┐
  │ Chained Block Pool                                                   │
  │   • Every sector belongs to exactly one doubly-linked chain:         │
  │     a regular file, a directory (root or subdir), or the free list   │
  └──────────────────────────────────────────────────────────────────────┘
LBA first_unchained_lba .. total - 1   (untamed / uninitialized space)
  ┌──────────────────────────────────────────────────────────────────────┐
  │ Unchained Frontier                                                   │
  │   • Never yet allocated; claimed sequentially when free_list_lba == 0│
  └──────────────────────────────────────────────────────────────────────┘
```

---

## 4. Superblock Format (`LBA 2048`)

The `OasisFS` superblock always resides at **`LBA 2048`** (`OAFS_SUPER_LBA = 2048`) and occupies one 512-byte sector.

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `magic` | Magic identifier `0x5346_414F` (ASCII `"OAFS"`, bytes `0x4F, 0x41, 0x46, 0x53`). |
| `0x04` | 4 B | `uint32_t` | `version` | Format version. Must be `1` for `OasisFS` v1. |
| `0x08` | 4 B | `uint32_t` | `flags` | Volume-wide flags (`0` in v1; reserved). |
| `0x0C` | 4 B | `uint32_t` | `total_sectors` | Total 512-byte sectors governed by this volume (typically `BIOS_SD_CAPACITY` at format time). |
| `0x10` | 4 B | `uint32_t` | `root_dir_lba` | Head LBA of the root directory file chain (`2049` on fresh format). |
| `0x14` | 4 B | `uint32_t` | `free_list_lba` | Head LBA of the free-block chain, or `0` if the free list is empty. |
| `0x18` | 4 B | `uint32_t` | `first_unchained_lba` | High-water mark LBA; blocks `[2049, first_unchained_lba)` are chained, blocks `[first_unchained_lba, total_sectors)` are untamed (`2050` on fresh format). |
| `0x1C` | 32 B | `char[32]` | `volume_label` | Optional NUL-terminated ASCII volume label (up to 31 printable characters + NUL; zero-padded). |
| `0x3C` | 452 B | `uint8_t[452]` | `reserved` | Reserved for future extensions; must be `0x00` on format. |

### Superblock Validation

A valid `OasisFS` v1 superblock satisfies:
1. `magic == 0x5346_414F` and `version == 1`.
2. `total_sectors > OAFS_DATA_LBA` (`2049`) and `total_sectors <= physical_card_sectors` (queried via `BIOS_SD_CAPACITY`).
3. `first_unchained_lba >= OAFS_DATA_LBA + 1` (`2050`) and `first_unchained_lba <= total_sectors`.
4. `root_dir_lba >= OAFS_DATA_LBA` (`2049`) and `root_dir_lba < first_unchained_lba`.
5. `free_list_lba == 0` or (`free_list_lba >= OAFS_DATA_LBA` and `free_list_lba < first_unchained_lba`).

---

## 5. Chained Block Format (`LBA 2049+`)

Every sector in `[OAFS_DATA_LBA, first_unchained_lba)` has the following 512-byte layout:

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `prev_lba` | Previous LBA in this doubly-linked chain, or `0` if this is the head block. |
| `0x04` | 4 B | `uint32_t` | `next_lba` | Next LBA in this doubly-linked chain, or `0` if this is the tail block. |
| `0x08` | 4 B | `uint32_t` | `file_offset` | Logical byte offset where this block's payload starts in its file (ignored on free-list blocks). |
| `0x0C` | 4 B | `uint32_t` | `bytes_used` | Number of valid payload bytes in this block, `0..496` (ignored on free-list blocks). |
| `0x10` | 496 B | `uint8_t[496]` | `data` | Block payload bytes (`OAFS_BLOCK_DATA_SIZE = 496`). |

### Chain Invariants

1. **Non-Empty Chains:** Every active file and directory owns **at least one block** (`head_lba != 0`). An empty file or empty directory is a single block with `prev_lba = 0`, `next_lba = 0`, `file_offset = 0`, `bytes_used = 0`. A file's `head_lba` never changes for its lifetime.
2. **Strictly Full Interior Blocks:** For every active file or directory block:
   * If `next_lba != 0`, then `bytes_used` **must** equal `496`.
   * Only the tail block (`next_lba == 0`) may have `0 <= bytes_used <= 496`.
3. **Monotonic `file_offset`:** The head block has `file_offset == 0`. Each subsequent block has `next.file_offset == prev.file_offset + 496` (always an exact multiple of `496`).
4. **Doubly-Linked Symmetry:** For every link `A.next_lba == B` (`B != 0`), `B.prev_lba == A` and both `A, B` lie in `[OAFS_DATA_LBA, first_unchained_lba)`.
5. **Logical File Length:** A file's logical length in bytes is `tail.file_offset + tail.bytes_used`.
6. **Free-List Blocks:** Blocks in the `free_list_lba` chain maintain valid `prev_lba` and `next_lba` links; their `file_offset`, `bytes_used`, and `data` bytes are ignored.

---

## 6. Directory Files & Entry Format

Both the root directory (`root_dir_lba`) and any subdirectory are regular chained files whose logical byte stream is a packed array of **64-byte directory entries** (`OAFS_ENTRY_SIZE = 64`).

* Because `496` is not a multiple of `64`, directory entries naturally straddle block boundaries; all directory operations access entries through the `oafs_file` byte-stream layer (`seek` / `read` / `write`), which handles block boundaries transparently.
* End-of-directory is simply the directory file's logical EOF—there is no sentinel entry and no separate directory header.
* Subdirectories start empty (no `.` or `..` entries are synthesized in v1).

### 64-Byte Directory Entry Layout

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `flags` | Entry state and attribute bitmask (see below). |
| `0x04` | 4 B | `uint32_t` | `head_lba` | Immutable head LBA of the file or subdirectory chain (`>= 2049` when `USED = 1`). |
| `0x08` | 4 B | `uint32_t` | `file_type` | Optional 4-byte ASCII FourCC type tag (little-endian), or `0` if unspecified / directory. |
| `0x0C` | 4 B | `uint32_t` | `reserved` | Reserved for future metadata; `0` in v1. |
| `0x10` | 48 B | `char[48]` | `name` | NUL-terminated ASCII filename (1..47 characters + NUL; trailing bytes zero-padded). |

### Entry `flags` Bitmask

| Bit | Mask | Constant Name | Meaning |
| :---: | :---: | :--- | :--- |
| `0` | `0x0000_0001` | `OAFS_FLAG_USED` | `1` = active entry; `0` = deleted tombstone slot (reusable on create). |
| `1` | `0x0000_0002` | `OAFS_FLAG_DIR` | `1` = entry points to a subdirectory file; `0` = regular file. |
| `2..31` | `0xFFFF_FFFC` | — | Reserved; must be `0` in v1. |

### `file_type` FourCC Convention (Advisory)

> [!NOTE]
> `OasisDOS` currently leaves `file_type` set to `0` and relies on filename extensions (e.g., `.oa32`, `.oaex`) plus in-file magic headers instead. This field is retained in `OAFS` v1 for now and may be removed or repurposed in a future format revision.

| ASCII | Little-Endian Hex | Meaning |
| :---: | :---: | :--- |
| `\0\0\0\0` | `0x0000_0000` | Unspecified / generic raw file (or directory) |
| `"OA32"` | `0x3233_414F` | Bare-metal Oasis32 `"OA32"` bootable image |
| `"TEXT"` | `0x5458_4554` | Plain ASCII text or source code |
| `"BIN "` | `0x204E_4942` | Raw binary data |

### Filename & Tombstone Rules

* Must contain **1 to 47** printable ASCII bytes (`0x20..0x7E`), excluding `/` (`0x2F`), terminated by a `0x00` byte within `name[0..47]`.
* Trailing bytes after the first NUL must be `0x00`.
* Filenames are **case-sensitive** and must be **unique** among all active (`OAFS_FLAG_USED = 1`) entries within the same directory.
* **Tombstones:** Deleting an entry clears `OAFS_FLAG_USED` (writers should zero the 64-byte slot) without compacting the directory. Readers skip entries with `OAFS_FLAG_USED == 0`; `oafs_dir_create` reuses the first tombstone slot before appending a new 64-byte entry to the directory file.

---

## 7. Allocation, Reclamation & Crash-Safe Mutation Order

### 7.1 Formatting ($O(1)$)
1. Write a single empty root directory block at `LBA 2049` (`prev_lba = 0`, `next_lba = 0`, `file_offset = 0`, `bytes_used = 0`).
2. Write the superblock at `LBA 2048` with `root_dir_lba = 2049`, `free_list_lba = 0`, `first_unchained_lba = 2050`, and `total_sectors`.

### 7.2 Allocating One Block
1. **If `free_list_lba != 0`:** Pop the head block `B = free_list_lba`:
   * Read `B` to obtain `N = B.next_lba`.
   * If `N != 0`, update `N.prev_lba = 0` on disk.
   * Update `free_list_lba = N` in the superblock and `oafs_disk`.
2. **Else if `first_unchained_lba < total_sectors`:** Claim `B = first_unchained_lba`:
   * Increment `first_unchained_lba` in the superblock and `oafs_disk`.
3. **Else:** Fail with `OAFS_ERR_NO_SPACE`.

### 7.3 Freeing a Chain (`head_lba`)
Used when deleting a file/directory or detaching trailing blocks during `truncate`:
1. Walk from `head_lba` to the chain's tail block `T` (`T.next_lba == 0`).
2. Link `T.next_lba = old_free = disk->free_list_lba` and flush `T`.
3. If `old_free != 0`, update `old_free.prev_lba = T` and flush `old_free`.
4. Ensure `head_lba.prev_lba = 0` and flush `head_lba` (if `head_lba != T` and `prev_lba` was non-zero, e.g. detached tail on truncate).
5. Update `free_list_lba = head_lba` in the superblock and `oafs_disk`.

### 7.4 Mutation Ordering
* **Appending a Block to a File:** Initialize and flush the new block (`prev_lba = old_tail`, `next_lba = 0`, `file_offset = old_tail.file_offset + 496`, `bytes_used = ...`) **before** setting `old_tail.next_lba = new_lba`.
* **Creating an Entry:** Allocate and flush the new file's empty head block **before** writing the active directory entry pointing to it.
* **Deleting an Entry:** Mark the directory entry unused (`OAFS_FLAG_USED = 0`) **before** splicing its block chain onto `free_list_lba`. Deleting a directory (`OAFS_FLAG_DIR = 1`) must first verify the directory has zero active entries (`OAFS_ERR_NOT_EMPTY`).

---

## 8. Summary of Constants

| Constant | Value | Meaning |
| :--- | :--- | :--- |
| `OAFS_SUPER_LBA` | `2048` | Fixed LBA of the `OasisFS` superblock (after 1 MiB reserved boot region) |
| `OAFS_MAGIC` | `0x5346_414F` | Little-endian ASCII `"OAFS"` |
| `OAFS_VERSION` | `1` | `OasisFS` format version 1 |
| `OAFS_DATA_LBA` | `2049` | First allocatable chained-block LBA |
| `OAFS_BLOCK_HEADER_SIZE` | `16` | Chained-block header size in bytes |
| `OAFS_BLOCK_DATA_SIZE` | `496` | Payload bytes per chained block (`512 - 16`) |
| `OAFS_ENTRY_SIZE` | `64` | Size of one directory entry in bytes |
| `OAFS_NAME_MAX_LEN` | `47` | Maximum filename length excluding NUL terminator (`char[48]`) |
| `OAFS_LABEL_MAX_LEN` | `31` | Maximum volume label length excluding NUL terminator (`char[32]`) |

---

## 9. RISC-V Library API

`OasisFS` is provided as a reusable linkable RISC-V static library (`oasis32_oafs`, public header `lib/oafs/include/oafs.h`, verified on hardware by `disks/oafs_test`). The library is **write-through** (every mutating call flushes modified sectors synchronously before returning, so neither `unmount` nor `close` is required) and has **no filesystem global state**—the only library-owned static storage is a single 4-byte `.data` word holding the active serial debug log level (which is removed completely when compiled with `OAFS_DISABLE_LOGGING`). Callers own `BIOS_SD_INIT` and hot-swap recovery.

Callers allocate two lightweight, 4-byte-aligned opaque context structures in Public RAM (stack or `.bss`): `oafs_disk` and `oafs_file`.

### 9.1 `oafs_disk` (`1,040` Bytes, 4-Byte Aligned)

Populated by `oafs_disk_open` or `oafs_disk_format`. Holds a resident write-through copy of the entire 512-byte superblock (`LBA 2048`) followed by a single-sector write-through cache (`sector_buf`) for chained blocks (`LBA 2049+`).

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x000` | 512 B | `uint8_t[512]` | `superblock` | Resident, always-in-sync copy of `LBA 2048` (accessed directly via `OAFS_SUPER_OFF_*`). |
| `0x200` | 512 B | `uint8_t[512]` | `sector_buf` | Single-sector write-through cache / scratch buffer for `LBA 2049+` (`SD_SECTOR_SIZE`). Always clean on return. |
| `0x400` | 4 B | `uint32_t` | `cached_lba` | LBA currently loaded in `sector_buf`, or `0xFFFF_FFFF` (`OAFS_NO_CACHED_LBA`) if invalid. |
| `0x404` | 12 B | `uint32_t[3]` | `reserved` | Reserved (`0`); pads total size to a 16-byte multiple (`1,040` B = `0x410`) for `ILP32` stack allocation. |

**Cache Invariants:**
* `superblock` and `sector_buf` are strictly disjoint: `sector_buf` never caches `LBA 2048`, and superblock updates mutate `disk->superblock` and write `LBA 2048` directly without evicting `sector_buf`.
* Both buffers are strictly **write-through**: every mutating call flushes modified sectors synchronously before returning.
* Any failed `BIOS_SD_READ` or `BIOS_SD_WRITE` on `sector_buf` resets `cached_lba = 0xFFFF_FFFF`. On a failed `BIOS_SD_WRITE` of `LBA 2048`, the library rolls back the mutated word in `disk->superblock` (or the caller must re-open the disk after `ERR_IO` / `ERR_NO_DEVICE`).

### 9.2 `oafs_file` (`12` Bytes, 4-Byte Aligned)

A thin, directory-agnostic stream cursor into any chained file or directory.

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `oafs_disk *` | `disk` | Pointer to the owning `oafs_disk` context (must outlive this handle). |
| `0x04` | 4 B | `uint32_t` | `cur_lba` | LBA of the chained block containing the current cursor position. |
| `0x08` | 4 B | `uint32_t` | `cursor` | Current logical byte offset in the file. |

**Canonical Cursor Invariant:**
* On any non-tail block (`next_lba != 0`): `block.file_offset <= cursor < block.file_offset + 496`.
* On the tail block (`next_lba == 0`): `block.file_offset <= cursor <= block.file_offset + block.bytes_used` (allowing `cursor == block.file_offset + 496` only at EOF on an exact block boundary).
* Whenever a read or write finishes at `block.file_offset + 496` and `next_lba != 0`, `cur_lba` advances immediately to `next_lba` so every valid cursor position maps to a unique `cur_lba`.

**Aliasing & Handle Invalidation (Multiple Readers OR Single Writer):**
* Any number of `oafs_file` handles may concurrently perform read-only operations (`read`, `seek`, `tell`, `stat`, `dir_rewind`, `dir_read`, `dir_open`) on the same file or directory.
* Any mutating operation (`oafs_file_write`, `oafs_file_truncate`, `oafs_dir_create`, `oafs_dir_delete`, `oafs_dir_rename`, `oafs_dir_set_type`) **invalidates all other `oafs_file` handles** open on that same file or directory.
* `oafs_dir_delete` additionally **invalidates all `oafs_file` handles** open on the deleted file or subdirectory (its blocks are returned to `free_list_lba`).
* Using an invalidated handle results in undefined behavior (or `OAFS_ERR_CORRUPT`); callers must re-open or discard it.

### 9.3 Error Codes

All functions return a signed 32-bit status in `a0` (`a0 >= 0` on success, `a0 < 0` on error), reusing BIOS error codes (`include/abi/bios_abi.h`) and placing `OAFS`-specific errors starting at `-16`:

| Constant | Value | Meaning |
| :--- | :---: | :--- |
| `ERR_OK` | `0` | Success (from `bios_abi.h`). |
| `ERR_INVALID_ARG` | `-2` | Invalid pointer/alignment, malformed filename/label, reserved flag bits, or invalid `whence` (from `bios_abi.h`). |
| `ERR_IO` | `-5` | Underlying `BIOS_SD_READ` / `BIOS_SD_WRITE` failure (from `bios_abi.h`). |
| `ERR_NO_DEVICE` | `-6` | No SD card seated or card not initialized (from `bios_abi.h`). |
| `OAFS_ERR_NOT_OAFS` | `-16` | Superblock at `LBA 2048` failed magic, version, or bounds validation. |
| `OAFS_ERR_NOT_FOUND` | `-17` | No active directory entry matches the requested name, or directory iteration reached EOF. |
| `OAFS_ERR_EXISTS` | `-18` | An active entry with the requested filename already exists in this directory. |
| `OAFS_ERR_NO_SPACE` | `-19` | Both `free_list_lba == 0` and `first_unchained_lba == total_sectors`. |
| `OAFS_ERR_NOT_EMPTY` | `-20` | Attempted to delete a subdirectory that still contains active entries. |
| `OAFS_ERR_CLAMPED` | `-21` | Soft failure: `oafs_file_seek` requested an offset `< 0` or `> EOF`; cursor was clamped to the nearest valid bound (`0` or `EOF`). |
| `OAFS_ERR_CORRUPT` | `-22` | On-disk block header or directory entry violates structural invariants. |

### 9.4 Calling Convention & Encapsulation

* **ABI:** Standard RISC-V `ILP32` (`a0`–`a5` inputs, `a0` primary status/count, secondary outputs in `a1`–`a4` where noted; `s0`–`s11`, `sp`, `gp`, `tp` preserved; `sp` 16-byte aligned).
* **Opaque Contexts:** Callers allocate `OAFS_DISK_SIZE = 1040` B and `OAFS_FILE_SIZE = 12` B (4-byte aligned) and access them only through the API below.
* **Small Stack Footprint:** All functions operate with a small stack frame (`<= 128` B); no large stack workspaces are required.

### 9.5 Core Library Functions

> **Handle Preconditions:** All `disk`, `file`, and `dir_file` handle arguments must already be initialized unless tagged **`*(out)*`**. For `*(out)*` handles, the caller supplies uninitialized storage (`OAFS_DISK_SIZE` or `OAFS_FILE_SIZE` bytes, 4-byte aligned) that the function initializes on `ERR_OK` (contents are undefined on error).

#### Volume & Disk Operations (`oafs_disk.S`)

| Function | Arguments (`a0`–`a2`) | Returns (`a0`–`a4`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oafs_disk_open`** | `a0 = disk` *(out)* | `a0 = ERR_OK` or `< 0` | Reads and validates `LBA 2048` against `BIOS_SD_CAPACITY`; **initializes** the caller's in-memory `disk` context (`cached_lba = OAFS_NO_CACHED_LBA`). |
| **`oafs_disk_format`** | `a0 = disk` *(out)*<br>`a1 = total_sectors` (`0` = card capacity)<br>`a2 = label_cstr` (`0` = empty) | `a0 = ERR_OK` or `< 0` | Writes an empty root directory block at `LBA 2049`, writes a fresh v1 superblock at `LBA 2048` (`free_list_lba = 0`, `first_unchained_lba = 2050`), and **initializes** the caller's in-memory `disk` context. |
| **`oafs_disk_get_info`** | `a0 = disk`<br>`a1 = label_buf` (`32` B, or `0` to skip) | `a0 = ERR_OK` or `< 0`<br>`a1 = total_sectors`<br>`a2 = root_dir_lba`<br>`a3 = free_list_lba`<br>`a4 = first_unchained_lba` | Zero-I/O accessor returning metadata from `disk->superblock`; if `label_buf != 0`, copies the 32-byte NUL-terminated `volume_label` directly from `disk->superblock`. |
| **`oafs_disk_set_label`** | `a0 = disk`<br>`a1 = label_cstr` (`0` = clear) | `a0 = ERR_OK` or `< 0` | Validates `label_cstr` (0–31 printable ASCII chars) and updates `volume_label` in `disk->superblock` and `LBA 2048` (zero-padded). |
| **`oafs_disk_stat_space`** | `a0 = disk` | `a0 = ERR_OK` or `< 0`<br>`a1 = total_free_blocks`<br>`a2 = unchained_blocks`<br>`a3 = free_list_blocks` | Walks `free_list_lba` to count recycled blocks, adds `total_sectors - first_unchained_lba`, and returns the breakdown. |

#### File Stream Operations (`oafs_file.S`)

| Function | Arguments (`a0`–`a2`) | Returns (`a0`–`a2`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oafs_file_open_root`** | `a0 = disk`<br>`a1 = file` *(out)* | `a0 = ERR_OK` or `< 0` | **Initializes** `file` pointing at `disk->root_dir_lba` with `cursor = 0` (validating the head block header). |
| **`oafs_file_open_lba`** | `a0 = disk`<br>`a1 = file` *(out)*<br>`a2 = head_lba` | `a0 = ERR_OK` or `< 0` | Low-level open: validates `head_lba` (`prev_lba == 0`, `file_offset == 0`) and **initializes** `file` at `cursor = 0`. |
| **`oafs_file_read`** | `a0 = file`<br>`a1 = dst_ptr`<br>`a2 = len` | `a0 = bytes_read` (`>= 0`) or `< 0` | Reads up to `len` bytes (`len <= 0x7FFF_FFFF`) from `file->cursor` into `dst_ptr`, stopping at EOF and advancing `cursor` / `cur_lba`. Returns `0` at EOF. |
| **`oafs_file_write`** | `a0 = file`<br>`a1 = src_ptr`<br>`a2 = len` | `a0 = bytes_written` (`== len`) or `< 0` | Writes `len` bytes at `file->cursor` (overwriting existing bytes and extending the chain with newly allocated blocks as needed), flushing synchronously and advancing `cursor` / `cur_lba`. |
| **`oafs_file_seek`** | `a0 = file`<br>`a1 = offset` (signed `int32_t`)<br>`a2 = whence` (`SET`/`CUR`/`END`) | `a0 = ERR_OK`, `OAFS_ERR_CLAMPED`, or `< 0`<br>`a1 = new_cursor` | Moves `cursor` relative to start (`OAFS_SEEK_SET = 0`), current position (`OAFS_SEEK_CUR = 1`), or EOF (`OAFS_SEEK_END = 2`). If the target is `< 0` or `> EOF`, clamps `cursor` to `0` or `EOF`, updates `cur_lba` accordingly, and returns `OAFS_ERR_CLAMPED` with `a1 = new_cursor`. |
| **`oafs_file_tell`** | `a0 = file` | `a0 = ERR_OK`<br>`a1 = cursor`<br>`a2 = cur_lba` | Zero-I/O accessor returning the current logical cursor and block LBA. |
| **`oafs_file_stat`** | `a0 = file` | `a0 = ERR_OK` or `< 0`<br>`a1 = size_bytes`<br>`a2 = block_count` | Walks forward from `file->cur_lba` to the tail block (without modifying `file->cursor` or `file->cur_lba`) and computes total logical size (`tail.file_offset + tail.bytes_used`) and block count (`tail.file_offset / 496 + 1`). |
| **`oafs_file_truncate`** | `a0 = file` | `a0 = ERR_OK` or `< 0` | Truncates the file at `file->cursor`: sets `cur_block.bytes_used = cursor - cur_block.file_offset`, detaches `cur_block.next_lba` (if non-zero), sets `cur_block.next_lba = 0`, and splices the detached chain onto `free_list_lba`. |

#### Directory Navigation (`oafs_dir.S`)

Tombstones (`OAFS_FLAG_USED = 0`) are an internal implementation detail hidden from callers. Callers iterate a directory via a simple forward loop (`oafs_dir_rewind` followed by repeated `oafs_dir_read` calls) without needing to call `oafs_file_seek` directly on the directory handle.

| Function | Arguments (`a0`–`a1`) | Returns (`a0`–`a3`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oafs_dir_rewind`** | `a0 = dir_file` | `a0 = ERR_OK` or `< 0` | Resets `dir_file` to offset `0` (`oafs_file_seek(dir_file, 0, OAFS_SEEK_SET)`) so iteration starts from the beginning of the directory. |
| **`oafs_dir_read`** | `a0 = dir_file`<br>`a1 = name_buf` (`48` B, or `0` to skip) | `a0 = ERR_OK` or `< 0`<br>`a1 = head_lba`<br>`a2 = flags`<br>`a3 = file_type` | Starting from `dir_file->cursor`, reads 64-byte entries while skipping tombstones until the next active (`USED`) entry, advancing `dir_file->cursor` past it. Returns `OAFS_ERR_NOT_FOUND` at EOF. |

#### Directory Entry Manipulation (`oafs_dir.S`)

All manipulation functions operate on an initialized `oafs_file` opened on the target directory (root or subdirectory). Each function **rewinds `dir_file` to offset `0` before scanning and rewinds `dir_file` to offset `0` before returning**—so callers never see intermediate cursor states and can immediately invoke another manipulation call (no-op rewind) or restart iteration cleanly. Per the aliasing rules in §9.2, mutating calls (`create`, `delete`, `rename`, `set_type`) invalidate any other `oafs_file` handles open on that directory, and `delete` also invalidates all handles open on the deleted entry.

| Function | Arguments (`a0`–`a4`) | Returns (`a0`–`a2`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oafs_dir_open`** | `a0 = dir_file`<br>`a1 = out_file` *(out)*<br>`a2 = name_cstr` | `a0 = ERR_OK` or `< 0`<br>`a1 = flags`<br>`a2 = file_type` | Rewinds `dir_file`, scans for active entry `name_cstr`, validates invariants, **initializes** `out_file` at the entry's `head_lba` (works for both files and subdirectories), and rewinds `dir_file`. |
| **`oafs_dir_create`** | `a0 = dir_file`<br>`a1 = out_file` *(out; or `0` to skip)*<br>`a2 = name_cstr`<br>`a3 = flags` (`0` or `OAFS_FLAG_DIR`)<br>`a4 = file_type` (FourCC) | `a0 = ERR_OK` or `< 0` | Validates `name_cstr` and `flags` (forces `OAFS_FLAG_USED`). Rewinds `dir_file`, scans for uniqueness (`OAFS_ERR_EXISTS`) and first tombstone slot, allocates one empty head block, writes the 64-byte entry (reusing tombstone or appending at EOF), **initializes** `out_file` if non-null, and rewinds `dir_file`. |
| **`oafs_dir_delete`** | `a0 = dir_file`<br>`a1 = name_cstr` | `a0 = ERR_OK` or `< 0` | Rewinds `dir_file` and finds active entry `name_cstr`. If `OAFS_FLAG_DIR` is set, verifies the target directory has zero active entries (`OAFS_ERR_NOT_EMPTY`). Zeroes the 64-byte slot (`USED = 0`), splices the target's block chain onto `free_list_lba`, and rewinds `dir_file`. |
| **`oafs_dir_rename`** | `a0 = dir_file`<br>`a1 = old_name_cstr`<br>`a2 = new_name_cstr` | `a0 = ERR_OK` or `< 0` | Validates `new_name_cstr`, rewinds `dir_file`, verifies uniqueness (`OAFS_ERR_EXISTS`; same name is a no-op), updates `name` in the entry, and rewinds `dir_file`. |
| **`oafs_dir_set_type`** | `a0 = dir_file`<br>`a1 = name_cstr`<br>`a2 = file_type` (FourCC) | `a0 = ERR_OK` or `< 0` | Rewinds `dir_file`, locates active entry `name_cstr`, updates its advisory `file_type` FourCC, and rewinds `dir_file`. |

#### Debug Logging (`oafs_log.S`)

Serial debug logging (`BIOS_SERIAL_WRITE`) is a library-wide facility stored in a single 4-byte `.data` word initialized to `OAFS_DEFAULT_LOG_LEVEL` (default `OAFS_LOG_NONE = 0`). Logging is compiled in by default so changing `OAFS_DEFAULT_LOG_LEVEL` at build time acts as a master switch without altering binary layout; define `OAFS_DISABLE_LOGGING` to strip all logging code, strings, and `.data` storage.

| Level | Constant | Emitted Events |
| :---: | :--- | :--- |
| `0` | `OAFS_LOG_NONE` | Silent. |
| `1` | `OAFS_LOG_ERROR` | Invariant violations (`OAFS_ERR_CORRUPT`), `OAFS_ERR_NOT_OAFS`, `OAFS_ERR_NO_SPACE`, and SD I/O errors. |
| `2` | `OAFS_LOG_OPS` | Block allocation/freeing, volume open/format, file append/truncate/seek-clamp, and directory create/delete. |
| `3` | `OAFS_LOG_IO` | Every sector cache read (`HIT`/`MISS`), sector cache flush, and superblock flush. |

| Function | Arguments (`a0`) | Returns (`a0`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oafs_set_log_level`** | `a0 = level` (`0..3`) | `a0 = ERR_OK` or `ERR_INVALID_ARG` | Sets the library-wide serial debug log verbosity (`OAFS_LOG_NONE`..`OAFS_LOG_IO`). When `OAFS_DISABLE_LOGGING` is defined, validates `level` and acts as a no-op. |

---

## 10. Proposal for Position-Agnostic `OasisFS`

> [!NOTE]
> **Status:** Planned refactor (prerequisite for Oasis32 DOS Milestone 5's embedded system-bundle filesystem in `docs/DOS.md §3`). Once implemented and verified, the main specification (§1–§9 above) should be updated to reflect the new position-agnostic model and this proposal section retired.

### Motivation & Architectural Shift

Currently, `OasisFS` v1 bakes in the assumption that a volume's superblock always lives at `LBA 2048` (`OAFS_SUPER_LBA`), its chained-block pool starts at `LBA 2049` (`OAFS_DATA_LBA`), and `total_sectors` represents an exclusive ending LBA equal to the card's capacity.

Under the position-agnostic model, `OasisFS` has **no opinions about bootloaders or where on a storage device a volume lives**. A valid `OasisFS` volume is simply any contiguous region of sectors `[super_lba, super_lba + sector_count)` on the device (with `super_lba >= 1` so `data_lba = super_lba + 1 >= 2` never collides with the null-LBA sentinel `0`), where the first sector is the superblock and the superblock delineates that region as its own. Higher-level software (such as `Oasis32 DOS`) owns the partition map and decides where each volume lives.

### Proposed Design Details

* **Superblock Region Bounds (`sector_count`):** Replace `total_sectors` (offset `0x0C`) with `sector_count`—the number of 512-byte sectors owned by *this* volume, including its superblock at `super_lba`. Given `super_lba` at open/format time:
  * `data_lba = super_lba + 1`
  * `end_lba = super_lba + sector_count` (validated `sector_count >= 2`, no `uint32_t` wrap, and `end_lba <= physical_card_sectors`)
  * `first_unchained_lba` lies in `[data_lba + 1, end_lba]`
  * `root_dir_lba` lies in `[data_lba, first_unchained_lba)`
  * `free_list_lba` is `0` or lies in `[data_lba, first_unchained_lba)`
  * Free space is `(end_lba - first_unchained_lba) + free_list_blocks`.
* **Volume-Level Read-Only Flag:** Define `OAFS_SUPER_FLAG_READONLY = (1 << 0)` in `superblock.flags` (offset `0x08`) and add `OAFS_ERR_READ_ONLY` (e.g., `-23`). When `OAFS_SUPER_FLAG_READONLY` is set, all mutating operations (`oafs_file_write`, `oafs_file_truncate`, `oafs_dir_create`, `oafs_dir_delete`, `oafs_dir_rename`, `oafs_dir_set_type`, `oafs_disk_set_label`) fail immediately with `OAFS_ERR_READ_ONLY` without modifying disk or cache state.
* **No Change to `OAFS_DISK_SIZE` (`1,040` B):** Store `super_lba` and `data_lba` in two of the three existing reserved padding words in `oafs_disk` (`0x404` and `0x408`, leaving `0x40C` reserved).
* **Parameterized Disk Open & Format:**
  * `oafs_disk_open(a0 = disk, a1 = super_lba)` opens the volume whose superblock resides at `super_lba` (`>= 1`).
  * `oafs_disk_format(a0 = disk, a1 = super_lba, a2 = sector_count, a3 = label_cstr)` formats a fresh volume at `super_lba` spanning `sector_count` sectors (`sector_count == 0` means from `super_lba` to the end of the card: `card_sectors - super_lba`).
* **Switching Volumes on the Same `oafs_disk` Context:** `oafs_disk_open` and `oafs_disk_format` explicitly support reclaiming an already-initialized `oafs_disk` to switch to a different volume on the same SD card (overwriting `superblock`, `super_lba`, `data_lba`, and resetting `cached_lba = OAFS_NO_CACHED_LBA`). Because `oafs_disk` is strictly write-through, no dirty state is lost; however, **switching volumes on an `oafs_disk` invalidates all existing `oafs_file` handles referencing that `oafs_disk`** (analogous to physical card removal).

### Implementation Checklist (Phase 1 — Behavior-Neutral Checkpoint)

- [ ] **Replace `total_sectors` with `sector_count`:** Rename superblock field/constants (`OAFS_SUPER_OFF_SECTOR_COUNT`), update superblock validation, `oafs_disk_get_info`, `oafs_disk_stat_space`, and `_oafs_alloc_block` frontier checks to compute `end_lba = super_lba + sector_count`.
- [ ] **Parameterize `oafs_disk_open` and `oafs_disk_format` with `super_lba`:** Remove hardcoded `OAFS_SUPER_LBA` (`2048`) and `OAFS_DATA_LBA` (`2049`) from `lib/oafs`; store `super_lba` and `data_lba` in `oafs_disk` (`0x404` / `0x408`) and update `oafs_disk.S`, `oafs_internal.S` (`_oafs_super_flush`, `_oafs_read_block`, `_oafs_alloc_block`, `_oafs_free_chain`), and `oafs_file.S` (`oafs_file_stat`, `oafs_file_read`, `oafs_file_seek` hop budgets). (`oafs_dir.S` requires no LBA changes.)
- [ ] **Add volume-level `READONLY` superblock flag:** Define `OAFS_SUPER_FLAG_READONLY` (`1 << 0`) and `OAFS_ERR_READ_ONLY` (`-23`), validate reserved `superblock.flags` bits on open, and reject all mutating calls (`oafs_file_write`, `oafs_file_truncate`, `oafs_dir_create`, `oafs_dir_delete`, `oafs_dir_rename`, `oafs_dir_set_type`, `oafs_disk_set_label`) when set.
- [ ] **Support reclaiming/switching `oafs_disk` across volumes:** Ensure `oafs_disk_open` and `oafs_disk_format` cleanly reinitialize an already-used `oafs_disk` (always resetting `cached_lba = OAFS_NO_CACHED_LBA` before/on failure) and document the handle-invalidation rule on volume switch.
- [ ] **Update `lib/oafs` headers and `docs/Filesystem.md`:** Bring §1–§9 of `docs/Filesystem.md`, `lib/oafs/include/oafs.h`, and `lib/oafs/src/oafs_internal.h` fully in sync with the position-agnostic specification.
- [ ] **Adapt `disks/dos/` to the new API and bump user volume start to `32 MiB`:** Define `DOS_USER_FS_SUPER_LBA = 65536` (`0x1_0000`, `32 MiB`) in `disks/dos/dos_defs.h` and update `disks/dos/` (`disk.S`, `cmd.S`) to pass it to `oafs_disk_open` / `oafs_disk_format`. Update `df` to compute data blocks from `sector_count - 1` (removing its hardcoded `2049`), and update `unformat` to zero only the key header/superblock sectors (`LBA 0`, `LBA 128`, and `LBA 65536`) rather than linearly wiping every sector in `0..65536`. Do not add the boot-bundle filesystem yet; other than the one-time reformat for the new `sector_count` / `LBA 65536` layout, DOS behavior remains unchanged.
- [ ] **Update and expand `disks/oafs_test`:** Migrate existing test phases to the new `super_lba` / `sector_count` APIs, and add explicit tests for formatting and mounting multiple `OasisFS` volumes on the same SD card, switching a single `oafs_disk` context back and forth between them, enforcing per-volume `sector_count` bounds, and rejecting mutations on `OAFS_SUPER_FLAG_READONLY` volumes.
