#!/usr/bin/env python3
"""Layer 2 Large Targets & Stage 1 -> Stage 2 -> Stage 3 Bit-for-Bit Self-Hosting.

Runs inside `tools/dos_sim.py` (with `rv32_sim_fast.dll` when available):
  1. Compiles large real Oasis32 targets (`golfpaint.mw`, `ed.mw`, `dos_main.mw`,
     `bios_main.mw`) through native `mwc.oex` -> `mwa.oex` -> `rm.oex`.
  2. Runs full Stage 1 -> Stage 2 -> Stage 3 self-hosting of `mwa.mw` & `mwc.mw`:
       - Stage 1: `mwc1.oex`, `mwa1.oex` (from `build/`, compiled by `mwc.py`)
       - Stage 2: `mwc1`/`mwa1` compile `mwa.mw` & `mwc.mw` -> `mwa2.oex`, `mwc2.oex`
       - Stage 3: `mwc2`/`mwa2` compile `mwa.mw` & `mwc.mw` -> `mwa3.oex`, `mwc3.oex`
       - Asserts `mwa2 == mwa3` and `mwc2 == mwc3` byte-for-byte!

Usage:
  python midway/oasis32/tools/run_self_host.py [--only targets|selfhost] [--filter SUBSTR]
"""

from __future__ import annotations

import argparse
import hashlib
import struct
import sys
import time
import zlib
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[3]
O32_ROOT = REPO_ROOT / "o32"
WS_ROOT = REPO_ROOT / "ws"
TOOLS_DIR = REPO_ROOT / "host" / "tools"
MIDWAY_PY = REPO_ROOT / "host" / "midway" / "python"
for _p in (str(MIDWAY_PY), str(TOOLS_DIR)):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from dos_sim import DosSim, VirtualOafsDisk  # noqa: E402
from rv32_sim import SimTrap  # noqa: E402

MWC_OEX = O32_ROOT / "build" / "midway" / "mwc" / "mwc.oex"
MWA_OEX = O32_ROOT / "build" / "midway" / "mwa" / "mwa.oex"
RM_OEX = O32_ROOT / "build" / "dos" / "tools" / "rm" / "rm.oex"
ERRORS_TXT = O32_ROOT / "midway" / "errors.txt"

LARGE_TARGETS = [
    ("golfpaint", "ws", "apps/golfpaint/main.mw", "apps/golfpaint/golfpaint.oex", ["apps/golfpaint"]),
    ("golfpaint_unit", "ws", "apps/golfpaint/unit_tests.mw", "apps/golfpaint/unit_tests.oex", ["apps/golfpaint"]),
    ("ed", "o32", "dos/tools/ed/main.mw", "dos/tools/ed/ed.oex", ["dos/tools/ed"]),
    ("dos_main", "o32", "dos/private/main.mw", "dos/dos_kernel.obt", ["dos/private"]),
    ("bios_main", "o32", "bios/private/main.mw", "bios/bios.bin", ["bios/private"]),
]


def _add_tree(files: dict[str, bytes], src_base: Path, rel_dir: str, exts: tuple[str, ...], *, dest_prefix: str = "") -> None:
    root = src_base / rel_dir
    if not root.is_dir():
        return
    for p in root.rglob("*"):
        if not p.is_file():
            continue
        if p.suffix.lower() not in exts:
            continue
        rel = p.relative_to(src_base).as_posix()
        data = p.read_bytes()
        if p.suffix.lower() in (".mw", ".txt"):
            data = data.replace(b"\r\n", b"\n")
        files[f"{dest_prefix}/{rel}"] = data


