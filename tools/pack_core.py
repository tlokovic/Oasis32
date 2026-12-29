#!/usr/bin/env python3
"""Core `.pack` v1 archive codec, path validation, and streaming pack/unpack.

Implements the Oasis32 `.pack` v1 binary format (`docs/helpfiles/pack-format.txt`)
with capped-RAM streaming I/O so arbitrarily large files and archives work cleanly.
"""

from __future__ import annotations

import fnmatch
import os
import struct
import zlib
from dataclasses import dataclass
from typing import BinaryIO, Callable, Iterable, Iterator

# ---------------------------------------------------------------------------
# Format Constants (matches lib/pack.mw)
# ---------------------------------------------------------------------------
PACK_HEADER_MAGIC = 0x4B50414F      # ASCII "OAPK" little-endian
PACK_FORMAT_VERSION = 1
PACK_HEADER_SIZE = 32
PACK_HEADER_CRC_LEN = 28

PACK_METHOD_STORED = 0
PACK_FLAG_UNPACK_AT_ROOT = 0x0001
PACK_FLAGS_KNOWN_MASK = 0x0001

PACK_ENTRY_HDR_SIZE = 12
PACK_ENTRY_TYPE_FILE = 0
PACK_ENTRY_TYPE_DIR = 1

PACK_PATH_MAX_LEN = 255
PACK_COMPONENT_MAX_LEN = 47

DOS_EXE_HEADER_MAGIC = 0x5845414F   # ASCII "OAEX" little-endian
DOS_EXE_HEADER_SIZE = 32

STREAM_CHUNK_SIZE = 65536

_HDR_PREFIX_FMT = "<IBBHIIII4s"     # 28 bytes [+0x00..+0x1B]
_HDR_FULL_FMT = "<IBBHIIII4sI"      # 32 bytes [+0x00..+0x1F]
_ENTRY_HDR_FMT = "<BBHII"           # 12 bytes [+0x00..+0x0B]
_OAEX_HDR_FMT = "<IIIII12s"         # 32 bytes


class PackError(ValueError):
    """Raised when a `.pack` archive, path, or operation is invalid."""


@dataclass(frozen=True)
class PackHeader:
    version: int
    method: int
    flags: int
    stored_size: int
    uncomp_size: int
    payload_crc32: int
    entry_count: int

    @property
    def unpack_at_root(self) -> bool:
        return bool(self.flags & PACK_FLAG_UNPACK_AT_ROOT)


@dataclass(frozen=True)
class PackEntry:
    entry_type: int
    rel_path: str
    file_type: int
    data_size: int
    data_offset: int  # absolute byte offset of data inside the source file

    @property
    def is_dir(self) -> bool:
        return self.entry_type == PACK_ENTRY_TYPE_DIR


# ---------------------------------------------------------------------------
# Pure Codec & Validation Helpers
# ---------------------------------------------------------------------------
def crc32_ieee(data: bytes, init: int = 0) -> int:
    return zlib.crc32(data, init) & 0xFFFFFFFF


def validate_rel_path(raw: bytes) -> str:
    """Validate a raw relative path slice per pack-format.txt Section 4."""
    if not (1 <= len(raw) <= PACK_PATH_MAX_LEN):
        raise PackError(f"invalid path length: {len(raw)}")
    if b"\x00" in raw:
        raise PackError("path contains NUL byte")
    if raw[0:1] == b"/" or raw[-1:] == b"/":
        raise PackError(f"path cannot start or end with '/': {raw!r}")

    parts = raw.split(b"/")
    for comp in parts:
        if not (1 <= len(comp) <= PACK_COMPONENT_MAX_LEN):
            raise PackError(f"invalid path component length ({len(comp)}): {raw!r}")
        if comp in (b".", b".."):
            raise PackError(f"path contains forbidden component {comp!r}")
    try:
        return raw.decode("ascii")
    except UnicodeDecodeError as exc:
        raise PackError(f"non-ASCII path in archive: {raw!r}") from exc


