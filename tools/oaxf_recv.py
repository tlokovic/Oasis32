#!/usr/bin/env python3
"""Receive a file from Oasis32 over serial using the OAXF v1 serial transfer protocol.

Reference: docs/helpfiles/oaxf-protocol.txt

Usage:
    python oaxf_recv.py <output_file> [--port COM3] [--baud N] [--max-size N]
"""

import argparse
import struct
import sys
import time

from oaxf_detect import DEFAULT_BAUD, import_pyserial, open_oasis32_serial, resolve_baud
from oaxf_send import (
    OAXF_CTRL_CANCEL,
    OAXF_CTRL_READY,
    OAXF_CTRL_RETRY,
    OAXF_MAGIC,
    OAXF_MAX_CHUNK,
    OAXF_MAX_RETRIES,
    crc16_ccitt_false,
)

BYTE_TIMEOUT_S = 2.0
DRAIN_IDLE_S = 0.05


def _tx_ctrl(ser, ctrl: int) -> None:
    ser.write(bytes([ctrl]))
    ser.flush()


def _drain_idle(ser, idle_s: float = DRAIN_IDLE_S) -> None:
    """Discard incoming bytes until the line has been quiet for `idle_s`."""
    ser.timeout = idle_s
    while True:
        chunk = ser.read(64)
        if not chunk:
            return


def _read_exact(ser, count: int, byte_timeout_s: float = BYTE_TIMEOUT_S) -> tuple[bytes, bool]:
    """Read up to `count` bytes, applying `byte_timeout_s` per byte.
    Returns (data, ok) where ok is True iff len(data) == count.
    """
    out = bytearray()
    while len(out) < count:
        deadline = time.monotonic() + byte_timeout_s
        while True:
            rem = deadline - time.monotonic()
            if rem <= 0:
                return bytes(out), False
            ser.timeout = min(0.25, rem)
            b = ser.read(count - len(out))
            if b:
                out.extend(b)
                break
    return bytes(out), True


def _wait_first_byte_indefinitely(ser) -> bytes:
    """Block until byte 0 arrives, polling in short slices so Ctrl+C works on Windows."""
    ser.timeout = 0.25
    while True:
        b = ser.read(1)
        if b:
            return b


