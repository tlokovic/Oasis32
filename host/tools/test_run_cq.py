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

    def test_persistent_dossim_oex_and_incremental_host_sync(self) -> None:
        """Verify `.oex` runs share one VirtualOafsDisk across steps and see new host files."""
        repo_root = Path(__file__).resolve().parents[2]
        touch_oex = repo_root / "o32" / "build" / "dos" / "tools" / "touch" / "touch.oex"
        cat_oex = repo_root / "o32" / "build" / "dos" / "tools" / "cat" / "cat.oex"
        if not (touch_oex.is_file() and cat_oex.is_file()):
            self.skipTest("touch.oex / cat.oex not built")

        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp).resolve()
            proj = base / "proj"
            bin_dir = proj / "bin"
            bin_dir.mkdir(parents=True)
            (proj / "ROOT").write_text("", encoding="ascii")
            (bin_dir / "touch.oex").write_bytes(touch_oex.read_bytes())
            (bin_dir / "cat.oex").write_bytes(cat_oex.read_bytes())

            # Step 1: `.oex` #1 writes `/tmp/persisted.txt` inside VirtualOafsDisk
            # Step 2: host `touch` creates a new host file inside `^/`
            # Step 3: `.oex` #2 reads BOTH `/tmp/persisted.txt` (still alive!) and
            #         `^/host_new.txt` (incrementally synced from host!)
            (proj / "run.cq").write_text(
                "^/bin/touch.oex /tmp/persisted.txt from_oex1\n"
                "touch ^/host_new.txt from_host\n"
                "^/bin/cat.oex /tmp/persisted.txt\n"
                "^/bin/cat.oex ^/host_new.txt\n",
                encoding="cp437",
            )

            out = io.StringIO()
            err = io.StringIO()
            runner = run_cq.CqRunner(repo_root=repo_root, cwd=proj, quiet=True, stdout=out, stderr=err)
            rc = runner.run_file("run.cq")
            self.assertEqual(rc, 0, msg=err.getvalue())
            self.assertEqual(out.getvalue(), "from_oex1\nfrom_host\n")


if __name__ == "__main__":
    unittest.main()
