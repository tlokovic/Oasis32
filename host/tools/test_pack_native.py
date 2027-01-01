#!/usr/bin/env python3
"""End-to-end DosSim parity tests for native `o32/dos/tools/pack/main.mw` (`-e`)."""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = REPO_ROOT / "host" / "tools"
MIDWAY_PY_DIR = REPO_ROOT / "host" / "midway" / "python"

for _d in (str(TOOLS_DIR), str(MIDWAY_PY_DIR)):
    if _d not in sys.path:
        sys.path.insert(0, _d)

from dos_sim import DosSim, VirtualOafsDisk
from pack_core import create_pack


class TestNativePackExclude(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        mwc_py = MIDWAY_PY_DIR / "mwc.py"
        src = REPO_ROOT / "o32" / "dos" / "tools" / "pack" / "main.mw"
        proc = subprocess.run(
            [sys.executable, str(mwc_py), str(src)],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"Failed to compile pack/main.mw:\n{proc.stdout}\n{proc.stderr}"
            )
        cls.oex_bytes = (
            REPO_ROOT / "o32" / "build" / "dos" / "tools" / "pack" / "pack.oex"
        ).read_bytes()

    def test_exclude_and_output_inside_excluded_dir_byte_parity(self) -> None:
        tree_files: dict[str, bytes] = {
            "ROOT": b"",
            "a.txt": b"alpha\n",
            "ignore.tmp": b"temp\n",
            "build/stale.bin": b"stale\n",
            "sub/keep.txt": b"keep\n",
            "sub/skip.txt": b"skip\n",
        }

        with tempfile.TemporaryDirectory() as tmp:
            ws = Path(tmp) / "proj"
            for rel, data in tree_files.items():
                p = ws / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(data)

            out_host = ws / "build" / "proj.opack"
            create_pack(
                str(ws),
                str(out_host),
                exclude=("build", "*.tmp", "sub/skip.txt"),
            )
            expected = out_host.read_bytes()

        virt_files = {"/dos/bin/pack.oex": self.oex_bytes}
        for rel, data in tree_files.items():
            virt_files[f"/proj/{rel}"] = data

        disk = VirtualOafsDisk(user_sectors=8192)
        disk.format_user_volume(files=virt_files, dirs=["/tmp"])
        sim = DosSim(disk, cwd="/proj")
        res = sim.run_command(
            "pack -e build -e *.tmp -e sub/skip.txt ^ %/proj.opack",
            max_steps=50_000_000,
        )
        self.assertEqual(res.exit_code, 0, msg=res.stdout)

        got = disk.read_file("/proj/build/proj.opack")
        self.assertIsNotNone(got)
        self.assertEqual(got, expected)

    def test_output_inside_unexcluded_dir_rejected(self) -> None:
        virt_files = {
            "/dos/bin/pack.oex": self.oex_bytes,
            "/proj/ROOT": b"",
            "/proj/a.txt": b"hello\n",
            "/proj/build/keep": b"x",
        }
        disk = VirtualOafsDisk(user_sectors=4096)
        disk.format_user_volume(files=virt_files, dirs=["/tmp"])
        sim = DosSim(disk, cwd="/proj")

        res = sim.run_command("pack ^ %/proj.opack", max_steps=20_000_000)
        self.assertNotEqual(res.exit_code, 0)
        self.assertIn("inside source directory", res.stdout)
        self.assertIsNone(disk.read_file("/proj/build/proj.opack"))


if __name__ == "__main__":
    unittest.main()