def _base_files(
    workspace: str,
    extra_dirs: list[str],
    mwc_bytes: bytes,
    mwa_bytes: bytes,
    rm_bytes: bytes,
    errors_bytes: bytes,
) -> dict[str, bytes]:
    """Populate a realistic Oasis32 SD layout: `/dos/{bin,lib}` + `/<workspace>/ROOT`."""
    files: dict[str, bytes] = {
        "/dos/bin/mwc.oex": mwc_bytes,
        "/dos/bin/mwa.oex": mwa_bytes,
        "/dos/bin/rm.oex": rm_bytes,
        "/dos/lib/midway/errors.txt": errors_bytes,
        f"/{workspace}/ROOT": b"",
    }
    # Always populate installed system libraries under `/dos/lib/...`.
    _add_tree(files, O32_ROOT, "lib", (".mw", ".bin", ".txt"), dest_prefix="/dos")
    # System workspace `/o32` also carries its own in-tree `lib/` (hermetic).
    # User workspace `/ws` intentionally omits `lib/` so bare imports resolve via `/dos/lib/`.
    ws_src_base = O32_ROOT if workspace == "o32" else WS_ROOT
    if workspace == "o32":
        _add_tree(files, O32_ROOT, "lib", (".mw", ".bin", ".txt"), dest_prefix="/o32")
    for d in extra_dirs:
        _add_tree(files, ws_src_base, d, (".mw", ".bin", ".txt"), dest_prefix=f"/{workspace}")
    return files


