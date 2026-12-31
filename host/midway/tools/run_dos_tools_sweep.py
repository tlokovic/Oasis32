#!/usr/bin/env python3
"""Layer 2 Real-Binary Sweep: compile small-to-medium Oasis32 DOS tools
(`cls`, `touch`, `mkdir`, `rmdir`, `cat`, `rm`, `cp`, `mv`, `ls`, `df`,
`pack`, `unpack`, `help`) through the real compiled RV32 `mwc.oex` ->
`mwa.oex` -> `rm.oex` pipeline inside `tools/dos_sim.py`, then execute and
verify each resulting `.oex` binary in `DosSim`.

Usage:
  python midway/oasis32/tools/run_dos_tools_sweep.py [--filter SUBSTR] [-v]
"""

from __future__ import annotations

import argparse
from concurrent.futures import ProcessPoolExecutor, as_completed
import os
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
from rv32_sim import SimTrap  # noqa: E402

MWC_OEX = O32_ROOT / "build" / "midway" / "mwc" / "mwc.oex"
MWA_OEX = O32_ROOT / "build" / "midway" / "mwa" / "mwa.oex"
RM_OEX = O32_ROOT / "build" / "dos" / "tools" / "rm" / "rm.oex"
ERRORS_TXT = O32_ROOT / "midway" / "errors.txt"

SWEEP_TOOLS = [
    "cls",
    "touch",
    "mkdir",
    "rmdir",
    "cat",
    "rm",
    "cp",
    "mv",
    "ls",
    "df",
    "pack",
    "unpack",
    "help",
]


def _collect_source_tree(tool_name: str) -> dict[str, bytes]:
    """Build the minimal `/o32/` tree needed to compile `dos/tools/<tool>/main.mw`."""
    files: dict[str, bytes] = {
        "/o32/ROOT": b"",
    }
    # Copy all `.mw` files under `o32/lib/`
    lib_root = O32_ROOT / "lib"
    for p in lib_root.rglob("*.mw"):
        rel = p.relative_to(O32_ROOT).as_posix()
        files[f"/o32/{rel}"] = p.read_bytes().replace(b"\r\n", b"\n")

    # Copy shared `o32/dos/tools/*.mw` (e.g. `dos_tools_basic.mw`)
    tools_root = O32_ROOT / "dos" / "tools"
    for p in tools_root.glob("*.mw"):
        rel = p.relative_to(O32_ROOT).as_posix()
        files[f"/o32/{rel}"] = p.read_bytes().replace(b"\r\n", b"\n")

    # Copy target tool directory `o32/dos/tools/<tool>/*.mw`
    tool_dir = tools_root / tool_name
    for p in tool_dir.glob("*.mw"):
        rel = p.relative_to(O32_ROOT).as_posix()
        files[f"/o32/{rel}"] = p.read_bytes().replace(b"\r\n", b"\n")

    return files


