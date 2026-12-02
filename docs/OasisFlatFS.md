# OasisFlatFS (`OAFLAT`) Filesystem Specification (v1)

**Contiguous-Extent Flat Filesystem for Oasis32 Storage Media**

| | |
| :--- | :--- |
| **Filesystem Name** | `OAFLAT` (Oasis32 Flat Filesystem) |
| **Format Version** | `1` |
| **Superblock Magic** | `0x4C46_414F` (ASCII `"OAFL"`, little-endian) |
| **Block Size** | `512` bytes (`SD_SECTOR_SIZE`) |
| **Directory Capacity** | Fixed `512` named file entries (`64` sectors = `32 KB`) |

This document defines the OS-agnostic on-disk binary layout, structural invariants, free-space allocation semantics, and generic boot-region conventions for the **OAFLAT** filesystem on Oasis32 storage media.

---

## 1. Design Philosophy & Goals

`OAFLAT` is an intentionally minimal, retro-inspired flat filesystem designed to be easy to implement in bare-metal RISC-V assembly while supporting a full self-hosted software stack on Oasis32:

* **Coexists Cleanly With `"OA32"` Boot Images:** Reserves `LBA 0..2047` (1 MiB) ahead of the filesystem for an optional bootable `"OA32"` system image. Upgrading the boot image via the BIOS serial writer overwrites only `LBA 0..N` (`N < 2048`), leaving the filesystem untouched.
* **Uniform Bootable & Data-Only Disks:** A disk without an `"OA32"` header at `LBA 0` is ignored by the BIOS auto-booter but is still a valid OAFLAT data volume as long as its superblock is present at `LBA 2048`.
* **Contiguous Per-File Extents:** Every file occupies a single contiguous run of 512-byte LBA sectors (`[start_lba, start_lba + sector_count)`). Files are **not** required to be contiguous with each other or ordered by LBA.
* **No On-Disk Free List or Allocation Table:** With at most `512` directory entries (32 KB total), free space is discovered dynamically by scanning and sorting the active file extents in RAM. There is no FAT, bitmap, or inode table to keep in sync or corrupt.
* **Ordered File Sequence:** Directory slots `0..511` define an explicit, user-visible ordering of files independent of where their sectors live on disk.
* **OS-Agnostic Storage Contract:** `OAFLAT` defines how named files and a single optional auto-boot pointer are stored on disk. Executable formats, memory maps, launch policies, and user interfaces belong to the operating system or loader layered on top.

---

## 2. Document Conventions

* **Endianness:** All multi-byte integers are **little-endian**.
* **Addressing:** All disk locations are 0-based **Logical Block Addresses (LBAs)** of `512`-byte sectors.
* **Intervals:** `[A, B)` is half-open (includes `A`, excludes `B`); `A..B` is inclusive of both endpoints.
* **Reserved Fields:** Reserved fields must be written as `0x00` when creating or formatting structures and ignored by v1 readers.

---

## 3. Volume Layout Overview

An OAFLAT-formatted SD card is divided into four contiguous regions:

```text
LBA 0 .. 2047          (2,048 sectors = 1 MiB)
  ┌──────────────────────────────────────────────────────────────────────┐
  │ Reserved Boot Region                                                 │
  │   • Optional "OA32" bootable system image at LBA 0..N                │
  │   • Left blank / non-OA32 on data-only disks                         │
  │   • Never allocated for OAFLAT file data                             │
  └──────────────────────────────────────────────────────────────────────┘
LBA 2048               (1 sector = 512 B)
  ┌──────────────────────────────────────────────────────────────────────┐
  │ OAFLAT Superblock ("OAFL", version 1)                                │
  │   • Magic, version, total_sectors, boot_entry pointer, volume label  │
  └──────────────────────────────────────────────────────────────────────┘
LBA 2049 .. 2112       (64 sectors = 32,768 B, fixed)
  ┌──────────────────────────────────────────────────────────────────────┐
  │ Directory Table (512 × 64-byte entries; 8 entries per sector)        │
  │   • Entry 0 .. Entry 511 (ordered file list)                         │
  └──────────────────────────────────────────────────────────────────────┘
LBA 2113 .. total - 1  (remaining card capacity)
  ┌──────────────────────────────────────────────────────────────────────┐
  │ Data Area                                                            │
  │   • Dynamically sized, contiguous per-file sector extents            │
  │   • Extents may appear in any order with free gaps between them      │
  └──────────────────────────────────────────────────────────────────────┘
```

---

## 4. Superblock Format (`LBA 2048`)

