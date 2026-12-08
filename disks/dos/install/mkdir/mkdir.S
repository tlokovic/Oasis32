/*
 * ============================================================================
 * Oasis32 DOS Utility — `mkdir` (Create Directory)
 * ============================================================================
 * Thin `/dos/bin/mkdir` wrapper around `dos_tool_mkdir` (`oasis32_dos_tools`).
 * Reference: docs/helpfiles/mkdir.txt
 * ============================================================================
 */

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    la      a2, dos_tool_mkdir
    tail    dos_util_run_tool
.size _start, . - _start
