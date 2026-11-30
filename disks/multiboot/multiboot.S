/*
 * ============================================================================
 * Oasis32 MultiBoot — Multi-Slot SD Disk Switcher (disks/multiboot)
 * ============================================================================
 * Standalone Stage-2 bootable disk launcher that partitions a single SD card
 * into up to 512 fixed-size 512 MiB (1 << 20 = 1,048,576 sectors) virtual disk
 * slots, each hosting an independent "OA32" image.
 *
 * On-Disk Layout (Region 0 = LBA 0..1,048,575):
 *   - LBA 0..N          : Immutable multiboot.oa32 image (CRC-32 preserved)
 *   - LBA 2048          : 1-sector "SWCH" header (magic, version, current_slot)
 *   - LBA 2049..2112    : 64 sectors (32,768 B) = 512 x 64 B NUL-terminated
 *                         slot names (8 entries/sector; "" = <unused>)
 *   - Slot k (0..511)   : LBA ((k + 1) << 20), size (1 << 20) sectors (512 MiB)
 *
 * Launching a slot or serial image copies the position-independent trampoline
 * (trampoline.S) into unused Video RAM (VIDEO_SPRITE_PAT_BASE = 0x2007E440),
 * narrows the SD window via BIOS_SD_NARROW (for slot boot), loads & CRC-32
 * verifies the target image across up to 100% of User SRAM, and jumps cleanly.
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/boot_header.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"
#include "abi/keycodes.h"

/* MultiBoot version (displayed as "MultiBoot v0.1.0") */
#define MB_VER_MAJOR                0
#define MB_VER_MINOR                1
#define MB_VER_PATCH                0

/* On-disk metadata layout */
#define SWCH_MAGIC                  0x48435753  /* "SWCH" little-endian */
#define SWCH_VERSION                1
#define SWCH_HDR_LBA                2048
#define SWCH_TABLE_LBA              2049
#define SWCH_TABLE_SECTORS          64
#define SWCH_MAX_SLOTS              512
#define SWCH_NAME_STRIDE            64
#define SWCH_NAME_MAX_LEN           63
#define SWCH_SLOT_SHIFT             20          /* 1 << 20 = 1,048,576 sectors = 512 MiB */
#define SWCH_SLOT_SECTORS           (1 << SWCH_SLOT_SHIFT)

/* "SWCH" header field offsets */
#define SWCH_HDR_OFF_MAGIC          0x00
#define SWCH_HDR_OFF_VERSION        0x04
#define SWCH_HDR_OFF_CUR_SLOT       0x08

/* Hybrid menu layout (matches internal/bios/src/main.S coordinates) */
#define MB_MENU_VER_COL             12
#define MB_MENU_VER_ROW             14
#define MB_CAPACITY_ROW             22
#define MB_MENU_ITEM_COL            7
#define MB_MENU_ITEM_ROW            39
#define MB_MENU_HILITE_WIDTH        33
#define MB_MENU_ITEM_COUNT          6
#define MB_SLOT_LINE_ROW            32
#define MB_HINT_LINE_ROW            48

/* Trampoline placement in VIDEO_SPRITE_PAT_BASE (0x2007E440..0x2007FFFF) */
#define TRAMP_CODE_BASE             VIDEO_SPRITE_PAT_BASE
#define TRAMP_STACK_TOP             (VIDEO_RAM_BASE + VIDEO_RAM_SIZE) /* 0x20080000 */

/* Misc constants */
#define MB_CRC32_POLY               0xEDB88320
#define MB_SERIAL_TIMEOUT_US        5000000     /* 5 s per-byte idle timeout */
#define MB_ASCII_ESC                0x1B
#define MB_STACK_RESERVE            4096        /* Keep 4 KB stack below USER_STACK_TOP */

/* ============================================================================
 * Entry Point (_start)
 * ============================================================================ */
.section .text.entry, "ax"
.global _start
.type _start, @function
_start:
    /* 1. Zero .bss [__bss_start, __bss_end) per ProgrammersReference.md §3.3 */
    la      t0, __bss_start
    la      t1, __bss_end
1:
    bgeu    t0, t1, 2f
    sw      zero, 0(t0)
    addi    t0, t0, 4
    j       1b
2:
    /* 2. Ensure SD card is seated & initialized */
    li      a7, BIOS_SD_STATUS
    ecall
    andi    t0, a0, SD_STATUS_READY
    bnez    t0, 3f

    li      a7, BIOS_SD_INIT
    ecall
    bltz    a0, mb_fatal_no_sd

3:
    /* 3. Query SD capacity and compute available 512 MiB slots:
     *    slot_count = min(512, floor(total_sectors / 2^20) - 1) */
    li      a7, BIOS_SD_CAPACITY
    ecall
    bltz    a0, mb_fatal_no_sd

    la      t0, mb_total_sectors
    sw      a1, 0(t0)

    srli    t0, a1, SWCH_SLOT_SHIFT     /* total 512 MiB regions */
    li      t1, 2
    bltu    t0, t1, mb_fatal_card_small

    addi    t0, t0, -1                  /* exclude Region 0 (MultiBoot) */
    li      t1, SWCH_MAX_SLOTS
    bleu    t0, t1, 4f
    mv      t0, t1
4:
    la      t1, mb_slot_count
    sw      t0, 0(t1)

    /* 4. Read "SWCH" header at LBA 2048; auto-initialize if absent */
    li      a0, SWCH_HDR_LBA
    la      a1, swch_hdr_buf
    li      a7, BIOS_SD_READ
    ecall
    bltz    a0, mb_fatal_sd_io

    la      t0, swch_hdr_buf
    lw      t1, SWCH_HDR_OFF_MAGIC(t0)
    li      t2, SWCH_MAGIC
    bne     t1, t2, mb_first_boot_init
    lw      t1, SWCH_HDR_OFF_VERSION(t0)
    li      t2, SWCH_VERSION
    bne     t1, t2, mb_first_boot_init

    /* Valid "SWCH" header: load & clamp current_slot, then load 64-sector name table */
    lw      t1, SWCH_HDR_OFF_CUR_SLOT(t0)
    la      t2, mb_slot_count
    lw      t2, 0(t2)
    bltu    t1, t2, 5f
    li      t1, 0