The OAFLAT superblock always resides at **`LBA 2048`** (`OAFLAT_SUPER_LBA = 2048`) and occupies one 512-byte sector.

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `magic` | Magic identifier `0x4C46_414F` (ASCII `"OAFL"`, bytes `0x4F, 0x41, 0x46, 0x4C`). |
| `0x04` | 4 B | `uint32_t` | `version` | Format version. Must be `1` for OAFLAT v1. |
| `0x08` | 4 B | `uint32_t` | `flags` | Volume-wide flags (`0` in v1; reserved). |
| `0x0C` | 4 B | `uint32_t` | `total_sectors` | Total 512-byte sectors governed by this volume (typically `BIOS_SD_CAPACITY` at format time). |
| `0x10` | 4 B | `uint32_t` | `boot_entry` | Optional directory entry index (`0..511`) designated as the volume's auto-boot target, or `0xFFFF_FFFF` (`OAFLAT_NO_BOOT_ENTRY`) if none is set. |
| `0x14` | 32 B | `char[32]` | `volume_label` | Optional NUL-terminated ASCII volume label (up to 31 printable characters + NUL; zero-padded). |
| `0x34` | 460 B | `uint8_t[460]` | `reserved` | Reserved for future extensions; must be `0x00` on format. |

### Superblock Validation

A valid OAFLAT v1 superblock satisfies:
1. `magic == 0x4C46_414F` and `version == 1`.
2. `total_sectors > OAFLAT_DATA_LBA` (`2113`) and `total_sectors <= physical_card_sectors` (queried via `BIOS_SD_CAPACITY`).
3. `boot_entry == 0xFFFF_FFFF` or `boot_entry < 512`.

---

## 5. Directory Table & Entry Format

The directory table always spans **`LBA 2049..2112`** (`OAFLAT_DIR_LBA = 2049`, `OAFLAT_DIR_SECTORS = 64`) and consists of `512` packed **64-byte directory entries**—exactly **8 entries per 512-byte sector**, with no entry straddling a sector boundary.

For directory index `i` (`0 <= i < 512`):
* **Sector LBA:** `2049 + (i >> 3)`
* **Byte offset within sector:** `(i & 7) << 6`

### 64-Byte Directory Entry Layout

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `flags` | Entry state and attribute bitmask (see below). |
| `0x04` | 4 B | `uint32_t` | `start_lba` | Starting LBA of the file's contiguous data extent (`0` if `sector_count == 0`). |
| `0x08` | 4 B | `uint32_t` | `sector_count` | Number of contiguous 512-byte sectors allocated to this file. |
| `0x0C` | 4 B | `uint32_t` | `size_bytes` | Exact logical file length in bytes (`0 <= size_bytes <= sector_count * 512`). |
| `0x10` | 4 B | `uint32_t` | `file_type` | Optional 4-byte ASCII FourCC type tag (little-endian), or `0` if unspecified. |
| `0x14` | 4 B | `uint32_t` | `reserved` | Reserved for future metadata (e.g., CRC-32 or sequence number); `0` in v1. |
| `0x18` | 40 B | `char[40]` | `name` | NUL-terminated ASCII filename (1..39 characters + NUL; trailing bytes zero-padded). |

### Entry `flags` Bitmask

| Bit | Mask | Constant Name | Meaning |
| :---: | :---: | :--- | :--- |
| `0` | `0x0000_0001` | `OAFLAT_FLAG_USED` | `1` = active file entry; `0` = unused/free directory slot. |
| `1` | `0x0000_0002` | `OAFLAT_FLAG_EXEC` | Advisory flag indicating the file is a launchable executable (its exact binary format and launch policy are identified by `file_type` and/or its in-file header). |
| `2` | `0x0000_0004` | `OAFLAT_FLAG_READONLY` | Advisory write-protection flag (tools should refuse to overwrite or delete without confirmation). |
| `3..31` | `0xFFFF_FFF8` | — | Reserved; must be `0` in v1. |

### `file_type` FourCC Convention (Advisory)

`file_type` is an advisory 4-byte little-endian ASCII tag identifying the file's content format. `OAFLAT` itself does not interpret file payloads; common tags include:

| ASCII | Little-Endian Hex | Meaning |
| :---: | :---: | :--- |
| `\0\0\0\0` | `0x0000_0000` | Unspecified / generic raw file |
| `"OA32"` | `0x3233_414F` | Bare-metal Oasis32 `"OA32"` bootable image |
| `"TEXT"` | `0x5458_4554` | Plain ASCII text or source code |
| `"BIN "` | `0x204E_4942` | Raw binary data |

Operating systems layered on `OAFLAT` may define additional FourCC tags for their own executable or document formats.

### Filename Rules

