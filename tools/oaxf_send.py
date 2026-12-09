#!/usr/bin/env python3
"""Send a file to Oasis32 over serial using the OAXF v1 serial transfer protocol.

Reference: docs/helpfiles/oaxf-protocol.txt

Usage:
    python oaxf_send.py <file> [--port COM3] [--baud N] [--chunk-size 496]
"""

import argparse
import os
import sys

from oaxf_core import (
    CTRL_TIMEOUT_S,
    OAXF_CRC16_INIT,
    OAXF_CRC16_POLY,
    OAXF_CTRL_CANCEL,
    OAXF_CTRL_READY,
    OAXF_CTRL_RETRY,
    OAXF_MAGIC,
    OAXF_MAX_CHUNK,
    OAXF_MAX_RETRIES,
    OAXF_MAX_SIZE,
    OaxfError,
    crc16_ccitt_false,
    send_bytes,
)
from oaxf_detect import DEFAULT_BAUD, import_pyserial, open_oasis32_serial, resolve_baud


def _log_retry(label: str, attempt: int, _reason: str) -> None:
    print(f"warning: OAXF retry #{attempt} during {label}", file=sys.stderr)


def send_file(
    path: str,
    port_arg: str | None = None,
    baud: int | None = DEFAULT_BAUD,
    chunk_size: int = OAXF_MAX_CHUNK,
) -> None:
    baud = resolve_baud(baud)
    if not os.path.isfile(path):
        sys.exit(f"error: file not found: {path}")
    if not (1 <= chunk_size <= OAXF_MAX_CHUNK):
        sys.exit(f"error: --chunk-size must be in 1..{OAXF_MAX_CHUNK}")

    with open(path, "rb") as f:
        data = f.read()

    total = len(data)
    if total > OAXF_MAX_SIZE:
        sys.exit(f"error: file too large for OAXF v1 ({total} bytes)")

    serial, _ = import_pyserial()
    try:
        ser, port_name = open_oasis32_serial(port_arg, baud=baud, timeout=0.25)
    except serial.SerialException as exc:
        sys.exit(f"error: could not open serial port: {exc}")

    print(
        f"Sending {os.path.basename(path)} ({total} bytes, chunk={chunk_size} B) "
        f"to {port_name} @ {baud} 8N1 via OAXF..."
    )

    try:
        with ser:
            ser.reset_input_buffer()
            ser.reset_output_buffer()
            stats = send_bytes(
                ser,
                data,
                chunk_size=chunk_size,
                on_retry=_log_retry,
            )
    except KeyboardInterrupt:
        sys.exit("\naborted by user.")
    except OaxfError as exc:
        sys.exit(f"error: {exc}")
    except serial.SerialException as exc:
        sys.exit(f"error: serial transfer failed: {exc}")

    rate = (stats.total_bytes / stats.elapsed_s) if stats.elapsed_s > 0 else 0.0
    print(
        f"Sent {stats.total_bytes} bytes in {stats.elapsed_s:.2f} s "
        f"({rate:.0f} B/s, {stats.retries} retries)."
    )


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Send a file to Oasis32 using the OAXF v1 serial protocol."
    )
    parser.add_argument("file", help="Path to local file to transmit")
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
        "--chunk-size",
        type=int,
        default=OAXF_MAX_CHUNK,
        help=f"Data packet payload size in bytes, 1..{OAXF_MAX_CHUNK} (default: {OAXF_MAX_CHUNK})",
    )
    args = parser.parse_args()
    send_file(args.file, args.port, args.baud, args.chunk_size)


if __name__ == "__main__":
    main()
