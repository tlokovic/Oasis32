#!/usr/bin/env python3
"""Detect the Oasis32 USB-to-serial port (CP2102N).

Importable helper shared by Oasis32 host tools (`oaxf_send.py`, `oaxf_recv.py`),
and runnable directly to print the detected serial port.

Usage:
    python oaxf_detect.py [--port COM3] [--quiet]
"""

import argparse
import os
import re
import sys
from pathlib import Path

CP210X_VID = 0x10C4
CP210X_PID = 0xEA60

DEFAULT_PROXY_HOST = "127.0.0.1"
DEFAULT_PROXY_PORT = 15668


def resolve_proxy_port(port_arg: int | None = None) -> int:
    """Resolve the localhost TCP proxy port (CLI arg > $OASIS32_PROXY_PORT > 15668).

    Returns 0 if the proxy is explicitly disabled.
    """
    if port_arg is not None:
        return port_arg
    env_val = os.environ.get("OASIS32_PROXY_PORT")
    if env_val:
        try:
            return int(env_val)
        except ValueError:
            pass
    return DEFAULT_PROXY_PORT

_BIOS_ABI_HEADER = Path(__file__).resolve().parents[1] / "include" / "abi" / "bios_abi.h"
_BAUD_RE = re.compile(r"^\s*#define\s+BIOS_SERIAL_BAUD\s+(\d+)\b", re.MULTILINE)


def _read_bios_serial_baud() -> int | None:
    """Read authoritative BIOS_SERIAL_BAUD from include/abi/bios_abi.h relative to __file__."""
    try:
        text = _BIOS_ABI_HEADER.read_text(encoding="utf-8")
    except OSError:
        return None
    m = _BAUD_RE.search(text)
    return int(m.group(1)) if m else None


DEFAULT_BAUD: int | None = _read_bios_serial_baud()


def resolve_baud(baud: int | None = None) -> int:
    """Return explicit baud rate or BIOS_SERIAL_BAUD from bios_abi.h."""
    resolved = baud if baud is not None else DEFAULT_BAUD
    if resolved is None:
        sys.exit(
            f"error: could not read BIOS_SERIAL_BAUD from {_BIOS_ABI_HEADER}; "
            "pass --baud <rate> explicitly."
        )
    return resolved


def import_pyserial():
    """Lazily import pyserial and list_ports with a helpful install message."""
    try:
        import serial  # type: ignore
        from serial.tools import list_ports  # type: ignore
    except ImportError:
        sys.exit(
            "error: pyserial is not installed for this Python interpreter.\n"
            f'Install it with:\n  "{sys.executable}" -m pip install pyserial'
        )
    return serial, list_ports


def detect_oasis32_port(
    explicit_port: str | None = None,
    *,
    list_ports_mod=None,
) -> tuple[str | None, str | None, str | None]:
    """Non-exiting Oasis32 serial port detection.

    Precedence:
      1. `explicit_port` (--port)
      2. `OASIS32_PORT` environment variable
      3. Auto-detection of a single Silicon Labs CP2102N bridge (VID 0x10C4, PID 0xEA60)

    Returns `(device, description, error_message)`. On success, `error_message` is None.
    """
    if explicit_port:
        return explicit_port, None, None

    env_port = os.environ.get("OASIS32_PORT")
    if env_port:
        return env_port, None, None

    if list_ports_mod is None:
        _, list_ports_mod = import_pyserial()

    ports = list(list_ports_mod.comports())
    if not ports:
        return None, None, "error: no serial ports detected."

    matches = [p for p in ports if p.vid == CP210X_VID and p.pid == CP210X_PID]
    if not matches:
        matches = [
            p for p in ports if "CP210" in (p.description or "").upper()
        ]

    if len(matches) == 1:
        port = matches[0]
        return port.device, port.description, None

    if len(matches) > 1:
        listing = "\n".join(f"  {p.device}: {p.description}" for p in matches)
        return (
            None,
            None,
            "error: multiple CP210x serial ports found. "
            f"Specify one with --port or OASIS32_PORT:\n{listing}",
        )

    listing = "\n".join(
        f"  {p.device}: {p.description} (VID={p.vid}, PID={p.pid})"
        for p in ports
    )
    return (
        None,
        None,
        "error: no Silicon Labs CP210x USB-to-serial bridge found.\n"
        f"Available ports:\n{listing}\n"
        "Specify a port manually with --port or OASIS32_PORT.",
    )


def find_oasis32_port(
    explicit_port: str | None = None,
    quiet: bool = False,
) -> str:
    """Resolve the Oasis32 serial port device name, exiting on failure."""
    device, description, err = detect_oasis32_port(explicit_port)
    if err is not None or device is None:
        sys.exit(err or "error: could not detect Oasis32 serial port.")
    if description and not quiet:
        print(
            f"Auto-detected Oasis32 serial port: {device} ({description})",
            file=sys.stderr,
        )
    return device


def open_serial_handle(
    port_name: str,
    baud: int,
    *,
    timeout: float = 1.0,
    write_timeout: float = 10.0,
):
    """Open a named serial port configured for Oasis32 (8N1, no flow control)."""
    serial, _ = import_pyserial()
    return serial.Serial(
        port=port_name,
        baudrate=baud,
        bytesize=serial.EIGHTBITS,
        parity=serial.PARITY_NONE,
        stopbits=serial.STOPBITS_ONE,
        timeout=timeout,
        write_timeout=write_timeout,
        xonxoff=False,
        rtscts=False,
        dsrdtr=False,
    )


def open_oasis32_serial(
    port_arg: str | None = None,
    baud: int | None = DEFAULT_BAUD,
    timeout: float = 1.0,
    write_timeout: float = 10.0,
    quiet: bool = False,
):
    """Find and open the Oasis32 serial port configured for 8N1, no flow control."""
    baud = resolve_baud(baud)
    port_name = find_oasis32_port(port_arg, quiet=quiet)
    ser = open_serial_handle(
        port_name,
        baud,
        timeout=timeout,
        write_timeout=write_timeout,
    )
    return ser, port_name


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Detect and print the Oasis32 USB-serial port."
    )
    parser.add_argument(
        "--port",
        default=None,
        help="Explicit serial port override (default: $OASIS32_PORT or auto-detect)",
    )
    parser.add_argument(
        "-q",
        "--quiet",
        action="store_true",
        help="Print only the bare port name (suppress stderr diagnostics)",
    )
    args = parser.parse_args()
    port = find_oasis32_port(args.port, quiet=args.quiet)
    print(port)


if __name__ == "__main__":
    main()