5:
    la      t2, mb_cur_slot
    sw      t1, 0(t2)

    call    mb_load_name_table
    bltz    a0, mb_fatal_sd_io
    j       mb_menu_draw

mb_first_boot_init:
    call    mb_init_table
    bltz    a0, mb_fatal_sd_io
    j       mb_menu_draw

/* ============================================================================
 * Hybrid Graphical / Textual MultiBoot Menu
 * ============================================================================ */
.section .text, "ax"

mb_menu_draw:
    /* Hide cursor, normal attr, clear text, flush keyboard */
    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall
    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall
    li      a7, BIOS_TEXT_CLEAR
    ecall
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

    /* Copy embedded 640x480 background bitmap into VIDEO_FRAMEBUF_BASE */
    la      t0, mb_menu_bg_fb
    li      t1, VIDEO_FRAMEBUF_BASE
    li      t2, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
1:
    lw      t3, 0(t0)
    sw      t3, 0(t1)
    addi    t0, t0, 4
    addi    t1, t1, 4
    bltu    t1, t2, 1b

    /* Draw "MultiBoot v0.1.0" at (MB_MENU_VER_COL, MB_MENU_VER_ROW) */
    li      a0, MB_MENU_VER_COL
    li      a1, MB_MENU_VER_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_mb_version
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Draw capacity/slot stats, menu items, active slot line, and nav hint */
    call    mb_draw_stats
    la      t0, mb_menu_sel
    lw      a0, 0(t0)
    call    mb_draw_menu_items
    call    mb_draw_slot_line

    li      a0, MB_MENU_ITEM_COL
    li      a1, MB_HINT_LINE_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_nav_hint
    li      a7, BIOS_TEXT_PUTS
    ecall

mb_menu_poll:
    li      a7, BIOS_KEYBOARD_READ
    ecall

    /* Act only on key-down events */
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, mb_menu_poll

    andi    t1, a0, KEY_EVENT_CODE_MASK

    /* Allow typematic repeat for Up/Down/PageUp/PageDown */
    li      t0, KEY_UP
    beq     t1, t0, mb_key_up
    li      t0, KEY_DOWN
    beq     t1, t0, mb_key_down
    li      t0, KEY_PAGEUP
    beq     t1, t0, mb_key_pgup
    li      t0, KEY_PAGEDOWN
    beq     t1, t0, mb_key_pgdn

    /* Require fresh (non-repeat) key-down for Enter */
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    bnez    t0, mb_menu_poll

    li      t0, KEY_ENTER
    beq     t1, t0, mb_key_enter
    li      t0, KEY_KP_ENTER
    beq     t1, t0, mb_key_enter
    j       mb_menu_poll

mb_key_up:
    la      t0, mb_menu_sel
    lw      t1, 0(t0)
    addi    t1, t1, -1
    bgez    t1, 1f
    li      t1, MB_MENU_ITEM_COUNT - 1
1:
    sw      t1, 0(t0)
    mv      a0, t1
    call    mb_draw_menu_items
    j       mb_menu_poll

mb_key_down:
    la      t0, mb_menu_sel
    lw      t1, 0(t0)
    addi    t1, t1, 1
    li      t2, MB_MENU_ITEM_COUNT
    blt     t1, t2, 1f
    li      t1, 0
1:
    sw      t1, 0(t0)
    mv      a0, t1
    call    mb_draw_menu_items
    j       mb_menu_poll

mb_key_pgup:
    la      t0, mb_cur_slot
    lw      t1, 0(t0)
    addi    t1, t1, -1
    bgez    t1, 1f
    la      t2, mb_slot_count
    lw      t1, 0(t2)
    addi    t1, t1, -1
1:
    sw      t1, 0(t0)
    call    mb_draw_slot_line
    j       mb_menu_poll

mb_key_pgdn:
    la      t0, mb_cur_slot
    lw      t1, 0(t0)
    addi    t1, t1, 1
    la      t2, mb_slot_count
    lw      t2, 0(t2)
    bltu    t1, t2, 1f
    li      t1, 0
1:
    sw      t1, 0(t0)
    call    mb_draw_slot_line
    j       mb_menu_poll

mb_key_enter:
    la      t0, mb_menu_sel
    lw      t1, 0(t0)
    beqz    t1, mb_act_boot_slot
    li      t0, 1
    beq     t1, t0, mb_act_write_slot
    li      t0, 2
    beq     t1, t0, mb_act_rename_slot
    li      t0, 3
    beq     t1, t0, mb_act_clear_slot
    li      t0, 4
    beq     t1, t0, mb_act_boot_serial
    j       mb_act_init_table

/* ============================================================================
 * Menu Action 0: Boot Active Slot (VRAM Trampoline + BIOS_SD_NARROW)
 * ============================================================================ */
mb_act_boot_slot:
    /* If active slot is known unused (empty name), do nothing without leaving menu */
    la      t0, mb_cur_slot
    lw      s0, 0(t0)                   /* s0 = current_slot */
    la      t1, swch_names
    slli    t2, s0, 6
    add     t1, t1, t2
    lbu     t2, 0(t1)
    beqz    t2, mb_menu_poll

    call    mb_clear_screen

    /* Persist current_slot to LBA 2048 before booting */
    call    mb_save_header
    bltz    a0, boot_slot_sd_err

    /* Read first sector of active slot to validate "OA32" header before
     * handing off to the VRAM trampoline (so invalid slots return to menu). */
    addi    s1, s0, 1
    slli    s1, s1, SWCH_SLOT_SHIFT     /* s1 = slot_base_lba = (slot + 1) << 20 */

    mv      a0, s1
    la      a1, swch_sector_buf
    li      a7, BIOS_SD_READ
    ecall
    bltz    a0, boot_slot_sd_err

    la      a0, swch_sector_buf
    call    mb_validate_header
    bnez    a0, boot_slot_hdr_err

    /* Valid header -> launch VRAM trampoline Mode 0 (SD slot boot + narrow) */
    li      a0, 0
    mv      a1, s1                      /* slot_base_lba */
    li      a2, SWCH_SLOT_SECTORS       /* 1 << 20 sectors */
    j       mb_launch_trampoline

boot_slot_sd_err:
    la      a0, str_err_sd_read
    call    mb_show_error_and_wait
    j       mb_menu_draw

boot_slot_hdr_err:
    la      a0, str_err_not_oa32
    call    mb_show_error_and_wait
    j       mb_menu_draw

