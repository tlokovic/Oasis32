#!/usr/bin/env python3
"""Headless Oasis32 DOS-CLI `.oex` runner over `rv32_sim.py` + in-memory OAFS disk.

Strictly a minimal headless DOS-CLI syscall shim (NOT a hardware emulator):
  - Loads real `"OAEX"` executables into the 392 KB TPA (`0x2001_0000..0x2007_2000`)
    with CRC-32 validation and `argc`/`argv` packed below `0x2007_2000`.
  - Intercepts only the headless DOS-CLI `ecall`s:
      * `dos::SYS_YIELD` (`0x0100`), `dos::SYS_VERSION` (`0x0101`)
      * `dos::CONSOLE_PUTS` (`0x0110`)
      * `dos::GET_CWD` (`0x0130`), `dos::SET_CWD` (`0x0131`)
      * `bios::DISK_STATUS` (`0x40`), `DISK_INIT` (`0x41`),
        `DISK_READ` (`0x42`), `DISK_WRITE` (`0x43`), `DISK_CAPACITY` (`0x44`)
    All other syscalls and all MMIO accesses still trap immediately.
  - Backs disk I/O with a sparse in-memory sector array (`VirtualOafsDisk`)
    so the `.oex` binary executes its own linked `lib/oafs` RV32 code.
  - Supports DOS's `/tmp/cmdqueue` continuation loop so two-stage `mwc.oex` ->
    `mwa.oex` runs end-to-end on host in fresh 392 KB TPA frames.
"""

from __future__ import annotations

import shlex
import struct
import sys
import time
import zlib
from dataclasses import dataclass
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
_MIDWAY_PY = str(REPO_ROOT / "host" / "midway" / "python")
_OASIS_CLI = str(REPO_ROOT / "host" / "tools" / "oasis_cli")
for _p in (_MIDWAY_PY, _OASIS_CLI):
    if _p not in sys.path:
        sys.path.insert(0, _p)

from mkdos import (  # noqa: E402
    OAFS_BLOCK_DATA_SIZE,
    OAFS_BLOCK_HDR_SIZE,
    OAFS_ENTRY_SIZE,
    OAFS_FLAG_DIR,
    OAFS_FLAG_USED,
    OAFS_LABEL_MAX_LEN,
    OAFS_MAGIC,
    OAFS_VERSION,
    SECTOR_SIZE,
    DirNode,
    assign_lbas,
    emit_node_sectors,
    split_abs_path,
)
from rv32_sim import SimTrap, run_rv32  # noqa: E402

# Oasis32 TPA & OAEX constants
DOS_TPA_BASE = 0x2001_0000
DOS_TPA_SIZE = 392 * 1024
DOS_TPA_END = DOS_TPA_BASE + DOS_TPA_SIZE
OAEX_HEADER_SIZE = 32
OAEX_MAGIC = b"OAEX"

# Fixed OAFS volume layout on Oasis32 SD cards
INSTALL_FS_SUPER_LBA = 128
USER_FS_SUPER_LBA = 65536
DEFAULT_USER_SECTORS = 8192  # 4 MiB sparse virtual user volume

# BIOS storage syscalls
BIOS_DISK_STATUS = 0x40
BIOS_DISK_INIT = 0x41
BIOS_DISK_READ = 0x42
BIOS_DISK_WRITE = 0x43
BIOS_DISK_CAPACITY = 0x44
DISK_STATUS_PRESENT_READY = 0x03

# BIOS standardized error codes
ERR_OK = 0
ERR_INVALID_ARG = -2
ERR_IO = -5

# DOS syscalls
DOS_SYS_YIELD = 0x0100
DOS_SYS_VERSION = 0x0101
DOS_CONSOLE_PUTS = 0x0110
DOS_CONSOLE_CLEAR = 0x0112
DOS_UI_SET_BUSY_PROMPT = 0x0113
DOS_RESPONSE_SET_ENABLED = 0x0120
DOS_RESPONSE_READ = 0x0121
DOS_GET_CWD = 0x0130
DOS_SET_CWD = 0x0131

DEFAULT_MAX_STEPS = 50_000_000


