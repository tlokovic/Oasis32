# Oasis32 Path Specification & Library API (`oasis32_path`)

**POSIX-Style Path Conventions, Normalization, Resolution & Component Iteration**

| | |
| :--- | :--- |
| **Library Name** | `oasis32_path` (`lib/path/`) |
| **Public Header** | `lib/path/include/path.h` |
| **Path Separator** | `/` (`0x2F`, forward slash) |
| **Max Path Length** | `255` bytes excluding NUL (`PATH_BUF_SIZE = 256`) |
| **Max Component Length** | `47` bytes excluding NUL (`PATH_COMPONENT_BUF_SIZE = 48`, matching `OAFS_NAME_MAX_LEN`) |
| **Calling Convention** | RISC-V `ILP32` (`RV32IMAC_Zifencei`) |
| **Dependencies** | `oasis32_abi` only (zero SD / `oafs` dependency) |

This document defines the canonical path syntax, normalization and resolution semantics, and RISC-V `ILP32` library API for **Oasis32 path handling** (`lib/path/`), shared by `Oasis32 DOS` (`disks/dos/`) and user programs.

---

## 1. Design Philosophy & Goals

`oasis32_path` is a small, self-contained string library designed to pair cleanly with `OasisFS` (`docs/Filesystem.md`) without coupling path manipulation to disk I/O:

* **Pure String Logic (Zero Disk Coupling):** `OasisFS` (`lib/oafs/`) operates on block chains and single-directory lookups (`oafs_dir_open`, `oafs_dir_create`, `oafs_dir_delete`) and does not store `.` or `..` entries on disk. Keeping path syntax, normalization, and resolution in `lib/path/` allows both `Oasis32 DOS` and future `"OAEX"` programs to manipulate paths without linking `oasis32_oafs`.
* **Zero Heap Allocation & Zero Global State:** All functions operate strictly on caller-supplied buffers with small fixed stack frames (`<= 320` B) and no static `.data` or `.bss` state, making the library completely re-entrant and safe to call from any context.
* **Canonical Single-Pass Traversal:** Normalized absolute paths have no redundant slashes, no `.` or `..` segments, and no trailing slash (except `"/"` itself), enabling single-pass directory traversal via `path_next_component` without allocating intermediate path copies.
* **In-Place Friendly:** `path_normalize` supports aliasing `src == dst` so callers can normalize a path buffer in place.

---

## 2. Document Conventions

* **Strings:** All paths and components are NUL-terminated (`0x00`) ASCII byte strings.
* **Character Ranges:** Printable ASCII means bytes in `0x20..0x7E` inclusive (`' '` through `'~'`).
* **Intervals:** `[A, B)` is half-open (includes `A`, excludes `B`); `A..B` is inclusive of both endpoints.
* **Return Convention:** Functions follow the standard Oasis32 `ILP32` signed-status convention (`a0 >= 0` on success, `a0 < 0` on error), with secondary outputs in `a1` where noted.

---

## 3. Path Syntax & Lexical Rules

Oasis32 uses hierarchical POSIX-style forward-slash paths aligned with `OasisFS` v1 filename rules (`docs/Filesystem.md §6`):

* **Separator:** `/` (`0x2F`) separates path components. Backslash `\` (`0x5C`) is an ordinary printable character, not a path separator.
* **Absolute vs. Relative:**
  * A path is **absolute** if and only if its first byte is `/` (`path[0] == '/'`).
  * Any other non-empty valid path is **relative**.
* **Allowed Characters:** Every byte before the NUL terminator must be printable ASCII (`0x20..0x7E`). Control characters (`0x01..0x1F`, `0x7F`) and high-bit bytes (`0x80..0xFF`) are rejected with `ERR_INVALID_ARG`.
* **Case Sensitivity:** Path components are **case-sensitive** (matching `OasisFS`).
* **Component Length:** Each `/`-delimited component must be at most **`47` bytes** (`PATH_COMPONENT_MAX`, matching `OAFS_NAME_MAX_LEN`). A component longer than `47` bytes is rejected with `PATH_ERR_TOO_LONG`.
* **Redundant & Trailing Slashes:** Consecutive slashes (e.g., `//`, `/a///b`) and trailing slashes (e.g., `/a/b/`, `foo/`) are accepted as valid input and collapsed during normalization.
* **Navigation Tokens (`.` and `..`):**
  * `.` refers to the current directory and is eliminated during normalization (except when a relative path collapses completely to `"."`).
  * `..` refers to the parent directory and pops the preceding component during normalization.
  * `.` and `..` are valid path navigation tokens, **not** legal leaf names for creating or deleting `OasisFS` directory entries (callers must resolve/normalize first; normalized absolute paths never contain `.` or `..`).
