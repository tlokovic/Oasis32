# Oasis32 Future Work & Cleanup Roadmap

This document tracks cross-cutting engineering improvements, testability/decomposition refactorings, code-size optimizations, latent bugs, and upcoming features across the codebase—ordered in recommended execution sequence.

**Guiding priorities:** **Reliability/Testability > Code Size (512 KB RAM total; 64 KB DOS budget) >> Code Reuse.**

**Recommended sequence** (tackle incrementally, with manual verification after each step):
1. **Unified `disks/test_suite` foundation** (Section 1): Evolve `disks/oafs_test` into a single two-tier test disk image with a shared harness (ABI trampoline, buffer canaries, swappable BIOS/DOS output sink).
2. **High-priority changes & latent bugs** (Section 2): Land the `OAFS` half-ring tail pointer + `ls -l`, and fix the 4 latent bugs.
3. **Feature & tooling TODOs** (Section 3): Build out self-hosting utilities (`mv`, `sysinfo`, expanded audio ABI), pulling opportunistically from **Section 5** whenever modifying a subsystem.
4. **Comprehensive help system** (Section 4): Bulk-import `docs/helpfiles/` into `/dos/helpfiles/`, externalize `/dos/bin/help` (console streaming first), then add `page`, `/tmp` + `/bin` dirs, `/tmp/cmdq.txt`, and wire `help` to tail-call delegate to `page`.

---

## 1. Test Harness Architecture & Assembly Safety Net

- [x] **Evolve `disks/oafs_test` into a unified `disks/test_suite` runner with subsystem tests**
  - **Co-located unit tests (linked into `test_suite`, excluded from production targets):** Following the `lib/font/src/font_test.S` pattern, keep each subsystem's `*_test.S` alongside its implementation (`lib/strings/src/strings_test.S`, `lib/path/src/path_test.S`, `lib/font/src/font_test.S`, `lib/oafs/src/oafs_sd_test.S`, and future `disks/dos/`, `internal/bios/` tests) and link them into `disks/test_suite` (replacing `disks/oafs_test/`), which acts as the runner calling each subsystem's test entry point.
  - **Two execution tiers inside `disks/test_suite`:**
    1. **Tier 1 — Pure RAM-only suites (always run first):** `strings_test`, `path_test` (hermetic A.1–A.5 only, zero `oasis32_oafs` dependency), `font_test`, and future pure suites (`oaxf_test`, pure `oafs` validators, pure DOS/BIOS seams). Zero SD I/O, finishes in milliseconds, safe to boot over serial OAXF even when a DOS SD card is inserted.
    2. **Tier 2 — Destructive SD/hardware integration suites (safety-gated):** `oafs_sd_test` (including path A.6 OasisFS traversal integration) runs after Tier 1 *only* if `BIOS_SD_INIT` succeeds and the LBA-0 self-boot safety check (`verify_self_boot_image` with new 16-byte signature `"OASIS_TEST_V1SIG"`) confirms the inserted SD card holds `test_suite`. Otherwise prints `[SKIP]`, prints a Tier-1-passed summary, lights the Green LED, and halts cleanly without writing any sectors.
  - **Swappable output sink (`lib/test_harness/`):** Route all test output and assertions through `lib/test_harness/` (`include/test_harness.h` with `TEST_ASSERT_EQ`/`TEST_ASSERT_EQ_IMM`/`TEST_ASSERT_NEZ`, `src/test_harness.S` as `oasis32_test_harness`) backed by a compile/link-time selectable sink (`src/test_sink_bios.S` as `oasis32_test_sink_bios` for raw BIOS console/serial/LEDs/halt in bootable `disks/test_suite`; future `test_sink_dos.S` for DOS console scrollback when running tests as DOS executables inside DOS).
  - Deduplicate the 4 copy-pasted assertion macro sets (`oafs_test.S`, `path_test.S`, `strings_test.S`, `font_test.S`) into `test_harness.h`, and remove `path_test.S`'s local `ptest_strcpy`/`ptest_strlen` copies (use `lib/strings`).
  - **Initial migration scope:** Migrate the existing suites (`strings`, `path`, `font` in Tier 1; `oafs` + path A.6 in Tier 2) onto `lib/test_harness` and `disks/test_suite`; ABI trampoline, buffer canaries, and new subsystem suites follow in subsequent items.
- [x] **Add an ABI-checking call trampoline to the test harness**
  - All tests currently invoke functions via bare `call <fn>`, and most test functions only use `s0`–`s4` (leaving `s6`–`s11` unguarded).
  - Add `TEST_CALL fn` (`test_abi_call`) and `TEST_ECALL` (`test_abi_ecall`) in `lib/test_harness/src/test_abi_call.S` + `test_harness.h`:
    - Leave `a0`–`a7` completely untouched on entry and return (using `t6` for `fn`, `t0`–`t5` for bookkeeping).
    - Save caller's `ra`, `sp`, and `s0`–`s11` into a 4-frame static save stack in `.bss` (`4 × 56 B = 224 B`, immune to `sp` corruption and safely reentrant up to 4 levels deep with overflow check).
    - Preload `s0`–`s11` with 12 distinct 32-bit sentinels (`0xA5500000`..`0xA55B000B`) and assert all 12 plus `sp` return unchanged; for `TEST_ECALL`, also preload and assert `ra` (`0xA55E000E`) returns unchanged per the BIOS/OS `ecall` contract.
  - Convert library-under-test calls across `strings_test.S`, `path_test.S`, `font_test.S`, and `oafs_sd_test.S` to `TEST_CALL`, and direct BIOS syscalls in `oafs_sd_test.S` to `TEST_ECALL`.
- [x] **Add buffer guard/canary bytes around test output buffers**
  - Output buffers in `oafs_sd_test.S`, `path_test.S`, `strings_test.S`, and `font_test.S` are adjacent `.space` blocks in `.bss` with no pre/post canaries to catch off-by-one or NUL-terminator overwrites.
  - Add `TEST_GUARDED_BUF name, size` (`16 B` pre-canary + `size` payload + `16 B` post-canary, 16-byte aligned, sentinel `0xDD`) in `lib/test_harness/include/test_harness.h`, plus `test_canary_init`, `test_canary_check`, `test_canary_init_table`, and `test_canary_check_table` in `lib/test_harness/src/test_canary.S`.
  - Guard all `.bss` test buffers across `strings_test.S`, `path_test.S`, `font_test.S`, and `oafs_sd_test.S`, including tight runtime sub-buffer canary checks (`size = dst_size`) on exact-fit / `TOO_LONG` boundary tests in `strings_test.S` and `path_test.S`.
