/*
 * ============================================================================
 * Oasis32 DOS Utility — `rm` (Remove Regular File)
 * ============================================================================
 * Thin `/dos/bin/rm` wrapper around `dos_tool_rm` (`oasis32_dos_tools`).
 * Reference: docs/helpfiles/rm.txt
 * ============================================================================
 */

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    la      a2, dos_tool_rm
    tail    dos_util_run_tool
.size _start, . - _start
