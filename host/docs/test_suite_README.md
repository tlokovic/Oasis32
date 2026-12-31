# `test_suite` — Oasis32 Unified Three-Tier Test Suite

`test_suite` is a standalone boot image (`test_suite.oasis32-boot`) that runs co-located subsystem tests across Oasis32 libraries and components using the shared test harness (`lib/test_harness/`).

---

## 1. Three-Tier Execution Model & Safety Gate

1. **Tier 1 — Pure RAM-Only Unit Tests (always runs first):**
   * `lib/strings/src/strings_test.S` (`test_strings_unit`)
   * `lib/draw/src/draw_test.S` (`test_draw_unit`)
   * `lib/rand/src/rand_test.S` (`test_rand_unit`)
   * `lib/path/src/path_test.S` (`test_path_unit`, hermetic A.1–A.5 only)
   * `lib/font/src/font_test.S` (`test_font_unit`)
   * `lib/pack/src/pack_test.S` (`test_pack_unit`)
   * `lib/dos/src/dos_util_test.S` (`test_dos_util_unit`)
   * `lib/glob/src/glob_test.S` (`test_glob_unit`)
   * `lib/oafs/src/oafs_unit_test.S` (`test_oafs_unit`)
   * `internal/bios/src/sd_csd_test.S` (`test_sd_csd_unit`)
   * `disks/dos/install/page/page_layout_test.S` (`test_page_layout_unit`)
   * `lib/textbuf/src/gapbuf_test.S` (`test_gapbuf_unit`)
   * `lib/textbuf/src/opring_test.S` (`test_opring_unit`)
   * `lib/textbuf/src/tbuf_test.S` (`test_tbuf_unit`)
   * Performs **zero SD I/O** and completes in milliseconds. Safe to boot over serial `OAXF` even when a live Oasis32 DOS SD card is inserted.

2. **Tier 2 — Destructive SD/Hardware Integration Tests (safety-gated):**
   * `lib/oafs/src/oafs_sd_test.S` (`test_oafs_sd`: Phases 1–6, Phase 7 `path` + `oafs` A.6 traversal, and Phase 9 multi-volume / read-only)
   * Because Tiers 2 and 3 format and overwrite `LBA 2048+`, `main.S` embeds a 16-byte ASCII signature (`"OASIS_TEST_V1SIG"`) at a fixed offset inside its first 512 bytes (immediately after the 32-byte `"OA32"` boot header).
   * After Tier 1 finishes, `test_suite` initializes the disk (`BIOS_DISK_INIT`), reads `LBA 0`, and verifies both `"OA32"` magic and the exact embedded signature.
   * If no disk is present (`ERR_NO_DEVICE`) or `LBA 0` does not match `test_suite`, Tiers 2 and 3 are cleanly skipped (`[SKIP]`), a Tier-1-passed summary is printed, the **Green LED** lights, and the runner halts without writing any sectors. Unexpected disk I/O errors during `BIOS_DISK_INIT` or `LBA 0` read hard-fail (`[FAIL]`, Red LED).

3. **Tier 3 — Script-Driven DOS File Tool Integration Tests (safety-gated):**
   * `lib/dos/src/dos_tools_test.S` (`test_dos_tools_tier3`) executing unified doctest-style `.script` transcripts under `lib/dos/tests/` via `.incbin` (`>` lines run commands; following lines are verbatim expected output; blank/`#` lines are skipped between commands).
   * Formats a fresh 256-sector OAFS volume at `LBA 2048` per test case, invokes `dos_tool_*` (`ls`, `rm`, `mkdir`, `rmdir`, `cat`, `touch`, `cp`, `mv`) plus runner-local `cd`/`pwd` through `test_abi_call`, captures one command's output at a time into a 4 KB canary-guarded RAM buffer, and verifies line-by-line immediately after each command.

---

## 2. Harness & Reporting (`lib/test_harness/`)

* **Swappable Output Sink:** All test output, LEDs, and failure termination go through `oasis32_test_harness` (`lib/test_harness/src/test_harness.S`) backed by `oasis32_test_sink_bios` (`lib/test_harness/src/test_sink_bios.S`).
* **Dual Output:** Every `[PASS]`, `[SKIP]`, and `[FAIL]` line prints to both the 80×60 text console (`BIOS_TEXT_PUTS`) and UART serial (`BIOS_SERIAL_WRITE`).
* **Status LEDs:**
  * **Blue:** Test suite running.
  * **Green:** Passed (all Tier 1 + Tier 2 tests passed, or Tier 1 passed with Tier 2 safely skipped).
  * **Red:** Halted on assertion failure (`[FAIL] <label> got=0x... exp=0x...`).
* **OAFS Error Logging:** `test_oafs_sd` enables `OAFS_LOG_ERROR` so unexpected `OAFS_ERR_CORRUPT`, `OAFS_ERR_NO_SPACE`, or SD I/O errors emit internal diagnostics to serial automatically.

---

## 3. Adding a New Subsystem Test

1. Place `<subsystem>_test.S` alongside its implementation (e.g., `lib/<name>/src/<name>_test.S`). Do **not** add it to the production `add_library(...)` target.
2. `#include "test_harness.h"` for `TEST_ASSERT_EQ`, `TEST_ASSERT_EQ_IMM`, `TEST_ASSERT_NEZ`, `TEST_CALL <fn>` (enforces ILP32 `sp` + `s0`–`s11` preservation), `TEST_ECALL` (additionally enforces `ra` preservation across `ecall`), and `TEST_GUARDED_BUF <name>, <size>` (16-byte `0xDD` pre/post buffer canaries via `test_canary_init`/`test_canary_check`), and call `test_pass` at the end of your exported entry point.
3. Add the `*_test.S` source file to `disks/test_suite/CMakeLists.txt` and invoke its entry point from `disks/test_suite/main.S` in Tier 1 (pure RAM) or Tier 2 (destructive SD/hardware).
