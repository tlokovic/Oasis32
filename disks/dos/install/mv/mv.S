/*
 * ============================================================================
 * Oasis32 DOS Utility — `mv` (Move / Rename Entry)
 * ============================================================================
 * Thin `/dos/bin/mv` wrapper around `dos_tool_mv` (`oasis32_dos_tools`).
 * Reference: docs/helpfiles/mv.txt
 * ============================================================================
 */

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    la      a2, dos_tool_mv
    tail    dos_util_run_tool
.size _start, . - _start
