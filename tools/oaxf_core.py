#!/usr/bin/env python3
"""Shared OAXF v1 serial transfer protocol core (framing, CRC-16, send/receive).

Reference: docs/helpfiles/oaxf-protocol.txt

This module intentionally has no dependency on `pyserial`: any serial-like object
exposing `.read(n)`, `.write(b)`, `.flush()`, and a writable `.timeout` attribute
works (including `serial.Serial` and in-memory test mocks). Callers are responsible
for opening the port and deciding whether to reset serial buffers before starting
a transfer.
"""

from __future__ import annotations

import struct
import time
from dataclasses import dataclass
from typing import BinaryIO, Callable

OAXF_MAGIC = 0x4658414F  # "OAXF" (little-endian)
OAXF_START_SIZE = 12
OAXF_DATA_HDR_SIZE = 4
OAXF_DATA_CRC_SIZE = 2
OAXF_MAX_CHUNK = 496
OAXF_MAX_RETRIES = 5
OAXF_MAX_SIZE = 0xFFFFFFFF

OAXF_CTRL_READY = 0x06
OAXF_CTRL_RETRY = 0x15
OAXF_CTRL_CANCEL = 0x18

OAXF_CRC16_POLY = 0x1021
OAXF_CRC16_INIT = 0xFFFF

CTRL_TIMEOUT_S = 5.0
BYTE_TIMEOUT_S = 2.0
DRAIN_IDLE_S = 0.05
POLL_SLICE_S = 0.25


class OaxfError(Exception):
    """Base exception for OAXF v1 transfer errors."""


class OaxfTimeoutError(OaxfError):
    """Timed out waiting for peer bytes or control response."""


class OaxfCancelledError(OaxfError):
    """Transfer was cancelled by either the local caller or the remote peer."""

    def __init__(self, message: str, *, by_peer: bool = False) -> None:
        super().__init__(message)
        self.by_peer = by_peer


class OaxfRetryLimitError(OaxfError):
    """Exceeded the maximum number of consecutive retries on a packet."""


class OaxfProtocolError(OaxfError):
    """Unexpected control byte or invalid protocol packet."""


@dataclass(frozen=True)
class OaxfTransferStats:
    """Summary metrics returned by completed OAXF transfers."""

    total_bytes: int
    elapsed_s: float
    retries: int
    packets: int


def _build_crc16_table() -> tuple[int, ...]:
    table: list[int] = []
    for i in range(256):
        crc = i << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ OAXF_CRC16_POLY) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
        table.append(crc)
    return tuple(table)


_CRC16_TABLE = _build_crc16_table()


def crc16_ccitt_false(
    data: bytes | bytearray | memoryview,
    crc: int = OAXF_CRC16_INIT,
) -> int:
    """Compute CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF, check=0x29B1)."""
    crc &= 0xFFFF
    table = _CRC16_TABLE
    for b in data:
        crc = ((crc << 8) & 0xFFFF) ^ table[((crc >> 8) ^ b) & 0xFF]
    return crc


def encode_start_packet(total_size: int, flags: int = 0) -> bytes:
    """Encode a 12-byte OAXF v1 Start Packet."""
    if not (0 <= total_size <= OAXF_MAX_SIZE):
        raise ValueError(f"total_size out of range for OAXF v1: {total_size}")
    if not (0 <= flags <= 0xFFFF):
        raise ValueError(f"flags out of uint16 range: {flags}")
    body = struct.pack("<IIH", OAXF_MAGIC, total_size, flags)
    crc = crc16_ccitt_false(body)
    return body + struct.pack("<H", crc)


