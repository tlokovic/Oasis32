/*
 * ============================================================================
 * Oasis32 DOS Public ABI — Hosted "OAEX" Executable Linker Script Template
 * ============================================================================
 * Preprocessed at build time via `gcc -E -P -x c` with `include/` and
 * `lib/dos/include/` on the include path so Transient Program Area bounds and
 * "OAEX" header constants come strictly from `abi/memory_map.h` and `dos_abi.h`.
 *
 * Layout (structurally identical to `include/ld/sd_payload.ld.S`):
 *   - `.oaex_header` is placed at LMA (OAEX_RAM_BASE - 32) = 0x2000FFE0 so
 *     `objcopy -Obinary` emits the 32-byte packed "OAEX" header immediately
 *     followed (with zero padding) by the raw payload starting at offset 32.
 *   - The `crc32` word at +0x10 is emitted as 0 by the linker and patched
 *     post-build by `cmake/patch_oa32_crc.py` inside `oasis32_add_dos_executable`.
 *   - `.text`/`.rodata`/`.data`/`.bss` are linked directly at OAEX_RAM_BASE
 *     (0x20010000); `_start` owns zeroing `[__bss_start, __bss_end)` if it
 *     uses `NOLOAD` `.bss`.
 *
 * Reference: docs/DOS.md §2 & §4.2
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "dos_abi.h"

MEMORY
{
    OAEX_HDR (r)   : ORIGIN = (OAEX_RAM_BASE - OAEX_HEADER_SIZE), LENGTH = OAEX_HEADER_SIZE
    OAEX_RAM (rwx) : ORIGIN = OAEX_RAM_BASE, LENGTH = OAEX_RAM_SIZE
}

ENTRY(_start)

SECTIONS
{
    /* Packed 32-byte "OAEX" Executable Header (emitted at file offset 0) */
    .oaex_header :
    {
        LONG(OAEX_HEADER_MAGIC);                /* +0x00: "OAEX" (0x5845414F) */
        LONG(__payload_start);                  /* +0x04: load_addr           */
        LONG(_start);                           /* +0x08: entry_addr          */
        LONG(__payload_end - __payload_start);  /* +0x0C: payload_size        */
        LONG(0);                                /* +0x10: crc32 (patched)     */
        LONG(0);                                /* +0x14: reserved[0..3]      */
        LONG(0);                                /* +0x18: reserved[4..7]      */
        LONG(0);                                /* +0x1C: reserved[8..11]     */
    } > OAEX_HDR

    /* Hosted executable payload (emitted at file offset 32, loaded at OAEX_RAM_BASE) */
    .text :
    {
        __payload_start = .;
        KEEP(*(.text.entry))
        *(.text .text.*)
        . = ALIGN(4);
    } > OAEX_RAM

    .rodata :
    {
        *(.rodata .rodata.*)
        *(.srodata .srodata.*)
        . = ALIGN(4);
    } > OAEX_RAM

    .data :
    {
        *(.data .data.*)
        *(.sdata .sdata.*)
        . = ALIGN(4);
        __payload_end = .;
    } > OAEX_RAM

    .bss (NOLOAD) :
    {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss .bss.*)
        *(.sbss .sbss.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > OAEX_RAM

    __payload_size = __payload_end - __payload_start;
    __stack_top    = USER_STACK_TOP;
}
