/*
 * ============================================================================
 * Oasis32 DOS Utility — `ls` (List Directory Entries)
 * ============================================================================
 * Thin `/dos/bin/ls` wrapper around `dos_tool_ls` (`oasis32_dos_tools`).
 * Reference: docs/helpfiles/ls.txt
 * ============================================================================
 */

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    la      a2, dos_tool_ls
    tail    dos_util_run_tool
.size _start, . - _start
