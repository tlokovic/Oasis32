#!/usr/bin/env python3
"""Host-side `.cq` command-queue script runner for Oasis32.

Mirrors Oasis32 DOS's `.cq` execution semantics on the host:
  - Leading `//` paths resolve relative to the nearest enclosing directory
    containing a regular file named `ROOT` (subdirectories named `ROOT` are
    ignored; `..` escaping above `ROOT` is an error).
  - Blank/whitespace-only lines and `#` comment lines are skipped.
  - Invoking a `.cq` script (takes no arguments) prepends:
        cd "<script_dir>"
        <script lines>
        cd "<prev_cwd>"
    ahead of any remaining queued commands, so `./` and `//` paths always
    resolve relative to the script's directory and nested `.cq` scripts
    compose as a directory stack.
  - Any non-zero exit code immediately aborts the remaining queue (fail-fast)
    and leaves `cwd` in the failing script's directory.

Supported command vocabulary:
  - Built-ins: `cd`, `pwd`, `echo`, `ls`, `cat`, `mkdir`, `rmdir`, `touch`,
               `rm [-r]`, `cp`, `mv`
  - Nested `.cq` scripts (any command ending in `.cq`)
  - Midway compilers: `mwc` (`midway/python/mwc.py`),
                      `mwa` (`midway/python/mwa.py`)

Usage:
  python tools/run_cq.py [-q] [-n] <script.cq>
"""

from __future__ import annotations

import argparse
import os
import shlex
import shutil
import subprocess
import sys
from collections import deque
from pathlib import Path
from typing import TextIO

MAX_QUEUE_STEPS = 10_000
OEX_MAX_STEPS = 5_000_000_000
SIM_USER_SECTORS = 65_536  # 32 MB virtual OAFS volume for workspace + build/
SIM_TEXT_EXTS = frozenset({
    ".mw", ".txt", ".mwtest", ".ittytest", ".script", ".cq", ".manifest",
})

# Authoritative registry of host-side Python mirrors of Oasis32 CLI commands
# (paths relative to repo root). Midway tools live in `midway/python/`;
# other Oasis32 CLI mirrors live in `tools/oasis_cli/` (plus existing `pack`/`unpack`).
OASIS_CLI_REGISTRY: dict[str, tuple[str, ...]] = {
    "mwc":        ("host", "midway", "python", "mwc.py"),
    "mwa":        ("host", "midway", "python", "mwa.py"),
    "bin_to_uf2": ("host", "tools", "oasis_cli", "bin_to_uf2.py"),
    "mkdos":      ("host", "tools", "oasis_cli", "mkdos.py"),
    "pack":       ("host", "tools", "oasis32_pack.py"),
    "unpack":     ("host", "tools", "oasis32_unpack.py"),
}


class CqError(Exception):
    """Raised on path-resolution, syntax, or command-dispatch failure."""


def find_root(start_dir: Path) -> Path | None:
    """Walk upward from `start_dir` for a directory containing a regular `ROOT` file."""
    cur = start_dir.resolve()
    while True:
        tag = cur / "ROOT"
        if tag.is_file():
            return cur
        parent = cur.parent
        if parent == cur:
            return None
        cur = parent


def is_root_relative(raw: str) -> bool:
    return raw in ("^", "%", "$") or raw.startswith(("^/", "%/", "$/"))


def resolve_path(cwd: Path, raw: str) -> Path:
    """Resolve `raw` (relative, `^`/`%`/`$` workspace-anchored, or absolute) against `cwd`."""
    if not raw:
        raise CqError("Invalid path or argument.")

    if is_root_relative(raw):
        root = find_root(cwd)
        if root is None:
            raise CqError("No enclosing ROOT found.")
        anchor = raw[0]
        if anchor == "^":
            parts: list[str] = []
        else:
            try:
                rel_parts = list(cwd.resolve().relative_to(root).parts)
            except ValueError as exc:
                raise CqError("No enclosing ROOT found.") from exc
            src_parts = rel_parts[1:] if (rel_parts and rel_parts[0] == "build") else rel_parts
            parts = (["build"] + src_parts) if anchor == "%" else list(src_parts)
        tail = raw[1:].lstrip("/")
        if tail and tail != ".":
            for comp in tail.split("/"):
                if not comp or comp == ".":
                    continue
                if comp == "..":
                    if not parts:
                        raise CqError("Path escapes ROOT.")
                    parts.pop()
                else:
                    parts.append(comp)
        return root.joinpath(*parts) if parts else root

    p = Path(raw)
    if p.is_absolute():
        return p.resolve()
    return (cwd / p).resolve()


