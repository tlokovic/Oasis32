/*
 * ============================================================================
 * Oasis32 DOS Utility Library (`oasis32_dos_util`) — Public Constants & API
 * ============================================================================
 * Pure #define header usable from both RISC-V `.S` assembly and `.ld.S` scripts.
 *
 * Strictly uses public BIOS + DOS ABIs (`dos_abi.h`, `oafs.h`, `path.h`,
 * `strings.h`). Zero global `.data` or `.bss`; every function lives in its
 * own `.text.<fn>` section so `--gc-sections` strips unused helpers.
 *
 * Calling Convention (RISC-V ILP32, RV32IMAC_Zifencei):
 *   - Inputs : a0-a3
 *   - Return : a0 primary status/value, secondary outputs in a1-a4 where noted
 *   - Preserves s0-s11, sp, gp, tp; 16-byte aligned sp on non-leaf calls.
 *
 * Functions (`lib/dos/src/dos_util.S`):
 *   dos_util_console_puts(a0 = cstr) -> a0 = ERR_OK or < 0
 *       Default `puts_fn` sink (`DOS_CONSOLE_PUTS`).
 *   dos_util_yield() -> a0 = ERR_OK
 *       Default `yield_fn` callback (`DOS_SYS_YIELD`).
 *   dos_util_set_busy(a0 = label_cstr_or_0) -> a0 = ERR_OK or < 0
 *       Default `set_busy_fn` callback (`DOS_UI_SET_BUSY_PROMPT`).
 *   dos_util_putc(a0 = ch, a1 = puts_fn) -> a0 = puts_fn return
 *       Prints a single ASCII byte via `puts_fn(cstr)`.
 *   dos_util_print_u32(a0 = value, a1 = puts_fn) -> a0 = puts_fn return
 *       Formats unsigned 32-bit `value` in base 10 and prints via `puts_fn`.
 *   dos_util_err_str(a0 = err_code) -> a0 = cstr
 *       Pure leaf returning a NUL-terminated error message (with trailing '\n')
 *       for BIOS / OAFS / Path / Glob error codes.
 *   dos_util_print_err(a0 = err_code, a1 = puts_fn) -> a0 = puts_fn return
 *       Prints `dos_util_err_str(err_code)` via `puts_fn`.
 *   dos_util_print_no_matches(a0 = raw_pattern, a1 = puts_fn) -> a0 = puts_fn ret
 *       Prints `No matches found for '<raw_pattern>'\n` via `puts_fn`.
 *   dos_util_run_tool(a0 = argc, a1 = argv, a2 = impl_fn) -> a0 = exit_code (0|1)
 *       Standard thin driver for `/dos/bin/*` tools: queries `DOS_GET_CWD`,
 *       opens `DOS_USER_FS_SUPER_LBA`, and calls
 *       `impl_fn(disk, cwd, argc, argv, &dos_util_default_ops)`.
 *   dos_util_walk_to_parent(a0 = disk_ptr, a1 = abs_path,
 *                           a2 = out_parent_dir, a3 = out_leaf_48)
 *       -> a0 = ERR_OK or < 0
 *       Descends intermediate dirs of a normalized absolute path (rejects "/").
 *   dos_util_open_path(a0 = disk_ptr, a1 = abs_path, a2 = out_file)
 *       -> a0 = ERR_OK or < 0, a1 = flags (OAFS_FLAG_*), a2 = file_type
 *       Opens any normalized absolute path (including "/") into `out_file`.
 *   dos_util_mount_and_resolve(a0 = disk_ptr, a1 = raw_path,
 *                              a2 = abs_out_256, a3 = cwd_out_256_or_0)
 *       -> a0 = ERR_OK or < 0
 *       Queries `DOS_GET_CWD`, resolves `raw_path` into `abs_out_256`, and
 *       opens `DOS_USER_FS_SUPER_LBA` into `disk_ptr`.
 *   dos_util_copy_file(a0 = src_file, a1 = dst_file, a2 = yield_fn_or_0)
 *       -> a0 = ERR_OK or < 0
 *       Streams remaining bytes in 512-byte chunks, calling `yield_fn` if != 0.
 *   dos_util_path_basename(a0 = abs_path) -> a0 = ptr to basename
 *       Pure leaf returning substring after the last '/' ("" for "/").
 *   dos_util_path_is_same_or_ancestor(a0 = target_abs, a1 = path_abs)
 *       -> a0 = 1 or 0
 *       Pure leaf: 1 if `target_abs` equals or is an ancestor of `path_abs`.
 *   dos_util_path_same_parent(a0 = abs1, a1 = abs2) -> a0 = 1 or 0
 *       Pure leaf: 1 if two normalized absolute paths share the same parent dir.
 *
 * Image Header Validator (`lib/dos/src/dos_img_hdr.S`):
 *   dos_validate_img_header(a0 = hdr_ptr, a1 = file_size, a2 = is_exe)
 *       -> a0 = DOS_IMG_HDR_* (0..4)
 *       When a0 == DOS_IMG_HDR_OK:
 *         a1 = load_addr, a2 = entry_addr, a3 = payload_size, a4 = crc32
 *       Pure leaf (`hdr_ptr` must be 4-byte aligned, 32-byte header).
 *       Both boot images (`is_exe == 0`, "OA32") and DOS executables
 *       (`is_exe != 0`, "OAEX") allow trailing data (`file_size >= 32 + payload_size`).
 *
 * Command Queue Helpers (`lib/dos/src/dos_cmdq.S`):
 *   dos_cmdq_pop_line(a0 = buf, a1 = len, a2 = out_cmd, a3 = out_cap)
 *       -> a0 = DOS_CMDQ_POP_OK (1) / DOS_CMDQ_POP_EMPTY (0) /
 *               DOS_CMDQ_POP_TOO_LONG (-1),
 *          a1 = next_off (byte offset in `buf` after the consumed line)
 *       Pure leaf: skips blank/whitespace-only lines, strips trailing '\r',
 *       copies first non-empty line into `out_cmd` (NUL-terminated).
 *   dos_cmdq_split_semi(a0 = cmd_cstr, a1 = out_buf, a2 = out_cap)
 *       -> a0 = DOS_CMDQ_SPLIT_SINGLE (0) / DOS_CMDQ_SPLIT_EMPTY (1) /
 *               DOS_CMDQ_SPLIT_MULTI (2) / DOS_CMDQ_SPLIT_TOO_LONG (-1),
 *          a1 = out_len (bytes written to `out_buf` when a0 == MULTI, else 0)
 *       Pure leaf: quote-aware split on unquoted ';' (respecting '\"' and '\\'
 *       inside double quotes), trimming spaces/tabs around each segment and
 *       emitting '\n'-terminated lines into `out_buf`.
 *
 * Packed `argv` Arena & `user_sp` Builder (`lib/dos/src/dos_argv_pack.S`):
 *   dos_argv_pack(a0 = src_ptrs, a1 = argc, a2 = stack_top, a3 = min_addr)
 *       -> a0 = ERR_OK (0) or ERR_INVALID_ARG (-2)
 *       When a0 == ERR_OK:
 *         a1 = argv_table (4-byte-aligned char**, NULL-terminated at [argc])
 *         a2 = user_sp    (16-byte-aligned, min_addr <= user_sp <= argv_table)
 *       Pure leaf: overflow-free bounds check; writes zero bytes on failure.
 * ============================================================================
 */

