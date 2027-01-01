#!/usr/bin/env python3
"""Audit Oasis32 on-system ASCII helpfiles (`o32/helpfiles/*.txt`).

Verifies all helpfile hygiene invariants (run automatically by `run_all_tests.py tools`):
  1. Pure 7-bit printable ASCII (plus LF/CR; no tabs or non-ASCII bytes).
  2. Line width <= 80 columns (for 80x60 text console and `page`).
  3. Filename length <= 47 bytes (`OAFS_NAME_MAX_LEN`) and lowercase topic stem.
  4. Zero dangling `` `help <topic>` `` cross-references.
  5. Full reachability from `toc.txt` (zero orphan helpfiles).
"""

from __future__ import annotations

import os
import re
import unittest
from collections import deque
from pathlib import Path

MAX_COLS = 80
MAX_FILENAME_LEN = 47
HELP_REF_RE = re.compile(r"`help ([a-z0-9_-]+)`")
REPO_ROOT = Path(__file__).resolve().parents[2]


def audit_helpfiles(help_dir: str | Path, root_topic: str = "toc") -> list[str]:
    help_dir = str(help_dir)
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
            errors.append(
                f"{fname}: topic stem must be lowercase for case-insensitive lookup"
            )

        with open(path, "rb") as f:
            raw = f.read()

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

    for topic, targets in sorted(refs.items()):
        for target in sorted(targets):
            if target not in topics:
                errors.append(
                    f"{topic}.txt: dangling reference `help {target}` "
                    f"(missing {target}.txt)"
                )

    if root_topic not in topics:
        errors.append(f"Root topic `{root_topic}.txt` is missing")
    else:
        visited: set[str] = {root_topic}
        queue: deque[str] = deque([root_topic])
        while queue:
            cur = queue.popleft()
            for nxt in refs.get(cur, ()):
                if nxt in topics and nxt not in visited:
                    visited.add(nxt)
                    queue.append(nxt)
        for topic in sorted(topics):
            if topic not in visited:
                errors.append(
                    f"{topic}.txt: orphan helpfile (not reachable from {root_topic}.txt)"
                )

    return errors


class TestO32Helpfiles(unittest.TestCase):
    def test_o32_helpfiles_audit(self) -> None:
        errs = audit_helpfiles(REPO_ROOT / "o32" / "helpfiles")
        self.assertEqual(errs, [], msg="\n".join(errs))


if __name__ == "__main__":
    unittest.main()