def _parse_cq_lines(text: str) -> list[str]:
    """Return non-empty, non-comment lines from `.cq` script text."""
    out: list[str] = []
    for raw_line in text.splitlines():
        line = raw_line.rstrip("\r")
        stripped = line.lstrip(" \t")
        if not stripped or stripped.startswith("#"):
            continue
        out.append(line)
    return out


def _find_midway_tool(repo_root: Path, names: tuple[str, ...]) -> Path | None:
    py_dir = repo_root / "host" / "midway" / "python"
    for name in names:
        cand = py_dir / name
        if cand.is_file():
            return cand
    return None


def _quote_cd(path: Path) -> str:
    # Escape backslashes and double quotes for shlex POSIX parsing
    escaped = str(path).replace("\\", "\\\\").replace('"', '\\"')
    return f'cd "{escaped}"'


class CqRunner:
    """Executes `.cq` command queues on the host."""

    def __init__(
        self,
        *,
        repo_root: Path | None = None,
        cwd: Path | None = None,
        quiet: bool = False,
        dry_run: bool = False,
        stdout: TextIO | None = None,
        stderr: TextIO | None = None,
    ) -> None:
        self.repo_root = (repo_root or Path(__file__).resolve().parents[2]).resolve()
        self.initial_cwd = (cwd or Path.cwd()).resolve()
        self.cwd = self.initial_cwd
        self.quiet = quiet
        self.dry_run = dry_run
        self.stdout = stdout or sys.stdout
        self.stderr = stderr or sys.stderr
        self.queue: deque[str] = deque()
        # Persistent VirtualOafsDisk state (lazy-initialized on first .oex run)
        self._sim_disk: object | None = None
        self._sim_mounts: dict[Path, str] = {}
        self._sim_host_mtimes: dict[str, tuple[int, int]] = {}

    def _collect_host_tree(self, host_root: Path, virt_prefix: str) -> dict[str, tuple[Path, tuple[int, int]]]:
        """Collect all OAFS-legal host files under `host_root` with `(mtime_ns, size)`."""
        out: dict[str, tuple[Path, tuple[int, int]]] = {}
        if not host_root.is_dir():
            return out
        for p in host_root.rglob("*"):
            if not p.is_file():
                continue
            rel_parts = p.relative_to(host_root).parts
            if any(part.startswith(".") or part == "__pycache__" or len(part) > 47 for part in rel_parts):
                continue
            try:
                st = p.stat()
            except OSError:
                continue
            vpath = f"{virt_prefix}/{'/'.join(rel_parts)}"
            out[vpath] = (p, (st.st_mtime_ns, st.st_size))
        return out

    @staticmethod
    def _read_sim_bytes(p: Path) -> bytes:
        data = p.read_bytes()
        if p.suffix.lower() in SIM_TEXT_EXTS:
            data = data.replace(b"\r\n", b"\n")
        return data

    def _ensure_sim_disk(self, oex_path: Path) -> tuple[object, str]:
        """Ensure persistent `VirtualOafsDisk` has up-to-date host workspace files.

        Returns `(disk, virt_cwd)` while preserving `/tmp`, `/bin`, `/lib`, and
        any files written by earlier `.oex` executions in this `CqRunner`.
        """
        tools_dir = str(Path(__file__).resolve().parent)
        midway_py = str(self.repo_root / "host" / "midway" / "python")
        for d in (tools_dir, midway_py):
            if d not in sys.path:
                sys.path.insert(0, d)
        from dos_sim import VirtualOafsDisk

        ws_root = find_root(self.cwd) or find_root(oex_path.parent)
        if ws_root is not None:
            virt_prefix = self._sim_mounts.get(ws_root)
            if virt_prefix is None:
                virt_prefix = f"/{ws_root.name}"
                self._sim_mounts[ws_root] = virt_prefix
            try:
                rel_cwd = self.cwd.resolve().relative_to(ws_root).as_posix()
                virt_cwd = virt_prefix if rel_cwd == "." else f"{virt_prefix}/{rel_cwd}"
            except ValueError:
                virt_cwd = virt_prefix
            host_files = self._collect_host_tree(ws_root, virt_prefix)
        else:
            mount_root = oex_path.parent.resolve()
            virt_prefix = self._sim_mounts.get(mount_root, "/work")
            self._sim_mounts[mount_root] = virt_prefix
            virt_cwd = virt_prefix
            host_files = self._collect_host_tree(mount_root, virt_prefix)

        if self._sim_disk is None:
            disk = VirtualOafsDisk(user_sectors=SIM_USER_SECTORS)
            init_files: dict[str, bytes] = {}
            # Populate installed `/dos/lib/...` and `/dos/lib/midway/errors.txt` when present.
            o32_lib = self.repo_root / "o32" / "lib"
            if o32_lib.is_dir():
                for vpath, (hp, _sig) in self._collect_host_tree(o32_lib, "/dos/lib").items():
                    init_files[vpath] = self._read_sim_bytes(hp)
            err_txt = self.repo_root / "o32" / "midway" / "errors.txt"
            if err_txt.is_file():
                init_files["/dos/lib/midway/errors.txt"] = self._read_sim_bytes(err_txt)
            # Populate installed `/lib/itty/*.imod` when built under `ws/build/itty/bindings/`.
            imod_dir = self.repo_root / "ws" / "build" / "itty" / "bindings"
            if imod_dir.is_dir():
                for hp in sorted(imod_dir.glob("*.imod")):
                    st = hp.stat()
                    vpath = f"/lib/itty/{hp.name}"
                    init_files[vpath] = hp.read_bytes()
                    self._sim_host_mtimes[vpath] = (st.st_mtime_ns, st.st_size)
            for vpath, (hp, sig) in host_files.items():
                init_files[vpath] = self._read_sim_bytes(hp)
                self._sim_host_mtimes[vpath] = sig
            disk.format_user_volume(files=init_files, dirs=["/tmp", "/bin", "/lib"])
            self._sim_disk = disk
            return disk, virt_cwd

        # Incrementally overlay any newly created or modified host files without
        # wiping `/tmp`, `/bin`, `/lib`, or files written by prior `.oex` runs.
        disk = self._sim_disk
        dirty: dict[str, Path] = {}
        for vpath, (hp, sig) in host_files.items():
            if self._sim_host_mtimes.get(vpath) != sig:
                dirty[vpath] = hp
        imod_dir = self.repo_root / "ws" / "build" / "itty" / "bindings"
        if imod_dir.is_dir():
            for hp in sorted(imod_dir.glob("*.imod")):
                st = hp.stat()
                sig = (st.st_mtime_ns, st.st_size)
                vpath = f"/lib/itty/{hp.name}"
                if self._sim_host_mtimes.get(vpath) != sig:
                    dirty[vpath] = hp
                    host_files[vpath] = (hp, sig)
        if dirty:
            cur_files, cur_dirs = disk.snapshot_user_volume()  # type: ignore[attr-defined]
            for vpath, hp in dirty.items():
                cur_files[vpath] = self._read_sim_bytes(hp)
                self._sim_host_mtimes[vpath] = host_files[vpath][1]
            disk.format_user_volume(files=cur_files, dirs=cur_dirs)  # type: ignore[attr-defined]
        return disk, virt_cwd

    def _expand_cq(self, script_path: Path) -> None:
        if not script_path.is_file():
            raise CqError(f"Not found: {script_path}")
        try:
            text = script_path.read_text(encoding="cp437")
        except OSError as exc:
            raise CqError(f"Failed to read {script_path}: {exc}") from exc

        script_dir = script_path.parent.resolve()
        lines = _parse_cq_lines(text)
        block = [_quote_cd(script_dir), *lines, _quote_cd(self.cwd)]
        # Prepend in reverse so block[0] is popped first
        for item in reversed(block):
            self.queue.appendleft(item)

    def _run_oasis_cli(self, script_parts: tuple[str, ...], args: list[str]) -> int:
        tool_path = self.repo_root.joinpath(*script_parts)
        if not tool_path.is_file():
            self.stderr.write(f"error: Oasis32 CLI mirror not found ({tool_path})\n")
            return 1

        resolved_args: list[str] = []
        for a in args:
            if a.startswith("-"):
                resolved_args.append(a)
            elif is_root_relative(a) or a.startswith("./") or a.startswith("../"):
                resolved_args.append(str(resolve_path(self.cwd, a)))
            else:
                resolved_args.append(a)

        cmd = [sys.executable, str(tool_path), *resolved_args]
        if self.dry_run:
            return 0
        proc = subprocess.run(cmd, cwd=str(self.cwd))
        return proc.returncode

    def _run_oex(self, oex_path: Path, args: list[str]) -> int:
        """Execute an OAEX `.oex` binary in the runner's persistent `DosSim`."""
        if self.dry_run:
            return 0
        if not oex_path.is_file():
            self.stderr.write(f"Not found: {oex_path}\n")
            return 1

        disk, virt_cwd = self._ensure_sim_disk(oex_path)
        from dos_sim import DosSim
        from rv32_sim import SimTrap

        sim = DosSim(disk, cwd=virt_cwd)  # type: ignore[arg-type]
        try:
            res = sim.run_oex(oex_path, [oex_path.stem, *args], max_steps=OEX_MAX_STEPS)
        except ValueError as exc:
            self.stderr.write(f"Invalid executable ({exc}): {oex_path}\n")
            return 1
        except SimTrap as exc:
            self.stderr.write(f"RV32 trap in {oex_path.name}: {exc}\n")
            return 1

        if res.stdout:
            self.stdout.write(res.stdout)
        return 0 if res.exit_code == 0 else (res.exit_code & 0xFF or 1)

    def _dispatch_line(self, line: str) -> int:
        try:
            tokens = shlex.split(line, posix=True)
        except ValueError as exc:
            self.stderr.write(f"Syntax error: {exc}\n")
            return 1
        if not tokens:
            return 0

        cmd, args = tokens[0], tokens[1:]

        # Nested `.cq` script
        if cmd.endswith(".cq"):
            if args:
                self.stderr.write("Usage: <script.cq> (scripts take no arguments)\n")
                return 1
            script_path = resolve_path(self.cwd, cmd)
            self._expand_cq(script_path)
            return 0

        # Explicit `.oex` DOS executable (headless Tier-1 RV32 sim)
        if cmd.endswith(".oex"):
            oex_path = resolve_path(self.cwd, cmd)
            return self._run_oex(oex_path, args)

        if cmd == "cd":
            if len(args) > 1:
                self.stderr.write("Usage: cd [path]\n")
                return 1
            target = self.initial_cwd if not args else resolve_path(self.cwd, args[0])
            if not self.dry_run:
                if not target.exists():
                    self.stderr.write("Not found.\n")
                    return 1
                if not target.is_dir():
                    self.stderr.write("Not a directory.\n")
                    return 1
            self.cwd = target
            return 0

        if cmd == "pwd":
            self.stdout.write(f"{self.cwd}\n")
            return 0

        if cmd == "echo":
            self.stdout.write(" ".join(args) + "\n")
            return 0

        if cmd == "ls":
            if len(args) > 1:
                self.stderr.write("Usage: ls [path]\n")
                return 1
            target = self.cwd if not args else resolve_path(self.cwd, args[0])
            if self.dry_run:
                return 0
            if not target.exists():
                self.stderr.write("Not found.\n")
                return 1
            if target.is_dir():
                for entry in sorted(target.iterdir(), key=lambda p: p.name):
                    suffix = "/" if entry.is_dir() else ""
                    self.stdout.write(f"{entry.name}{suffix}\n")
            else:
                self.stdout.write(f"{target.name}\n")
            return 0

        if cmd == "cat":
            if not args:
                self.stderr.write("Usage: cat <path ...>\n")
                return 1
            paths = [resolve_path(self.cwd, a) for a in args]
            if self.dry_run:
                return 0
            for p in paths:
                if not p.is_file():
                    self.stderr.write(f"Not found: {p}\n")
                    return 1
                self.stdout.write(p.read_text(encoding="cp437", errors="replace"))
            return 0

        if cmd == "mkdir":
            if len(args) != 1:
                self.stderr.write("Usage: mkdir <path>\n")
                return 1
            target = resolve_path(self.cwd, args[0])
            if self.dry_run:
                return 0
            target.mkdir(parents=False, exist_ok=False)
            return 0

        if cmd == "rmdir":
            if len(args) != 1:
                self.stderr.write("Usage: rmdir <path>\n")
                return 1
            target = resolve_path(self.cwd, args[0])
            if self.dry_run:
                return 0
            target.rmdir()
            return 0

        if cmd == "touch":
            if len(args) < 1 or len(args) > 2:
                self.stderr.write("Usage: touch <path> [content]\n")
                return 1
            target = resolve_path(self.cwd, args[0])
            if self.dry_run:
                return 0
            if len(args) == 2:
                target.write_bytes(args[1].encode("cp437"))
            elif not target.exists():
                target.write_bytes(b"")
            return 0

        if cmd == "rm":
            recursive = False
            rest = list(args)
            if rest and rest[0] == "-r":
                recursive = True
                rest = rest[1:]
            if not rest:
                self.stderr.write("Usage: rm [-r] <path ...>\n")
                return 1
            targets = [resolve_path(self.cwd, a) for a in rest]
            if self.dry_run:
                return 0
            for t in targets:
                if not t.exists():
                    self.stderr.write(f"Not found: {t}\n")
                    return 1
                if t.is_dir():
                    if not recursive:
                        self.stderr.write(f"Is a directory: {t}\n")
                        return 1
                    shutil.rmtree(t)
                else:
                    t.unlink()
            return 0

        if cmd == "cp":
            if len(args) != 2:
                self.stderr.write("Usage: cp <src> <dst>\n")
                return 1
            src = resolve_path(self.cwd, args[0])
            dst = resolve_path(self.cwd, args[1])
            if self.dry_run:
                return 0
            if dst.is_dir():
                dst = dst / src.name
            if src.is_dir():
                shutil.copytree(src, dst)
            else:
                shutil.copy2(src, dst)
            return 0

        if cmd == "mv":
            if len(args) != 2:
                self.stderr.write("Usage: mv <src> <dst>\n")
                return 1
            src = resolve_path(self.cwd, args[0])
            dst = resolve_path(self.cwd, args[1])
            if self.dry_run:
                return 0
            if dst.is_dir():
                dst = dst / src.name
            shutil.move(str(src), str(dst))
            return 0

        if cmd in OASIS_CLI_REGISTRY:
            return self._run_oasis_cli(OASIS_CLI_REGISTRY[cmd], args)

        # Basename `.oex` or `.cq` invocation (matches Oasis32 DOS `.oex` -> `.cq` order)
        if not cmd.endswith(".oex") and not cmd.endswith(".cq"):
            cand_oex = resolve_path(self.cwd, cmd + ".oex")
            if cand_oex.is_file():
                return self._run_oex(cand_oex, args)
            cand_cq = resolve_path(self.cwd, cmd + ".cq")
            if cand_cq.is_file():
                if args:
                    self.stderr.write("Usage: <script.cq> (scripts take no arguments)\n")
                    return 1
                self._expand_cq(cand_cq)
                return 0

        self.stderr.write(f"Unknown command: {cmd}\n")
        return 1

    def run_file(self, script_arg: str) -> int:
        """Expand and run `script_arg` (a `.cq` file) until queue empties or fails."""
        try:
            script_path = resolve_path(self.cwd, script_arg)
            self._expand_cq(script_path)
        except CqError as exc:
            self.stderr.write(f"{exc}\n")
            return 1

        steps = 0
        while self.queue:
            steps += 1
            if steps > MAX_QUEUE_STEPS:
                self.stderr.write("Command queue error: step limit exceeded (possible cycle).\n")
                self.queue.clear()
                return 1

            line = self.queue.popleft()
            if not self.quiet:
                self.stdout.write(f"> {line}\n")
            try:
                rc = self._dispatch_line(line)
            except (CqError, OSError) as exc:
                self.stderr.write(f"{exc}\n")
                self.queue.clear()
                return 1
            if rc != 0:
                self.queue.clear()
                return rc

        return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Run an Oasis32 `.cq` command-queue script on the host."
    )
    parser.add_argument("script", help="Path to `.cq` script (supports `//` ROOT paths)")
    parser.add_argument("-q", "--quiet", action="store_true", help="Do not echo executed commands")
    parser.add_argument(
        "-n",
        "--dry-run",
        action="store_true",
        help="Expand `.cq` scripts and print commands without executing side effects",
    )
    args = parser.parse_args(argv)

    runner = CqRunner(quiet=args.quiet, dry_run=args.dry_run)
    return runner.run_file(args.script)


if __name__ == "__main__":
    raise SystemExit(main())