def parse_start_packet(raw: bytes | bytearray | memoryview) -> int:
    """Validate a 12-byte OAXF v1 Start Packet and return `total_size`.

    Raises `OaxfProtocolError` if length, magic, flags, or CRC-16 is invalid.
    """
    if len(raw) != OAXF_START_SIZE:
        raise OaxfProtocolError(
            f"start bad length={len(raw)} (expected {OAXF_START_SIZE})"
        )
    magic, total_size, flags, pkt_crc = struct.unpack("<IIHH", raw)
    calc_crc = crc16_ccitt_false(raw[:10])
    if magic == OAXF_MAGIC and flags == 0 and pkt_crc == calc_crc:
        return total_size
    raise OaxfProtocolError(
        f"start bad magic=0x{magic:08X} flags=0x{flags:04X} "
        f"crc=0x{pkt_crc:04X}/0x{calc_crc:04X}"
    )


def try_parse_start_packet(raw: bytes | bytearray | memoryview) -> int | None:
    """Return `total_size` if `raw` is a valid 12-byte Start Packet, else None."""
    if len(raw) != OAXF_START_SIZE:
        return None
    magic, total_size, flags, pkt_crc = struct.unpack("<IIHH", raw)
    if magic != OAXF_MAGIC or flags != 0:
        return None
    if pkt_crc != crc16_ccitt_false(raw[:10]):
        return None
    return total_size


def encode_data_packet(seq: int, payload: bytes | bytearray | memoryview) -> bytes:
    """Encode an OAXF v1 Data Packet (4-byte header + payload + 2-byte CRC-16)."""
    pkt_len = len(payload)
    if not (1 <= pkt_len <= OAXF_MAX_CHUNK):
        raise ValueError(f"data payload length must be in 1..{OAXF_MAX_CHUNK}, got {pkt_len}")
    hdr = struct.pack("<HH", seq & 0xFFFF, pkt_len)
    crc = crc16_ccitt_false(payload, crc16_ccitt_false(hdr))
    return hdr + bytes(payload) + struct.pack("<H", crc)


def _tx_ctrl(ser, ctrl: int) -> None:
    ser.write(bytes([ctrl]))
    ser.flush()


def send_cancel(ser) -> None:
    """Transmit a single `OAXF_CTRL_CANCEL` control byte."""
    _tx_ctrl(ser, OAXF_CTRL_CANCEL)


def _check_cancel(cancel_check: Callable[[], bool] | None) -> None:
    if cancel_check is not None and cancel_check():
        raise OaxfCancelledError("transfer cancelled locally.", by_peer=False)


def _drain_idle(
    ser,
    idle_s: float = DRAIN_IDLE_S,
    *,
    cancel_check: Callable[[], bool] | None = None,
) -> None:
    """Discard incoming bytes until the line has been quiet for `idle_s`."""
    ser.timeout = idle_s
    while True:
        _check_cancel(cancel_check)
        chunk = ser.read(64)
        if not chunk:
            return


def _read_ctrl_byte(
    ser,
    timeout_s: float,
    *,
    poll_slice_s: float = POLL_SLICE_S,
    cancel_check: Callable[[], bool] | None = None,
    clock: Callable[[], float] = time.monotonic,
) -> int:
    """Wait up to `timeout_s` seconds for a single receiver control byte."""
    deadline = clock() + timeout_s
    while True:
        _check_cancel(cancel_check)
        remaining = deadline - clock()
        if remaining <= 0:
            raise OaxfTimeoutError(
                f"timed out after {timeout_s:.1f} s waiting for receiver response."
            )
        ser.timeout = min(poll_slice_s, remaining)
        raw = ser.read(1)
        if raw:
            return raw[0]


def _read_exact(
    ser,
    count: int,
    byte_timeout_s: float = BYTE_TIMEOUT_S,
    *,
    poll_slice_s: float = POLL_SLICE_S,
    cancel_check: Callable[[], bool] | None = None,
    clock: Callable[[], float] = time.monotonic,
) -> tuple[bytes, bool]:
    """Read up to `count` bytes, applying `byte_timeout_s` per chunk arrival.

    Returns `(data, ok)` where `ok` is True iff `len(data) == count`.
    Raises `OaxfCancelledError(by_peer=False)` if `cancel_check` returns True.
    """
    out = bytearray()
    while len(out) < count:
        deadline = clock() + byte_timeout_s
        while True:
            _check_cancel(cancel_check)
            rem = deadline - clock()
            if rem <= 0:
                return bytes(out), False
            ser.timeout = min(poll_slice_s, rem)
            b = ser.read(count - len(out))
            if b:
                out.extend(b)
                break
    return bytes(out), True