/* ============================================================================
 * Menu Action 1: Write Active Slot from Serial
 * ============================================================================ */
mb_act_write_slot:
    call    mb_clear_screen

    la      a0, str_uart_write_slot
    call    mb_dual_puts

    call    mb_serial_drain_rx
    call    mb_serial_wait_first_byte
    bltz    a0, mb_menu_draw            /* ESC cancelled */

    /* Stage full .oa32 image above __bss_end (4-byte aligned) */
    la      s0, __bss_end               /* s0 = staging base (header at +0) */
    sb      a0, 0(s0)

    addi    a0, s0, 1
    li      a1, BOOT_HEADER_SIZE - 1
    call    mb_serial_read_buf
    bnez    a0, write_slot_timeout

    mv      a0, s0
    call    mb_validate_header
    bnez    a0, write_slot_hdr_err

    lw      s1, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)  /* s1 = payload_size */
    lw      s2, BOOT_HEADER_OFF_CRC32(s0)       /* s2 = expected_crc */

    /* Check that 32 + payload_size fits below (USER_STACK_TOP - MB_STACK_RESERVE) */
    li      t0, USER_STACK_TOP - MB_STACK_RESERVE
    sub     t0, t0, s0
    addi    t0, t0, -BOOT_HEADER_SIZE
    bgtu    s1, t0, write_slot_too_big

    /* Receive payload_size raw bytes into s0 + 32 */
    addi    a0, s0, BOOT_HEADER_SIZE
    mv      a1, s1
    call    mb_serial_read_buf
    bnez    a0, write_slot_timeout

    /* Verify IEEE CRC-32 before writing to SD */
    addi    a0, s0, BOOT_HEADER_SIZE
    mv      a1, s1
    call    mb_crc32
    bne     a0, s2, write_slot_crc_err

    la      a0, str_msg_writing_slot
    call    mb_dual_puts

    /* Compute sector_count = ceil((32 + payload_size) / 512) and zero-pad tail */
    addi    t0, s1, BOOT_HEADER_SIZE
    addi    t1, t0, SD_SECTOR_SIZE - 1
    srli    s2, t1, 9                   /* s2 = sector_count */
    slli    t1, s2, 9
    add     t2, s0, t0
    add     t3, s0, t1
1:
    bgeu    t2, t3, 2f
    sb      zero, 0(t2)
    addi    t2, t2, 1
    j       1b
2:
    /* Write sectors to Slot k: base_lba = (mb_cur_slot + 1) << 20 */
    la      t0, mb_cur_slot
    lw      s3, 0(t0)
    addi    s3, s3, 1
    slli    s3, s3, SWCH_SLOT_SHIFT     /* s3 = target LBA */
    li      s4, 0                       /* s4 = sector index */
3:
    bgeu    s4, s2, 4f
    add     a0, s3, s4
    slli    t0, s4, 9
    add     a1, s0, t0
    li      a7, BIOS_SD_WRITE
    ecall
    bltz    a0, write_slot_sd_err
    addi    s4, s4, 1
    j       3b
4:
    la      a0, str_msg_write_ok
    call    mb_dual_puts

    /* Prompt for a non-empty slot name (1..63 chars; pre-fill previous name) */
    li      a0, 0                       /* allow_cancel = 0 */
    li      a1, 1                       /* prefill_existing = 1 */
    call    mb_prompt_slot_name

    /* Save updated name sector & current_slot header to SD */
    la      t0, mb_cur_slot
    lw      a0, 0(t0)
    call    mb_save_name_sector
    bltz    a0, write_slot_sd_err

    call    mb_save_header
    bltz    a0, write_slot_sd_err

    /* Select "Boot active slot" (item 0) when returning to the menu */
    la      t0, mb_menu_sel
    sw      zero, 0(t0)
    j       mb_menu_draw

write_slot_timeout:
    la      a0, str_err_ser_timeout
    call    mb_show_error_and_wait
    j       mb_menu_draw

write_slot_hdr_err:
    la      a0, str_err_bad_header
    call    mb_show_error_and_wait
    j       mb_menu_draw

write_slot_too_big:
    la      a0, str_err_stage_full
    call    mb_show_error_and_wait
    j       mb_menu_draw

write_slot_crc_err:
    la      a0, str_err_crc
    call    mb_show_error_and_wait
    j       mb_menu_draw

write_slot_sd_err:
    la      a0, str_err_sd_write
    call    mb_show_error_and_wait
    j       mb_menu_draw

/* ============================================================================
 * Menu Action 2: Rename Active Slot
 * ============================================================================ */
mb_act_rename_slot:
    call    mb_clear_screen

    la      a0, str_rename_hdr
    li      a7, BIOS_TEXT_PUTS
    ecall
    la      t0, mb_cur_slot
    lw      a0, 0(t0)
    call    mb_text_print_u32_dec
    la      a0, str_nl2
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a0, 1                       /* allow_cancel = 1 (ESC cancels) */
    li      a1, 0                       /* prefill_existing = 0 */
    call    mb_prompt_slot_name
    bnez    a0, mb_menu_draw            /* Cancelled */

    la      t0, mb_cur_slot
    lw      a0, 0(t0)
    call    mb_save_name_sector
    bltz    a0, rename_sd_err
    j       mb_menu_draw

rename_sd_err:
    la      a0, str_err_sd_write
    call    mb_show_error_and_wait
    j       mb_menu_draw

/* ============================================================================
 * Menu Action 3: Clear Active Slot (with Y/N confirmation; no-op if unused)
 * ============================================================================ */
mb_act_clear_slot:
    la      t0, mb_cur_slot
    lw      s0, 0(t0)                   /* s0 = slot index */
    la      t1, swch_names
    slli    t2, s0, 6
    add     s1, t1, t2                  /* s1 = &swch_names[s0] */
    lbu     t2, 0(s1)
    beqz    t2, mb_menu_poll            /* Unused slot -> do nothing */

    call    mb_clear_screen

    la      a0, str_clear_hdr
    li      a7, BIOS_TEXT_PUTS
    ecall
    mv      a0, s0
    call    mb_text_print_u32_dec
    la      a0, str_slot_lparen
    li      a7, BIOS_TEXT_PUTS
    ecall

    mv      a0, s1
    li      a7, BIOS_TEXT_PUTS
    ecall

    la      a0, str_clear_confirm
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
2:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, 2b
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    bnez    t0, 2b

    andi    t0, a0, KEY_EVENT_CODE_MASK
    li      t1, KEY_Y
    bne     t0, t1, mb_menu_draw

    /* Confirmed: zero 64-byte slot name and persist its sector */
    la      t1, swch_names
    slli    t2, s0, 6                   /* slot * 64 */
    add     t1, t1, t2
    addi    t2, t1, SWCH_NAME_STRIDE
