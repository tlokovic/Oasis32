# Oasis32 Testing Guide (`host/docs/Testing.md`)

Oasis32 tests are organized into **modular, `.cq`-runnable DOS executables** co-located with their subsystems (`o32/` and `ws/`), a **unified bare-metal hardware test boot image** (`o32/hw_test`), and **host-side automated test & self-hosting gates** (`host/`).

---

## 1. Bare-Metal Hardware Test Boot Image (`o32/hw_test`)

`o32/hw_test/main.mw` builds `o32/build/hw_test/hw_test.obt`, merging the bare-metal BIOS/SD test suite, interactive hardware demo, and VRAM stress test into a single bootable image.

### Startup Automated Tests & LBA-0 Safety Gate
1. **Foundational Tier-1 Smoke Tests (pure RAM, zero SD I/O):**
   * `sd_csd`, `strings`, `path`, `oafs_unit`, `dos_util`.
   * Safe to boot over serial `OAXF` even when a live Oasis32 DOS SD card is inserted.
2. **Tier-2 / Tier-3 Destructive SD & DOS Integration Tests (safety-gated):**
   * `oafs_sd_test` (OAFS volume/file/dir/multi-volume/RO stress), `glob_sd_test`, and `dos_tools_test` (doctest `.script` transcripts under `o32/dos/tools/tests/`).
   * Because these format and overwrite `LBA 2048+`, `o32/hw_test/main.mw` embeds `"OASIS_TEST_V1SIG"` at payload `+0x04` (`LBA 0 + 0x24`, immediately after the 32-byte `"OA32"` boot header).
   * After Tier 1 finishes, `hw_test` calls `BIOS_DISK_INIT`, reads `LBA 0`, and verifies both `"OA32"` magic and `"OASIS_TEST_V1SIG"`. If no disk is present (`ERR_NO_DEVICE`) or `LBA 0` does not match, Tier 2/3 are cleanly skipped (`[SKIP]`) without writing any sectors. Unexpected disk I/O errors hard-fail (`[FAIL]`, Red LED).

### Status LEDs & Dual Output (`o32/lib/test_harness/`)
* All test output goes through `test_harness.mw` + `test_sink_bios.mw` to both the 80×60 text console (`BIOS_TEXT_PUTS`) and UART serial (`BIOS_SERIAL_WRITE`).
* **Blue LED:** Automated tests running.
* **Green LED:** Automated tests passed (or Tier 1 passed with Tier 2/3 safely skipped) / interactive menu ready.
* **Red LED:** Halted on assertion failure (`[FAIL] <label> got=0x... exp=0x...`).

### Post-Test Interactive Menu
Once automated tests pass, `hw_test` prints:
```text
Automated tests passed.
1. Re-run automated tests
2. Run interactive hardware demo
3. Run churn vram [PHOTOSENSITIVITY WARNING]
```
* Accepts `1`, `2`, or `3` from either the USB keyboard or UART serial console.
* **Option 2 (`o32/hw_test/hw_demo.mw`):** Exercises serial echo, timer, LEDs, piezo, DVI framebuffer/text/16 sprites, keyboard/mouse logging, and SD hot-plug/rotating sector checks (read/write if LBA 0 matches `"OASIS_TEST_V1SIG"`, read-only otherwise). Pressing `ESC` (keyboard or serial `0x1B`) silences audio, resets video/font/sprites, and returns to the menu.
* **Option 3 (`o32/hw_test/churn_vram.mw`):** Floods all 56 KB of Public VRAM with xorshift32 pseudorandom words to stress-test the Core 1 Video Coprocessor. Pressing `ESC` restores VRAM and the default CP437 font via `BIOS_VIDEO_RESET_FONT` and returns to the menu.

---

## 2. Hierarchical `.cq` Test Suites (Host & Oasis32 DOS)

Every subsystem keeps its pure-logic / conformance tests alongside its source code with a local `test.cq`, rolled up by top-level `o32/test.cq` and `ws/test.cq`.

| Script | Scope | What It Builds & Runs |
|---|---|---|
| `o32/test.cq` | **All `o32/`** | Rolls up `bios`, `lib`, `dos`, and `midway` below |
| `o32/bios/test.cq` | BIOS pure logic | `o32/bios/unit_tests.mw` (`sd_csd`) |
| `o32/lib/test.cq` | System libraries | `o32/lib/unit_tests.mw` (14 suites: `rand`, `strings`, `path`, `font`, `pack`, `draw`, `gapbuf`, `opring`, `tbuf`, `glob`, `oafs_unit`, `stack`, `heap`, `bufio`) |
| `o32/dos/test.cq` | DOS & tools | `o32/dos/unit_tests.mw` (9 suites: `dos_util`, `dos_kernel_util`, `er_parse`, `ed_state`, `ed_view`, `ed_ui`, `uf2_core`, `mkdos_core`, `write_obt_core`) |
| `o32/midway/test.cq` | Native Midway | `o32/midway/mwtest/main.mw` against `o32/midway/tests/*.mwtest` |
| `o32/midway/selfhost.cq` | Native self-hosting | Stage 1 → Stage 2 → Stage 3 self-hosting of `mwa` & `mwc` on Oasis32 DOS |
| `ws/test.cq` | **All `ws/`** | Rolls up `apps/golfpaint` and `itty` below |
| `ws/apps/golfpaint/test.cq` | GolfPaint | `ws/apps/golfpaint/unit_tests.mw` (3 suites: `gfp_format`, `sprite_fb_repulsion`, `ball_physics`) |
| `ws/itty/test.cq` | Native Itty | `itty_unit_comp.oex` (`arith`/`lex`/`compile`), `itty_unit_gc.oex` (`gc`/`imod`), `itty_unit_vm.oex` (`vm`), and `ittytest.oex` against `ws/itty/ittytests/*.ittytest` (317 cases) |
| `ws/itty/test_hw.cq` | Itty hardware | `ittytest.oex` against `ws/itty/ittytests/hw/*.ittytest` (Oasis32 hardware only) |