def _wait_first_byte(
    ser,
    *,
    poll_slice_s: float = POLL_SLICE_S,
    cancel_check: Callable[[], bool] | None = None,
) -> bytes:
    """Block until byte 0 arrives, polling in short slices for responsiveness."""
    ser.timeout = poll_slice_s
    while True:
        _check_cancel(cancel_check)
        b = ser.read(1)
        if b:
            return b


def _send_with_retries(
    ser,
    packet: bytes,
    label: str,
    *,
    max_retries: int,
    ctrl_timeout_s: float,
    poll_slice_s: float,
    on_retry: Callable[[str, int, str], None] | None,
    cancel_check: Callable[[], bool] | None,
    clock: Callable[[], float],
) -> int:
    """Send `packet` and wait for READY, retrying on RETRY up to `max_retries`."""
    retries = 0
    while True:
        _check_cancel(cancel_check)
        ser.write(packet)
        ser.flush()

        ctrl = _read_ctrl_byte(
            ser,
            ctrl_timeout_s,
            poll_slice_s=poll_slice_s,
            cancel_check=cancel_check,
            clock=clock,
        )
        if ctrl == OAXF_CTRL_READY:
            return retries
        if ctrl == OAXF_CTRL_CANCEL:
            raise OaxfCancelledError(
                f"receiver cancelled transfer during {label}.",
                by_peer=True,
            )
        if ctrl == OAXF_CTRL_RETRY:
            retries += 1
            if on_retry is not None:
                on_retry(label, retries, "RETRY")
            if retries > max_retries:
                raise OaxfRetryLimitError(
                    f"exceeded {max_retries} retries during {label}."
                )
            continue
        raise OaxfProtocolError(
            f"unexpected control byte 0x{ctrl:02X} during {label} "
            "(is serial debug logging enabled on Oasis32?)."
        )


def send_bytes(
    ser,
    data: bytes | bytearray | memoryview,
    *,
    chunk_size: int = OAXF_MAX_CHUNK,
    max_retries: int = OAXF_MAX_RETRIES,
    ctrl_timeout_s: float = CTRL_TIMEOUT_S,
    poll_slice_s: float = POLL_SLICE_S,
    on_progress: Callable[[int, int], None] | None = None,
    on_retry: Callable[[str, int, str], None] | None = None,
    cancel_check: Callable[[], bool] | None = None,
    clock: Callable[[], float] = time.monotonic,
) -> OaxfTransferStats:
    """Transmit `data` over an already-open serial handle using OAXF v1."""
    if not (1 <= chunk_size <= OAXF_MAX_CHUNK):
        raise ValueError(f"chunk_size must be in 1..{OAXF_MAX_CHUNK}, got {chunk_size}")
    view = memoryview(data)
    total = len(view)
    if total > OAXF_MAX_SIZE:
        raise ValueError(f"payload too large for OAXF v1 ({total} bytes)")

    start_time = clock()
    total_retries = 0
    packets = 0

    # 1. Start Packet (12 B)
    start_pkt = encode_start_packet(total, flags=0)
    total_retries += _send_with_retries(
        ser,
        start_pkt,
        "Start Packet",
        max_retries=max_retries,
        ctrl_timeout_s=ctrl_timeout_s,
        poll_slice_s=poll_slice_s,
        on_retry=on_retry,
        cancel_check=cancel_check,
        clock=clock,
    )

    if total == 0 and on_progress is not None:
        on_progress(0, 0)

    # 2. Data Packets
    seq = 0
    offset = 0
    while offset < total:
        chunk = view[offset : offset + chunk_size]
        pkt = encode_data_packet(seq, chunk)
        total_retries += _send_with_retries(
            ser,
            pkt,
            f"chunk seq={seq}",
            max_retries=max_retries,
            ctrl_timeout_s=ctrl_timeout_s,
            poll_slice_s=poll_slice_s,
            on_retry=on_retry,
            cancel_check=cancel_check,
            clock=clock,
        )
        offset += len(chunk)
        packets += 1
        seq = (seq + 1) & 0xFFFF
        if on_progress is not None:
            on_progress(offset, total)

    elapsed = clock() - start_time
    return OaxfTransferStats(
        total_bytes=total,
        elapsed_s=elapsed,
        retries=total_retries,
        packets=packets,
    )


