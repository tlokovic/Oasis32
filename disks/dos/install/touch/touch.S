/*
 * ============================================================================
 * Oasis32 DOS Utility — `touch` (Create or Write File)
 * ============================================================================
 * Thin `/dos/bin/touch` wrapper around `dos_tool_touch` (`oasis32_dos_tools`).
 * Reference: docs/helpfiles/touch.txt
 * ============================================================================
 */

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    la      a2, dos_tool_touch
    tail    dos_util_run_tool
.size _start, . - _start
