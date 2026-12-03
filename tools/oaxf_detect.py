#!/usr/bin/env python3
"""Detect the Oasis32 USB-to-UART serial port (CP2102N).

Importable helper shared by Oasis32 host tools (`oaxf_send.py`, `oaxf_recv.py`),
and runnable directly to print the detected serial port.

Usage:
    python oaxf_detect.py [--port COM3] [--quiet]
"""

import argparse
import os
import sys

CP210X_VID = 0x10C4
CP210X_PID = 0xEA60
DEFAULT_BAUD = 115200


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


def find_oasis32_port(
    explicit_port: str | None = None,
    quiet: bool = False,
) -> str:
    """Resolve the Oasis32 serial port device name.

    Precedence:
      1. `explicit_port` (--port)
      2. `OASIS32_PORT` environment variable
      3. Auto-detection of a single Silicon Labs CP2102N bridge (VID 0x10C4, PID 0xEA60)
    """
    if explicit_port:
        return explicit_port

    env_port = os.environ.get("OASIS32_PORT")
    if env_port:
        return env_port

    _, list_ports = import_pyserial()
    ports = list(list_ports.comports())
    if not ports:
        sys.exit("error: no serial ports detected.")

    matches = [p for p in ports if p.vid == CP210X_VID and p.pid == CP210X_PID]
    if not matches:
        matches = [
            p for p in ports if "CP210" in (p.description or "").upper()
        ]

    if len(matches) == 1:
        port = matches[0]
        if not quiet:
            print(
                f"Auto-detected Oasis32 serial port: {port.device} ({port.description})",
                file=sys.stderr,
            )
        return port.device

    if len(matches) > 1:
        listing = "\n".join(f"  {p.device}: {p.description}" for p in matches)
        sys.exit(
            "error: multiple CP210x serial ports found. "
            f"Specify one with --port or OASIS32_PORT:\n{listing}"
        )

    listing = "\n".join(
        f"  {p.device}: {p.description} (VID={p.vid}, PID={p.pid})"
        for p in ports
    )
    sys.exit(
        "error: no Silicon Labs CP210x USB-to-UART bridge found.\n"
        f"Available ports:\n{listing}\n"
        "Specify a port manually with --port or OASIS32_PORT."
    )


def open_oasis32_serial(
    port_arg: str | None = None,
    baud: int = DEFAULT_BAUD,
    timeout: float = 1.0,
    write_timeout: float = 10.0,
    quiet: bool = False,
):
    """Find and open the Oasis32 serial port configured for 8N1, no flow control."""
    serial, _ = import_pyserial()
    port_name = find_oasis32_port(port_arg, quiet=quiet)
    ser = serial.Serial(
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
