#!/usr/bin/env python3
"""Host-side Oasis32 DOS install-bundle builder (`mkdos.py`).

Oasis-style CLI mirror (`tools/oasis_cli/`):
  mkdos <manifest> [--kernel <path>] [--output <path>]

Reads a declarative manifest (e.g. `dos/dos.manifest`) using standard Oasis32
`ROOT` (`//`) and relative path semantics, combines the CRC-32-stamped resident
DOS kernel (`dos_kernel.obt`, LBA 0..super_lba-1) with a freshly generated
read-only OasisFS v1 install volume, and writes `dos.obt`.

Mirrors the future native Oasis32 `mkdos.oex` (`SELF_HOST_DOS`).
"""

from __future__ import annotations

import argparse
import fnmatch
import glob as glob_mod
import os
import shlex
import struct
import sys
from pathlib import Path

_REPO_ROOT = Path(__file__).resolve().parents[2]
_CMAKE_DIR = str(_REPO_ROOT / "cmake")
if _CMAKE_DIR not in sys.path:
    sys.path.insert(0, _CMAKE_DIR)

from pack_boot_bundle import (  # noqa: E402
    BOOT_HEADER_MAGIC,
    BOOT_HEADER_SIZE,
    SECTOR_SIZE,
    DirNode,
    assign_lbas,
    build_superblock,
    emit_node_sectors,
    split_abs_path,
)


def _find_root(start_dir: Path) -> Path | None:
    cur = start_dir.resolve()
    while True:
        if (cur / "ROOT").is_file():
            return cur
        if cur.parent == cur:
            return None
        cur = cur.parent


def _resolve_manifest_path(raw: str, base_dir: Path, root: Path | None) -> Path:
    if raw.startswith("//"):
        if root is None:
            raise ValueError(f"no ROOT tag file found for {raw!r}")
        rest = raw[2:]
        parts: list[str] = []
        for seg in rest.split("/"):
            if seg in ("", "."):
                continue
            if seg == "..":
                if not parts:
                    raise ValueError(f"path escapes ROOT: {raw!r}")
                parts.pop()
            else:
                parts.append(seg)
        return (root / Path(*parts)).resolve()
    p = Path(raw)
    if p.is_absolute():
        return p.resolve()
    return (base_dir / p).resolve()


def _load_manifest(
    manifest_path: Path,
) -> tuple[dict[str, object], DirNode]:
    base_dir = manifest_path.resolve().parent
    root = _find_root(base_dir)
    meta: dict[str, object] = {
        "kernel": None,
        "output": None,
        "super_lba": 128,
        "max_end_lba": 65536,
        "label": "DOS_INSTALL",
    }
    tree = DirNode("")

    for lineno, raw_line in enumerate(
        manifest_path.read_text(encoding="utf-8").splitlines(), 1
    ):
        line = raw_line.strip()
        if not line or line.startswith("#"):
            continue
        tokens = shlex.split(line, posix=True)
        op = tokens[0]

        if op == "KERNEL" and len(tokens) == 2:
            meta["kernel"] = _resolve_manifest_path(tokens[1], base_dir, root)
        elif op == "OUTPUT" and len(tokens) == 2:
            meta["output"] = _resolve_manifest_path(tokens[1], base_dir, root)
        elif op == "SUPER_LBA" and len(tokens) == 2:
            meta["super_lba"] = int(tokens[1], 0)
        elif op == "MAX_END_LBA" and len(tokens) == 2:
            meta["max_end_lba"] = int(tokens[1], 0)
        elif op == "LABEL" and len(tokens) == 2:
            meta["label"] = tokens[1]
        elif op == "DIR" and len(tokens) == 2:
            tree.ensure_dir(split_abs_path(tokens[1]))
        elif op in ("FILE", "TEXTFILE") and len(tokens) == 3:
            is_text = op == "TEXTFILE"
            dest = tokens[1]
            src = _resolve_manifest_path(tokens[2], base_dir, root)
            if not src.is_file():
                raise FileNotFoundError(
                    f"{manifest_path}:{lineno}: source file not found: {src}"
                )
            data = src.read_bytes()
            if is_text:
                data = data.replace(b"\r\n", b"\n")
            tree.add_file(split_abs_path(dest), data)
        elif op in ("GLOB", "TEXTGLOB") and len(tokens) == 3:
            is_text = op == "TEXTGLOB"
            dest_dir = tokens[1].rstrip("/")
            pat_path = _resolve_manifest_path(tokens[2], base_dir, root)
            matched = sorted(Path(p) for p in glob_mod.glob(str(pat_path)))
            if not matched:
                raise FileNotFoundError(
                    f"{manifest_path}:{lineno}: glob matched no files: {tokens[2]}"
                )
            for src in matched:
                if not src.is_file():
                    continue
                data = src.read_bytes()
                if is_text:
                    data = data.replace(b"\r\n", b"\n")
                tree.add_file(split_abs_path(f"{dest_dir}/{src.name}"), data)
        elif op in ("TREE", "TEXTTREE") and len(tokens) >= 4:
            is_text = op == "TEXTTREE"
            dest_dir = tokens[1].rstrip("/")
            src_root = _resolve_manifest_path(tokens[2], base_dir, root)
            inc_pat = tokens[3]
            excludes = [t[1:] for t in tokens[4:] if t.startswith("!")]
            if not src_root.is_dir():
                raise FileNotFoundError(
                    f"{manifest_path}:{lineno}: source dir not found: {src_root}"
                )
            for src in sorted(src_root.rglob("*")):
                if not src.is_file():
                    continue
                rel = src.relative_to(src_root).as_posix()
                if not fnmatch.fnmatch(src.name, inc_pat):
                    continue
                if any(
                    fnmatch.fnmatch(rel, ex) or fnmatch.fnmatch(src.name, ex)
                    for ex in excludes
                ):
                    continue
                data = src.read_bytes()
                if is_text:
                    data = data.replace(b"\r\n", b"\n")
                tree.add_file(split_abs_path(f"{dest_dir}/{rel}"), data)
        else:
            raise ValueError(
                f"{manifest_path}:{lineno}: invalid manifest directive: {line!r}"
            )

    return meta, tree