def encode_header(
    flags: int,
    stored_size: int,
    uncomp_size: int,
    payload_crc32: int,
    entry_count: int,
    method: int = PACK_METHOD_STORED,
) -> bytes:
    if method != PACK_METHOD_STORED:
        raise PackError(f"unsupported compression method: {method}")
    if flags & ~PACK_FLAGS_KNOWN_MASK:
        raise PackError(f"unknown header flags: 0x{flags:04X}")
    prefix = struct.pack(
        _HDR_PREFIX_FMT,
        PACK_HEADER_MAGIC,
        PACK_FORMAT_VERSION,
        method,
        flags,
        stored_size,
        uncomp_size,
        payload_crc32 & 0xFFFFFFFF,
        entry_count,
        b"\x00\x00\x00\x00",
    )
    hdr_crc = crc32_ieee(prefix)
    return prefix + struct.pack("<I", hdr_crc)


def decode_and_validate_header(buf: bytes, avail_bytes: int) -> PackHeader:
    if len(buf) != PACK_HEADER_SIZE:
        raise PackError("short archive header")
    (
        magic,
        version,
        method,
        flags,
        stored_size,
        uncomp_size,
        payload_crc32,
        entry_count,
        reserved,
        hdr_crc,
    ) = struct.unpack(_HDR_FULL_FMT, buf)

    if magic != PACK_HEADER_MAGIC:
        raise PackError("invalid archive magic (expected 'OAPK')")
    if version != PACK_FORMAT_VERSION:
        raise PackError(f"unsupported archive version: {version}")
    if method != PACK_METHOD_STORED:
        raise PackError(f"unsupported compression method: {method}")
    if (flags & ~PACK_FLAGS_KNOWN_MASK) or reserved != b"\x00\x00\x00\x00":
        raise PackError("invalid header flags or non-zero reserved bytes")
    if crc32_ieee(buf[:PACK_HEADER_CRC_LEN]) != hdr_crc:
        raise PackError("archive header CRC-32 mismatch")
    if avail_bytes < PACK_HEADER_SIZE or stored_size != avail_bytes - PACK_HEADER_SIZE:
        raise PackError("archive size mismatch (truncated or trailing bytes)")
    if method == PACK_METHOD_STORED and uncomp_size != stored_size:
        raise PackError("uncompressed size does not match stored size")

    return PackHeader(
        version=version,
        method=method,
        flags=flags,
        stored_size=stored_size,
        uncomp_size=uncomp_size,
        payload_crc32=payload_crc32,
        entry_count=entry_count,
    )


def encode_entry_header(
    entry_type: int, path_len: int, file_type: int, data_size: int
) -> bytes:
    if entry_type not in (PACK_ENTRY_TYPE_FILE, PACK_ENTRY_TYPE_DIR):
        raise PackError(f"invalid entry_type: {entry_type}")
    if not (1 <= path_len <= PACK_PATH_MAX_LEN):
        raise PackError(f"invalid path_len: {path_len}")
    if entry_type == PACK_ENTRY_TYPE_DIR:
        if file_type != 0 or data_size != 0:
            raise PackError("directory entry must have file_type=0 and data_size=0")
    return struct.pack(_ENTRY_HDR_FMT, entry_type, 0, path_len, file_type, data_size)


def decode_entry_header(buf: bytes) -> tuple[int, int, int, int]:
    if len(buf) != PACK_ENTRY_HDR_SIZE:
        raise PackError("truncated entry header")
    entry_type, entry_flags, path_len, file_type, data_size = struct.unpack(
        _ENTRY_HDR_FMT, buf
    )
    if entry_type not in (PACK_ENTRY_TYPE_FILE, PACK_ENTRY_TYPE_DIR):
        raise PackError(f"invalid entry_type: {entry_type}")
    if entry_flags != 0:
        raise PackError(f"non-zero entry_flags: 0x{entry_flags:02X}")
    if not (1 <= path_len <= PACK_PATH_MAX_LEN):
        raise PackError(f"invalid path_len: {path_len}")
    if entry_type == PACK_ENTRY_TYPE_DIR:
        if file_type != 0 or data_size != 0:
            raise PackError("directory entry must have file_type=0 and data_size=0")
    return entry_type, path_len, file_type, data_size


