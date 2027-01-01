#!/usr/bin/env python3
"""Unit tests for default `mtime` dirty-checking in `mwc.py` and `mwa.py`."""

from __future__ import annotations

import io
import os
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
MIDWAY_PY = REPO_ROOT / "host" / "midway" / "python"
if str(MIDWAY_PY) not in sys.path:
    sys.path.insert(0, str(MIDWAY_PY))

import mwa
import mwc


def _bump_mtime(p: Path, delta_ns: int = 2_000_000_000) -> int:
    st = p.stat()
    new_ns = st.st_mtime_ns + delta_ns
    os.utime(p, ns=(st.st_atime_ns, new_ns))
    return p.stat().st_mtime_ns


def _backdate_mtime(p: Path, target_ns: int) -> None:
    os.utime(p, ns=(target_ns, target_ns))


class TestMidwayDirtyChecking(unittest.TestCase):
    def _make_sample_project(self, root: Path) -> tuple[Path, Path, Path, Path]:
        (root / "ROOT").write_text("", encoding="ascii")
        blob = root / "data.bin"
        blob.write_bytes(b"ABCD")
        helper = root / "helper.mw"
        helper.write_text(
            "ro @at ? @align 4 {\n"
            '  @incbin "./data.bin"\n'
            "}\n",
            encoding="ascii",
        )
        entry = root / "main.mw"
        entry.write_text(
            '// commented out: @import "./does_not_exist.mw"\n'
            'h @import "./helper.mw"\n'
            "img @at 0 {\n"
            "  @place h::ro\n"
            "}\n"
            '@output "%/out.bin" img\n',
            encoding="ascii",
        )
        out = root / "build" / "out.bin"
        return entry, helper, blob, out

    def test_mwc_skips_when_up_to_date_and_rebuilds_on_any_input_or_force(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            entry, helper, blob, out = self._make_sample_project(root)

            # 1. Initial build creates output
            self.assertEqual(mwc.main([str(entry)]), 0)
            self.assertTrue(out.is_file())
            self.assertEqual(out.read_bytes(), b"ABCD")
            # Ensure output is strictly newer than all inputs (coarse filesystem safety)
            t1 = _bump_mtime(out, 5_000_000_000)

            # 2. Second run skips (output mtime unchanged)
            self.assertEqual(mwc.main([str(entry)]), 0)
            self.assertEqual(out.stat().st_mtime_ns, t1)

            # 3. Touching `@incbin` triggers rebuild
            blob.write_bytes(b"WXYZ")
            _bump_mtime(blob, 10_000_000_000)
            self.assertEqual(mwc.main([str(entry)]), 0)
            self.assertEqual(out.read_bytes(), b"WXYZ")
            t2 = _bump_mtime(out, 15_000_000_000)

            # 4. Touching `@import` triggers rebuild
            _bump_mtime(helper, 20_000_000_000)
            self.assertEqual(mwc.main([str(entry)]), 0)
            self.assertNotEqual(out.stat().st_mtime_ns, t2)
            t3 = _bump_mtime(out, 25_000_000_000)

            # 5. `-f` forces rebuild even when up to date
            self.assertEqual(mwc.main(["-f", str(entry)]), 0)
            self.assertNotEqual(out.stat().st_mtime_ns, t3)
            t4 = _bump_mtime(out, 30_000_000_000)

            # 6. `--emit-core` bypasses skip and prints lowered Core
            buf = io.StringIO()
            with redirect_stdout(buf):
                rc = mwc.main(["--emit-core", str(entry)])
            self.assertEqual(rc, 0)
            self.assertIn("@output", buf.getvalue())
            self.assertNotEqual(out.stat().st_mtime_ns, t4)

    def test_mwa_skips_when_up_to_date_and_rebuilds_on_force_or_edit(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            entry, _helper, blob, out = self._make_sample_project(root)

            self.assertEqual(mwa.main([str(entry)]), 0)
            self.assertEqual(out.read_bytes(), b"ABCD")
            t1 = _bump_mtime(out, 5_000_000_000)

            # Up-to-date skip
            self.assertEqual(mwa.main([str(entry)]), 0)
            self.assertEqual(out.stat().st_mtime_ns, t1)

            # Force rebuild
            self.assertEqual(mwa.main(["--force", str(entry)]), 0)
            self.assertNotEqual(out.stat().st_mtime_ns, t1)

            # Missing @import fails open to real assembler error
            entry.write_text('bad @import "./missing.mw"\n@output "%/out.bin" img\n', encoding="ascii")
            err = io.StringIO()
            with redirect_stderr(err):
                rc = mwa.main([str(entry)])
            self.assertEqual(rc, 1)
            self.assertIn("E309", err.getvalue())


if __name__ == "__main__":
    unittest.main()
