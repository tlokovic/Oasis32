#!/usr/bin/env python3
"""End-to-end DosSim tests for native `o32/dos/tools/write_obt/main.mw`."""

from __future__ import annotations

import struct
import subprocess
import sys
import unittest
import zlib
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = REPO_ROOT / "host" / "tools"
MIDWAY_PY_DIR = REPO_ROOT / "host" / "midway" / "python"

for _d in (str(TOOLS_DIR), str(MIDWAY_PY_DIR)):
    if _d not in sys.path:
        sys.path.insert(0, _d)

from dos_sim import DosSim, VirtualOafsDisk

OBT_MAGIC = 0x3233414F
SECTOR_SIZE = 512


def _make_obt(payload: bytes, extra_tail: bytes = b"") -> bytes:
    crc = zlib.crc32(payload) & 0xFFFFFFFF
    hdr = struct.pack(
        "<IIIII12s",
        OBT_MAGIC,
        0x2000_0000,
        0x2000_0000,
        len(payload),
        crc,
        bytes(12),
    )
    return hdr + payload + extra_tail


def _pad_sectors(data: bytes) -> bytes:
    rem = len(data) % SECTOR_SIZE
    return data if rem == 0 else data + bytes(SECTOR_SIZE - rem)


class TestNativeWriteObt(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        mwc_py = MIDWAY_PY_DIR / "mwc.py"
        src = REPO_ROOT / "o32" / "dos" / "tools" / "write_obt" / "main.mw"
        proc = subprocess.run(
            [sys.executable, str(mwc_py), str(src)],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"Failed to compile write_obt/main.mw:\n{proc.stdout}\n{proc.stderr}"
            )
        cls.oex_bytes = (
            REPO_ROOT / "o32" / "build" / "dos" / "tools" / "write_obt" / "write_obt.oex"
        ).read_bytes()

    def test_in_place_write_real_dos_obt_preserves_user_volume(self) -> None:
        dos_obt_path = REPO_ROOT / "o32" / "build" / "dos" / "dos.obt"
        if not dos_obt_path.is_file():
            self.skipTest("o32/build/dos/dos.obt not built yet")
        dos_obt = dos_obt_path.read_bytes()

        disk = VirtualOafsDisk(user_sectors=16384)
        disk.format_user_volume(
            files={
                "/dos/bin/write_obt.oex": self.oex_bytes,
                "/work/dos.obt": dos_obt,
                "/work/sentinel.txt": b"untouched user file\n",
            },
            dirs=["/tmp"],
        )
        sim = DosSim(disk, cwd="/work", responses=["yes"])
        res = sim.run_command("write_obt dos.obt", max_steps=1_000_000_000)
        self.assertEqual(res.exit_code, 0, msg=res.stdout)

        expected_padded = _pad_sectors(dos_obt)
        n_secs = len(expected_padded) // SECTOR_SIZE
        got_raw = b"".join(disk.read_sector(lba) for lba in range(n_secs))
        self.assertEqual(got_raw, expected_padded)
        # User OAFS volume at LBA 65536+ must remain 100% intact
        self.assertEqual(disk.read_file("/work/sentinel.txt"), b"untouched user file\n")

    def test_swap_mode_multipass_and_removal_latch_guardrail(self) -> None:
        # 700 KiB bundled image -> 3 passes (320K + 320K + 60K)
        payload = bytes((i * 41 + 9) & 0xFF for i in range(4096))
        tail = bytes((i * 17 + 3) & 0xFF for i in range(700 * 1024 - 32 - 4096 + 77))
        obt_bytes = _make_obt(payload, extra_tail=tail)

        source_disk = VirtualOafsDisk(user_sectors=8192)
        source_disk.format_user_volume(
            files={
                "/dos/bin/write_obt.oex": self.oex_bytes,
                "/work/big.obt": obt_bytes,
            },
            dirs=["/tmp"],
        )
        target_disk = VirtualOafsDisk(user_sectors=8192)

        # Simulate:
        #   1. "yes" to begin
        #   2. Pass 1: user forgets to swap (READY still set) -> guardrail catches it!
        #   3. Pass 1: user swaps to TARGET (PRESENT=1, READY=0)
        #   4..9: alternating SOURCE / TARGET swaps for all 3 passes
        step = {"i": 0, "forgot_once": False}

        def on_resp(prompt: str, sim_obj: DosSim) -> str:
            idx = step["i"]
            step["i"] += 1
            if idx == 0:
                return "yes"
            if not step["forgot_once"]:
                # Forget to swap card on first TARGET prompt: disk_status stays READY
                step["forgot_once"] = True
                return ""
            # Toggle between source_disk and target_disk, tripping removal latch
            if sim_obj.disk is source_disk:
                sim_obj.disk = target_disk
            else:
                sim_obj.disk = source_disk
            sim_obj.disk_status = 1  # PRESENT=1, READY=0 (removal latch tripped)
            return ""

        sim = DosSim(source_disk, cwd="/work", on_response=on_resp)
        res = sim.run_command("write_obt -s big.obt", max_steps=1_000_000_000)
        self.assertEqual(res.exit_code, 0, msg=res.stdout)
        self.assertIn("Card was not removed!", res.stdout)
        self.assertIn("3 passes", res.stdout)
        # Source disk must be back in the slot and untouched at LBA 0
        self.assertIs(sim.disk, source_disk)
        self.assertEqual(source_disk.read_sector(0), bytes(SECTOR_SIZE))
        # Target disk must have exact padded image at LBA 0..N-1
        expected_padded = _pad_sectors(obt_bytes)
        n_secs = len(expected_padded) // SECTOR_SIZE
        got_raw = b"".join(target_disk.read_sector(lba) for lba in range(n_secs))
        self.assertEqual(got_raw, expected_padded)

    def test_bad_crc_and_abort_do_not_touch_disk(self) -> None:
        good = _make_obt(b"hello oasis32 boot payload!" * 10)
        bad = bytearray(good)
        bad[40] ^= 0xFF

        disk = VirtualOafsDisk(user_sectors=4096)
        disk.format_user_volume(
            files={
                "/dos/bin/write_obt.oex": self.oex_bytes,
                "/work/good.obt": good,
                "/work/bad.obt": bytes(bad),
            },
            dirs=["/tmp"],
        )

        # Bad CRC rejected before prompting
        sim1 = DosSim(disk, cwd="/work", responses=["yes"])
        res1 = sim1.run_command("write_obt bad.obt", max_steps=50_000_000)
        self.assertNotEqual(res1.exit_code, 0)
        self.assertIn("CRC-32 mismatch", res1.stdout)
        self.assertEqual(disk.read_sector(0), bytes(SECTOR_SIZE))

        # Typing "no" aborts without writing
        sim2 = DosSim(disk, cwd="/work", responses=["no"])
        res2 = sim2.run_command("write_obt good.obt", max_steps=50_000_000)
        self.assertNotEqual(res2.exit_code, 0)
        self.assertIn("Aborted", res2.stdout)
        self.assertEqual(disk.read_sector(0), bytes(SECTOR_SIZE))


if __name__ == "__main__":
    unittest.main()
