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

## 10. Implementation Roadmap

`OAFLAT` is initially provided as a **reusable linkable RISC-V library** (rather than resident OS `ecall`s) so that `OasisDOS`, standalone `"OA32"` tools, and future `"OADX"` programs can all share the exact same implementation without requiring a resident OS.

### Spec & Public Headers
- [ ] Define pure-`#define` `OAFLAT` layout constants header (superblock/entry offsets, flags, FourCCs, error codes) usable from both `.S` and `.ld.S` files.
- [ ] Define the RISC-V `ILP32` library function API and calling conventions (caller-supplied buffers, register contracts, return codes):
  - [ ] Volume validation (`oaflat_mount` / `oaflat_validate_superblock`) and formatting (`oaflat_format`)
  - [ ] Directory lookup & iteration (`oaflat_find`, `oaflat_read_entry`, `oaflat_write_entry`, `oaflat_list`)
  - [ ] Free-space extent discovery (`oaflat_find_free_extent`)
  - [ ] File operations (`oaflat_read_file`, `oaflat_create_file`, `oaflat_write_file`, `oaflat_delete_file`, `oaflat_rename_file`)
  - [ ] Optional volume compaction (`oaflat_compact`)

### Reusable RISC-V Library & Build Integration
- [ ] Implement the `OAFLAT` RISC-V assembly library targeting `RV32IMAC_Zifencei` and the Oasis32 BIOS SD ABI (`BIOS_SD_*`).
- [ ] Add a reusable CMake library target (e.g., `oasis32_oaflat`) and include path so any target under `disks/` can link against `OAFLAT` cleanly.
- [ ] Keep `OAFLAT` headers cleanly separated from the BIOS ROM contract (`include/abi/`).

### Verification & First Consumers
- [ ] Update `disks/hardware_demo` (or add a dedicated `OAFLAT` test disk) to exercise format, create, read, overwrite, grow, delete, and free-space reuse on real SD hardware.
- [ ] Build `disks/oasis32_dos` on top of the `OAFLAT` library.