# ---------------------------------------------------------------------------
# Self-Extracting Archive Detection & Archive Reader
# ---------------------------------------------------------------------------
def find_archive_offset(fp: BinaryIO, file_size: int) -> int:
    """Return byte offset of the `.pack` header (0 for standalone, 32+P for SFX)."""
    if file_size < PACK_HEADER_SIZE:
        raise PackError("file too small to contain a .pack archive")
    fp.seek(0)
    magic_bytes = fp.read(4)
    magic = struct.unpack("<I", magic_bytes)[0]
    if magic == PACK_HEADER_MAGIC:
        return 0
    if magic == DOS_EXE_HEADER_MAGIC:
        fp.seek(0)
        oaex = fp.read(DOS_EXE_HEADER_SIZE)
        _, _, _, payload_sz, _, _ = struct.unpack(_OAEX_HDR_FMT, oaex)
        offset = DOS_EXE_HEADER_SIZE + payload_sz
        if offset >= file_size:
            raise PackError("DOS executable has no appended .pack archive")
        return offset
    raise PackError("file is neither a .pack archive ('OAPK') nor a self-extracting executable ('OAEX')")


def verify_and_scan_archive(
    fp: BinaryIO, file_size: int, archive_offset: int | None = None
) -> tuple[int, PackHeader, list[PackEntry]]:
    """Validate header, verify payload CRC-32, and scan all entries in strict DFS order."""
    if archive_offset is None:
        archive_offset = find_archive_offset(fp, file_size)

    fp.seek(archive_offset)
    hdr_bytes = fp.read(PACK_HEADER_SIZE)
    hdr = decode_and_validate_header(hdr_bytes, file_size - archive_offset)

    # 1. Verify stored payload CRC-32 in streaming chunks
    crc = 0
    remaining = hdr.stored_size
    while remaining > 0:
        chunk = fp.read(min(STREAM_CHUNK_SIZE, remaining))
        if not chunk:
            raise PackError("unexpected EOF while verifying payload CRC-32")
        crc = crc32_ieee(chunk, crc)
        remaining -= len(chunk)
    if crc != hdr.payload_crc32:
        raise PackError(
            f"payload CRC-32 mismatch (got 0x{crc:08X}, expected 0x{hdr.payload_crc32:08X})"
        )

    # 2. Scan entry records (seeking past file data in O(1))
    payload_start = archive_offset + PACK_HEADER_SIZE
    payload_end = payload_start + hdr.uncomp_size
    fp.seek(payload_start)

    entries: list[PackEntry] = []
    seen_paths: set[str] = set()
    seen_dirs: set[str] = set()

    for _ in range(hdr.entry_count):
        pos = fp.tell()
        if pos + PACK_ENTRY_HDR_SIZE > payload_end:
            raise PackError("archive truncated inside entry header")
        ehdr = fp.read(PACK_ENTRY_HDR_SIZE)
        entry_type, path_len, file_type, data_size = decode_entry_header(ehdr)

        if fp.tell() + path_len > payload_end:
            raise PackError("archive truncated inside entry path")
        raw_path = fp.read(path_len)
        rel_path = validate_rel_path(raw_path)

        if rel_path in seen_paths:
            raise PackError(f"duplicate entry path in archive: {rel_path}")
        if "/" in rel_path:
            parent = rel_path.rsplit("/", 1)[0]
            if parent not in seen_dirs:
                raise PackError(
                    f"parent directory '{parent}' missing before '{rel_path}' (DFS order violated)"
                )

        data_offset = fp.tell()
        if data_offset + data_size > payload_end:
            raise PackError(f"archive truncated inside data for '{rel_path}'")
        if data_size > 0:
            fp.seek(data_size, os.SEEK_CUR)

        seen_paths.add(rel_path)
        if entry_type == PACK_ENTRY_TYPE_DIR:
            seen_dirs.add(rel_path)

        entries.append(
            PackEntry(
                entry_type=entry_type,
                rel_path=rel_path,
                file_type=file_type,
                data_size=data_size,
                data_offset=data_offset,
            )
        )

    if fp.tell() != payload_end:
        raise PackError("extra unconsumed bytes inside uncompressed stream")

    return archive_offset, hdr, entries