3:
    sw      zero, 0(t1)
    addi    t1, t1, 4
    bltu    t1, t2, 3b

    mv      a0, s0
    call    mb_save_name_sector
    bltz    a0, clear_sd_err
    j       mb_menu_draw

clear_sd_err:
    la      a0, str_err_sd_write
    call    mb_show_error_and_wait
    j       mb_menu_draw

/* ============================================================================
 * Menu Action 4: Boot from Serial (Direct to RAM via VRAM Trampoline)
 * ============================================================================ */
mb_act_boot_serial:
    call    mb_clear_screen

    la      a0, str_uart_boot_serial
    call    mb_dual_puts

    call    mb_serial_drain_rx
    call    mb_serial_wait_first_byte
    bltz    a0, mb_menu_draw            /* ESC cancelled */

    la      s0, swch_sector_buf
    sb      a0, 0(s0)

    addi    a0, s0, 1
    li      a1, BOOT_HEADER_SIZE - 1
    call    mb_serial_read_buf
    bnez    a0, boot_ser_timeout

    mv      a0, s0
    call    mb_validate_header
    bnez    a0, boot_ser_hdr_err

    /* Header valid -> hand off immediately to VRAM trampoline Mode 1 so
     * payload_size bytes stream directly into load_addr (up to 100% of User SRAM). */
    li      a0, 1
    lw      a1, BOOT_HEADER_OFF_LOAD_ADDR(s0)
    lw      a2, BOOT_HEADER_OFF_ENTRY_ADDR(s0)
    lw      a3, BOOT_HEADER_OFF_PAYLOAD_SZ(s0)
    lw      a4, BOOT_HEADER_OFF_CRC32(s0)
    j       mb_launch_trampoline

boot_ser_timeout:
    la      a0, str_err_ser_timeout
    call    mb_show_error_and_wait
    j       mb_menu_draw

boot_ser_hdr_err:
    la      a0, str_err_bad_header
    call    mb_show_error_and_wait
    j       mb_menu_draw

/* ============================================================================
 * Menu Action 5: Initialize Switcher Table (with confirmation)
 * ============================================================================ */
mb_act_init_table:
    call    mb_clear_screen

    la      a0, str_init_confirm
    li      a7, BIOS_TEXT_PUTS
    ecall

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
1:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, 1b
    li      t0, KEY_EVENT_REPEAT_BIT
    and     t0, a0, t0
    bnez    t0, 1b

    andi    t0, a0, KEY_EVENT_CODE_MASK
    li      t1, KEY_Y
    bne     t0, t1, mb_menu_draw

    la      a0, str_msg_init_busy
    li      a7, BIOS_TEXT_PUTS
    ecall

    call    mb_init_table
    bltz    a0, init_tbl_sd_err
    j       mb_menu_draw

init_tbl_sd_err:
    la      a0, str_err_sd_write
    call    mb_show_error_and_wait
    j       mb_menu_draw

/* ============================================================================
 * VRAM Trampoline Launcher
 *   Copies [tramp_start, tramp_end) into VIDEO_SPRITE_PAT_BASE (0x2007E440),
 *   executes fence.i, switches sp = TRAMP_STACK_TOP (0x20080000), and jumps
 *   to VIDEO_SPRITE_PAT_BASE preserving a0..a4. Never returns.
 * ============================================================================ */
mb_launch_trampoline:
    /* Copy trampoline word-by-word into VIDEO_SPRITE_PAT_BASE */
    la      t0, tramp_start
    la      t1, tramp_end
    li      t2, TRAMP_CODE_BASE
1:
    bgeu    t0, t1, 2f
    lw      t3, 0(t0)
    sw      t3, 0(t2)
    addi    t0, t0, 4
    addi    t2, t2, 4
    j       1b
2:
    fence.i
    li      sp, TRAMP_STACK_TOP
    li      t0, TRAMP_CODE_BASE
    jr      t0

/* ============================================================================
 * SD Metadata Helpers (Header LBA 2048 & 64-Sector Slot Name Table 2049..2112)
 * ============================================================================ */

/* mb_init_table() -> a0 = ERR_OK or negative error */
.type mb_init_table, @function
mb_init_table:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    /* Zero swch_names (32,768 B) in .bss */
    la      t0, swch_names
    li      t1, SWCH_TABLE_SECTORS * SD_SECTOR_SIZE
    add     t1, t0, t1
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b

    /* Reset current_slot = 0 and write LBA 2048 "SWCH" header */
    la      t0, mb_cur_slot
    sw      zero, 0(t0)
    call    mb_save_header
    bltz    a0, 3f

    /* Write 64 zeroed name sectors (LBA 2049..2112) */
    li      s0, 0
2:
    li      t0, SWCH_TABLE_SECTORS
    bgeu    s0, t0, 4f
    li      t0, SWCH_TABLE_LBA
    add     a0, s0, t0
    la      a1, swch_names              /* Already zeroed */
    li      a7, BIOS_SD_WRITE
    ecall
    bltz    a0, 3f
    addi    s0, s0, 1
    j       2b
4:
    li      a0, ERR_OK
3:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size mb_init_table, . - mb_init_table

/* mb_save_header() -> a0 = ERR_OK or negative error */
.type mb_save_header, @function
mb_save_header:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    la      t0, swch_hdr_buf
    addi    t1, t0, SD_SECTOR_SIZE
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b

    la      t0, swch_hdr_buf
    li      t1, SWCH_MAGIC
    sw      t1, SWCH_HDR_OFF_MAGIC(t0)
    li      t1, SWCH_VERSION
    sw      t1, SWCH_HDR_OFF_VERSION(t0)
    la      t2, mb_cur_slot
    lw      t1, 0(t2)
    sw      t1, SWCH_HDR_OFF_CUR_SLOT(t0)

    li      a0, SWCH_HDR_LBA
    mv      a1, t0
    li      a7, BIOS_SD_WRITE
    ecall

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size mb_save_header, . - mb_save_header

