#!/usr/bin/env python3
"""Unit tests enforcing the Oasis32 3-layer Midway import/incbin discipline.

Enforces the workspace rules from `TASKS.md` (REPO_WORKSPACE_REORG):
  1. Publishable libraries (`lib/`):
     - Only strictly relative (`./`, `../`) `@import`/`@incbin` paths.
     - Never `//...`, `/...`, or bare paths (so the exact same files work
       relocated outside any `ROOT` in `/dos/lib/`).
  2. Hermetic system code (`bios/`, `dos/`, `midway/oasis32/`,
     `boot_images/test_suite/`):
     - Only `./`, `../`, or `//...` paths.
     - Zero bare imports (never falls back to `/dos/lib/` when checked out
       in a subdirectory like `/o32/` alongside `/dos/lib/`).
  3. User workspace code (`apps/`, `itty/`, non-`test_suite` `boot_images/`):
     - Never imports system libraries via `//lib/...` (uses bare imports).
     - Zero filesystem-absolute `/...` paths.
"""

from __future__ import annotations

import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]

_BLOCK_COMMENT_RE = re.compile(r"/\*.*?\*/", re.DOTALL)
_LINE_COMMENT_RE = re.compile(r"//[^\n]*")
_IMPORT_RE = re.compile(
    r'^[ \t]*(?:[A-Za-z_][A-Za-z0-9_]*[ \t]+)?@import[ \t]+"([^"]+)"',
    re.MULTILINE,
)
_INCBIN_RE = re.compile(
    r'^[ \t]*@incbin[ \t]+"([^"]+)"',
    re.MULTILINE,
)


def _classify_path(raw: str) -> str:
    if raw in ("^", "%", "$") or raw.startswith(("^/", "%/", "$/")):
        return "root"
    if raw.startswith("/"):
        return "abs"
    if raw in (".", "..") or raw.startswith("./") or raw.startswith("../"):
        return "local"
    return "bare"


def _strip_comments(text: str) -> str:
    # Preserve line count while stripping comments outside string literals
    # by clearing block comments and line comments that don't start inside quotes.
    # For top-level `@import`/`@incbin` line scanning, removing `/*...*/` and
    # full-line `//...` comments is sufficient and avoids corrupting `"//lib/..."`.
    no_block = _BLOCK_COMMENT_RE.sub(
        lambda m: "\n" * m.group(0).count("\n"), text
    )
    out_lines: list[str] = []
    for line in no_block.splitlines():
        if line.lstrip().startswith("//"):
            out_lines.append("")
        else:
            out_lines.append(line)
    return "\n".join(out_lines)


def _extract_directives(path: Path) -> list[tuple[int, str, str]]:
    """Return list of `(line_no, directive, raw_path)` for `@import`/`@incbin`."""
    raw_text = path.read_text(encoding="cp437", errors="replace")
    cleaned = _strip_comments(raw_text)
    results: list[tuple[int, str, str]] = []
    for line_no, line in enumerate(cleaned.splitlines(), start=1):
        m = _IMPORT_RE.match(line)
        if m:
            results.append((line_no, "@import", m.group(1)))
            continue
        m = _INCBIN_RE.match(line)
        if m:
            results.append((line_no, "@incbin", m.group(1)))
    return results


def _iter_mw_files(rel_dirs: tuple[str, ...], *, exclude_parts: tuple[str, ...] = ()) -> list[Path]:
    files: list[Path] = []
    for rel in rel_dirs:
        base = REPO_ROOT / rel
        if not base.is_dir():
            continue
        for p in sorted(base.rglob("*.mw")):
            if exclude_parts and any(part in p.parts for part in exclude_parts):
                continue
            files.append(p)
    return files


class TestImportDiscipline(unittest.TestCase):
    def test_lib_uses_only_relative_imports(self) -> None:
        violations: list[str] = []
        mw_files = _iter_mw_files(("o32/lib",))
        self.assertGreater(len(mw_files), 0, "expected .mw files under o32/lib/")
        for p in mw_files:
            rel = p.relative_to(REPO_ROOT).as_posix()
            for line_no, kind, target in _extract_directives(p):
                cls = _classify_path(target)
                if cls != "local":
                    violations.append(
                        f"{rel}:{line_no}: {kind} {target!r} is {cls!r}; "
                        f"o32/lib/ must use strictly relative './' or '../' paths"
                    )
        self.assertEqual(violations, [], "\n".join(violations))

    def test_system_code_has_no_bare_or_abs_imports(self) -> None:
        violations: list[str] = []
        mw_files = _iter_mw_files(("o32/bios", "o32/dos", "o32/midway", "o32/test_suite"))
        self.assertGreater(len(mw_files), 0, "expected system .mw files")
        for p in mw_files:
            rel = p.relative_to(REPO_ROOT).as_posix()
            for line_no, kind, target in _extract_directives(p):
                cls = _classify_path(target)
                if cls not in ("local", "root"):
                    violations.append(
                        f"{rel}:{line_no}: {kind} {target!r} is {cls!r}; "
                        f"system code must use './', '../', or '^/%/$' (never bare/abs)"
                    )
        self.assertEqual(violations, [], "\n".join(violations))

    def test_user_code_does_not_import_root_lib(self) -> None:
        violations: list[str] = []
        mw_files = _iter_mw_files(("ws/apps", "ws/itty", "ws/boot_images"))
        self.assertGreater(len(mw_files), 0, "expected user .mw files")
        for p in mw_files:
            rel = p.relative_to(REPO_ROOT).as_posix()
            for line_no, kind, target in _extract_directives(p):
                cls = _classify_path(target)
                if cls == "abs":
                    violations.append(
                        f"{rel}:{line_no}: {kind} {target!r} is filesystem-absolute"
                    )
                elif cls == "root" and target.startswith("^/lib/"):
                    violations.append(
                        f"{rel}:{line_no}: {kind} {target!r} uses '^/lib/...'; "
                        f"user code must consume system libraries via bare imports"
                    )
        self.assertEqual(violations, [], "\n".join(violations))


if __name__ == "__main__":
    unittest.main()
