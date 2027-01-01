#!/usr/bin/env python3
"""Unit tests for `tools/run_cq.py` (host `.cq` runner & `^`/`%`/`$` ROOT paths)."""

from __future__ import annotations

import io
import tempfile
import unittest
from pathlib import Path

import run_cq


class TestRootPathResolution(unittest.TestCase):
    def test_find_root_and_ignore_root_dir(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            proj = base / "proj"
            sub = proj / "a" / "b"
            sub.mkdir(parents=True)

            # No ROOT file anywhere
            self.assertIsNone(run_cq.find_root(sub))
            with self.assertRaises(run_cq.CqError):
                run_cq.resolve_path(sub, "^/lib")
            with self.assertRaises(run_cq.CqError):
                run_cq.resolve_path(sub, "%/out")
            with self.assertRaises(run_cq.CqError):
                run_cq.resolve_path(sub, "$/src")

            # Directory named ROOT does not count
            (proj / "ROOT").mkdir()
            self.assertIsNone(run_cq.find_root(sub))
            (proj / "ROOT").rmdir()

            # Regular file named ROOT anchors `^`, `%`, `$`
            (proj / "ROOT").write_text("", encoding="ascii")
            self.assertEqual(run_cq.find_root(sub), proj)
            self.assertEqual(run_cq.resolve_path(sub, "^"), proj)
            self.assertEqual(run_cq.resolve_path(sub, "^/"), proj)
            self.assertEqual(run_cq.resolve_path(sub, "^/lib/oafs"), proj / "lib" / "oafs")
            self.assertEqual(run_cq.resolve_path(sub, "^/a/../lib"), proj / "lib")

            # Idempotent `%` (build mirror) and `$` (source mirror)
            bsub = proj / "build" / "a" / "b"
            bsub.mkdir(parents=True)
            self.assertEqual(run_cq.resolve_path(sub, "%"), bsub)
            self.assertEqual(run_cq.resolve_path(sub, "%/app.oex"), bsub / "app.oex")
            self.assertEqual(run_cq.resolve_path(bsub, "%"), bsub)
            self.assertEqual(run_cq.resolve_path(bsub, "$"), sub)
            self.assertEqual(run_cq.resolve_path(sub, "$"), sub)
            self.assertEqual(run_cq.resolve_path(proj, "%"), proj / "build")
            self.assertEqual(run_cq.resolve_path(proj / "build", "$"), proj)

            # Escaping above ROOT is rejected
            with self.assertRaises(run_cq.CqError):
                run_cq.resolve_path(sub, "^/..")
            with self.assertRaises(run_cq.CqError):
                run_cq.resolve_path(sub, "^/a/../../other")
            with self.assertRaises(run_cq.CqError):
                run_cq.resolve_path(proj, "$/..")


class TestCqExecution(unittest.TestCase):
    def test_comments_nested_cd_bracketing_and_file_ops(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            outside = base / "outside"
            outside.mkdir()
            proj = base / "proj"
            sub = proj / "sub"
            lib = proj / "lib"
            sub.mkdir(parents=True)
            lib.mkdir(parents=True)
            (proj / "ROOT").write_text("", encoding="ascii")

            (sub / "inner.cq").write_text(
                "# inner comment\r\n"
                "  # indented comment\r\n"
                "touch ^/lib/msg.txt hello#world\r\n"
                "cat ^/lib/msg.txt\r\n",
                encoding="cp437",
            )
            (proj / "outer.cq").write_text(
                "# outer script\n"
                "\n"
                "echo start\n"
                "./sub/inner.cq\n"
                "mkdir ^/out\n"
                "cp ^/lib/msg.txt ^/out/copy.txt\n"
                "mv ^/out/copy.txt ^/out/moved.txt\n"
                "ls ^/out\n"
                "rm ^/out/moved.txt\n"
                "rmdir ^/out\n"
                "echo done\n",
                encoding="cp437",
            )

            out = io.StringIO()
            err = io.StringIO()
            runner = run_cq.CqRunner(cwd=outside, quiet=True, stdout=out, stderr=err)
            rc = runner.run_file(str(proj / "outer.cq"))

            self.assertEqual(rc, 0, msg=err.getvalue())
            self.assertEqual(runner.cwd, outside)
            self.assertEqual(
                out.getvalue(),
                "start\nhello#worldmoved.txt\ndone\n",
            )

    def test_fail_fast_aborts_queue_and_preserves_failing_cwd(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            outside = base / "outside"
            outside.mkdir()
            proj = base / "proj"
            sub = proj / "sub"
            sub.mkdir(parents=True)
            (proj / "ROOT").write_text("", encoding="ascii")

            (sub / "fail.cq").write_text(
                "echo before_fail\n"
                "cat ^/missing.txt\n"
                "echo should_not_run_inner\n",
                encoding="cp437",
            )
            (proj / "main.cq").write_text(
                "./sub/fail.cq\n"
                "echo should_not_run_outer\n",
                encoding="cp437",
            )

            out = io.StringIO()
            err = io.StringIO()
            runner = run_cq.CqRunner(cwd=outside, quiet=True, stdout=out, stderr=err)
            rc = runner.run_file(str(proj / "main.cq"))

            self.assertNotEqual(rc, 0)
            self.assertEqual(runner.cwd, sub)
            self.assertEqual(out.getvalue(), "before_fail\n")

    def test_cq_rejects_extra_arguments(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            (base / "a.cq").write_text("echo ok\n", encoding="cp437")
            (base / "b.cq").write_text("./a.cq extra\n", encoding="cp437")

            out = io.StringIO()
            err = io.StringIO()
            runner = run_cq.CqRunner(cwd=base, quiet=True, stdout=out, stderr=err)
            rc = runner.run_file("b.cq")
            self.assertNotEqual(rc, 0)
            self.assertIn("no arguments", err.getvalue())

    def test_dry_run_does_not_mutate_filesystem(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            (base / "ROOT").write_text("", encoding="ascii")
            (base / "plan.cq").write_text(
                "mkdir ^/created\n"
                "touch ^/created/a.txt hi\n",
                encoding="cp437",
            )
            out = io.StringIO()
            err = io.StringIO()
            runner = run_cq.CqRunner(cwd=base, quiet=False, dry_run=True, stdout=out, stderr=err)
            rc = runner.run_file("plan.cq")
            self.assertEqual(rc, 0, msg=err.getvalue())
            self.assertFalse((base / "created").exists())
            self.assertIn("> mkdir ^/created\n", out.getvalue())

    def test_host_mode_rejects_oex_and_supports_mkdir_p(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            (base / "ROOT").write_text("", encoding="ascii")
            (base / "dummy.oex").write_bytes(b"OAEX")
            (base / "mk.cq").write_text(
                "mkdir -p ^/a/b/c\n"
                "mkdir -p ^/a/b/c\n",
                encoding="cp437",
            )
            out = io.StringIO()
            err = io.StringIO()
            runner = run_cq.CqRunner(cwd=base, quiet=True, stdout=out, stderr=err)
            self.assertEqual(runner.run_file("mk.cq"), 0, msg=err.getvalue())
            self.assertTrue((base / "a" / "b" / "c").is_dir())

            (base / "run_oex.cq").write_text("./dummy.oex\n", encoding="cp437")
            out2 = io.StringIO()
            err2 = io.StringIO()
            runner2 = run_cq.CqRunner(cwd=base, quiet=True, stdout=out2, stderr=err2)
            self.assertNotEqual(runner2.run_file("run_oex.cq"), 0)
            self.assertIn("--emu", err2.getvalue())

    def test_emu_mode_runs_native_oex_without_touching_host_fs(self) -> None:
        """Verify `--emu` initializes VirtualOafsDisk upfront, persists state, and never writes to host."""
        repo_root = Path(__file__).resolve().parents[2]
        touch_oex = repo_root / "o32" / "build" / "dos" / "tools" / "touch" / "touch.oex"
        cat_oex = repo_root / "o32" / "build" / "dos" / "tools" / "cat" / "cat.oex"
        if not (touch_oex.is_file() and cat_oex.is_file()):
            self.skipTest("touch.oex / cat.oex not built")

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            proj = base / "proj"
            proj.mkdir(parents=True)
            (proj / "ROOT").write_text("", encoding="ascii")
            (proj / "seed.txt").write_text("from_seed", encoding="ascii")

            (proj / "run.cq").write_text(
                "touch /tmp/persisted.txt from_oex1\n"
                "touch ^/sandbox_only.txt in_emu\n"
                "cat /tmp/persisted.txt\n"
                "cat ^/sandbox_only.txt\n"
                "cat ^/seed.txt\n",
                encoding="cp437",
            )

            out = io.StringIO()
            err = io.StringIO()
            runner = run_cq.CqRunner(
                repo_root=repo_root,
                cwd=proj,
                emu=True,
                quiet=True,
                stdout=out,
                stderr=err,
            )
            rc = runner.run_file("run.cq")
            self.assertEqual(rc, 0, msg=err.getvalue())
            self.assertEqual(out.getvalue(), "from_oex1\nin_emu\nfrom_seed\n")
            # Host filesystem must remain untouched
            self.assertFalse((proj / "sandbox_only.txt").exists())

    def test_host_cq_input_output_dirty_checking(self) -> None:
        import os

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            proj = base / "proj"
            proj.mkdir(parents=True)
            (proj / "ROOT").write_text("", encoding="ascii")
            src = proj / "in.txt"
            src.write_text("v1", encoding="ascii")
            cq = proj / "gen.cq"
            cq.write_text(
                '# @input "./in.txt"\n'
                '# @output "%/out.txt"\n'
                "mkdir -p %\n"
                "cp ./in.txt %/out.txt\n"
                "echo built\n",
                encoding="cp437",
            )
            out_file = proj / "build" / "out.txt"

            # 1. Clean run executes
            out1 = io.StringIO()
            err1 = io.StringIO()
            r1 = run_cq.CqRunner(cwd=proj, quiet=True, stdout=out1, stderr=err1)
            self.assertEqual(r1.run_file("gen.cq"), 0, msg=err1.getvalue())
            self.assertEqual(out1.getvalue(), "built\n")
            self.assertEqual(out_file.read_text(encoding="ascii"), "v1")

            # Make output strictly newer than input and script
            st = out_file.stat()
            os.utime(out_file, ns=(st.st_atime_ns, st.st_mtime_ns + 5_000_000_000))

            # 2. Up-to-date run skips
            out2 = io.StringIO()
            r2 = run_cq.CqRunner(cwd=proj, quiet=True, stdout=out2, stderr=io.StringIO())
            self.assertEqual(r2.run_file("gen.cq"), 0)
            self.assertEqual(out2.getvalue(), "")

            # 3. `-f` forces execution even when up to date
            out3 = io.StringIO()
            r3 = run_cq.CqRunner(cwd=proj, quiet=True, force=True, stdout=out3, stderr=io.StringIO())
            self.assertEqual(r3.run_file("gen.cq"), 0)
            self.assertEqual(out3.getvalue(), "built\n")

            # 4. Newer input invalidates and rebuilds
            src.write_text("v2", encoding="ascii")
            st2 = src.stat()
            os.utime(src, ns=(st2.st_atime_ns, st.st_mtime_ns + 10_000_000_000))
            out4 = io.StringIO()
            r4 = run_cq.CqRunner(cwd=proj, quiet=True, stdout=out4, stderr=io.StringIO())
            self.assertEqual(r4.run_file("gen.cq"), 0)
            self.assertEqual(out4.getvalue(), "built\n")
            self.assertEqual(out_file.read_text(encoding="ascii"), "v2")

    def test_emu_mode_prints_build_hint_when_dos_bin_missing(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fake_repo = Path(tmp).resolve()
            proj = fake_repo / "proj"
            proj.mkdir(parents=True)
            (proj / "ROOT").write_text("", encoding="ascii")
            (proj / "run.cq").write_text("mwc ./main.mw\n", encoding="cp437")

            err = io.StringIO()
            runner = run_cq.CqRunner(
                repo_root=fake_repo,
                cwd=proj,
                emu=True,
                quiet=True,
                stdout=io.StringIO(),
                stderr=err,
            )
            rc = runner.run_file("run.cq")
            self.assertNotEqual(rc, 0)
            self.assertIn("o32/build.cq", err.getvalue())


if __name__ == "__main__":
    unittest.main()
