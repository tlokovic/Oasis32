#!/usr/bin/env python3
"""Unit tests for Midway `--map` and `--size` layout/budget reports."""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
MWA = REPO_ROOT / "host" / "midway" / "python" / "mwa.py"
MWC = REPO_ROOT / "host" / "midway" / "python" / "mwc.py"


class MidwayReportTests(unittest.TestCase):
    def test_mwa_map_and_size_files(self) -> None:
        src = """\
code @at ? {
  entry:
    addi a0, zero, 42
    ret
  helper:
    nop
    ret
}

ram @at 0x2000_0000..0x2000_0100 {
  app {
    @place code
  }
  bss @align 4 {
    @fill 16, 0
  }
}

img @at 0 {
  @u32 0x12345678
  body @displace ram::app
}

@output "out.bin" img
"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            mw = tmp_path / "prog.mw"
            mw.write_text(src, encoding="utf-8")
            map_file = tmp_path / "prog.map"
            size_file = tmp_path / "prog.size.txt"

            proc = subprocess.run(
                [
                    sys.executable,
                    str(MWA),
                    str(mw),
                    "--out-dir",
                    str(tmp_path),
                    "--map",
                    str(map_file),
                    "--size",
                    str(size_file),
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertTrue(map_file.is_file())
            self.assertTrue(size_file.is_file())

            size_txt = size_file.read_text(encoding="utf-8")
            self.assertIn("out.bin", size_txt)
            self.assertIn("ram", size_txt)
            self.assertIn("used", size_txt)
            self.assertIn("256 B", size_txt)
            self.assertIn("slack", size_txt)
            self.assertIn("[virtual]", size_txt)

            map_txt = map_file.read_text(encoding="utf-8")
            self.assertIn("SCOPE LAYOUT", map_txt)
            self.assertIn("SYMBOLS", map_txt)
            self.assertIn("code::entry", map_txt)
            self.assertIn("code::helper", map_txt)
            self.assertIn("[displace ->", map_txt)

    def test_mwc_size_stdout_dash(self) -> None:
        src = """\
memmap @at 0x2001_0000..0x2001_0200 {
  app {
    @fn entry() -> i32 {
      return 7;
    }
  }
}
@output "out.bin" memmap::app
"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            mw = tmp_path / "plus_prog.mw"
            mw.write_text(src, encoding="utf-8")

            proc = subprocess.run(
                [
                    sys.executable,
                    str(MWC),
                    str(mw),
                    "--out-dir",
                    str(tmp_path),
                    "--size",
                    "-",
                ],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertIn("Midway Size Report: plus_prog.mw", proc.stdout)
            self.assertIn("512 B", proc.stdout)
            self.assertIn("slack", proc.stdout)


if __name__ == "__main__":
    unittest.main()
