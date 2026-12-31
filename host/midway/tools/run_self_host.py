#!/usr/bin/env python3
"""Steady-State Native Self-Hosting & Full-Repo Build-All Gate (`DosSim`).

Runs inside `host/tools/dos_sim.py` (with `rv32_sim_fast.dll` when available):
  1. Stage 1 -> Stage 2 -> Stage 3 bit-for-bit self-hosting of `mwa` & `mwc`:
       - Stage 1: `mwc1.oex`, `mwa1.oex` (from `o32/build/`, compiled by `mwc.py`)
       - Stage 2: `mwc1`/`mwa1` compile `mwa/main.mw` & `mwc/main.mw` -> `mwa2`, `mwc2`
       - Stage 3: `mwc2`/`mwa2` compile `mwa/main.mw` & `mwc/main.mw` -> `mwa3`, `mwc3`
       - Asserts `mwa2 == mwa3` and `mwc2 == mwc3` byte-for-byte.
  2. Auto-discovers every `.mw` file with a top-level `@output` under `o32/`
     and `ws/`, resolves `%`-prefixed `@incbin` precursor waves, and compiles
     all discovered targets in parallel (`ProcessPoolExecutor`) using the
     steady-state `mwc2`/`mwa2` inside a realistic SD layout (`/dos/{bin,lib}`
     + `/o32/ROOT` or `/ws/ROOT`, with `/ws` omitting `lib/` so bare imports
     resolve via `/dos/lib/`).
  3. Validates every output artifact (OAEX/OA32 magic + payload size + CRC-32;
     IMOD magic + size + fn table; non-empty `.bin`) and reports informational
     byte/size parity against host `o32/build/` & `ws/build/` artifacts.

Usage:
  python host/midway/tools/run_self_host.py [--only selfhost|targets]
                                            [--filter SUBSTR] [--jobs N]
"""

from __future__ import annotations

import argparse
from concurrent.futures import ProcessPoolExecutor, as_completed
from dataclasses import dataclass
import hashlib
import os
import posixpath
import re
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

TEXT_EXTS = frozenset({".mw", ".txt", ".script", ".cq", ".mwtest", ".ittytest", ".manifest"})

_RE_OUTPUT = re.compile(r'^\s*@output\s+"([^"]+)"', re.MULTILINE)
_RE_IMPORT = re.compile(r'@import\s+"([^"]+)"')
_RE_INCBIN = re.compile(r'^\s*@incbin\s+"([^"]+)"', re.MULTILINE)

IMOD_MAGIC = 0x444F4D49  # "IMOD" little-endian
OA32_MAGIC = 0x3233414F  # "OA32" little-endian
OAEX_MAGIC = 0x5845414F  # "OAEX" little-endian


@dataclass(frozen=True)
class Target:
    workspace: str          # "o32" or "ws"
    entry_rel: str          # e.g. "dos/tools/ed/main.mw"
    out_rel: str            # relative to <workspace>/build/, e.g. "dos/tools/ed/ed.oex"
    precursors: tuple[str, ...]  # precursor target keys ("<ws>/<out_rel>")

    @property
    def key(self) -> str:
        return f"{self.workspace}/{self.out_rel}"


@dataclass(frozen=True)
class BuildResult:
    key: str
    workspace: str
    entry_rel: str
    out_rel: str
    ok: bool
    size: int
    sha12: str
    host_cmp: str
    steps: int
    dt: float
    detail: str
    out_bytes: bytes | None = None


def _resolve_build_rel(entry_rel: str, raw_path: str) -> str | None:
    """Resolve a `%`-anchored Midway path relative to `entry_rel`'s directory."""
    if raw_path.startswith("%/"):
        sub = raw_path[2:]
    elif raw_path == "%":
        sub = ""
    else:
        return None
    entry_dir = posixpath.dirname(entry_rel)
    joined = posixpath.join(entry_dir, sub) if entry_dir else sub
    norm = posixpath.normpath(joined)
    if norm.startswith("..") or norm.startswith("/"):
        return None
    return norm


def _resolve_source_rel(entry_rel: str, raw_path: str) -> str | None:
    """Resolve an in-workspace `@import` path (`./`, `../`, `^/`)."""
    if raw_path.startswith("^/"):
        norm = posixpath.normpath(raw_path[2:])
        return None if norm.startswith("..") else norm
    if raw_path.startswith(("./", "../")):
        entry_dir = posixpath.dirname(entry_rel)
        joined = posixpath.join(entry_dir, raw_path) if entry_dir else raw_path
        norm = posixpath.normpath(joined)
        return None if norm.startswith("..") else norm
    # Bare import (e.g. "bios/bios.mw") -> /dos/lib/ (outside ws source tree)
    return None


