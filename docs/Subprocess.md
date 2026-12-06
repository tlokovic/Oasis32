# Oasis32 DOS — Scripting, Chaining & Subprocess Options

**Design Space for Multi-Step Execution in a Single-Residency Operating System**

`Oasis32 DOS` is single-tasking and single-residency: only one `"OAEX"` executable occupies the **392 KB Transient Program Area (TPA)** (`0x2001_0000`–`0x2007_1FFF`) at a time, while `Oasis32 DOS` itself lives in a tight **64 KB** resident window (`0x2000_0000`–`0x2000_FFFF`; see `docs/DOS.md`).

Without multi-residency or relocatable executables, one user program cannot simply `fork` or call another user program in place. Yet self-hosted workflows naturally need multi-step execution—for example:
- A compiler (`cc`) emitting assembly text and delegating to the assembler (`asm`), then cleaning up temporary `.s` files.
- Build scripts with arguments, variables, and stop-on-error behavior.
- Invoking build tools from inside an interactive editor.

This document surveys the main architectural options that fit Oasis32's single-residency model without requiring relocation or multitasking.

---

## Option 1: Resident DOS Batch / Script Runner

`Oasis32 DOS` executes script files directly at the top level, dispatching one `"OAEX"` program at a time and regaining control between lines.

### Mechanics
- DOS keeps an open `oafs_file` handle (`12 B`), a reusable 128-byte line buffer, and a small `argv` block (`$1`–`$7`) in resident `.bss`—never loading the whole script into RAM.
- Nesting scripts up to a small fixed depth (e.g., 4 levels) takes under ~1 KB of `.bss`.
- On each line, DOS performs argument substitution, invokes the command through its normal launcher, and aborts on non-zero exit status if configured.

### Trade-Offs
- **Minimal batch scripts (CP/M / early `.BAT` level):** Fits comfortably inside the 64 KB DOS budget (~1–2 KB code + <1 KB `.bss`), especially after reclaiming RAM per `docs/FutureWork.md`.
- **Moderate scripting (variables, conditionals, loops, string ops):** Quickly adds 5–10+ KB of resident code and `.bss`. Every added feature permanently taxes resident DOS RAM (potentially forcing the DOS reservation above 64 KB).
- **Delegation limitation:** A user program cannot invoke a script or another program; the user must remember to run a top-level wrapper script (e.g., `build foo.m`) instead of invoking the compiler directly.

---

## Option 2: Strict Chaining (`DOS_SYS_EXEC` — "Exec and Never Return")

A running `"OAEX"` program hands off execution to another `"OAEX"` program via a DOS syscall, replacing itself in the TPA without returning.

### Mechanics
- Program A calls `DOS_SYS_EXEC(cmd_line)` (analogous to Unix `execve` without `fork`).
- DOS copies `cmd_line` into its resident buffer, tears down Program A, loads Program B into `[OAEX_RAM_BASE, USER_STACK_TOP)` using the existing `"OAEX"` loader, and runs Program B.
- When Program B returns, control goes directly back to `Oasis32 DOS`.

### Trade-Offs
- **Resident DOS cost:** Tiny (~20 lines of glue reusing the existing `"OAEX"` loader).
- **User experience:** Transparent for 2-step pipelines—the user runs `cc foo.m`, and `cc` writes `/tmp/foo.s` and chains directly into `asm /tmp/foo.s -o foo`.
- **Limitation:** Strictly a linear tail-call. Program A cannot run Program B and then perform a third step (such as `rm /tmp/foo.s`) unless Program B itself knows how to clean up after Program A. Does not enable an editor to run a compiler and resume.

---

## Option 3: Command Queue / Continuation File (The CP/M `SUBMIT` Pattern)

Instead of embedding a script interpreter in resident DOS, DOS maintains only a **tiny pending-command queue** (a small RAM buffer or a file such as `/tmp/cmdq.txt` on `OAFS`).

### Mechanics
- Whenever an `"OAEX"` program exits, DOS checks whether the command queue is non-empty:
  - If the program exited with a non-zero status (and stop-on-error is enabled), DOS clears the queue and reports the error.
  - Otherwise, DOS pops the next queued command line and runs it instead of returning to the interactive prompt.
- A DOS syscall (e.g., `DOS_SYS_QUEUE_CMD` or writing the queue file) lets any `"OAEX"` program push one or more follow-up commands before exiting.

### What This Unlocks
- **Multi-step delegation from any program:** `cc foo.m` writes `/tmp/foo.s`, queues `["asm /tmp/foo.s -o foo", "rm /tmp/foo.s"]`, and exits cleanly.
- **Full-featured scripting as an ordinary `"OAEX"` program:** A script interpreter (`/dos/bin/sh` or `/dos/bin/run`) runs in the **full 392 KB TPA** with variables, expressions, conditionals, and loops—at zero resident DOS cost:
  - For straight-line scripts, it evaluates the script and pushes the resolved commands onto the queue.
  - For control flow that depends on child exit codes, it can save its script state to `/tmp` and queue `[<next_cmd>, "sh --resume /tmp/state"]` (reading the previous exit code from DOS).

