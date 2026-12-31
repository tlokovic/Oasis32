#!/usr/bin/env python3
"""Unit & integration tests for `tools/dos_sim.py` headless DOS-CLI `.oex` runner."""

from __future__ import annotations

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(REPO_ROOT / "host" / "tools"))
sys.path.insert(0, str(REPO_ROOT / "host" / "midway" / "python"))

from dos_sim import DosSim, VirtualOafsDisk  # noqa: E402
from rv32_sim import SimTrap  # noqa: E402

MWC = REPO_ROOT / "host" / "midway" / "python" / "mwc.py"


def _compile_tool_if_needed(rel_mw: str, rel_out: str) -> Path:
    built = REPO_ROOT / rel_out
    if built.is_file():
        return built
    proc = subprocess.run(
        [sys.executable, str(MWC), str(REPO_ROOT / rel_mw)],
        capture_output=True,
        text=True,
        check=False,
    )
    if proc.returncode != 0:
        raise RuntimeError(f"failed to compile {rel_mw}: {proc.stderr}")
    return built


class DosSimTests(unittest.TestCase):
    def test_real_dos_tools_and_cmdqueue_chaining(self) -> None:
        cat_oex = _compile_tool_if_needed("o32/dos/tools/cat/main.mw", "o32/build/dos/tools/cat/cat.oex")
        mkdir_oex = _compile_tool_if_needed("o32/dos/tools/mkdir/main.mw", "o32/build/dos/tools/mkdir/mkdir.oex")
        cp_oex = _compile_tool_if_needed("o32/dos/tools/cp/main.mw", "o32/build/dos/tools/cp/cp.oex")
        ls_oex = _compile_tool_if_needed("o32/dos/tools/ls/main.mw", "o32/build/dos/tools/ls/ls.oex")

        disk = VirtualOafsDisk()
        disk.format_user_volume(
            dirs=["/tmp"],
            files={
                "/hello.txt": b"Hello from virtual OAFS!\n",
                "/tmp/cmdqueue": b"cat /sub/copy.txt\n",
            },
        )
        sim = DosSim(
            disk,
            host_bins={
                "cat": cat_oex,
                "mkdir": mkdir_oex,
                "cp": cp_oex,
                "ls": ls_oex,
            },
        )

        # 1. mkdir creates /sub on the virtual OAFS disk via real lib/oafs RV32 code
        res = sim.run_oex(mkdir_oex, ["/dos/bin/mkdir.oex", "/sub"])
        self.assertEqual(res.exit_code, 0, res.stdout)
        self.assertIsNotNone(disk.list_dir("/sub"))

        # 2. cp copies /hello.txt -> /sub/copy.txt, then /tmp/cmdqueue chains to `cat /sub/copy.txt`
        res2 = sim.run_command("cp /hello.txt /sub/copy.txt")
        self.assertEqual(res2.exit_code, 0, res2.stdout)
        self.assertEqual(disk.read_file("/sub/copy.txt"), b"Hello from virtual OAFS!\n")
        self.assertIn("Hello from virtual OAFS!", res2.stdout)
        # /tmp/cmdqueue should now be empty
        self.assertEqual(disk.read_file("/tmp/cmdqueue"), b"")

        # 3. ls with relative cwd via GET_CWD
        sim.cwd = "/sub"
        res3 = sim.run_command("ls")
        self.assertEqual(res3.exit_code, 0, res3.stdout)
        self.assertIn("copy.txt", res3.stdout)

    def test_unsupported_ecall_still_traps(self) -> None:
        src = """\
bios @import "bios/bios.mw"
dos  @import "dos/dos.mw"
oaex @import "dos/oaex.mw"

main @at ? @align 4 {
  @asm_fn entry() -> i32 {
    li a7, bios::VIDEO_WAIT_VSYNC
    ecall
    li a0, 0
    ret
  }
}

memmap @at dos::memmap::tpa::start..dos::memmap::tpa::end {
  app {
    @place main
    @align 4
  }
}

exe @at 0 {
  @inst oaex::exe_file(memmap::app, main::entry)
}
@output "bad_ecall.oex" exe
"""
        with tempfile.TemporaryDirectory() as tmp:
            tmp_path = Path(tmp)
            mw = tmp_path / "bad_ecall.mw"
            mw.write_text(src, encoding="utf-8")
            proc = subprocess.run(
                [sys.executable, str(MWC), "-I", str(REPO_ROOT / "o32" / "lib"), "--out-dir", str(tmp_path), str(mw)],
                capture_output=True,
                text=True,
                check=False,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)
            sim = DosSim()
            with self.assertRaises(SimTrap):
                sim.run_oex(tmp_path / "bad_ecall.oex", ["/bad_ecall.oex"])

    def test_mwc_core_path_placement_and_cleanup(self) -> None:
        mwc_oex = _compile_tool_if_needed("o32/midway/mwc/main.mw", "o32/build/midway/mwc/mwc.oex")
        mwa_oex = _compile_tool_if_needed("o32/midway/mwa/main.mw", "o32/build/midway/mwa/mwa.oex")
        rm_oex = _compile_tool_if_needed("o32/dos/tools/rm/main.mw", "o32/build/dos/tools/rm/rm.oex")

        ws_src = (
            "blob @at 0 {\n"
            "  @u32 0x12345678\n"
            "}\n"
            "@output \"%/app.bin\" blob\n"
        ).encode("ascii")
        standalone_src = (
            "blob @at 0 {\n"
            "  @u32 0xAABBCCDD\n"
            "}\n"
            "@output \"hello.bin\" blob\n"
        ).encode("ascii")

        disk = VirtualOafsDisk()
        disk.format_user_volume(
            dirs=["/tmp"],
            files={
                "/ws/ROOT": b"",
                "/ws/app/main.mw": ws_src,
                "/scratch/hello.mw": standalone_src,
            },
        )
        sim = DosSim(
            disk,
            host_bins={
                "mwc": mwc_oex,
                "mwa": mwa_oex,
                "rm": rm_oex,
            },
        )

        # 1. Workspace with ROOT: .core.mw written to build mirror and kept (no rm)
        res_ws = sim.run_command("mwc /ws/app/main.mw")
        self.assertEqual(res_ws.exit_code, 0, res_ws.stdout)
        self.assertEqual(disk.read_file("/ws/build/app/app.bin"), b"\x78\x56\x34\x12")
        self.assertIsNotNone(disk.read_file("/ws/build/app/main.core.mw"))
        self.assertIsNone(disk.read_file("/tmp/main.core.mw"))

        # 2. Standalone (no ROOT): .core.mw written to /tmp and removed by default
        res_sa = sim.run_command("mwc /scratch/hello.mw")
        self.assertEqual(res_sa.exit_code, 0, res_sa.stdout)
        self.assertEqual(disk.read_file("/scratch/hello.bin"), b"\xDD\xCC\xBB\xAA")
        self.assertIsNone(disk.read_file("/tmp/hello.core.mw"))
        self.assertIsNone(disk.read_file("/scratch/hello.core.mw"))

        # 3. Standalone (no ROOT) with --nocleanup: /tmp/hello.core.mw kept
        res_nc = sim.run_command("mwc --nocleanup /scratch/hello.mw")
        self.assertEqual(res_nc.exit_code, 0, res_nc.stdout)
        self.assertIsNotNone(disk.read_file("/tmp/hello.core.mw"))


if __name__ == "__main__":
    unittest.main()
