# `oafs_test` — OasisFS (`OAFS`) Hardware Integration Test Suite

`oafs_test` is a standalone bootable `"OA32"` disk image (`oafs_test.oa32`) that exercises the `oasis32_oafs` filesystem library (`lib/oafs/`) end-to-end on real Oasis32 SD hardware.

It is designed around **black-box testing** of the public `OasisFS` API (`lib/oafs/include/oafs.h` + `include/abi/*`), without depending on `oafs_internal.h` or internal on-disk structures except for two targeted raw-sector checks (`LBA 0` self-boot verification and zeroing `LBA 2048` to test unformatted-media detection).

---

## 1. Self-Boot Safety Gate & Startup Flow

Because `oafs_test` formats and overwrites `LBA 2048+`, it **refuses to run unless it is itself the bootable `"OA32"` image installed at `LBA 0`**:

1. `oafs_test` embeds a unique 16-byte ASCII signature at a fixed offset inside its first 512 bytes (immediately after the `"OA32"` boot header).
2. On boot, `oafs_test`:
   * Initializes the SD card (`BIOS_SD_INIT`).
   * Reads `LBA 0` into a scratch buffer (`BIOS_SD_READ`).
   * Verifies `LBA 0` begins with `"OA32"` and contains the exact embedded `oafs_test` signature.
3. If the signature does not match (for example, if launched as a file from an existing OS volume or if the card was swapped), `oafs_test` prints a safety error, lights the Red LED, and halts without touching `LBA 2048+`.
4. Once verified, the test suite **runs automatically** with no keypress gate.

---

## 2. Harness, Reporting & Diagnostics

* **Dual Output:** Every phase and assertion prints concise `[PASS]` / `[FAIL]` lines to both the 80×60 text console (`BIOS_TEXT_PUTS`) and the 115200 8N1 serial console (`BIOS_SERIAL_WRITE`), so results are visible on screen and capturable on the host.
* **Status LEDs:**
  * **Blue:** Test suite running.
  * **Green:** All phases passed.
  * **Red:** Halted on safety-gate failure or test assertion failure.
* **Serial Debug Logging:** Calls `oafs_set_log_level(OAFS_LOG_ERROR)` at startup so passing runs remain clean while any unexpected `OAFS_ERR_CORRUPT`, `OAFS_ERR_NO_SPACE`, or SD I/O failure automatically prints internal diagnostics to serial.
* **Fail-Fast Assertions:** On the first failed check, the harness prints the phase name, check ID, expected value, and actual return registers (`a0`/`a1`), sets the Red LED, and halts.

---

## 3. Detailed Test Plan

### Phase 1 — Volume Lifecycle (`oafs_disk_*`, Full Card Capacity)
1. **Unformatted Media Detection:**
   * Zero `LBA 2048` (and `LBA 2049`) via raw `BIOS_SD_WRITE` using a 512-byte zero buffer.
   * Call `oafs_disk_open(disk_a)` → assert `OAFS_ERR_NOT_OAFS`.
2. **Format & Metadata Inspection:**
   * Call `oafs_disk_format(disk_a, 0, "OAFS_TEST_VOL")` (uses full `BIOS_SD_CAPACITY`).
   * Call `oafs_disk_get_info(disk_a, label_buf)` → assert `ERR_OK`, `total_sectors == card_capacity`, `root_dir_lba == 2049`, `free_list_lba == 0`, `first_unchained_lba == 2050`, and `label_buf == "OAFS_TEST_VOL"`.
   * Call `oafs_disk_stat_space(disk_a)` → assert `ERR_OK`, `free_list_blocks == 0`, `unchained_blocks == card_capacity - 2050`, `total_free_blocks == unchained_blocks`.
3. **Persistence Across Fresh Context (`oafs_disk_open`):**
   * Zero a second, separate `oafs_disk` buffer (`disk_b`) and call `oafs_disk_open(disk_b)` → assert `ERR_OK`.
   * Call `oafs_disk_get_info(disk_b, label_buf)` → assert all fields and label match `disk_a`.
4. **Label Updates & Validation (`oafs_disk_set_label`):**
   * Reject invalid labels: control char (`0x01`), non-ASCII (`0x80`), and 32-char string (exceeds 31-char max) → assert `ERR_INVALID_ARG` and confirm previous label is unchanged.
   * Update label to `"RENAMED_VOL"`, re-open into `disk_b`, and verify persistence.
   * Clear label with `NULL` (`0`), verify `get_info` returns an empty string (`""`).

