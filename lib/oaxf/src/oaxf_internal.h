/*
 * ============================================================================
 * Oasis32 Serial Transfer Protocol (`OAXF`) — Private Wire & Context Offsets
 * ============================================================================
 * Internal to lib/oaxf/src/ only. Not exposed to library consumers.
 *
 * Reference: docs/SerialTransfer.md §3-§8
 * ============================================================================
 */

#ifndef OASIS32_LIB_OAXF_INTERNAL_H
#define OASIS32_LIB_OAXF_INTERNAL_H

#include "oaxf.h"

/* ----------------------------------------------------------------------------
 * Wire Protocol Constants
 * ---------------------------------------------------------------------------- */
#define OAXF_MAGIC                  0x4658414F  /* "OAXF" (little-endian) */
#define OAXF_VERSION                1
#define OAXF_START_SIZE             12
#define OAXF_DATA_HDR_SIZE          4
#define OAXF_CRC_SIZE               2

#define OAXF_CTRL_READY             0x06        /* ACK */
#define OAXF_CTRL_RETRY             0x15        /* NAK */
#define OAXF_CTRL_CANCEL            0x18        /* CAN */

#define OAXF_CRC16_POLY             0x1021
#define OAXF_CRC16_INIT             0xFFFF

/* Retry & timeout defaults (microseconds for BIOS_TIME_US) */
#define OAXF_MAX_RETRIES            5
#define OAXF_READY_INTERVAL_US      1000000     /* 1 s between initial READY pings */
#define OAXF_BYTE_TIMEOUT_US        2000000     /* 2 s inter-byte receive timeout */
#define OAXF_CTRL_TIMEOUT_US        5000000     /* 5 s sender control-byte timeout */
#define OAXF_DRAIN_IDLE_US          50000       /* 50 ms idle drain before RETRY */

/* ----------------------------------------------------------------------------
 * Start Packet Field Offsets (12 bytes)
 * ---------------------------------------------------------------------------- */
#define OAXF_START_OFF_MAGIC        0x00
#define OAXF_START_OFF_TOTAL_SIZE   0x04
#define OAXF_START_OFF_FLAGS        0x08
#define OAXF_START_OFF_CRC16        0x0A

/* ----------------------------------------------------------------------------
 * Data Packet Header Offsets (4 bytes + payload + 2-byte CRC-16)
 * ---------------------------------------------------------------------------- */
#define OAXF_DATA_OFF_SEQ           0x00
#define OAXF_DATA_OFF_LEN           0x02
#define OAXF_DATA_OFF_PAYLOAD       0x04

/* ----------------------------------------------------------------------------
 * Private `oaxf_session` Runtime Context Offsets (16 bytes)
 * ---------------------------------------------------------------------------- */
#define OAXF_SESS_OFF_TOTAL_SIZE    0x00
#define OAXF_SESS_OFF_REMAINING     0x04
#define OAXF_SESS_OFF_SEQ           0x08
#define OAXF_SESS_OFF_DIR           0x0A
#define OAXF_SESS_OFF_STATE         0x0B
#define OAXF_SESS_OFF_RESERVED      0x0C

#define OAXF_DIR_RECV               0
#define OAXF_DIR_SEND               1

#define OAXF_STATE_ACTIVE           0
#define OAXF_STATE_AWAIT_READY      1
#define OAXF_STATE_DONE             2
#define OAXF_STATE_ABORTED          3

#endif /* OASIS32_LIB_OAXF_INTERNAL_H */
