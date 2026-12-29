#!/usr/bin/env python3
"""Host-side Oasis32 `.opack` v1 archive creator (`oasis32_pack.py`).

Usage:
  python tools/oasis32_pack.py [-r] [-x <unpack.oex>] [-e <pattern> ...] <dir> <archive>

Matches the Oasis32 DOS `pack` CLI shape and invariants (`docs/helpfiles/pack-format.txt`).
"""

from __future__ import annotations

import argparse
import sys

from pack_core import PackError, create_pack


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="oasis32_pack.py",
        description="Create an Oasis32 .opack archive (or self-extracting executable).",
    )
    parser.add_argument(
        "-r",
        "--root",
        action="store_true",
        help="Set unpack_at_root hint flag (default unpack destination '/').",
    )
    parser.add_argument(
        "-x",
        "--sfx",
        metavar="UNPACK_EXE",
        default=None,
        help="Prepend unpack.oex to emit a self-extracting executable.",
    )
    parser.add_argument(
        "-e",
        "--exclude",
        metavar="PATTERN",
        action="append",
        default=[],
        help="Exclude files/directories matching glob PATTERN (repeatable).",
    )
    parser.add_argument("src_dir", help="Source directory whose contents to pack.")
    parser.add_argument("archive", help="Output .opack (or .oex with -x).")
    args = parser.parse_args(argv)

    try:
        hdr = create_pack(
            args.src_dir,
            args.archive,
            unpack_at_root=args.root,
            sfx_stub_path=args.sfx,
            exclude=args.exclude,
        )
    except (PackError, OSError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    kind = "self-extracting archive" if args.sfx else "archive"
    print(
        f"Packed {hdr.entry_count} entries ({hdr.stored_size} B payload) -> "
        f"{args.archive} ({kind})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
