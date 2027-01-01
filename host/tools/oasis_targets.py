#!/usr/bin/env python3
"""CMake-free target discovery, workspace cleaning, and build runner for Oasis32.

Shared by `host/tools/oasis_term.py` and `host/midway/tools/run_self_host.py`.

Auto-discovers buildable targets directly from `o32/` and `ws/` with zero
external build-system registry:
  - `.mw` entry files containing a top-level `@output "<path>"` directive
    (with transitive `%`-anchored `@incbin` precursor resolution).
  - `.cq` command-queue scripts containing a leading `# @output "<path>"`
    comment header (e.g. `bios.uf2`, `dos.obt`, `o32_src.opack`, `ws_src.opack`).
"""

from __future__ import annotations

import os
import posixpath
import re
import shutil
import subprocess
import sys
import threading
from dataclasses import dataclass
from pathlib import Path
from typing import Callable

SENDABLE_OUTPUT_EXTS = (".obt", ".oex", ".opack")
EXCLUDED_OUTPUT_SUFFIXES = (
    "_kernel.obt",
    "_kernel_only.obt",
)

_RE_MW_OUTPUT = re.compile(r'^\s*@output\s+"([^"]+)"', re.MULTILINE)
_RE_MW_IMPORT = re.compile(r'@import\s+"([^"]+)"')
_RE_MW_INCBIN = re.compile(r'^\s*@incbin\s+"([^"]+)"', re.MULTILINE)
_RE_CQ_OUTPUT = re.compile(r'^\s*#\s*@output\s+"([^"]+)"\s*$')


@dataclass(frozen=True)
class OasisTarget:
    """A discovered `.mw` or `.cq` build target under `o32/` or `ws/`."""

    workspace: str                # "o32" or "ws"
    kind: str                     # "mw" or "cq"
    entry_rel: str                # workspace-relative POSIX path
    out_rel: str                  # relative to `<workspace>/build/`
    out_path: Path                # absolute host output path
    precursors: tuple[str, ...] = ()  # precursor target keys ("<ws>/<out_rel>")

    @property
    def key(self) -> str:
        return f"{self.workspace}/{self.out_rel}"

    @property
    def is_sendable(self) -> bool:
        lower = os.path.basename(self.out_rel).lower()
        if not any(lower.endswith(ext) for ext in SENDABLE_OUTPUT_EXTS):
            return False
        return not any(lower.endswith(sfx) for sfx in EXCLUDED_OUTPUT_SUFFIXES)

    @property
    def send_output(self) -> str | None:
        return str(self.out_path) if self.is_sendable else None

    def format_label(self) -> str:
        return f"[{self.workspace}] {self.out_rel}"


def find_oasis_root(anchor_path: str | Path | None = None) -> Path | None:
    """Locate the enclosing Oasis32 repository root (containing `o32/ROOT`)."""
    cur = (
        Path(anchor_path).resolve()
        if anchor_path is not None
        else Path(__file__).resolve().parent
    )
    if cur.is_file():
        cur = cur.parent
    while True:
        if (cur / "o32" / "ROOT").is_file():
            return cur
        if cur.parent == cur:
            return None
        cur = cur.parent


def _resolve_build_rel(entry_rel: str, raw_path: str) -> str | None:
    """Resolve a `%`-anchored or `^/build/` path relative to `entry_rel`'s dir."""
    if raw_path.startswith("%/"):
        sub = raw_path[2:]
        entry_dir = posixpath.dirname(entry_rel)
        joined = posixpath.join(entry_dir, sub) if entry_dir else sub
    elif raw_path == "%":
        joined = posixpath.dirname(entry_rel)
    elif raw_path.startswith("^/build/"):
        joined = raw_path[len("^/build/"):]
    else:
        return None
    norm = posixpath.normpath(joined)
    if norm in ("", ".") or norm.startswith("..") or norm.startswith("/"):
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
        for raw_ib in _RE_MW_INCBIN.findall(txt):
            ib_rel = _resolve_build_rel(rel, raw_ib)
            if ib_rel is not None:
                build_incbins.add(ib_rel)
        for raw_imp in _RE_MW_IMPORT.findall(txt):
            imp_rel = _resolve_source_rel(rel, raw_imp)
            if imp_rel is not None and imp_rel not in visited:
                stack.append(imp_rel)
    return build_incbins


