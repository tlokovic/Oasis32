#!/usr/bin/env python3
"""Host-side runner for Oasis32 Midway Tier-1 pure-logic unit test suites.

Executes each hardware-free `@at ?` test suite inside `midway/python/rv32_sim.py`
under both `--opt size` and `--opt basic`, enforcing:
  - 16-byte `sp` alignment on every call
  - `sp` and `s0-s11`/`gp`/`tp` callee-saved preservation
  - Zero `ecall` / MMIO / OOB / unaligned memory accesses
  - Clean `ret_u32 == 0` under both optimization modes

Diagnostic `[PASS]`/`[FAIL]` messages emitted via `test_sink_host.mw` are
printed on failure (or when `-v`/`--verbose` is passed).
"""

from __future__ import annotations

import argparse
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

LOAD_ADDR = 0x2000_0000


@dataclass(frozen=True)
class SuiteSpec:
    """A single hardware-free Tier-1 Midway unit test suite."""

    name: str
    test_file: str                  # Repo-relative path to `*_test.mw`
    deps: tuple[str, ...] = ()      # Repo-relative paths to dependency `.mw` modules
    dep_bss: tuple[str, ...] = ()   # Subset of `deps` that also define a `bss` scope
    dep_extra_code: tuple[tuple[str, str], ...] = ()  # Extra `(dep_rel, scope)` placements
    has_bss: bool = True            # Whether `test_file` defines a `bss` scope
    include_dirs: tuple[str, ...] = ()
    max_steps: int = 1_000_000


# Registry of migrated Tier-1 pure-logic Midway test suites.
SUITES: tuple[SuiteSpec, ...] = (
    SuiteSpec(
        name="sd_csd",
        test_file="bios/private/sd_csd_test.mw",
        deps=("bios/private/sd_csd.mw",),
        include_dirs=("bios/private",),
    ),
    SuiteSpec(
        name="rand",
        test_file="lib/rand/rand_test.mw",
        deps=("lib/rand/rand.mw",),
    ),
    SuiteSpec(
        name="strings",
        test_file="lib/strings/strings_test.mw",
        deps=("lib/strings/strings.mw",),
    ),
    SuiteSpec(
        name="path",
        test_file="lib/path/path_test.mw",
        deps=("lib/path/path.mw", "lib/strings/strings.mw"),
    ),
    SuiteSpec(
        name="font",
        test_file="lib/font/font_test.mw",
        deps=("lib/font/font.mw",),
    ),
    SuiteSpec(
        name="pack",
        test_file="lib/pack/pack_test.mw",
        deps=("lib/pack/pack.mw",),
    ),
    SuiteSpec(
        name="draw",
        test_file="lib/draw/draw_test.mw",
        deps=("lib/draw/draw.mw",),
        max_steps=5_000_000,
    ),
    SuiteSpec(
        name="gapbuf",
        test_file="lib/textbuf/gapbuf_test.mw",
        deps=("lib/textbuf/gapbuf.mw",),
        max_steps=3_000_000,
    ),
    SuiteSpec(
        name="opring",
        test_file="lib/textbuf/opring_test.mw",
        deps=("lib/textbuf/opring.mw",),
        max_steps=3_000_000,
    ),
    SuiteSpec(
        name="tbuf",
        test_file="lib/textbuf/tbuf_test.mw",
        deps=("lib/textbuf/gapbuf.mw", "lib/textbuf/opring.mw", "lib/textbuf/textbuf.mw"),
        max_steps=3_000_000,
    ),
    SuiteSpec(
        name="glob",
        test_file="lib/glob/glob_test.mw",
        deps=("lib/glob/glob_match.mw",),
        has_bss=False,
    ),
    SuiteSpec(
        name="oafs",
        test_file="lib/oafs/oafs_unit_test.mw",
        deps=("lib/oafs/oafs.mw",),
        dep_extra_code=(("lib/oafs/oafs.mw", "extra"),),
    ),
    SuiteSpec(
        name="dos_util",
        test_file="dos/public/dos_util_test.mw",
        deps=(
            "lib/strings/strings.mw",
            "lib/path/path.mw",
            "lib/glob/glob_match.mw",
            "lib/oafs/oafs.mw",
            "dos/public/dos_util.mw",
        ),
        dep_extra_code=(
            ("lib/oafs/oafs.mw", "extra"),
            ("dos/public/dos_util.mw", "core"),
        ),
    ),
    SuiteSpec(
        name="dos_kernel_util",
        test_file="dos/private/dos_kernel_util_test.mw",
        deps=("dos/private/dos_kernel_util.mw",),
        include_dirs=("dos/private",),
    ),
    SuiteSpec(
        name="stack",
        test_file="lib/stack/stack_test.mw",
        deps=("lib/stack/stack.mw",),
        dep_bss=("lib/stack/stack.mw",),
    ),
    SuiteSpec(
        name="heap",
        test_file="lib/heap/heap_test.mw",
        deps=("lib/stack/stack.mw", "lib/heap/heap.mw"),
        dep_bss=("lib/stack/stack.mw", "lib/heap/heap.mw"),
    ),
    SuiteSpec(
        name="er_parse",
        test_file="dos/tools/er/er_parse_test.mw",
        deps=("lib/strings/strings.mw", "dos/tools/er/er_parse.mw"),
        include_dirs=("dos/tools/er",),
    ),
    SuiteSpec(
        name="ed_state",
        test_file="dos/tools/ed/ed_state_test.mw",
        deps=("dos/tools/ed/ed_state.mw",),
        include_dirs=("dos/tools/ed",),
    ),
    SuiteSpec(
        name="ed_view",
        test_file="dos/tools/ed/ed_view_test.mw",
        deps=(
            "lib/textbuf/gapbuf.mw",
            "lib/textbuf/opring.mw",
            "lib/textbuf/textbuf.mw",
            "dos/tools/ed/ed_view.mw",
        ),
        include_dirs=("dos/tools/ed",),
        max_steps=3_000_000,
    ),
    SuiteSpec(
        name="ed_ui",
        test_file="dos/tools/ed/ed_ui_test.mw",
        deps=("lib/strings/strings.mw", "dos/tools/ed/ed_ui.mw"),
        include_dirs=("dos/tools/ed",),
    ),
    SuiteSpec(
        name="gfp_format",
        test_file="apps/golfpaint/gfp_format_test.mw",
        deps=("apps/golfpaint/gfp_format.mw",),
        include_dirs=("apps/golfpaint",),
    ),
    SuiteSpec(
        name="sprite_fb_repulsion",
        test_file="apps/golfpaint/sprite_fb_repulsion_test.mw",
        deps=("apps/golfpaint/sprite_fb_repulsion.mw",),
        include_dirs=("apps/golfpaint",),
    ),
    SuiteSpec(
        name="ball_physics",
        test_file="apps/golfpaint/ball_physics_test.mw",
        deps=(
            "lib/draw/draw.mw",
            "apps/golfpaint/sprite_fb_repulsion.mw",
            "apps/golfpaint/ball_physics.mw",
        ),
        include_dirs=("apps/golfpaint",),
        max_steps=5_000_000,
    ),
)