#ifndef OASIS32_DOS_UTIL_H
#define OASIS32_DOS_UTIL_H

/* ----------------------------------------------------------------------------
 * Status Codes Returned by `dos_validate_img_header` (in a0)
 * ---------------------------------------------------------------------------- */
#define DOS_IMG_HDR_OK              0   /* Valid header; a1..a4 populated */
#define DOS_IMG_HDR_BAD_MAGIC       1   /* Magic != "OA32" (boot) or "OAEX" (exe) */
#define DOS_IMG_HDR_BAD_SIZE        2   /* payload_size == 0 or file_size mismatch */
#define DOS_IMG_HDR_BAD_RANGE       3   /* [load_addr, load_addr+payload) out of bounds */
#define DOS_IMG_HDR_BAD_ENTRY       4   /* entry_addr misaligned or out of bounds */

/* ----------------------------------------------------------------------------
 * Status Codes Returned by `dos_cmdq_pop_line` (in a0)
 * ---------------------------------------------------------------------------- */
#define DOS_CMDQ_POP_OK             1   /* Non-empty command line copied to out_cmd */
#define DOS_CMDQ_POP_EMPTY          0   /* Buffer empty or only blank/whitespace lines */
#define DOS_CMDQ_POP_TOO_LONG       (-1)/* First non-empty line >= out_cap bytes */

/* ----------------------------------------------------------------------------
 * Status Codes Returned by `dos_cmdq_split_semi` (in a0)
 * ---------------------------------------------------------------------------- */
#define DOS_CMDQ_SPLIT_SINGLE       0   /* No unquoted ';' found */
#define DOS_CMDQ_SPLIT_EMPTY        1   /* Unquoted ';' found, all segments blank */
#define DOS_CMDQ_SPLIT_MULTI        2   /* >= 1 non-empty '\n'-terminated line written */
#define DOS_CMDQ_SPLIT_TOO_LONG     (-1)/* Output exceeds out_cap bytes */

#endif /* OASIS32_DOS_UTIL_H */
