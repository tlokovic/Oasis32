/*
 * ============================================================================
 * Oasis32 MultiBoot — Position-Independent VRAM Loader Trampoline
 * ============================================================================
 * Copied into unused Video RAM (VIDEO_SPRITE_PAT_BASE = 0x2007E440) before
 * execution so MultiBoot can overwrite 100% of User SRAM (0x20000000-0x20071FFF)
 * without self-corruption.
 *
 * SPRITE_PAT Layout (7,104 B = 0x2007E440..0x2007FFFF):
 *   0x2007E440..0x2007F3FF (4,032 B): Trampoline code & error strings
 *   0x2007F400..0x2007F5FF (  512 B): TRAMP_SECTOR_BUF (SD staging sector)
 *   0x2007F600..0x2007FFFF (2,560 B): Temporary trampoline stack (sp=0x20080000)
 *
 * STRICT POSITION-INDEPENDENCE RULE:
 *   Every branch, call, and `la` inside [tramp_start, tramp_end) MUST target
 *   symbols defined inside this file only (pure PC-relative addressing).
 *
 * Entry ABI (jumped to at VIDEO_SPRITE_PAT_BASE with sp = 0x20080000):
 *   Mode 0 (SD Slot Boot):
 *     a0 = 0
 *     a1 = slot_base_lba   (e.g., (slot + 1) << 20)
 *     a2 = slot_sectors    (1 << 20 = 1,048,576 sectors)
 *   Mode 1 (Direct Serial Boot — 32-byte header already validated):
 *     a0 = 1
 *     a1 = load_addr
 *     a2 = entry_addr
 *     a3 = payload_size
 *     a4 = expected_crc
 * ============================================================================
 */

#include "abi/memory_map.h"
#include "abi/boot_header.h"
#include "abi/bios_abi.h"
#include "abi/devices.h"

#define TRAMP_SECTOR_BUF            0x2007F400
#define TRAMP_CRC32_POLY            0xEDB88320
#define TRAMP_SERIAL_TIMEOUT_US     5000000     /* 5 s per-byte idle timeout */

.section .text.trampoline, "ax"
.balign 4

.global tramp_start
.type tramp_start, @function
tramp_start:
    bnez    a0, tramp_mode_serial

    /* ========================================================================
     * Mode 0: SD Slot Boot (with monotonic BIOS_SD_NARROW slot isolation)
     *   a1 = slot_base_lba, a2 = slot_sectors
     * ======================================================================== */
    mv      a0, a1
    mv      a1, a2
    li      a7, BIOS_SD_NARROW
    ecall
    bltz    a0, tramp_err_narrow

    /* Read LBA 0 of the narrowed slot into TRAMP_SECTOR_BUF */
    li      a0, 0
    li      a1, TRAMP_SECTOR_BUF
    li      a7, BIOS_SD_READ
    ecall
    bltz    a0, tramp_err_sd_read

    li      t0, TRAMP_SECTOR_BUF
    lw      s0, BOOT_HEADER_OFF_LOAD_ADDR(t0)   /* s0 = load_addr */
    lw      s1, BOOT_HEADER_OFF_ENTRY_ADDR(t0)  /* s1 = entry_addr */
    lw      s2, BOOT_HEADER_OFF_PAYLOAD_SZ(t0)  /* s2 = payload_size */
    lw      s3, BOOT_HEADER_OFF_CRC32(t0)       /* s3 = expected_crc */

    /* Copy first min(480, payload_size) bytes from TRAMP_SECTOR_BUF + 32 -> load_addr */
    li      t1, BOOT_HEADER_LBA0_PAYLOAD_MAX
    mv      t2, s2
    ble     t2, t1, 1f
    mv      t2, t1                              /* t2 = first_chunk */
1:
    addi    t3, t0, BOOT_HEADER_SIZE            /* src */
    mv      t4, s0                              /* dst */
    mv      t5, t2                              /* count */
2:
    beqz    t5, 3f
    lbu     t6, 0(t3)
    sb      t6, 0(t4)
    addi    t3, t3, 1
    addi    t4, t4, 1
    addi    t5, t5, -1
    j       2b
3:
    sub     s4, s2, t2                          /* s4 = remaining bytes */
    add     s5, s0, t2                          /* s5 = next dst ptr */
    li      s6, 1                               /* s6 = next slot LBA */

