#!/usr/bin/env python3
"""Send a file to Oasis32 over serial using the OAXF v1 serial transfer protocol.

Reference: docs/helpfiles/oaxf-protocol.txt

Usage:
    python oaxf_send.py <file> [--port COM3] [--baud N] [--chunk-size 496]
"""

import argparse
import os
import struct
import sys
import time

from oaxf_detect import DEFAULT_BAUD, import_pyserial, open_oasis32_serial, resolve_baud

OAXF_MAGIC = 0x4658414F  # "OAXF" (little-endian)
OAXF_MAX_CHUNK = 496
OAXF_MAX_RETRIES = 5

OAXF_CTRL_READY = 0x06
OAXF_CTRL_RETRY = 0x15
OAXF_CTRL_CANCEL = 0x18

OAXF_CRC16_POLY = 0x1021
OAXF_CRC16_INIT = 0xFFFF

CTRL_TIMEOUT_S = 5.0


def crc16_ccitt_false(data: bytes, crc: int = OAXF_CRC16_INIT) -> int:
    """Compute CRC-16/CCITT-FALSE (poly 0x1021, init 0xFFFF, check=0x29B1)."""
    crc &= 0xFFFF
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ OAXF_CRC16_POLY) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc


def _read_ctrl_byte(ser, timeout_s: float) -> int:
    """Wait up to `timeout_s` seconds for a single receiver control byte."""
    deadline = time.monotonic() + timeout_s
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            sys.exit(
                f"error: timed out after {timeout_s:.1f} s waiting for receiver response."
            )
        ser.timeout = min(0.25, remaining)
        raw = ser.read(1)
        if raw:
            return raw[0]


def _send_with_retries(ser, packet: bytes, label: str) -> int:
    """Send `packet` and wait for READY, retrying on RETRY up to OAXF_MAX_RETRIES.
    Returns the number of retries performed for this packet.
    """
    retries = 0
    while True:
        ser.write(packet)
        ser.flush()

        ctrl = _read_ctrl_byte(ser, CTRL_TIMEOUT_S)
        if ctrl == OAXF_CTRL_READY:
            return retries
        if ctrl == OAXF_CTRL_CANCEL:
            sys.exit(f"error: receiver cancelled transfer during {label}.")
        if ctrl == OAXF_CTRL_RETRY:
            retries += 1
            print(
                f"warning: OAXF retry #{retries} during {label}",
                file=sys.stderr,
            )
            if retries > OAXF_MAX_RETRIES:
                sys.exit(
                    f"error: exceeded {OAXF_MAX_RETRIES} retries during {label}."
                )
            continue
        sys.exit(
            f"error: unexpected control byte 0x{ctrl:02X} during {label} "
            "(is serial debug logging enabled on Oasis32?)."
        )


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
    if total > 0xFFFFFFFF:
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

            start_time = time.monotonic()
            total_retries = 0

            # 1. Start Packet (12 B): magic, total_size, flags=0, crc16
            start_body = struct.pack("<IIH", OAXF_MAGIC, total, 0)
            start_crc = crc16_ccitt_false(start_body)
            start_pkt = start_body + struct.pack("<H", start_crc)
            total_retries += _send_with_retries(ser, start_pkt, "Start Packet")

            # 2. Data Packets
            seq = 0
            offset = 0
            while offset < total:
                chunk = data[offset : offset + chunk_size]
                hdr = struct.pack("<HH", seq, len(chunk))
                crc = crc16_ccitt_false(chunk, crc16_ccitt_false(hdr))
                pkt = hdr + chunk + struct.pack("<H", crc)
                total_retries += _send_with_retries(ser, pkt, f"chunk seq={seq}")

                offset += len(chunk)
                seq = (seq + 1) & 0xFFFF

            elapsed = time.monotonic() - start_time
    except KeyboardInterrupt:
        sys.exit("\naborted by user.")
    except serial.SerialException as exc:
        sys.exit(f"error: serial transfer failed: {exc}")

    rate = (total / elapsed) if elapsed > 0 else 0.0
    print(f"Sent {total} bytes in {elapsed:.2f} s ({rate:.0f} B/s, {total_retries} retries).")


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
