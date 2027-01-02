#!/usr/bin/env python3
"""Host-side Oasis32 DOS install-bundle builder (`mkdos.py`).

Oasis-style CLI mirror (`tools/oasis_cli/`):
  mkdos <manifest> [--kernel <path>] [--output <path>]

Reads a declarative manifest (e.g. `dos/dos.manifest`) using standard Oasis32
`ROOT` (`//`) and relative path semantics, combines the CRC-32-stamped resident
DOS kernel (`dos_kernel.obt`, LBA 0..super_lba-1) with a freshly generated
read-only OasisFS v1 install volume, and writes `dos.obt`.

Mirrors the future native Oasis32 `mkdos.oex` (`SELF_HOST_DOS`).
Reference: docs/helpfiles/dos.txt, docs/helpfiles/oafs-format.txt
"""

from __future__ import annotations

import argparse
import fnmatch
import glob as glob_mod
import shlex
import struct
import sys
from pathlib import Path

SECTOR_SIZE = 512
BOOT_HEADER_MAGIC = 0x3233414F  # "OA32" (little-endian)
BOOT_HEADER_SIZE = 32

OAFS_MAGIC = 0x5346414F  # "OAFS" (little-endian)
OAFS_VERSION = 2
OAFS_SUPER_FLAG_READONLY = 1 << 0
OAFS_BLOCK_HDR_SIZE = 20
OAFS_BLOCK_DATA_SIZE = 492
OAFS_ENTRY_SIZE = 64
OAFS_NAME_MAX_LEN = 47
OAFS_LABEL_MAX_LEN = 31
OAFS_FLAG_USED = 1 << 0
OAFS_FLAG_DIR = 1 << 1


class DirNode:
    def __init__(self, name: str):
        self.name = name
        self.children: dict[str, "DirNode | FileNode"] = {}
        self.head_lba: int = 0
        self.block_count: int = 0

    def ensure_dir(self, parts: list[str]) -> "DirNode":
        cur = self
        for part in parts:
            validate_name(part)
            if part in cur.children:
                child = cur.children[part]
                if not isinstance(child, DirNode):
                    raise ValueError(f"path conflict: '{part}' is already a file")
                cur = child
            else:
                node = DirNode(part)
                cur.children[part] = node
                cur = node
        return cur

    def add_file(self, parts: list[str], data: bytes) -> None:
        if not parts:
            raise ValueError("file path cannot be '/'")
        parent = self.ensure_dir(parts[:-1])
        leaf = parts[-1]
        validate_name(leaf)
        if leaf in parent.children:
            raise ValueError(f"duplicate entry '{'/'.join(parts)}'")
        parent.children[leaf] = FileNode(leaf, data)


class FileNode:
    def __init__(self, name: str, data: bytes):
        self.name = name
        self.data = data
        self.head_lba: int = 0
        self.block_count: int = 0


def validate_name(name: str) -> None:
    raw = name.encode("ascii")
    if not (1 <= len(raw) <= OAFS_NAME_MAX_LEN):
        raise ValueError(f"invalid OAFS filename length: {name!r}")
    for b in raw:
        if b < 0x20 or b > 0x7E or b == 0x2F:
            raise ValueError(f"invalid OAFS filename character in {name!r}")


def split_abs_path(path: str) -> list[str]:
    if not path.startswith("/"):
        raise ValueError(f"manifest path must be absolute (start with '/'): {path!r}")
    parts = [p for p in path.split("/") if p]
    for p in parts:
        if p in (".", ".."):
            raise ValueError(
                f"manifest path must be normalized (no '.' or '..'): {path!r}"
            )
    return parts


def blocks_needed(byte_len: int) -> int:
    if byte_len == 0:
        return 1
    return (byte_len + OAFS_BLOCK_DATA_SIZE - 1) // OAFS_BLOCK_DATA_SIZE