* Must contain **1 to 39** printable ASCII bytes (`0x20..0x7E`), terminated by a `0x00` byte within `name[0..39]`.
* Trailing bytes after the first NUL must be `0x00`.
* Filenames are **case-sensitive** and must be **unique** among all active (`OAFLAT_FLAG_USED = 1`) entries.
* Because `OAFLAT` has a flat namespace, characters such as `/` or `.` are permitted in filenames if users or tools wish to organize names conventionally (e.g., `src/hello.S`).

---

## 6. Structural Invariants

A well-formed OAFLAT volume satisfies all of the following invariants:

1. **Unused & Sparse Entries:** Active (`OAFLAT_FLAG_USED = 1`) and unused (`OAFLAT_FLAG_USED = 0`) entries may be freely interspersed across slots `0..511`—entries are not required to be packed at the front, so deletions never shift other entry indices or `boot_entry`. Whenever `(flags & OAFLAT_FLAG_USED) == 0`, readers and extent scanners must ignore all remaining bytes of the 64-byte entry and must **not** reject a volume for non-zero residual data in unused slots. Zeroing all 64 bytes on delete is recommended writer hygiene, not a strict format requirement.
2. **Extent Bounds:** Every active entry with `sector_count > 0` must satisfy:
   * `start_lba >= OAFLAT_DATA_LBA` (`2113`)
   * `start_lba + sector_count <= total_sectors` (without 32-bit unsigned overflow)
   * `size_bytes <= sector_count * 512` (allowing `sector_count` to be larger than `ceil(size_bytes / 512)` if slack space is intentionally reserved)
3. **Zero-Length Files:** An active entry may have `size_bytes == 0` and `sector_count == 0` (with `start_lba == 0`). Zero-sector files occupy no space in the data area and are excluded from extent overlap checks.
4. **Non-Overlapping Extents:** For any two distinct active entries $A$ and $B$ with `sector_count > 0`, their sector intervals $[A.\text{start}, A.\text{end})$ and $[B.\text{start}, B.\text{end})$ must be strictly disjoint.
5. **Partial Tail Sector:** When `size_bytes` is not a multiple of `512`, bytes `[size_bytes, sector_count * 512)` are undefined padding (writers should zero-pad the remainder of the final sector).
6. **Independent Ordering:** Directory index order (`0..511`) is independent of physical `start_lba` order. Reordering directory entries never requires moving file data.

---

## 7. Free-Space Discovery & File Operations

Because `OAFLAT` intentionally omits an on-disk free list, all allocation is derived directly from the directory table.

### 7.1 Finding Free Space (`needed_sectors`)

With at most 512 entries, the entire active extent list fits in **4 KB of RAM** (`512 × 8` bytes for `(start_lba, end_lba)` pairs):

1. Scan all `512` directory entries and collect `(start_lba, start_lba + sector_count)` for every active entry with `sector_count > 0`.
2. Sort the collected intervals by `start_lba` ascending.
3. Inspect the candidate free gaps in order:
   * **Leading gap:** `[OAFLAT_DATA_LBA, interval[0].start)` (or `[OAFLAT_DATA_LBA, total_sectors)` if no files have sectors).
   * **Interior gaps:** `[interval[i].end, interval[i + 1].start)` for each adjacent pair.
   * **Trailing gap:** `[interval[n - 1].end, total_sectors)`.
4. Select any gap whose length is `>= needed_sectors` (first-fit, best-fit, or trailing-append policy is up to the writer). If no single contiguous gap is large enough, allocation fails until space is freed or the volume is compacted.

### 7.2 Crash-Safe Mutation Order

Because `OAFLAT` has no journal, writers should order sector writes so that a power loss or reset never leaves a directory entry pointing at unwritten sectors:

* **Creating a File:**
  1. Find a free directory slot and a free LBA gap of `needed_sectors = ceil(size_bytes / 512)`.
  2. Write all file data sectors to `[start_lba, start_lba + needed_sectors)` **first**.
  3. Populate the 64-byte directory entry and write its single directory sector **last**.
* **Updating / Growing a File:**
  * *Fits in existing allocation (`new_size <= sector_count * 512`):* Overwrite the data sectors in-place, then update `size_bytes` in the directory sector.
  * *Needs more sectors:* Either extend into an immediately adjacent free gap, **or** allocate a new contiguous gap, write the full updated contents there, and atomically switch the directory entry's `(start_lba, sector_count, size_bytes)` in one sector write (providing copy-on-write safety).
* **Deleting a File:**
  * Zero the 64-byte directory entry and write its directory sector. If `boot_entry` pointed to the deleted index, reset `boot_entry = 0xFFFF_FFFF` in the superblock. Its sectors become free automatically on the next scan.