def recv_start_packet(
    ser,
    *,
    max_retries: int = OAXF_MAX_RETRIES,
    byte_timeout_s: float = BYTE_TIMEOUT_S,
    drain_idle_s: float = DRAIN_IDLE_S,
    poll_slice_s: float = POLL_SLICE_S,
    on_retry: Callable[[str, int, str], None] | None = None,
    cancel_check: Callable[[], bool] | None = None,
    clock: Callable[[], float] = time.monotonic,
) -> tuple[int, int]:
    """Wait for a valid 12-byte Start Packet without sending `OAXF_CTRL_READY`.

    Returns `(total_size, retries_used)`. Callers should validate `total_size`
    and either call `send_cancel(ser)` to reject or `recv_payload(...)` to
    acknowledge with `OAXF_CTRL_READY` and stream the Data Packets.
    """
    retries = 0
    while True:
        if retries == 0:
            b0 = _wait_first_byte(
                ser,
                poll_slice_s=poll_slice_s,
                cancel_check=cancel_check,
            )
        else:
            try:
                b0, ok0 = _read_exact(
                    ser,
                    1,
                    byte_timeout_s,
                    poll_slice_s=poll_slice_s,
                    cancel_check=cancel_check,
                    clock=clock,
                )
            except OaxfCancelledError:
                send_cancel(ser)
                raise
            if not ok0:
                send_cancel(ser)
                raise OaxfTimeoutError("timed out waiting for Start Packet retry.")

        try:
            rest, ok_rest = _read_exact(
                ser,
                OAXF_START_SIZE - 1,
                byte_timeout_s,
                poll_slice_s=poll_slice_s,
                cancel_check=cancel_check,
                clock=clock,
            )
        except OaxfCancelledError:
            send_cancel(ser)
            raise

        if not ok_rest:
            reason = f"start timeout (got {len(rest)}/{OAXF_START_SIZE - 1} B)"
        else:
            try:
                total_size = parse_start_packet(b0 + rest)
                return total_size, retries
            except OaxfProtocolError as exc:
                reason = str(exc)

        retries += 1
        if on_retry is not None:
            on_retry("Start Packet", retries, reason)
        if retries > max_retries:
            send_cancel(ser)
            raise OaxfRetryLimitError(
                f"exceeded {max_retries} retries on Start Packet."
            )
        try:
            _drain_idle(ser, drain_idle_s, cancel_check=cancel_check)
        except OaxfCancelledError:
            send_cancel(ser)
            raise
        _tx_ctrl(ser, OAXF_CTRL_RETRY)


