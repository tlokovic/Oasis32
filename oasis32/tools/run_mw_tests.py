#!/usr/bin/env python3
"""Host-side runner for Itty Oasis32 Midway Tier-1 pure-RAM unit test suites.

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
    test_file: str                  # Path relative to itty/oasis32
    entry: str                      # Exported entry label in test_file
    oasis_deps: tuple[str, ...] = ()     # Paths relative to Oasis32/lib
    itty_deps: tuple[str, ...] = ()      # Paths relative to itty/oasis32
    itty_bss_only: tuple[str, ...] = ()  # itty/oasis32 modules whose `bss` only is placed
    pre_imods: tuple[str, ...] = ()      # PIC `.imod` `.mw` files to assemble into tmp_dir first
    has_bss: bool = True
    max_steps: int = 2_000_000


SUITES: tuple[SuiteSpec, ...] = (
    SuiteSpec(
        name="itty_arith",
        test_file="ittytest/itty_arith_test.mw",
        entry="test_itty_arith_unit",
        itty_deps=("core/src/itty_arith.mw",),
        has_bss=False,
    ),
    SuiteSpec(
        name="itty_gc",
        test_file="ittytest/itty_gc_test.mw",
        entry="test_itty_gc_unit",
        itty_deps=("core/src/itty_gc.mw",),
    ),
    SuiteSpec(
        name="itty_lex",
        test_file="ittytest/itty_lex_test.mw",
        entry="test_itty_lex_unit",
        itty_deps=("core/src/itty_lex.mw",),
    ),
    SuiteSpec(
        name="itty_compile",
        test_file="ittytest/itty_compile_test.mw",
        entry="test_itty_compile_unit",
        oasis_deps=(
            "strings/strings.mw",
            "path/path.mw",
        ),
        itty_deps=(
            "core/src/itty_err.mw",
            "core/src/itty_lex.mw",
            "core/src/itty_comp_tbl.mw",
            "core/src/itty_parse.mw",
            "core/src/itty_compile.mw",
        ),
        max_steps=5_000_000,
    ),
    SuiteSpec(
        name="itty_vm",
        test_file="ittytest/itty_vm_test.mw",
        entry="test_itty_vm_unit",
        oasis_deps=(
            "strings/strings.mw",
            "path/path.mw",
        ),
        itty_deps=(
            "core/src/itty_err.mw",
            "core/src/itty_arith.mw",
            "core/src/itty_gc.mw",
            "core/src/itty_map.mw",
            "core/src/itty_imod.mw",
            "core/src/itty_lex.mw",
            "core/src/itty_comp_tbl.mw",
            "core/src/itty_parse.mw",
            "core/src/itty_compile.mw",
            "core/src/itty_stdlib.mw",
            "core/src/itty_vm.mw",
        ),
        itty_bss_only=("ittytest/itty_compile_test.mw",),
        max_steps=60_000_000,
    ),
    SuiteSpec(
        name="itty_imod",
        test_file="ittytest/itty_imod_test.mw",
        entry="test_itty_imod_unit",
        oasis_deps=("strings/strings.mw",),
        itty_deps=(
            "core/src/itty_err.mw",
            "core/src/itty_arith.mw",
            "core/src/itty_gc.mw",
            "core/src/itty_map.mw",
            "core/src/itty_imod.mw",
            "core/src/itty_stdlib.mw",
            "core/src/itty_vm.mw",
        ),
        pre_imods=("ittytest/test_imod.mw",),
    ),
)


def _generate_wrapper(suite: SuiteSpec, itty_oasis_root: Path) -> str:
    """Generate a temporary Midway entry wrapper for running `suite` in rv32_sim."""
    lines = [
        'th    @import "test_harness/src/test_harness.mw"',
        'sink  @import "test_harness/src/test_sink_host.mw"',
    ]

    oasis_aliases: list[str] = []
    for idx, dep_rel in enumerate(suite.oasis_deps):
        alias = f"olib_{idx}"
        lines.append(f'{alias} @import "{dep_rel}"')
        oasis_aliases.append(alias)

    itty_aliases: list[str] = []
    for idx, dep_rel in enumerate(suite.itty_deps):
        alias = f"imod_{idx}"
        dep_abs = (itty_oasis_root / dep_rel).resolve().as_posix()
        lines.append(f'{alias} @import "{dep_abs}"')
        itty_aliases.append(alias)

    bss_only_aliases: list[str] = []
    for idx, dep_rel in enumerate(suite.itty_bss_only):
        alias = f"ibss_{idx}"
        dep_abs = (itty_oasis_root / dep_rel).resolve().as_posix()
        lines.append(f'{alias} @import "{dep_abs}"')
        bss_only_aliases.append(alias)

    test_abs = (itty_oasis_root / suite.test_file).resolve().as_posix()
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
    for alias in itty_aliases:
        lines.append(f"    @place {alias}::code")
    lines.append("    @place suite::code")
    lines.append("    @place th::bss")
    lines.append("    @place sink::bss")
    for alias in bss_only_aliases:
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
    itty_oasis_root: Path,
    oasis_root: Path,
    *,
    PlusCompiler,
    Assembler,
    MidwayError,
    run_rv32,
    SimTrap,
) -> tuple[bool, str, str]:
    """Compile and execute one (suite, opt_mode) pair."""
    wrapper_src = _generate_wrapper(suite, itty_oasis_root)
    search_dirs = [
        oasis_root / "include" / "midway",
        oasis_root / "lib",
        itty_oasis_root / "core" / "include",
        itty_oasis_root / "core" / "src",
    ]

    with tempfile.TemporaryDirectory(prefix=f"mw_itty_{suite.name}_") as tmp:
        tmp_dir = Path(tmp)
        try:
            for imod_rel in suite.pre_imods:
                imod_src = (itty_oasis_root / imod_rel).resolve()
                icomp = PlusCompiler(search_dirs=search_dirs, opt_mode=opt_mode)
                icore_src = icomp.compile_to_core(imod_src)
                icore_path = tmp_dir / f"{imod_src.stem}.core.mw"
                icore_path.write_bytes(icore_src.encode("cp437"))
                iasm = Assembler(search_dirs=[tmp_dir, *search_dirs], out_dir=tmp_dir)
                iouts, _ = iasm.assemble(icore_path)
                for out_path, data in iouts.items():
                    out_path.write_bytes(data)

            entry_path = tmp_dir / f"{suite.name}_host.mw"
            entry_path.write_bytes(wrapper_src.encode("cp437"))

            compiler = PlusCompiler(search_dirs=[tmp_dir, *search_dirs], opt_mode=opt_mode)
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
    itty_oasis_root = Path(__file__).resolve().parent.parent
    repos_root = itty_oasis_root.parent.parent

    parser = argparse.ArgumentParser(
        description="Run Itty Oasis32 Midway Tier-1 pure-RAM unit tests on host (rv32_sim)."
    )
    parser.add_argument(
        "suites",
        nargs="*",
        help="Optional suite names to run (default: all registered Tier-1 suites)",
    )
    parser.add_argument(
        "--oasis32-dir",
        default=str(repos_root / "Oasis32"),
        help="Path to sibling Oasis32 repository (default: ../../Oasis32)",
    )
    parser.add_argument(
        "--midway-dir",
        default=str(repos_root / "Oasis32/midway"),
        help="Path to sibling midway repository (default: ../../Oasis32/midway)",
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
        sys.stderr.write(f"error: midway/python not found at {midway_py}\n")
        return 2
    if not (oasis_root / "lib" / "test_harness" / "src" / "test_harness.mw").is_file():
        sys.stderr.write(f"error: Oasis32 test_harness.mw not found under {oasis_root}\n")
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
                itty_oasis_root,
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

    print(f"\nItty Host Tier-1 summary: {total - failed}/{total} passed")
    return 0 if failed == 0 else 1


if __name__ == "__main__":
    raise SystemExit(main())
