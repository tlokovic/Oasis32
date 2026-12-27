"""Shared strict path resolution & ROOT parallel build tree helpers for Midway.

Path classification (checked in order):
  - Leading "//"          -> anchored at nearest enclosing directory containing
                             a regular file named `ROOT` (directories named
                             `ROOT` are ignored; escaping above `ROOT` errors).
  - Leading "/" or OS abs -> filesystem-absolute path.
  - Leading "./" or "../" -> strictly relative to the containing file's dir.
  - Bare path             -> for `@import`/`@incbin`: strictly library search
                             path (`-I` -> `MIDWAY_PATH` -> built-in default);
                             for `@output`: `--out-dir` if passed, else
                             `<root>/build/<rel_dir>` if `ROOT` found, else
                             `dirname(entry.mw)`.
"""

from __future__ import annotations

import os
from pathlib import Path
from typing import Literal

from .errors import MidwayError, SourceLoc

PathKind = Literal["root", "abs", "local", "bare"]


def find_root(start_dir: Path) -> Path | None:
    """Walk upward from `start_dir` for a directory containing a regular `ROOT` file."""
    cur = start_dir.resolve()
    while True:
        candidate = cur / "ROOT"
        if candidate.is_file():
            return cur
        parent = cur.parent
        if parent == cur:
            return None
        cur = parent


def builtin_lib_dirs() -> list[Path]:
    """Return host built-in library search directory (`<repo_root>/lib`) if present."""
    # .../midway/python/midway_core/paths.py -> parents[3] is repo root
    repo_lib = Path(__file__).resolve().parents[3] / "lib"
    if repo_lib.is_dir():
        return [repo_lib]
    return []


def default_search_dirs(cli_include_dirs: list[Path] | None = None) -> list[Path]:
    """Build library search path: `-I` -> `MIDWAY_PATH` -> built-in default."""
    dirs: list[Path] = []
    if cli_include_dirs:
        dirs.extend(cli_include_dirs)
    env_val = os.environ.get("MIDWAY_PATH", "")
    if env_val:
        for seg in env_val.split(os.pathsep):
            seg = seg.strip()
            if seg:
                dirs.append(Path(seg))
    dirs.extend(builtin_lib_dirs())
    return dirs


def classify_path(raw: str) -> PathKind:
    """Classify a Midway `@import`, `@incbin`, or `@output` path string."""
    if raw.startswith("//"):
        return "root"
    if raw.startswith("/") or Path(raw).is_absolute():
        return "abs"
    if raw in (".", "..") or raw.startswith("./") or raw.startswith("../"):
        return "local"
    return "bare"


def resolve_root_path(raw: str, start_dir: Path, code: str, loc: SourceLoc) -> Path:
    """Resolve a leading-`//` path against the nearest enclosing `ROOT` tag file."""
    root = find_root(start_dir)
    if root is None:
        raise MidwayError(code, loc, f"no ROOT tag file found for {raw!r}")
    rest = raw[2:]
    if rest.startswith("/"):
        raise MidwayError(code, loc, f"invalid '//' path {raw!r}")
    parts: list[str] = []
    for seg in rest.split("/"):
        if seg == "" or seg == ".":
            continue
        if seg == "..":
            if not parts:
                raise MidwayError(code, loc, f"path escapes ROOT: {raw!r}")
            parts.pop()
        else:
            parts.append(seg)
    if not parts:
        raise MidwayError(code, loc, f"empty path after '//': {raw!r}")
    return (root / Path(*parts)).resolve()


def resolve_input_path(
    raw: str,
    cur_dir: Path,
    search_dirs: list[Path],
    code: str,
    loc: SourceLoc,
) -> Path:
    """Strictly resolve an `@import` (`E309`) or `@incbin` (`E612`) file path."""
    kind = classify_path(raw)
    if kind == "root":
        cand = resolve_root_path(raw, cur_dir, code, loc)
        if cand.is_file():
            return cand
        raise MidwayError(code, loc, raw)
    if kind == "abs":
        cand = Path(raw)
        if cand.is_file():
            return cand.resolve()
        raise MidwayError(code, loc, raw)
    if kind == "local":
        cand = (cur_dir / raw).resolve()
        if cand.is_file():
            return cand
        raise MidwayError(code, loc, raw)
    # kind == "bare": strictly search library search_dirs
    for sd in search_dirs:
        cand = (sd / raw).resolve()
        if cand.is_file():
            return cand
    raise MidwayError(code, loc, raw)


def default_out_dir(entry_dir: Path) -> Path:
    """Compute default output dir for bare `@output` paths from `entry_dir`."""
    resolved_dir = entry_dir.resolve()
    root = find_root(resolved_dir)
    if root is not None:
        rel_dir = resolved_dir.relative_to(root)
        return (root / "build" / rel_dir).resolve()
    return resolved_dir


def resolve_output_path(
    raw: str,
    entry_dir: Path,
    out_dir_override: Path | None,
    loc: SourceLoc,
) -> Path:
    """Resolve an `@output` path using Midway's 4-way path semantics."""
    if not raw or raw.endswith("/"):
        raise MidwayError("E417", loc, f"invalid output path {raw!r}")
    kind = classify_path(raw)
    if kind == "root":
        return resolve_root_path(raw, entry_dir, "E417", loc)
    if kind == "abs":
        return Path(raw).resolve()
    if kind == "local":
        return (entry_dir / raw).resolve()
    # kind == "bare"
    base = out_dir_override.resolve() if out_dir_override is not None else default_out_dir(entry_dir)
    return (base / raw).resolve()
