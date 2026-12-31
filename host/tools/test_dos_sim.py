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
        self.assertIn("Wrote output /ws/build/app/app.bin.\n", res_ws.stdout)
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

    def test_mwc_and_mwa_write_er_compatible_error_log(self) -> None:
        mwc_oex = _compile_tool_if_needed("o32/midway/mwc/main.mw", "o32/build/midway/mwc/mwc.oex")
        mwa_oex = _compile_tool_if_needed("o32/midway/mwa/main.mw", "o32/build/midway/mwa/mwa.oex")
        errors_txt = (REPO_ROOT / "o32" / "midway" / "errors.txt").read_bytes().replace(b"\r\n", b"\n")

        bad_plus = (
            "code @at 0 {\n"
            "  @fn f() -> u32 {\n"
            "    return bogus_var;\n"
            "  }\n"
            "}\n"
            "@output \"%/out.bin\" code\n"
        ).encode("ascii")
        bad_asm = (
            "blob @at 0 {\n"
            "  @assert 0, \"boom\"\n"
            "  @u32 1\n"
            "}\n"
            "@output \"%/out.bin\" blob\n"
        ).encode("ascii")
        good_src = (
            "blob @at 0 {\n"
            "  @u32 42\n"
            "}\n"
            "@output \"%/ok.bin\" blob\n"
        ).encode("ascii")

        disk = VirtualOafsDisk()
        disk.format_user_volume(
            dirs=["/tmp"],
            files={
                "/dos/lib/midway/errors.txt": errors_txt,
                "/ws/ROOT": b"",
                "/ws/bad_plus.mw": bad_plus,
                "/ws/bad_asm.mw": bad_asm,
                "/ws/good.mw": good_src,
            },
        )
        sim = DosSim(disk, host_bins={"mwc": mwc_oex, "mwa": mwa_oex})

        # 1. mwc error writes /tmp/error with `  at <file>:<line>`
        r1 = sim.run_command("mwc /ws/bad_plus.mw")
        self.assertNotEqual(r1.exit_code, 0)
        self.assertIn("/ws/bad_plus.mw:3: error [E", r1.stdout)
        err1 = (disk.read_file("/tmp/error") or b"").decode("ascii")
        self.assertIn("error [E", err1)
        self.assertTrue(err1.endswith("\n  at /ws/bad_plus.mw:3\n"), repr(err1))

        # 2. mwa error (chained from mwc via @line) writes original source location
        r2 = sim.run_command("mwc /ws/bad_asm.mw")
        self.assertNotEqual(r2.exit_code, 0)
        self.assertIn("/ws/bad_asm.mw:2: error [E614]", r2.stdout)
        err2 = (disk.read_file("/tmp/error") or b"").decode("ascii")
        self.assertIn("error [E614]", err2)
        self.assertTrue(err2.endswith("\n  at /ws/bad_asm.mw:2\n"), repr(err2))

        # 3. Non-MwError failure also overwrites /tmp/error
        r3 = sim.run_command("mwc ^/no_root_here.mw")
        self.assertNotEqual(r3.exit_code, 0)
        err3 = (disk.read_file("/tmp/error") or b"").decode("ascii")
        self.assertEqual(err3, "mwc: invalid entry path\n")

        # 4. Successful compile leaves /tmp/error untouched
        r4 = sim.run_command("mwc /ws/good.mw")
        self.assertEqual(r4.exit_code, 0, r4.stdout)
        self.assertEqual((disk.read_file("/tmp/error") or b"").decode("ascii"), err3)

        # 5. Nested @inst error records template body + caller chain in /tmp/error
        inst_src = (
            "@tmpl inner() {\n"
            "  @assert 0, \"nested\"\n"
            "}\n"
            "@tmpl outer() {\n"
            "  @inst inner()\n"
            "  @u32 0\n"
            "}\n"
            "blob @at 0 {\n"
            "  @inst outer()\n"
            "}\n"
            "@output \"%/out.bin\" blob\n"
        ).encode("ascii")
        disk.format_user_volume(
            dirs=["/tmp"],
            files={
                "/dos/lib/midway/errors.txt": errors_txt,
                "/ws/ROOT": b"",
                "/ws/nested.mw": inst_src,
            },
        )
        r5 = sim.run_command("mwc /ws/nested.mw")
        self.assertNotEqual(r5.exit_code, 0)
        err5 = (disk.read_file("/tmp/error") or b"").decode("ascii")
        self.assertIn("error [E614]", err5)
        self.assertTrue(
            err5.endswith(
                "\n  at /ws/nested.mw:2\n  at /ws/nested.mw:5\n  at /ws/nested.mw:9\n"
            ),
            repr(err5),
        )

    def test_mkdir_p_option(self) -> None:
        mkdir_oex = _compile_tool_if_needed("o32/dos/tools/mkdir/main.mw", "o32/build/dos/tools/mkdir/mkdir.oex")
        disk = VirtualOafsDisk()
        disk.format_user_volume(
            dirs=["/existing"],
            files={"/file.txt": b"hi\n"},
        )
        sim = DosSim(disk, host_bins={"mkdir": mkdir_oex})

        # Without -p: existing dir fails, missing parent fails
        self.assertNotEqual(sim.run_command("mkdir /existing").exit_code, 0)
        self.assertNotEqual(sim.run_command("mkdir /a/b/c").exit_code, 0)

        # With -p: creates nested dirs and tolerates existing dirs (including /)
        self.assertEqual(sim.run_command("mkdir -p /existing").exit_code, 0)
        self.assertEqual(sim.run_command("mkdir -p /").exit_code, 0)
        self.assertEqual(sim.run_command("mkdir -p /a/b/c").exit_code, 0)
        self.assertIsNotNone(disk.list_dir("/a/b/c"))
        self.assertEqual(sim.run_command("mkdir -p /a/b/c").exit_code, 0)

        # With -p: fails when target or intermediate component is a regular file
        self.assertNotEqual(sim.run_command("mkdir -p /file.txt").exit_code, 0)
        self.assertNotEqual(sim.run_command("mkdir -p /file.txt/sub").exit_code, 0)


if __name__ == "__main__":
    unittest.main()
