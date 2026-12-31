#!/usr/bin/env python3
"""Layer 2 Host Conformance Gate: run the compiled RV32 `mwtest.oex` binary
inside `tools/dos_sim.py` against all `midway/tests/*.mwtest` suites on a
virtual OAFS user volume.

Usage:
  python midway/oasis32/tools/run_mwtest_conformance.py [--no-build] [-v]
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
O32_ROOT = REPO_ROOT / "o32"
MIDWAY_PY = REPO_ROOT / "host" / "midway" / "python"
TOOLS_DIR = REPO_ROOT / "host" / "tools"
for _p in (str(MIDWAY_PY), str(TOOLS_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from dos_sim import DosSim, VirtualOafsDisk  # noqa: E402
from midway_core import Assembler  # noqa: E402
from midway_plus import PlusCompiler  # noqa: E402
from rv32_sim import SimTrap  # noqa: E402

MWTEST_SRC = O32_ROOT / "midway" / "mwtest" / "main.mw"
MWTEST_OEX = O32_ROOT / "build" / "midway" / "mwtest" / "mwtest.oex"
TESTS_DIR = O32_ROOT / "midway" / "tests"

_SUMMARY_RE = re.compile(
    r"mwtest:\s+(?P<passed>\d+)\s+passed,\s+(?P<failed>\d+)\s+failed,\s+(?P<skipped>\d+)\s+skipped"
)


def build_mwtest_oex() -> bytes:
    """Compile `mwtest.mw` with `--opt size` and return the `.oex` bytes."""
    comp = PlusCompiler(opt_mode="size")
    core_src = comp.compile_to_core(MWTEST_SRC)
    core_path = MWTEST_OEX.parent / "mwtest.core.mw"
    core_path.parent.mkdir(parents=True, exist_ok=True)
    core_path.write_bytes(core_src.encode("cp437"))
    asm = Assembler(out_dir=MWTEST_OEX.parent)
    outs, _ = asm.assemble(core_path)
    data = outs[MWTEST_OEX]
    MWTEST_OEX.write_bytes(data)
    return data


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Run native mwtest.oex over all midway/tests/*.mwtest inside DosSim."
    )
    parser.add_argument("--no-build", action="store_true", help="Reuse existing build/midway/oasis32/mwtest/mwtest.oex")
    parser.add_argument("-v", "--verbose", action="store_true", help="Pass -v to mwtest.oex")
    args = parser.parse_args(argv)

    if args.no_build and MWTEST_OEX.is_file():
        mwtest_bytes = MWTEST_OEX.read_bytes()
    else:
        mwtest_bytes = build_mwtest_oex()

    user_files: dict[str, bytes] = {
        "/lib/midway/mwtest.oex": mwtest_bytes,
    }
    test_files = sorted(TESTS_DIR.glob("*.mwtest"))
    for tf in test_files:
        data = tf.read_bytes().replace(b"\r\n", b"\n")
        user_files[f"/lib/midway/tests/{tf.name}"] = data

    disk = VirtualOafsDisk()
    disk.format_user_volume(files=user_files)
    sim = DosSim(disk, cwd="/")

    cmd = "/lib/midway/mwtest.oex -v" if args.verbose else "/lib/midway/mwtest.oex"
    try:
        res = sim.run_command(cmd, max_steps=150_000_000)
    except SimTrap as exc:
        print(f"[FAIL] SIM TRAP: {exc}")
        return 1

    print(res.stdout, end="" if res.stdout.endswith("\n") else "\n")
    m = _SUMMARY_RE.search(res.stdout)
    if res.exit_code != 0 or not m:
        print(f"[FAIL] mwtest.oex exited {res.exit_code}")
        return 1

    passed = int(m.group("passed"))
    failed = int(m.group("failed"))
    skipped = int(m.group("skipped"))
    if failed != 0 or passed == 0:
        print(f"[FAIL] unexpected summary: {passed} passed, {failed} failed, {skipped} skipped")
        return 1

    print(f"Native mwtest.oex Layer-2 gate: PASS ({passed} passed, {skipped} skipped, {res.steps} steps)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