def _verify_tool(tool_name: str, oex_bytes: bytes) -> tuple[bool, str]:
    """Execute the natively compiled `<tool>.oex` in a fresh `DosSim` and verify behavior."""
    disk = VirtualOafsDisk()
    init_files: dict[str, bytes] = {
        f"/bin/{tool_name}.oex": oex_bytes,
        "/work/hello.txt": b"Hello Oasis32\n",
        "/work/sub/a.txt": b"alpha",
        "/dos/helpfiles/toc.txt": b"Oasis32 Help Index\n",
        "/dos/helpfiles/cls.txt": b"cls - clear screen\n",
    }
    disk.format_user_volume(files=init_files, dirs=["/work/empty_dir"])
    sim = DosSim(disk, cwd="/work")

    try:
        if tool_name == "cls":
            r = sim.run_command("cls")
            if r.exit_code != 0:
                return False, f"cls exit={r.exit_code} out={r.stdout!r}"
            return True, f"ran ok ({r.steps} steps)"

        if tool_name == "touch":
            r = sim.run_command("touch newfile.txt")
            if r.exit_code != 0 or disk.read_file("/work/newfile.txt") != b"":
                return False, f"touch exit={r.exit_code} file={disk.read_file('/work/newfile.txt')!r}"
            return True, f"created newfile.txt ({r.steps} steps)"

        if tool_name == "mkdir":
            r = sim.run_command("mkdir mydir")
            if r.exit_code != 0 or disk.list_dir("/work/mydir") is None:
                return False, f"mkdir exit={r.exit_code} out={r.stdout!r}"
            return True, f"created mydir ({r.steps} steps)"

        if tool_name == "rmdir":
            r = sim.run_command("rmdir empty_dir")
            if r.exit_code != 0 or disk.list_dir("/work/empty_dir") is not None:
                return False, f"rmdir exit={r.exit_code} out={r.stdout!r}"
            return True, f"removed empty_dir ({r.steps} steps)"

        if tool_name == "cat":
            r = sim.run_command("cat hello.txt")
            if r.exit_code != 0 or r.stdout != "Hello Oasis32\n":
                return False, f"cat exit={r.exit_code} out={r.stdout!r}"
            return True, f"matched stdout ({r.steps} steps)"

        if tool_name == "rm":
            r = sim.run_command("rm hello.txt")
            if r.exit_code != 0 or disk.read_file("/work/hello.txt") is not None:
                return False, f"rm exit={r.exit_code} out={r.stdout!r}"
            return True, f"removed hello.txt ({r.steps} steps)"

        if tool_name == "cp":
            r = sim.run_command("cp hello.txt copy.txt")
            if r.exit_code != 0 or disk.read_file("/work/copy.txt") != b"Hello Oasis32\n":
                return False, f"cp exit={r.exit_code} out={r.stdout!r} dst={disk.read_file('/work/copy.txt')!r}"
            return True, f"copied hello.txt ({r.steps} steps)"

        if tool_name == "mv":
            r = sim.run_command("mv hello.txt moved.txt")
            if r.exit_code != 0 or disk.read_file("/work/hello.txt") is not None or disk.read_file("/work/moved.txt") != b"Hello Oasis32\n":
                return False, f"mv exit={r.exit_code} out={r.stdout!r}"
            return True, f"moved hello.txt ({r.steps} steps)"

        if tool_name == "ls":
            r = sim.run_command("ls")
            if r.exit_code != 0 or "hello.txt" not in r.stdout:
                return False, f"ls exit={r.exit_code} out={r.stdout!r}"
            return True, f"listed hello.txt ({r.steps} steps)"

        if tool_name == "df":
            r = sim.run_command("df")
            if r.exit_code != 0 or "SIM_USER" not in r.stdout:
                return False, f"df exit={r.exit_code} out={r.stdout!r}"
            return True, f"reported SIM_USER ({r.steps} steps)"

        if tool_name == "pack":
            r = sim.run_command("pack sub out.opack")
            arc = disk.read_file("/work/out.opack")
            if r.exit_code != 0 or arc is None or len(arc) < 16:
                return False, f"pack exit={r.exit_code} out={r.stdout!r} arc={None if arc is None else len(arc)}"
            return True, f"packed sub -> {len(arc)} B ({r.steps} steps)"

        if tool_name == "unpack":
            r = sim.run_command("unpack")
            if "Usage:" not in r.stdout and "usage:" not in r.stdout.lower():
                return False, f"unpack exit={r.exit_code} out={r.stdout!r}"
            return True, f"ran ok ({r.steps} steps)"

        if tool_name == "help":
            r = sim.run_oex(oex_bytes, ["/bin/help.oex", "cls"])
            cq = disk.read_file("/tmp/cmdqueue")
            if r.exit_code != 0 or cq is None or b"/dos/helpfiles/cls.txt" not in cq:
                return False, f"help exit={r.exit_code} out={r.stdout!r} cq={cq!r}"
            return True, f"queued {cq.decode('cp437').strip()!r} ({r.steps} steps)"

    except SimTrap as exc:
        return False, f"RUN TRAP: {exc}"
    except Exception as exc:
        return False, f"RUN EXC: {exc}"

    return True, "compiled"


