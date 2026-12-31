#!/usr/bin/env python3
"""Layer 2 Host Conformance Gate: run `midway/tests/*.mwtest` (`core`) through
the real compiled RV32 `mwa.oex` binary inside `tools/dos_sim.py`.

Usage:
  python midway/oasis32/tools/run_mwa_conformance.py [--filter SUBSTR] [-v]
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
from midway_core import Assembler, MidwayError  # noqa: E402
from midway_plus import PlusCompiler  # noqa: E402
from mw_test import _ERR_RE, parse_test_file  # noqa: E402
from rv32_sim import SimTrap, run_rv32  # noqa: E402

MWA_SRC = O32_ROOT / "midway" / "mwa" / "main.mw"
MWA_OEX = O32_ROOT / "build" / "midway" / "mwa" / "mwa.oex"
ERRORS_TXT = O32_ROOT / "midway" / "errors.txt"


def build_mwa_oex() -> bytes:
    """Compile `mwa.mw` with `--opt size` and return the `.oex` bytes."""
    comp = PlusCompiler(opt_mode="size")
    core_src = comp.compile_to_core(MWA_SRC)
    core_path = MWA_OEX.parent / "mwa.core.mw"
    core_path.parent.mkdir(parents=True, exist_ok=True)
    core_path.write_bytes(core_src.encode("cp437"))
    asm = Assembler(out_dir=MWA_OEX.parent)
    outs, _ = asm.assemble(core_path)
    data = outs[MWA_OEX]
    MWA_OEX.write_bytes(data)
    return data


def run_one_test(tc, mwa_bytes: bytes, errors_bytes: bytes) -> tuple[bool, str]:
    disk = VirtualOafsDisk()
    user_files: dict[str, bytes] = {
        "/dos/bin/mwa.oex": mwa_bytes,
        "/dos/lib/midway/errors.txt": errors_bytes,
    }
    for rel, content in tc.files.items():
        norm = rel.lstrip("/")
        user_files[f"/work/{norm}"] = content

    disk.format_user_volume(files=user_files)

    sim = DosSim(disk, cwd="/work")
    try:
        res = sim.run_command(f"mwa {tc.entry}", max_steps=30_000_000)
    except SimTrap as exc:
        return False, f"SIM TRAP: {exc}"
    except Exception as exc:
        return False, f"HOST EXC: {exc}"

    if tc.expect_err is not None:
        if res.exit_code == 0:
            return False, f"expected error [{tc.expect_err.code}] at line {tc.expect_err.line}, but exited 0"
        m = None
        for ln in res.stdout.splitlines():
            m = _ERR_RE.match(ln.strip())
            if m:
                break
        if not m:
            return False, f"expected [{tc.expect_err.code}] line {tc.expect_err.line}, unparsed output: {res.stdout!r}"
        got_code = m.group("code")
        got_line = int(m.group("line"))
        got_file = m.group("file")
        if got_code != tc.expect_err.code or got_line != tc.expect_err.line:
            return (
                False,
                f"expected [{tc.expect_err.code}] line {tc.expect_err.line}, "
                f"got [{got_code}] line {got_line} ({res.stdout.strip()!r})",
            )
        if tc.expect_err.file is not None and not got_file.endswith(tc.expect_err.file):
            return False, f"expected file ending {tc.expect_err.file!r}, got {got_file!r}"
        return True, f"OK ({res.steps} steps)"

    if res.exit_code != 0:
        return False, f"unexpected exit {res.exit_code}: {res.stdout.strip()!r}"

    # Verify @EXPECT_HEX outputs
    for exp in tc.expect_hex:
        out_path = f"/work/{exp.outfile.lstrip('/')}"
        actual = disk.read_file(out_path)
        if actual is None:
            return False, f"missing output file {out_path!r}"
        if actual != exp.data:
            # Find first differing offset
            lim = min(len(actual), len(exp.data))
            diff_off = next((i for i in range(lim) if actual[i] != exp.data[i]), lim)
            return (
                False,
                f"{exp.outfile}: mismatch at offset 0x{diff_off:X} "
                f"(got len={len(actual)}, exp len={len(exp.data)})",
            )

    # Verify @RUN execution tests
    if tc.run_spec is not None:
        out_path = f"/work/{tc.run_spec.outfile.lstrip('/')}"
        img = disk.read_file(out_path)
        if img is None:
            return False, f"missing @RUN binary {out_path!r}"
        try:
            rres = run_rv32(
                img,
                tc.run_spec.load_addr,
                entry_addr=tc.run_spec.entry_addr,
            )
        except SimTrap as exc:
            return False, f"@RUN trap: {exc}"
        if tc.expect_ret is not None and (rres.ret_u32 & 0xFFFFFFFF) != (tc.expect_ret & 0xFFFFFFFF):
            return False, f"@RUN ret mismatch: got 0x{rres.ret_u32:08X}, exp 0x{tc.expect_ret & 0xFFFFFFFF:08X}"
        if tc.expect_out is not None and rres.stdout != tc.expect_out:
            return False, f"@RUN stdout mismatch: got {rres.stdout!r}, exp {tc.expect_out!r}"

    return True, f"OK ({res.steps} steps)"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Run Midway Core .mwtest suite on native mwa.oex via DosSim.")
    parser.add_argument("--filter", default=None, help="Only run tests whose name contains SUBSTR")
    parser.add_argument("--no-build", action="store_true", help="Reuse existing build/midway/oasis32/mwa/mwa.oex")
    parser.add_argument("-v", "--verbose", action="store_true", help="Print passing tests too")
    args = parser.parse_args(argv)

    if args.no_build and MWA_OEX.is_file():
        mwa_bytes = MWA_OEX.read_bytes()
    else:
        mwa_bytes = build_mwa_oex()
    errors_bytes = ERRORS_TXT.read_bytes().replace(b"\r\n", b"\n")

    test_files = sorted((O32_ROOT / "midway" / "tests").glob("*.mwtest"))
    cases = []
    for tf in test_files:
        for tc in parse_test_file(tf):
            if tc.level != "core":
                continue
            if args.filter and args.filter not in tc.name:
                continue
            cases.append(tc)

    passed = 0
    failed = 0
    for tc in cases:
        ok, msg = run_one_test(tc, mwa_bytes, errors_bytes)
        if ok:
            passed += 1
            if args.verbose:
                print(f"[PASS] {tc.name}: {msg}")
        else:
            failed += 1
            print(f"[FAIL] {tc.name} ({tc.source_path.name}:{tc.line_no}): {msg}")

    print(f"\nNative mwa.oex Layer-2 Core conformance: {passed}/{passed + failed} passed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