### Phase 2 — File Stream I/O, Exact `496`-Byte Boundaries, `seek` & `truncate`
1. **Empty File Baseline:**
   * Open root (`oafs_file_open_root`), create `"stream.bin"` (`OAFS_TYPE_BIN`) with `out_file`.
   * Assert `oafs_file_tell` → `cursor == 0`.
   * Assert `oafs_file_stat` → `size_bytes == 0`, `block_count == 1`.
   * Assert `oafs_file_read(..., 16)` → `0` (EOF).
2. **Exact `496`-Byte Block Boundary Progression:**
   * Write `495` bytes of deterministic pattern `p(i)` → assert `a0 == 495`, `stat` → `(495, 1 block)`, `tell` → `cursor == 495`.
   * Write `1` more byte (byte index `495`, total `496`) → assert `a0 == 1`, `stat` → `(496, 1 block)` (verifies no speculative empty tail block is allocated).
   * Write `1` more byte (byte index `496`, total `497`) → assert `a0 == 1`, `stat` → `(497, 2 blocks)`.
3. **Multi-Block Write & Odd-Stride Reads:**
   * Continue writing up to `1,500` total bytes (spanning 4 blocks: `496 + 496 + 496 + 12`), verifying `stat` → `(1500, 4 blocks)`.
   * Seek to `0` (`OAFS_SEEK_SET`) and read back the entire `1,500` bytes using mixed chunk sizes (`1`, `17`, `496`, `513`, `473`, plus a trailing read returning `0`), verifying every byte matches `p(i)`.
4. **Mid-File Overwrite Straddling Block Boundary:**
   * Seek to `490` (`OAFS_SEEK_SET`), write `20` bytes of alternate pattern `q(i)` (covering `[490..510)`, straddling the `496` boundary).
   * Verify `stat` is still `(1500, 4 blocks)`.
   * Seek to `480`, read `40` bytes, and verify `[480..490)` = `p`, `[490..510)` = `q`, `[510..520)` = `p`.
5. **Bidirectional `seek` & Soft-Fail Clamping:**
   * `SEEK_SET(496)` → `ERR_OK`, `a1 == 496`.
   * `SEEK_CUR(-1)` → `ERR_OK`, `a1 == 495` (crosses backward across block boundary).
   * `SEEK_END(-10)` → `ERR_OK`, `a1 == 1490`.
   * `SEEK_END(0)` → `ERR_OK`, `a1 == 1500`.
   * Clamping checks:
     * `SEEK_SET(-1)` → `OAFS_ERR_CLAMPED`, `a1 == 0`, `tell` == `0`.
     * `SEEK_CUR(-99999)` → `OAFS_ERR_CLAMPED`, `a1 == 0`, `tell` == `0`.
     * `SEEK_SET(99999)` → `OAFS_ERR_CLAMPED`, `a1 == 1500`, `tell` == `1500`.
     * `SEEK_END(+5)` → `OAFS_ERR_CLAMPED`, `a1 == 1500`, `tell` == `1500`.
6. **`truncate` & Free-List Recycling:**
   * Record `oafs_disk_stat_space` baseline (`free_list_blocks == 0`).
   * Seek to `500` and call `oafs_file_truncate` → assert `ERR_OK`, `stat` → `(500, 2 blocks)`, and `stat_space` shows `free_list_blocks == 2` (2 detached blocks reclaimed).
   * Seek to `0` and call `oafs_file_truncate` → assert `ERR_OK`, `stat` → `(0, 1 block)`, and `stat_space` shows `free_list_blocks == 3`.
   * Write `1,000` bytes (needs 2 additional blocks) and verify `stat_space` shows `free_list_blocks == 1` while `unchained_blocks` did **not** decrease (proving free-list blocks are popped before claiming the unchained frontier).

### Phase 3 — Directory Straddling, Tombstones, `rename` & `set_type`
1. **Multi-Block Directory & Boundary-Straddling Entries:**
   * Create `10` files (`f0`..`f9`, totaling `10 × 64 = 640 B > 496 B` alongside `"stream.bin"`), forcing entry #7 to straddle the `496`-byte block boundary and later entries into block 2.
   * Include one max-length 47-character filename (`"a...a"` × 47).
   * Write a unique 4-byte tag into each file.
