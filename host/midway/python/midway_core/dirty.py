"""Host `mtime` dirty-checking for `mwc.py` and `mwa.py`.

Conservatively checks whether all `@output` files exist and are strictly newer
(`st_mtime_ns`) than the entry file, all transitive `@import` sources, all
`@incbin` files, and the Midway Python compiler/assembler sources themselves.

Fail-open invariant: any missing file, unresolved path, or ambiguous construct
returns `False` so the full compiler/assembler runs and emits authoritative
diagnostics.
"""

from __future__ import annotations

import re
from pathlib import Path

from .errors import MidwayError, SourceLoc
from .paths import resolve_input_path, resolve_output_path

_RE_COMMENTS = re.compile(r"//[^\n]*|/\*.*?\*/", re.DOTALL)
_RE_OUTPUT = re.compile(r'@output\s+"([^"]+)"')
_RE_IMPORT = re.compile(r'@import\s+"([^"]+)"')
_RE_INCBIN = re.compile(r'@incbin\s+"([^"]+)"')

_MIDWAY_PY_ROOT = Path(__file__).resolve().parents[1]


def _strip_comments(text: str) -> str:
    return _RE_COMMENTS.sub(" ", text)


def _compiler_max_mtime_ns() -> int:
    max_ns = 0
    for py_file in _MIDWAY_PY_ROOT.rglob("*.py"):
        if "__pycache__" in py_file.parts:
            continue
        try:
            ns = py_file.stat().st_mtime_ns
        except OSError:
            continue
        if ns > max_ns:
            max_ns = ns
    return max_ns


def is_up_to_date(
    entry_path: Path,
    search_dirs: list[Path],
    out_dir_override: Path | None = None,
    *,
    include_compiler_sources: bool = True,
) -> bool:
    """Return True iff all `@output`s exist and are strictly newer than all inputs."""
    try:
        entry = entry_path.resolve()
        if not entry.is_file():
            return False
        entry_text = _strip_comments(entry.read_text(encoding="cp437", errors="replace"))
    except OSError:
        return False

    raw_outputs = _RE_OUTPUT.findall(entry_text)
    if not raw_outputs:
        return False

    loc = SourceLoc(str(entry), 1)
    entry_dir = entry.parent
    min_out_ns: int | None = None
    for raw_out in raw_outputs:
        try:
            out_path = resolve_output_path(raw_out, entry_dir, out_dir_override, loc)
            st = out_path.stat()
        except (MidwayError, OSError):
            return False
        if min_out_ns is None or st.st_mtime_ns < min_out_ns:
            min_out_ns = st.st_mtime_ns

    assert min_out_ns is not None

    max_in_ns = _compiler_max_mtime_ns() if include_compiler_sources else 0
    if max_in_ns >= min_out_ns:
        return False

    visited: set[Path] = set()
    stack: list[tuple[Path, str | None]] = [(entry, entry_text)]
    while stack:
        cur, preloaded = stack.pop()
        if cur in visited:
            continue
        visited.add(cur)
        try:
            cur_ns = cur.stat().st_mtime_ns
            if cur_ns >= min_out_ns:
                return False
            if cur_ns > max_in_ns:
                max_in_ns = cur_ns
            text = (
                preloaded
                if preloaded is not None
                else _strip_comments(cur.read_text(encoding="cp437", errors="replace"))
            )
        except OSError:
            return False

        cur_dir = cur.parent
        cur_loc = SourceLoc(str(cur), 1)

        for raw_ib in _RE_INCBIN.findall(text):
            try:
                ib_path = resolve_input_path(raw_ib, cur_dir, search_dirs, "E612", cur_loc)
                ib_ns = ib_path.stat().st_mtime_ns
            except (MidwayError, OSError):
                return False
            if ib_ns >= min_out_ns:
                return False
            if ib_ns > max_in_ns:
                max_in_ns = ib_ns

        for raw_imp in _RE_IMPORT.findall(text):
            try:
                imp_path = resolve_input_path(raw_imp, cur_dir, search_dirs, "E309", cur_loc)
            except MidwayError:
                return False
            if imp_path not in visited:
                stack.append((imp_path, None))

    return min_out_ns > max_in_ns