def _build_rw_superblock(
    sector_count: int,
    root_dir_lba: int,
    first_unchained_lba: int,
    label: str,
    write_seq: int = 1,
) -> bytes:
    lbl_bytes = label.encode("ascii")
    if len(lbl_bytes) > OAFS_LABEL_MAX_LEN:
        raise ValueError(f"volume label too long: {label!r}")
    hdr = struct.pack(
        "<IIIIIII",
        OAFS_MAGIC,
        OAFS_VERSION,
        0,  # writable (OAFS_SUPER_FLAG_READONLY = 0)
        sector_count,
        root_dir_lba,
        0,  # free_list_lba
        first_unchained_lba,
    )
    sb = (
        hdr
        + lbl_bytes
        + bytes(32 - len(lbl_bytes))
        + struct.pack("<I", write_seq)
        + bytes(448)
    )
    assert len(sb) == SECTOR_SIZE
    return sb


class VirtualOafsDisk:
    """Sparse in-memory 512-byte sector disk holding Oasis32 OAFS volumes."""

    def __init__(self, user_sectors: int = DEFAULT_USER_SECTORS) -> None:
        self.user_super_lba = USER_FS_SUPER_LBA
        self.user_sectors = user_sectors
        self.total_sectors = self.user_super_lba + self.user_sectors
        self.sectors: dict[int, bytearray] = {}

    def read_sector(self, lba: int) -> bytes:
        if lba < 0 or lba >= self.total_sectors:
            raise IndexError(f"LBA out of range: {lba}")
        sec = self.sectors.get(lba)
        return bytes(sec) if sec is not None else bytes(SECTOR_SIZE)

    def write_sector(self, lba: int, data: bytes | bytearray | memoryview) -> None:
        if lba < 0 or lba >= self.total_sectors:
            raise IndexError(f"LBA out of range: {lba}")
        if len(data) != SECTOR_SIZE:
            raise ValueError(f"sector must be {SECTOR_SIZE} bytes, got {len(data)}")
        self.sectors[lba] = bytearray(data)

    def load_install_bundle(self, dos_obt_path: Path) -> None:
        """Load LBA 0..N from a built `dos.obt` bundle (kernel + LBA 128 OAFS)."""
        raw = dos_obt_path.read_bytes()
        n_secs = (len(raw) + SECTOR_SIZE - 1) // SECTOR_SIZE
        for lba in range(n_secs):
            chunk = raw[lba * SECTOR_SIZE : (lba + 1) * SECTOR_SIZE]
            if len(chunk) < SECTOR_SIZE:
                chunk = chunk + bytes(SECTOR_SIZE - len(chunk))
            self.sectors[lba] = bytearray(chunk)

    def format_user_volume(
        self,
        *,
        files: dict[str, bytes] | None = None,
        dirs: list[str] | None = None,
        label: str = "SIM_USER",
    ) -> None:
        """Format a writable OAFS v1 volume at `USER_FS_SUPER_LBA` (65536)."""
        # Clear any existing user-volume sectors
        for lba in [k for k in self.sectors if k >= self.user_super_lba]:
            del self.sectors[lba]

        tree = DirNode("")
        for d in dirs or []:
            tree.ensure_dir(split_abs_path(d))
        for path, data in sorted((files or {}).items()):
            tree.add_file(split_abs_path(path), data)

        data_lba = self.user_super_lba + 1
        first_unchained = assign_lbas(tree, data_lba)
        if first_unchained > self.total_sectors:
            raise ValueError("initial files exceed virtual user volume capacity")

        sb = _build_rw_superblock(
            self.user_sectors, data_lba, first_unchained, label, write_seq=1
        )
        self.sectors[self.user_super_lba] = bytearray(sb)

        data_sectors: list[bytes] = []
        emit_node_sectors(tree, data_sectors, write_seq=1)
        for i, sec in enumerate(data_sectors):
            self.sectors[data_lba + i] = bytearray(sec)

    # --- Read-only OAFS v1 inspection helpers (for host assertions & cmdqueue) ---

    def _read_chain(self, head_lba: int) -> bytes:
        out = bytearray()
        cur = head_lba
        seen: set[int] = set()
        while cur != 0:
            if cur in seen:
                raise ValueError(f"OAFS chain cycle at LBA {cur}")
            seen.add(cur)
            sec = self.read_sector(cur)
            _prev, nxt, _off, dlen, _wseq = struct.unpack_from("<IIIII", sec, 0)
            if dlen > OAFS_BLOCK_DATA_SIZE:
                raise ValueError(f"corrupt OAFS block data_len={dlen} at LBA {cur}")
            out.extend(sec[OAFS_BLOCK_HDR_SIZE : OAFS_BLOCK_HDR_SIZE + dlen])
            cur = nxt
        return bytes(out)

    def _parse_dir(self, head_lba: int) -> list[tuple[str, bool, int]]:
        raw = self._read_chain(head_lba)
        entries: list[tuple[str, bool, int]] = []
        for off in range(0, len(raw) - (len(raw) % OAFS_ENTRY_SIZE), OAFS_ENTRY_SIZE):
            flags, child_lba, _sz, _res = struct.unpack_from("<IIII", raw, off)
            if not (flags & OAFS_FLAG_USED):
                continue
            name_raw = raw[off + 16 : off + 64]
            nul = name_raw.find(b"\x00")
            name = (name_raw[:nul] if nul != -1 else name_raw).decode("ascii")
            entries.append((name, bool(flags & OAFS_FLAG_DIR), child_lba))
        return entries

    def _resolve_in_volume(
        self, super_lba: int, parts: list[str]
    ) -> tuple[bool, int] | None:
        sb = self.read_sector(super_lba)
        magic, ver, _flags, _cnt, root_lba = struct.unpack_from("<IIIII", sb, 0)
        if magic != OAFS_MAGIC or ver != OAFS_VERSION:
            return None
        cur_is_dir = True
        cur_lba = root_lba
        for seg in parts:
            if not cur_is_dir:
                return None
            found = None
            for name, is_dir, clba in self._parse_dir(cur_lba):
                if name == seg:
                    found = (is_dir, clba)
                    break
            if found is None:
                return None
            cur_is_dir, cur_lba = found
        return cur_is_dir, cur_lba

    def _resolve_path(self, abs_path: str) -> tuple[bool, int] | None:
        parts = split_abs_path(abs_path)
        res = self._resolve_in_volume(self.user_super_lba, parts)
        if res is not None:
            return res
        # Fall back to LBA 128 install volume if mounted (e.g. /dos/bin/*)
        return self._resolve_in_volume(INSTALL_FS_SUPER_LBA, parts)

    def read_file(self, abs_path: str) -> bytes | None:
        res = self._resolve_path(abs_path)
        if res is None or res[0]:
            return None
        return self._read_chain(res[1])

    def get_write_seq(self, abs_path: str) -> int | None:
        """Return the head-block `write_seq` for `abs_path`, or None if absent."""
        res = self._resolve_path(abs_path)
        if res is None:
            return None
        sec = self.read_sector(res[1])
        return struct.unpack_from("<I", sec, 16)[0]

    def get_super_write_seq(self, super_lba: int | None = None) -> int | None:
        """Return the superblock `write_seq` ceiling, or None if not OAFS."""
        lba = self.user_super_lba if super_lba is None else super_lba
        sb = self.read_sector(lba)
        magic, ver = struct.unpack_from("<II", sb, 0)
        if magic != OAFS_MAGIC or ver != OAFS_VERSION:
            return None
        return struct.unpack_from("<I", sb, 0x3C)[0]

    def list_dir(self, abs_path: str) -> list[tuple[str, bool]] | None:
        res = self._resolve_path(abs_path)
        if res is None or not res[0]:
            return None
        return [(name, is_dir) for name, is_dir, _ in self._parse_dir(res[1])]

    def snapshot_user_volume(self) -> tuple[dict[str, bytes], list[str]]:
        """Read back all files and directories currently on the user volume."""
        sb = self.read_sector(self.user_super_lba)
        magic, ver, _flags, _cnt, root_lba = struct.unpack_from("<IIIII", sb, 0)
        if magic != OAFS_MAGIC or ver != OAFS_VERSION:
            return {}, []
        files: dict[str, bytes] = {}
        dirs: list[str] = []

        def _walk(dir_lba: int, prefix: str) -> None:
            for name, is_dir, child_lba in self._parse_dir(dir_lba):
                path = f"{prefix}/{name}"
                if is_dir:
                    dirs.append(path)
                    _walk(child_lba, path)
                else:
                    files[path] = self._read_chain(child_lba)

        _walk(root_lba, "")
        return files, dirs

    def clear_file_contents(self, abs_path: str) -> None:
        """Truncate an existing user-volume file to 0 bytes (used for `/tmp/cmdqueue`)."""
        parts = split_abs_path(abs_path)
        res = self._resolve_in_volume(self.user_super_lba, parts)
        if res is None or res[0]:
            return
        head_lba = res[1]
        # Zero out data_len and next_lba on head block (sufficient for /tmp/cmdqueue pop)
        sec = bytearray(self.read_sector(head_lba))
        struct.pack_into("<IIII", sec, 0, head_lba, 0, 0, 0)
        self.write_sector(head_lba, sec)