* **Invalid Inputs:** `NULL` pointers (`0`) and empty strings (`""`) are always invalid (`ERR_INVALID_ARG`).

---

## 4. Normalization Rules (`path_normalize`)

Normalization transforms any valid path (absolute or relative) into its **unique canonical form**:

### 4.1 Absolute Paths (starts with `/`)
1. Output always begins with `/`.
2. Consecutive `/` characters and `.` components are removed.
3. Each `..` pops the most recently emitted component.
4. **Root Clamping:** `..` when already at `/` is silently ignored (clamped at `/`, matching POSIX behavior — e.g., `/..` → `/`).
5. No trailing `/` is emitted unless the result is the root directory `"/"` itself.

### 4.2 Relative Paths (does not start with `/`)
1. Output never begins with `/`.
2. Consecutive `/` characters and `.` components are removed.
3. Each `..` pops the most recently emitted non-`..` component.
4. **Preserved Leading `..`:** If there is no preceding non-`..` component to pop (stack is empty or contains only `..` entries), `..` is **retained** in the output (e.g., `../foo`, `a/../../b` → `../b`).
5. **Empty Collapse:** If all components cancel out (e.g., `.`, `./.`, `a/..`), the canonical result is `"."`.
6. No trailing `/` is emitted.

### 4.3 Normalization Examples

| Input (`src`) | Type | Canonical Output (`dst`) | Length (`a0`) |
| :--- | :---: | :--- | :---: |
| `"/"` | Absolute | `"/"` | `1` |
| `"///"` | Absolute | `"/"` | `1` |
| `"/."` | Absolute | `"/"` | `1` |
| `"/.."` | Absolute | `"/"` | `1` |
| `"/a/b/../c/./"` | Absolute | `"/a/c"` | `4` |
| `"/a/../../b"` | Absolute | `"/b"` | `2` |
| `"."` | Relative | `"."` | `1` |
| `"./a/.."` | Relative | `"."` | `1` |
| `"a//b/"` | Relative | `"a/b"` | `3` |
| `"../a/b/.."` | Relative | `"../a"` | `4` |
| `"a/../../b"` | Relative | `"../b"` | `4` |
| `""` | Invalid | *(error: `ERR_INVALID_ARG`)* | `-2` |

---

## 5. Resolution Rules (`path_resolve`)

