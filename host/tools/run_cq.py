#!/usr/bin/env python3
"""Host-side `.cq` command-queue script runner for Oasis32.

Supports two explicit, non-overlapping execution modes:
  1. Host mode (default):
     Operates strictly against the real host filesystem using host built-ins
     (`cd`, `pwd`, `echo`, `ls`, `cat`, `mkdir [-p]`, `rmdir`, `touch`,
     `rm [-r]`, `cp`, `mv`), nested `.cq` scripts, and host Python CLI mirrors
     (`mwc`, `mwa`, `bin_to_uf2`, `mkdos`, `pack`, `unpack`). Rejects `.oex`
     executables cleanly (re-run with `--emu`).
  2. Emulated mode (`--emu`):
     Initializes a `VirtualOafsDisk` upfront (seeded with `/dos/bin/*.oex`,
     `/dos/lib/*`, and the target workspace tree) and runs the entire `.cq`
     script inside `DosSim` with zero host filesystem writes.

Both modes honor Oasis32 `.cq` semantics:
  - `^`, `%`, `$` paths anchor at the nearest enclosing `ROOT` tag file.
  - Blank/whitespace-only lines and `#` comment lines are skipped.
  - Invoking a `.cq` script (takes no arguments) prepends:
        cd "<script_dir>"
        <script lines>
        cd "<prev_cwd>"
    ahead of any remaining queued commands.
  - Any non-zero exit code immediately aborts the remaining queue (fail-fast)
    and leaves `cwd` in the failing script's directory.

Usage:
  python host/tools/run_cq.py [--emu] [-q] [-n] <script.cq>
"""

from __future__ import annotations

import argparse
import posixpath
import re
import shlex
import shutil
import subprocess
import sys
from collections import deque
from pathlib import Path
from typing import TextIO

_RE_CQ_OUTPUT = re.compile(r'^\s*#\s*@output\s+"([^"]+)"\s*$')
_RE_CQ_INPUT = re.compile(r'^\s*#\s*@input\s+"([^"]+)"\s*$')

MAX_QUEUE_STEPS = 10_000
OEX_MAX_STEPS = 5_000_000_000
SIM_USER_SECTORS = 65_536  # 32 MiB virtual OAFS volume for workspace + build/
SIM_TEXT_EXTS = frozenset({
    ".mw", ".txt", ".mwtest", ".ittytest", ".script", ".cq", ".manifest",
})

# Authoritative registry of host-side Python mirrors of Oasis32 CLI commands
# (paths relative to repo root).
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


def _virt_find_root(disk: object, start_dir: str) -> str | None:
    """Walk upward on `VirtualOafsDisk` for a directory containing a regular `ROOT` file."""
    cur = posixpath.normpath(start_dir or "/")
    if not cur.startswith("/"):
        cur = "/" + cur
    while True:
        cand = "/ROOT" if cur == "/" else f"{cur}/ROOT"
        if disk.read_file(cand) is not None:  # type: ignore[attr-defined]
            return cur
        if cur == "/":
            return None
        cur = posixpath.dirname(cur) or "/"


def _virt_resolve_path(disk: object, virt_cwd: str, raw: str) -> str:
    """Resolve `raw` (relative, `^`/`%`/`$`, or absolute) on `VirtualOafsDisk`."""
    if not raw:
        raise CqError("Invalid path or argument.")

    cwd_norm = posixpath.normpath(virt_cwd or "/")
    if not cwd_norm.startswith("/"):
        cwd_norm = "/" + cwd_norm

    if is_root_relative(raw):
        root = _virt_find_root(disk, cwd_norm)
        if root is None:
            raise CqError("No enclosing ROOT found.")
        anchor = raw[0]
        if anchor == "^":
            parts: list[str] = []
        else:
            root_parts = [p for p in root.split("/") if p]
            cwd_parts = [p for p in cwd_norm.split("/") if p]
            if cwd_parts[: len(root_parts)] != root_parts:
                raise CqError("No enclosing ROOT found.")
            rel_parts = cwd_parts[len(root_parts) :]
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
        root_prefix = "" if root == "/" else root
        return (root_prefix + "/" + "/".join(parts)) if parts else (root or "/")

    if raw.startswith("/"):
        return posixpath.normpath(raw)
    joined = posixpath.join(cwd_norm, raw)
    return posixpath.normpath(joined)