### Running from Oasis32 DOS
Unpack `o32_src.opack` / `ws_src.opack` (e.g. under `/o32` and `/ws`) and invoke any `.cq` script directly:
```text
/o32/test.cq
/ws/test.cq
/ws/itty/test_hw.cq
/o32/midway/selfhost.cq
```
Or run any individual subsystem script (e.g. `/o32/dos/test.cq`, `/ws/itty/test.cq`).

### Running from the Host
`host/tools/run_cq.py` supports two explicit modes:
- **Host mode (default):** Runs host-compatible commands (`mwc.py`, `mwa.py`, `mkdos.py`, `bin_to_uf2.py`, `pack`, file built-ins) directly against the live host filesystem (used for host builds; rejects `.oex` execution).
- **Emulated mode (`--emu`):** Seeds an upfront in-memory `VirtualOafsDisk` (`/dos/bin/*.oex`, `/dos/lib/*`, and the workspace source tree) and executes the entire `.cq` script inside `DosSim` with zero host filesystem writes:
```powershell
python host/tools/run_cq.py --emu o32/test.cq
python host/tools/run_cq.py --emu ws/test.cq
python host/tools/run_cq.py --emu o32/lib/test.cq
```

---

## 3. Host-Side Automated Gates

### Unified Host Test Runner (`host/tools/run_all_tests.py`)
Runs all 12 host-side build & test layers in sequence (working cleanly from a fresh checkout):
```powershell
python host/tools/run_all_tests.py          # full (size+basic RV32 sim + full self-host & 54 targets)
python host/tools/run_all_tests.py --fast   # --opt size + --only selfhost
python host/tools/run_all_tests.py --list   # list selectable suite names
```
Suites included:
1. `build-o32` / `build-ws` — Incremental host builds of `o32/build.cq` and `ws/build.cq` (ensuring `/dos/bin/*.oex` and `/lib/itty/*.imod` exist from a clean checkout).
2. `tools` — Host Python tool unit tests (`host/tools/test_*.py`, including helpfile audit, 3-layer import discipline, `run_cq`, `oasis_targets`, `mwc`/`mwa` dirty-checking, and `DosSim` parity tests for `bin_to_uf2`, `mkdos`, `pack -e`, and `write_obt`).
3. `midway` / `midway-self` — Python Midway Core/Plus conformance suite (`o32/midway/tests/*.mwtest`, 238 cases) and harness self-test.
4. `midway-mw` — Native Midway component Tier-1 RV32 sim suites (`host/midway/tools/run_mw_tests.py`).
5. `oasis32-mw` — Oasis32 library & app Tier-1 RV32 sim suites (`host/tools/run_mw_tests.py`, 27 suites).
6. `cq-unit-o32` / `cq-unit-ws` — Hierarchical `.cq` execution of `o32/test.cq` and `ws/test.cq` via `run_cq.py --emu` + `DosSim`.
7. `itty-py` — Python Itty reference conformance suite (`ws/itty/ittytests/*.ittytest`, 317 cases).
8. `itty-mw` — Itty Tier-1 RV32 sim suites (`host/itty/tools/run_mw_tests.py`, 6 suites).
9. `self-host` — Native Midway Stage 1→2→3 self-hosting + 54-target build-all gate (`host/midway/tools/run_self_host.py`; `--only selfhost` under `--fast`).

### Steady-State Native Self-Hosting & Full-Repo Build-All Gate (`host/midway/tools/run_self_host.py`)
Also runnable standalone (~70s) to verify native `mwc.oex`/`mwa.oex` in `DosSim` directly:
```powershell
python host/midway/tools/run_self_host.py                      # Stage 1->2->3 + all 54 targets via mwc2/mwa2
python host/midway/tools/run_self_host.py --only selfhost      # Stage 1->2->3 bit-for-bit check only
python host/midway/tools/run_self_host.py --only targets --filter itty  # fast Stage-1 filtered sweep
```
1. Compiles `mwa` & `mwc` through Stage 1 → Stage 2 → Stage 3 and asserts `mwa2 == mwa3` and `mwc2 == mwc3` bit-for-bit.
2. Auto-discovers every `@output` `.mw` target under `o32/` and `ws/` (with automatic `%`-`@incbin` precursor wave ordering), compiles all targets in parallel using steady-state `mwc2`/`mwa2`, validates `.oex`/`.obt` (magic, size, CRC-32), `.imod` (magic, size, fn table), and `.bin` outputs, and reports informational parity against host `build/` artifacts.

---

## 4. Adding a New Subsystem Test

1. Place `<name>_test.mw` alongside its implementation (hardware-free `@at ?` module using `test_harness.mw` assertions, ABI-checked calls, and 16-byte `0xDD` buffer canaries where applicable).
2. Wire it into the enclosing subsystem's `unit_tests.mw` (e.g. `o32/lib/unit_tests.mw`, `o32/dos/unit_tests.mw`, or a new `<subsystem>/unit_tests.mw` + `test.cq` linked from `o32/test.cq` or `ws/test.cq`), and register it in `host/tools/run_mw_tests.py` if it should also run in the standalone Tier-1 RV32 sim gate.
3. For destructive SD or bare-metal BIOS/hardware tests that must run outside DOS, add them to `o32/hw_test/main.mw` behind the `"OASIS_TEST_V1SIG"` LBA-0 safety gate.