* **Compacting / Defragmenting (Optional Utility):**
  * Sort active entries by `start_lba` ascending and slide each extent downward to eliminate interior gaps, updating each entry's `start_lba` after its sectors are copied.

---

## 8. Filesystem Boot Semantics

`OAFLAT` defines only the minimal on-disk hooks needed to coexist with Oasis32's boot mechanism:

1. **Reserved Boot Region (`LBA 0..2047`):** Always excluded from file allocation. A bootable disk places an `"OA32"` system loader or OS image starting at `LBA 0`; a data-only disk leaves `LBA 0` without `"OA32"` magic. Updating the boot image in `LBA 0..2047` never disturbs `LBA 2048+`.
2. **Volume Auto-Boot Pointer (`boot_entry`):** The superblock stores a single optional directory index (`0..511`, or `0xFFFF_FFFF` for none). Whether and how a boot loader honors `boot_entry`—including any startup override UI or executable format dispatch—is defined by the loader or OS, not by `OAFLAT`.

---

## 9. Summary of Constants

| Constant | Value | Meaning |
| :--- | :--- | :--- |
| `OAFLAT_SUPER_LBA` | `2048` | Fixed LBA of the OAFLAT superblock (after 1 MiB reserved boot region) |
| `OAFLAT_MAGIC` | `0x4C46_414F` | Little-endian ASCII `"OAFL"` |
| `OAFLAT_VERSION` | `1` | OAFLAT format version 1 |
| `OAFLAT_DIR_LBA` | `2049` | Fixed starting LBA of the directory table |
| `OAFLAT_DIR_SECTORS` | `64` | Fixed directory table size in sectors (`32 KB`) |
| `OAFLAT_MAX_ENTRIES` | `512` | Fixed number of directory entries (`64 × 8`) |
| `OAFLAT_DATA_LBA` | `2113` | Fixed first allocatable data LBA (`2049 + 64`) |
| `OAFLAT_ENTRY_SIZE` | `64` | Size of one directory entry in bytes (`8` per sector) |
| `OAFLAT_NAME_MAX_LEN` | `39` | Maximum filename length excluding NUL terminator (`char[40]`) |
| `OAFLAT_NO_BOOT_ENTRY` | `0xFFFF_FFFF` | Sentinel disabling auto-boot |

---

## 10. RISC-V Library API

The `OAFLAT` library is **stateless** (zero library-owned `.bss` or global state) and **write-through** (no dirty buffering, so neither `unmount` nor `close` is required). Callers own `BIOS_SD_INIT` and hot-swap recovery; `OAFLAT` operates on an already-initialized card and propagates `ERR_NO_DEVICE` / `ERR_IO` if media is removed or fails.

Instead of hidden internal state, callers allocate two lightweight, 4-byte-aligned context structures in Public RAM (stack or `.bss`): `oaflat_disk` and `oaflat_file`.

### 10.1 `oaflat_disk` (`528` Bytes, 4-Byte Aligned)

Populated by `oaflat_disk_open` after reading and validating the superblock at `LBA 2048`. Holds the volume's runtime metadata and a single-sector **write-through** cache (`sector_buf`) shared across directory and file operations.

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `total_sectors` | Total 512-byte sectors governed by this volume (from superblock, validated `<= BIOS_SD_CAPACITY`). |
| `0x04` | 4 B | `uint32_t` | `boot_entry` | Cached superblock `boot_entry` (`0..511`, or `0xFFFF_FFFF` = `OAFLAT_NO_BOOT_ENTRY`). Kept in sync on disk mutations. |
| `0x08` | 4 B | `uint32_t` | `cached_lba` | LBA currently loaded in `sector_buf`, or `0xFFFF_FFFF` (`OAFLAT_NO_CACHED_LBA`) if the cache is empty/invalid. |
| `0x0C` | 4 B | `uint32_t` | `reserved` | Reserved (`0`); aligns `sector_buf` to `+0x10` and pads total size to a 16-byte multiple (`528` B) for `ILP32` stack allocation. |
| `0x10` | 512 B | `uint8_t[512]` | `sector_buf` | Single-sector write-through cache / scratch buffer (`SD_SECTOR_SIZE`). Always clean on return from every API call. |

**Cache Invariants:**
* `sector_buf` is strictly **write-through**: every mutating call flushes modified sectors synchronously to the SD card before returning, so evicting `sector_buf` never requires writeback.
* Any failed `BIOS_SD_READ` or `BIOS_SD_WRITE` must reset `cached_lba = 0xFFFF_FFFF`.
* Any direct full-sector write that bypasses `sector_buf` must invalidate `cached_lba` if the written LBA matches `cached_lba`.

