#!/usr/bin/env python3
"""Pure-Python RP2350 RISC-V `.bin` -> `.uf2` converter (`bin_to_uf2.py`).

Oasis-style CLI mirror (`tools/oasis_cli/`):
  bin_to_uf2 <in.bin> <out.uf2>

Converts a flat RP2350 XIP Flash binary (targeting 0x1000_0000) into a
512-byte-block UF2 image for `rp2350_riscv` (`0xE48BFF5A`), prepending the
single RP2350-E10 `--abs-block` compatibility block (`0xE48BFF57` with
`UF2_EXTENSION_RP2_IGNORE_BLOCK = 0x9957E304`) so the output is byte-for-byte
identical to:
  picotool uf2 convert <in.bin> -t bin <out.uf2> -o 0x10000000
      --family rp2350-riscv --platform rp2350 --abs-block

References:
  - rp2350-datasheet.pdf §5.5.2-§5.5.3, Table 469, pp. 365-366
  - rp2350-datasheet.pdf Appendix D.2.1 (RP2350-E10), pp. 1351-1352
"""

from __future__ import annotations

import struct
import sys
from pathlib import Path

UF2_BLOCK_SIZE = 512
UF2_PAYLOAD_SIZE = 256

UF2_MAGIC_START0 = 0x0A324655
UF2_MAGIC_START1 = 0x9E5D5157
UF2_MAGIC_END = 0x0AB16F30

UF2_FLAG_FAMILY_ID_PRESENT = 0x00002000
UF2_FLAG_EXTENSION_TAGS_PRESENT = 0x00008000

RP2350_FLASH_BASE = 0x1000_0000
RP2350_FLASH_END = 0x1200_0000
RP2350_FAMILY_RISCV = 0xE48BFF5A
RP2350_FAMILY_ABSOLUTE = 0xE48BFF57
RP2350_E10_ABS_ADDR = 0x10FF_FF00
RP2350_E10_FILL_BYTE = 0xEF
UF2_EXTENSION_RP2_IGNORE_BLOCK = 0x9957E304


def _make_e10_abs_block() -> bytes:
    """Build the 512-byte RP2350-E10 `--abs-block` compatibility block."""
    buf = bytearray(UF2_BLOCK_SIZE)
    struct.pack_into(
        "<8I",
        buf,
        0,
        UF2_MAGIC_START0,
        UF2_MAGIC_START1,
        UF2_FLAG_FAMILY_ID_PRESENT | UF2_FLAG_EXTENSION_TAGS_PRESENT,
        RP2350_E10_ABS_ADDR,
        UF2_PAYLOAD_SIZE,
        0,  # blockNo
        2,  # numBlocks (per RP2350-E10)
        RP2350_FAMILY_ABSOLUTE,
    )
    buf[32 : 32 + UF2_PAYLOAD_SIZE] = bytes([RP2350_E10_FILL_BYTE]) * UF2_PAYLOAD_SIZE
    struct.pack_into("<I", buf, 32 + UF2_PAYLOAD_SIZE, UF2_EXTENSION_RP2_IGNORE_BLOCK)
    struct.pack_into("<I", buf, UF2_BLOCK_SIZE - 4, UF2_MAGIC_END)
    return bytes(buf)


def bin_to_uf2_bytes(
    data: bytes,
    *,
    base_addr: int = RP2350_FLASH_BASE,
    family_id: int = RP2350_FAMILY_RISCV,
    abs_block: bool = True,
) -> bytes:
    """Convert raw Flash binary bytes to RP2350 UF2 bytes."""
    if not data:
        raise ValueError("input binary is empty")
    if (base_addr & (UF2_PAYLOAD_SIZE - 1)) != 0:
        raise ValueError(f"base_addr 0x{base_addr:08X} must be 256-byte aligned")
    num_blocks = (len(data) + UF2_PAYLOAD_SIZE - 1) // UF2_PAYLOAD_SIZE
    end_addr = base_addr + num_blocks * UF2_PAYLOAD_SIZE
    if base_addr < RP2350_FLASH_BASE or end_addr > RP2350_FLASH_END:
        raise ValueError(
            f"image range [0x{base_addr:08X}, 0x{end_addr:08X}) outside RP2350 Flash"
        )

    out = bytearray()
    if abs_block:
        out.extend(_make_e10_abs_block())

    blk = bytearray(UF2_BLOCK_SIZE)
    struct.pack_into("<I", blk, UF2_BLOCK_SIZE - 4, UF2_MAGIC_END)
    for bno in range(num_blocks):
        chunk = data[bno * UF2_PAYLOAD_SIZE : (bno + 1) * UF2_PAYLOAD_SIZE]
        struct.pack_into(
            "<8I",
            blk,
            0,
            UF2_MAGIC_START0,
            UF2_MAGIC_START1,
            UF2_FLAG_FAMILY_ID_PRESENT,
            base_addr + bno * UF2_PAYLOAD_SIZE,
            UF2_PAYLOAD_SIZE,
            bno,
            num_blocks,
            family_id,
        )
        blk[32 : 32 + len(chunk)] = chunk
        if len(chunk) < UF2_PAYLOAD_SIZE:
            blk[32 + len(chunk) : 32 + UF2_PAYLOAD_SIZE] = bytes(
                UF2_PAYLOAD_SIZE - len(chunk)
            )
        # Ensure remaining data/extension area [288..508) is zeroed
        blk[32 + UF2_PAYLOAD_SIZE : UF2_BLOCK_SIZE - 4] = bytes(
            UF2_BLOCK_SIZE - 4 - (32 + UF2_PAYLOAD_SIZE)
        )
        out.extend(blk)

    return bytes(out)


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if len(args) != 2 or args[0] in ("-h", "--help"):
        sys.stderr.write("Usage: bin_to_uf2 <in.bin> <out.uf2>\n")
        return 0 if (len(args) == 1 and args[0] in ("-h", "--help")) else 1

    in_path = Path(args[0])
    out_path = Path(args[1])
    try:
        raw = in_path.read_bytes()
        uf2 = bin_to_uf2_bytes(raw)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        out_path.write_bytes(uf2)
    except (OSError, ValueError) as exc:
        sys.stderr.write(f"bin_to_uf2: {exc}\n")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
