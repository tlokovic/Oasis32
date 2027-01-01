#!/usr/bin/env python3
"""End-to-end DosSim parity tests for native `o32/dos/tools/bin_to_uf2/main.mw`."""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = REPO_ROOT / "host" / "tools"
OASIS_CLI_DIR = TOOLS_DIR / "oasis_cli"
MIDWAY_PY_DIR = REPO_ROOT / "host" / "midway" / "python"

for _d in (str(TOOLS_DIR), str(OASIS_CLI_DIR), str(MIDWAY_PY_DIR)):
    if _d not in sys.path:
        sys.path.insert(0, _d)

from bin_to_uf2 import bin_to_uf2_bytes
from dos_sim import DosSim, VirtualOafsDisk


class TestNativeBinToUf2(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        mwc_py = MIDWAY_PY_DIR / "mwc.py"
        src = REPO_ROOT / "o32" / "dos" / "tools" / "bin_to_uf2" / "main.mw"
        proc = subprocess.run(
            [sys.executable, str(mwc_py), str(src)],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"Failed to compile bin_to_uf2/main.mw:\n{proc.stdout}\n{proc.stderr}"
            )
        cls.oex_bytes = (
            REPO_ROOT / "o32" / "build" / "dos" / "tools" / "bin_to_uf2" / "bin_to_uf2.oex"
        ).read_bytes()

    def _make_sim(self, extra_files: dict[str, bytes]) -> tuple[VirtualOafsDisk, DosSim]:
        files = {"/dos/bin/bin_to_uf2.oex": self.oex_bytes}
        files.update(extra_files)
        disk = VirtualOafsDisk(user_sectors=8192)
        disk.format_user_volume(files=files, dirs=["/tmp", "/work"])
        return disk, DosSim(disk, cwd="/work")

    def test_byte_for_byte_parity_exact_and_partial_blocks(self) -> None:
        # 1. Partial single block (17 bytes)
        # 2. Exact 2 blocks (512 bytes)
        # 3. Multi-block with trailing partial block (1029 bytes)
        for name, payload in (
            ("tiny.bin", bytes((i * 37) & 0xFF for i in range(17))),
            ("exact.bin", bytes((i * 13 + 7) & 0xFF for i in range(512))),
            ("multi.bin", bytes((i * 29 + 3) & 0xFF for i in range(1029))),
        ):
            with self.subTest(name=name, size=len(payload)):
                disk, sim = self._make_sim({f"/work/{name}": payload})
                res = sim.run_command(f"bin_to_uf2 {name} out.uf2", max_steps=50_000_000)
                self.assertEqual(res.exit_code, 0, msg=res.stdout)
                got = disk.read_file("/work/out.uf2")
                self.assertIsNotNone(got)
                expected = bin_to_uf2_bytes(payload)
                self.assertEqual(got, expected)

    def test_byte_for_byte_parity_on_real_bios_bin(self) -> None:
        bios_bin_path = REPO_ROOT / "o32" / "build" / "bios" / "bios.bin"
        if not bios_bin_path.is_file():
            self.skipTest("o32/build/bios/bios.bin not built yet")
        bios_bin = bios_bin_path.read_bytes()
        disk, sim = self._make_sim({"/work/bios.bin": bios_bin})
        res = sim.run_command("bin_to_uf2 /work/bios.bin /work/bios.uf2", max_steps=200_000_000)
        self.assertEqual(res.exit_code, 0, msg=res.stdout)
        got = disk.read_file("/work/bios.uf2")
        self.assertEqual(got, bin_to_uf2_bytes(bios_bin))

    def test_error_cases(self) -> None:
        disk, sim = self._make_sim({"/work/empty.bin": b"", "/work/a.bin": b"1234"})

        # Wrong arg count
        res = sim.run_command("bin_to_uf2 a.bin", max_steps=10_000_000)
        self.assertNotEqual(res.exit_code, 0)
        self.assertIn("Usage:", res.stdout)

        # Empty input rejected without creating output
        res = sim.run_command("bin_to_uf2 empty.bin empty.uf2", max_steps=10_000_000)
        self.assertNotEqual(res.exit_code, 0)
        self.assertIsNone(disk.read_file("/work/empty.uf2"))

        # Same input and output rejected without clobbering input
        res = sim.run_command("bin_to_uf2 a.bin a.bin", max_steps=10_000_000)
        self.assertNotEqual(res.exit_code, 0)
        self.assertEqual(disk.read_file("/work/a.bin"), b"1234")


if __name__ == "__main__":
    unittest.main()