def _collect_build_incbins(ws_root: Path, entry_rel: str) -> set[str]:
    """DFS workspace `@import`s from `entry_rel` and collect `%`-anchored `@incbin`s."""
    visited: set[str] = set()
    stack: list[str] = [entry_rel]
    build_incbins: set[str] = set()
    while stack:
        rel = stack.pop()
        if rel in visited:
            continue
        visited.add(rel)
        p = ws_root / rel
        if not p.is_file():
            continue
        txt = p.read_text(encoding="utf-8", errors="replace")
        for raw_ib in _RE_INCBIN.findall(txt):
            ib_rel = _resolve_build_rel(rel, raw_ib)
            if ib_rel is not None:
                build_incbins.add(ib_rel)
        for raw_imp in _RE_IMPORT.findall(txt):
            imp_rel = _resolve_source_rel(rel, raw_imp)
            if imp_rel is not None and imp_rel not in visited:
                stack.append(imp_rel)
    return build_incbins


def discover_targets() -> list[Target]:
    """Auto-discover every `@output` `.mw` target under `o32/` and `ws/`."""
    raw_targets: list[tuple[str, str, str]] = []
    out_index: dict[tuple[str, str], str] = {}

    for ws_name, ws_root in (("o32", O32_ROOT), ("ws", WS_ROOT)):
        if not ws_root.is_dir():
            continue
        for p in sorted(ws_root.rglob("*.mw")):
            rel_parts = p.relative_to(ws_root).parts
            if "build" in rel_parts:
                continue
            txt = p.read_text(encoding="utf-8", errors="replace")
            outs = _RE_OUTPUT.findall(txt)
            if not outs:
                continue
            entry_rel = p.relative_to(ws_root).as_posix()
            out_rel = _resolve_build_rel(entry_rel, outs[0])
            if out_rel is None:
                raise RuntimeError(f"Unsupported @output path {outs[0]!r} in {ws_name}/{entry_rel}")
            raw_targets.append((ws_name, entry_rel, out_rel))
            out_index[(ws_name, out_rel)] = f"{ws_name}/{out_rel}"

    targets: list[Target] = []
    for ws_name, entry_rel, out_rel in raw_targets:
        ws_root = O32_ROOT if ws_name == "o32" else WS_ROOT
        incbins = _collect_build_incbins(ws_root, entry_rel)
        precursors = tuple(
            sorted(
                out_index[(ws_name, ib)]
                for ib in incbins
                if (ws_name, ib) in out_index and out_index[(ws_name, ib)] != f"{ws_name}/{out_rel}"
            )
        )
        targets.append(Target(ws_name, entry_rel, out_rel, precursors))
    return targets


def _topo_waves(targets: list[Target]) -> list[list[Target]]:
    """Group targets into dependency waves (wave 0 has no precursors)."""
    by_key = {t.key: t for t in targets}
    remaining = set(by_key.keys())
    done: set[str] = set()
    waves: list[list[Target]] = []
    while remaining:
        wave = sorted(
            (by_key[k] for k in remaining if all(p in done for p in by_key[k].precursors)),
            key=lambda t: t.key,
        )
        if not wave:
            raise RuntimeError(f"Cyclic or unresolved precursors among: {sorted(remaining)}")
        waves.append(wave)
        for t in wave:
            remaining.remove(t.key)
            done.add(t.key)
    return waves


def _load_workspace_tree(ws_root: Path, dest_prefix: str) -> dict[str, bytes]:
    """Read all non-`build/` files from `ws_root` into a VirtualOafsDisk file map."""
    files: dict[str, bytes] = {}
    for p in ws_root.rglob("*"):
        if not p.is_file():
            continue
        rel_parts = p.relative_to(ws_root).parts
        if "build" in rel_parts:
            continue
        rel = p.relative_to(ws_root).as_posix()
        data = p.read_bytes()
        if p.suffix.lower() in TEXT_EXTS:
            data = data.replace(b"\r\n", b"\n")
        files[f"{dest_prefix}/{rel}"] = data
    return files