def compile_and_verify_tool(
    tool_name: str,
    mwc_bytes: bytes,
    mwa_bytes: bytes,
    rm_bytes: bytes,
    errors_bytes: bytes,
) -> tuple[bool, str, bytes | None]:
    disk = VirtualOafsDisk(user_sectors=16384)
    user_files = _collect_source_tree(tool_name)
    user_files["/dos/bin/mwc.oex"] = mwc_bytes
    user_files["/dos/bin/mwa.oex"] = mwa_bytes
    user_files["/dos/bin/rm.oex"] = rm_bytes
    user_files["/dos/lib/midway/errors.txt"] = errors_bytes
    disk.format_user_volume(files=user_files)

    sim = DosSim(disk, cwd=f"/o32/dos/tools/{tool_name}")
    try:
        res = sim.run_command("mwc main.mw", max_steps=2_000_000_000)
    except SimTrap as exc:
        return False, f"COMPILE TRAP: {exc}", None
    except Exception as exc:
        return False, f"COMPILE EXC: {exc}", None

    if res.exit_code != 0:
        return False, f"compile exit={res.exit_code}: {res.stdout.strip()!r}", None

    out_path = f"/o32/build/dos/tools/{tool_name}/{tool_name}.oex"
    oex = disk.read_file(out_path)
    if oex is None:
        return False, f"missing output {out_path}", None

    ok_run, run_msg = _verify_tool(tool_name, oex)
    if not ok_run:
        return False, f"compiled {len(oex)} B, {run_msg}", oex
    return True, f"{len(oex)} B, compile {res.steps} steps, {run_msg}", oex


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Compile & run Oasis32 DOS tools through native mwc.oex -> mwa.oex in DosSim.")
    parser.add_argument("--filter", default=None, help="Only run tools containing SUBSTR")
    parser.add_argument("-j", "--jobs", type=int, default=min(6, os.cpu_count() or 1), help="Parallel worker processes")
    parser.add_argument("-v", "--verbose", action="store_true", help="Verbose output")
    args = parser.parse_args(argv)

    mwc_bytes = MWC_OEX.read_bytes()
    mwa_bytes = MWA_OEX.read_bytes()
    rm_bytes = RM_OEX.read_bytes()
    errors_bytes = ERRORS_TXT.read_bytes().replace(b"\r\n", b"\n")

    tools = [t for t in SWEEP_TOOLS if not args.filter or args.filter in t]
    passed = 0
    failed = 0
    built: dict[str, bytes] = {}

    if args.jobs <= 1 or len(tools) <= 1:
        for t in tools:
            ok, msg, oex = compile_and_verify_tool(t, mwc_bytes, mwa_bytes, rm_bytes, errors_bytes)
            if ok:
                passed += 1
                if oex is not None:
                    built[t] = oex
                print(f"[PASS] {t}: {msg}", flush=True)
            else:
                failed += 1
                print(f"[FAIL] {t}: {msg}", flush=True)
    else:
        with ProcessPoolExecutor(max_workers=args.jobs) as ex:
            futs = {
                ex.submit(compile_and_verify_tool, t, mwc_bytes, mwa_bytes, rm_bytes, errors_bytes): t
                for t in tools
            }
            for fut in as_completed(futs):
                t = futs[fut]
                ok, msg, oex = fut.result()
                if ok:
                    passed += 1
                    if oex is not None:
                        built[t] = oex
                    print(f"[PASS] {t}: {msg}", flush=True)
                else:
                    failed += 1
                    print(f"[FAIL] {t}: {msg}", flush=True)

    # Bonus roundtrip: if both pack and unpack compiled, test native pack -> native unpack!
    if "pack" in built and "unpack" in built:
        disk = VirtualOafsDisk()
        disk.format_user_volume(files={
            "/bin/pack.oex": built["pack"],
            "/bin/unpack.oex": built["unpack"],
            "/work/src/a.txt": b"roundtrip payload 12345\n",
        }, dirs=["/work/dst"])
        sim = DosSim(disk, cwd="/work")
        r1 = sim.run_command("pack src test.opack")
        r2 = sim.run_command("unpack -f test.opack dst")
        got = disk.read_file("/work/dst/a.txt")
        if r1.exit_code == 0 and r2.exit_code == 0 and got == b"roundtrip payload 12345\n":
            print(f"[PASS] pack+unpack roundtrip: exact match ({r1.steps + r2.steps} steps)", flush=True)
        else:
            failed += 1
            print(f"[FAIL] pack+unpack roundtrip: r1={r1.exit_code} r2={r2.exit_code} got={got!r}", flush=True)

    print(f"\nNative DOS tools sweep: {passed}/{passed + failed} passed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
