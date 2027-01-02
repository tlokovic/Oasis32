#!/usr/bin/env python3
"""Host-side runner for Midway Oasis32 Tier-1 pure-RAM unit test suites.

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
from dataclasses import dataclass
from pathlib import Path

LOAD_ADDR = 0x2000_0000


@dataclass(frozen=True)
class SuiteSpec:
    """A single hardware-free Tier-1 Midway unit test suite."""

    name: str
    test_file: str                       # Path relative to midway/oasis32
    entry: str                           # Exported entry label in test_file
    oasis_deps: tuple[str, ...] = ()     # Paths relative to Oasis32/lib
    mw_deps: tuple[str, ...] = ()        # Paths relative to midway/oasis32
    has_bss: bool = True
    max_steps: int = 2_000_000


SUITES: tuple[SuiteSpec, ...] = (
    SuiteSpec(
        name="mw_common",
        test_file="tests/common_test.mw",
        entry="test_common_unit",
        oasis_deps=("bufio.mw",),
        mw_deps=(
            "common/arena.mw",
            "common/intern.mw",
            "common/errors.mw",
        ),
    ),
    SuiteSpec(
        name="mw_dirty",
        test_file="tests/dirty_test.mw",
        entry="test_dirty_unit",
        oasis_deps=("path.mw", "bufio.mw"),
        mw_deps=(
            "common/paths.mw",
            "common/dirty.mw",
        ),
    ),
    SuiteSpec(
        name="mw_lexer",
        test_file="tests/lexer_test.mw",
        entry="test_lexer_unit",
        oasis_deps=("bufio.mw",),
        mw_deps=(
            "common/arena.mw",
            "common/intern.mw",
            "common/errors.mw",
            "common/lexer.mw",
        ),
    ),
    SuiteSpec(
        name="mw_rv32",
        test_file="tests/rv32_test.mw",
        entry="test_rv32_unit",
        oasis_deps=("bufio.mw",),
        mw_deps=(
            "common/arena.mw",
            "common/intern.mw",
            "common/errors.mw",
            "mwa/rv32.mw",
        ),
        has_bss=False,
    ),
    SuiteSpec(
        name="mw_expr",
        test_file="tests/expr_test.mw",
        entry="test_expr_unit",
        oasis_deps=("bufio.mw",),
        mw_deps=(
            "common/arena.mw",
            "common/intern.mw",
            "common/errors.mw",
            "common/lexer.mw",
            "mwa/expr.mw",
        ),
    ),
    SuiteSpec(
        name="mw_core_asm",
        test_file="tests/core_asm_test.mw",
        entry="test_core_asm_unit",
        oasis_deps=("bufio.mw", "path.mw"),
        mw_deps=(
            "common/arena.mw",
            "common/intern.mw",
            "common/errors.mw",
            "common/lexer.mw",
            "common/paths.mw",
            "mwa/rv32.mw",
            "mwa/expr.mw",
            "mwa/core_asm.mw",
        ),
        max_steps=10_000_000,
    ),
    SuiteSpec(
        name="mw_mwtest_core",
        test_file="tests/mwtest_core_test.mw",
        entry="test_mwtest_core_unit",
        oasis_deps=("bufio.mw", "path.mw"),
        mw_deps=(
            "common/arena.mw",
            "common/intern.mw",
            "common/errors.mw",
            "common/lexer.mw",
            "common/paths.mw",
            "mwa/rv32.mw",
            "mwa/expr.mw",
            "mwa/core_asm.mw",
            "mwtest/mwtest_core.mw",
        ),
        max_steps=10_000_000,
    ),
    SuiteSpec(
        name="mw_types",
        test_file="tests/types_test.mw",
        entry="test_types_unit",
        oasis_deps=("bufio.mw",),
        mw_deps=(
            "common/arena.mw",
            "common/intern.mw",
            "common/errors.mw",
            "common/lexer.mw",
            "mwc/types.mw",
        ),
    ),
    SuiteSpec(
        name="mw_plus_outer",
        test_file="tests/plus_outer_test.mw",
        entry="test_plus_outer_unit",
        oasis_deps=("bufio.mw", "path.mw"),
        mw_deps=(
            "common/arena.mw",
            "common/intern.mw",
            "common/errors.mw",
            "common/lexer.mw",
            "common/paths.mw",
            "mwa/rv32.mw",
            "mwa/expr.mw",
            "mwa/core_asm.mw",
            "mwc/types.mw",
            "mwc/plus_outer.mw",
        ),
        max_steps=20_000_000,
    ),
    SuiteSpec(
        name="mw_fn_codegen",
        test_file="tests/fn_codegen_test.mw",
        entry="test_fn_codegen_unit",
        oasis_deps=("bufio.mw", "path.mw"),
        mw_deps=(
            "common/arena.mw",
            "common/intern.mw",
            "common/errors.mw",
            "common/lexer.mw",
            "common/paths.mw",
            "mwa/rv32.mw",
            "mwa/expr.mw",
            "mwa/core_asm.mw",
            "mwc/types.mw",
            "mwc/plus_outer.mw",
            "mwc/fn_ast.mw",
            "mwc/fn_parser.mw",
            "mwc/fn_codegen.mw",
        ),
        max_steps=50_000_000,
    ),
)


def _generate_wrapper(suite: SuiteSpec, mw_oasis_root: Path) -> str:
    """Generate a temporary Midway entry wrapper for running `suite` in rv32_sim."""
    lines = [
        'th    @import "test_harness/test_harness.mw"',
        'sink  @import "test_harness/test_sink_host.mw"',
    ]

    oasis_aliases: list[str] = []
    for idx, dep_rel in enumerate(suite.oasis_deps):
        alias = f"olib_{idx}"
        lines.append(f'{alias} @import "{dep_rel}"')
        oasis_aliases.append(alias)

    mw_aliases: list[str] = []
    for idx, dep_rel in enumerate(suite.mw_deps):
        alias = f"mmod_{idx}"
        dep_abs = (mw_oasis_root / dep_rel).resolve().as_posix()
        lines.append(f'{alias} @import "{dep_abs}"')
        mw_aliases.append(alias)

    test_abs = (mw_oasis_root / suite.test_file).resolve().as_posix()
    lines.append(f'suite @import "{test_abs}"')
    lines.append("")
    lines.append(f"img @at 0x{LOAD_ADDR:08X} {{")
    lines.append("    entry:")
    lines.append(f"        la a0, suite::{suite.entry}")
    lines.append("        la a1, th::test_init_sink")
    lines.append("        j  sink::host_run")
    lines.append("    @place th::code")
    lines.append("    @place sink::code")
    for alias in oasis_aliases:
        lines.append(f"    @place {alias}::code")
    for alias in mw_aliases:
        lines.append(f"    @place {alias}::code")
    lines.append("    @place suite::code")
    lines.append("    @place th::bss")
    lines.append("    @place sink::bss")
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
    mw_oasis_root: Path,
    *,
    PlusCompiler,
    Assembler,
    MidwayError,
    run_rv32,
    SimTrap,
) -> tuple[bool, str, str]:
    """Compile and execute one (suite, opt_mode) pair."""
    wrapper_src = _generate_wrapper(suite, mw_oasis_root)

    with tempfile.TemporaryDirectory(prefix=f"mw_oasis_{suite.name}_") as tmp:
        tmp_dir = Path(tmp)
        try:
            entry_path = tmp_dir / f"{suite.name}_host.mw"
            entry_path.write_bytes(wrapper_src.encode("cp437"))

            compiler = PlusCompiler(opt_mode=opt_mode)
            core_src = compiler.compile_to_core(entry_path)

            core_path = tmp_dir / f"{suite.name}_host.core.mw"
            core_path.write_bytes(core_src.encode("cp437"))

            asm = Assembler(out_dir=tmp_dir)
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
    repo_root = Path(__file__).resolve().parents[3]
    mw_oasis_root = repo_root / "o32" / "midway"
    oasis_default = repo_root

    parser = argparse.ArgumentParser(
        description="Run Midway Oasis32 Tier-1 pure-RAM unit tests on host (rv32_sim)."
    )
    parser.add_argument(
        "suites",
        nargs="*",
        help="Optional suite names to run (default: all registered Tier-1 suites)",
    )
    parser.add_argument(
        "--oasis32-dir",
        default=str(oasis_default),
        help="Path to Oasis32 repository root",
    )
    parser.add_argument(
        "--midway-dir",
        default=str(oasis_default / "host" / "midway"),
        help="Path to host midway directory",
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

    oasis_root = Path(args.oasis32_dir).resolve()
    midway_py = Path(args.midway_dir).resolve() / "python"
    if not (midway_py / "rv32_sim.py").is_file():
        sys.stderr.write(f"error: host/midway/python not found at {midway_py}\n")
        return 2
    if not (oasis_root / "o32" / "lib" / "test_harness" / "test_harness.mw").is_file():
        sys.stderr.write(f"error: Oasis32 test_harness.mw not found under {oasis_root / 'o32'}\n")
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
                mw_oasis_root,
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

    print(f"\nMidway Oasis32 Host Tier-1 summary: {total - failed}/{total} passed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