2. **Forward Iteration & In-Loop `oafs_file_open_lba`:**
   * Call `oafs_dir_rewind(root)` and iterate via `oafs_dir_read(root, name_buf)` until `OAFS_ERR_NOT_FOUND`.
   * Verify exact count of active entries, expected `flags` and `file_type`, and open each entry via `oafs_file_open_lba(disk, &child, head_lba)` *inside* the loop to read and verify its unique 4-byte tag.
3. **Name & Duplicate Validation:**
   * Duplicate name (`oafs_dir_create` with existing name) → `OAFS_ERR_EXISTS`.
   * Empty name (`""`), name containing `'/'` (`"a/b"`), control char, and 48-char name → `ERR_INVALID_ARG`.
4. **Tombstone Hiding & Slot Reuse:**
   * Record `oafs_file_stat(root)` (`dir_size_before`).
   * Delete 2 middle entries (including the entry straddling byte `496`).
   * Rewind and iterate with `oafs_dir_read` → verify tombstones are skipped and remaining count drops by 2.
   * Create 2 new files → verify `oafs_file_stat(root)` equals `dir_size_before` (proving tombstone slots were reused instead of appending).
5. **`rename` & `set_type`:**
   * `oafs_dir_rename` onto an existing name → `OAFS_ERR_EXISTS`.
   * `oafs_dir_rename` of a missing name → `OAFS_ERR_NOT_FOUND`.
   * `oafs_dir_rename` to the same name → `ERR_OK` (no-op).
   * `oafs_dir_rename("f0", "f0_renamed")` → `ERR_OK`; verify `"f0"` returns `OAFS_ERR_NOT_FOUND` and `"f0_renamed"` opens with `"f0"`'s original 4-byte tag.
   * `oafs_dir_set_type(root, "f0_renamed", OAFS_TYPE_TEXT)` → `ERR_OK`; verify `oafs_dir_open` reports `file_type == OAFS_TYPE_TEXT`.

### Phase 4 — Subdirectories & `OAFS_ERR_NOT_EMPTY`
1. Create subdirectory `"sub"` (`flags = OAFS_FLAG_DIR`, `file_type = OAFS_TYPE_NONE`) and open it.
2. Verify empty subdirectory: `oafs_dir_read(sub, 0)` → `OAFS_ERR_NOT_FOUND`.
3. Inside `"sub"`, create regular file `"hello.txt"` (write `"hello world"`) and nested subdirectory `"deep"`.
4. Attempt `oafs_dir_delete(root, "sub")` → assert `OAFS_ERR_NOT_EMPTY`.
5. Delete `"deep"` and `"hello.txt"` inside `"sub"`, then delete `"sub"` from `root` → assert `ERR_OK`.
6. Verify via `oafs_disk_stat_space` that all blocks owned by `"sub"`, `"hello.txt"`, and `"deep"` were returned to `free_list_blocks`.

### Phase 5 — Bounded Tiny-Volume `OAFS_ERR_NO_SPACE` & Recovery
1. Re-format the card with `total_sectors = 2055` (only `6` total blocks: `LBA 2049` root dir + `5` allocatable blocks `LBA 2050..2054`).
2. Create 2 files (`a` and `b`, consuming 2 blocks → 3 free) and grow `a` by `3 × 496` bytes (consuming the remaining 3 blocks → `0` free).
3. Assert `oafs_disk_stat_space` → `total_free_blocks == 0`.
4. Attempt to write 1 more byte to `a` → assert `OAFS_ERR_NO_SPACE`.
5. Attempt `oafs_dir_create(root, 0, "c", 0, 0)` → assert `OAFS_ERR_NO_SPACE` (and verify no block leak).
6. Delete `b` (freeing 1 block), assert `stat_space` → `free_list_blocks == 1`, then create `"c"` → assert `ERR_OK` and `total_free_blocks == 0`.

### Phase 6 — Negative Argument Validation Sweep
* `NULL` and unaligned (`+1`) `disk` / `file` pointers on `oafs_disk_*`, `oafs_file_*`, and `oafs_dir_*` → `ERR_INVALID_ARG`.
* Invalid `whence` (`3`) on `oafs_file_seek` → `ERR_INVALID_ARG`.
* Negative `len` (`0x80000000`) and `NULL` buffer with `len > 0` on `oafs_file_read` / `oafs_file_write` → `ERR_INVALID_ARG`.
* Reserved flag bits (`0x04`) on `oafs_dir_create` → `ERR_INVALID_ARG`.
* Out-of-range log level (`4`) on `oafs_set_log_level` → `ERR_INVALID_ARG`.