def _load_dos_lib_tree() -> dict[str, bytes]:
    """Populate installed `/dos/lib/...` from `o32/lib/`."""
    files: dict[str, bytes] = {}
    lib_root = O32_ROOT / "lib"
    for p in lib_root.rglob("*"):
        if not p.is_file():
            continue
        rel = p.relative_to(O32_ROOT).as_posix()
        data = p.read_bytes()
        if p.suffix.lower() in TEXT_EXTS:
            data = data.replace(b"\r\n", b"\n")
        files[f"/dos/{rel}"] = data
    return files


def _validate_artifact(out_rel: str, out_bytes: bytes) -> str | None:
    """Return error string if invalid, or None if artifact passes validation."""
    if out_rel.endswith((".obt", ".oex")):
        if len(out_bytes) < 32:
            return f"short header ({len(out_bytes)} B)"
        magic, _load, _entry, psz, hcrc = struct.unpack("<IIIII", out_bytes[:20])
        exp_magic = OA32_MAGIC if out_rel.endswith(".obt") else OAEX_MAGIC
        if magic != exp_magic:
            return f"bad magic {magic:#x} != {exp_magic:#x}"
        if len(out_bytes) != 32 + psz:
            return f"size mismatch: file={len(out_bytes)} B != 32+{psz}"
        acrc = zlib.crc32(out_bytes[32:]) & 0xFFFFFFFF
        if acrc != hcrc:
            return f"CRC-32 mismatch: hdr={hcrc:#010x} != actual={acrc:#010x}"
        return None
    if out_rel.endswith(".imod"):
        if len(out_bytes) < 20:
            return f"short IMOD header ({len(out_bytes)} B)"
        magic, _mod_id, fn_count, total_size, _init_off, _state_size = struct.unpack("<IHHIII", out_bytes[:20])
        if magic != IMOD_MAGIC:
            return f"bad IMOD magic {magic:#x} != {IMOD_MAGIC:#x}"
        if total_size != len(out_bytes):
            return f"IMOD size mismatch: file={len(out_bytes)} B != hdr={total_size} B"
        if 20 + 4 * fn_count > len(out_bytes):
            return f"IMOD fn_count={fn_count} exceeds image size {len(out_bytes)} B"
        return None
    if len(out_bytes) == 0:
        return "empty output binary"
    return None


def _compare_host_artifact(workspace: str, out_rel: str, out_bytes: bytes) -> str:
    """Informational comparison against host-built `o32/build/` or `ws/build/` artifact."""
    ws_root = O32_ROOT if workspace == "o32" else WS_ROOT
    host_path = ws_root / "build" / out_rel
    if not host_path.is_file():
        return "no-host"
    host_bytes = host_path.read_bytes()
    if out_bytes == host_bytes:
        return "=host"
    delta = len(out_bytes) - len(host_bytes)
    sign = "+" if delta > 0 else ""
    return f"diff({sign}{delta}B)"


def _format_failure_stdout(stdout: str) -> str:
    lines = [ln.strip() for ln in stdout.splitlines() if ln.strip()]
    if not lines:
        return "(no output)"
    # Keep the last 2 non-empty lines so limit/error diagnostics stay visible.
    return " | ".join(lines[-2:])


# Worker-process cached state (initialized once per worker in ProcessPoolExecutor)
_W_MWC: bytes = b""
_W_MWA: bytes = b""
_W_RM: bytes = b""
_W_ERRORS: bytes = b""
_W_DOS_LIB: dict[str, bytes] = {}
_W_TREES: dict[str, dict[str, bytes]] = {}


def _init_worker(mwc_bytes: bytes, mwa_bytes: bytes, rm_bytes: bytes, errors_bytes: bytes) -> None:
    global _W_MWC, _W_MWA, _W_RM, _W_ERRORS, _W_DOS_LIB, _W_TREES
    _W_MWC = mwc_bytes
    _W_MWA = mwa_bytes
    _W_RM = rm_bytes
    _W_ERRORS = errors_bytes
    _W_DOS_LIB = _load_dos_lib_tree()
    _W_TREES = {}


def _get_workspace_tree(workspace: str) -> dict[str, bytes]:
    if workspace not in _W_TREES:
        ws_root = O32_ROOT if workspace == "o32" else WS_ROOT
        _W_TREES[workspace] = _load_workspace_tree(ws_root, f"/{workspace}")
    return _W_TREES[workspace]


