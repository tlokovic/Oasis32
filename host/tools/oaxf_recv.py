#!/usr/bin/env python3
"""Receive a file from Oasis32 over serial using the OAXF v1 serial transfer protocol.

Reference: docs/helpfiles/oaxf-protocol.txt

Usage:
    python oaxf_recv.py <output_file> [--port COM3] [--baud N] [--max-size N]
"""

import argparse
import sys

from oaxf_core import (
    BYTE_TIMEOUT_S,
    DRAIN_IDLE_S,
    OaxfError,
    recv_payload,
    recv_start_packet,
    send_cancel,
)
from oaxf_detect import DEFAULT_BAUD, import_pyserial, open_oasis32_serial, resolve_baud


def _log_retry(label: str, attempt: int, reason: str) -> None:
    print(
        f"warning: OAXF retry #{attempt} on {label} ({reason})",
        file=sys.stderr,
    )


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

            total_size, start_retries = recv_start_packet(
                ser,
                on_retry=_log_retry,
            )

            if max_size is not None and total_size > max_size:
                send_cancel(ser)
                sys.exit(
                    f"error: incoming file ({total_size} bytes) exceeds --max-size ({max_size})."
                )

            print(f"Receiving {total_size} bytes...")

            try:
                out_f = open(out_path, "wb")
            except OSError as exc:
                send_cancel(ser)
                sys.exit(f"error: could not open output file {out_path}: {exc}")

            with out_f:
                try:
                    stats = recv_payload(
                        ser,
                        total_size,
                        out_f,
                        on_retry=_log_retry,
                        prior_retries=start_retries,
                    )
                except OSError as exc:
                    sys.exit(f"error: failed writing {out_path}: {exc}")
    except KeyboardInterrupt:
        try:
            send_cancel(ser)
        except Exception:
            pass
        sys.exit("\naborted by user.")
    except OaxfError as exc:
        sys.exit(f"error: {exc}")
    except serial.SerialException as exc:
        sys.exit(f"error: serial transfer failed: {exc}")

    rate = (stats.total_bytes / stats.elapsed_s) if stats.elapsed_s > 0 else 0.0
    print(
        f"Received {stats.total_bytes} bytes into {out_path} in {stats.elapsed_s:.2f} s "
        f"({rate:.0f} B/s, {stats.retries} retries)."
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
