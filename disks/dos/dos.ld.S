/*
 * ============================================================================
 * Oasis32 DOS — Resident Kernel Linker Script Template (64 KB Ceiling)
 * ============================================================================
 * Preprocessed at build time via `gcc -E -P -x c` with `include/`,
 * `lib/dos/include/`, and `disks/dos/` on the include path so all bounds come
 * strictly from `abi/memory_map.h`, `abi/boot_header.h`, `dos_abi.h`, and
 * `dos_defs.h`.
 *
 * Layout (same boot header trick as `include/ld/boot_image.ld.S`, constrained
 * to the 64 KB resident DOS RAM window [USER_RAM_BASE, DOS_EXE_RAM_BASE)):
 *   - `.boot_header` at LMA (USER_RAM_BASE - 32) = 0x1FFFFFE0
 *   - `.text`/`.rodata`/`.data`/`.bss` in `DOS_RAM` [0x20000000, 0x20010000)
 *   - Private DOS OS stack grows downward from `__stack_top = DOS_EXE_RAM_BASE`
 *   - Link-time ASSERT enforces at least `DOS_MIN_STACK_SIZE` (4 KB) headroom
 *
 * Reference: docs/helpfiles/memmap.txt, docs/helpfiles/boot-format.txt
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/boot_header.h"
#include "dos_abi.h"
#include "dos_defs.h"

MEMORY
{
    BOOT_HDR (r)  : ORIGIN = (USER_RAM_BASE - BOOT_HEADER_SIZE), LENGTH = BOOT_HEADER_SIZE
    DOS_RAM (rwx) : ORIGIN = USER_RAM_BASE, LENGTH = (DOS_EXE_RAM_BASE - USER_RAM_BASE)
}

ENTRY(_start)

SECTIONS
{
    /* Packed 32-byte Boot Image Header (emitted at file offset 0) */
    .boot_header :
    {
        LONG(BOOT_HEADER_MAGIC);                /* +0x00: "OA32" (0x3233414F) */
        LONG(__payload_start);                  /* +0x04: load_addr           */
        LONG(_start);                           /* +0x08: entry_addr          */
        LONG(__payload_end - __payload_start);  /* +0x0C: payload_size        */
        LONG(0);                                /* +0x10: crc32 (patched)     */
        LONG(0);                                /* +0x14: reserved[0..3]      */
        LONG(0);                                /* +0x18: reserved[4..7]      */
        LONG(0);                                /* +0x1C: reserved[8..11]     */
    } > BOOT_HDR

    /* Resident DOS kernel payload (executed at USER_RAM_BASE) */
    .text :
    {
        __payload_start = .;
        KEEP(*(.text.entry))
        *(.text .text.*)
        . = ALIGN(4);
    } > DOS_RAM

    .rodata :
    {
        *(.rodata .rodata.*)
        *(.srodata .srodata.*)
        . = ALIGN(4);
    } > DOS_RAM

    .data :
    {
        *(.data .data.*)
        *(.sdata .sdata.*)
        . = ALIGN(4);
        __payload_end = .;
    } > DOS_RAM

    .bss (NOLOAD) :
    {
        . = ALIGN(4);
        __bss_start = .;
        *(.bss .bss.*)
        *(.sbss .sbss.*)
        *(COMMON)
        . = ALIGN(4);
        __bss_end = .;
    } > DOS_RAM

    __payload_size   = __payload_end - __payload_start;
    __stack_top      = DOS_EXE_RAM_BASE;
    __min_stack_size = DOS_MIN_STACK_SIZE;

    ASSERT(__bss_end + DOS_MIN_STACK_SIZE <= DOS_EXE_RAM_BASE,
           "Oasis32 DOS exceeded 64 KB resident RAM ceiling (less than DOS_MIN_STACK_SIZE stack headroom before DOS_EXE_RAM_BASE)")
}