def _compile_one(
    workspace: str,
    entry_rel: str,
    out_rel: str,
    mwc_bytes: bytes,
    mwa_bytes: bytes,
    rm_bytes: bytes,
    errors_bytes: bytes,
    dos_lib: dict[str, bytes],
    ws_tree: dict[str, bytes],
    precursor_files: dict[str, bytes] | None = None,
    *,
    return_bytes: bool = False,
    max_steps: int = 10_000_000_000,
) -> BuildResult:
    key = f"{workspace}/{out_rel}"
    t0 = time.monotonic()
    disk = VirtualOafsDisk(user_sectors=32768)
    files: dict[str, bytes] = {
        "/dos/bin/mwc.oex": mwc_bytes,
        "/dos/bin/mwa.oex": mwa_bytes,
        "/dos/bin/rm.oex": rm_bytes,
        "/dos/lib/midway/errors.txt": errors_bytes,
    }
    files.update(dos_lib)
    files.update(ws_tree)
    files[f"/{workspace}/ROOT"] = b""
    if precursor_files:
        files.update(precursor_files)
    disk.format_user_volume(files=files)

    entry_dir = f"/{workspace}/" + posixpath.dirname(entry_rel) if "/" in entry_rel else f"/{workspace}"
    entry_file = posixpath.basename(entry_rel)
    sim = DosSim(disk, cwd=entry_dir)
    try:
        res = sim.run_command(f"mwc {entry_file}", max_steps=max_steps)
    except SimTrap as exc:
        dt = time.monotonic() - t0
        return BuildResult(key, workspace, entry_rel, out_rel, False, 0, "", "", 0, dt, f"TRAP: {exc}")
    except Exception as exc:
        dt = time.monotonic() - t0
        return BuildResult(key, workspace, entry_rel, out_rel, False, 0, "", "", 0, dt, f"EXC: {exc}")

    dt = time.monotonic() - t0
    if res.exit_code != 0:
        diag = _format_failure_stdout(res.stdout)
        return BuildResult(
            key, workspace, entry_rel, out_rel, False, 0, "", "", res.steps, dt, f"exit={res.exit_code}: {diag}"
        )

    out_path = f"/{workspace}/build/{out_rel}"
    out_bytes = disk.read_file(out_path)
    if out_bytes is None:
        return BuildResult(key, workspace, entry_rel, out_rel, False, 0, "", "", res.steps, dt, f"missing {out_path}")

    err = _validate_artifact(out_rel, out_bytes)
    if err is not None:
        return BuildResult(key, workspace, entry_rel, out_rel, False, len(out_bytes), "", "", res.steps, dt, err)

    sha12 = hashlib.sha256(out_bytes).hexdigest()[:12]
    host_cmp = _compare_host_artifact(workspace, out_rel, out_bytes)
    return BuildResult(
        key,
        workspace,
        entry_rel,
        out_rel,
        True,
        len(out_bytes),
        sha12,
        host_cmp,
        res.steps,
        dt,
        "",
        out_bytes=out_bytes if return_bytes else None,
    )


def _worker_compile(args: tuple[str, str, str, dict[str, bytes], bool]) -> BuildResult:
    workspace, entry_rel, out_rel, precursor_files, return_bytes = args
    ws_tree = _get_workspace_tree(workspace)
    return _compile_one(
        workspace,
        entry_rel,
        out_rel,
        _W_MWC,
        _W_MWA,
        _W_RM,
        _W_ERRORS,
        _W_DOS_LIB,
        ws_tree,
        precursor_files,
        return_bytes=return_bytes,
    )


