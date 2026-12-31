"""Shared strict path resolution & `^`/`%`/`$` ROOT workspace helpers for Midway.

Path classification (checked in order):
  - Leading "^/" (or "^") -> anchored at nearest enclosing directory containing
                             a regular file named `ROOT` (escaping above `ROOT`
                             errors).
  - Leading "%/" (or "%") -> idempotent build-side mirror of containing dir
                             under `<ROOT>/build/...` (or `--out-dir` for
                             `@output` when explicitly supplied on host).
  - Leading "$/" (or "$") -> idempotent source-side mirror of containing dir
                             under `<ROOT>/...`.
  - Leading "/" or OS abs -> filesystem-absolute path.
  - Leading "./" or "../" -> strictly relative to the containing file's dir.
  - Bare path             -> for `@import`/`@incbin`: strictly library search
                             path (`-I` -> `MIDWAY_PATH` -> built-in default);
                             for `@output`: `--out-dir` if passed, else
                             `dirname(entry.mw)` (no implicit ROOT/build).
"""

from __future__ import annotations

import os
from pathlib import Path
from typing import Literal

from .errors import MidwayError, SourceLoc

PathKind = Literal["root", "build_mirror", "src_mirror", "abs", "local", "bare"]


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
    """Return host built-in library search directory (`<repo_root>/o32/lib`) if present."""
    # .../host/midway/python/midway_core/paths.py -> parents[4] is repo root
    repo_lib = Path(__file__).resolve().parents[4] / "o32" / "lib"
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
    if raw == "^" or raw.startswith("^/"):
        return "root"
    if raw == "%" or raw.startswith("%/"):
        return "build_mirror"
    if raw == "$" or raw.startswith("$/"):
        return "src_mirror"
    if raw.startswith("/") or Path(raw).is_absolute():
        return "abs"
    if raw in (".", "..") or raw.startswith("./") or raw.startswith("../"):
        return "local"
    return "bare"


def resolve_anchored_path(raw: str, start_dir: Path, code: str, loc: SourceLoc) -> Path:
    """Resolve a `^/`, `%/`, or `$/` workspace-anchored file path against `ROOT`."""
    if len(raw) < 2 or raw[1] != "/":
        raise MidwayError(code, loc, f"empty path after {raw[:1]!r}: {raw!r}")
    root = find_root(start_dir)
    if root is None:
        raise MidwayError(code, loc, f"no ROOT tag file found for {raw!r}")

    anchor = raw[0]
    if anchor == "^":
        parts: list[str] = []
    else:
        try:
            rel_parts = list(start_dir.resolve().relative_to(root).parts)
        except ValueError as exc:
            raise MidwayError(code, loc, f"no ROOT tag file found for {raw!r}") from exc
        src_parts = rel_parts[1:] if (rel_parts and rel_parts[0] == "build") else rel_parts
        parts = (["build"] + src_parts) if anchor == "%" else list(src_parts)

    rest = raw[2:]
    has_tail = False
    for seg in rest.split("/"):
        if seg == "" or seg == ".":
            continue
        has_tail = True
        if seg == "..":
            if not parts:
                raise MidwayError(code, loc, f"path escapes ROOT: {raw!r}")
            parts.pop()
        else:
            parts.append(seg)
    if not has_tail or not parts:
        raise MidwayError(code, loc, f"empty path after {anchor!r}: {raw!r}")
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
    if kind in ("root", "build_mirror", "src_mirror"):
        cand = resolve_anchored_path(raw, cur_dir, code, loc)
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


def resolve_output_path(
    raw: str,
    entry_dir: Path,
    out_dir_override: Path | None,
    loc: SourceLoc,
) -> Path:
    """Resolve an `@output` path using Midway's workspace-anchored path semantics."""
    if not raw or raw.endswith("/"):
        raise MidwayError("E417", loc, f"invalid output path {raw!r}")
    kind = classify_path(raw)
    if kind == "build_mirror":
        if out_dir_override is not None:
            if len(raw) < 2 or raw[1] != "/" or not raw[2:].lstrip("/"):
                raise MidwayError("E417", loc, f"invalid output path {raw!r}")
            return (out_dir_override.resolve() / raw[2:].lstrip("/")).resolve()
        return resolve_anchored_path(raw, entry_dir, "E417", loc)
    if kind in ("root", "src_mirror"):
        return resolve_anchored_path(raw, entry_dir, "E417", loc)
    if kind == "abs":
        return Path(raw).resolve()
    if kind == "local":
        return (entry_dir / raw).resolve()
    # kind == "bare": explicit --out-dir if supplied, else entry_dir (no implicit ROOT/build)
    base = out_dir_override.resolve() if out_dir_override is not None else entry_dir.resolve()
    return (base / raw).resolve()