def _generate_wrapper(suite: SuiteSpec, oasis_root: Path) -> str:
    """Generate a temporary Midway entry wrapper for running `suite` in rv32_sim."""
    lines = [
        'th    @import "test_harness/src/test_harness.mw"',
        'sink  @import "test_harness/src/test_sink_host.mw"',
    ]

    dep_aliases: list[tuple[str, str, bool]] = []
    dep_bss_set = set(suite.dep_bss)
    for idx, dep_rel in enumerate(suite.deps):
        alias = f"dep_{idx}"
        dep_abs = (oasis_root / dep_rel).resolve().as_posix()
        lines.append(f'{alias} @import "{dep_abs}"')
        dep_aliases.append((dep_rel, alias, dep_rel in dep_bss_set))

    test_abs = (oasis_root / suite.test_file).resolve().as_posix()
    lines.append(f'suite @import "{test_abs}"')
    lines.append("")
    lines.append(f"img @at 0x{LOAD_ADDR:08X} {{")
    lines.append("    entry:")
    lines.append("        la a0, suite::run")
    lines.append("        la a1, th::test_init_sink")
    lines.append("        j  sink::host_run")
    lines.append("    @place th::code")
    lines.append("    @place sink::code")
    extra_by_dep: dict[str, list[str]] = {}
    for dep_rel, scope_name in suite.dep_extra_code:
        extra_by_dep.setdefault(dep_rel, []).append(scope_name)
    for dep_rel, alias, _ in dep_aliases:
        for scope_name in extra_by_dep.get(dep_rel, ()):
            lines.append(f"    @place {alias}::{scope_name}")
        lines.append(f"    @place {alias}::code")
    lines.append("    @place suite::code")
    lines.append("    @place th::bss")
    lines.append("    @place sink::bss")
    for _, alias, has_dep_bss in dep_aliases:
        if has_dep_bss:
            lines.append(f"    @place {alias}::bss")
    if suite.has_bss:
        lines.append("    @place suite::bss")
    lines.append("    @align 4")
    lines.append("}")
    lines.append("")
    lines.append('@output "host_test.bin" img')
    lines.append("")
    return "\n".join(lines)


def _decode_log(raw: bytes) -> str:
    return raw.decode("cp437", errors="replace").rstrip("\n")