/* mb_load_name_table() -> a0 = ERR_OK or negative error */
.type mb_load_name_table, @function
mb_load_name_table:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    sw      s1, 4(sp)

    li      s0, 0
    la      s1, swch_names
1:
    li      t0, SWCH_TABLE_SECTORS
    bgeu    s0, t0, 2f
    li      t0, SWCH_TABLE_LBA
    add     a0, s0, t0
    mv      a1, s1
    li      a7, BIOS_SD_READ
    ecall
    bltz    a0, 3f
    addi    s1, s1, SD_SECTOR_SIZE
    addi    s0, s0, 1
    j       1b
2:
    li      a0, ERR_OK
3:
    lw      s1, 4(sp)
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size mb_load_name_table, . - mb_load_name_table

/* mb_save_name_sector(a0 = slot_index) -> a0 = ERR_OK or negative error */
.type mb_save_name_sector, @function
mb_save_name_sector:
    addi    sp, sp, -16
    sw      ra, 12(sp)

    srli    t0, a0, 3                   /* sector_idx = slot >> 3 (0..63) */
    slli    t1, t0, 9                   /* byte_off = sector_idx * 512 */
    la      a1, swch_names
    add     a1, a1, t1
    li      t1, SWCH_TABLE_LBA
    add     a0, t0, t1
    li      a7, BIOS_SD_WRITE
    ecall

    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size mb_save_name_sector, . - mb_save_name_sector

/* ============================================================================
 * UI Drawing & Line Editor Helpers
 * ============================================================================ */

/* mb_draw_menu_items(a0 = selected_index [0..MB_MENU_ITEM_COUNT-1]) */
.type mb_draw_menu_items, @function
mb_draw_menu_items:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0
    li      s1, 0
1:
    li      t0, MB_MENU_ITEM_COUNT
    bge     s1, t0, 5f

    li      a0, TEXT_ATTR_NORMAL
    bne     s1, s0, 2f
    li      a0, TEXT_ATTR_REVERSE
2:
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    li      a0, MB_MENU_ITEM_COL - 1
    addi    a1, s1, MB_MENU_ITEM_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    li      a0, ' '
    li      a7, BIOS_TEXT_PUTC
    ecall

    la      t0, mb_menu_item_table
    slli    t1, s1, 2
    add     t0, t0, t1
    lw      s2, 0(t0)
    li      s3, 1
3:
    lbu     a0, 0(s2)
    beqz    a0, 4f
    li      a7, BIOS_TEXT_PUTC
    ecall
    addi    s2, s2, 1
    addi    s3, s3, 1
    j       3b
4:
    li      t0, MB_MENU_HILITE_WIDTH
    bge     s3, t0, 6f
    li      a0, ' '
    li      a7, BIOS_TEXT_PUTC
    ecall
    addi    s3, s3, 1
    j       4b
6:
    addi    s1, s1, 1
    j       1b
5:
    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size mb_draw_menu_items, . - mb_draw_menu_items

/* mb_draw_stats(): Draws Capacity / Total / Used / Free slots at MB_CAPACITY_ROW */
.type mb_draw_stats, @function
mb_draw_stats:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    /* Count used slots (non-empty name in swch_names[0..mb_slot_count-1]) */
    la      t0, mb_slot_count
    lw      s0, 0(t0)                   /* s0 = total_slots */
    li      s1, 0                       /* s1 = used_slots */
    li      t1, 0                       /* i = 0 */
    la      t2, swch_names
1:
    bgeu    t1, s0, 2f
    lbu     t3, 0(t2)
    beqz    t3, 3f
    addi    s1, s1, 1
3:
    addi    t2, t2, SWCH_NAME_STRIDE
    addi    t1, t1, 1
    j       1b
2:
    sub     s2, s0, s1                  /* s2 = free_slots */

    /* Row MB_CAPACITY_ROW + 0: "Capacity: <MB> MB" */
    li      a0, MB_CAPACITY_ROW
    call    mb_clear_stat_row
    li      a0, MB_MENU_ITEM_COL
    li      a1, MB_CAPACITY_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_stat_cap
    li      a7, BIOS_TEXT_PUTS
    ecall
    la      t0, mb_total_sectors
    lw      a0, 0(t0)
    srli    a0, a0, 11                  /* sectors / 2048 = MiB */
    call    mb_text_print_u32_dec
    la      a0, str_stat_mb
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Row MB_CAPACITY_ROW + 1: "Total slots: <total>" */
    li      a0, MB_CAPACITY_ROW + 1
    call    mb_clear_stat_row
    li      a0, MB_MENU_ITEM_COL
    li      a1, MB_CAPACITY_ROW + 1
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_stat_total
    li      a7, BIOS_TEXT_PUTS
    ecall
    mv      a0, s0
    call    mb_text_print_u32_dec

    /* Row MB_CAPACITY_ROW + 2: "Used slots: <used>" */
    li      a0, MB_CAPACITY_ROW + 2
    call    mb_clear_stat_row
    li      a0, MB_MENU_ITEM_COL
    li      a1, MB_CAPACITY_ROW + 2
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_stat_used
    li      a7, BIOS_TEXT_PUTS
    ecall
    mv      a0, s1
    call    mb_text_print_u32_dec

    /* Row MB_CAPACITY_ROW + 3: "Free slots: <free>" */
    li      a0, MB_CAPACITY_ROW + 3
    call    mb_clear_stat_row
    li      a0, MB_MENU_ITEM_COL
    li      a1, MB_CAPACITY_ROW + 3
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    la      a0, str_stat_free
    li      a7, BIOS_TEXT_PUTS
    ecall
    mv      a0, s2
    call    mb_text_print_u32_dec

    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size mb_draw_stats, . - mb_draw_stats

/* mb_clear_stat_row(a0 = row): Clears 32 columns starting at MB_MENU_ITEM_COL */
.type mb_clear_stat_row, @function
mb_clear_stat_row:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      a1, a0
    li      a0, MB_MENU_ITEM_COL
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    li      s0, 32
1:
    beqz    s0, 2f
    li      a0, ' '
    li      a7, BIOS_TEXT_PUTC
    ecall
    addi    s0, s0, -1
    j       1b
2:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size mb_clear_stat_row, . - mb_clear_stat_row

/* mb_draw_slot_line(): Renders "Active slot: <index>" on MB_SLOT_LINE_ROW and
 *   "Name: <name>" on MB_SLOT_LINE_ROW + 1. */
.type mb_draw_slot_line, @function
mb_draw_slot_line:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall

    /* Clear row MB_SLOT_LINE_ROW from col MB_MENU_ITEM_COL..79 */
    li      a0, MB_MENU_ITEM_COL
    li      a1, MB_SLOT_LINE_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    li      s0, VIDEO_TEXT_COLS - MB_MENU_ITEM_COL
1:
    beqz    s0, 2f
    li      a0, ' '
    li      a7, BIOS_TEXT_PUTC
    ecall
    addi    s0, s0, -1
    j       1b
2:
    /* Clear row MB_SLOT_LINE_ROW + 1 from col MB_MENU_ITEM_COL..79 */
    li      a0, MB_MENU_ITEM_COL
    li      a1, MB_SLOT_LINE_ROW + 1
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall
    li      s0, VIDEO_TEXT_COLS - MB_MENU_ITEM_COL
3:
    beqz    s0, 4f
    li      a0, ' '
    li      a7, BIOS_TEXT_PUTC
    ecall
    addi    s0, s0, -1
    j       3b
4:
    /* Row MB_SLOT_LINE_ROW: "Active slot: <index>" */
    li      a0, MB_MENU_ITEM_COL
    li      a1, MB_SLOT_LINE_ROW
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    la      a0, str_slot_prefix
    li      a7, BIOS_TEXT_PUTS
    ecall

    la      t0, mb_cur_slot
    lw      s0, 0(t0)
    mv      a0, s0
    call    mb_text_print_u32_dec

    /* Row MB_SLOT_LINE_ROW + 1: "Name: <name>" (or "<unused>") */
    li      a0, MB_MENU_ITEM_COL
    li      a1, MB_SLOT_LINE_ROW + 1
    li      a7, BIOS_TEXT_SET_CURSOR_POS
    ecall

    la      a0, str_name_prefix
    li      a7, BIOS_TEXT_PUTS
    ecall

    la      t0, swch_names
    slli    t1, s0, 6
    add     a0, t0, t1
    lbu     t2, 0(a0)
    bnez    t2, 5f
    la      a0, str_unused
5:
    li      a7, BIOS_TEXT_PUTS
    ecall

    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size mb_draw_slot_line, . - mb_draw_slot_line

/* ----------------------------------------------------------------------------
 * mb_prompt_slot_name(a0 = allow_cancel, a1 = prefill_existing)
 *   -> a0 = 0 saved, 1 cancelled
 *   Interactive line editor requiring a non-empty name (1..63 printable chars).
 *   When prefill_existing != 0 and swch_names[mb_cur_slot] is non-empty,
 *   pre-fills the edit buffer and display with the existing name so Enter
 *   keeps it or Backspace edits it.
 *   Writes NUL-terminated name into swch_names[mb_cur_slot].
 * ---------------------------------------------------------------------------- */
.type mb_prompt_slot_name, @function
mb_prompt_slot_name:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0                      /* s0 = allow_cancel */
    mv      s3, a1                      /* s3 = prefill_existing */
    la      s1, swch_name_edit_buf      /* s1 = 64-byte temp edit buffer */
    li      s2, 0                       /* s2 = current length (0..63) */

    la      a0, str_enter_name
    li      a7, BIOS_TEXT_PUTS
    ecall
    beqz    s0, 1f
    la      a0, str_esc_cancel_hint
    li      a7, BIOS_TEXT_PUTS
    ecall
1:
    la      a0, str_name_prompt
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Optionally pre-fill edit buffer & display with existing slot name */
    beqz    s3, prefill_done
    la      t0, mb_cur_slot
    lw      t0, 0(t0)
    la      s3, swch_names
    slli    t0, t0, 6
    add     s3, s3, t0                  /* s3 = &swch_names[mb_cur_slot] */
prefill_loop:
    li      t0, SWCH_NAME_MAX_LEN
    bgeu    s2, t0, prefill_done
    add     t0, s3, s2
    lbu     a0, 0(t0)
    beqz    a0, prefill_done
    add     t0, s1, s2
    sb      a0, 0(t0)
    addi    s2, s2, 1
    li      a7, BIOS_TEXT_PUTC
    ecall
    j       prefill_loop
prefill_done:

    /* Enable blinking hardware cursor */
    li      a0, 1
    li      a1, 30
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall

name_edit_loop:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, name_edit_loop

    andi    t1, a0, KEY_EVENT_CODE_MASK
    srli    t2, a0, KEY_EVENT_MOD_SHIFT
    andi    t2, t2, 0xFF

    /* ESC cancels if allow_cancel != 0 */
    li      t0, KEY_ESC
    bne     t1, t0, 2f
    beqz    s0, name_edit_loop
    li      a0, 1
    j       name_edit_done
2:
    /* Enter accepts only if length >= 1 (non-empty) */
    li      t0, KEY_ENTER
    beq     t1, t0, name_try_accept
    li      t0, KEY_KP_ENTER
    beq     t1, t0, name_try_accept

    /* Backspace deletes last char */
    li      t0, KEY_BACKSPACE
    bne     t1, t0, 3f
    beqz    s2, name_edit_loop
    addi    s2, s2, -1
    li      a0, '\b'
    li      a7, BIOS_TEXT_PUTC
    ecall
    li      a0, ' '
    li      a7, BIOS_TEXT_PUTC
    ecall
    li      a0, '\b'
    li      a7, BIOS_TEXT_PUTC
    ecall
    j       name_edit_loop
3:
    /* Printable ASCII via BIOS_KEYBOARD_KEYCODE_TO_ASCII */
    li      t0, SWCH_NAME_MAX_LEN
    bgeu    s2, t0, name_edit_loop

    mv      a0, t1
    mv      a1, t2
    li      a7, BIOS_KEYBOARD_KEYCODE_TO_ASCII
    ecall
    beqz    a0, name_edit_loop

    add     t0, s1, s2
    sb      a0, 0(t0)
    addi    s2, s2, 1
    li      a7, BIOS_TEXT_PUTC
    ecall
    j       name_edit_loop

