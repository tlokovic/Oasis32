#!/usr/bin/env python3
"""Midway Core (RV32IMAC_Zifencei) reference assembler CLI.

Usage:
  python mwa.py <entry.mw> [-I DIR ...] [--out-dir DIR] [--emit-expanded]
                [--depfile FILE] [--depfile-target TARGET]
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from midway_core import Assembler, MidwayError, format_layout_map, format_size_report
from midway_core.dirty import is_up_to_date
from midway_core.paths import default_search_dirs


def _escape_dep_path(p: Path | str) -> str:
    s = str(p).replace("\\", "/")
    s = s.replace("$", "$$").replace(" ", "\\ ").replace("#", "\\#")
    return s


def _write_depfile(
    depfile: Path,
    targets: list[str],
    deps: list[Path],
) -> None:
    depfile.parent.mkdir(parents=True, exist_ok=True)
    lhs = " ".join(_escape_dep_path(t) for t in targets)
    rhs = " ".join(_escape_dep_path(d) for d in deps)
    depfile.write_text(f"{lhs}: {rhs}\n", encoding="utf-8")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Midway Core reference assembler.")
    parser.add_argument("entry", help="Entry .mw source file")
    parser.add_argument(
        "-I",
        dest="include_dirs",
        action="append",
        default=[],
        help="Add @import/@incbin search directory",
    )
    parser.add_argument(
        "--out-dir",
        default=None,
        help="Override base directory for relative @output paths",
    )
    parser.add_argument(
        "--emit-expanded",
        action="store_true",
        help="Print post-elaboration (@if/@inst-free) structure to stdout",
    )
    parser.add_argument(
        "--depfile",
        default=None,
        help="Write Ninja/Make dependency file (.d) listing entry, @import, and @incbin inputs",
    )
    parser.add_argument(
        "--depfile-target",
        default=None,
        help="Override target path written on the LHS of --depfile (default: @output paths)",
    )
    parser.add_argument(
        "--map",
        default=None,
        metavar="FILE",
        help="Write layout map (scopes + symbols) to FILE (or '-' for stdout)",
    )
    parser.add_argument(
        "--size",
        default=None,
        metavar="FILE",
        help="Write size & bounded-region slack report to FILE (or '-' for stdout)",
    )
    parser.add_argument(
        "-f",
        "--force",
        action="store_true",
        help="Force rebuild even when all @output files are up to date",
    )
    args = parser.parse_args(argv)

    entry_path = Path(args.entry)
    search_dirs = default_search_dirs([Path(d) for d in args.include_dirs])
    out_dir_override = Path(args.out_dir) if args.out_dir else None

    bypass_dirty = (
        args.force
        or args.emit_expanded
        or args.depfile is not None
        or args.map is not None
        or args.size is not None
    )
    if not bypass_dirty and is_up_to_date(entry_path, search_dirs, out_dir_override):
        return 0

    try:
        asm = Assembler(
            search_dirs=search_dirs,
            out_dir=out_dir_override,
        )
        outputs, expanded = asm.assemble(
            entry_path,
            emit_expanded=args.emit_expanded,
        )
    except MidwayError as exc:
        sys.stderr.write(exc.format() + "\n")
        return 1

    if expanded is not None:
        sys.stdout.write(expanded)

    for out_path, data in outputs.items():
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_bytes(data)

    if args.depfile:
        targets = (
            [args.depfile_target]
            if args.depfile_target
            else [str(p) for p in outputs.keys()]
        )
        _write_depfile(Path(args.depfile), targets, asm.input_files())

    if args.map is not None:
        text = format_layout_map(asm, outputs, title=Path(args.entry).name)
        if args.map == "-":
            sys.stdout.write(text)
        else:
            p = Path(args.map)
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text, encoding="utf-8")

    if args.size is not None:
        text = format_size_report(asm, outputs, title=Path(args.entry).name)
        if args.size == "-":
            sys.stdout.write(text)
        else:
            p = Path(args.size)
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(text, encoding="utf-8")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