def _run_selfhost(
    mwc1: bytes,
    mwa1: bytes,
    rm_bytes: bytes,
    errors_bytes: bytes,
    dos_lib: dict[str, bytes],
    o32_tree: dict[str, bytes],
) -> tuple[bool, bytes | None, bytes | None]:
    print("=== Stage 1 -> Stage 2 -> Stage 3 Bit-for-Bit Self-Hosting (/o32 + /dos/lib) ===", flush=True)
    print(f"Stage 1 (mwc.py --opt size): mwa1={len(mwa1)} B, mwc1={len(mwc1)} B", flush=True)

    r_a2 = _compile_one(
        "o32", "midway/mwa/main.mw", "midway/mwa/mwa.oex",
        mwc1, mwa1, rm_bytes, errors_bytes, dos_lib, o32_tree, return_bytes=True,
    )
    print(
        f"[{'PASS' if r_a2.ok else 'FAIL'}] Stage 2 mwa2.oex: "
        f"{f'{r_a2.size} B (sha256:{r_a2.sha12}, {r_a2.host_cmp}), {r_a2.steps} steps, {r_a2.dt:.1f}s' if r_a2.ok else r_a2.detail}",
        flush=True,
    )

    r_c2 = _compile_one(
        "o32", "midway/mwc/main.mw", "midway/mwc/mwc.oex",
        mwc1, mwa1, rm_bytes, errors_bytes, dos_lib, o32_tree, return_bytes=True,
    )
    print(
        f"[{'PASS' if r_c2.ok else 'FAIL'}] Stage 2 mwc2.oex: "
        f"{f'{r_c2.size} B (sha256:{r_c2.sha12}, {r_c2.host_cmp}), {r_c2.steps} steps, {r_c2.dt:.1f}s' if r_c2.ok else r_c2.detail}",
        flush=True,
    )

    if not (r_a2.ok and r_c2.ok and r_a2.out_bytes is not None and r_c2.out_bytes is not None):
        return False, None, None

    mwa2, mwc2 = r_a2.out_bytes, r_c2.out_bytes

    r_a3 = _compile_one(
        "o32", "midway/mwa/main.mw", "midway/mwa/mwa.oex",
        mwc2, mwa2, rm_bytes, errors_bytes, dos_lib, o32_tree, return_bytes=True,
    )
    print(
        f"[{'PASS' if r_a3.ok else 'FAIL'}] Stage 3 mwa3.oex: "
        f"{f'{r_a3.size} B (sha256:{r_a3.sha12}, {r_a3.host_cmp}), {r_a3.steps} steps, {r_a3.dt:.1f}s' if r_a3.ok else r_a3.detail}",
        flush=True,
    )

    r_c3 = _compile_one(
        "o32", "midway/mwc/main.mw", "midway/mwc/mwc.oex",
        mwc2, mwa2, rm_bytes, errors_bytes, dos_lib, o32_tree, return_bytes=True,
    )
    print(
        f"[{'PASS' if r_c3.ok else 'FAIL'}] Stage 3 mwc3.oex: "
        f"{f'{r_c3.size} B (sha256:{r_c3.sha12}, {r_c3.host_cmp}), {r_c3.steps} steps, {r_c3.dt:.1f}s' if r_c3.ok else r_c3.detail}",
        flush=True,
    )

    if not (r_a3.ok and r_c3.ok and r_a3.out_bytes is not None and r_c3.out_bytes is not None):
        return False, mwc2, mwa2

    eq_a = (mwa2 == r_a3.out_bytes)
    eq_c = (mwc2 == r_c3.out_bytes)
    print(f"[{'PASS' if eq_a else 'FAIL'}] mwa2 == mwa3 bit-for-bit ({len(mwa2)} B vs {len(r_a3.out_bytes)} B)", flush=True)
    print(f"[{'PASS' if eq_c else 'FAIL'}] mwc2 == mwc3 bit-for-bit ({len(mwc2)} B vs {len(r_c3.out_bytes)} B)", flush=True)
    return (eq_a and eq_c), mwc2, mwa2


def _select_targets(all_targets: list[Target], substr: str | None) -> list[Target]:
    if not substr:
        return all_targets
    by_key = {t.key: t for t in all_targets}
    selected: set[str] = {
        t.key for t in all_targets if substr in t.key or substr in t.entry_rel
    }
    # Pull in any transitive precursors required by selected targets.
    queue = list(selected)
    while queue:
        k = queue.pop()
        for pre in by_key[k].precursors:
            if pre not in selected:
                selected.add(pre)
                queue.append(pre)
    return [t for t in all_targets if t.key in selected]