name_try_accept:
    beqz    s2, name_edit_loop          /* Reject empty name */

    /* Copy s1[0..s2-1] + NUL padding into swch_names[mb_cur_slot] */
    la      t0, mb_cur_slot
    lw      t0, 0(t0)
    la      t1, swch_names
    slli    t0, t0, 6
    add     t1, t1, t0                  /* dst = &swch_names[cur_slot] */
    li      t2, 0
4:
    li      t3, SWCH_NAME_STRIDE
    bgeu    t2, t3, 6f
    li      t4, 0
    bgeu    t2, s2, 5f
    add     t3, s1, t2
    lbu     t4, 0(t3)
5:
    add     t3, t1, t2
    sb      t4, 0(t3)
    addi    t2, t2, 1
    j       4b
6:
    li      a0, 0

name_edit_done:
    mv      s3, a0
    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall
    mv      a0, s3

    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size mb_prompt_slot_name, . - mb_prompt_slot_name

/* ============================================================================
 * Validation, CRC-32, Serial & Utility Helpers
 * ============================================================================ */

/* mb_validate_header(a0 = hdr_ptr) -> a0 = 0 if valid "OA32", nonzero else */
.type mb_validate_header, @function
mb_validate_header:
    lw      t0, BOOT_HEADER_OFF_MAGIC(a0)
    li      t1, BOOT_HEADER_MAGIC
    bne     t0, t1, 1f

    lw      t2, BOOT_HEADER_OFF_PAYLOAD_SZ(a0)
    beqz    t2, 1f

    lw      t0, BOOT_HEADER_OFF_LOAD_ADDR(a0)
    li      t1, USER_RAM_BASE
    bltu    t0, t1, 1f
    li      t3, USER_STACK_TOP
    bgeu    t0, t3, 1f
    sub     t4, t3, t0
    bgtu    t2, t4, 1f

    lw      t0, BOOT_HEADER_OFF_ENTRY_ADDR(a0)
    bltu    t0, t1, 1f
    bgeu    t0, t3, 1f
    andi    t4, t0, 1
    bnez    t4, 1f

    li      a0, 0
    ret
1:
    li      a0, 1
    ret
.size mb_validate_header, . - mb_validate_header

/* mb_crc32(a0 = buf_ptr, a1 = len) -> a0 = IEEE 802.3 CRC-32 */
.type mb_crc32, @function
mb_crc32:
    li      t0, -1
    li      t2, MB_CRC32_POLY
    beqz    a1, 3f
1:
    lbu     t1, 0(a0)
    xor     t0, t0, t1
    li      t3, 8
2:
    andi    t4, t0, 1
    srli    t0, t0, 1
    neg     t4, t4
    and     t4, t4, t2
    xor     t0, t0, t4
    addi    t3, t3, -1
    bnez    t3, 2b
    addi    a0, a0, 1
    addi    a1, a1, -1
    bnez    a1, 1b
3:
    not     a0, t0
    ret
.size mb_crc32, . - mb_crc32

.type mb_serial_drain_rx, @function
mb_serial_drain_rx:
1:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bgez    a0, 1b
    ret
.size mb_serial_drain_rx, . - mb_serial_drain_rx

/* mb_serial_wait_first_byte() -> a0 = byte (0..255) or -1 on ESC cancel */
.type mb_serial_wait_first_byte, @function
mb_serial_wait_first_byte:
1:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bltz    a0, 2f
    li      t0, MB_ASCII_ESC
    beq     a0, t0, 3f
    ret
2:
    li      a7, BIOS_KEYBOARD_TRY_READ
    ecall
    bltz    a0, 1b
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, 1b
    andi    t1, a0, KEY_EVENT_CODE_MASK
    li      t0, KEY_ESC
    bne     t1, t0, 1b
3:
    li      a0, -1
    ret
.size mb_serial_wait_first_byte, . - mb_serial_wait_first_byte

/* mb_serial_read_buf(a0 = dst, a1 = count) -> a0 = 0 OK, -1 timeout */
.type mb_serial_read_buf, @function
mb_serial_read_buf:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    sw      s1, 20(sp)
    sw      s2, 16(sp)
    sw      s3, 12(sp)

    mv      s0, a0
    mv      s1, a1
    li      s3, MB_SERIAL_TIMEOUT_US
1:
    beqz    s1, 4f
    li      a7, BIOS_TIME_US
    ecall
    mv      s2, a0
2:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bgez    a0, 3f
    li      a7, BIOS_TIME_US
    ecall
    sub     t0, a0, s2
    bltu    t0, s3, 2b
    li      a0, -1
    j       5f
3:
    sb      a0, 0(s0)
    addi    s0, s0, 1
    addi    s1, s1, -1
    j       1b
4:
    li      a0, 0
5:
    lw      s3, 12(sp)
    lw      s2, 16(sp)
    lw      s1, 20(sp)
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size mb_serial_read_buf, . - mb_serial_read_buf

.type mb_clear_screen, @function
mb_clear_screen:
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
1:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 1b

    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall
    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall
    li      a7, BIOS_TEXT_CLEAR
    ecall
    ret
.size mb_clear_screen, . - mb_clear_screen

/* mb_dual_puts(a0 = cstr_ptr): prints to both DVI and UART0 */
.type mb_dual_puts, @function
mb_dual_puts:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    sw      s0, 8(sp)
    mv      s0, a0

    li      a7, BIOS_TEXT_PUTS
    ecall
1:
    lbu     a0, 0(s0)
    beqz    a0, 2f
    li      a7, BIOS_SERIAL_WRITE
    ecall
    addi    s0, s0, 1
    j       1b
2:
    lw      s0, 8(sp)
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size mb_dual_puts, . - mb_dual_puts

/* mb_text_print_u32_dec(a0 = unsigned int): prints decimal via BIOS_TEXT_PUTC */
.type mb_text_print_u32_dec, @function
mb_text_print_u32_dec:
    addi    sp, sp, -32
    sw      ra, 28(sp)
    sw      s0, 24(sp)
    /* 0(sp)..11(sp) = reversed ASCII digits */
    li      t0, 0
    li      t1, 10
    bnez    a0, 1f
    li      a0, '0'
    li      a7, BIOS_TEXT_PUTC
    ecall
    j       3f
