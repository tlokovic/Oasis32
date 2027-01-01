#!/usr/bin/env python3
"""Unified host-side test runner for the entire Oasis32 repository.

Runs every host-side automated test layer in sequence and prints a concise
pass/fail summary:
  1. tools          — Host Python tool unit tests (`host/tools/test_*.py`)
  2. midway         — Midway Core/Plus `.mwtest` conformance suite
  3. midway-self    — `mw_test.py --self-test` harness verification
  4. midway-mw      — Midway Oasis32 Tier-1 RV32 sim suites (`host/midway/tools/run_mw_tests.py`)
  5. oasis32-mw     — Oasis32 Tier-1 RV32 sim suites (`host/tools/run_mw_tests.py`)
  6. cq-unit-o32    — Dual-target `.cq` unit-test runner (`o32/test.cq`)
  7. cq-unit-ws     — Dual-target `.cq` unit-test runner (`ws/test.cq`)
  8. itty-py        — Itty Python reference `.ittytest` conformance suite
  9. itty-mw        — Itty Tier-1 RV32 sim suites (`host/itty/tools/run_mw_tests.py`)
 10. self-host      — Native Midway Stage 1->2->3 self-hosting + build-all (`host/midway/tools/run_self_host.py`)

Usage:
  python host/tools/run_all_tests.py                 # run all suites
  python host/tools/run_all_tests.py --fast          # --opt size only + --only selfhost
  python host/tools/run_all_tests.py tools midway    # run selected suites only
  python host/tools/run_all_tests.py --list          # list available suite names
"""

from __future__ import annotations

import argparse
import subprocess
import sys
import time
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class TestStep:
    name: str
    description: str
    argv: tuple[str, ...]
    fast_extra: tuple[str, ...] = ()


def build_steps(repo_root: Path, *, fast: bool) -> list[TestStep]:
    py = sys.executable
    steps = [
        TestStep(
            name="build-o32",
            description="Incremental host build of o32/ artifacts (o32/build.cq)",
            argv=(py, str(repo_root / "host" / "tools" / "run_cq.py"), "-q", str(repo_root / "o32" / "build.cq")),
        ),
        TestStep(
            name="build-ws",
            description="Incremental host build of ws/ artifacts (ws/build.cq)",
            argv=(py, str(repo_root / "host" / "tools" / "run_cq.py"), "-q", str(repo_root / "ws" / "build.cq")),
        ),
        TestStep(
            name="tools",
            description="Host Python tool unit tests (host/tools/test_*.py)",
            argv=(py, "-m", "unittest", "discover", "-b", "-s", str(repo_root / "host" / "tools"), "-p", "test_*.py"),
        ),
        TestStep(
            name="midway",
            description="Midway Core/Plus conformance tests (o32/midway/tests/*.mwtest)",
            argv=(py, str(repo_root / "host" / "midway" / "python" / "mw_test.py")),
        ),
        TestStep(
            name="midway-self",
            description="Midway test runner self-test",
            argv=(py, str(repo_root / "host" / "midway" / "python" / "mw_test.py"), "--self-test"),
        ),
        TestStep(
            name="midway-mw",
            description="Midway Oasis32 Tier-1 RV32 sim suites",
            argv=(py, str(repo_root / "host" / "midway" / "tools" / "run_mw_tests.py")),
            fast_extra=("--opt", "size"),
        ),
        TestStep(
            name="oasis32-mw",
            description="Oasis32 Tier-1 Midway RV32 sim suites",
            argv=(py, str(repo_root / "host" / "tools" / "run_mw_tests.py")),
            fast_extra=("--opt", "size"),
        ),
        TestStep(
            name="cq-unit-o32",
            description="Emulated .cq unit-test runner (o32/test.cq)",
            argv=(py, str(repo_root / "host" / "tools" / "run_cq.py"), "--emu", str(repo_root / "o32" / "test.cq")),
        ),
        TestStep(
            name="cq-unit-ws",
            description="Emulated .cq unit-test runner (ws/test.cq)",
            argv=(py, str(repo_root / "host" / "tools" / "run_cq.py"), "--emu", str(repo_root / "ws" / "test.cq")),
        ),
        TestStep(
            name="itty-py",
            description="Itty Python reference conformance tests (ws/itty/ittytests/*.ittytest)",
            argv=(py, str(repo_root / "host" / "itty" / "python" / "itty_test.py")),
        ),
        TestStep(
            name="itty-mw",
            description="Itty Tier-1 Midway RV32 sim suites",
            argv=(py, str(repo_root / "host" / "itty" / "tools" / "run_mw_tests.py")),
            fast_extra=("--opt", "size"),
        ),
        TestStep(
            name="self-host",
            description="Native Midway Stage 1->2->3 self-hosting & full-repo build-all (DosSim)",
            argv=(py, str(repo_root / "host" / "midway" / "tools" / "run_self_host.py")),
            fast_extra=("--only", "selfhost"),
        ),
    ]
    if fast:
        return [
            TestStep(s.name, s.description, s.argv + s.fast_extra)
            for s in steps
        ]
    return steps