def recv_file(
    out_path: str,
    port_arg: str | None = None,
    baud: int | None = DEFAULT_BAUD,
    max_size: int | None = None,
) -> None:
    baud = resolve_baud(baud)
    serial, _ = import_pyserial()
    try:
        ser, port_name = open_oasis32_serial(port_arg, baud=baud, timeout=0.25)
    except serial.SerialException as exc:
        sys.exit(f"error: could not open serial port: {exc}")

    print(
        f"Listening on {port_name} @ {baud} 8N1 for OAXF transfer -> {out_path} "
        "(Ctrl+C to abort)..."
    )

    try:
        with ser:
            ser.reset_input_buffer()
            ser.reset_output_buffer()

            # 1. Wait for Start Packet (12 B)
            retries = 0
            total_retries = 0
            total_size = 0
            while True:
                if retries == 0:
                    b0 = _wait_first_byte_indefinitely(ser)
                else:
                    b0, ok0 = _read_exact(ser, 1, BYTE_TIMEOUT_S)
                    if not ok0:
                        _tx_ctrl(ser, OAXF_CTRL_CANCEL)
                        sys.exit("error: timed out waiting for Start Packet retry.")

                rest, ok_rest = _read_exact(ser, 11, BYTE_TIMEOUT_S)
                if not ok_rest:
                    reason = f"start timeout (got {len(rest)}/11 B)"
                else:
                    pkt = b0 + rest
                    magic, total_size, flags, pkt_crc = struct.unpack("<IIHH", pkt)
                    calc_crc = crc16_ccitt_false(pkt[:10])
                    if magic == OAXF_MAGIC and flags == 0 and pkt_crc == calc_crc:
                        break
                    reason = (
                        f"start bad magic=0x{magic:08X} flags=0x{flags:04X} "
                        f"crc=0x{pkt_crc:04X}/0x{calc_crc:04X}"
                    )

                retries += 1
                total_retries += 1
                print(
                    f"warning: OAXF retry #{retries} on Start Packet ({reason})",
                    file=sys.stderr,
                )
                if retries > OAXF_MAX_RETRIES:
                    _tx_ctrl(ser, OAXF_CTRL_CANCEL)
                    sys.exit(
                        f"error: exceeded {OAXF_MAX_RETRIES} retries on Start Packet."
                    )
                _drain_idle(ser)
                _tx_ctrl(ser, OAXF_CTRL_RETRY)

            if max_size is not None and total_size > max_size:
                _tx_ctrl(ser, OAXF_CTRL_CANCEL)
                sys.exit(
                    f"error: incoming file ({total_size} bytes) exceeds --max-size ({max_size})."
                )

            start_time = time.monotonic()
            print(f"Receiving {total_size} bytes...")

            # 2. Open destination file and stream Data Packets
            try:
                out_f = open(out_path, "wb")
            except OSError as exc:
                _tx_ctrl(ser, OAXF_CTRL_CANCEL)
                sys.exit(f"error: could not open output file {out_path}: {exc}")

            with out_f:
                # Acknowledge Start Packet (also finishes 0-byte transfers)
                _tx_ctrl(ser, OAXF_CTRL_READY)

                expected_seq = 0
                remaining = total_size
                while remaining > 0:
                    pkt_retries = 0
                    while True:
                        hdr, ok_hdr = _read_exact(ser, 4, BYTE_TIMEOUT_S)
                        if not ok_hdr:
                            reason = f"header timeout (got {len(hdr)}/4 B)"
                        else:
                            pkt_seq, pkt_len = struct.unpack("<HH", hdr)
                            if not (1 <= pkt_len <= OAXF_MAX_CHUNK) or pkt_len > remaining:
                                reason = f"bad len={pkt_len} (rem={remaining})"
                            else:
                                body_and_crc, ok_body = _read_exact(
                                    ser, pkt_len + 2, BYTE_TIMEOUT_S
                                )
                                if not ok_body:
                                    reason = (
                                        f"body timeout (got {len(body_and_crc)}/{pkt_len + 2} B)"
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
                        print(
                            f"warning: OAXF retry #{pkt_retries} on chunk seq={expected_seq} ({reason})",
                            file=sys.stderr,
                        )
                        if pkt_retries > OAXF_MAX_RETRIES:
                            _tx_ctrl(ser, OAXF_CTRL_CANCEL)
                            sys.exit(
                                f"error: exceeded {OAXF_MAX_RETRIES} retries on chunk seq={expected_seq}."
                            )
                        _drain_idle(ser)
                        _tx_ctrl(ser, OAXF_CTRL_RETRY)

                    try:
                        out_f.write(payload)
                    except OSError as exc:
                        _tx_ctrl(ser, OAXF_CTRL_CANCEL)
                        sys.exit(f"error: failed writing {out_path}: {exc}")

                    remaining -= pkt_len
                    expected_seq = (expected_seq + 1) & 0xFFFF
                    _tx_ctrl(ser, OAXF_CTRL_READY)

            elapsed = time.monotonic() - start_time
    except KeyboardInterrupt:
        try:
            _tx_ctrl(ser, OAXF_CTRL_CANCEL)
        except Exception:
            pass
        sys.exit("\naborted by user.")
    except serial.SerialException as exc:
        sys.exit(f"error: serial transfer failed: {exc}")

    rate = (total_size / elapsed) if elapsed > 0 else 0.0
    print(
        f"Received {total_size} bytes into {out_path} in {elapsed:.2f} s "
        f"({rate:.0f} B/s, {total_retries} retries)."
    )


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Receive a file from Oasis32 using the OAXF v1 serial protocol."
    )
    parser.add_argument("output", help="Destination path for the received file")
    parser.add_argument(
        "--port",
        default=None,
        help="Serial port override (default: $OASIS32_PORT or auto-detect)",
    )
    parser.add_argument(
        "--baud",
        type=int,
        default=DEFAULT_BAUD,
        help=f"Baud rate (default: {DEFAULT_BAUD})",
    )
    parser.add_argument(
        "--max-size",
        type=int,
        default=None,
        help="Optional maximum accepted transfer size in bytes",
    )
    args = parser.parse_args()
    recv_file(args.output, args.port, args.baud, args.max_size)


if __name__ == "__main__":
    main()