@dataclass(frozen=True)
class DosRunResult:
    exit_code: int
    stdout: str
    steps: int


def _pack_argv(
    mem: bytearray,
    load_addr: int,
    stack_top: int,
    argv: list[str],
) -> tuple[int, int, int]:
    """Pack NUL-terminated argv strings + argv[0..argc] pointers below `stack_top`."""
    cursor = stack_top
    str_addrs: list[int] = []
    for arg in reversed(argv):
        raw = arg.encode("cp437") + b"\x00"
        cursor -= len(raw)
        if cursor < load_addr:
            raise SimTrap("argv strings overflow TPA")
        mem[cursor - load_addr : cursor - load_addr + len(raw)] = raw
        str_addrs.append(cursor)
    str_addrs.reverse()

    # Align pointer table down to 4 bytes, reserve (argc + 1) * 4 bytes
    table_bytes = (len(argv) + 1) * 4
    argv_ptr = (cursor - table_bytes) & ~0x3
    if argv_ptr < load_addr:
        raise SimTrap("argv table overflows TPA")
    for i, addr in enumerate(str_addrs):
        struct.pack_into("<I", mem, argv_ptr - load_addr + i * 4, addr)
    struct.pack_into("<I", mem, argv_ptr - load_addr + len(str_addrs) * 4, 0)

    initial_sp = argv_ptr & ~0xF
    return initial_sp, len(argv), argv_ptr


