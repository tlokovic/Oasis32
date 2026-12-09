#!/usr/bin/env python3
"""Send a file to Oasis32 over serial using the OAXF v1 serial transfer protocol.

If `oasis_term.py` is running locally, `oaxf_send.py` delegates the transfer
over its loopback TCP proxy (`127.0.0.1:15668`) without disrupting the open
serial console; otherwise it falls back transparently to opening the serial
port directly.

Reference: docs/helpfiles/oaxf-protocol.txt

Usage:
    python oaxf_send.py <file> [--port COM3] [--baud N] [--chunk-size 496]
                               [--proxy-port 15668] [--direct]
"""

import argparse
import json
import os
import socket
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
    OaxfTransferStats,
    crc16_ccitt_false,
    send_bytes,
)
from oaxf_detect import (
    DEFAULT_BAUD,
    DEFAULT_PROXY_HOST,
    DEFAULT_PROXY_PORT,
    import_pyserial,
    open_oasis32_serial,
    resolve_baud,
    resolve_proxy_port,
)

PROXY_CONNECT_TIMEOUT_S = 0.15


def _log_retry(label: str, attempt: int, _reason: str) -> None:
    print(f"warning: OAXF retry #{attempt} during {label}", file=sys.stderr)


def send_via_proxy(
    path: str,
    chunk_size: int = OAXF_MAX_CHUNK,
    *,
    host: str = DEFAULT_PROXY_HOST,
    port: int = DEFAULT_PROXY_PORT,
    connect_timeout_s: float = PROXY_CONNECT_TIMEOUT_S,
    on_start=None,
    on_retry=None,
) -> tuple[bool, OaxfTransferStats | None, str | None]:
    """Attempt to delegate an OAXF send to a running `oasis_term.py` proxy.

    Returns `(handled, stats, error_msg)`:
      - `(False, None, None)` -> proxy not reachable or requested fallback; caller
        should open the serial port directly.
      - `(True, stats, None)` -> transfer succeeded via proxy.
      - `(True, None, error_msg)` -> transfer failed via proxy.
    """
    try:
        sock = socket.create_connection((host, port), timeout=connect_timeout_s)
    except OSError:
        return False, None, None

    try:
        with sock:
            sock.settimeout(None)
            req = {
                "cmd": "send",
                "path": os.path.abspath(path),
                "chunk_size": chunk_size,
            }
            sock.sendall((json.dumps(req) + "\n").encode("utf-8"))

            buf = bytearray()
            while True:
                chunk = sock.recv(4096)
                if not chunk:
                    return True, None, "proxy connection closed unexpectedly."
                buf.extend(chunk)
                while b"\n" in buf:
                    raw_line, rest = buf.split(b"\n", 1)
                    buf = bytearray(rest)
                    msg = json.loads(raw_line.decode("utf-8"))
                    mtype = msg.get("type")
                    if mtype == "start":
                        if on_start is not None:
                            on_start(
                                str(msg.get("port", "")),
                                int(msg.get("baud", 0)),
                                int(msg.get("total_bytes", 0)),
                            )
                    elif mtype == "retry":
                        if on_retry is not None:
                            on_retry(
                                str(msg.get("label", "")),
                                int(msg.get("attempt", 0)),
                                str(msg.get("reason", "")),
                            )
                    elif mtype == "done":
                        if msg.get("fallback"):
                            return False, None, None
                        if msg.get("ok"):
                            stats = OaxfTransferStats(
                                total_bytes=int(msg.get("total_bytes", 0)),
                                elapsed_s=float(msg.get("elapsed_s", 0.0)),
                                retries=int(msg.get("retries", 0)),
                                packets=0,
                            )
                            return True, stats, None
                        return True, None, str(msg.get("error", "proxy send failed."))
    except KeyboardInterrupt:
        raise
    except Exception as exc:
        return True, None, f"proxy communication failed: {exc}"


def send_file(
    path: str,
    port_arg: str | None = None,
    baud: int | None = DEFAULT_BAUD,
    chunk_size: int = OAXF_MAX_CHUNK,
    *,
    proxy_port: int | None = None,
    direct: bool = False,
) -> None:
    baud = resolve_baud(baud)
    if not os.path.isfile(path):
        sys.exit(f"error: file not found: {path}")
    if not (1 <= chunk_size <= OAXF_MAX_CHUNK):
        sys.exit(f"error: --chunk-size must be in 1..{OAXF_MAX_CHUNK}")

    total_size = os.path.getsize(path)
    if total_size > OAXF_MAX_SIZE:
        sys.exit(f"error: file too large for OAXF v1 ({total_size} bytes)")

    resolved_proxy_port = resolve_proxy_port(proxy_port)
    use_proxy = (
        not direct
        and resolved_proxy_port > 0
        and port_arg is None
        and (DEFAULT_BAUD is None or baud == DEFAULT_BAUD)
    )
    if use_proxy:
        def _print_proxy_start(dev: str, dev_baud: int, total: int) -> None:
            print(
                f"Sending {os.path.basename(path)} ({total} bytes, chunk={chunk_size} B) "
                f"via oasis_term proxy ({dev} @ {dev_baud} 8N1)..."
            )

        try:
            handled, stats, err = send_via_proxy(
                path,
                chunk_size,
                port=resolved_proxy_port,
                on_start=_print_proxy_start,
                on_retry=_log_retry,
            )
        except KeyboardInterrupt:
            sys.exit("\naborted by user.")

        if handled:
            if err is not None or stats is None:
                sys.exit(f"error: {err or 'proxy send failed.'}")
            rate = (stats.total_bytes / stats.elapsed_s) if stats.elapsed_s > 0 else 0.0
            print(
                f"Sent {stats.total_bytes} bytes in {stats.elapsed_s:.2f} s "
                f"({rate:.0f} B/s, {stats.retries} retries)."
            )
            return

    with open(path, "rb") as f:
        data = f.read()

    total = len(data)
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
        help="Serial port override (default: $OASIS32_PORT or auto-detect; bypasses proxy)",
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
    parser.add_argument(
        "--proxy-port",
        type=int,
        default=None,
        help=(
            f"oasis_term.py loopback TCP proxy port "
            f"(default: $OASIS32_PROXY_PORT or {DEFAULT_PROXY_PORT}; 0 to disable)"
        ),
    )
    parser.add_argument(
        "--direct",
        action="store_true",
        help="Bypass oasis_term.py proxy and open the serial port directly",
    )
    args = parser.parse_args()
    send_file(
        args.file,
        args.port,
        args.baud,
        args.chunk_size,
        proxy_port=args.proxy_port,
        direct=args.direct,
    )


if __name__ == "__main__":
    main()
