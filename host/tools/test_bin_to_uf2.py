#!/usr/bin/env python3
"""Unit tests for `tools/oasis_cli/bin_to_uf2.py`."""

from __future__ import annotations

import struct
import sys
import tempfile
import unittest
from pathlib import Path

_OASIS_CLI = Path(__file__).resolve().parent / "oasis_cli"
if str(_OASIS_CLI) not in sys.path:
    sys.path.insert(0, str(_OASIS_CLI))

import bin_to_uf2 as u  # noqa: E402


class BinToUf2Tests(unittest.TestCase):
    def test_single_partial_block_with_abs_block(self) -> None:
        payload = bytes(range(10))
        uf2 = u.bin_to_uf2_bytes(payload)
        self.assertEqual(len(uf2), 2 * 512)

        # Block 0: RP2350-E10 abs-block
        hdr0 = struct.unpack_from("<8I", uf2, 0)
        self.assertEqual(hdr0[0], u.UF2_MAGIC_START0)
        self.assertEqual(hdr0[1], u.UF2_MAGIC_START1)
        self.assertEqual(hdr0[2], u.UF2_FLAG_FAMILY_ID_PRESENT | u.UF2_FLAG_EXTENSION_TAGS_PRESENT)
        self.assertEqual(hdr0[3], u.RP2350_E10_ABS_ADDR)
        self.assertEqual(hdr0[4], 256)
        self.assertEqual(hdr0[5], 0)
        self.assertEqual(hdr0[6], 2)
        self.assertEqual(hdr0[7], u.RP2350_FAMILY_ABSOLUTE)
        self.assertEqual(uf2[32:288], b"\xEF" * 256)
        self.assertEqual(struct.unpack_from("<I", uf2, 288)[0], u.UF2_EXTENSION_RP2_IGNORE_BLOCK)
        self.assertEqual(struct.unpack_from("<I", uf2, 508)[0], u.UF2_MAGIC_END)

        # Block 1: Payload block 0/1 zero-padded to 256 bytes
        hdr1 = struct.unpack_from("<8I", uf2, 512)
        self.assertEqual(hdr1[2], u.UF2_FLAG_FAMILY_ID_PRESENT)
        self.assertEqual(hdr1[3], 0x1000_0000)
        self.assertEqual(hdr1[4], 256)
        self.assertEqual(hdr1[5], 0)
        self.assertEqual(hdr1[6], 1)
        self.assertEqual(hdr1[7], u.RP2350_FAMILY_RISCV)
        self.assertEqual(uf2[512 + 32 : 512 + 42], payload)
        self.assertEqual(uf2[512 + 42 : 512 + 288], b"\x00" * (256 - 10))
        self.assertEqual(struct.unpack_from("<I", uf2, 1020)[0], u.UF2_MAGIC_END)

    def test_multi_block_exact_boundary(self) -> None:
        payload = bytes((i * 7) & 0xFF for i in range(512))
        uf2 = u.bin_to_uf2_bytes(payload)
        self.assertEqual(len(uf2), 3 * 512)
        for bno in range(2):
            off = (bno + 1) * 512
            hdr = struct.unpack_from("<8I", uf2, off)
            self.assertEqual(hdr[3], 0x1000_0000 + bno * 256)
            self.assertEqual(hdr[5], bno)
            self.assertEqual(hdr[6], 2)
            self.assertEqual(uf2[off + 32 : off + 288], payload[bno * 256 : (bno + 1) * 256])

    def test_empty_input_rejected(self) -> None:
        with self.assertRaises(ValueError):
            u.bin_to_uf2_bytes(b"")

    def test_cli_roundtrip(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            p_in = Path(tmp) / "fw.bin"
            p_out = Path(tmp) / "sub" / "fw.uf2"
            p_in.write_bytes(b"\xAA\xBB\xCC")
            rc = u.main([str(p_in), str(p_out)])
            self.assertEqual(rc, 0)
            self.assertEqual(p_out.read_bytes(), u.bin_to_uf2_bytes(b"\xAA\xBB\xCC"))


if __name__ == "__main__":
    unittest.main()