### Trade-Offs
- **Resident DOS cost:** Tiny (~150 bytes of code + optional small queue buffer).
- **Clean separation:** Keeps resident DOS minimal while allowing arbitrarily rich scripting in user space.
- **Limitation:** Still continuation-based rather than true call/return—an interactive editor would have to save its own state, exit, and queue a re-launch of itself to run a build tool.

---

## Option 4: Compact Swap-to-Disk `DOS_SYS_SYSTEM` (True Subprocess Without Multi-Residency)

DOS temporarily swaps **only the active slices** of the calling `"OAEX"` program to `/tmp/swap` on `OAFS`, runs the child `"OAEX"` in the full 392 KB TPA, and restores the caller on return.

### Mechanics
- The caller invokes `DOS_SYS_SYSTEM(cmd_line, data_end)` (where `data_end` is the top of the caller's live `.text`/`.data`/`.bss`/heap above `OAEX_RAM_BASE`).
- DOS saves the caller's registers and writes only the two live memory slices to a swap file on `OAFS`—ignoring the unused gap in the middle of the 392 KB TPA:
  1. `[OAEX_RAM_BASE, data_end)` (code + live data/heap)
  2. `[sp, USER_STACK_TOP)` (live stack)
- DOS loads and runs the child `"OAEX"` in the full, uncontested 392 KB TPA (no relocation required).
- When the child returns, DOS stashes its exit code, reloads the two slices from the swap file, restores the caller's registers, and returns the child's exit code in `a0`.

### Performance Estimate
At Oasis32's 12.60 MHz SPI0 speed (~700–950 KB/s sequential `OAFS` throughput):
- Saving and restoring a 24 KB parent + 2 KB stack (26 KB total) takes **~35 ms** each way (~70 ms round-trip)—effectively instantaneous for interactive use.
- Even a 128 KB parent swaps out and back in ~0.3 s total.

### Trade-Offs
- **Resident DOS cost:** Small (~500 bytes of code reusing DOS's existing `"OAEX"` loader and `oafs_disk` context).
- **Maximum generality:** True `system()` semantics with full 392 KB TPA for the child and zero relocation complexity:
  - A full recursive script interpreter can be written as a normal `"OAEX"` binary in `/dos/bin`.
  - `cc` can run `asm`, check its exit code, clean up `/tmp/foo.s`, and report a unified status.
  - **The interactive editor can invoke `cc` or `asm` directly** and return straight back to the user's open buffer and cursor position.
- **Complexity / Failure Modes:** Requires managing swap-file naming for nested `SYSTEM` calls (e.g., `/tmp/swap.0`, `/tmp/swap.1`), enforcing a nesting depth cap, and handling disk-full / SD-removal errors cleanly before overwriting the caller's RAM.

---

## Side-by-Side Comparison

| Mechanism | Resident DOS Cost | User Experience | Multi-Step (`cc` → `asm` → `rm`) | Editor Can Run `cc` & Resume |
| :--- | :--- | :--- | :---: | :---: |
| **1. Resident DOS scripts** | Medium–High (grows with features) | Must invoke script rather than tool directly | Yes | No |
| **2. Strict chaining (`EXEC`)** | Tiny (~20 lines) | Transparent (`cc foo.m`) | Only 2 steps (no post-cleanup) | No |
| **3. Command queue (`SUBMIT`)** | Tiny (~150 B code) | Transparent + external `"OAEX"` script runner | Yes | Only via exit & re-launch |
| **4. Swap-to-disk `SYSTEM`** | Small (~500 B code) | Transparent + true subprocesses in full 392 KB TPA | Yes | **Yes** |

---

## Summary & Evolution Path

- Avoid growing resident DOS's 64 KB window for a full scripting language; pushing scripting out to an `"OAEX"` binary keeps DOS small and gives the script engine 392 KB of room.
- **Command Queue (Option 3)** is the lightest-weight path that solves both multi-step tool pipelines (`cc` → `asm` → `rm`) and external scripting.
- **Swap-to-Disk `DOS_SYS_SYSTEM` (Option 4)** is the most general path—unlocking true subprocesses, nested `"OAEX"` script runners, and build-from-editor workflows—at a surprisingly small SD-latency and resident-code cost.
- Options 2/3 and Option 4 are not mutually exclusive: a tiny command queue or `EXEC` can be built first if needed, or `DOS_SYS_SYSTEM` can subsume all of them in a single primitive.