tramp_sd_loop:
    beqz    s4, tramp_verify_crc
    li      t0, SD_SECTOR_SIZE
    bltu    s4, t0, tramp_sd_tail

    /* Full 512-byte sector directly into User SRAM dst */
    mv      a0, s6
    mv      a1, s5
    li      a7, BIOS_SD_READ
    ecall
    bltz    a0, tramp_err_sd_read

    addi    s5, s5, SD_SECTOR_SIZE
    addi    s4, s4, -SD_SECTOR_SIZE
    addi    s6, s6, 1
    j       tramp_sd_loop

tramp_sd_tail:
    /* Final partial sector (< 512 B): read into TRAMP_SECTOR_BUF, copy s4 bytes */
    mv      a0, s6
    li      a1, TRAMP_SECTOR_BUF
    li      a7, BIOS_SD_READ
    ecall
    bltz    a0, tramp_err_sd_read

    li      t0, TRAMP_SECTOR_BUF
    mv      t1, s5
    mv      t2, s4
4:
    beqz    t2, tramp_verify_crc
    lbu     t3, 0(t0)
    sb      t3, 0(t1)
    addi    t0, t0, 1
    addi    t1, t1, 1
    addi    t2, t2, -1
    j       4b

    /* ========================================================================
     * Mode 1: Direct Serial Boot (header already received & validated)
     *   a1 = load_addr, a2 = entry_addr, a3 = payload_size, a4 = expected_crc
     * ======================================================================== */
tramp_mode_serial:
    mv      s0, a1                              /* s0 = load_addr */
    mv      s1, a2                              /* s1 = entry_addr */
    mv      s2, a3                              /* s2 = payload_size */
    mv      s3, a4                              /* s3 = expected_crc */

    mv      s4, s0                              /* s4 = dst ptr */
    mv      s5, s2                              /* s5 = remaining bytes */
    li      s6, TRAMP_SERIAL_TIMEOUT_US

tramp_ser_byte:
    beqz    s5, tramp_verify_crc
    li      a7, BIOS_TIME_US
    ecall
    mv      s7, a0                              /* s7 = byte start_us */
5:
    li      a7, BIOS_SERIAL_TRY_READ
    ecall
    bgez    a0, 6f

    li      a7, BIOS_TIME_US
    ecall
    sub     t0, a0, s7
    bltu    t0, s6, 5b
    j       tramp_err_serial_timeout
6:
    sb      a0, 0(s4)
    addi    s4, s4, 1
    addi    s5, s5, -1
    j       tramp_ser_byte

    /* ========================================================================
     * IEEE 802.3 CRC-32 Verification over [s0, s0 + s2)
     * ======================================================================== */
tramp_verify_crc:
    li      t0, -1                              /* crc = 0xFFFFFFFF */
    li      t2, TRAMP_CRC32_POLY
    mv      t5, s0
    mv      t6, s2
    beqz    t6, 9f
7:
    lbu     t1, 0(t5)
    xor     t0, t0, t1
    li      t3, 8
8:
    andi    t4, t0, 1
    srli    t0, t0, 1
    neg     t4, t4
    and     t4, t4, t2
    xor     t0, t0, t4
    addi    t3, t3, -1
    bnez    t3, 8b

    addi    t5, t5, 1
    addi    t6, t6, -1
    bnez    t6, 7b
9:
    not     t0, t0
    bne     t0, s3, tramp_err_crc

    /* ========================================================================
     * Clean Peripheral & Video Handoff (ProgrammersReference.md §3.3)
     * ======================================================================== */
    li      a0, AUDIO_FREQ_OFF
    li      a7, BIOS_AUDIO_TONE
    ecall

    li      a0, LED_RED
    li      a1, 0
    li      a7, BIOS_LED_WRITE
    ecall
    li      a0, LED_GREEN
    li      a1, 0
    li      a7, BIOS_LED_WRITE
    ecall
    li      a0, LED_BLUE
    li      a1, 0
    li      a7, BIOS_LED_WRITE
    ecall

    li      a0, 0
    li      a7, BIOS_SYS_SET_OS_ECALL_HANDLER
    ecall

    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
    li      a7, BIOS_MOUSE_POS_FLUSH
    ecall
    li      a7, BIOS_MOUSE_BUTTON_FLUSH
    ecall
    li      a0, 320
    li      a1, 240
    li      a7, BIOS_MOUSE_SET_POS
    ecall
    li      a0, 500
    li      a1, 50
    li      a7, BIOS_KEYBOARD_SET_REPEAT
    ecall

    li      a0, 0
    li      a1, 0
    li      a7, BIOS_TEXT_SET_CURSOR_STATE
    ecall
    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall
    li      a7, BIOS_TEXT_CLEAR
    ecall

    /* Zero FRAMEBUF (38,400 B) */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
10:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 10b

    /* Zero VIDEO_CTRL and SPRITE_OAM (0x2007E380..0x2007E43F) */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_SPRITE_PAT_BASE
11:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 11b

    /* Restore default VIDEO_CTRL (LATCH_OAM = 1, all 4 layers enabled) */
    li      t0, VIDEO_CTRL_BASE
    li      t1, VIDEO_CTRL_LATCH_OAM_BIT
    sw      t1, VIDEO_CTRL_FLAGS_OFF(t0)

    /* Reload default CP437 8x8 font */
    li      a7, BIOS_VIDEO_RESET_FONT
    ecall

    /* Synchronize instruction fetch, set User SRAM stack, and jump to payload */
    fence.i
    li      sp, USER_STACK_TOP
    jr      s1

    /* ========================================================================
     * Trampoline Fatal Error Handler (User SRAM may already be overwritten)
     * ======================================================================== */
tramp_err_narrow:
    la      a0, str_tramp_narrow
    j       tramp_fatal

tramp_err_sd_read:
    la      a0, str_tramp_sd_read
    j       tramp_fatal

tramp_err_serial_timeout:
    la      a0, str_tramp_ser_to
    j       tramp_fatal

tramp_err_crc:
    la      a0, str_tramp_crc

tramp_fatal:
    mv      s0, a0

    li      a0, LED_RED
    li      a1, 1
    li      a7, BIOS_LED_WRITE
    ecall

    li      a0, TEXT_ATTR_NORMAL
    li      a7, BIOS_TEXT_SET_ATTR
    ecall
    li      a7, BIOS_TEXT_CLEAR
    ecall

    /* Zero FRAMEBUF so error text is crisp */
    li      t0, VIDEO_FRAMEBUF_BASE
    li      t1, VIDEO_FRAMEBUF_BASE + VIDEO_FRAMEBUF_SIZE
12:
    sw      zero, 0(t0)
    addi    t0, t0, 4
    bltu    t0, t1, 12b

    /* Print error message to DVI (BIOS_TEXT_PUTS accepts Video RAM pointers!) */
    mv      a0, s0
    li      a7, BIOS_TEXT_PUTS
    ecall
    la      a0, str_tramp_reboot
    li      a7, BIOS_TEXT_PUTS
    ecall

    /* Mirror error message to UART0 */
    mv      t0, s0
13:
    lbu     a0, 0(t0)
    beqz    a0, 14f
    li      a7, BIOS_SERIAL_WRITE
    ecall
    addi    t0, t0, 1
    j       13b
14:
    /* Wait for any key press, then reboot */
    li      a7, BIOS_KEYBOARD_FLUSH
    ecall
15:
    li      a7, BIOS_KEYBOARD_READ
    ecall
    li      t0, KEY_EVENT_DOWN_BIT
    and     t0, a0, t0
    beqz    t0, 15b

    li      a7, BIOS_SYS_REBOOT
    ecall
16:
    j       16b

/* Read-only error strings embedded inside [tramp_start, tramp_end) */
str_tramp_narrow:   .asciz "\r\nMultiBoot ERROR: BIOS_SD_NARROW failed.\r\n"
str_tramp_sd_read:  .asciz "\r\nMultiBoot ERROR: SD read failed while loading image.\r\n"
str_tramp_ser_to:   .asciz "\r\nMultiBoot ERROR: Serial transfer timed out.\r\n"
str_tramp_crc:      .asciz "\r\nMultiBoot ERROR: CRC-32 checksum mismatch.\r\n"
str_tramp_reboot:   .asciz "\nPress any key to reboot...\n"

.balign 4
.global tramp_end
tramp_end:
.size tramp_start, . - tramp_start