def _parse_cq_io_headers(text: str) -> tuple[list[str], list[str]]:
    """Return `(outputs, inputs)` from leading `# @output` / `# @input` headers."""
    outputs: list[str] = []
    inputs: list[str] = []
    for raw_line in text.splitlines():
        stripped = raw_line.strip()
        if not stripped:
            continue
        if not stripped.startswith("#"):
            break
        mo = _RE_CQ_OUTPUT.match(raw_line)
        if mo:
            outputs.append(mo.group(1))
            continue
        mi = _RE_CQ_INPUT.match(raw_line)
        if mi:
            inputs.append(mi.group(1))
    return outputs, inputs


def _cq_is_up_to_date(script_path: Path, text: str) -> bool:
    """Return True iff `.cq` declares both `# @output` and `# @input` and all outputs are newer."""
    raw_outs, raw_ins = _parse_cq_io_headers(text)
    if not raw_outs or not raw_ins:
        return False
    script_dir = script_path.parent.resolve()
    try:
        min_out_ns: int | None = None
        for ro in raw_outs:
            p = resolve_path(script_dir, ro)
            ns = p.stat().st_mtime_ns
            if min_out_ns is None or ns < min_out_ns:
                min_out_ns = ns
        assert min_out_ns is not None
        max_in_ns = script_path.stat().st_mtime_ns
        if max_in_ns >= min_out_ns:
            return False
        for ri in raw_ins:
            p = resolve_path(script_dir, ri)
            ns = p.stat().st_mtime_ns
            if ns >= min_out_ns:
                return False
            if ns > max_in_ns:
                max_in_ns = ns
        return min_out_ns > max_in_ns
    except (CqError, OSError):
        return False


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


def _quote_cd(path: Path | str) -> str:
    escaped = str(path).replace("\\", "\\\\").replace('"', '\\"')
    return f'cd "{escaped}"'


