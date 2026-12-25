/*
 * ============================================================================
 * Oasis32 DOS Utility — `cat` (Concatenate Files to Console or File)
 * ============================================================================
 * Thin `/dos/bin/cat` wrapper around `dos_tool_cat` (`oasis32_dos_tools`).
 * Reference: docs/helpfiles/cat.txt
 * ============================================================================
 */

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    la      a2, dos_tool_cat
    tail    dos_util_run_tool
.size _start, . - _start
