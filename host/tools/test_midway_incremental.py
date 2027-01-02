#!/usr/bin/env python3
"""End-to-end DosSim tests for incremental dirty-checking in native `mwc.oex` & `mwa.oex`."""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "host" / "tools"))

from dos_sim import DosSim, VirtualOafsDisk  # noqa: E402

MWC = REPO_ROOT / "host" / "midway" / "python" / "mwc.py"


def _ensure_built(rel_mw: str, rel_out: str) -> Path:
    out = REPO_ROOT / rel_out
    proc = subprocess.run(
        [sys.executable, str(MWC), str(REPO_ROOT / rel_mw)],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"failed to compile {rel_mw}:\n{proc.stdout}\n{proc.stderr}")
    return out


class MidwayIncrementalTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.mwa_oex = _ensure_built(
            "o32/midway/mwa/main.mw", "o32/build/midway/mwa/mwa.oex"
        )
        cls.mwc_oex = _ensure_built(
            "o32/midway/mwc/main.mw", "o32/build/midway/mwc/mwc.oex"
        )
        cls.touch_oex = _ensure_built(
            "o32/dos/tools/touch/main.mw", "o32/build/dos/tools/touch/touch.oex"
        )

    def _make_sim(self, files: dict[str, bytes]) -> tuple[VirtualOafsDisk, DosSim]:
        disk = VirtualOafsDisk()
        disk.format_user_volume(dirs=["/tmp", "/dos/bin"], files=files)
        sim = DosSim(
            disk,
            host_bins={
                "mwa": self.mwa_oex,
                "mwc": self.mwc_oex,
                "touch": self.touch_oex,
            },
        )
        return disk, sim

    def test_mwa_incremental_skip_invalidate_and_force(self) -> None:
        files = {
            "/ws/ROOT": b"",
            "/ws/blob.bin": b"\x11\x22\x33\x44",
            "/ws/helper.mw": (
                b"// @import \"nonexistent.mw\"\n"
                b"@const VAL = 0xAA\n"
                b"data @at ? { @incbin \"./blob.bin\" }\n"
            ),
            "/ws/prog.mw": (
                b"h @import \"./helper.mw\"\n"
                b"/* @output \"/nonexistent.bin\" */\n"
                b"out @at 0 {\n"
                b"  @u8 h::VAL\n"
                b"  @place h::data\n"
                b"  @text \"@import \\\"not_a_real_import.mw\\\"\"\n"
                b"}\n"
                b"@output \"%/prog.bin\" out\n"
            ),
        }
        disk, sim = self._make_sim(files)

        # 1. Cold build produces output
        r1 = sim.run_command("mwa /ws/prog.mw")
        self.assertEqual(r1.exit_code, 0, r1.stdout)
        self.assertIn("Wrote output /ws/build/prog.bin.", r1.stdout)
        self.assertEqual(disk.read_file("/ws/build/prog.bin")[:5], b"\xAA\x11\x22\x33\x44")
        seq1 = disk.get_write_seq("/ws/build/prog.bin")
        assert seq1 is not None

        # 2. Second run reports up-to-date output (no rewrite, far fewer steps)
        r2 = sim.run_command("mwa /ws/prog.mw")
        self.assertEqual(r2.exit_code, 0, r2.stdout)
        self.assertEqual(
            r2.stdout, "Confirmed up-to-date output /ws/build/prog.bin.\n"
        )
        self.assertEqual(disk.get_write_seq("/ws/build/prog.bin"), seq1)
        self.assertLess(r2.steps, r1.steps)

        # 3. Touching transitive @import invalidates and rebuilds
        self.assertEqual(sim.run_command("touch /ws/helper.mw").exit_code, 0)
        r3 = sim.run_command("mwa /ws/prog.mw")
        self.assertEqual(r3.exit_code, 0, r3.stdout)
        self.assertIn("Wrote output /ws/build/prog.bin.", r3.stdout)
        seq3 = disk.get_write_seq("/ws/build/prog.bin")
        assert seq3 is not None and seq3 > seq1

        # 4. Touching @incbin invalidates and rebuilds
        self.assertEqual(sim.run_command("touch /ws/blob.bin").exit_code, 0)
        r4 = sim.run_command("mwa /ws/prog.mw")
        self.assertEqual(r4.exit_code, 0, r4.stdout)
        self.assertIn("Wrote output /ws/build/prog.bin.", r4.stdout)
        seq4 = disk.get_write_seq("/ws/build/prog.bin")
        assert seq4 is not None and seq4 > seq3

        # 5. `-f` forces rebuild even when up to date
        r5 = sim.run_command("mwa -f /ws/prog.mw")
        self.assertEqual(r5.exit_code, 0, r5.stdout)
        self.assertIn("Wrote output /ws/build/prog.bin.", r5.stdout)
        seq5 = disk.get_write_seq("/ws/build/prog.bin")
        assert seq5 is not None and seq5 > seq4

    def test_mwc_incremental_lazy_core_compiler_invalidation_and_force(self) -> None:
        files = {
            "/ws/ROOT": b"",
            "/dos/bin/mwa.oex": self.mwa_oex.read_bytes(),
            "/ws/mod.mw": (
                b"code @at ? @align 4 {\n"
                b"  @fn add1(x: u32) -> u32 { return x + 1; }\n"
                b"}\n"
            ),
            "/ws/main.mw": (
                b"m @import \"./mod.mw\"\n"
                b"main @at 0 @align 4 {\n"
                b"  @fn entry() -> u32 { return m::code::add1(41); }\n"
                b"  @place m::code\n"
                b"}\n"
                b"@output \"%/app.bin\" main\n"
            ),
        }
        disk, sim = self._make_sim(files)

        # 1. Cold build writes .core.mw and chains to mwa -> app.bin
        r1 = sim.run_command("mwc /ws/main.mw")
        self.assertEqual(r1.exit_code, 0, r1.stdout)
        self.assertIn("Wrote output /ws/build/app.bin.", r1.stdout)
        core_seq1 = disk.get_write_seq("/ws/build/main.core.mw")
        out_seq1 = disk.get_write_seq("/ws/build/app.bin")
        assert core_seq1 is not None and out_seq1 is not None

        # 2. Second run reports up-to-date output WITHOUT touching .core.mw or queueing mwa
        r2 = sim.run_command("mwc /ws/main.mw")
        self.assertEqual(r2.exit_code, 0, r2.stdout)
        self.assertEqual(
            r2.stdout, "Confirmed up-to-date output /ws/build/app.bin.\n"
        )
        self.assertEqual(disk.get_write_seq("/ws/build/main.core.mw"), core_seq1)
        self.assertEqual(disk.get_write_seq("/ws/build/app.bin"), out_seq1)
        self.assertLess(r2.steps, r1.steps // 2)

        # 3. Touching @import mod.mw rebuilds both .core.mw and app.bin
        self.assertEqual(sim.run_command("touch /ws/mod.mw").exit_code, 0)
        r3 = sim.run_command("mwc /ws/main.mw")
        self.assertEqual(r3.exit_code, 0, r3.stdout)
        self.assertIn("Wrote output /ws/build/app.bin.", r3.stdout)
        out_seq3 = disk.get_write_seq("/ws/build/app.bin")
        assert out_seq3 is not None and out_seq3 > out_seq1

        # 4. Touching /dos/bin/mwa.oex (compiler binary) invalidates and rebuilds
        self.assertEqual(sim.run_command("touch /dos/bin/mwa.oex").exit_code, 0)
        r4 = sim.run_command("mwc /ws/main.mw")
        self.assertEqual(r4.exit_code, 0, r4.stdout)
        self.assertIn("Wrote output /ws/build/app.bin.", r4.stdout)
        out_seq4 = disk.get_write_seq("/ws/build/app.bin")
        assert out_seq4 is not None and out_seq4 > out_seq3

        # 5. `mwc -f` forces full rebuild (lowering + mwa -f)
        r5 = sim.run_command("mwc -f /ws/main.mw")
        self.assertEqual(r5.exit_code, 0, r5.stdout)
        self.assertIn("Wrote output /ws/build/app.bin.", r5.stdout)
        out_seq5 = disk.get_write_seq("/ws/build/app.bin")
        assert out_seq5 is not None and out_seq5 > out_seq4


if __name__ == "__main__":
    unittest.main()
