#!/usr/bin/env python3
"""Generate a constraint-focused build-time size report for Oasis32 ELF targets.

Prints a compact budget summary to stdout (for build logs and agents) and
writes the same summary plus the top-N largest symbols to `<target>.size.txt`.

Section sizes come from `objdump -h` (exact even without `.size` directives).
For the top-N symbol table, ELF `st_size` from `nm -n -S` is used when present;
otherwise, sizes are inferred from the gap to the next non-`.L*` symbol in the
same section and prefixed with `~`.
"""

import argparse
import re
import subprocess
import sys
from typing import Dict, List, Optional, Tuple

TRACKED_SECTIONS = (".text", ".rodata", ".data", ".bss")

LINKER_BOUNDARY_SYMS = {
    "__payload_start",
    "__payload_end",
    "__payload_size",
    "__bss_start",
    "__bss_end",
    "__stack_top",
    "__min_stack_size",
    "__bios_flash_base",
    "__bios_flash_end",
    "__bios_flash_limit",
    "__boot_window_end",
    "__boot_window_limit",
    "__mtvec_base",
    "__core0_stack_top",
    "__core1_stack_top",
}

# Matches objdump -h section lines:
#   Idx Name          Size      VMA       LMA       File off  Algn
SECTION_RE = re.compile(
    r"^\s*\d+\s+(\S+)\s+([0-9a-fA-F]+)\s+([0-9a-fA-F]+)\s+([0-9a-fA-F]+)\s+"
)

# Matches nm -n -S lines:
#   <addr> [<size>] <type> <name>
NM_RE = re.compile(
    r"^([0-9a-fA-F]+)\s+(?:([0-9a-fA-F]+)\s+)?([A-Za-z?])\s+(\S+)$"
)


def run_tool(cmd: List[str]) -> str:
    res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if res.returncode != 0:
        sys.exit(f"error running {' '.join(cmd)}:\n{res.stderr.strip()}")
    return res.stdout


def parse_sections(objdump_out: str) -> Dict[str, Tuple[int, int]]:
    """Return {section_name: (vma, size)}."""
    sections: Dict[str, Tuple[int, int]] = {}
    for line in objdump_out.splitlines():
        m = SECTION_RE.match(line)
        if not m:
            continue
        name = m.group(1)
        size = int(m.group(2), 16)
        vma = int(m.group(3), 16)
        sections[name] = (vma, size)
    return sections


def parse_nm(nm_out: str) -> Tuple[Dict[str, int], List[Tuple[int, Optional[int], str, str]]]:
    """Return (sym_addrs_by_name, [(addr, size_or_none, type, name), ...])."""
    sym_addrs: Dict[str, int] = {}
    entries: List[Tuple[int, Optional[int], str, str]] = []
    for line in nm_out.splitlines():
        m = NM_RE.match(line.strip())
        if not m:
            continue
        addr = int(m.group(1), 16)
        size = int(m.group(2), 16) if m.group(2) is not None else None
        stype = m.group(3)
        name = m.group(4)
        sym_addrs[name] = addr
        entries.append((addr, size, stype, name))
    return sym_addrs, entries


def pct(part: int, total: int) -> float:
    return (100.0 * part / total) if total > 0 else 0.0


def find_section_for_addr(
    addr: int, sections: Dict[str, Tuple[int, int]]
) -> Optional[str]:
    for name in TRACKED_SECTIONS:
        if name not in sections:
            continue
        vma, size = sections[name]
        if size > 0 and vma <= addr < vma + size:
            return name
    return None


def compute_top_symbols(
    sections: Dict[str, Tuple[int, int]],
    entries: List[Tuple[int, Optional[int], str, str]],
    top_n: int,
) -> List[Tuple[int, bool, str, int, str]]:
    """Return top_n [(size, is_inferred, section, addr, name), ...] descending."""
    by_section: Dict[str, List[Tuple[int, Optional[int], str, str]]] = {
        s: [] for s in TRACKED_SECTIONS
    }

    for addr, size, stype, name in entries:
        if stype in ("A", "a", "U", "u", "N", "n"):
            continue
        if name in LINKER_BOUNDARY_SYMS:
            continue
        if name.startswith(".L") or name.startswith("$"):
            continue
        sec = find_section_for_addr(addr, sections)
        if sec is None:
            continue
        by_section[sec].append((addr, size, stype, name))

    results: List[Tuple[int, bool, str, int, str]] = []
    for sec, syms in by_section.items():
        if not syms or sec not in sections:
            continue
        vma, sec_size = sections[sec]
        sec_end = vma + sec_size

        # Deduplicate aliases at the exact same address (prefer global symbol,
        # or one with an explicit ELF st_size).
        deduped: List[Tuple[int, Optional[int], str, str]] = []
        for sym in sorted(syms, key=lambda x: x[0]):
            if deduped and deduped[-1][0] == sym[0]:
                prev = deduped[-1]
                prev_score = (1 if prev[1] else 0, 1 if prev[2].isupper() else 0)
                curr_score = (1 if sym[1] else 0, 1 if sym[2].isupper() else 0)
                if curr_score > prev_score:
                    deduped[-1] = sym
            else:
                deduped.append(sym)

        for idx, (addr, size, _stype, name) in enumerate(deduped):
            if size is not None and size > 0:
                results.append((size, False, sec, addr, name))
            else:
                next_addr = deduped[idx + 1][0] if idx + 1 < len(deduped) else sec_end
                inferred = max(0, min(next_addr, sec_end) - addr)
                if inferred > 0:
                    results.append((inferred, True, sec, addr, name))

    results.sort(key=lambda x: (-x[0], x[3], x[4]))
    return results[:top_n]


