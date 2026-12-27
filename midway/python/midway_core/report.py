"""Layout map (`--map`) and size/slack report (`--size`) generators for Midway Core."""

from __future__ import annotations

from pathlib import Path
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from .assembler import Assembler, LabelSym, Scope


def _anon_label_hint(scope: "Scope") -> str:
    """If an anonymous scope starts at a label in its parent (e.g. lowered @fn), use that name."""
    if scope.parent is not None and scope.start is not None:
        for mname, mval in scope.parent.members.items():
            if type(mval).__name__ == "LabelSym" and mval.addr == scope.start:
                return mname
    return "<anon>"


def _scope_qual_name(scope: "Scope", mod_names: dict[str, str] | None = None) -> str:
    parts: list[str] = []
    cur: Scope | None = scope
    while cur is not None and cur.parent is not None:
        parts.append(cur.name if cur.name is not None else _anon_label_hint(cur))
        cur = cur.parent
    parts.reverse()
    if mod_names and len(parts) >= 2 and parts[0] == "__mods" and parts[1] in mod_names:
        parts = [mod_names[parts[1]], *parts[2:]]
    return "::".join(parts) or "<root>"


def _collect_top_anchored_scopes(
    asm: "Assembler",
    mod_names: dict[str, str] | None = None,
) -> list["Scope"]:
    """Collect all resolved top-level anchored scopes across loaded modules."""
    roots: list[Scope] = []
    seen: set[int] = set()

    def walk_ns(sc: "Scope") -> None:
        for ch in sc.children:
            if ch.kind == "namespace":
                walk_ns(ch)
            elif ch.kind == "anchored" and ch.resolved and ch.laid_out:
                if id(ch) not in seen:
                    seen.add(id(ch))
                    roots.append(ch)

    for mod in asm.module_order:
        walk_ns(mod)
    roots.sort(key=lambda s: (s.start or 0, _scope_qual_name(s, mod_names)))
    return roots


def _scope_used_bytes(sc: "Scope") -> int:
    assert sc.start is not None and sc.end is not None
    cend = sc.content_end if sc.content_end is not None else sc.end
    return cend - sc.start


def _scope_total_bytes(sc: "Scope") -> int:
    assert sc.start is not None and sc.end is not None
    return sc.end - sc.start


def _format_addr_range(sc: "Scope") -> str:
    assert sc.start is not None and sc.end is not None
    return f"0x{sc.start:08X}..0x{sc.end:08X}"


def _direct_subscopes(sc: "Scope") -> list[tuple[str, "Scope", int]]:
    """Return `(tag, subscope, eff_start)` for direct child/placed/displaced items."""
    out: list[tuple[str, Scope, int]] = []
    for it in sc.layout_items:
        if it.kind in ("child", "place") and it.payload is not None:
            out.append((it.kind, it.payload, it.pc))
        elif it.kind == "displace" and it.payload is not None:
            target = it.payload[0] if isinstance(it.payload, tuple) else it.payload
            out.append((it.kind, target, it.pc))
    return out


def format_size_report(
    asm: "Assembler",
    outputs: dict[Path, bytes],
    *,
    title: str | None = None,
    mod_names: dict[str, str] | None = None,
) -> str:
    """Format a concise `@output` and bounded-region size/slack report."""
    lines: list[str] = []
    header = f"Midway Size Report: {title}" if title else "Midway Size Report"
    lines.append(header)
    lines.append("=" * len(header))
    lines.append("")

    # 1. Emitted @output artifacts
    lines.append("OUTPUTS")
    lines.append("-------")
    if outputs:
        for out_path, data in outputs.items():
            lines.append(f"  {out_path.name:<32s} {len(data):>10,d} B  (0x{len(data):X})")
    else:
        lines.append("  (none)")
    lines.append("")

    # 2. Top-level anchored regions (bounded windows + slack, plus direct sub-scopes)
    roots = _collect_top_anchored_scopes(asm, mod_names)
    emitted_ids = {
        id(st_sc)
        for st_sc in _emitted_root_scopes(asm)
    }

    lines.append("REGIONS")
    lines.append("-------")
    for sc in roots:
        qname = _scope_qual_name(sc, mod_names)
        used = _scope_used_bytes(sc)
        total = _scope_total_bytes(sc)
        vtag = "" if id(sc) in emitted_ids else " [virtual]"
        if sc.fixed_end is not None:
            slack = total - used
            pct = (100.0 * used / total) if total > 0 else 0.0
            lines.append(
                f"  {qname:<24s} {_format_addr_range(sc)}  "
                f"used {used:>8,d} / {total:>8,d} B ({pct:5.1f}%)  "
                f"slack {slack:>8,d} B{vtag}"
            )
        else:
            lines.append(
                f"  {qname:<24s} {_format_addr_range(sc)}  "
                f"size {total:>8,d} B{vtag}"
            )

        subs = _direct_subscopes(sc)
        for kind, sub, _eff in subs:
            sub_name = _scope_qual_name(sub, mod_names)
            sub_used = _scope_used_bytes(sub)
            sub_total = _scope_total_bytes(sub)
            tag = f" [{kind}]" if kind != "child" else ""
            if sub.fixed_end is not None:
                sub_slack = sub_total - sub_used
                lines.append(
                    f"    {sub_name:<22s} {_format_addr_range(sub)}  "
                    f"used {sub_used:>8,d} / {sub_total:>8,d} B  "
                    f"slack {sub_slack:>8,d} B{tag}"
                )
            else:
                lines.append(
                    f"    {sub_name:<22s} {_format_addr_range(sub)}  "
                    f"size {sub_total:>8,d} B{tag}"
                )
    lines.append("")

    # 3. Largest leaf/placed scopes by byte size
    leaves: list[tuple[int, str, "Scope"]] = []
    seen_leaf: set[int] = set()

    def collect_leaves(sc: "Scope") -> None:
        if id(sc) in seen_leaf:
            return
        seen_leaf.add(id(sc))
        subs = [sub for kind, sub, _ in _direct_subscopes(sc) if kind != "displace"]
        if not subs:
            used = _scope_used_bytes(sc)
            if used > 0:
                leaves.append((used, _scope_qual_name(sc, mod_names), sc))
        else:
            for sub in subs:
                collect_leaves(sub)

    for sc in roots:
        collect_leaves(sc)

    leaves.sort(key=lambda item: (-item[0], item[1]))
    if leaves:
        lines.append("LARGEST SCOPES (top 15)")
        lines.append("-----------------------")
        for used, qname, sc in leaves[:15]:
            lines.append(f"  {used:>8,d} B  {_format_addr_range(sc)}  {qname}")
        lines.append("")

    return "\n".join(lines)