# ---------------------------------------------------------------------------
# Streaming Pack & Unpack Operations
# ---------------------------------------------------------------------------
def is_same_or_inside(parent_dir: str, candidate: str) -> bool:
    p = os.path.realpath(parent_dir)
    c = os.path.realpath(candidate)
    try:
        return os.path.commonpath([p, c]) == p
    except ValueError:
        # Different drives on Windows
        return False


def _is_excluded(name: str, rel: str, patterns: tuple[str, ...]) -> bool:
    for pat in patterns:
        if fnmatch.fnmatchcase(name, pat) or fnmatch.fnmatchcase(rel, pat):
            return True
    return False


def _iter_dir_dfs(
    src_dir: str,
    prefix: str = "",
    exclude: tuple[str, ...] = (),
) -> Iterator[tuple[int, str, str]]:
    """Yield (entry_type, rel_path, full_fs_path) in deterministic DFS pre-order."""
    names = sorted(os.listdir(src_dir))
    for name in names:
        rel = f"{prefix}/{name}" if prefix else name
        if exclude and _is_excluded(name, rel, exclude):
            continue
        full = os.path.join(src_dir, name)
        validate_rel_path(rel.encode("ascii"))
        if os.path.islink(full):
            raise PackError(f"symlinks are not supported: {full}")
        if os.path.isdir(full):
            yield (PACK_ENTRY_TYPE_DIR, rel, full)
            yield from _iter_dir_dfs(full, rel, exclude)
        elif os.path.isfile(full):
            yield (PACK_ENTRY_TYPE_FILE, rel, full)
        else:
            raise PackError(f"unsupported special file: {full}")


