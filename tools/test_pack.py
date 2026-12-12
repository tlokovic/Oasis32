#!/usr/bin/env python3
"""Unit tests for Oasis32 host `.pack` tools (`pack_core`, `oasis32_pack`, `oasis32_unpack`)."""

from __future__ import annotations

import io
import os
import struct
import tempfile
import unittest
from contextlib import redirect_stdout

import oasis32_pack
import oasis32_unpack
import pack_core as pc


def _make_fake_oaex(payload: bytes = b"\x13\x00\x00\x00" * 16) -> bytes:
    crc = pc.crc32_ieee(payload)
    hdr = struct.pack(
        "<IIIII12s",
        pc.DOS_EXE_HEADER_MAGIC,
        0x20010000,
        0x20010000,
        len(payload),
        crc,
        b"\x00" * 12,
    )
    return hdr + payload


class PackCoreTests(unittest.TestCase):
    def test_header_roundtrip_and_crc_protection(self) -> None:
        hdr_bytes = pc.encode_header(
            flags=pc.PACK_FLAG_UNPACK_AT_ROOT,
            stored_size=123,
            uncomp_size=123,
            payload_crc32=0xDEADBEEF,
            entry_count=4,
        )
        self.assertEqual(len(hdr_bytes), 32)
        hdr = pc.decode_and_validate_header(hdr_bytes, 32 + 123)
        self.assertTrue(hdr.unpack_at_root)
        self.assertEqual(hdr.stored_size, 123)
        self.assertEqual(hdr.payload_crc32, 0xDEADBEEF)
        self.assertEqual(hdr.entry_count, 4)

        # Flipping unpack_at_root bit without updating header_crc32 must fail
        tampered = bytearray(hdr_bytes)
        tampered[6] ^= 1
        with self.assertRaises(pc.PackError):
            pc.decode_and_validate_header(bytes(tampered), 32 + 123)

        # Trailing byte must fail
        with self.assertRaises(pc.PackError):
            pc.decode_and_validate_header(hdr_bytes, 32 + 124)

    def test_path_validation(self) -> None:
        self.assertEqual(pc.validate_rel_path(b"a/b/c.txt"), "a/b/c.txt")
        self.assertEqual(pc.validate_rel_path(b".hid/.../..foo"), ".hid/.../..foo")
        self.assertEqual(pc.validate_rel_path(b"x" * 47), "x" * 47)

        for bad in [
            b"",
            b"/abs",
            b"trail/",
            b"a//b",
            b".",
            b"..",
            b"a/./b",
            b"a/../b",
            b"a\x00b",
            b"x" * 48,
            b"a" * 256,
        ]:
            with self.assertRaises(pc.PackError, msg=f"should reject {bad!r}"):
                pc.validate_rel_path(bad)

    def test_pack_unpack_roundtrip_including_empty_dir_and_sfx(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            src = os.path.join(tmp, "src")
            os.makedirs(os.path.join(src, "empty_sub"))
            os.makedirs(os.path.join(src, "sub", "deep"))
            with open(os.path.join(src, "hello.txt"), "wb") as f:
                f.write(b"hello\x00world\n")
            with open(os.path.join(src, "sub", "deep", "bin.dat"), "wb") as f:
                f.write(bytes(range(256)) * 300)  # > STREAM_CHUNK_SIZE

            arc = os.path.join(tmp, "out.oasis32-pack")
            rc = oasis32_pack.main(["-r", src, arc])
            self.assertEqual(rc, 0)

            # Reject output inside source tree
            self.assertNotEqual(
                oasis32_pack.main([src, os.path.join(src, "inside.pack")]), 0
            )

            # List mode
            buf = io.StringIO()
            with redirect_stdout(buf):
                rc = oasis32_unpack.main(["-l", arc])
            self.assertEqual(rc, 0)
            out_txt = buf.getvalue()
            self.assertIn("empty_sub/", out_txt)
            self.assertIn("sub/deep/bin.dat", out_txt)
            self.assertIn("unpack_at_root", out_txt)

            # Extract to nonexistent dest_dir (parent exists)
            dst = os.path.join(tmp, "extracted")
            rc = oasis32_unpack.main(["-f", arc, dst])
            self.assertEqual(rc, 0)
            self.assertTrue(os.path.isdir(os.path.join(dst, "empty_sub")))
            with open(os.path.join(dst, "hello.txt"), "rb") as f:
                self.assertEqual(f.read(), b"hello\x00world\n")
            with open(os.path.join(dst, "sub", "deep", "bin.dat"), "rb") as f:
                self.assertEqual(f.read(), bytes(range(256)) * 300)

            # Self-extracting mode
            stub = os.path.join(tmp, "unpack.oasis32-exe")
            with open(stub, "wb") as f:
                f.write(_make_fake_oaex())
            sfx = os.path.join(tmp, "installer.oasis32-exe")
            rc = oasis32_pack.main(["-x", stub, src, sfx])
            self.assertEqual(rc, 0)

            dst2 = os.path.join(tmp, "extracted_sfx")
            rc = oasis32_unpack.main(["-f", sfx, dst2])
            self.assertEqual(rc, 0)
            self.assertTrue(os.path.isdir(os.path.join(dst2, "empty_sub")))

            # Missing parent for dest_dir must fail (no mkdir -p)
            rc = oasis32_unpack.main(["-f", arc, os.path.join(tmp, "no_parent", "dst")])
            self.assertNotEqual(rc, 0)

    def test_empty_directory_archive(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            src = os.path.join(tmp, "empty")
            os.mkdir(src)
            arc = os.path.join(tmp, "empty.pack")
            hdr = pc.create_pack(src, arc)
            self.assertEqual(hdr.entry_count, 0)
            self.assertEqual(hdr.stored_size, 0)
            self.assertEqual(hdr.payload_crc32, 0)
            self.assertEqual(os.path.getsize(arc), 32)

            dst = os.path.join(tmp, "out")
            self.assertEqual(oasis32_unpack.main(["-f", arc, dst]), 0)
            self.assertTrue(os.path.isdir(dst))
            self.assertEqual(os.listdir(dst), [])


if __name__ == "__main__":
    unittest.main()
