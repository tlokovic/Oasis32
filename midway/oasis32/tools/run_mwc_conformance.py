#!/usr/bin/env python3
"""Layer 2 Host Conformance Gate: run `midway/tests/*.mwtest` (`plus`) through
the real compiled RV32 `mwc.oex` -> `mwa.oex` -> `rm.oex` pipeline inside
`tools/dos_sim.py`.

Usage:
  python midway/oasis32/tools/run_mwc_conformance.py [--filter SUBSTR] [-v]
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
MIDWAY_PY = REPO_ROOT / "midway" / "python"
TOOLS_DIR = REPO_ROOT / "tools"
for _p in (str(MIDWAY_PY), str(TOOLS_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from dos_sim import DosSim, VirtualOafsDisk  # noqa: E402
from midway_core import Assembler  # noqa: E402
from midway_plus import PlusCompiler  # noqa: E402
from mw_test import _ERR_RE, parse_test_file  # noqa: E402
from rv32_sim import SimTrap, run_rv32  # noqa: E402

MWC_SRC = REPO_ROOT / "midway" / "oasis32" / "mwc" / "mwc.mw"
MWC_OEX = REPO_ROOT / "build" / "midway" / "oasis32" / "mwc" / "mwc.oex"
MWA_SRC = REPO_ROOT / "midway" / "oasis32" / "mwa" / "mwa.mw"
MWA_OEX = REPO_ROOT / "build" / "midway" / "oasis32" / "mwa" / "mwa.oex"
RM_SRC = REPO_ROOT / "dos" / "tools" / "rm" / "rm.mw"
RM_OEX = REPO_ROOT / "build" / "dos" / "tools" / "rm" / "rm.oex"
ERRORS_TXT = REPO_ROOT / "midway" / "errors.txt"


def _build_oex(src: Path, out_oex: Path) -> bytes:
    """Compile a `.mw` executable with `--opt size` and return the `.oex` bytes."""
    comp = PlusCompiler(opt_mode="size")
    core_src = comp.compile_to_core(src)
    core_path = out_oex.parent / (src.stem + ".core.mw")
    core_path.parent.mkdir(parents=True, exist_ok=True)
    core_path.write_bytes(core_src.encode("cp437"))
    asm = Assembler(out_dir=out_oex.parent)
    outs, _ = asm.assemble(core_path)
    data = outs[out_oex]
    out_oex.write_bytes(data)
    return data


def _expected_tmp_core(entry: str) -> str:
    name = entry.rsplit("/", 1)[-1]
    stem = name[:-3] if name.endswith(".mw") else name
    if not stem:
        stem = "out"
    return f"/tmp/{stem}.core.mw"


def run_one_test(
    tc,
    mwc_bytes: bytes,
    mwa_bytes: bytes,
    rm_bytes: bytes,
    errors_bytes: bytes,
    *,
    nocleanup: bool = False,
) -> tuple[bool, str]:
    disk = VirtualOafsDisk()
    user_files: dict[str, bytes] = {
        "/dos/bin/mwc.oex": mwc_bytes,
        "/dos/bin/mwa.oex": mwa_bytes,
        "/dos/bin/rm.oex": rm_bytes,
        "/dos/lib/midway/errors.txt": errors_bytes,
    }
    for rel, content in tc.files.items():
        norm = rel.lstrip("/")
        user_files[f"/work/{norm}"] = content

    disk.format_user_volume(files=user_files)

    sim = DosSim(disk, cwd="/work")
    cmd = f"mwc --nocleanup {tc.entry}" if nocleanup else f"mwc {tc.entry}"
    try:
        res = sim.run_command(cmd, max_steps=30_000_000)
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

    # Verify temp `.core.mw` cleanup behavior
    tmp_core = _expected_tmp_core(tc.entry)
    tmp_exists = disk.read_file(tmp_core) is not None
    if nocleanup and not tmp_exists:
        return False, f"--nocleanup expected {tmp_core!r} to remain in /tmp"
    if not nocleanup and tmp_exists:
        return False, f"expected {tmp_core!r} to be deleted by rm"

    # Verify @EXPECT_HEX outputs
    for exp in tc.expect_hex:
        out_path = f"/work/{exp.outfile.lstrip('/')}"
        actual = disk.read_file(out_path)
        if actual is None:
            return False, f"missing output file {out_path!r}"
        if actual != exp.data:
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
    parser = argparse.ArgumentParser(description="Run Midway Plus .mwtest suite on native mwc.oex -> mwa.oex via DosSim.")
    parser.add_argument("--filter", default=None, help="Only run tests whose name contains SUBSTR")
    parser.add_argument("--no-build", action="store_true", help="Reuse existing build/*.oex binaries")
    parser.add_argument("-v", "--verbose", action="store_true", help="Print passing tests too")
    args = parser.parse_args(argv)

    if args.no_build and MWC_OEX.is_file() and MWA_OEX.is_file() and RM_OEX.is_file():
        mwc_bytes = MWC_OEX.read_bytes()
        mwa_bytes = MWA_OEX.read_bytes()
        rm_bytes = RM_OEX.read_bytes()
    else:
        mwc_bytes = _build_oex(MWC_SRC, MWC_OEX)
        mwa_bytes = _build_oex(MWA_SRC, MWA_OEX)
        rm_bytes = _build_oex(RM_SRC, RM_OEX)
    errors_bytes = ERRORS_TXT.read_bytes().replace(b"\r\n", b"\n")

    test_files = sorted((REPO_ROOT / "midway" / "tests").glob("*.mwtest"))
    cases = []
    for tf in test_files:
        for tc in parse_test_file(tf):
            if tc.level != "plus":
                continue
            if args.filter and args.filter not in tc.name:
                continue
            cases.append(tc)

    passed = 0
    failed = 0
    first_ok_tc = None
    for tc in cases:
        ok, msg = run_one_test(tc, mwc_bytes, mwa_bytes, rm_bytes, errors_bytes)
        if ok:
            passed += 1
            if first_ok_tc is None and tc.expect_err is None:
                first_ok_tc = tc
            if args.verbose:
                print(f"[PASS] {tc.name}: {msg}", flush=True)
        else:
            failed += 1
            print(f"[FAIL] {tc.name} ({tc.source_path.name}:{tc.line_no}): {msg}", flush=True)

    # Verify `--nocleanup` preserves `/tmp/<name>.core.mw`
    if first_ok_tc is not None and not args.filter:
        ok_nc, msg_nc = run_one_test(
            first_ok_tc, mwc_bytes, mwa_bytes, rm_bytes, errors_bytes, nocleanup=True
        )
        if ok_nc:
            if args.verbose:
                print(f"[PASS] --nocleanup ({first_ok_tc.name}): {msg_nc}")
        else:
            failed += 1
            print(f"[FAIL] --nocleanup ({first_ok_tc.name}): {msg_nc}")

    print(f"\nNative mwc.oex Layer-2 Plus conformance: {passed}/{passed + failed} passed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