`path_resolve(base_abs, path, dst, dst_size)` resolves a target path `path` (which may be **either relative or absolute**) against an absolute base directory `base_abs` (typically the shell's CWD), writing a **normalized absolute path** into `dst`:

1. Validate `base_abs` and verify it is **absolute** (`base_abs[0] == '/'`); reject otherwise with `ERR_INVALID_ARG`.
2. Validate `path`.
3. **If `path` is absolute:** ignore `base_abs` and normalize `path` directly into `dst`.
4. **If `path` is relative:** logically join `base_abs` + `"/"` + `path` and normalize the combined absolute path into `dst` (clamping `..` at `/` per §4.1).

Because `path_resolve` accepts both absolute and relative `path` inputs, callers such as `cd`, `ls`, `mkdir`, `rmdir`, `rm`, `dl`, `ul`, and program launchers can pass any user-supplied path argument directly to `path_resolve(cwd, arg, dst, PATH_BUF_SIZE)` without pre-branching on `path_is_absolute`.

### Resolution Examples

| `base_abs` | `path` | Resolved Output (`dst`) |
| :--- | :--- | :--- |
| `"/usr/bin"` | `"ls"` | `"/usr/bin/ls"` |
| `"/usr/bin"` | `"../lib/oafs"` | `"/usr/lib/oafs"` |
| `"/usr/bin"` | `"../../../.."` | `"/"` |
| `"/usr/bin"` | `"/etc/config"` | `"/etc/config"` |
| `"/"` | `"."` | `"/"` |
| `"/"` | `"docs/DOS.md"` | `"/docs/DOS.md"` |

---

## 6. Component Iteration & Directory Traversal Pattern

Because `OasisFS` looks up one directory level at a time (`oafs_dir_open`, `oafs_dir_create`, `oafs_dir_delete`), `path_next_component(cursor, name_dst, name_dst_size)` steps through the components of a path without allocating intermediate strings:

* Given a pointer `cursor` into a path string, `path_next_component` skips any leading `/` characters, copies the next `/`-delimited component into `name_dst` (NUL-terminated), and returns:
  * `a0 = next_cursor`: pointer to the remaining path (at the `/` or next component), or **`0` when this was the final component** (or when no component remained, e.g., `"/"`).
  * `a1 = component_len`: length of the copied component (`0` if `cursor` was `"/"` or `""`).
* **Single-Pass `OasisFS` Traversal on a Normalized Absolute Path:**
  1. Resolve the user argument via `path_resolve(cwd, arg, abs_buf, PATH_BUF_SIZE)`.
  2. Open root: `oafs_file_open_root(disk, &dir)`.
  3. If `abs_buf` is `"/"`, `dir` is already the target directory (for `cd`/`ls`; invalid leaf target for `mkdir`/`rm`/`rmdir`).
  4. Otherwise, loop with `cursor = abs_buf`:
     * Call `path_next_component(cursor, name_buf, PATH_COMPONENT_BUF_SIZE)`.
     * **While `next_cursor != 0` (intermediate component):** call `oafs_dir_open(&dir, &next_dir, name_buf)`, verify `OAFS_FLAG_DIR` is set, copy `next_dir` → `dir`, and advance `cursor = next_cursor`.
     * **When `next_cursor == 0` (final component):** `dir` is now open on the **parent directory** and `name_buf` holds the **leaf filename** — ready to pass directly to `oafs_dir_open` (`cd`/`ls`/open file), `oafs_dir_create` (`mkdir`/create file), or `oafs_dir_delete` (`rm`/`rmdir`).

---

## 7. Summary of Constants (`lib/path/include/path.h`)

| Constant | Value | Meaning |
| :--- | :---: | :--- |
| `PATH_SEP` | `0x2F` (`'/'`) | Hierarchical path separator character |
| `PATH_MAX` | `255` | Maximum canonical path length excluding NUL terminator |
| `PATH_BUF_SIZE` | `256` | Recommended caller path buffer size (`PATH_MAX + 1`) |
| `PATH_COMPONENT_MAX` | `47` | Maximum single component length excluding NUL (`OAFS_NAME_MAX_LEN`) |
| `PATH_COMPONENT_BUF_SIZE` | `48` | Recommended caller component buffer size (`PATH_COMPONENT_MAX + 1`) |

---

## 8. RISC-V Library API (`lib/path/`)

`oasis32_path` is provided as a reusable linkable RISC-V static library (`lib/path/`, public header `lib/path/include/path.h`). It links strictly against `oasis32_abi`, has **zero global state** (no `.data` or `.bss`), and uses only small stack frames (`<= 320` B).

### 8.1 Error Codes

All status-returning functions return a signed 32-bit integer in `a0` (`a0 >= 0` on success, `a0 < 0` on error), reusing BIOS error codes (`include/abi/bios_abi.h`) and placing path-specific errors starting at `-16`:

| Constant | Value | Meaning |
| :--- | :---: | :--- |
| `ERR_OK` | `0` | Success (from `bios_abi.h`). |
| `ERR_INVALID_ARG` | `-2` | `NULL` pointer, empty path, non-printable character, non-absolute `base_abs`, or `dst_size == 0` (from `bios_abi.h`). |
| `PATH_ERR_TOO_LONG` | `-16` | A path component exceeds `PATH_COMPONENT_MAX` (`47`) bytes, or the output exceeds `dst_size - 1` (or `PATH_MAX`). |

### 8.2 Calling Convention

* **ABI:** Standard RISC-V `ILP32` (`a0`–`a3` inputs, `a0` primary status/length/cursor, secondary output in `a1` where noted; `s0`–`s11`, `sp`, `gp`, `tp` preserved; `sp` 16-byte aligned).
* **Aliasing:**
  * `path_normalize` explicitly permits `src == dst` (in-place normalization).
  * `path_resolve` requires `dst` to not overlap `base_abs` or `path`.

### 8.3 Library Functions

| Function | Arguments (`a0`–`a3`) | Returns (`a0`–`a1`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`path_is_absolute`** | `a0 = path_cstr` | `a0 = 1` or `0` | Returns `1` if `path_cstr != 0` and `path_cstr[0] == '/'`; otherwise `0`. Does not validate the full string. |
| **`path_validate`** | `a0 = path_cstr` | `a0 = ERR_OK` or `< 0`<br>`a1 = is_absolute` (`0`/`1`, valid on `ERR_OK`) | Validates that `path_cstr` is non-null, non-empty, contains only printable ASCII (`0x20..0x7E`), and has every `/`-delimited component `<= PATH_COMPONENT_MAX` (`47`) bytes. Returns `ERR_INVALID_ARG` or `PATH_ERR_TOO_LONG` on failure. |
| **`path_normalize`** | `a0 = src_cstr`<br>`a1 = dst_buf`<br>`a2 = dst_size` | `a0 = out_len` (`>= 0`) or `< 0` | Validates `src_cstr` and writes its canonical normalized form (§4) into `dst_buf` (NUL-terminated). Supports `src_cstr == dst_buf` in place. Returns `ERR_INVALID_ARG` or `PATH_ERR_TOO_LONG` if the result does not fit in `min(dst_size, PATH_BUF_SIZE)`. |
| **`path_resolve`** | `a0 = base_abs_cstr`<br>`a1 = path_cstr`<br>`a2 = dst_buf`<br>`a3 = dst_size` | `a0 = out_len` (`>= 0`) or `< 0` | Validates `base_abs_cstr` (must be absolute) and `path_cstr` (relative or absolute), resolves `path_cstr` relative to `base_abs_cstr` (§5), and writes the normalized absolute path into `dst_buf` (NUL-terminated). Returns `ERR_INVALID_ARG` or `PATH_ERR_TOO_LONG`. |
| **`path_next_component`** | `a0 = cursor_ptr`<br>`a1 = name_dst`<br>`a2 = name_dst_size` | `a0 = next_cursor` (`> 0`, `0`, or `< 0`)<br>`a1 = comp_len` (`>= 0`) | Skips leading `/` at `cursor_ptr` and copies the next `/`-delimited component into `name_dst` (NUL-terminated). Returns `a0 = next_cursor` pointing to the remainder of the path, or `a0 = 0` when no further components follow (including when `cursor_ptr` is `"/"` or `""`, in which case `a1 = 0` and `name_dst[0] = 0`). Returns `ERR_INVALID_ARG` (null pointers / `name_dst_size == 0`) or `PATH_ERR_TOO_LONG` (component `>= name_dst_size` or `> 47`). |

---

## Appendix A: Planned Test Suite (`disks/oafs_test`)

*(Temporary planning appendix for hardware verification; `oasis32_path` tests are co-located in `disks/oafs_test` to avoid maintaining separate SD test cards.)*

### A.1 `path_is_absolute`
* Returns `1` for `"/"` and `"/a/b"`.
* Returns `0` for `"a"`, `"."`, `".."`, `""`, and `NULL` (`0`).

### A.2 `path_validate`
* **Valid absolute (`ERR_OK`, `a1 = 1`):** `"/"`, `"/a/b"`, `"///a//b/"`, `"/."`, `"/.."`, and a path containing a component of exactly `47` bytes (`PATH_COMPONENT_MAX`).
* **Valid relative (`ERR_OK`, `a1 = 0`):** `"a"`, `"."`, `".."`, `"a/b/c"`, `"../a/."`, and printable boundary characters (`' '` `0x20`, `'~'` `0x7E`, `'\\'` `0x5C`).
* **Invalid arguments (`ERR_INVALID_ARG`):** `NULL` (`0`), `""`, control characters (`0x01`, `0x1F`, `\t`, `\n`, `0x7F`), and high-bit bytes (`0x80`, `0xFF`).
* **Overlong components (`PATH_ERR_TOO_LONG`):** `48`-byte component at root (`"/<48 chars>"`), relative (`"<48 chars>"`), and nested (`"/a/<48 chars>/b"`).

### A.3 `path_normalize`
* **Absolute canonicalization:**
  * `"/"` → `"/"`, `"///"` → `"/"`, `"/."` → `"/"`, `"/.."` → `"/"`.
  * `"/a/b/../c/./"` → `"/a/c"`.
  * `"/a/../../b"` → `"/b"` and `"/a/b/../../.."` → `"/"` (root clamping).
* **Relative canonicalization:**
  * `"."` → `"."`, `"./."` → `"."`, `"a/.."` → `"."`, `"./a/.."` → `"."`.
  * `"a//b/"` → `"a/b"`.
  * `"../a/b/.."` → `"../a"`, `"a/../../b"` → `"../b"`, `"../../a/../b"` → `"../../b"`.
  * `".."` → `".."`, `"../.."` → `"../.."`.
* **Dot-prefixed filenames (must not be misparsed as `.` or `..`):**
  * `"/..."` → `"/..."`, `"/.hidden"` → `"/.hidden"`, `"/..foo"` → `"/..foo"`, `"/a./b.."` → `"/a./b.."`.
* **In-place aliasing (`src == dst`):**
  * `"/a/b/../c/"` → `"/a/c"`, `"a/../../b"` → `"../b"`, `"./."` → `"."`.
* **Buffer & error bounds:**
  * `dst == NULL` or `dst_size == 0` → `ERR_INVALID_ARG`.
  * Exact-fit `dst_size == out_len + 1` succeeds; `dst_size == out_len` returns `PATH_ERR_TOO_LONG`.
  * Normalized output exceeding `PATH_MAX` (`255`) returns `PATH_ERR_TOO_LONG` even when `dst_size > 256`.
  * Invalid `src` propagates `ERR_INVALID_ARG` or `PATH_ERR_TOO_LONG`.

### A.4 `path_resolve`
* **Relative against non-root base:**
  * `("/usr/bin", "ls")` → `"/usr/bin/ls"`.
  * `("/usr/bin", "../lib/oafs")` → `"/usr/lib/oafs"`.
  * `("/usr/bin", "../../../..")` → `"/"`.
  * `("/usr/bin", ".")` → `"/usr/bin"`.
* **Relative against root base:**
  * `("/", ".")` → `"/"`, `("/", "..")` → `"/"`, `("/", "docs/DOS.md")` → `"/docs/DOS.md"`.
* **Unnormalized absolute base:**
  * `("/a//b/./", "../c")` → `"/a/c"`.
* **Absolute target ignores `base_abs`:**
  * `("/usr/bin", "/etc/config")` → `"/etc/config"`.
  * `("/usr/bin", "/a/../b/")` → `"/b"`.
* **Error cases:**
  * Relative `base_abs` (e.g., `"usr/bin"`) → `ERR_INVALID_ARG`.
  * `NULL` or empty `base_abs`, `path`, or `dst`, or `dst_size == 0` → `ERR_INVALID_ARG`.
  * Combined result exceeding `dst_size - 1` or `PATH_MAX` (`255`) → `PATH_ERR_TOO_LONG` (including the case where intermediate unnormalized length exceeds `255` only if it overflows `dst`, vs. a combined path whose normalized result fits within `255`).
  * Overlong component (`48` bytes) in either `base_abs` or `path` → `PATH_ERR_TOO_LONG`.

### A.5 `path_next_component`
* **Multi-component path `"/a/b/c"`:**
  * Step 1: `name = "a"`, `a1 = 1`, `a0 != 0`.
  * Step 2: `name = "b"`, `a1 = 1`, `a0 != 0`.
  * Step 3: `name = "c"`, `a1 = 1`, `a0 == 0` (final component).
* **Single-component path `"/foo"`:** `name = "foo"`, `a1 = 3`, `a0 == 0`.
* **Root `"/"` and empty `""`:** `a0 == 0`, `a1 == 0`, `name_dst[0] == 0`.
* **Redundant & trailing slashes `"//a///b//"`:** Step 1 `"a"` (`a0 != 0`), Step 2 `"b"` (`a0 == 0`).
* **Length & error bounds:**
  * Exact `47`-byte component with `name_dst_size = 48` succeeds; with `name_dst_size = 47` returns `PATH_ERR_TOO_LONG`.
  * `48`-byte component returns `PATH_ERR_TOO_LONG`.
  * `NULL` `cursor` or `name_dst`, or `name_dst_size == 0` → `ERR_INVALID_ARG`.

### A.6 End-to-End `oasis32_path` + `oasis32_oafs` Integration
* Using the single-pass traversal pattern (§6) on a live `OasisFS` volume:
  * Resolve `"/p1/p2/file.txt"` and create nested directories and a file at the final component (`next_cursor == 0`).
  * Resolve a relative path with `..` (e.g., base `"/p1/p2"`, path `"../p2/./file.txt"`), traverse via `path_next_component` + `oafs_dir_open`, and verify file contents.
  * Clean up via `path_resolve` + single-pass traversal + `oafs_dir_delete`.