1:
    beqz    a0, 2f
    remu    t2, a0, t1
    divu    a0, a0, t1
    addi    t2, t2, '0'
    add     t3, sp, t0
    sb      t2, 0(t3)
    addi    t0, t0, 1
    j       1b
2:
    mv      s0, t0
4:
    beqz    s0, 3f
    addi    s0, s0, -1
    add     t3, sp, s0
    lbu     a0, 0(t3)
    li      a7, BIOS_TEXT_PUTC
    ecall
    j       4b
3:
    lw      s0, 24(sp)
    lw      ra, 28(sp)
    addi    sp, sp, 32
    ret
.size mb_text_print_u32_dec, . - mb_text_print_u32_dec

/* mb_show_error_and_wait(a0 = msg_ptr): shows error, waits for key press */
.type mb_show_error_and_wait, @function
mb_show_error_and_wait:
    addi    sp, sp, -16
    sw      ra, 12(sp)
    call    mb_dual_puts
    la      a0, str_press_key
    li      a7, BIOS_TEXT_PUTS
    ecall
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
1:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, 1b
    lw      ra, 12(sp)
    addi    sp, sp, 16
    ret
.size mb_show_error_and_wait, . - mb_show_error_and_wait

/* Fatal startup errors (no SD card / card too small / SD I/O) -> reboot on key */
mb_fatal_no_sd:
    la      a0, str_err_no_sd
    j       mb_fatal_halt

mb_fatal_card_small:
    la      a0, str_err_card_small
    j       mb_fatal_halt

mb_fatal_sd_io:
    la      a0, str_err_sd_read

mb_fatal_halt:
    mv      s0, a0
    call    mb_clear_screen
    li      a0, LED_RED
    li      a1, 1
    li      a7, BIOS_LED_WRITE
    ecall
    mv      a0, s0
    call    mb_dual_puts
    la      a0, str_press_reboot
    li      a7, BIOS_TEXT_PUTS
    ecall
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
1:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, 1b
    li      a7, BIOS_SYS_REBOOT
    ecall
2:
    j       2b

/* ============================================================================
 * Read-Only Data
 * ============================================================================ */
.section .rodata, "a"
.balign 4

mb_menu_item_table:
    .word   str_item_0
    .word   str_item_1
    .word   str_item_2
    .word   str_item_3
    .word   str_item_4
    .word   str_item_5

str_mb_version:         .asciz "MultiBoot v0.1.0"
str_item_0:             .asciz "Boot active slot"
str_item_1:             .asciz "Write active slot from serial"
str_item_2:             .asciz "Rename active slot"
str_item_3:             .asciz "Clear active slot"
str_item_4:             .asciz "Boot from serial"
str_item_5:             .asciz "Initialize MultiBoot disk"
str_stat_cap:           .asciz "Capacity: "
str_stat_mb:            .asciz " MB"
str_stat_total:         .asciz "Total 512MB slots: "
str_stat_used:          .asciz "Used slots: "
str_stat_free:          .asciz "Free slots: "
str_slot_prefix:        .asciz "Active slot: "
str_name_prefix:        .asciz "Name: "
str_slot_lparen:        .asciz " ("
str_unused:             .asciz "<unused>"
str_nav_hint:           .asciz "Up/Down: Menu   PgUp/PgDn: Slot   Enter: Select"

str_uart_boot_serial:   .asciz "Boot from serial: Transmit .oa32 file to boot (ESC to cancel)\r\n"
str_uart_write_slot:    .asciz "Write slot from serial: Transmit .oa32 file to write (ESC to cancel)\r\n"
str_msg_writing_slot:   .asciz "CRC-32 verified. Writing slot to SD card...\r\n"
str_msg_write_ok:       .asciz "Slot write complete.\r\n\n"
str_rename_hdr:         .asciz "Rename Slot "
str_clear_hdr:          .asciz "Clear Slot "
str_clear_confirm:      .asciz ")\n\nAre you sure? Press Y to confirm, any other key to cancel.\n"
str_nl2:                .asciz "\n\n"
str_enter_name:         .asciz "Enter slot name (1-63 chars, Enter to save)"
str_esc_cancel_hint:    .asciz ", ESC to cancel"
str_name_prompt:        .asciz ":\n> "
str_init_confirm:       .asciz "Initialize MultiBoot Disk\n\nWARNING: This will erase all 512 slot names and reset\nthe selected slot to 0. (Slot disk data is not erased.)\n\nAre you sure? Press Y to confirm, any other key to cancel.\n"
str_msg_init_busy:      .asciz "\nInitializing table on SD card...\n"

str_err_no_sd:          .asciz "MultiBoot ERROR: No SD card detected or init failed.\r\n"
str_err_card_small:     .asciz "MultiBoot ERROR: SD card too small (requires >= 1 GiB).\r\n"
str_err_sd_read:        .asciz "MultiBoot ERROR: SD card read failed.\r\n"
str_err_sd_write:       .asciz "MultiBoot ERROR: SD card write failed.\r\n"
str_err_not_oa32:       .asciz "MultiBoot ERROR: Active slot does not contain a valid OA32 image.\r\n"
str_err_bad_header:     .asciz "MultiBoot ERROR: Invalid OA32 header.\r\n"
str_err_ser_timeout:    .asciz "MultiBoot ERROR: Serial transfer timed out.\r\n"
str_err_stage_full:     .asciz "MultiBoot ERROR: Image too large for serial staging buffer.\r\n"
str_err_crc:            .asciz "MultiBoot ERROR: CRC-32 checksum mismatch.\r\n"
str_press_key:          .asciz "\nPress any key to return to menu...\n"
str_press_reboot:       .asciz "\nPress any key to reboot...\n"

/* ============================================================================
 * Uninitialized RAM (.bss — zeroed by _start)
 * ============================================================================ */
.section .bss, "aw", @nobits
.balign 4

mb_total_sectors:       .space 4
mb_slot_count:          .space 4
mb_cur_slot:            .space 4
mb_menu_sel:            .space 4
swch_name_edit_buf:     .space SWCH_NAME_STRIDE
swch_hdr_buf:           .space SD_SECTOR_SIZE
swch_sector_buf:        .space SD_SECTOR_SIZE
swch_names:             .space (SWCH_TABLE_SECTORS * SD_SECTOR_SIZE) /* 32,768 B */