def run_suite(
    suite: SuiteSpec,
    opt_mode: str,
    oasis_root: Path,
    *,
    PlusCompiler,
    Assembler,
    MidwayError,
    run_rv32,
    SimTrap,
) -> tuple[bool, str, str]:
    """Compile and execute one (suite, opt_mode) pair.

    Returns `(passed, summary_line, diagnostic_log)`.
    """
    wrapper_src = _generate_wrapper(suite, oasis_root)
    search_dirs = [
        oasis_root / "bios" / "public",
        oasis_root / "dos" / "public",
        oasis_root / "lib",
        *(oasis_root / d for d in suite.include_dirs),
    ]

    with tempfile.TemporaryDirectory(prefix=f"mw_host_{suite.name}_") as tmp:
        tmp_dir = Path(tmp)
        entry_path = tmp_dir / f"{suite.name}_host.mw"
        entry_path.write_bytes(wrapper_src.encode("cp437"))

        try:
            compiler = PlusCompiler(search_dirs=search_dirs, opt_mode=opt_mode)
            core_src = compiler.compile_to_core(entry_path)

            core_path = tmp_dir / f"{suite.name}_host.core.mw"
            core_path.write_bytes(core_src.encode("cp437"))

            asm = Assembler(
                search_dirs=[tmp_dir, *search_dirs],
                out_dir=tmp_dir,
            )
            outputs, _ = asm.assemble(core_path)
        except MidwayError as exc:
            return False, f"[FAIL] {suite.name} (--opt {opt_mode}): compile error", exc.format()

        image = outputs.get(tmp_dir / "host_test.bin")
        if image is None:
            return False, f"[FAIL] {suite.name} (--opt {opt_mode}): missing host_test.bin output", ""

        try:
            res = run_rv32(image, LOAD_ADDR, max_steps=suite.max_steps)
        except SimTrap as exc:
            log = _decode_log(exc.stdout)
            return False, f"[TRAP] {suite.name} (--opt {opt_mode}): {exc}", log

        log = _decode_log(res.stdout)
        if res.ret_u32 != 0:
            return (
                False,
                f"[FAIL] {suite.name} (--opt {opt_mode}): test_fail (ret={res.ret_u32}, steps={res.steps})",
                log,
            )

        return (
            True,
            f"[PASS] {suite.name} (--opt {opt_mode}): {len(image)} B, {res.steps} steps",
            log,
        )


def main(argv: list[str] | None = None) -> int:
    oasis_root = Path(__file__).resolve().parent.parent

    parser = argparse.ArgumentParser(
        description="Run Oasis32 Midway Tier-1 pure-logic unit tests on host (rv32_sim)."
    )
    parser.add_argument(
        "suites",
        nargs="*",
        help="Optional suite names to run (default: all registered Tier-1 suites)",
    )
    parser.add_argument(
        "--midway-dir",
        default=str(oasis_root.parent / "midway"),
        help="Path to sibling midway repository (default: ../midway)",
    )
    parser.add_argument(
        "--opt",
        choices=("both", "size", "basic"),
        default="both",
        help="Optimization mode(s) to test (default: both)",
    )
    parser.add_argument(
        "-v",
        "--verbose",
        action="store_true",
        help="Print captured diagnostic log even on pass",
    )
    args = parser.parse_args(argv)

    midway_py = Path(args.midway_dir).resolve() / "python"
    if not (midway_py / "rv32_sim.py").is_file():
        sys.stderr.write(f"error: midway/python not found at {midway_py}\n")
        return 2

    sys.path.insert(0, str(midway_py))
    from midway_core import Assembler, MidwayError
    from midway_plus import PlusCompiler
    from rv32_sim import SimTrap, run_rv32

    by_name = {s.name: s for s in SUITES}
    if args.suites:
        selected: list[SuiteSpec] = []
        for name in args.suites:
            if name not in by_name:
                sys.stderr.write(
                    f"error: unknown suite '{name}' (available: {', '.join(by_name)})\n"
                )
                return 2
            selected.append(by_name[name])
    else:
        selected = list(SUITES)

    opt_modes = ("size", "basic") if args.opt == "both" else (args.opt,)

    total = 0
    failed = 0
    for suite in selected:
        for opt_mode in opt_modes:
            total += 1
            ok, summary, log = run_suite(
                suite,
                opt_mode,
                oasis_root,
                PlusCompiler=PlusCompiler,
                Assembler=Assembler,
                MidwayError=MidwayError,
                run_rv32=run_rv32,
                SimTrap=SimTrap,
            )
            print(summary)
            if (not ok or args.verbose) and log:
                for line in log.splitlines():
                    print(f"    {line}")
            if not ok:
                failed += 1

    print(f"\nHost Tier-1 summary: {total - failed}/{total} passed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