def main(argv: list[str] | None = None) -> int:
    default_jobs = min(os.cpu_count() or 4, 8)
    parser = argparse.ArgumentParser(
        description="Stage 1->2->3 self-hosting & steady-state native build-all gate in DosSim."
    )
    parser.add_argument("--only", choices=("selfhost", "targets"), default=None)
    parser.add_argument("--filter", default=None, help="Compile only targets matching SUBSTR (plus precursors)")
    parser.add_argument("--jobs", "-j", type=int, default=default_jobs, help=f"Parallel workers (default: {default_jobs})")
    args = parser.parse_args(argv)

    t_all = time.monotonic()
    mwc1 = MWC_OEX.read_bytes()
    mwa1 = MWA_OEX.read_bytes()
    rm_bytes = RM_OEX.read_bytes()
    errors_bytes = ERRORS_TXT.read_bytes().replace(b"\r\n", b"\n")

    failed = 0
    active_mwc = mwc1
    active_mwa = mwa1
    compiler_label = "Stage 1 mwc1/mwa1 (mwc.py)"

    if args.only in (None, "selfhost"):
        dos_lib = _load_dos_lib_tree()
        o32_tree = _load_workspace_tree(O32_ROOT, "/o32")
        ok_sh, mwc2, mwa2 = _run_selfhost(mwc1, mwa1, rm_bytes, errors_bytes, dos_lib, o32_tree)
        if not ok_sh:
            failed += 1
            if args.only is None:
                print("\nAborting target sweep because self-hosting failed.", flush=True)
                return 1
        elif mwc2 is not None and mwa2 is not None:
            active_mwc = mwc2
            active_mwa = mwa2
            compiler_label = "steady-state Stage 2 mwc2/mwa2"

    if args.only in (None, "targets"):
        all_targets = discover_targets()
        targets = _select_targets(all_targets, args.filter)
        waves = _topo_waves(targets)
        needed_as_precursor: set[str] = {pre for t in targets for pre in t.precursors}

        print(
            f"\n=== Native Build-All ({len(targets)} targets in {len(waves)} wave(s), "
            f"{args.jobs} workers, {compiler_label}) ===",
            flush=True,
        )

        produced_precursors: dict[str, bytes] = {}
        results_by_key: dict[str, BuildResult] = {}
        t_sweep = time.monotonic()

        with ProcessPoolExecutor(
            max_workers=max(1, args.jobs),
            initializer=_init_worker,
            initargs=(active_mwc, active_mwa, rm_bytes, errors_bytes),
        ) as pool:
            for wave_idx, wave in enumerate(waves):
                if len(waves) > 1:
                    print(f"--- Wave {wave_idx} ({len(wave)} target(s)) ---", flush=True)
                futs = {}
                for t in wave:
                    pre_files: dict[str, bytes] = {}
                    missing_pre: list[str] = []
                    for pre_key in t.precursors:
                        if pre_key in produced_precursors:
                            pre_ws, pre_out = pre_key.split("/", 1)
                            pre_files[f"/{pre_ws}/build/{pre_out}"] = produced_precursors[pre_key]
                        else:
                            missing_pre.append(pre_key)
                    if missing_pre:
                        r = BuildResult(
                            t.key, t.workspace, t.entry_rel, t.out_rel,
                            False, 0, "", "", 0, 0.0,
                            f"skipped: precursor failed ({', '.join(missing_pre)})",
                        )
                        results_by_key[t.key] = r
                        print(f"[FAIL] {t.key:42s}  {r.detail}", flush=True)
                        continue
                    fut = pool.submit(
                        _worker_compile,
                        (t.workspace, t.entry_rel, t.out_rel, pre_files, t.key in needed_as_precursor),
                    )
                    futs[fut] = t

                for fut in as_completed(futs):
                    r = fut.result()
                    results_by_key[r.key] = r
                    if r.ok and r.key in needed_as_precursor and r.out_bytes is not None:
                        produced_precursors[r.key] = r.out_bytes
                    if r.ok:
                        print(
                            f"[PASS] {r.key:42s} {r.size:7d} B  {r.host_cmp:12s}  {r.dt:5.1f}s",
                            flush=True,
                        )
                    else:
                        print(
                            f"[FAIL] {r.key:42s}  ({r.dt:4.1f}s)  {r.detail}",
                            flush=True,
                        )

        ordered = [results_by_key[t.key] for t in sorted(targets, key=lambda x: x.key)]
        passed = [r for r in ordered if r.ok]
        failed_list = [r for r in ordered if not r.ok]
        sweep_dt = time.monotonic() - t_sweep

        print("\n================ NATIVE BUILD-ALL SUMMARY ================")
        print(f"Compiler : {compiler_label}")
        print(f"Passed   : {len(passed)}/{len(ordered)} targets in {sweep_dt:.1f}s (total {time.monotonic() - t_all:.1f}s)")
        eq_host = sum(1 for r in passed if r.host_cmp == "=host")
        diff_host = [r for r in passed if r.host_cmp.startswith("diff")]
        print(f"Host cmp : {eq_host} bit-identical, {len(diff_host)} diff, {len(passed) - eq_host - len(diff_host)} no-host")
        if diff_host:
            print("Host diffs (informational):")
            for r in diff_host:
                print(f"  - {r.key:42s} {r.size:7d} B  {r.host_cmp}")
        if failed_list:
            print(f"Failures ({len(failed_list)}):")
            for r in failed_list:
                print(f"  - {r.key:42s}  {r.detail}")
            failed += len(failed_list)

    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