### 10.2 `oaflat_file` (`24` Bytes, 4-Byte Aligned)

Populated by `oaflat_file_open` (by filename or directory index) and passed to `oaflat_file_read` / `oaflat_file_write`. Caches the file's directory slot and contiguous extent bounds so byte-range I/O translates to sector LBAs in $O(1)$ time.

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `oaflat_disk *` | `disk` | Pointer to the owning `oaflat_disk` context (must remain valid for the lifetime of this `oaflat_file`). |
| `0x04` | 4 B | `uint32_t` | `entry_index` | Directory slot index (`0..511`). |
| `0x08` | 4 B | `uint32_t` | `flags` | Cached directory entry `flags` bitmask (`OAFLAT_FLAG_*`). |
| `0x0C` | 4 B | `uint32_t` | `start_lba` | Starting LBA of the file's contiguous data extent (`0` if `sector_count == 0`). |
| `0x10` | 4 B | `uint32_t` | `sector_count` | Allocated capacity in 512-byte sectors (capped at `<= 0x007F_FFFF` so `sector_count * 512` never overflows `uint32_t`). |
| `0x14` | 4 B | `uint32_t` | `size_bytes` | Current logical file length in bytes (`0 <= size_bytes <= sector_count * 512`). Updated in-place on write/truncate. |

**Lifetime & Growth Semantics (v1):**
* **No `close` required:** Because `oaflat_disk` is write-through and there is no global open-file table, an `oaflat_file` can simply be discarded when no longer needed.
* **Staleness Contract:** An `oaflat_file` becomes stale if the volume is compacted, or if its entry is deleted, moved, or resized through a different `oaflat_file` instance.
* **Fixed-Capacity Writes (v1):** `sector_count` is chosen when a file is created. `oaflat_file_write` may write at any byte range `[offset, offset + len)` within `sector_count * 512`—automatically zero-filling any gap `[size_bytes, offset)` when `offset > size_bytes` and updating `size_bytes` on disk and in the handle after data sectors are flushed. Writes exceeding `sector_count * 512` fail in v1 (extent extension/relocation may be added in a future revision).

### 10.3 Error Codes

All library functions return a signed 32-bit status in `a0`: `a0 >= 0` signals success (either `ERR_OK = 0`, an entry index, or a byte count), and `a0 < 0` signals an error.

`OAFLAT` reuses the resident BIOS error codes (`include/abi/bios_abi.h`) directly for device and argument errors, and places filesystem-specific errors starting at `-16` (leaving `-7..-15` reserved for future BIOS error codes):

| Constant | Value | Meaning |
| :--- | :---: | :--- |
| `ERR_OK` | `0` | Success (from `bios_abi.h`). |
| `ERR_INVALID_ARG` | `-2` | Invalid pointer/alignment, slot index `>= 512`, malformed filename/label, reserved flag bits set, `sector_count > 0x007F_FFFF`, or `len > 0x7FFF_FFFF` (from `bios_abi.h`). |
| `ERR_IO` | `-5` | Underlying `BIOS_SD_READ` / `BIOS_SD_WRITE` failure (from `bios_abi.h`). |
| `ERR_NO_DEVICE` | `-6` | No SD card seated or card not initialized; caller must run `BIOS_SD_INIT` (from `bios_abi.h`). |
| `OAFLAT_ERR_NOT_OAFLAT` | `-16` | Superblock at `LBA 2048` failed magic, version, capacity, or `boot_entry` validation. |
| `OAFLAT_ERR_NOT_FOUND` | `-17` | No active directory entry matches the requested filename, slot index, or iteration scan. |
| `OAFLAT_ERR_EXISTS` | `-18` | An active entry with the requested filename already exists, or the target directory slot is already occupied. |
| `OAFLAT_ERR_DIR_FULL` | `-19` | All `512` directory entries are in use. |
| `OAFLAT_ERR_NO_SPACE` | `-20` | No single contiguous free extent of `sector_count` sectors is available in the data area. |
| `OAFLAT_ERR_CAPACITY` | `-21` | Write or truncate target exceeds the file's allocated `sector_count * 512` capacity. |
| `OAFLAT_ERR_READONLY` | `-22` | Attempted write, truncate, or delete on a file with `OAFLAT_FLAG_READONLY` set. |
| `OAFLAT_ERR_CORRUPT` | `-23` | On-disk directory entry violates structural invariants (out-of-bounds extent or `size_bytes > sector_count * 512`). |

### 10.4 Calling Convention & Encapsulation