- [x] **Close edge-case gaps in existing tests**
  - `strings_test.S`: `str_copy` empty `""` / `dst_size == 1` / truncated prefix content; `str_toupper`/`str_tolower` ASCII boundary chars (`@`, `[`, `` ` ``, `{`, `0x80+`); `str_u32_to_dec` `dst_size == 1`/`2`, powers of 10, `0x7FFFFFFF`/`0x80000000`; `str_tokenize_next` exact-fit `out_size == len + 1`, `out_size == 1`, adjacent `""""`, trailing whitespace.
  - `path_test.S`: exact `PATH_MAX` (255-char) valid path, `dst_size == 1`, `src == NULL` on `path_normalize`, empty `""` and in-place aliasing (`dst == base_abs`, `dst == path`) on `path_resolve`, relative paths without leading `'/'` on `path_next_component`.
  - `oafs_sd_test.S`: `OAFS_ERR_CORRUPT` (corrupted block magic + `bytes_used > 496` via raw `BIOS_SD_WRITE`), `oafs_file_seek` `INT32_MIN`/`INT32_MAX` clamping across `SET`/`CUR`/`END`, exact 31-char `OAFS_LABEL_MAX_LEN`, zero-length read/write on writable file. *(Deferred `ERR_IO`/`ERR_NO_DEVICE` propagation to the Section 5 `lib/oafs` mock block-device seam.)*

---

## 2. High-Priority Changes & Latent Bugs

High-priority foundational changes plus concrete bugs, drift, or overflow hazards spotted during codebase audit:

- [x] **`OAFS` half-ring tail pointer (`head.prev_lba = tail_lba`) for $O(1)$ `stat`, `SEEK_END`, `delete`, and `truncate`**
  - **Breaking On-disk change:** On every file/directory head block (`file_offset == 0`), store `prev_lba = tail_lba` (pointing to itself for a 1-block chain) while keeping `tail.next_lba = 0` as the universal EOF sentinel. Interior blocks (`file_offset > 0`) keep normal `prev_lba` links; every active block now has `data_lba <= prev_lba < first_unchained_lba` (never `0`); backward seek stops at `file_offset == 0` without following `head.prev_lba`. Free-list chains remain plain doubly-linked lists from `free_list_lba`.
  - **Handle change (`lib/oafs`):** Add `head_lba` at `+0x0C` to `oafs_file` (growing `OAFS_FILE_SIZE` from 12 B → 16 B, exact `ILP32` stack alignment) so `oafs_file_stat`, `oafs_file_seek(SEEK_END)`, and `oafs_file_truncate` are $O(1)$ from *any* cursor position without bit-packing `bytes_used`.
  - **Write amortization & error ordering:** When `oafs_file_write` appends one or more blocks, update `head.prev_lba` **once at the end of the write call** (after linking `old_tail.next_lba`), including on partial-append `OAFS_ERR_NO_SPACE`. Pass `(disk, first_lba, tail_lba)` directly to `_oafs_free_chain` so both `oafs_dir_delete` and `oafs_file_truncate` are $O(1)$ with no chain walk.
  - **Payoff:** Unlocks fast `ls -l` in DOS, instant `End` / byte-total stats in `page`, and $O(1)$ file deletion and truncation.
  - **Touchpoints:** `lib/oafs/` (`oafs.h`, `oafs_internal.h`, `oafs_disk.S`, `oafs_file.S`, `oafs_dir.S`, `oafs_internal.S`, `oafs_sd_test.S`), `cmake/pack_boot_bundle.py`, and `docs/helpfiles/oafs-format.txt` / `oafs-api.txt`.
  - **Additional test coverage (`oafs_sd_test.S`):** Raw `head.prev_lba` checks (1-block, 4-block, truncated to 2 and 1), `stat`/`SEEK_END` from head/mid/EOF cursors, backward `SEEK_CUR(-1)` clamping at byte 0 of a multi-block file, partial-append `OAFS_ERR_NO_SPACE` tail consistency, and `OAFS_ERR_CORRUPT` on `prev_lba == 0` or non-tail `head.prev_lba`.
- [x] **`ls -l` long-listing support in `Oasis32 DOS`**
  - CLI syntax: `ls [-l] [path]` (accepting `ls`, `ls -l`, `ls <path>`, `ls -l <path>`; unknown `-*` flags or extra args print `Usage: ls [-l] [path]`).
  - Leverage $O(1)$ `oafs_file_stat` (enabled by the `OAFS` half-ring above) to display per-entry long-format rows: `<type> <10-char right-aligned size>  <name>[/]` (no header/footer; empty dir produces no output).
  - Type column: `d` for directories (with `-` in the size column, no extra SD read), `x` for extensionless regular files (no `'.'` in name) whose first 4 bytes match `DOS_EXE_HEADER_MAGIC` (`"OAEX"`, zero extra SD reads via `oafs_file_open_lba` sector cache hit), `-` for all other regular files.
  - Update `docs/helpfiles/ls.txt` and `docs/helpfiles/commands.txt`.
- [ ] **OAFS directory-entry validation drift (`lib/oafs/src/oafs_dir.S`)**
  - Active directory entry validation is duplicated 4× (`.Ldir_find_entry:90-98`, `oafs_dir_read:199-207`, `oafs_dir_create:442-454`, `oafs_dir_rename:822-827`) and has already drifted: `oafs_dir_create` and `oafs_dir_rename` omit the reserved-flag check (`~(OAFS_FLAG_USED | OAFS_FLAG_DIR)`) that the other two perform. Consolidate into one helper.
- [ ] **SD CSD v1/v2 parser edge cases (`internal/bios/src/sd.S:585-626`)**
  - Unknown `CSD_STRUCTURE >= 2` falls through to `csd_v1` (L589).
  - In `csd_v1`, `READ_BL_LEN + C_SIZE_MULT - 7` (L623–625) can go negative on malformed CSD bytes, causing `sll` to shift by a garbage low-5-bit count.
- [ ] **32-bit unsigned wrap-around hazards in DOS (`disks/dos/launch.S`)**
  - `addi t1, s3, BOOT_HEADER_SIZE` (`launch.S:170`) and `addi t1, s3, DOS_EXE_HEADER_SIZE` (`launch.S:467`) wrap if `payload_size >= 0xFFFFFFE0`.
  - *(Fixed: `dl` block-count calculation now uses overflow-safe `((total_size - 1) / 496) + 1` in `disks/dos/install/dl/dl.S`.)*
- [ ] **OAFS default log level doc/code mismatch (`lib/oafs/`)**
  - `oafs_log.S:11` documents default `OAFS_LOG_NONE (0)`, but `lib/oafs/include/oafs.h:90` sets `OAFS_DEFAULT_LOG_LEVEL` to `OAFS_LOG_ERROR (1)`, so DOS currently emits serial logs on OAFS errors.

---

## 3. Feature & Tooling TODOs

- [x] **`format` should also install `/dos/` (and rename `install` → `reinstall`)**
  - Pre-flight validate the install volume at LBA 128 (`oafs_disk_open` + `sector_count <= DOS_INSTALL_FS_MAX_SECTORS`) *before* calling `oafs_disk_format`, so a missing or invalid install volume aborts cleanly without erasing LBA 65536 (running DOS via `Boot from serial` on a blank card is unsupported under this model).
  - After formatting LBA 65536 and mounting, print `"Filesystem creation complete.\n"`, run the shared `/dos/` installation pass (printing per-entry `"Installing ..."` progress and `"Install complete (N files, M dirs).\n"`), and print `"Format complete.\n"` once installation succeeds.
  - Rename the `install` built-in to `reinstall` to reflect that it is only used to update or repair `/dos/` tools from a freshly written DOS kernel (never to create `/dos/` for the first time).
  - Update `docs/helpfiles/` (`format.txt`, rename `install.txt` → `reinstall.txt`, `commands.txt`, `dos.txt`, `toc.txt`, and any `` `help install` `` references).
- [x] **Aggressively externalize DOS commands**
  - Add a `DOS_CONSOLE_CLEAR` (`0x0112`, in `DOS_BLK_CONSOLE`) syscall: takes no arguments, returns `ERR_OK (0)`, clears the 200-row scrollback ring buffer (`dos_console_init`), and redraws rows 0..56 (`dos_console_render`) when `dos_ui_enabled != 0`.
  - Add a small public-ABI static helper library `oasis32_dos_util` under `lib/dos/` (per-function `.text.<fn>` sections for `--gc-sections`, 0 B resident DOS RAM): path traversal (`dos_util_walk_to_parent`, `dos_util_open_path`), `dos_util_mount_and_resolve`, `dos_util_print_err`, `dos_util_putc`, and `dos_util_print_u32`.
  - Move `cls`, `ls`, `cat`, `df`, `mkdir`, `rmdir`, and `rm` out of resident `disks/dos/cmd.S` into cold DOS executables under `disks/dos/install/` (`/dos/bin/*`), reducing the resident DOS kernel to the 6 minimal built-ins: `format`, `reinstall`, `unformat`, `restart`, `cd`, and `pwd` (eliminating globbing from the kernel permanently). Remember that externalized tools only use syscalls, not internal DOS state.
  - Record before/after resident DOS RAM savings via the build size report (`--gc-sections` will strip `oafs_dir_delete`, `oafs_disk_stat_space`, `oafs_file_stat`, and all externalized handlers/strings from resident DOS).
  - Update `docs/helpfiles/` (`dos-abi.txt`, `commands.txt`, and the 7 externalized command helpfiles from `DOS built-in tool` → `DOS installed tool`).
- [x] **Factor DOS file tools into testable library impl functions + add `/dos/bin/touch`, non-recursive `/dos/bin/cp` & `/dos/bin/mv`**
  - **Library & uniform testable signature (`oasis32_dos_tools` in `lib/dos/`):** Factor the core logic (including `argc`/`argv` flag parsing, path resolution, OAFS operations, and console output) of `ls`, `rm`, `mkdir`, `rmdir`, and `cat` into a new static library `oasis32_dos_tools` under `lib/dos/` (one `.S` file per tool, per-function `.text.<fn>` sections for `--gc-sections`, stack-allocated scratch buffers so `lib/dos` stays 100% stateless). Uniform signature: `dos_tool_<name>(disk, cwd, argc, argv, puts_fn) -> exit_code`. Each `/dos/bin/*` `_start` becomes a thin wrapper calling `dos_util_run_tool(argc, argv, impl_fn)` (opens user volume, queries `DOS_GET_CWD`, invokes `impl_fn` with `dos_util_console_puts`).
  - **Stateless sink-aware `oasis32_dos_util`:** Keep `lib/dos` stateless by splitting `dos_util_print_err` into a pure lookup `dos_util_err_str(err) -> cstr` plus `dos_util_print_err(err, puts_fn)`, making `dos_util_putc` / `dos_util_print_u32` accept `puts_fn`, adding `dos_util_console_puts`, `dos_util_run_tool`, and shared helpers (`dos_util_copy_file`, `dos_util_path_is_same_or_ancestor`). Update existing `oasis32_dos_util` callers (`df.S`).
  - **Add `/dos/bin/touch`, non-recursive `/dos/bin/cp`, and non-recursive `/dos/bin/mv`** (all following the same `dos_tool_*` + thin-wrapper pattern; first-generation tools overwrite existing target files by default without prompting or `-f`, which are deferred):
    - **`touch <path> [content]`:** Strict `argc == 2` or `3`. With 1 arg (`<path>`), creates an empty regular file if absent or leaves an existing regular file untouched (Unix-style). With 2 args (`<path> <content>`), creates or truncates/overwrites the regular file with the exact bytes of `<content>` (no added newline). Rejects existing directories.
    - **`cp <src> <dst>`:** Copies a single regular file, preserving `file_type`. Supports into-directory semantics (`<dst>/<basename(src)>`) when `<dst>` is an existing directory, overwrites an existing target regular file, and rejects self-copy (`src == dst`) and directory sources (recursive `-r` and multi-source support come in the recursive-ops step below).
    - **`mv <src> <dst>`:** Self-move (`src == dst`) is a no-op (exit 0). Supports into-directory semantics when `<src>` is a regular file and `<dst>` is an existing directory. Within the same parent directory, uses `oafs_dir_rename` (supporting both files—overwriting an existing target file—and directories, while guarding against renaming `cwd` or an ancestor of `cwd` and rejecting overwriting an existing target with a directory). Across different parent directories, moves regular files via copy-then-delete (rejecting cross-dir directory moves until cross-dir `head_lba` re-linking / `mv -r` in the next step).
  - **Docs:** Add `docs/helpfiles/touch.txt`, `cp.txt`, and `mv.txt`, and update `commands.txt`.
- [x] **Add `disks/test_suite` Tier 3: DOS File Manipulation (script-driven integration tests)**
  - **Tier 1 prerequisite (`lib/dos/src/dos_util_test.S`):** Pure RAM-only unit tests (`test_dos_util_unit`) covering `dos_util_err_str`, `dos_util_path_basename`, `dos_util_path_is_same_or_ancestor`, and `dos_util_path_same_parent` via `TEST_CALL`.
  - **Safety-gated Tier 3 (`lib/dos/src/dos_tools_test.S`):** Runs after Tier 2 (`test_oafs_sd`), behind the same LBA-0 self-boot safety check (`"OASIS_TEST_V1SIG"`). Each test case formats a fresh 256-sector OAFS volume at `LBA 2048` and resets `cwd` to `"/"`.
  - **Minimal pseudo-command driver:** Executes one or more `(name, script, expected)` test cases stored as plain-text files under `lib/dos/tests/` (`*.script` / `*.expect`), embedded via `.incbin` with CMake `OBJECT_DEPENDS` and `\r` stripping so CRLF never breaks diffs. Splits the script into lines (skipping blank/`#` comment lines) and tokenizes each line with simple whitespace splitting (no `PATH` executable lookup, no double-quote handling).
  - **Dispatched commands:** Directly invokes all 8 impl functions (`ls`, `rm`, `mkdir`, `rmdir`, `cat`, `touch`, `cp`, `mv`) through `TEST_CALL` (enforcing ILP32 ABI register/stack preservation) plus tiny runner-local `cd` (updates a 256-byte `cwd` buffer) and `pwd` helpers.
  - **Golden-transcript verification:** Echoes `> <line>\n` into a `TEST_GUARDED_BUF`-protected RAM capture sink before dispatching; if a command returns non-zero, prints `Exited with non-zero error status <N>\n` (matching DOS) to the same sink and continues running the script. At the end of each script, compares accumulated sink output against the expected transcript (ignoring `\r`); on mismatch, prints the failing 1-based line number plus expected vs. actual line and fails fatally via `test_fail` (fail-fast, no recovery).
  - **Initial coverage:** Plain-text script test cases covering `touch`, `ls`, `ls -l`, `cat`, `mkdir`, `rmdir`, `rm`, non-recursive `cp`, non-recursive `mv`, `cd`/`pwd`, relative paths, and error cases.
- [x] **Side-quest: Add O(1) `oafs_dir_move(src_dir, old_name, dst_dir, new_name)` to `lib/oafs`**
  - Re-links an active directory entry (`head_lba`, `flags`, `file_type`) from `src_dir` to `dst_dir` in O(1) without copying data blocks. Delegates to `oafs_dir_rename` when `src_dir->head_lba == dst_dir->head_lba`.
  - Crash-safe write order: insert into `dst_dir` first (reusing tombstone or appending a block), then tombstone `src_dir`'s slot so `OAFS_ERR_NO_SPACE` leaves `src_dir` untouched.
  - Add Tier 2 tests in `lib/oafs/src/oafs_sd_test.S` and document in `docs/helpfiles/oafs-api.txt`.
- [x] **Recursive file operations & multi-arg support (`rm -r`, recursive `cp`, cross-dir `mv`)**
  - Implement before wildcard globbing so single-path recursion, cross-directory moves, and multi-arg edge cases are isolated and verified first (globbing then layers cleanly on top as an outer expansion loop).
  - First-generation tools overwrite existing target files by default without prompting or requiring `-f` (interactive overwrite prompting and `-f` can be added later). Multi-arg commands are **fail-fast** (stop immediately on the first failing argument and exit 1); for multi-source `cp`/`mv`, `<dst>` must be an existing directory.
  - Extend the testable impl functions for `rm`, `cp`, and `mv`:
    - **`rm [-r] <path ...>`:** `-r` required for recursive directory tree removal (bounded depth 16; rejects `/`, `cwd`, and ancestors of `cwd`) alongside fail-fast multi-arg support.
    - **`cp <src ...> <dst>`:** Implicitly recursive for directories (no `-r` flag; bounded depth 16; rejects copying a directory into its own subtree; into-directory and merge semantics) alongside fail-fast multi-source support.
    - **`mv <src ...> <dst>`:** Implicitly handles files and directories (no `-r` flag) via O(1) `oafs_dir_move` (rejecting moving `/`, `cwd`, ancestors of `cwd`, or moving a directory into its own subtree; into-directory semantics) alongside fail-fast multi-source support.
  - **Testing & Docs:** Add Tier 3 golden-transcript script tests covering recursion, cross-dir directory moves, multi-arg fail-fast, subtree-cycle rejection, overwrite/into-dir/merge semantics, and error cases. Update `docs/helpfiles/` (`rm.txt`, `cp.txt`, `mv.txt`, and `commands.txt`).
- [x] **Switch `dos_tool_*` to a `dos_tool_ops` callback struct + add `yield_fn` cooperative yielding**
  - Replace the raw `puts_fn` argument in `dos_tool_*` (`a4`) with a pointer to a small read-only `dos_tool_ops` struct (defined in `lib/dos/include/dos_tools.h`: initially `{ puts_fn (+0), yield_fn (+4) }`, cleanly extensible for `set_busy_fn` in the next task without expanding register arguments).
  - In production (`dos_util_run_tool`), wire `puts_fn` to `DOS_CONSOLE_PUTS` and `yield_fn` to `DOS_SYS_YIELD` (`0x0100`); in `disks/test_suite` (`dos_tools_test.S`), wire `yield_fn` to a no-op stub.
  - Call `yield_fn` inside expensive loops (`dos_util_copy_file` per chunk, `cp_copy_tree` per entry, `rm_delete_tree` per entry, `ls` per entry, `cat` per chunk) so console scrollback and command-pane type-ahead stay responsive during long file operations.
- [x] **Always-on DOS busy spinner prompt (`| / - \`) while executables run + `DOS_UI_SET_BUSY_PROMPT` syscall**
  - Clean 4-state DOS command-pane model (eliminating the ambiguous "normal `> ` prompt while a program is running" state):
    1. **DOS UI off** (`dos_ui_enabled == 0`): full-screen program takeover.
    2. **Shell idle** (`> `): no executable running; Enter executes commands.
    3. **Program running — response mode** (`<prompt>: `): active while `DOS_RESPONSE_SET_ENABLED(1, ...)` is set; Enter submits input to the program.
    4. **Program running — busy mode** (`<label> <spinner> `): automatic default whenever an executable is running, DOS UI is on, and response mode is off; Enter is disabled while live type-ahead remains buffered.
  - `disks/dos/launch.S` automatically enables busy mode with `<exe_basename>` (from `argv[0]`) before `dos_exe_invoke` and clears it in post-exit cleanup (alongside `dos_set_response_enabled(0, 0)` and `dos_set_gui_enabled(1)`), so every DOS executable gets a live spinner automatically whenever it yields, and response mode temporarily overrides it and reverts cleanly to busy mode when disabled.
  - Add syscall `DOS_UI_SET_BUSY_PROMPT` (`0x0113` in `DOS_BLK_CONSOLE`): `a0 = label_cstr_or_0` -> `a0 = ERR_OK` or `< 0` overrides the busy label (bounded copy in `DOS_RAM`), or reverts to `<exe_basename>` when `NULL`/empty.
  - Advance `<spinner>` through `|`, `/`, `-`, `\` on a time-based cadence (e.g. ~125 ms via `BIOS_TIME_US`) inside `dos_poll_ui` whenever the running program calls `DOS_SYS_YIELD`.
  - Add `set_busy_fn (+8)` to `dos_tool_ops` (production: `DOS_UI_SET_BUSY_PROMPT`; `test_suite`: no-op) for tools that want custom phase labels (e.g. `"copying"`, `"removing"`).
  - Update `docs/helpfiles/dos-abi.txt` and `docs/helpfiles/dos.txt`.
- [x] **Unify Tier 3 `.script`/`.expect` pairs into single interleaved `.script` transcript files**
  - Eliminate separate `.expect` files (`lib/dos/tests/*.expect`) and combine commands + expected output into single `.script` files (doctest style):
    - Lines starting with `> ` (or `>`) invoke the command; lines immediately following a command are the verbatim expected output of that command.
    - **Strict output matching:** While the command's captured output still has lines remaining, match the next `.script` line verbatim (hard-matching blank lines and `#` lines inside output).
    - **Inter-command trivia:** Only *after* a command's output is fully matched (or before the first command) are zero or more blank lines and `#` comment lines skipped until the next `>` command or EOF; any other unexpected line fails immediately with the 1-based `.script` line number, expected line, and actual line.
  - Shrink `t3_cap_buf` from 16 KB to a single-command buffer (e.g. 2–4 KB) since output is verified and reset after each command (and no command echo is needed in the capture buffer).
  - Convert `01_basic`, `02_cp_mv`, `03_errors`, and `04_recursive_multi` to the unified `.script` format and update `disks/test_suite/CMakeLists.txt` and `README.md`.
- [x] **Side-quest: Implement & test `lib/glob` (`oasis32_glob`) multi-segment `*` wildcard library**
  - **Scope (`*`-only, zero `.bss`, depends only on `oasis32_oafs`, `oasis32_path`, `oasis32_strings`):**
    - Pure Tier 1 helpers (`lib/glob/src/glob_match.S`): `glob_has_wildcard(s) -> 0|1` and iterative two-pointer `glob_match(pat, str) -> 0|1`.
    - Bounded-depth OAFS pull iterator (`lib/glob/src/glob_walk.S`): `glob_open(ctx, disk, cwd, raw_pattern) -> ERR_OK|<0` (runs `path_resolve` upfront, enforces `GLOB_MAX_WILDCARDS = 4`) and `glob_next(ctx, out_path, out_size) -> 1|0|<0` (also returning `a1 = flags`, `a2 = file_type`, `a3 = head_lba`).
    - Intermediate wildcard segments match directories only (`OAFS_FLAG_DIR`); leaf segments match files and directories. Each wildcard frame stores `(dir_head_lba, dir_cursor, pat_off, out_len)` (16 B/frame) and re-opens + seeks on resume so caller mutations (`rm`/`mv`) during iteration are 100% safe.
  - **Testing & Docs:** Add Tier 1 `lib/glob/src/glob_test.S` (`test_glob_unit`) and Tier 2 `lib/glob/src/glob_sd_test.S` (`test_glob_sd`, including mutation-during-iteration tests) wired into `disks/test_suite`; add `docs/helpfiles/glob-api.txt` linked from `toc.txt`.
- [x] **Integrate `lib/glob` into `ls`, `rm`, `cp`, `mv` + Tier 3 script tests & docs**
  - **Program-side expansion (0 B resident DOS kernel impact):** Wire `oasis32_glob` into `dos_tool_ls`, `dos_tool_rm`, `dos_tool_cp`, and `dos_tool_mv` (also supporting `ls [-l] <glob>` printing each matched entry directly without descending into matched directories).
  - **Unmatched wildcard error:** When a wildcard argument matches 0 entries, fail immediately with `"No matches found for '<pattern>'\n"` and exit 1 (fail-fast).
  - **Testing & Docs:** Add unified Tier 3 `.script` tests combining multi-segment `*` globs with `-r`, multi-arg, and error cases. Update `docs/helpfiles/` (`ls.txt`, `rm.txt`, `cp.txt`, `mv.txt`, `commands.txt`, `paths.txt`).
- [ ] **`sysinfo` cold DOS executable (on-machine version & memory layout inspector)**
  - Implement `/dos/bin/sysinfo` as a cold executable on disk (0 bytes of resident DOS RAM for formatting/display code).
  - Expose a minimal read-only DOS info struct (~20–24 bytes of raw linker-computed symbols: `__text_end`, `__rodata_end`, `__bss_end`, `DOS_EXE_RAM_BASE`, DOS version—no strings) via a syscall; `sysinfo` queries BIOS version, DOS info/memory layout, and disk capacity and renders the summary.
- [ ] **Design expanded BIOS ABI calls for audio (`BIOS_BLK_AUDIO`, `0x60`–`0x6F`, see `docs/DigitalAudio.md`)**
  - Currently only `BIOS_AUDIO_TONE` (`0x60`, single square-wave piezo frequency) exists. Implement 8-bit PWM-DAC digital PCM playback (one-shot and/or streaming) per `docs/DigitalAudio.md`.

---

## 4. Comprehensive Help System ("Desert Island" On-System Docs)

Goal: Make Oasis32 genuinely self-contained by shipping all user- and programmer-facing reference documentation directly on the machine—with a **single source of truth** (80-column hard-wrapped ASCII `.txt` files) readable identically on Oasis32 and on GitHub.

- [x] **Refactor user-facing `docs/` into 80-column hard-wrapped ASCII `.txt` help topics (`docs/helpfiles/`)**
  - **Scope (what goes on-machine):** Everything someone sitting at the Oasis32 system needs—memory map, BIOS `ecall` ABI, DOS ABI/syscalls, DOS usage & commands, OAFS filesystem, OAXF serial transfer, path rules, font format, library APIs, and per-command helpfiles.
  - **Keep as Markdown (not installed on-machine):** Repo-meta, roadmap, process, host-side tooling, and internal BIOS/hardware docs (`FutureWork.md`, `SelfHosting.md`, `Subprocess.md`, `Building.md`, `internal/docs/*`, plus a Markdown `docs/README.md` index for GitHub navigation).
  - **Format:** Plain ASCII `.txt`, hard-wrapped to 78–80 columns (RFC style) with 80-column-compatible ASCII diagrams and tables so files render cleanly in `page`, `cat`, `git diff`, and GitHub's `.txt` viewer without needing soft-wrap.
  - **Title-line conventions:**
    - Include semantic disambiguation on the title line (e.g., `DOS built-in tool`, `DOS installed tool`, `Serial transfer format`).
    - When the topic name is a command, match its actual command-line casing (e.g., `ls`, not `LS`). Capitalized or all-caps is fine for non-command topics.
    - When the topic name is an acronym or shortened form (`ls`, `df`, `oaxf`, `cp437`), include the expansion in quotes in the parenthetical, e.g., `ls ("list", DOS built-in tool)` or `oaxf ("Oasis Transfer", Serial transfer format)`.
  - **Tone & style:** Matter-of-fact, clear, and concise—no flowery market-speak, hype, or chipper filler prose. Use proper grammar and (mostly) complete sentences rather than abrupt shorthand or cryptic technospeak; just state the facts cleanly.
  - **Cross-reference convention:** Always wrap topic references in backticks as `` `help <topic>` `` (e.g., ``See also `help memmap`.``) so they serve as machine-parseable pseudo-hyperlinks for future click-to-navigate and automated topology/dangling-link checks.
  - **Separation of formats vs. APIs:** Keep on-disk/wire formats separate from RISC-V library APIs (cross-referencing each other), using `-format.txt` / `-api.txt` where helpful.
  - **Batched execution (review each batch before moving on; do not touch `disks/dos/` until doc refactor is complete):**
    - [x] **Batch 1 — Style calibration & starter set:** `toc.txt`, `memmap.txt`, `ls.txt` (establish header/section/table/footer conventions, 80-col wrapping, and tone).
    - [x] **Batch 2 — System architecture, boot, BIOS overview & video:** `arch.txt`, `boot.txt`, `bios.txt` (calling contract, errors, quick-ref card, and index to all 9 BIOS blocks), `video.txt`, `cp437.txt` (from `ProgrammersReference.md` §§1, 3, 4, 5, App. B, App. C).
    - [x] **Batch 3 — BIOS service blocks (one file per `BIOS_BLK_*`):** `bios-sys.txt`, `bios-serial.txt`, `bios-video.txt`, `bios-input.txt` (incl. keycodes/modifiers from App. A), `bios-sd.txt`, `bios-time.txt`, `bios-audio.txt`, `bios-led.txt`, `bios-text.txt` (from `ProgrammersReference.md` §6, App. A).
    - [x] **Batch 4 — DOS overview, ABI & per-command helpfiles:** `dos.txt`, `dos-abi.txt`, `commands.txt`, plus remaining 17 per-command files (`cat`, `cd`, `cls`, `df`, `dl`, `font`, `fontedit`, `format`, `help`, `install`, `mkdir`, `pwd`, `restart`, `rm`, `rmdir`, `ul`, `unformat`) from `DOS.md`, `disks/dos/helpfiles/help.txt`, and `cmd.S`.
    - [x] **Batch 5 — Formats, protocols & shared library APIs:** `oafs-format.txt`, `oafs-api.txt`, `oaxf-protocol.txt`, `oaxf-api.txt`, `paths.txt`, `paths-api.txt`, `font-format.txt` (from `Filesystem.md`, `SerialTransfer.md` §§1–8, `Paths.md`, `FontFormat.md`).
    - [x] **Batch 6 — Host-side Markdown, index updates & automated audit:** Extract host cross-compiling (`ProgrammersReference.md` §7) and host serial tools (`SerialTransfer.md` §9) into `docs/Building.md`; retire superseded `.md` files; update `docs/README.md` and `AGENTS.md`; run an automated check over `docs/helpfiles/*.txt` verifying pure ASCII, <= 80-col line width, zero dangling `` `help <topic>` `` references, and full reachability from `toc.txt` (no orphan files).
    - [x] **Update top-level `README.md`:** Refresh documentation links and overview in root `README.md` to reflect the refactored `docs/helpfiles/` layout and `docs/Building.md`.
- [x] **Bulk-import helpfiles into the DOS install filesystem (`/dos/helpfiles/`)**
  - Add `TEXT_FILES`, `GLOB_FILES`, and `GLOB_TEXT_FILES` (`"<abs_dest_dir>|<host_glob>"`) support to `oasis32_add_install_bundle` in `cmake/oasis32.cmake` using sorted `file(GLOB ... CONFIGURE_DEPENDS)` so Ninja/CMake automatically rebuilds when helpfiles are added, edited, or removed while keeping the generated manifest explicit.
  - Add a `TEXTFILE <dest>|<src>` directive to `cmake/pack_boot_bundle.py` that normalizes `\r\n` → `\n` on pack (keeping `FILE` strictly binary-exact), ensuring installed `.txt` files on OasisFS are always pure LF regardless of host git `core.autocrlf` settings.
  - Update `disks/dos/CMakeLists.txt` to bulk-import `${OASIS32_ROOT}/docs/helpfiles/*.txt` into `/dos/helpfiles` via `GLOB_TEXT_FILES` (and `/dos/assets/banner.txt` via `TEXT_FILES`), and remove the superseded `disks/dos/helpfiles/help.txt`.
- [x] **Externalize `help` out of the DOS kernel into `/dos/bin/help` (cold DOS executable, console-streaming first)**
  - Remove `cmd_help`, `str_help_path`, `str_help_fallback`, and its `tbl_builtins` entry from `disks/dos/cmd.S` (reclaiming resident 64 KB `DOS_RAM`; no need to keep a minimal fallback just to steer users toward `install`).
  - Implement `/dos/bin/help` as a lightweight cold DOS executable packaged in the install filesystem:
    - With no argument: resolve `/dos/helpfiles/toc.txt`.
    - With `<topic>`: validate `<topic>` (reject empty, `.`, `..`, path separators `/`, or length > 43), lowercase it via `str_tolower` for case-insensitive matching, and resolve `/dos/helpfiles/<topic>.txt`; if missing, print a friendly error pointing to `help` and exit non-zero.
    - Initially stream the resolved file directly to the DOS console (`DOS_CONSOLE_PUTS`) and exit cleanly, so the full helpfiles bundle and topic lookup can be tested end-to-end before adding `page` and `/tmp/cmdq.txt`.
  - Update `docs/helpfiles/help.txt` and `docs/helpfiles/commands.txt` to reflect `help` as a `DOS installed tool`.
- [ ] **`page` cold DOS executable text pager utility (`/dos/bin/page`, Unix `less`-style with optional wrapping)**
  - **CLI & pre-flight validation:** `page [--wrap | --wordwrap] <file>` *(note: revisit a shared CLI argument-parsing library across tools)*. Validate that `<file>` exists and is a regular file before disabling the DOS GUI; on error, print a message to the DOS console and exit non-zero.
  - **Wrapping modes:**
    - **Default (truncate):** Lines extend past column 80 with `Left`/`Right` horizontal scrolling.
    - **`--wrap`:** Hard-wrap by character at column 80.
    - **`--wordwrap`:** Wrap on whitespace at column 80.
  - **UI (80×60 text mode, DOS GUI disabled):**
    - **Rows 0–58 (59 rows):** Scrollable file viewport.
    - **Row 59 (reverse-video status bar):** Displays the filename argument verbatim as passed (`argv[1]`, not normalized) and byte position `N of M, Q%`, where `N` is the last visible byte on screen (so page 1 shows the percentage already on screen and EOF reaches `100%`) and `M` is total file size (via `oafs_file_stat` for now).
  - **Controls:** `Up`/`Down` (1 visual row), `Page Up`/`Page Down` (half screen), `Left`/`Right` (horizontal scroll in default mode), `Home`/`End` (top/bottom of file), `Esc` (quit and restore DOS GUI).
  - **Special character glyphs (all defined as configurable constants):** `\t` → `0x1A` (26, right arrow), `\r` → `0x19` (25, down arrow), `\n` → `0x1B` (27, left arrow at line end), other non-printable bytes → `'?'`.
  - **Streaming & backward paging:** Maintain a multi-block sliding RAM window (e.g., 32–64 KB) over `OAFS` so files larger than RAM are supported. When scrolling backward, scan back to the preceding `\n` within the window and wrap forward to determine exact visual-row breaks (falling back to the window boundary for pathologically long lines with no `\n`).
- [ ] **Add empty directories `/tmp` and `/bin` to the install filesystem**
  - Declare `/tmp` and `/bin` in `disks/dos/CMakeLists.txt` (`oasis32_add_install_bundle` `DIRS`) so `install` ensures both standard directories exist on the user volume without touching any existing files inside them.
- [ ] **File-backed command queue (`/tmp/cmdq.txt`) in `Oasis32 DOS` (see `docs/Subprocess.md`)**
  - Standard queue file at `/tmp/cmdq.txt` (one fully resolved DOS command line per `\n`-terminated line; `<= 127` chars per line). Any DOS executable (e.g., a compiler chaining `asm` + `rm`, or a cold script runner) can create or append lines to `/tmp/cmdq.txt` at any time.
  - **Drain semantics:** Whenever a command/program completes (and the user volume is mounted), DOS checks for `/tmp/cmdq.txt`.
    - **On non-zero exit status:** Delete/clear `/tmp/cmdq.txt` and stop draining so a failed step (e.g., compile or assemble error) does not execute downstream commands.
    - **On zero exit status:** Pop the first non-empty line from `/tmp/cmdq.txt` (rewriting/shifting the remaining lines, or deleting `/tmp/cmdq.txt` once empty), echo/dispatch it through the normal DOS command executor, and repeat until the queue is empty.
  - **Safety & edge cases:** Missing or empty `/tmp/cmdq.txt` is a silent no-op; ignore blank/whitespace-only lines; guard against stale `/tmp/cmdq.txt` on fresh boot/mount (only drain after an interactive command executes, or delete/ignore on boot) and allow `Esc`/key abort between queued steps so a runaway queue can be interrupted without hardware reset.
- [ ] **Switch `/dos/bin/help` to tail-call delegate to `page` via `/tmp/cmdq.txt`**
  - Once `page` and `/tmp/cmdq.txt` are in place, update `/dos/bin/help` to enqueue `page /dos/helpfiles/<topic>.txt` in `/tmp/cmdq.txt` instead of streaming to the console so users can scroll freely beyond the console scrollback buffer.
- [ ] *(Future / stretch — not needed initially)* **Interactive topic hyperlinks in `help`**
  - Someday replace tail-call delegation to `page` with a dedicated `help` viewer that lets the user select/click `help <other_topic>` references as hyperlinks, with a "back to previous topic" history key.

---

## 5. Subsystem Decomposition & Testability (Opportunistic)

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
  - Active directory entry validation (copied 4× in `oafs_dir.S`, see Section 2).
  - LBA range check (`data_lba <= lba < first_unchained_lba`, repeated ~8×).
- [ ] **Optional block-device ops seam / mock backend:** Allows fault injection (`OAFS_ERR_CORRUPT`, `ERR_IO`, `ERR_NO_DEVICE`) without wearing or corrupting a physical SD card.
- [ ] **Minor cleanups:** Remove redundant double `_oafs_validate_copy_str` call in `oafs_disk_set_label` (`oafs_disk.S:383-401`); evaluate replacing private `_oafs_streq` (`oafs_internal.S:622-640`) with `lib/strings:str_eq`; drop unnecessary `ra` save/restore on `_oafs_cache_read`/`_flush` when logging is disabled.

### `disks/dos` (Currently ZERO Automated Tests; Tight 64 KB RAM Budget)
- [ ] **Unify & test boot/executable header validation (`launch.S:158-186`, `455-484`)** — single pure leaf validator parameterized by magic, `min_ram_base`, and size rule. Improves safety *and* saves code bytes.
- [ ] **Extract & test `argv` arena + 16-byte `user_sp` layout math (`launch.S:485-510, 554-579`)** — high blast radius (stack alignment & payload overlap).
- [ ] **Export syscall validators as zero-cost internal testable seams (`syscall.S:38-77`)** — `dos_validate_ro_cstr` and `dos_validate_exe_buf` are already pure leaves; unit-test wrap-around, `size == 0`, and `DOS_EXE_RAM_BASE - 1` boundaries.
- [ ] **Unit-test `dos_crc32_update` (`launch.S:44-64`)** — already a pure leaf.
- [ ] **Separate pure state mutations from VRAM rendering in interactive UI components:**
  - `prompt.S`: line-editor insert/backspace/delete + 16-entry circular history, duplicate suppression, draft save/restore, and response-mode state swap.
  - `console.S`: 200-row scrollback ring buffer, pending-wrap (`col == 80`) semantics, and scroll-pinning math.
  - `ui.S:dos_ui_render_sep` (L46–123): pure 80-byte separator line formatter with left-truncation (`"..."`) testable with buffer canaries.
- [ ] **Code-size & duplication cleanups inside DOS:**
  - Replace `prompt.S:dos_streq` (L44–58) and `dos_strcpy_len` (L23–38) with `lib/strings` (`str_eq`, `str_copy`, already linked).
  - [x] Deduplicate `cmd_help`/`cmd_cat` file-to-console streaming (`cmd.S:308-341` & `1437-1473`, saves ~100+ B) — consolidated into `dos_stream_file` alongside `dos_print_banner`.
  - Deduplicate `cmd_format`/`cmd_unformat` `"yes"` confirmation (`cmd.S:1182-1213` & `1302-1333`), `cmd_df` row formatting (3× at `cmd.S:697-734`), and `dos_console_render` row-copy loop (`console.S:219-224` & `251-256`).
  - Remove dead/duplicate `.rodata` strings (`cmd.S:1943` `str_unknown_cmd` is unused; `disk.S:551,553` duplicate `cmd.S:1955-1956`; `ui.S:429` duplicates `disk.S:546`).
  - Lower-priority pure seams: `cmd_format` flag parser (`cmd.S:1098-1131`) and `dos_disk_poll` 5-state transition logic (`disk.S:167-253`).

### `internal/bios` (Currently ZERO Automated Tests)
- [ ] **`input.S` — Extract HID protocol & diff state machines:**
  - Extract pure `hid_feed_byte(state_ptr, byte)` from `input_uart1_irq_handler` (L193–275) so the UART1 ISR becomes a thin FIFO-drain loop.
  - Decouple `hid_process_kbd` (L319–490) from direct `TIMER0_BASE` MMIO pokes (return repeat action for ISR glue to apply) and pass `state_ptr` in `a0`.
  - Pass `a0 = state_ptr` to `hid_process_mouse` (L497–597, already 100% pure) and export as an internal testable seam.
  - Unit-test `input_kbd_keycode_to_ascii` (L923–957, already a pure leaf).
- [ ] **`sd.S` — Extract CSD parser & LBA window math:**
  - Extract pure leaf `sd_parse_csd_sectors(csd16_ptr)` from `sd_init` (L585–626) and fix the CSD v1/v2 edge cases noted in Section 2.
  - Extract and deduplicate LBA window narrowing and read/write bounds + translation (`sd_narrow:922-944`, duplicated in `sd_read:692-715` and `sd_write:773-795`).
- [ ] **`bootloader.S` — Unit-test existing pure leaves & clean up duplication:**
  - Unit-test `boot_validate_header` (L996–1038), `boot_crc32` (L1076–1100), and `boot_memmove` (L1106–1131).
  - Replace 7 inline 8-instruction byte-copy loops with `boot_memmove`.
  - Remove dead unreferenced functions `boot_probe_sd` (L192–236) and `boot_serial_read_buf` (L1185–1230).
  - Consider factoring the shared arbitrary-chunk 32-byte header / sector accumulator between `boot_from_serial` (L498–602) and `boot_write_sd` (L714–937).
- [ ] **`video.S` — Test pure sprite blitter in-place:**
  - `core1_draw_sprite_list` (L757–907) and `core1_rev16_pair_t6` (L915–949) are 100% pure with high clipping/flip/blend edge-case density. Test them in-place via a small trampoline that initializes pinned `s5`/`s11` and fake buffers—**do not** change their calling convention.
- [ ] **Minor BIOS cleanups:**
  - Consolidate identical `main.S:boot_text_puts` (L318–337) and `bootloader.S:boot_dvi_puts` (L1327–1345).
  - Add missing `.type`/`.size` directives to internal helpers in `oaxf_rx.S`.
  - Low priority: `text.S` 80×60 console state machine (`text_putc`, `text_scroll_up`/`down`) could be decoupled from hardcoded buffer addresses if we ever want isolated tests.

---

## 6. Additional Memory Savings (If Needed)

Optional DOS RAM reserves to pull from if 64 KB `DOS_RAM` slack gets tight again (currently **18,228 B / 27.8%** slack above the 4 KB minimum stack).

When working on RAM/code-size changes, be sure to use the build-time size reports (before and after) to give a breakdown of what savings were achieved in which areas.

- [x] **Move `dl` and `ul` out of the DOS kernel into the install filesystem (`/dos/bin/dl`, `/dos/bin/ul`)**
  - `cmd_dl` and `cmd_ul` in `disks/dos/cmd.S` are the only callers of `lib/oaxf` in DOS. Externalizing them as cold DOS executables packaged in the install partition lets `disks/dos` drop its `oasis32_oaxf` link dependency completely—reclaiming `cmd_dl`, `cmd_ul`, `dos_print_oaxf_err`, their `.rodata` strings, `cmd_oaxf_sess` (`.bss`), and the entire linked `lib/oaxf` footprint from resident 64 KB `DOS_RAM`.
  - No bootstrap chicken-and-egg issue: `dl`/`ul` already require a mounted user volume, `install` remains a built-in, and BIOS serial boot/write-SD uses its own independent `oaxf_rx.S`.
- [x] **Move `help` out of the DOS kernel into `/dos/bin/help` (see Section 4)**
  - Reclaims `cmd_help`, `str_help_path`, `str_help_fallback`, and its `tbl_builtins` entry from resident 64 KB `DOS_RAM` as part of the Comprehensive Help System in Section 4.
- [ ] **Disable OAFS debug logging in DOS (~2.2 KB reclaimable)**
  - Kept compiled in for now so toggling `_oafs_log_level` doesn't shift memory layout while `OAFS` changes soak. Once soaked, defining `OAFS_DISABLE_LOGGING` for a non-logging `oasis32_oafs` target reclaims `oafs_log.S` (311 B) + 29 `.rodata.oafs_log.*` strings (734 B) + inline `OAFS_LOG0/1/2` expansions (~1.15–1.2 KB `.text`).
- [ ] **Share transient `.bss` scratch buffers in DOS (~768 B reclaimable)**
  - `launch_io_buf` (512 B) + `launch_path_buf` (256 B) and `cmd_io_buf` (516 B) + `cmd_path_buf` (256 B) are never live simultaneously.
- [ ] **Revisit DOS scrollback buffer size (`dos_sb_buf`)**
  - Total DOS `.bss` is ~23.6 KB (`dos_sb_buf` alone is 16,000 B = 200 × 80 rows).

---

## 7. Intentionally Kept Inline / Out of Scope

Audited and deliberately **not** candidates for extraction (abstraction would hurt code size, timing, or clarity):
- **BIOS linear hardware bringup & thin MMIO drivers:** `boot.S`, `clocks.S`, `timer.S`, `leds.S`, `piezo.S`, `uart0.S`, `sys.S`, `font.S`, `splash.S`, `boot_menu_background.S`, `startup_tune.S`, `sd_spi_*`.
- **Hard real-time / special-ABI paths:** Core 1 scanline hot path (`video.S:core1_video_entry`), trap/IRQ entry glue (`abi_dispatch.S`), DOS VRAM PIC trampoline (`launch.S:dos_tramp_start..end`), and `dos_exe_invoke`.
- **Small specialized formatters & thin glue:** `main.S:boot_text_print_u8_dec`, `abi_dispatch.S:trap_print_hex32` (fault handler must not `ecall`), `disks/dos/main.S`, `syscall.S` dispatch table, `ui.S` key-event router, simple `cmd.S` built-ins (`cls`, `pwd`, `cd`, `mkdir`, `rmdir`, `rm`), and trivial inline bounds checks / leaf copy loops.