def _compile_target(
    label: str,
    workspace: str,
    entry_rel: str,
    out_rel: str,
    extra_dirs: list[str],
    mwc_bytes: bytes,
    mwa_bytes: bytes,
    rm_bytes: bytes,
    errors_bytes: bytes,
    *,
    max_steps: int = 10_000_000_000,
) -> tuple[bool, str, bytes | None]:
    t0 = time.monotonic()
    disk = VirtualOafsDisk(user_sectors=32768)
    files = _base_files(workspace, extra_dirs, mwc_bytes, mwa_bytes, rm_bytes, errors_bytes)
    disk.format_user_volume(files=files)

    entry_dir = f"/{workspace}/" + entry_rel.rsplit("/", 1)[0]
    entry_file = entry_rel.rsplit("/", 1)[-1]
    sim = DosSim(disk, cwd=entry_dir)
    try:
        res = sim.run_command(f"mwc {entry_file}", max_steps=max_steps)
    except SimTrap as exc:
        return False, f"TRAP ({time.monotonic() - t0:.1f}s): {exc}", None
    except Exception as exc:
        return False, f"EXC ({time.monotonic() - t0:.1f}s): {exc}", None

    dt = time.monotonic() - t0
    if res.exit_code != 0:
        return False, f"exit={res.exit_code} ({dt:.1f}s): {res.stdout.strip()!r}", None

    out_path = f"/{workspace}/build/{out_rel}"
    out_bytes = disk.read_file(out_path)
    if out_bytes is None:
        return False, f"missing output {out_path} ({dt:.1f}s)", None
    if out_rel.endswith((".obt", ".oex")):
        if len(out_bytes) < 32:
            return False, f"short header ({len(out_bytes)} B) ({dt:.1f}s)", None
        magic, _load, _entry, psz, hcrc = struct.unpack("<IIIII", out_bytes[:20])
        exp_magic = 0x3233414F if out_rel.endswith(".obt") else 0x5845414F
        if magic != exp_magic:
            return False, f"bad magic {magic:#x} != {exp_magic:#x} ({dt:.1f}s)", None
        if len(out_bytes) != 32 + psz:
            return False, f"size mismatch: file={len(out_bytes)} B != 32+{psz} ({dt:.1f}s)", None
        acrc = zlib.crc32(out_bytes[32:]) & 0xFFFFFFFF
        if acrc != hcrc:
            return False, f"CRC-32 mismatch: hdr={hcrc:#010x} != actual={acrc:#010x} ({dt:.1f}s)", None
    sha = hashlib.sha256(out_bytes).hexdigest()[:12]
    return True, f"{len(out_bytes)} B (sha256:{sha}), {res.steps} steps, {dt:.1f}s", out_bytes


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Compile large Oasis32 targets & run Stage 1->2->3 self-hosting in DosSim.")
    parser.add_argument("--only", choices=("targets", "selfhost"), default=None)
    parser.add_argument("--filter", default=None)
    args = parser.parse_args(argv)

    mwc1 = MWC_OEX.read_bytes()
    mwa1 = MWA_OEX.read_bytes()
    rm_bytes = RM_OEX.read_bytes()
    errors_bytes = ERRORS_TXT.read_bytes().replace(b"\r\n", b"\n")

    failed = 0

    if args.only in (None, "targets"):
        print("=== Large Oasis32 Targets (compiled by native Stage 1 mwc/mwa) ===", flush=True)
        for name, workspace, entry_rel, out_rel, dirs in LARGE_TARGETS:
            if args.filter and args.filter not in name:
                continue
            ok, msg, _ = _compile_target(name, workspace, entry_rel, out_rel, dirs, mwc1, mwa1, rm_bytes, errors_bytes)
            print(f"[{'PASS' if ok else 'FAIL'}] {name} (/{workspace}): {msg}", flush=True)
            if not ok:
                failed += 1

    if args.only in (None, "selfhost"):
        print("\n=== Stage 1 -> Stage 2 -> Stage 3 Bit-for-Bit Self-Hosting (/o32 + /dos/lib) ===", flush=True)
        mw_dirs = ["midway/common", "midway/mwa", "midway/mwc"]
        print(f"Stage 1 (mwc.py --opt size): mwa1={len(mwa1)} B, mwc1={len(mwc1)} B", flush=True)

        ok_a2, msg_a2, mwa2 = _compile_target(
            "Stage 2 mwa/main.mw", "o32", "midway/mwa/main.mw", "midway/mwa/mwa.oex",
            mw_dirs, mwc1, mwa1, rm_bytes, errors_bytes,
        )
        print(f"[{'PASS' if ok_a2 else 'FAIL'}] Stage 2 mwa2.oex: {msg_a2}", flush=True)

        ok_c2, msg_c2, mwc2 = _compile_target(
            "Stage 2 mwc/main.mw", "o32", "midway/mwc/main.mw", "midway/mwc/mwc.oex",
            mw_dirs, mwc1, mwa1, rm_bytes, errors_bytes,
        )
        print(f"[{'PASS' if ok_c2 else 'FAIL'}] Stage 2 mwc2.oex: {msg_c2}", flush=True)

        if not (ok_a2 and ok_c2 and mwa2 is not None and mwc2 is not None):
            failed += 1
        else:
            ok_a3, msg_a3, mwa3 = _compile_target(
                "Stage 3 mwa/main.mw", "o32", "midway/mwa/main.mw", "midway/mwa/mwa.oex",
                mw_dirs, mwc2, mwa2, rm_bytes, errors_bytes,
            )
            print(f"[{'PASS' if ok_a3 else 'FAIL'}] Stage 3 mwa3.oex: {msg_a3}", flush=True)

            ok_c3, msg_c3, mwc3 = _compile_target(
                "Stage 3 mwc/main.mw", "o32", "midway/mwc/main.mw", "midway/mwc/mwc.oex",
                mw_dirs, mwc2, mwa2, rm_bytes, errors_bytes,
            )
            print(f"[{'PASS' if ok_c3 else 'FAIL'}] Stage 3 mwc3.oex: {msg_c3}", flush=True)

            if not (ok_a3 and ok_c3 and mwa3 is not None and mwc3 is not None):
                failed += 1
            else:
                eq_a = (mwa2 == mwa3)
                eq_c = (mwc2 == mwc3)
                print(f"[{'PASS' if eq_a else 'FAIL'}] mwa2 == mwa3 bit-for-bit ({len(mwa2)} B vs {len(mwa3)} B)", flush=True)
                print(f"[{'PASS' if eq_c else 'FAIL'}] mwc2 == mwc3 bit-for-bit ({len(mwc2)} B vs {len(mwc3)} B)", flush=True)
                if not (eq_a and eq_c):
                    failed += 1

    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
