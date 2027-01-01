#!/usr/bin/env python3
"""Unit tests for `host/tools/oasis_targets.py` (CMake-free target discovery & runner)."""

from __future__ import annotations

import os
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import oasis_targets


class TestOasisTargetsDiscovery(unittest.TestCase):
    def test_discover_mw_with_incbin_precursors_and_cq_headers(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp).resolve()
            (root / "o32").mkdir()
            (root / "o32" / "ROOT").write_text("", encoding="ascii")
            (root / "o32" / "bios").mkdir()
            (root / "o32" / "bios" / "private").mkdir()
            (root / "o32" / "bios" / "private" / "main.mw").write_text(
                '@output "%/../bios.bin" flash\n', encoding="ascii"
            )
            (root / "o32" / "bios" / "build.cq").write_text(
                '# @output "%/bios.uf2"\n'
                "# Build BIOS\n"
                "./build_image.cq\n"
                "bin_to_uf2 %/bios.bin %/bios.uf2\n",
                encoding="ascii",
            )
            (root / "o32" / "pack_src.cq").write_text(
                '# @output "%/o32_src.opack"\n'
                "mkdir -p %\n"
                "pack -e build ^ %/o32_src.opack\n",
                encoding="ascii",
            )
            # Build artifacts inside `build/` must be ignored
            (root / "o32" / "build" / "gen").mkdir(parents=True)
            (root / "o32" / "build" / "gen" / "ignored.mw").write_text(
                '@output "%/ignored.oex" exe\n', encoding="ascii"
            )

            # Workspace `ws/` with `%`-`@incbin` precursor
            (root / "ws" / "app").mkdir(parents=True)
            (root / "ws" / "ROOT").write_text("", encoding="ascii")
            (root / "ws" / "app" / "mod.mw").write_text(
                '@output "%/mod.imod" img\n', encoding="ascii"
            )
            (root / "ws" / "app" / "helper.mw").write_text(
                '@incbin "%/mod.imod"\n', encoding="ascii"
            )
            (root / "ws" / "app" / "main.mw").write_text(
                'h @import "./helper.mw"\n'
                '@output "%/app.oex" exe\n',
                encoding="ascii",
            )

            self.assertEqual(oasis_targets.find_oasis_root(root / "o32" / "bios"), root)

            targets = oasis_targets.discover_targets(root, include_cq=True)
            by_key = {t.key: t for t in targets}

            self.assertIn("o32/bios/bios.bin", by_key)
            self.assertIn("o32/bios/bios.uf2", by_key)
            self.assertIn("o32/o32_src.opack", by_key)
            self.assertIn("ws/app/mod.imod", by_key)
            self.assertIn("ws/app/app.oex", by_key)
            self.assertNotIn("o32/gen/ignored.oex", by_key)

            self.assertEqual(by_key["o32/bios/bios.uf2"].kind, "cq")
            self.assertFalse(by_key["o32/bios/bios.uf2"].is_sendable)
            self.assertTrue(by_key["o32/o32_src.opack"].is_sendable)
            self.assertTrue(by_key["ws/app/app.oex"].is_sendable)
            self.assertFalse(by_key["ws/app/mod.imod"].is_sendable)
            self.assertEqual(by_key["ws/app/app.oex"].precursors, ("ws/app/mod.imod",))

            # build_target_steps emits precursor `mod.mw` before `main.mw`
            steps = oasis_targets.build_target_steps(root, by_key["ws/app/app.oex"], by_key)
            self.assertEqual(len(steps), 2)
            self.assertTrue(steps[0][1][-1].endswith("mod.mw"))
            self.assertTrue(steps[1][1][-1].endswith("main.mw"))

            # build_target_steps for `.cq` runs `run_cq.py`
            cq_steps = oasis_targets.build_target_steps(root, by_key["o32/bios/bios.uf2"], by_key)
            self.assertEqual(len(cq_steps), 1)
            self.assertTrue(cq_steps[0][1][1].endswith("run_cq.py"))
            self.assertTrue(cq_steps[0][1][2].endswith("build.cq"))

            # clean_workspaces removes o32/build (and ws/build if present)
            removed = oasis_targets.clean_workspaces(root)
            self.assertEqual(removed, [root / "o32" / "build"])
            self.assertFalse((root / "o32" / "build").exists())

    def test_real_repo_discovery(self) -> None:
        root = oasis_targets.find_oasis_root()
        self.assertIsNotNone(root)
        assert root is not None
        targets = oasis_targets.discover_targets(root, include_cq=True)
        by_key = {t.key: t for t in targets}

        # Non-Midway `.cq` artifacts
        for key in (
            "o32/bios/bios.uf2",
            "o32/dos/dos.obt",
            "o32/o32_src.opack",
            "ws/ws_src.opack",
        ):
            self.assertIn(key, by_key)
            self.assertEqual(by_key[key].kind, "cq")

        # Sendable checks
        self.assertTrue(by_key["o32/dos/dos.obt"].is_sendable)
        self.assertFalse(by_key["o32/dos/dos_kernel.obt"].is_sendable)
        self.assertTrue(by_key["o32/o32_src.opack"].is_sendable)
        self.assertTrue(by_key["ws/ws_src.opack"].is_sendable)
        self.assertFalse(by_key["o32/bios/bios.uf2"].is_sendable)

        # Known `%`-`@incbin` precursor
        self.assertIn("ws/itty/ittytest/test_imod.imod", by_key["ws/itty/ittytest/itty_unit_gc.oex"].precursors)

    def test_build_runner_streams_and_cancels(self) -> None:
        lines: list[tuple[str, bool]] = []
        done_evt = threading.Event()
        result: list[tuple[bool, bool]] = []

        runner = oasis_targets.BuildRunner(
            on_output=lambda line, is_err: lines.append((line, is_err)),
            on_done=lambda ok, cancelled: (result.append((ok, cancelled)), done_evt.set()),
        )
        started = runner.start(
            [("ok", [sys.executable, "-c", "print('built')"], os.getcwd())]
        )
        self.assertTrue(started)
        self.assertTrue(done_evt.wait(timeout=5.0))
        self.assertEqual(result, [(True, False)])
        self.assertTrue(any("built" in ln for ln, _ in lines))

        # Cancel test
        lines.clear()
        result.clear()
        done_evt.clear()
        runner.start(
            [("slow", [sys.executable, "-c", "import time; print('go', flush=True); time.sleep(30)"], os.getcwd())]
        )
        deadline = time.monotonic() + 3.0
        while not any("go" in ln for ln, _ in lines) and time.monotonic() < deadline:
            time.sleep(0.02)
        runner.cancel()
        self.assertTrue(done_evt.wait(timeout=5.0))
        self.assertEqual(result, [(False, True)])


if __name__ == "__main__":
    unittest.main()
