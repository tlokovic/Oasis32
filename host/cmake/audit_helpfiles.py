#!/usr/bin/env python3
"""Audit Oasis32 on-system ASCII helpfiles (`docs/helpfiles/*.txt`).

Verifies all helpfile hygiene invariants before packaging into `/dos/helpfiles/`:
  1. Pure 7-bit printable ASCII (plus LF/CR; no tabs or non-ASCII bytes).
  2. Line width <= 80 columns (for 80x60 text console and `page`).
  3. Filename length <= 47 bytes (`OAFS_NAME_MAX_LEN`) and lowercase topic stem.
  4. Zero dangling `` `help <topic>` `` cross-references.
  5. Full reachability from `toc.txt` (zero orphan helpfiles).

Exits 0 on success (touching `--stamp` if provided) or 1 with diagnostics.
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from collections import deque

MAX_COLS = 80
MAX_FILENAME_LEN = 47
HELP_REF_RE = re.compile(r"`help ([a-z0-9_-]+)`")


def audit_helpfiles(help_dir: str, root_topic: str = "toc") -> list[str]:
    errors: list[str] = []

    if not os.path.isdir(help_dir):
        return [f"Helpfile directory does not exist: {help_dir}"]

    txt_paths = sorted(
        os.path.join(help_dir, name)
        for name in os.listdir(help_dir)
        if name.endswith(".txt")
    )
    if not txt_paths:
        return [f"No .txt helpfiles found in {help_dir}"]

    topics: dict[str, str] = {}
    refs: dict[str, set[str]] = {}

    for path in txt_paths:
        fname = os.path.basename(path)
        topic = fname[:-4]

        if len(fname) > MAX_FILENAME_LEN:
            errors.append(
                f"{fname}: filename length {len(fname)} exceeds OAFS limit ({MAX_FILENAME_LEN})"
            )
        if topic != topic.lower():
            errors.append(f"{fname}: topic stem must be lowercase for case-insensitive lookup")

        with open(path, "rb") as f:
            raw = f.read()

        # Check pure 7-bit ASCII (allow printable 0x20..0x7E plus LF/CR)
        bad_bytes = [
            (idx, b)
            for idx, b in enumerate(raw)
            if b > 0x7E or (b < 0x20 and b not in (0x0A, 0x0D))
        ]
        if bad_bytes:
            idx, b = bad_bytes[0]
            errors.append(
                f"{fname}: disallowed byte 0x{b:02X} at byte offset {idx} "
                f"(expected 7-bit printable ASCII + LF)"
            )
            continue

        text = raw.decode("ascii")
        topics[topic] = text

        for lineno, line in enumerate(text.splitlines(), start=1):
            if len(line) > MAX_COLS:
                errors.append(
                    f"{fname}:{lineno}: line length {len(line)} exceeds {MAX_COLS} columns"
                )

        refs[topic] = set(HELP_REF_RE.findall(text))

    # Check for dangling `help <topic>` cross-references
    for topic in sorted(refs):
        for target in sorted(refs[topic]):
            if target not in topics:
                errors.append(
                    f"{topic}.txt: dangling reference `help {target}` (no {target}.txt)"
                )

    # Check reachability from root_topic (`toc.txt`)
    if root_topic not in topics:
        errors.append(f"Missing root topic {root_topic}.txt")
    else:
        seen: set[str] = {root_topic}
        queue: deque[str] = deque([root_topic])
        while queue:
            cur = queue.popleft()
            for nxt in refs.get(cur, ()):
                if nxt in topics and nxt not in seen:
                    seen.add(nxt)
                    queue.append(nxt)

        for orphan in sorted(set(topics) - seen):
            errors.append(
                f"{orphan}.txt: orphan helpfile (not reachable from {root_topic}.txt)"
            )

    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Audit Oasis32 ASCII helpfiles.")
    parser.add_argument("help_dir", help="Path to docs/helpfiles directory")
    parser.add_argument(
        "--root", default="toc", help="Root topic stem for reachability check (default: toc)"
    )
    parser.add_argument(
        "--stamp", help="Optional stamp file to write on success (for CMake/Ninja)"
    )
    args = parser.parse_args()

    errors = audit_helpfiles(args.help_dir, root_topic=args.root)
    if errors:
        print(f"audit_helpfiles: FAILED ({len(errors)} error(s)):", file=sys.stderr)
        for err in errors:
            print(f"  - {err}", file=sys.stderr)
        return 1

    count = sum(1 for n in os.listdir(args.help_dir) if n.endswith(".txt"))
    print(f"audit_helpfiles: OK ({count} helpfiles verified)")

    if args.stamp:
        os.makedirs(os.path.dirname(os.path.abspath(args.stamp)), exist_ok=True)
        with open(args.stamp, "w", encoding="ascii") as f:
            f.write(f"OK ({count} helpfiles)\n")

    return 0


if __name__ == "__main__":
    sys.exit(main())