def _emitted_root_scopes(asm: "Assembler") -> list["Scope"]:
    """Return top-level scopes referenced directly by `@output`."""
    out: list[Scope] = []
    for mod in asm.module_order:
        for es in mod.elab_stmts:
            st = es.stmt
            if type(st).__name__ == "OutputStmt":
                try:
                    sc = asm._resolve_scope_path(st.target, es.env)
                    out.append(sc)
                except Exception:
                    pass
    return out


def format_layout_map(
    asm: "Assembler",
    outputs: dict[Path, bytes],
    *,
    title: str | None = None,
    mod_names: dict[str, str] | None = None,
) -> str:
    """Format a full layout map (scope tree + per-scope symbol table)."""
    lines: list[str] = []
    header = f"Midway Layout Map: {title}" if title else "Midway Layout Map"
    lines.append(header)
    lines.append("=" * len(header))
    lines.append("")

    # 1. Outputs
    lines.append("OUTPUTS")
    lines.append("-------")
    if outputs:
        for out_path, data in outputs.items():
            lines.append(f"  {out_path.name:<32s} {len(data):>10,d} B  (0x{len(data):X})")
    else:
        lines.append("  (none)")
    lines.append("")

    # 2. Hierarchical scope layout
    roots = _collect_top_anchored_scopes(asm, mod_names)
    emitted_ids = {id(sc) for sc in _emitted_root_scopes(asm)}

    lines.append("SCOPE LAYOUT")
    lines.append("------------")

    def emit_tree(sc: "Scope", depth: int, tag: str = "") -> None:
        indent = "  " * (depth + 1)
        qname = _scope_qual_name(sc, mod_names)
        used = _scope_used_bytes(sc)
        total = _scope_total_bytes(sc)
        if sc.fixed_end is not None:
            slack = total - used
            size_str = f"used {used:,d} / {total:,d} B (slack {slack:,d} B)"
        else:
            size_str = f"{total:,d} B"
        suffix = f" {tag}" if tag else ""
        lines.append(f"{indent}{_format_addr_range(sc)}  {qname}  [{size_str}]{suffix}")
        for kind, sub, eff_pc in _direct_subscopes(sc):
            if kind == "displace":
                sub_total = _scope_total_bytes(sub)
                lines.append(
                    f"{indent}  0x{eff_pc:08X}..0x{eff_pc + sub_total:08X}  "
                    f"{_scope_qual_name(sub, mod_names)}  [{sub_total:,d} B] [displace -> {_format_addr_range(sub)}]"
                )
            else:
                emit_tree(sub, depth + 1, "[place]" if kind == "place" else "")

    for sc in roots:
        vtag = "" if id(sc) in emitted_ids else "[virtual]"
        emit_tree(sc, 0, vtag)
    lines.append("")

    # 3. Symbols per resolved scope (sorted by address, with byte spans)
    lines.append("SYMBOLS")
    lines.append("-------")
    all_scopes: list[Scope] = []
    seen_sc: set[int] = set()

    def collect_all(sc: "Scope") -> None:
        if id(sc) in seen_sc:
            return
        seen_sc.add(id(sc))
        all_scopes.append(sc)
        for kind, sub, _ in _direct_subscopes(sc):
            if kind != "displace":
                collect_all(sub)

    for sc in roots:
        collect_all(sc)

    all_scopes.sort(key=lambda s: (s.start or 0, _scope_qual_name(s, mod_names)))

    sym_count = 0
    for sc in all_scopes:
        assert sc.start is not None and sc.end is not None
        cend = sc.content_end if sc.content_end is not None else sc.end
        labels: list[tuple[int, str]] = []
        for mname, mval in sc.members.items():
            if type(mval).__name__ == "LabelSym" and mval.addr is not None:
                labels.append((mval.addr, mname))
        if not labels:
            continue
        labels.sort(key=lambda pair: (pair[0], pair[1]))
        qname = _scope_qual_name(sc, mod_names)
        for idx, (addr, lname) in enumerate(labels):
            next_addr = labels[idx + 1][0] if idx + 1 < len(labels) else cend
            span = max(0, next_addr - addr)
            lines.append(f"  0x{addr:08X}  {span:>7,d} B  {qname}::{lname}")
            sym_count += 1

    if sym_count == 0:
        lines.append("  (none)")
    lines.append("")

    return "\n".join(lines)
