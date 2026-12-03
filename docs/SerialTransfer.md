# Oasis32 Serial Transfer Protocol (`OAXF`, v1)

**Symmetric Stop-and-Wait Serial File Transfer Protocol for Oasis32**

| | |
| :--- | :--- |
| **Protocol Name** | `OAXF` (Oasis32 Transfer) |
| **Format Version** | `1` |
| **Start Packet Magic** | `0x4658_414F` (ASCII `"OAXF"`, little-endian) |
| **Transport** | UART0 (`115200 8N1`, no hardware/software flow control) |
| **Max Data Chunk** | `512` bytes per packet (`496` B recommended for `OAFS` streams; `512` B for raw sectors) |
| **Integrity Check** | `CRC-16/CCITT-FALSE` (poly `0x1021`, init `0xFFFF`, check `"123456789"` = `0x29B1`) |

This document specifies **`OAXF`**, a minimal, symmetric, stop-and-wait serial transfer protocol used to transfer arbitrary files (bootable `"OA32"` images, `"OA32"` + smuggled-command boot bundles, `"OAEX"` executables, text files, and raw binaries) in **either direction** between a host computer and Oasis32.

---

## 1. Design Philosophy & Goals

* **Payload-Agnostic Exact Length:** Transfers any byte stream of length `0 .. 2^32 - 1` without inspecting file headers or padding the tail (unlike classic XMODEM's `0x1A` padding). Works identically for `"OA32"` images, `"OA32"` boot bundles with trailing smuggled commands, `"OAEX"` executables, plain text, and arbitrary binary files.
* **Built-In Flow Control Without Hardware Handshaking:** Oasis32's USB-serial bridge runs at `115200 8N1` with no `RTS/CTS` or `XON/XOFF`. Because SD card writes (`BIOS_SD_WRITE` / `oafs_file_write`) can stall for tens of milliseconds, the sender always waits for the receiver's `READY` byte after every packet—guaranteeing zero UART RX overflows even when streaming multi-megabyte files directly to SD.
* **Symmetric (Host ↔ Oasis32):** The exact same protocol works for uploading from host to Oasis32 (BIOS boot-region writer, `OasisDOS` file upload) and downloading from Oasis32 to host (`OasisDOS` backups).
* **Simple Bare-Metal Implementation:** Fixed little-endian binary framing, one 16-bit CRC routine, and three single-byte receiver control codes (`READY`, `RETRY`, `CANCEL`).

---

## 2. Conventions

* **Endianness:** All multi-byte integers (`uint16_t`, `uint32_t`) are **little-endian**.
* **Roles:**
  * **Sender:** Transmits the Start Packet followed by zero or more Data Packets.
  * **Receiver:** Drives pacing by replying with a single control byte (`READY`, `RETRY`, or `CANCEL`) before the Start Packet and after every received packet.

---

## 3. Control Codes (Receiver → Sender)

Every receiver response is a single byte:

| Name | Byte Value | ASCII | Meaning |
| :--- | :---: | :---: | :--- |
| **`OAXF_CTRL_READY`** | `0x06` | `ACK` | Ready to receive the Start Packet, ready for the next Data Packet, or (after the final Data Packet) transfer complete. |
| **`OAXF_CTRL_RETRY`** | `0x15` | `NAK` | Packet failed validation (magic, `seq`, `len`, or `crc16`); sender must retransmit the same packet. |
| **`OAXF_CTRL_CANCEL`** | `0x18` | `CAN` | Abort transfer immediately. Valid after the Start Packet **or** after any Data Packet (e.g., out of disk space, SD I/O error, bounds failure, or user abort). |

---

## 4. Packet Formats (Sender → Receiver)

### 4.1 Start Packet (`12` Bytes)

Sent once at the beginning of a transfer to declare the exact payload size and synchronize framing:

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `magic` | Magic identifier `0x4658_414F` (ASCII `"OAXF"`, bytes `0x4F, 0x41, 0x58, 0x46`). |
| `0x04` | 4 B | `uint32_t` | `total_size` | Exact total payload length in bytes (`0` is valid for an empty file). |
| `0x08` | 2 B | `uint16_t` | `flags` | Transfer flags (`0` in v1; reserved). |
| `0x0A` | 2 B | `uint16_t` | `crc16` | `CRC-16/CCITT-FALSE` computed over bytes `0x00..0x09` (`10` bytes). |

### 4.2 Data Packet (`6 + len` Bytes, `1 <= len <= 512`)

Carries one chunk of payload bytes:

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 2 B | `uint16_t` | `seq` | 0-based chunk sequence number (`0, 1, 2, ...`, wrapping modulo `65536`). |
| `0x02` | 2 B | `uint16_t` | `len` | Number of payload bytes in this chunk (`1 <= len <= 512`, and `len <= remaining`). |
| `0x04` | `len` B | `uint8_t[len]` | `data` | Raw payload bytes. |
| `0x04 + len` | 2 B | `uint16_t` | `crc16` | `CRC-16/CCITT-FALSE` computed over bytes `0x00 .. (0x03 + len)` (`4 + len` bytes: `seq || len || data`). |

> [!TIP]
> **Chunk Size Selection:** Any `len` in `1..512` is valid and the receiver must accept any legal `len <= 512`. Senders targeting `OasisFS` streams may use `496`-byte chunks (1:1 with `OAFS_BLOCK_DATA_SIZE`), while senders targeting raw SD sectors (`LBA 0..2047`) may use `512`-byte chunks.

---

## 5. Transfer Flow & State Machine

```text
  Receiver                                          Sender
  ────────                                          ──────
     │ ─────── READY (0x06) ─────────────────────────► │  (Receiver is listening)
     │ ◄────── Start Packet (12 B) ─────────────────── │  magic="OAXF", total_size, flags, crc16
     │         [validate magic/crc/flags/capacity]     │
     │ ─────── READY / RETRY / CANCEL ───────────────► │  (if total_size == 0 & READY -> DONE)
     │                                                 │
     │   ┌── Loop while remaining > 0 ──────────────┐  │
     │   │ ◄── Data Packet (seq, len, data, crc16) ─│  │
     │   │     [validate seq, len, crc16]           │  │
     │   │     [write chunk to RAM / SD / OAFS]     │  │
     │   │ ──► READY (next) / RETRY / CANCEL ───────│  │
     │   └──────────────────────────────────────────┘  │
     │                                                 │
     │         (remaining == 0 after final READY -> DONE)
```

### Step-by-Step Rules

1. **Initial Handshake:**
   * When the Receiver is ready to accept a transfer, it transmits `OAXF_CTRL_READY` (`0x06`) (optionally repeating every ~1 second until the first byte of the Start Packet arrives).
   * The Sender waits for `OAXF_CTRL_READY`, then sends the 12-byte **Start Packet**.
2. **Start Packet Validation:**
   * The Receiver checks `magic == 0x4658_414F`, `flags == 0`, and `crc16`.
   * On CRC/framing error, the Receiver replies `OAXF_CTRL_RETRY` (`0x15`) and waits for a retransmitted Start Packet.
   * On policy/capacity rejection (e.g., `total_size` exceeds available RAM or the 1 MiB boot region), the Receiver replies `OAXF_CTRL_CANCEL` (`0x18`) and aborts.
   * Otherwise, the Receiver sets `expected_seq = 0`, `remaining = total_size`, and replies `OAXF_CTRL_READY` (`0x06`).
   * If `total_size == 0`, the transfer is immediately complete upon that `READY`.
3. **Data Packet Loop (`remaining > 0`):**
   * The Sender transmits the next Data Packet (`seq`, `len = min(chunk_size, remaining)`, `data[0..len-1]`, `crc16`) and waits for a single control byte.
   * The Receiver validates `seq == expected_seq`, `1 <= len <= 512`, `len <= remaining`, and `crc16`:
     * If validation fails, the Receiver drains any trailing bytes until idle (~50 ms) and replies `OAXF_CTRL_RETRY` (`0x15`) without writing data or advancing `expected_seq`.
     * If validation succeeds, the Receiver commits `data[0..len-1]` to its destination (RAM, `BIOS_SD_WRITE`, or `oafs_file_write`):
       * If the commit fails (e.g., `OAFS_ERR_NO_SPACE`, `ERR_IO`, `ERR_NO_DEVICE`) or the user requests abort, the Receiver replies `OAXF_CTRL_CANCEL` (`0x18`) and aborts.
       * Otherwise, the Receiver increments `expected_seq` (mod `65536`), decrements `remaining` by `len`, and replies `OAXF_CTRL_READY` (`0x06`).
   * When `remaining` reaches `0` and the Sender receives the final `OAXF_CTRL_READY`, both sides consider the transfer complete.
4. **Retry Limits & Timeouts:**
   * Recommended Sender limit: abort after `5` consecutive `RETRY` responses on the same packet, or if no control byte arrives within `5` seconds.
   * Recommended Receiver limit: abort (sending `CANCEL`) after `5` consecutive invalid packets or an inter-byte receive timeout of `2` seconds mid-packet.

---

## 6. CRC-16 Specification (`CRC-16/CCITT-FALSE`)

| Parameter | Value |
| :--- | :--- |
| **Width** | `16` bits |
| **Polynomial** | `0x1021` (MSB-first) |
| **Initial Value** | `0xFFFF` |
| **Reflect Input / Output** | `false` / `false` |
| **Final XOR** | `0x0000` |
| **Check (`"123456789"`)** | `0x29B1` |

Reference algorithm (bitwise, ~15 instructions in RV32 assembly with zero lookup table):

```text
crc = 0xFFFF
for each byte b in message:
    crc ^= (b << 8)
    for 8 iterations:
        if (crc & 0x8000) != 0:
            crc = ((crc << 1) ^ 0x1021) & 0xFFFF
        else:
            crc = (crc << 1) & 0xFFFF
return crc
```

---

## 7. Summary of Constants

| Constant | Value | Meaning |
| :--- | :--- | :--- |
| `OAXF_MAGIC` | `0x4658_414F` | Little-endian ASCII `"OAXF"` |
| `OAXF_VERSION` | `1` | Protocol version 1 |
| `OAXF_START_SIZE` | `12` | Start Packet length in bytes |
| `OAXF_MAX_CHUNK` | `512` | Maximum payload bytes per Data Packet |
| `OAXF_CTRL_READY` | `0x06` | Ready for Start Packet / next chunk / final ACK |
| `OAXF_CTRL_RETRY` | `0x15` | Request retransmission of current packet |
| `OAXF_CTRL_CANCEL` | `0x18` | Abort transfer immediately |
| `OAXF_CRC16_POLY` | `0x1021` | `CRC-16/CCITT-FALSE` polynomial |
| `OAXF_CRC16_INIT` | `0xFFFF` | `CRC-16/CCITT-FALSE` initial value |