def build_dos_bundle(
    manifest_path: Path,
    *,
    kernel_override: Path | None = None,
    output_override: Path | None = None,
) -> tuple[Path, int, int, int]:
    """Build bundled `dos.obt` from `manifest_path`.

    Returns `(out_path, kernel_size, sector_count, total_size)`.
    """
    meta, tree = _load_manifest(manifest_path)
    kernel_path = kernel_override or meta["kernel"]
    out_path = output_override or meta["output"]
    super_lba = int(meta["super_lba"])  # type: ignore[arg-type]
    max_end_lba = int(meta["max_end_lba"])  # type: ignore[arg-type]
    label = str(meta["label"])

    if not isinstance(kernel_path, Path) or not isinstance(out_path, Path):
        raise ValueError("manifest must specify KERNEL and OUTPUT (or pass --kernel/--output)")
    if super_lba < 1 or max_end_lba <= super_lba + 1:
        raise ValueError("invalid SUPER_LBA / MAX_END_LBA bounds")

    kernel = kernel_path.read_bytes()
    if len(kernel) < BOOT_HEADER_SIZE:
        raise ValueError(f"kernel image too small ({len(kernel)} bytes)")
    magic, _load, _entry, payload_size, _crc = struct.unpack_from("<IIIII", kernel, 0)
    if magic != BOOT_HEADER_MAGIC:
        raise ValueError(f"kernel bad boot header magic 0x{magic:08X}")
    if len(kernel) != BOOT_HEADER_SIZE + payload_size:
        raise ValueError(
            f"kernel size mismatch (file={len(kernel)}, expected={BOOT_HEADER_SIZE + payload_size})"
        )

    kernel_limit = super_lba * SECTOR_SIZE
    if len(kernel) > kernel_limit:
        raise ValueError(
            f"resident kernel ({len(kernel)} B) exceeds reserved window ({kernel_limit} B)"
        )

    data_lba = super_lba + 1
    first_unchained_lba = assign_lbas(tree, data_lba)
    if first_unchained_lba > max_end_lba:
        raise ValueError(
            f"install volume end LBA ({first_unchained_lba}) exceeds MAX_END_LBA ({max_end_lba})"
        )

    sector_count = first_unchained_lba - super_lba
    sb = build_superblock(sector_count, data_lba, first_unchained_lba, label)
    data_sectors: list[bytes] = []
    emit_node_sectors(tree, data_sectors)

    out_bytes = kernel + bytes(kernel_limit - len(kernel)) + sb + b"".join(data_sectors)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(out_bytes)
    return out_path, len(kernel), sector_count, len(out_bytes)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        prog="mkdos",
        description="Build Oasis32 DOS boot bundle (kernel + read-only OAFS install volume).",
    )
    parser.add_argument("manifest", help="Declarative DOS manifest (e.g. dos/dos.manifest)")
    parser.add_argument("--kernel", default=None, help="Override KERNEL image path")
    parser.add_argument("--output", default=None, help="Override OUTPUT bundle path")
    args = parser.parse_args(argv)

    try:
        out_path, ksz, secs, total = build_dos_bundle(
            Path(args.manifest),
            kernel_override=Path(args.kernel) if args.kernel else None,
            output_override=Path(args.output) if args.output else None,
        )
    except (OSError, ValueError) as exc:
        sys.stderr.write(f"mkdos: {exc}\n")
        return 1

    print(
        f"mkdos: kernel={ksz} B, install OAFS={secs} sectors, "
        f"total={total} B -> {out_path}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
