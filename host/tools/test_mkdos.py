#!/usr/bin/env python3
"""End-to-end DosSim parity tests for native `o32/dos/tools/mkdos/main.mw`."""

from __future__ import annotations

import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
TOOLS_DIR = REPO_ROOT / "host" / "tools"
OASIS_CLI_DIR = TOOLS_DIR / "oasis_cli"
MIDWAY_PY_DIR = REPO_ROOT / "host" / "midway" / "python"

for _d in (str(TOOLS_DIR), str(OASIS_CLI_DIR), str(MIDWAY_PY_DIR)):
    if _d not in sys.path:
        sys.path.insert(0, _d)

from dos_sim import DosSim, VirtualOafsDisk
from mkdos import BOOT_HEADER_MAGIC, build_dos_bundle


def _make_fake_kernel(payload: bytes) -> bytes:
    hdr = struct.pack(
        "<IIIII12s",
        BOOT_HEADER_MAGIC,
        0x2000_0000,
        0x2000_0000,
        len(payload),
        0,
        bytes(12),
    )
    return hdr + payload


class TestNativeMkdos(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        mwc_py = MIDWAY_PY_DIR / "mwc.py"
        src = REPO_ROOT / "o32" / "dos" / "tools" / "mkdos" / "main.mw"
        proc = subprocess.run(
            [sys.executable, str(mwc_py), str(src)],
            cwd=str(REPO_ROOT),
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"Failed to compile mkdos/main.mw:\n{proc.stdout}\n{proc.stderr}"
            )
        cls.oex_bytes = (
            REPO_ROOT / "o32" / "build" / "dos" / "tools" / "mkdos" / "mkdos.oex"
        ).read_bytes()

    def test_byte_for_byte_parity_synthetic_all_directives(self) -> None:
        """Exercise DIR, FILE, TEXTFILE (CRLF), GLOB, TEXTGLOB, TREE, TEXTTREE, and --output."""
        kernel = _make_fake_kernel(bytes((i * 19 + 5) & 0xFF for i in range(600)))
        manifest_text = (
            "# Synthetic test manifest\n"
            "KERNEL      ^/build/dos/kernel.obt\n"
            "OUTPUT      ^/build/dos/bundle.obt\n"
            "SUPER_LBA   4\n"
            "MAX_END_LBA 512\n"
            "LABEL       TEST_VOL\n"
            "DIR /empty_dir\n"
            "DIR /dos/bin\n"
            "FILE /dos/bin/z.bin ^/data/z.bin\n"
            "FILE /dos/bin/a.bin ^/data/a.bin\n"
            "TEXTFILE /dos/readme.txt ^/data/readme.txt\n"
            "TEXTGLOB /dos/help ^/help/*.txt\n"
            "TEXTTREE /dos/lib ^/lib *.mw !*_test.mw !sub/skip.mw\n"
        )
        tree_files: dict[str, bytes] = {
            "ROOT": b"",
            "dos/test.manifest": manifest_text.encode("ascii"),
            "build/dos/kernel.obt": kernel,
            "data/z.bin": b"",  # 0-byte binary file
            "data/a.bin": bytes(range(256)) * 3,  # multi-block binary file
            "data/readme.txt": b"line1\r\nline2\r\nlonely\rend\r",  # CRLF + lone CR
            "help/b.txt": b"beta\r\n",
            "help/a.txt": b"alpha\r\n",
            "help/ignore.md": b"not matched\n",
            "lib/core.mw": b"// core\r\n",
            "lib/core_test.mw": b"// excluded\r\n",
            "lib/sub/keep.mw": b"// keep\r\n",
            "lib/sub/skip.mw": b"// excluded by rel\r\n",
        }

        with tempfile.TemporaryDirectory() as tmp:
            ws = Path(tmp) / "proj"
            for rel, data in tree_files.items():
                p = ws / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(data)

            out_path, _ksz, _secs, _total = build_dos_bundle(ws / "dos" / "test.manifest")
            expected = out_path.read_bytes()

        virt_files = {"/dos/bin/mkdos.oex": self.oex_bytes}
        for rel, data in tree_files.items():
            virt_files[f"/proj/{rel}"] = data

        disk = VirtualOafsDisk(user_sectors=8192)
        disk.format_user_volume(files=virt_files, dirs=["/tmp"])
        sim = DosSim(disk, cwd="/proj/dos")
        res = sim.run_command("mkdos ./test.manifest", max_steps=100_000_000)
        self.assertEqual(res.exit_code, 0, msg=res.stdout)

        got = disk.read_file("/proj/build/dos/bundle.obt")
        self.assertIsNotNone(got)
        self.assertEqual(got, expected)

    def test_byte_for_byte_parity_real_dos_manifest(self) -> None:
        """Compare native `mkdos.oex` vs host `mkdos.py` on the real `o32/dos/dos.manifest`."""
        dos_manifest = REPO_ROOT / "o32" / "dos" / "dos.manifest"
        dos_kernel = REPO_ROOT / "o32" / "build" / "dos" / "dos_kernel.obt"
        if not dos_kernel.is_file():
            self.skipTest("o32/build/dos/dos_kernel.obt not built yet")

        # Run host mkdos.py into a temporary output path
        with tempfile.TemporaryDirectory() as tmp:
            host_out = Path(tmp) / "dos_host.obt"
            try:
                build_dos_bundle(dos_manifest, output_override=host_out)
            except FileNotFoundError as exc:
                self.skipTest(f"missing built artifact for dos.manifest: {exc}")
            expected = host_out.read_bytes()

        # Seed virtual disk with o32/ sources + o32/build/ artifacts referenced by dos.manifest
        virt_files: dict[str, bytes] = {
            "/dos/bin/mkdos.oex": self.oex_bytes,
            "/o32/ROOT": b"",
            "/o32/dos/dos.manifest": dos_manifest.read_bytes(),
            "/o32/dos/private/banner.txt": (
                REPO_ROOT / "o32" / "dos" / "private" / "banner.txt"
            ).read_bytes(),
            "/o32/midway/errors.txt": (
                REPO_ROOT / "o32" / "midway" / "errors.txt"
            ).read_bytes(),
            "/o32/midway/helpfiles/midway-oasis32.txt": (
                REPO_ROOT / "o32" / "midway" / "helpfiles" / "midway-oasis32.txt"
            ).read_bytes(),
            "/o32/build/dos/dos_kernel.obt": dos_kernel.read_bytes(),
            "/o32/build/midway/mwa/mwa.oex": (
                REPO_ROOT / "o32" / "build" / "midway" / "mwa" / "mwa.oex"
            ).read_bytes(),
            "/o32/build/midway/mwc/mwc.oex": (
                REPO_ROOT / "o32" / "build" / "midway" / "mwc" / "mwc.oex"
            ).read_bytes(),
        }
        for oex in sorted((REPO_ROOT / "o32" / "build" / "dos" / "tools").glob("*/*.oex")):
            rel = oex.relative_to(REPO_ROOT / "o32").as_posix()
            virt_files[f"/o32/{rel}"] = oex.read_bytes()
        for hf in sorted((REPO_ROOT / "o32" / "helpfiles").glob("*.txt")):
            virt_files[f"/o32/helpfiles/{hf.name}"] = hf.read_bytes()
        for lib_f in sorted((REPO_ROOT / "o32" / "lib").rglob("*.mw")):
            rel = lib_f.relative_to(REPO_ROOT / "o32").as_posix()
            virt_files[f"/o32/{rel}"] = lib_f.read_bytes()

        disk = VirtualOafsDisk(user_sectors=32768)
        disk.format_user_volume(files=virt_files, dirs=["/tmp"])
        sim = DosSim(disk, cwd="/o32/dos")
        res = sim.run_command("mkdos ./dos.manifest", max_steps=1_000_000_000)
        self.assertEqual(res.exit_code, 0, msg=res.stdout)

        got = disk.read_file("/o32/build/dos/dos.obt")
        self.assertIsNotNone(got)
        self.assertEqual(len(got), len(expected))
        self.assertEqual(got, expected)


if __name__ == "__main__":
    unittest.main()