def main(argv: list[str] | None = None) -> int:
    repo_root = Path(__file__).resolve().parents[2]

    parser = argparse.ArgumentParser(
        description="Run all host-side automated tests across Oasis32, midway, and itty."
    )
    parser.add_argument(
        "suites",
        nargs="*",
        help="Optional suite names to run (default: all)",
    )
    parser.add_argument(
        "--fast",
        action="store_true",
        help="Use `--opt size` on RV32 sim suites and `--only selfhost` on self-host",
    )
    parser.add_argument(
        "--list",
        action="store_true",
        help="List available test suite names and exit",
    )
    args = parser.parse_args(argv)

    all_steps = build_steps(repo_root, fast=args.fast)
    if args.list:
        for s in all_steps:
            print(f"{s.name:12s}  {s.description}")
        return 0

    by_name = {s.name: s for s in all_steps}
    if args.suites:
        selected: list[TestStep] = []
        for name in args.suites:
            if name not in by_name:
                sys.stderr.write(
                    f"error: unknown suite '{name}' (available: {', '.join(by_name)})\n"
                )
                return 2
            selected.append(by_name[name])
        needs_o32_bins = any(
            s.name in ("cq-unit-o32", "cq-unit-ws", "self-host") for s in selected
        )
        mwc_oex = repo_root / "o32" / "build" / "midway" / "mwc" / "mwc.oex"
        if needs_o32_bins and "build-o32" not in args.suites and not mwc_oex.is_file():
            selected.insert(0, by_name["build-o32"])
        needs_ws_imods = any(s.name == "cq-unit-ws" for s in selected)
        file_imod = repo_root / "ws" / "build" / "itty" / "bindings" / "file.imod"
        if needs_ws_imods and "build-ws" not in args.suites and not file_imod.is_file():
            insert_idx = 1 if (selected and selected[0].name == "build-o32") else 0
            selected.insert(insert_idx, by_name["build-ws"])
    else:
        selected = all_steps

    results: list[tuple[str, bool, float]] = []
    t_all = time.monotonic()

    for step in selected:
        print(f"\n=== [{step.name}] {step.description} ===", flush=True)
        t0 = time.monotonic()
        proc = subprocess.run(step.argv, cwd=str(repo_root))
        dt = time.monotonic() - t0
        ok = proc.returncode == 0
        results.append((step.name, ok, dt))
        status = "PASS" if ok else f"FAIL (exit {proc.returncode})"
        print(f"--- [{step.name}] {status} ({dt:.1f}s) ---", flush=True)

    total_dt = time.monotonic() - t_all
    passed = sum(1 for _, ok, _ in results if ok)
    print("\n================ HOST TEST SUMMARY ================")
    for name, ok, dt in results:
        tag = "PASS" if ok else "FAIL"
        print(f"  [{tag}] {name:12s} ({dt:5.1f}s)")
    print(f"Total: {passed}/{len(results)} suites passed in {total_dt:.1f}s")
    return 0 if passed == len(results) else 1


if __name__ == "__main__":
    raise SystemExit(main())