def assign_lbas(node: DirNode | FileNode, next_lba: int) -> int:
    if isinstance(node, DirNode):
        stream_len = len(node.children) * OAFS_ENTRY_SIZE
        cnt = blocks_needed(stream_len)
        node.head_lba = next_lba
        node.block_count = cnt
        next_lba += cnt
        for name in sorted(node.children.keys()):
            next_lba = assign_lbas(node.children[name], next_lba)
        return next_lba
    cnt = blocks_needed(len(node.data))
    node.head_lba = next_lba
    node.block_count = cnt
    return next_lba + cnt


def pack_chain(head_lba: int, payload: bytes, write_seq: int = 0) -> list[bytes]:
    cnt = blocks_needed(len(payload))
    tail_lba = head_lba + cnt - 1
    sectors: list[bytes] = []
    for i in range(cnt):
        prev_lba = tail_lba if i == 0 else (head_lba + i - 1)
        next_lba = 0 if i == cnt - 1 else (head_lba + i + 1)
        file_offset = i * OAFS_BLOCK_DATA_SIZE
        chunk = payload[file_offset : file_offset + OAFS_BLOCK_DATA_SIZE]
        blk_seq = write_seq if i == 0 else 0
        hdr = struct.pack("<IIIII", prev_lba, next_lba, file_offset, len(chunk), blk_seq)
        sec = hdr + chunk + bytes(OAFS_BLOCK_DATA_SIZE - len(chunk))
        assert len(sec) == SECTOR_SIZE
        sectors.append(sec)
    return sectors


def emit_node_sectors(
    node: DirNode | FileNode, out_sectors: list[bytes], write_seq: int = 0
) -> None:
    if isinstance(node, DirNode):
        entries = bytearray()
        for name in sorted(node.children.keys()):
            child = node.children[name]
            flags = OAFS_FLAG_USED | (OAFS_FLAG_DIR if isinstance(child, DirNode) else 0)
            name_bytes = name.encode("ascii")
            entry = (
                struct.pack("<IIII", flags, child.head_lba, 0, 0)
                + name_bytes
                + bytes(48 - len(name_bytes))
            )
            assert len(entry) == OAFS_ENTRY_SIZE
            entries.extend(entry)
        out_sectors.extend(pack_chain(node.head_lba, bytes(entries), write_seq=write_seq))
        for name in sorted(node.children.keys()):
            emit_node_sectors(node.children[name], out_sectors, write_seq=write_seq)
    else:
        out_sectors.extend(pack_chain(node.head_lba, node.data, write_seq=write_seq))


def build_superblock(
    sector_count: int,
    root_dir_lba: int,
    first_unchained_lba: int,
    label: str,
) -> bytes:
    lbl_bytes = label.encode("ascii")
    if len(lbl_bytes) > OAFS_LABEL_MAX_LEN:
        raise ValueError(f"volume label too long (max {OAFS_LABEL_MAX_LEN}): {label!r}")
    hdr = struct.pack(
        "<IIIIIII",
        OAFS_MAGIC,
        OAFS_VERSION,
        OAFS_SUPER_FLAG_READONLY,
        sector_count,
        root_dir_lba,
        0,  # free_list_lba
        first_unchained_lba,
    )
    sb = hdr + lbl_bytes + bytes(32 - len(lbl_bytes)) + bytes(452)
    assert len(sb) == SECTOR_SIZE
    return sb


def _find_root(start_dir: Path) -> Path | None:
    cur = start_dir.resolve()
    while True:
        if (cur / "ROOT").is_file():
            return cur
        if cur.parent == cur:
            return None
        cur = cur.parent


def _resolve_manifest_path(raw: str, base_dir: Path, root: Path | None) -> Path:
    if raw in ("^", "%", "$") or raw.startswith(("^/", "%/", "$/")):
        if root is None:
            raise ValueError(f"no ROOT tag file found for {raw!r}")
        anchor = raw[0]
        if anchor == "^":
            parts: list[str] = []
        else:
            rel_parts = list(base_dir.resolve().relative_to(root).parts)
            src_parts = rel_parts[1:] if (rel_parts and rel_parts[0] == "build") else rel_parts
            parts = (["build"] + src_parts) if anchor == "%" else list(src_parts)
        rest = raw[1:].lstrip("/")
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