def parse_cq_outputs(text: str) -> list[str]:
    """Return all leading `# @output "<path>"` paths from `.cq` script text."""
    outs: list[str] = []
    for raw_line in text.splitlines():
        stripped = raw_line.strip()
        if not stripped:
            continue
        if not stripped.startswith("#"):
            break
        m = _RE_CQ_OUTPUT.match(raw_line)
        if m:
            outs.append(m.group(1))
    return outs


def discover_targets(
    repo_root: Path,
    *,
    include_cq: bool = True,
) -> list[OasisTarget]:
    """Auto-discover `.mw` `@output` and (optionally) `.cq` `# @output` targets."""
    repo_root = repo_root.resolve()
    raw_mw: list[tuple[str, str, str]] = []
    out_index: dict[tuple[str, str], str] = {}

    workspaces = (
        ("o32", repo_root / "o32"),
        ("ws", repo_root / "ws"),
    )

    for ws_name, ws_root in workspaces:
        if not ws_root.is_dir():
            continue
        for p in sorted(ws_root.rglob("*.mw")):
            rel_parts = p.relative_to(ws_root).parts
            if "build" in rel_parts:
                continue
            txt = p.read_text(encoding="utf-8", errors="replace")
            outs = _RE_MW_OUTPUT.findall(txt)
            if not outs:
                continue
            entry_rel = p.relative_to(ws_root).as_posix()
            out_rel = _resolve_build_rel(entry_rel, outs[0])
            if out_rel is None:
                raise RuntimeError(
                    f"Unsupported @output path {outs[0]!r} in {ws_name}/{entry_rel}"
                )
            raw_mw.append((ws_name, entry_rel, out_rel))
            out_index[(ws_name, out_rel)] = f"{ws_name}/{out_rel}"

    targets: list[OasisTarget] = []
    for ws_name, entry_rel, out_rel in raw_mw:
        ws_root = repo_root / ws_name
        incbins = _collect_build_incbins(ws_root, entry_rel)
        precursors = tuple(
            sorted(
                out_index[(ws_name, ib)]
                for ib in incbins
                if (ws_name, ib) in out_index
                and out_index[(ws_name, ib)] != f"{ws_name}/{out_rel}"
            )
        )
        targets.append(
            OasisTarget(
                workspace=ws_name,
                kind="mw",
                entry_rel=entry_rel,
                out_rel=out_rel,
                out_path=(ws_root / "build" / out_rel).resolve(),
                precursors=precursors,
            )
        )

    if include_cq:
        for ws_name, ws_root in workspaces:
            if not ws_root.is_dir():
                continue
            for p in sorted(ws_root.rglob("*.cq")):
                rel_parts = p.relative_to(ws_root).parts
                if "build" in rel_parts:
                    continue
                txt = p.read_text(encoding="utf-8", errors="replace")
                outs = parse_cq_outputs(txt)
                if not outs:
                    continue
                entry_rel = p.relative_to(ws_root).as_posix()
                for raw_out in outs:
                    out_rel = _resolve_build_rel(entry_rel, raw_out)
                    if out_rel is None:
                        raise RuntimeError(
                            f"Unsupported # @output path {raw_out!r} in {ws_name}/{entry_rel}"
                        )
                    targets.append(
                        OasisTarget(
                            workspace=ws_name,
                            kind="cq",
                            entry_rel=entry_rel,
                            out_rel=out_rel,
                            out_path=(ws_root / "build" / out_rel).resolve(),
                        )
                    )

    targets.sort(key=lambda t: (t.workspace, t.out_rel.lower()))
    return targets


def build_target_steps(
    repo_root: Path,
    target: OasisTarget,
    all_targets_by_key: dict[str, OasisTarget] | None = None,
) -> list[tuple[str, list[str], str]]:
    """Build ordered `[(label, argv, cwd), ...]` steps to compile `target`."""
    repo_root = repo_root.resolve()
    mwc_py = str(repo_root / "host" / "midway" / "python" / "mwc.py")
    run_cq_py = str(repo_root / "host" / "tools" / "run_cq.py")

    steps: list[tuple[str, list[str], str]] = []
    seen: set[str] = set()

    def _visit(t: OasisTarget) -> None:
        if t.key in seen:
            return
        seen.add(t.key)
        if all_targets_by_key:
            for pre_key in t.precursors:
                pre = all_targets_by_key.get(pre_key)
                if pre is not None:
                    _visit(pre)
        entry_abs = str(repo_root / t.workspace / t.entry_rel)
        if t.kind == "cq":
            argv = [sys.executable, run_cq_py, entry_abs]
        else:
            argv = [sys.executable, mwc_py, entry_abs]
        steps.append((t.format_label(), argv, str(repo_root)))

    _visit(target)
    return steps


