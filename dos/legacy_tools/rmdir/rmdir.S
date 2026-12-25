/*
 * ============================================================================
 * Oasis32 DOS Utility — `rmdir` (Remove Empty Directory)
 * ============================================================================
 * Thin `/dos/bin/rmdir` wrapper around `dos_tool_rmdir` (`oasis32_dos_tools`).
 * Reference: docs/helpfiles/rmdir.txt
 * ============================================================================
 */

.section .text.entry, "ax"
.global _start
.type   _start, @function
_start:
    la      a2, dos_tool_rmdir
    tail    dos_util_run_tool
.size _start, . - _start
