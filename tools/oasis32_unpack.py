#!/usr/bin/env python3
"""Host-side Oasis32 `.pack` v1 archive inspector and extractor (`oasis32_unpack.py`).

Usage:
  python tools/oasis32_unpack.py [-f | -l] <archive> [<dest_dir>]

Accepts both standalone `.oasis32-pack` / `.pack` archives and self-extracting
`.oasis32-exe` executables.
"""

from __future__ import annotations

import argparse
import os
import sys

from pack_core import (
    PackError,
    extract_pack_entries,
    verify_and_scan_archive,
)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="oasis32_unpack.py",
        description="Inspect or extract an Oasis32 .pack or self-extracting archive.",
    )
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument(
        "-f",
        "--force",
        action="store_true",
        help="Extract without interactive confirmation prompt.",
    )
    mode.add_argument(
        "-l",
        "--list",
        action="store_true",
        help="List archive contents without extracting or prompting.",
    )
    parser.add_argument("archive", help="Input .pack or self-extracting executable.")
    parser.add_argument(
        "dest_dir",
        nargs="?",
        default=None,
        help="Destination directory (defaults to current directory on host).",
    )
    args = parser.parse_args(argv)

    try:
        file_size = os.path.getsize(args.archive)
        with open(args.archive, "rb") as fp:
            _, hdr, entries = verify_and_scan_archive(fp, file_size)

            if args.dest_dir is not None:
                dest_dir = args.dest_dir
                from_root_hint = False
            else:
                dest_dir = os.getcwd()
                from_root_hint = hdr.unpack_at_root

            if args.list:
                if hdr.unpack_at_root:
                    print("Archive flag: unpack_at_root (default '/' on Oasis32)")
                if not entries:
                    print("(empty archive)")
                for e in entries:
                    suffix = "/" if e.is_dir else f" ({e.data_size} B)"
                    print(f"  {e.rel_path}{suffix}")
                return 0

            dest_abs = os.path.abspath(dest_dir)
            if not entries:
                print("(empty archive)")
            for e in entries:
                target = os.path.join(dest_abs, *e.rel_path.split("/"))
                exists = os.path.exists(target)
                tag = " [OVERWRITE]" if (exists and not e.is_dir) else ""
                suffix = "/" if e.is_dir else ""
                print(f"  {target}{suffix}{tag}")

            if from_root_hint and not args.force:
                print(
                    "Note: Archive has unpack_at_root set (targets '/' on Oasis32); "
                    "extracting into current directory on host."
                )

            if not args.force:
                ans = input("Extract? (y/n): ").strip().lower()
                if ans not in ("y", "yes"):
                    print("Aborted.")
                    return 0

            extract_pack_entries(fp, entries, dest_dir)
    except (PackError, OSError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    print(f"Extracted {hdr.entry_count} entries into {dest_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