def clean_workspaces(repo_root: Path) -> list[Path]:
    """Delete `o32/build/` and `ws/build/` directly in Python; return removed dirs."""
    repo_root = repo_root.resolve()
    removed: list[Path] = []
    for ws_name in ("o32", "ws"):
        bdir = repo_root / ws_name / "build"
        if bdir.exists():
            shutil.rmtree(bdir)
            removed.append(bdir)
    return removed


def _terminate_process_tree(proc: subprocess.Popen[str]) -> None:
    """Terminate `proc` and any child processes."""
    if proc.poll() is not None:
        return
    if sys.platform == "win32":
        creationflags = getattr(subprocess, "CREATE_NO_WINDOW", 0)
        try:
            subprocess.run(
                ["taskkill", "/F", "/T", "/PID", str(proc.pid)],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                creationflags=creationflags,
                timeout=5.0,
                check=False,
            )
            return
        except Exception:
            pass
    try:
        proc.terminate()
    except OSError:
        pass


class BuildRunner:
    """Runs one sequence of build commands at a time on a background thread."""

    def __init__(
        self,
        *,
        on_output: Callable[[str, bool], None],
        on_done: Callable[[bool, bool], None],
    ) -> None:
        self._on_output = on_output
        self._on_done = on_done
        self._lock = threading.Lock()
        self._thread: threading.Thread | None = None
        self._proc: subprocess.Popen[str] | None = None
        self._cancel_evt = threading.Event()
        self._running = False

    def is_running(self) -> bool:
        with self._lock:
            return self._running

    def start(
        self,
        steps: list[tuple[str, list[str], str]],
        *,
        env_overrides: dict[str, str] | None = None,
    ) -> bool:
        """Launch `steps` (`[(label, argv, cwd), ...]`) sequentially in background."""
        with self._lock:
            if self._running:
                return False
            self._running = True
            self._cancel_evt.clear()
            self._thread = threading.Thread(
                target=self._run_steps,
                args=(list(steps), dict(env_overrides or {})),
                name="oasis-build-runner",
                daemon=True,
            )
            self._thread.start()
            return True

    def cancel(self) -> None:
        self._cancel_evt.set()
        with self._lock:
            proc = self._proc
        if proc is not None:
            _terminate_process_tree(proc)

    def stop(self, timeout: float = 2.0) -> None:
        self.cancel()
        with self._lock:
            thread = self._thread
        if thread is not None and thread.is_alive():
            thread.join(timeout=timeout)

    def _run_steps(
        self,
        steps: list[tuple[str, list[str], str]],
        env_overrides: dict[str, str],
    ) -> None:
        env = os.environ.copy()
        env["PYTHONUNBUFFERED"] = "1"
        env.update(env_overrides)
        creationflags = (
            getattr(subprocess, "CREATE_NO_WINDOW", 0)
            if sys.platform == "win32"
            else 0
        )

        all_ok = True
        cancelled = False
        try:
            for label, argv, cwd in steps:
                if self._cancel_evt.is_set():
                    cancelled = True
                    all_ok = False
                    break

                self._on_output(f"[build: {label}]", False)
                try:
                    proc = subprocess.Popen(
                        argv,
                        cwd=cwd,
                        env=env,
                        stdout=subprocess.PIPE,
                        stderr=subprocess.STDOUT,
                        text=True,
                        encoding="utf-8",
                        errors="replace",
                        bufsize=1,
                        creationflags=creationflags,
                    )
                except OSError as exc:
                    self._on_output(
                        f"[build: failed to launch {argv[0]}: {exc}]", True
                    )
                    all_ok = False
                    break

                with self._lock:
                    self._proc = proc

                assert proc.stdout is not None
                try:
                    for raw_line in proc.stdout:
                        line = raw_line.rstrip("\r\n")
                        self._on_output(line, False)
                finally:
                    try:
                        proc.stdout.close()
                    except OSError:
                        pass

                rc = proc.wait()
                with self._lock:
                    self._proc = None

                if self._cancel_evt.is_set():
                    cancelled = True
                    all_ok = False
                    self._on_output(f"[build: {label} cancelled]", True)
                    break

                if rc != 0:
                    self._on_output(f"[build: {label} failed (exit {rc})]", True)
                    all_ok = False
                    break

                self._on_output(f"[build: {label} succeeded]", False)
        finally:
            with self._lock:
                self._proc = None
                self._running = False
            self._on_done(all_ok, cancelled)
