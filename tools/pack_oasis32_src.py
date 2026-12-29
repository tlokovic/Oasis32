#!/usr/bin/env python3
"""Create a lean, Oasis32-hardware-friendly `.opack` of the Oasis32 source tree.

Excludes host-only/VCS/build/media clutter (`.git`, `.vscode`, `build`,
`__pycache__`, `*.dll`, `*.jpg`, `*.png`, `*.pdf`, `midway/python`,
`midway/tests`, `docs`, etc.) so the resulting archive is small (~1-2 MB) and
free of >47-char host filenames.

Usage:
  python tools/pack_oasis32_src.py [out.opack]
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from pack_core import PackError, create_pack

REPO_ROOT = Path(__file__).resolve().parents[1]

DEFAULT_EXCLUDES = (
    ".git",
    ".github",
    ".vscode",
    ".claude",
    ".pytest_cache",
    "__pycache__",
    "build",
    "cmake",
    "docs",
    "tools",
    "midway/python",
    "midway/tests",
    "midway/oasis32/tools",
    "itty/python",
    "itty/ittytests",
    "itty/oasis32/tools",
    "*.dll",
    "*.so",
    "*.dylib",
    "*.pyc",
    "*.pyo",
    "*.jpg",
    "*.jpeg",
    "*.png",
    "*.gif",
    "*.pdf",
    "*.uf2",
    "*.opack",
    "*.oex",
    "*.obt",
    ".gitignore",
    ".gitattributes",
    "CMakeLists.txt",
    "CMakePresets.json",
)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Pack a lean hardware-friendly Oasis32 source .opack.",
    )
    parser.add_argument(
        "archive",
        nargs="?",
        default=str(REPO_ROOT / "build" / "oasis32_src.opack"),
        help="Output .opack path (default: build/oasis32_src.opack).",
    )
    parser.add_argument(
        "-e",
        "--exclude",
        action="append",
        default=[],
        help="Additional exclude glob pattern (repeatable).",
    )
    args = parser.parse_args(argv)

    excludes = list(DEFAULT_EXCLUDES) + list(args.exclude)
    try:
        hdr = create_pack(str(REPO_ROOT), args.archive, exclude=excludes)
    except (PackError, OSError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    print(
        f"Packed {hdr.entry_count} entries ({hdr.stored_size / 1024:.1f} KB payload) -> "
        f"{args.archive}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