def create_pack(
    src_dir: str,
    out_path: str,
    *,
    unpack_at_root: bool = False,
    sfx_stub_path: str | None = None,
    exclude: Iterable[str] = (),
) -> PackHeader:
    """Create an `.opack` (or self-extracting `.oex`) from `src_dir`."""
    norm_excl = tuple(p.replace("\\", "/").strip("/") for p in exclude if p.strip("/"))
    if not os.path.isdir(src_dir):
        raise PackError(f"source is not an existing directory: {src_dir}")
    if is_same_or_inside(src_dir, out_path):
        rel_out = os.path.relpath(os.path.realpath(out_path), os.path.realpath(src_dir)).replace("\\", "/")
        parts = rel_out.split("/")
        excluded_out = False
        for i in range(len(parts)):
            sub_rel = "/".join(parts[: i + 1])
            if _is_excluded(parts[i], sub_rel, norm_excl):
                excluded_out = True
                break
        if not excluded_out:
            raise PackError("output archive cannot be inside the source directory tree")
    if os.path.isdir(out_path):
        raise PackError(f"output path is an existing directory: {out_path}")

    parent = os.path.dirname(os.path.abspath(out_path))
    if not os.path.isdir(parent):
        raise PackError(f"output parent directory does not exist: {parent}")

    stub_bytes: bytes | None = None
    if sfx_stub_path is not None:
        if not os.path.isfile(sfx_stub_path):
            raise PackError(f"unpack executable not found: {sfx_stub_path}")
        with open(sfx_stub_path, "rb") as sf:
            stub_bytes = sf.read()
        if len(stub_bytes) < DOS_EXE_HEADER_SIZE:
            raise PackError("unpack executable is too small")
        magic, _, _, payload_sz, _, _ = struct.unpack(
            _OAEX_HDR_FMT, stub_bytes[:DOS_EXE_HEADER_SIZE]
        )
        if magic != DOS_EXE_HEADER_MAGIC or len(stub_bytes) != DOS_EXE_HEADER_SIZE + payload_sz:
            raise PackError("unpack stub is not a valid standalone OAEX executable")

    flags = PACK_FLAG_UNPACK_AT_ROOT if unpack_at_root else 0
    # Pre-validate DFS tree before creating/clobbering output
    plan = list(_iter_dir_dfs(src_dir, exclude=norm_excl))

    with open(out_path, "wb") as out:
        if stub_bytes is not None:
            out.write(stub_bytes)
        archive_offset = out.tell()
        out.write(b"\x00" * PACK_HEADER_SIZE)

        stored_size = 0
        payload_crc = 0
        entry_count = 0

        for entry_type, rel_path, full_path in plan:
            raw_path = rel_path.encode("ascii")
            data_size = 0 if entry_type == PACK_ENTRY_TYPE_DIR else os.path.getsize(full_path)
            ehdr = encode_entry_header(entry_type, len(raw_path), 0, data_size)

            out.write(ehdr)
            out.write(raw_path)
            payload_crc = crc32_ieee(ehdr, payload_crc)
            payload_crc = crc32_ieee(raw_path, payload_crc)
            stored_size += len(ehdr) + len(raw_path)

            if entry_type == PACK_ENTRY_TYPE_FILE and data_size > 0:
                copied = 0
                with open(full_path, "rb") as inf:
                    while True:
                        chunk = inf.read(STREAM_CHUNK_SIZE)
                        if not chunk:
                            break
                        out.write(chunk)
                        payload_crc = crc32_ieee(chunk, payload_crc)
                        copied += len(chunk)
                if copied != data_size:
                    raise PackError(f"file size changed while packing: {full_path}")
                stored_size += copied

            entry_count += 1

        hdr_bytes = encode_header(
            flags=flags,
            stored_size=stored_size,
            uncomp_size=stored_size,
            payload_crc32=payload_crc,
            entry_count=entry_count,
        )
        out.seek(archive_offset)
        out.write(hdr_bytes)

    return PackHeader(
        version=PACK_FORMAT_VERSION,
        method=PACK_METHOD_STORED,
        flags=flags,
        stored_size=stored_size,
        uncomp_size=stored_size,
        payload_crc32=payload_crc,
        entry_count=entry_count,
    )


def extract_pack_entries(
    fp: BinaryIO,
    entries: Iterable[PackEntry],
    dest_dir: str,
) -> None:
    """Extract verified entries into `dest_dir` (creates `dest_dir` if parent exists)."""
    dest_abs = os.path.abspath(dest_dir)
    if os.path.exists(dest_abs):
        if not os.path.isdir(dest_abs):
            raise PackError(f"destination exists and is not a directory: {dest_dir}")
    else:
        parent = os.path.dirname(dest_abs)
        if not os.path.isdir(parent):
            raise PackError(f"destination parent directory does not exist: {parent}")
        os.mkdir(dest_abs)

    for entry in entries:
        target = os.path.join(dest_abs, *entry.rel_path.split("/"))
        parent = os.path.dirname(target)
        if not os.path.isdir(parent):
            raise PackError(f"missing parent directory during extraction: {parent}")

        if entry.is_dir:
            if os.path.exists(target):
                if not os.path.isdir(target):
                    raise PackError(f"cannot overwrite file with directory: {entry.rel_path}")
            else:
                os.mkdir(target)
        else:
            if os.path.isdir(target):
                raise PackError(f"cannot overwrite directory with file: {entry.rel_path}")
            fp.seek(entry.data_offset)
            remaining = entry.data_size
            with open(target, "wb") as out:
                while remaining > 0:
                    chunk = fp.read(min(STREAM_CHUNK_SIZE, remaining))
                    if not chunk:
                        raise PackError(f"unexpected EOF extracting '{entry.rel_path}'")
                    out.write(chunk)
                    remaining -= len(chunk)