* **ABI:** Standard RISC-V `ILP32` (`a0`–`a6` inputs, `a0` primary return / status, secondary outputs in `a1`–`a4` where noted; `s0`–`s11`, `sp`, `gp`, `tp` preserved; `sp` 16-byte aligned).
* **Opaque Contexts:** Callers should treat `oaflat_disk` and `oaflat_file` as opaque blobs (allocating `OAFLAT_DISK_SIZE = 528` B and `OAFLAT_FILE_SIZE = 24` B, 4-byte aligned) and use the accessor functions below rather than reading or mutating fields directly.
* **Stack Headroom:** Most functions use a small stack frame (`<= 128` B). Functions that scan and sort active extents (`oaflat_disk_stat_space`, `oaflat_file_create`, `oaflat_file_create_at`) temporarily allocate `4,096` bytes on the caller's stack for up to `512` `(start_lba, end_lba)` pairs (~`4.5 KB` total stack headroom required).

### 10.5 Core Library Functions

#### Volume & Disk Operations

| Function | Inputs (`a0`–`a2`) | Outputs (`a0`–`a4`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oaflat_disk_open`** | `a0 = disk` | `a0 = ERR_OK` or `< 0` | Reads and validates `LBA 2048` against `BIOS_SD_CAPACITY`; initializes `disk` (`cached_lba = OAFLAT_NO_CACHED_LBA`). Errors: `ERR_NO_DEVICE`, `ERR_IO`, `ERR_INVALID_ARG`, `OAFLAT_ERR_NOT_OAFLAT`. |
| **`oaflat_disk_format`** | `a0 = disk`<br>`a1 = total_sectors` (`0` = card capacity)<br>`a2 = label_cstr` (`0` = empty) | `a0 = ERR_OK` or `< 0` | Writes a fresh v1 superblock (`LBA 2048`, `boot_entry = OAFLAT_NO_BOOT_ENTRY`), zeroes all 64 directory sectors (`LBA 2049..2112`), and initializes `disk` as open. Errors: `ERR_NO_DEVICE`, `ERR_IO`, `ERR_INVALID_ARG`. |
| **`oaflat_disk_get_info`** | `a0 = disk`<br>`a1 = label_buf` (32 B, or `0` to skip) | `a0 = ERR_OK` or `< 0`<br>`a1 = total_sectors`<br>`a2 = boot_entry` | Returns volume metadata without exposing `oaflat_disk` internals. If `label_buf == 0`, performs zero disk I/O; otherwise reads `LBA 2048` and copies the 32-byte NUL-terminated `volume_label`. |
| **`oaflat_disk_set_boot_entry`** | `a0 = disk`<br>`a1 = entry_index` (`0..511` or `OAFLAT_NO_BOOT_ENTRY`) | `a0 = ERR_OK` or `< 0` | If `entry_index < 512`, verifies the slot is active (`OAFLAT_ERR_NOT_FOUND` if unused). Updates `boot_entry` in `LBA 2048` and in `disk`. |
| **`oaflat_disk_set_label`** | `a0 = disk`<br>`a1 = label_cstr` (`0` = clear) | `a0 = ERR_OK` or `< 0` | Validates `label_cstr` (0–31 printable ASCII chars) and updates `volume_label` in `LBA 2048` (zero-padded). |
| **`oaflat_disk_stat_space`** | `a0 = disk` | `a0 = ERR_OK` or `< 0`<br>`a1 = free_sectors`<br>`a2 = largest_free_extent`<br>`a3 = used_sectors`<br>`a4 = active_file_count` | Scans all 512 directory entries (using 4 KB stack workspace) and reports total free data sectors, largest single contiguous free gap, used data sectors, and active file count (`0..512`). |

#### File Lifecycle & Directory Ordering

| Function | Inputs (`a0`–`a6`) | Outputs (`a0`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oaflat_file_create`** | `a0 = disk`<br>`a1 = file`<br>`a2 = name_cstr`<br>`a3 = sector_count`<br>`a4 = flags` (`EXEC`/`READONLY`)<br>`a5 = file_type` (FourCC) | `a0 = ERR_OK` or `< 0` | Validates `name_cstr`, `flags` (rejects reserved bits; forces `OAFLAT_FLAG_USED`), and `sector_count <= 0x007F_FFFF`. Scans directory for name uniqueness (`OAFLAT_ERR_EXISTS`), first free slot (`OAFLAT_ERR_DIR_FULL`), and a contiguous free extent of `sector_count` sectors (`OAFLAT_ERR_NO_SPACE`, using 4 KB stack workspace). Writes entry (`size_bytes = 0`) and populates `file`. |
| **`oaflat_file_create_at`** | `a0 = disk`<br>`a1 = file`<br>`a2 = entry_index` (`0..511`)<br>`a3 = name_cstr`<br>`a4 = sector_count`<br>`a5 = flags` (`EXEC`/`READONLY`)<br>`a6 = file_type` (FourCC) | `a0 = ERR_OK` or `< 0` | Same as `oaflat_file_create`, but places the new file in the caller-specified `entry_index` (`0..511`). Fails with `OAFLAT_ERR_EXISTS` if `entry_index` is already occupied or `name_cstr` already exists. |
| **`oaflat_file_open_by_name`** | `a0 = disk`<br>`a1 = file`<br>`a2 = name_cstr` | `a0 = ERR_OK` or `< 0` | Searches active entries for exact case-sensitive `name_cstr`, validates entry invariants (`OAFLAT_ERR_CORRUPT`), and populates `file`. Returns `OAFLAT_ERR_NOT_FOUND` if absent. |
| **`oaflat_file_open_by_index`** | `a0 = disk`<br>`a1 = file`<br>`a2 = entry_index` (`0..511`) | `a0 = ERR_OK` or `< 0` | Reads directory slot `entry_index` (reusing `disk->sector_buf` across slots in the same sector), checks `OAFLAT_FLAG_USED`, validates invariants (`OAFLAT_ERR_CORRUPT`), and populates `file`. Returns `OAFLAT_ERR_NOT_FOUND` for valid but unused slots—allowing callers to iterate `0..511` to discover either active or free slots. |
| **`oaflat_file_delete`** | `a0 = file` | `a0 = ERR_OK` or `< 0` | Fails with `OAFLAT_ERR_READONLY` if `OAFLAT_FLAG_READONLY` is set. Zeroes the 64-byte entry on disk and, if `disk->boot_entry == file->entry_index`, resets `boot_entry = OAFLAT_NO_BOOT_ENTRY` in `LBA 2048` and `disk`. Invalidates `file`. |
| **`oaflat_file_rename`** | `a0 = file`<br>`a1 = new_name_cstr` | `a0 = ERR_OK` or `< 0` | Validates `new_name_cstr`, verifies uniqueness across all 512 slots (`OAFLAT_ERR_EXISTS`; renaming to the current name is a no-op), and updates the directory entry on disk. |
| **`oaflat_file_move`** | `a0 = file`<br>`a1 = target_index` (`0..511`) | `a0 = ERR_OK` or `< 0` | Moves the file to an unoccupied `target_index` (`OAFLAT_ERR_EXISTS` if occupied; `target_index == entry_index` is a no-op) in crash-safe order: write target sector → update `boot_entry` if affected → clear old slot last. Updates `file->entry_index`. |
| **`oaflat_file_swap`** | `a0 = file_a`<br>`a1 = file_b` | `a0 = ERR_OK` or `< 0` | Swaps the directory slots of two open files on the same `oaflat_disk` (`ERR_INVALID_ARG` if `file_a->disk != file_b->disk`; same slot is a no-op). Updates `boot_entry` if either slot is the boot target, and updates both `entry_index` fields in place. *(Atomic in 1 sector write when both slots share a directory sector; across two sectors, power loss between writes can leave one entry duplicated and the other missing.)* |

#### File Metadata & Attributes

| Function | Inputs (`a0`–`a2`) | Outputs (`a0`–`a4`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oaflat_file_stat`** | `a0 = file` | `a0 = ERR_OK`<br>`a1 = size_bytes`<br>`a2 = sector_count`<br>`a3 = flags`<br>`a4 = entry_index` | Zero-I/O accessor returning the file's cached geometry, flags, and directory index from `file`. |
| **`oaflat_file_get_meta`** | `a0 = file`<br>`a1 = name_buf` (40 B, or `0` to skip) | `a0 = ERR_OK` or `< 0`<br>`a1 = file_type` | Reads the file's directory sector (hitting `disk->sector_buf` when cached), returns `file_type` in `a1`, and copies the NUL-terminated `name` into `name_buf` if non-null. |
| **`oaflat_file_set_attr`** | `a0 = file`<br>`a1 = flags` (`EXEC`/`READONLY`)<br>`a2 = file_type` (FourCC) | `a0 = ERR_OK` or `< 0` | Updates advisory `flags` (rejects reserved bits; preserves `OAFLAT_FLAG_USED`) and `file_type` in the directory sector and updates `file->flags`. Permitted even when `OAFLAT_FLAG_READONLY` is set (so write-protection can be cleared). |

#### File Data I/O

| Function | Inputs (`a0`–`a3`) | Outputs (`a0`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oaflat_file_read`** | `a0 = file`<br>`a1 = offset`<br>`a2 = dst_ptr`<br>`a3 = len` | `a0 = bytes_read` (`>= 0`) or `< 0` | Reads up to `len` bytes (`len <= 0x7FFF_FFFF`) starting at `offset` into `dst_ptr`, clamped at `file->size_bytes` (returns `0` if `offset >= size_bytes`). Uses `disk->sector_buf` for partial sectors. |
| **`oaflat_file_write`** | `a0 = file`<br>`a1 = offset`<br>`a2 = src_ptr`<br>`a3 = len` | `a0 = bytes_written` (`== len`) or `< 0` | Fails with `OAFLAT_ERR_READONLY` if read-only, or `OAFLAT_ERR_CAPACITY` if `offset + len` overflows `uint32_t` or exceeds `sector_count * 512`. Zero-fills `[size_bytes, offset)` if `offset > size_bytes`, writes `[offset, offset + len)` synchronously (write-through), and if `offset + len > size_bytes`, updates `size_bytes` on disk **last** and in `file`. |
| **`oaflat_file_truncate`** | `a0 = file`<br>`a1 = new_size` | `a0 = ERR_OK` or `< 0` | Fails with `OAFLAT_ERR_READONLY` if read-only, or `OAFLAT_ERR_CAPACITY` if `new_size > sector_count * 512`. If `new_size > size_bytes`, zero-fills `[size_bytes, new_size)` first. Updates `size_bytes` on disk and in `file`. |

---

## 11. Implementation Roadmap

`OAFLAT` is initially provided as a **reusable linkable RISC-V library** (rather than resident OS `ecall`s) so that `OasisDOS`, standalone `"OA32"` tools, and future `"OADX"` programs can all share the exact same implementation without requiring a resident OS.

### Spec, Headers & Build Scaffolding
- [x] Define the RISC-V `ILP32` library function API, context structures, error codes, and calling conventions (§10):
  - [x] Disk operations (`oaflat_disk_open`, `oaflat_disk_format`, `oaflat_disk_get_info`, `oaflat_disk_set_boot_entry`, `oaflat_disk_set_label`, `oaflat_disk_stat_space`)
  - [x] File lifecycle & ordering (`oaflat_file_create`, `oaflat_file_create_at`, `oaflat_file_open_by_name`, `oaflat_file_open_by_index`, `oaflat_file_delete`, `oaflat_file_rename`, `oaflat_file_move`, `oaflat_file_swap`)
  - [x] File metadata & attributes (`oaflat_file_stat`, `oaflat_file_get_meta`, `oaflat_file_set_attr`)
  - [x] File data I/O (`oaflat_file_read`, `oaflat_file_write`, `oaflat_file_truncate`)
- [x] Define pure-`#define` public (`lib/oaflat/include/oaflat.h`) and private (`lib/oaflat/src/oaflat_internal.h`) headers cleanly separated from `include/abi/`.
- [x] Add the reusable `oasis32_oaflat` CMake static library target (`lib/oaflat/CMakeLists.txt`, wired via `lib/CMakeLists.txt` and root `CMakeLists.txt`) with compiling `.S` stubs (`oaflat_disk.S`, `oaflat_file.S`, `oaflat_io.S`).

### Library Implementation (`lib/oaflat/src/`)
- [ ] Design and implement shared internal helpers (1-sector write-through cache read/flush/invalidate, ASCII filename/label validation, directory-entry load/invariant-check/store, and 4 KB stack-based active-extent scan & sort).
- [ ] Implement disk operations in `lib/oaflat/src/oaflat_disk.S` (`open`, `format`, `get_info`, `set_boot_entry`, `set_label`, `stat_space`).
- [ ] Implement file lifecycle, ordering, and metadata operations in `lib/oaflat/src/oaflat_file.S` (`create`, `create_at`, `open_by_name`, `open_by_index`, `delete`, `rename`, `move`, `swap`, `stat`, `get_meta`, `set_attr`).
- [ ] Implement byte-range file data I/O in `lib/oaflat/src/oaflat_io.S` (`read`, `write` with zero-fill growth up to `sector_count * 512`, `truncate`).

### Verification, Consumers & Future Extensions
- [ ] Add a dedicated `disks/oaflat_test` test disk to exercise format, create/create_at, open/iterate, read, overwrite, zero-fill grow, truncate, rename, move/swap, delete, `boot_entry` sync, and free-space reuse on real SD hardware. On startup it says "WARNING: insert a disk that can be completely formatted as part of this test" or similar.
- [ ] Build `disks/oasis32_dos` on top of `oasis32_oaflat`.
- [ ] *(Future v2)* Add caller-supplied 4 KB work-buffer variants for extent-scanning calls, `oaflat_file_resize` (adjacent-gap extension / copy-on-write relocation), and `oaflat_disk_compact`.