class CqRunner:
    """Executes `.cq` command queues in either host mode (default) or `--emu` mode."""

    def __init__(
        self,
        *,
        repo_root: Path | None = None,
        cwd: Path | None = None,
        emu: bool = False,
        quiet: bool = False,
        dry_run: bool = False,
        force: bool = False,
        stdout: TextIO | None = None,
        stderr: TextIO | None = None,
    ) -> None:
        self.repo_root = (repo_root or Path(__file__).resolve().parents[2]).resolve()
        self.initial_cwd = (cwd or Path.cwd()).resolve()
        self.cwd = self.initial_cwd
        self.emu = emu
        self.quiet = quiet
        self.dry_run = dry_run
        self.force = force
        self.stdout = stdout or sys.stdout
        self.stderr = stderr or sys.stderr
        self.queue: deque[str] = deque()

        # Emulated-mode state (initialized upfront in `run_file` when `emu=True`)
        self._emu_disk: object | None = None
        self._emu_cwd: str = "/"
        self._emu_initial_cwd: str = "/"

    @staticmethod
    def _read_sim_bytes(p: Path) -> bytes:
        data = p.read_bytes()
        if p.suffix.lower() in SIM_TEXT_EXTS:
            data = data.replace(b"\r\n", b"\n")
        return data

    def _collect_host_tree(
        self,
        host_root: Path,
        virt_prefix: str,
        *,
        skip_build: bool = False,
    ) -> dict[str, bytes]:
        """Read all OAFS-legal host files under `host_root` into a virtual path map."""
        out: dict[str, bytes] = {}
        if not host_root.is_dir():
            return out
        for p in sorted(host_root.rglob("*")):
            if not p.is_file():
                continue
            rel_parts = p.relative_to(host_root).parts
            if skip_build and "build" in rel_parts:
                continue
            if any(
                part.startswith(".") or part == "__pycache__" or len(part) > 47
                for part in rel_parts
            ):
                continue
            vpath = f"{virt_prefix}/{'/'.join(rel_parts)}"
            out[vpath] = self._read_sim_bytes(p)
        return out

    def _init_emu_disk(self, entry_script: Path) -> str:
        """Build `VirtualOafsDisk` upfront for `--emu` mode and return virtual entry path."""
        tools_dir = str(Path(__file__).resolve().parent)
        midway_py = str(self.repo_root / "host" / "midway" / "python")
        for d in (tools_dir, midway_py):
            if d not in sys.path:
                sys.path.insert(0, d)
        from dos_sim import VirtualOafsDisk

        disk = VirtualOafsDisk(user_sectors=SIM_USER_SECTORS)
        init_files: dict[str, bytes] = {}

        # 1. Seed `/dos/bin/*.oex` from host-built DOS tools & Midway tools
        tools_build = self.repo_root / "o32" / "build" / "dos" / "tools"
        if tools_build.is_dir():
            for oex in sorted(tools_build.glob("*/*.oex")):
                init_files[f"/dos/bin/{oex.name}"] = oex.read_bytes()
        for mw_tool in ("mwa", "mwc", "mwtest"):
            cand = self.repo_root / "o32" / "build" / "midway" / mw_tool / f"{mw_tool}.oex"
            if cand.is_file():
                init_files[f"/dos/bin/{cand.name}"] = cand.read_bytes()

        # 2. Seed `/dos/lib/...` and `/dos/lib/midway/errors.txt`
        o32_lib = self.repo_root / "o32" / "lib"
        if o32_lib.is_dir():
            init_files.update(self._collect_host_tree(o32_lib, "/dos/lib"))
        err_txt = self.repo_root / "o32" / "midway" / "errors.txt"
        if err_txt.is_file():
            init_files["/dos/lib/midway/errors.txt"] = self._read_sim_bytes(err_txt)

        # 3. Seed `/lib/itty/*.imod` when built under `ws/build/itty/bindings/`
        imod_dir = self.repo_root / "ws" / "build" / "itty" / "bindings"
        if imod_dir.is_dir():
            for hp in sorted(imod_dir.glob("*.imod")):
                init_files[f"/lib/itty/{hp.name}"] = hp.read_bytes()

        # 4. Mount enclosing workspace (or script parent dir) onto the virtual disk
        ws_root = find_root(entry_script.parent) or find_root(self.cwd)
        if ws_root is not None:
            virt_prefix = f"/{ws_root.name}"
            # Exclude host `build/` for repo workspaces (`o32/`, `ws/`) so emulated
            # runs build cleanly inside the sandbox rather than inheriting host artifacts.
            skip_build = ws_root in (
                (self.repo_root / "o32").resolve(),
                (self.repo_root / "ws").resolve(),
            )
            init_files.update(
                self._collect_host_tree(ws_root, virt_prefix, skip_build=skip_build)
            )
            rel_script = entry_script.resolve().relative_to(ws_root).as_posix()
            virt_script = f"{virt_prefix}/{rel_script}"
            try:
                rel_cwd = self.cwd.resolve().relative_to(ws_root).as_posix()
                virt_cwd = virt_prefix if rel_cwd == "." else f"{virt_prefix}/{rel_cwd}"
            except ValueError:
                virt_cwd = virt_prefix
        else:
            mount_root = entry_script.parent.resolve()
            virt_prefix = "/work"
            init_files.update(self._collect_host_tree(mount_root, virt_prefix))
            virt_script = f"{virt_prefix}/{entry_script.name}"
            virt_cwd = virt_prefix

        disk.format_user_volume(files=init_files, dirs=["/tmp", "/bin", "/lib"])
        self._emu_disk = disk
        self._emu_cwd = virt_cwd
        self._emu_initial_cwd = virt_cwd
        return virt_script

    # ------------------------------------------------------------------
    # Host-mode helpers
    # ------------------------------------------------------------------

    def _expand_cq_host(self, script_path: Path) -> None:
        if not script_path.is_file():
            raise CqError(f"Not found: {script_path}")
        try:
            text = script_path.read_text(encoding="cp437")
        except OSError as exc:
            raise CqError(f"Failed to read {script_path}: {exc}") from exc

        if not self.force and not self.dry_run and _cq_is_up_to_date(script_path, text):
            return

        script_dir = script_path.parent.resolve()
        lines = _parse_cq_lines(text)
        block = [_quote_cd(script_dir), *lines, _quote_cd(self.cwd)]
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

    def _dispatch_line_host(self, line: str) -> int:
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
            self._expand_cq_host(script_path)
            return 0

        # Host mode never executes `.oex` binaries
        if cmd.endswith(".oex"):
            self.stderr.write(
                f"error: cannot run .oex executable in host mode (re-run with --emu): {cmd}\n"
            )
            return 1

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
            parents = False
            rest = list(args)
            if rest and rest[0] == "-p":
                parents = True
                rest = rest[1:]
            if len(rest) != 1 or rest[0].startswith("-"):
                self.stderr.write("Usage: mkdir [-p] <path>\n")
                return 1
            target = resolve_path(self.cwd, rest[0])
            if self.dry_run:
                return 0
            if parents and target.is_file():
                self.stderr.write(f"Already exists: {target}\n")
                return 1
            target.mkdir(parents=parents, exist_ok=parents)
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

        # Basename `.cq` invocation (reject `.oex` in host mode)
        cand_oex = resolve_path(self.cwd, cmd + ".oex")
        if cand_oex.is_file():
            self.stderr.write(
                f"error: cannot run .oex executable in host mode (re-run with --emu): {cmd}\n"
            )
            return 1
        cand_cq = resolve_path(self.cwd, cmd + ".cq")
        if cand_cq.is_file():
            if args:
                self.stderr.write("Usage: <script.cq> (scripts take no arguments)\n")
                return 1
            self._expand_cq_host(cand_cq)
            return 0

        self.stderr.write(f"Unknown command: {cmd}\n")
        return 1

    # ------------------------------------------------------------------
    # Emulated-mode (`--emu`) helpers (strictly inside VirtualOafsDisk)
    # ------------------------------------------------------------------

    def _expand_cq_emu(self, virt_script: str) -> None:
        assert self._emu_disk is not None
        raw = self._emu_disk.read_file(virt_script)  # type: ignore[attr-defined]
        if raw is None:
            raise CqError(f"Not found: {virt_script}")
        text = raw.decode("cp437", errors="replace")
        script_dir = posixpath.dirname(virt_script) or "/"
        lines = _parse_cq_lines(text)
        block = [_quote_cd(script_dir), *lines, _quote_cd(self._emu_cwd)]
        for item in reversed(block):
            self.queue.appendleft(item)

    def _run_emu_command(self, virt_cmd: str, args: list[str]) -> int:
        assert self._emu_disk is not None
        if self.dry_run:
            return 0
        from dos_sim import DosSim
        from rv32_sim import SimTrap

        sim = DosSim(self._emu_disk, cwd=self._emu_cwd)  # type: ignore[arg-type]
        cmd_line = " ".join(shlex.quote(tok) for tok in [virt_cmd, *args])
        try:
            res = sim.run_command(cmd_line, max_steps=OEX_MAX_STEPS)
        except FileNotFoundError as exc:
            self.stderr.write(f"{exc}\n")
            return 1
        except ValueError as exc:
            self.stderr.write(f"Invalid executable ({exc}): {virt_cmd}\n")
            return 1
        except SimTrap as exc:
            self.stderr.write(f"RV32 trap in {virt_cmd}: {exc}\n")
            return 1

        self._emu_cwd = sim.cwd
        if res.stdout:
            self.stdout.write(res.stdout)
        return 0 if res.exit_code == 0 else (res.exit_code & 0xFF or 1)

    def _dispatch_line_emu(self, line: str) -> int:
        assert self._emu_disk is not None
        try:
            tokens = shlex.split(line, posix=True)
        except ValueError as exc:
            self.stderr.write(f"Syntax error: {exc}\n")
            return 1
        if not tokens:
            return 0

        cmd, args = tokens[0], tokens[1:]

        # DOS built-ins
        if cmd == "cd":
            if len(args) > 1:
                self.stderr.write("Usage: cd [path]\n")
                return 1
            target = (
                self._emu_initial_cwd
                if not args
                else _virt_resolve_path(self._emu_disk, self._emu_cwd, args[0])
            )
            if not self.dry_run and self._emu_disk.list_dir(target) is None:  # type: ignore[attr-defined]
                self.stderr.write(f"Not a directory: {target}\n")
                return 1
            self._emu_cwd = target
            return 0

        if cmd == "pwd":
            self.stdout.write(f"{self._emu_cwd}\n")
            return 0

        if cmd == "echo":
            self.stdout.write(" ".join(args) + "\n")
            return 0

        # Explicit `.cq` script on virtual disk
        if cmd.endswith(".cq"):
            if args:
                self.stderr.write("Usage: <script.cq> (scripts take no arguments)\n")
                return 1
            virt_script = _virt_resolve_path(self._emu_disk, self._emu_cwd, cmd)
            self._expand_cq_emu(virt_script)
            return 0

        # Path-qualified command (`^/...`, `%/...`, `$/...`, `/...`, `./...`, `../...`, `a/b`)
        if is_root_relative(cmd) or "/" in cmd:
            virt_path = _virt_resolve_path(self._emu_disk, self._emu_cwd, cmd)
            if not virt_path.endswith(".oex") and self._emu_disk.read_file(virt_path) is None:  # type: ignore[attr-defined]
                if self._emu_disk.read_file(virt_path + ".oex") is not None:  # type: ignore[attr-defined]
                    return self._run_emu_command(virt_path + ".oex", args)
                if self._emu_disk.read_file(virt_path + ".cq") is not None:  # type: ignore[attr-defined]
                    if args:
                        self.stderr.write("Usage: <script.cq> (scripts take no arguments)\n")
                        return 1
                    self._expand_cq_emu(virt_path + ".cq")
                    return 0
            return self._run_emu_command(virt_path, args)

        # Bare command: check `/bin/<cmd>[.oex]` and `/dos/bin/<cmd>[.oex]` first,
        # then local `<cwd>/<cmd>.cq` (matching Oasis32 DOS resolution).
        for cand in (
            f"/bin/{cmd}.oex",
            f"/bin/{cmd}",
            f"/dos/bin/{cmd}.oex",
            f"/dos/bin/{cmd}",
        ):
            if self._emu_disk.read_file(cand) is not None:  # type: ignore[attr-defined]
                return self._run_emu_command(cmd, args)

        local_cq = _virt_resolve_path(self._emu_disk, self._emu_cwd, cmd + ".cq")
        if self._emu_disk.read_file(local_cq) is not None:  # type: ignore[attr-defined]
            if args:
                self.stderr.write("Usage: <script.cq> (scripts take no arguments)\n")
                return 1
            self._expand_cq_emu(local_cq)
            return 0

        is_known_o32_tool = (
            cmd in OASIS_CLI_REGISTRY
            or (self.repo_root / "o32" / "dos" / "tools" / cmd / "main.mw").is_file()
            or (self.repo_root / "o32" / "midway" / cmd / "main.mw").is_file()
        )
        if is_known_o32_tool:
            self.stderr.write(
                f"Unknown command in emulated mode: {cmd} "
                f"(hint: run 'python host/tools/run_cq.py o32/build.cq' to build /dos/bin/*.oex first)\n"
            )
        else:
            self.stderr.write(f"Unknown command in emulated mode: {cmd}\n")
        return 1

    # ------------------------------------------------------------------
    # Unified entry point
    # ------------------------------------------------------------------

    def run_file(self, script_arg: str) -> int:
        """Expand and run `script_arg` (a `.cq` file) until queue empties or fails."""
        try:
            script_path = resolve_path(self.cwd, script_arg)
            if self.emu:
                if not script_path.is_file():
                    raise CqError(f"Not found: {script_path}")
                virt_script = self._init_emu_disk(script_path)
                self._expand_cq_emu(virt_script)
            else:
                self._expand_cq_host(script_path)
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
                rc = (
                    self._dispatch_line_emu(line)
                    if self.emu
                    else self._dispatch_line_host(line)
                )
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
        description="Run an Oasis32 `.cq` command-queue script (host mode or `--emu`)."
    )
    parser.add_argument("script", help="Path to `.cq` script (supports `^`/`%%`/`$` ROOT paths)")
    parser.add_argument(
        "--emu",
        action="store_true",
        help="Run in emulated Oasis32 mode (upfront VirtualOafsDisk + DosSim, zero host writes)",
    )
    parser.add_argument("-q", "--quiet", action="store_true", help="Do not echo executed commands")
    parser.add_argument(
        "-n",
        "--dry-run",
        action="store_true",
        help="Expand `.cq` scripts and print commands without executing side effects",
    )
    parser.add_argument(
        "-f",
        "--force",
        action="store_true",
        help="Force execution even when `# @input`/`# @output` headers are up to date",
    )
    args = parser.parse_args(argv)

    runner = CqRunner(
        emu=args.emu,
        quiet=args.quiet,
        dry_run=args.dry_run,
        force=args.force,
    )
    return runner.run_file(args.script)


if __name__ == "__main__":
    raise SystemExit(main())