def recv_payload(
    ser,
    total_size: int,
    sink: BinaryIO,
    *,
    max_retries: int = OAXF_MAX_RETRIES,
    byte_timeout_s: float = BYTE_TIMEOUT_S,
    drain_idle_s: float = DRAIN_IDLE_S,
    poll_slice_s: float = POLL_SLICE_S,
    on_progress: Callable[[int, int], None] | None = None,
    on_retry: Callable[[str, int, str], None] | None = None,
    cancel_check: Callable[[], bool] | None = None,
    clock: Callable[[], float] = time.monotonic,
    prior_retries: int = 0,
) -> OaxfTransferStats:
    """Acknowledge a validated Start Packet with `READY` and receive `total_size` bytes.

    Streams validated payload chunks into `sink.write(chunk)`. If `cancel_check`
    triggers or `sink.write` raises `OSError`, transmits `OAXF_CTRL_CANCEL`
    before propagating the exception.
    """
    if not (0 <= total_size <= OAXF_MAX_SIZE):
        raise ValueError(f"total_size out of range for OAXF v1: {total_size}")

    try:
        _check_cancel(cancel_check)
    except OaxfCancelledError:
        send_cancel(ser)
        raise

    start_time = clock()
    total_retries = prior_retries
    packets = 0

    # Acknowledge Start Packet (also finishes 0-byte transfers)
    _tx_ctrl(ser, OAXF_CTRL_READY)

    if total_size == 0 and on_progress is not None:
        on_progress(0, 0)

    expected_seq = 0
    remaining = total_size
    while remaining > 0:
        pkt_retries = 0
        while True:
            try:
                hdr, ok_hdr = _read_exact(
                    ser,
                    OAXF_DATA_HDR_SIZE,
                    byte_timeout_s,
                    poll_slice_s=poll_slice_s,
                    cancel_check=cancel_check,
                    clock=clock,
                )
            except OaxfCancelledError:
                send_cancel(ser)
                raise

            if not ok_hdr:
                reason = f"header timeout (got {len(hdr)}/{OAXF_DATA_HDR_SIZE} B)"
            else:
                pkt_seq, pkt_len = struct.unpack("<HH", hdr)
                if not (1 <= pkt_len <= OAXF_MAX_CHUNK) or pkt_len > remaining:
                    reason = f"bad len={pkt_len} (rem={remaining})"
                else:
                    try:
                        body_and_crc, ok_body = _read_exact(
                            ser,
                            pkt_len + OAXF_DATA_CRC_SIZE,
                            byte_timeout_s,
                            poll_slice_s=poll_slice_s,
                            cancel_check=cancel_check,
                            clock=clock,
                        )
                    except OaxfCancelledError:
                        send_cancel(ser)
                        raise

                    if not ok_body:
                        reason = (
                            f"body timeout (got {len(body_and_crc)}/"
                            f"{pkt_len + OAXF_DATA_CRC_SIZE} B)"
                        )
                    else:
                        payload = body_and_crc[:pkt_len]
                        (pkt_crc,) = struct.unpack("<H", body_and_crc[pkt_len:])
                        calc_crc = crc16_ccitt_false(
                            payload, crc16_ccitt_false(hdr)
                        )
                        if pkt_seq == expected_seq and pkt_crc == calc_crc:
                            break
                        if pkt_seq != expected_seq:
                            reason = f"seq mismatch (got {pkt_seq})"
                        else:
                            reason = (
                                f"crc mismatch (got 0x{pkt_crc:04X}, "
                                f"calc 0x{calc_crc:04X})"
                            )

            pkt_retries += 1
            total_retries += 1
            if on_retry is not None:
                on_retry(f"chunk seq={expected_seq}", pkt_retries, reason)
            if pkt_retries > max_retries:
                send_cancel(ser)
                raise OaxfRetryLimitError(
                    f"exceeded {max_retries} retries on chunk seq={expected_seq}."
                )
            try:
                _drain_idle(ser, drain_idle_s, cancel_check=cancel_check)
            except OaxfCancelledError:
                send_cancel(ser)
                raise
            _tx_ctrl(ser, OAXF_CTRL_RETRY)

        try:
            sink.write(payload)
        except OSError:
            send_cancel(ser)
            raise

        remaining -= pkt_len
        packets += 1
        expected_seq = (expected_seq + 1) & 0xFFFF
        _tx_ctrl(ser, OAXF_CTRL_READY)
        if on_progress is not None:
            on_progress(total_size - remaining, total_size)

    elapsed = clock() - start_time
    return OaxfTransferStats(
        total_bytes=total_size,
        elapsed_s=elapsed,
        retries=total_retries,
        packets=packets,
    )