class DosSim:
    """Headless Oasis32 DOS-CLI execution environment backed by `VirtualOafsDisk`."""

    def __init__(
        self,
        disk: VirtualOafsDisk | None = None,
        *,
        cwd: str = "/",
        host_bins: dict[str, Path] | None = None,
        responses: list[str] | None = None,
        on_response: object = None,
    ) -> None:
        self.disk = disk if disk is not None else VirtualOafsDisk()
        self.cwd = cwd
        self.host_bins: dict[str, Path] = dict(host_bins or {})
        self.disk_status: int = DISK_STATUS_PRESENT_READY
        self._responses: list[str] = list(responses or [])
        self._on_response = on_response
        self._response_prompt: str = ""

    def run_oex(
        self,
        oex: Path | bytes,
        argv: list[str],
        *,
        max_steps: int = DEFAULT_MAX_STEPS,
    ) -> DosRunResult:
        """Load and execute a single `.oex` binary in a fresh 392 KB TPA."""
        data = oex.read_bytes() if isinstance(oex, Path) else oex
        if len(data) <= OAEX_HEADER_SIZE:
            raise ValueError(f"invalid .oex (too small: {len(data)} B)")
        magic, load_addr, entry_addr, payload_size, expected_crc = struct.unpack_from(
            "<4sIIII", data, 0
        )
        if magic != OAEX_MAGIC:
            raise ValueError(f"invalid .oex magic: {magic!r}")
        if payload_size == 0 or OAEX_HEADER_SIZE + payload_size > len(data):
            raise ValueError("invalid .oex payload size")
        if load_addr < DOS_TPA_BASE or load_addr + payload_size > DOS_TPA_END:
            raise ValueError(f".oex load range outside TPA: 0x{load_addr:08X}")
        payload = data[OAEX_HEADER_SIZE : OAEX_HEADER_SIZE + payload_size]
        if (zlib.crc32(payload) & 0xFFFFFFFF) != expected_crc:
            raise ValueError("invalid .oex CRC-32")

        stdout_chunks: list[str] = []

        def _read_cstr(mem: bytearray, base: int, addr: int) -> str:
            if addr < base or addr >= base + len(mem):
                raise SimTrap(f"OOB cstr pointer 0x{addr:08X}")
            off = addr - base
            end = mem.find(b"\x00", off)
            if end == -1:
                raise SimTrap(f"unterminated cstr at 0x{addr:08X}")
            return bytes(mem[off:end]).decode("cp437", errors="replace")

        def _handle_ecall(regs: list[int], mem: bytearray, base: int) -> bool:
            svc = regs[17]
            if svc == 0x12:  # BIOS SERIAL_WRITE (mirrored by test_sink_dos)
                regs[10] = ERR_OK
                return True
            if svc == 0x50:  # BIOS TIME_US -> (a0=us_lo, a1=us_hi)
                us = time.monotonic_ns() // 1000
                regs[10] = us & 0xFFFF_FFFF
                regs[11] = (us >> 32) & 0xFFFF_FFFF
                return True
            if svc == DOS_SYS_YIELD:
                regs[10] = ERR_OK
                return True
            if svc == DOS_SYS_VERSION:
                regs[10] = 0x0001_0000
                return True
            if svc == DOS_CONSOLE_PUTS:
                stdout_chunks.append(_read_cstr(mem, base, regs[10]))
                regs[10] = ERR_OK
                return True
            if svc == DOS_CONSOLE_CLEAR:
                regs[10] = ERR_OK
                return True
            if svc == DOS_UI_SET_BUSY_PROMPT:
                regs[10] = ERR_OK
                return True
            if svc == DOS_RESPONSE_SET_ENABLED:
                enabled = regs[10]
                prompt_ptr = regs[11]
                self._response_prompt = (
                    _read_cstr(mem, base, prompt_ptr)
                    if (enabled and prompt_ptr)
                    else ""
                )
                regs[10] = ERR_OK
                return True
            if svc == DOS_RESPONSE_READ:
                dst = regs[10]
                size = regs[11]
                if callable(self._on_response):
                    reply = self._on_response(self._response_prompt, self)
                elif self._responses:
                    reply = self._responses.pop(0)
                else:
                    regs[10] = ERR_IO & 0xFFFFFFFF
                    return True
                raw = str(reply).encode("cp437", errors="replace")
                if dst < base or dst + size > base + len(mem) or size < len(raw) + 1:
                    regs[10] = ERR_INVALID_ARG & 0xFFFFFFFF
                    return True
                off = dst - base
                mem[off : off + len(raw)] = raw
                mem[off + len(raw)] = 0
                regs[10] = len(raw)
                return True
            if svc == DOS_GET_CWD:
                dst = regs[10]
                size = regs[11]
                raw = self.cwd.encode("cp437")
                if dst < base or dst + size > base + len(mem) or size < len(raw) + 1:
                    regs[10] = ERR_INVALID_ARG & 0xFFFFFFFF
                    return True
                off = dst - base
                mem[off : off + len(raw)] = raw
                mem[off + len(raw)] = 0
                regs[10] = len(raw)
                return True
            if svc == DOS_SET_CWD:
                new_cwd = _read_cstr(mem, base, regs[10])
                if not new_cwd.startswith("/"):
                    regs[10] = ERR_INVALID_ARG & 0xFFFFFFFF
                    return True
                parts = [p for p in new_cwd.split("/") if p]
                self.cwd = "/" + "/".join(parts)
                regs[10] = ERR_OK
                return True
            if svc == BIOS_DISK_STATUS:
                regs[10] = self.disk_status
                return True
            if svc == BIOS_DISK_INIT:
                if (self.disk_status & 1) == 0:
                    regs[10] = ERR_IO & 0xFFFFFFFF
                    return True
                self.disk_status = DISK_STATUS_PRESENT_READY
                regs[10] = ERR_OK
                return True
            if svc == BIOS_DISK_CAPACITY:
                regs[10] = ERR_OK
                regs[11] = self.disk.total_sectors
                return True
            if svc == BIOS_DISK_READ:
                lba = regs[10]
                dst = regs[11]
                if dst < base or dst + SECTOR_SIZE > base + len(mem):
                    regs[10] = ERR_INVALID_ARG & 0xFFFFFFFF
                    return True
                try:
                    sec = self.disk.read_sector(lba)
                except IndexError:
                    regs[10] = ERR_IO & 0xFFFFFFFF
                    return True
                off = dst - base
                mem[off : off + SECTOR_SIZE] = sec
                regs[10] = ERR_OK
                return True
            if svc == BIOS_DISK_WRITE:
                lba = regs[10]
                src = regs[11]
                if src < base or src + SECTOR_SIZE > base + len(mem):
                    regs[10] = ERR_INVALID_ARG & 0xFFFFFFFF
                    return True
                off = src - base
                try:
                    self.disk.write_sector(lba, mem[off : off + SECTOR_SIZE])
                except IndexError:
                    regs[10] = ERR_IO & 0xFFFFFFFF
                    return True
                regs[10] = ERR_OK
                return True
            return False

        def _setup(mem: bytearray, load_base: int, stack_top: int) -> tuple[int, int, int]:
            return _pack_argv(mem, load_base, stack_top, argv)

        image = bytes(load_addr - DOS_TPA_BASE) + payload
        res = run_rv32(
            image,
            DOS_TPA_BASE,
            entry_addr=entry_addr,
            ram_size=DOS_TPA_SIZE,
            max_steps=max_steps,
            ecall_handler=_handle_ecall,
            use_out_buf=False,
            mem_setup=_setup,
        )
        return DosRunResult(
            exit_code=res.ret_i32,
            stdout="".join(stdout_chunks),
            steps=res.steps,
        )

    def _resolve_oex(self, cmd: str) -> tuple[str, bytes] | None:
        """Resolve a DOS command name or path to `(canonical_argv0, oex_bytes)`."""
        candidates: list[str] = []
        if "/" in cmd:
            norm = cmd if cmd.startswith("/") else (self.cwd.rstrip("/") + "/" + cmd)
            candidates.append(norm)
            if not norm.endswith(".oex"):
                candidates.append(norm + ".oex")
        else:
            candidates.extend([
                f"/bin/{cmd}.oex",
                f"/bin/{cmd}",
                f"/dos/bin/{cmd}.oex",
                f"/dos/bin/{cmd}",
            ])
        for cand in candidates:
            raw = self.disk.read_file(cand)
            if raw is not None:
                return cand, raw
        if cmd in self.host_bins:
            p = self.host_bins[cmd]
            return f"/dos/bin/{cmd}.oex", p.read_bytes()
        return None

    def _pop_cmdqueue(self) -> str | None:
        raw = self.disk.read_file("/tmp/cmdqueue")
        if not raw:
            return None
        lines = [ln.strip() for ln in raw.decode("cp437", errors="replace").splitlines()]
        lines = [ln for ln in lines if ln]
        if not lines:
            return None
        head = lines[0]
        tail = ("\n".join(lines[1:]) + "\n").encode("cp437") if len(lines) > 1 else b""
        # Rewrite /tmp/cmdqueue with tail (fits in head block for short queues)
        if not tail:
            self.disk.clear_file_contents("/tmp/cmdqueue")
        else:
            res = self.disk._resolve_in_volume(
                self.disk.user_super_lba, ["tmp", "cmdqueue"]
            )
            if res is not None and not res[0] and len(tail) <= OAFS_BLOCK_DATA_SIZE:
                hlba = res[1]
                old_seq = struct.unpack_from("<I", self.disk.read_sector(hlba), 16)[0]
                sec = bytearray(SECTOR_SIZE)
                struct.pack_into("<IIIII", sec, 0, hlba, 0, 0, len(tail), old_seq)
                sec[OAFS_BLOCK_HDR_SIZE : OAFS_BLOCK_HDR_SIZE + len(tail)] = tail
                self.disk.write_sector(hlba, sec)
        return head

    def run_command(
        self,
        cmd_line: str,
        *,
        max_steps: int = DEFAULT_MAX_STEPS,
        max_chain: int = 16,
    ) -> DosRunResult:
        """Run a command line and drain any `/tmp/cmdqueue` continuations on exit 0."""
        total_out: list[str] = []
        total_steps = 0
        cur_line: str | None = cmd_line
        runs = 0

        while cur_line is not None:
            runs += 1
            if runs > max_chain:
                raise RuntimeError(f"/tmp/cmdqueue chain exceeded {max_chain} commands")
            tokens = shlex.split(cur_line, posix=True)
            if not tokens:
                cur_line = self._pop_cmdqueue()
                continue
            cmd = tokens[0]
            if cmd == "cd":
                target = tokens[1] if len(tokens) > 1 else "/"
                if not target.startswith("/"):
                    target = self.cwd.rstrip("/") + "/" + target
                parts = [p for p in target.split("/") if p]
                self.cwd = "/" + "/".join(parts)
                cur_line = self._pop_cmdqueue()
                continue

            resolved = self._resolve_oex(cmd)
            if resolved is None:
                raise FileNotFoundError(f"command not found on virtual disk: {cmd!r}")
            argv0, oex_bytes = resolved
            res = self.run_oex(oex_bytes, [argv0, *tokens[1:]], max_steps=max_steps)
            total_out.append(res.stdout)
            total_steps += res.steps
            if res.exit_code != 0:
                self.disk.clear_file_contents("/tmp/cmdqueue")
                return DosRunResult(
                    exit_code=res.exit_code,
                    stdout="".join(total_out),
                    steps=total_steps,
                )
            cur_line = self._pop_cmdqueue()

        return DosRunResult(exit_code=0, stdout="".join(total_out), steps=total_steps)
