/*
 * ============================================================================
 * Oasis32 DOS File Tool Library (`oasis32_dos_tools`) — Host Callbacks Contract
 * ============================================================================
 * Pure #define header usable from both RISC-V `.S` assembly and `.ld.S` scripts.
 *
 * Every `dos_tool_*` impl function has the uniform ILP32 signature:
 *   dos_tool_<name>(a0 = disk, a1 = cwd, a2 = argc, a3 = argv, a4 = ops_ptr)
 *     -> a0 = exit_code (0 on success, 1 on error)
 *
 * `ops_ptr` points to a 4-byte-aligned read-only `dos_tool_ops` table:
 *   +0x00  puts_fn(a0 = cstr)              -> a0 = ERR_OK or < 0
 *   +0x04  yield_fn()                      -> void (preserves callee-saved)
 *   +0x08  set_busy_fn(a0 = label_cstr|0)  -> a0 = ERR_OK or < 0
 * ============================================================================
 */

#ifndef OASIS32_DOS_TOOLS_H
#define OASIS32_DOS_TOOLS_H

#define DOS_TOOL_OPS_OFF_PUTS       0
#define DOS_TOOL_OPS_OFF_YIELD      4
#define DOS_TOOL_OPS_OFF_SET_BUSY   8
#define DOS_TOOL_OPS_SIZE           12

#endif /* OASIS32_DOS_TOOLS_H */