def format_bios_summary(
    target_name: str,
    sections: Dict[str, Tuple[int, int]],
    sym_addrs: Dict[str, int],
) -> List[str]:
    flash_base = sym_addrs.get("__bios_flash_base", 0x10000000)
    flash_end = sym_addrs.get("__bios_flash_end", flash_base)
    flash_limit = sym_addrs.get("__bios_flash_limit", flash_base + 0x00400000)
    boot_end = sym_addrs.get("__boot_window_end", flash_base)
    boot_limit = sym_addrs.get("__boot_window_limit", flash_base + 0x1000)

    flash_total = flash_limit - flash_base
    flash_used = flash_end - flash_base
    flash_free = flash_limit - flash_end
    boot_total = boot_limit - flash_base
    boot_used = boot_end - flash_base

    return [
        f"[size] {target_name} (FLASH: {flash_total:,} B, 0x{flash_base:08X}..0x{flash_limit:08X})",
        f"       boot window:    {boot_used:>9,} B / {boot_total:,} B ({pct(boot_used, boot_total):4.1f}%)",
        f"       flash (.text):  {flash_used:>9,} B ({pct(flash_used, flash_total):4.1f}%)",
        f"       free:           {flash_free:>9,} B ({pct(flash_free, flash_total):4.1f}%)",
    ]


def format_ram_summary(
    target_name: str,
    sections: Dict[str, Tuple[int, int]],
    sym_addrs: Dict[str, int],
) -> List[str]:
    base = sym_addrs.get("__payload_start", 0)
    bss_end = sym_addrs.get("__bss_end", base)
    stack_top = sym_addrs.get("__stack_top", bss_end)
    min_stack = sym_addrs.get("__min_stack_size")

    if base == 0x20000000 and stack_top == 0x20010000:
        region = "DOS_RAM"
    elif base == 0x20000000:
        region = "USER_RAM"
    elif base == 0x20010000:
        region = "DOS_EXE_RAM"
    else:
        region = "RAM"

    region_size = stack_top - base
    code_sz = sections.get(".text", (0, 0))[1]
    rodata_sz = sections.get(".rodata", (0, 0))[1]
    data_sz = sections.get(".data", (0, 0))[1]
    rodata_data_sz = rodata_sz + data_sz
    bss_sz = sections.get(".bss", (0, 0))[1]
    headroom = stack_top - bss_end

    lines = [
        f"[size] {target_name} ({region}: {region_size:,} B, 0x{base:08X}..0x{stack_top:08X})",
        f"       code (.text):   {code_sz:>9,} B ({pct(code_sz, region_size):4.1f}%)",
        f"       rodata + data:  {rodata_data_sz:>9,} B ({pct(rodata_data_sz, region_size):4.1f}%)",
        f"       buffers (.bss): {bss_sz:>9,} B ({pct(bss_sz, region_size):4.1f}%)",
    ]
    if min_stack is not None:
        slack = headroom - min_stack
        lines.append(
            f"       minimum stack:  {min_stack:>9,} B ({pct(min_stack, region_size):4.1f}%)"
        )
        lines.append(
            f"       slack:          {slack:>9,} B ({pct(slack, region_size):4.1f}%)"
        )
    else:
        lines.append(
            f"       slack:          {headroom:>9,} B ({pct(headroom, region_size):4.1f}%)"
        )
    return lines


def main() -> None:
    parser = argparse.ArgumentParser(description="Oasis32 ELF size report generator")
    parser.add_argument("--elf", required=True, help="Path to target .elf")
    parser.add_argument("--objdump", required=True, help="Path to riscv32 objdump")
    parser.add_argument("--nm", required=True, help="Path to riscv32 nm")
    parser.add_argument("--kind", required=True, choices=("bios", "ram"), help="Target memory model")
    parser.add_argument("--name", required=True, help="Target display name")
    parser.add_argument("--out", required=True, help="Output .size.txt path")
    parser.add_argument("--top", type=int, default=15, help="Number of top symbols in .size.txt")
    args = parser.parse_args()

    objdump_out = run_tool([args.objdump, "-h", args.elf])
    nm_out = run_tool([args.nm, "-n", "-S", args.elf])

    sections = parse_sections(objdump_out)
    sym_addrs, nm_entries = parse_nm(nm_out)

    if args.kind == "bios":
        summary_lines = format_bios_summary(args.name, sections, sym_addrs)
    else:
        summary_lines = format_ram_summary(args.name, sections, sym_addrs)

    # Print compact constraint summary to build console
    for line in summary_lines:
        print(line)

    # Write summary + top-N symbols to .size.txt
    top_syms = compute_top_symbols(sections, nm_entries, args.top)
    file_lines = list(summary_lines)
    file_lines.append("")
    file_lines.append(f"Top {len(top_syms)} largest symbols (~ = inferred from address gap):")
    file_lines.append(f"  {'Size':>9}  {'Section':<8}  {'Address':<10}  Symbol")
    file_lines.append(f"  {'-' * 9}  {'-' * 8}  {'-' * 10}  {'-' * 32}")
    for size, inferred, sec, addr, name in top_syms:
        prefix = "~" if inferred else " "
        size_str = f"{prefix}{size:,} B"
        file_lines.append(f"  {size_str:>9}  {sec:<8}  0x{addr:08X}  {name}")

    with open(args.out, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(file_lines) + "\n")


if __name__ == "__main__":
    main()
