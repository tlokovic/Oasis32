/*
 * ============================================================================
 * Oasis32 DOS Utility — `cp` (Copy Regular File)
 * ============================================================================
 * Thin `/dos/bin/cp` wrapper around `dos_tool_cp` (`oasis32_dos_tools`).
 * Reference: docs/helpfiles/cp.txt
 * ============================================================================
 */

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    la      a2, dos_tool_cp
    tail    dos_util_run_tool
.size _start, . - _start
