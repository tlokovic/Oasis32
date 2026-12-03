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
  * **Sender:** Initiates the transfer by transmitting the Start Packet, followed by zero or more Data Packets.
  * **Receiver:** Listens for the Start Packet (blocking indefinitely until the first byte arrives) and drives pacing by replying with a single control byte (`READY`, `RETRY`, or `CANCEL`) after every received packet.

---

## 3. Control Codes (Receiver → Sender)

Every receiver response is a single byte:

| Name | Byte Value | ASCII | Meaning |
| :--- | :---: | :---: | :--- |
| **`OAXF_CTRL_READY`** | `0x06` | `ACK` | Start Packet accepted / ready for the next Data Packet, or (after the final Data Packet) transfer complete. |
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
     │         (listening; blocks for byte 0)          │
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

1. **Sender-Initiated Start:**
   * The Receiver starts first and blocks indefinitely waiting for the first byte of the 12-byte **Start Packet**.
   * The Sender initiates the transfer by immediately transmitting the 12-byte **Start Packet** and waiting for a control byte.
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

---

## 8. RISC-V Client Library API (`lib/oaxf`)

`OAXF` is provided as a reusable, stateless user-space RISC-V static library (`oasis32_oaxf`, public header `lib/oaxf/include/oaxf.h`) layered directly on `BIOS_SERIAL_TRY_READ`, `BIOS_SERIAL_WRITE`, and `BIOS_TIME_US`.

Rather than inverting control flow with callbacks, the library exposes a **turn-based blocking API** driven by a tiny caller-allocated `oaxf_session` context:
* **On receive (`recv_begin` → loop `recv_chunk`):** Each call leaves the sender paused awaiting `READY` while the caller processes the Start Packet or writes the received chunk to RAM, SD, or `oafs_file_write`. The next `oaxf_recv_chunk` automatically transmits `READY` before receiving the next chunk (or transmits the final `READY` and returns `0` once `remaining == 0`). If a bounds check or disk write fails—even on the very last chunk—the caller calls `oaxf_recv_cancel` instead, transmitting `CANCEL`.
* **On send (`send_begin` → loop `send_chunk`):** The caller pushes `1..512`-byte chunks until `total_size` bytes have been acknowledged.

### 8.1 `oaxf_session` (`16` Bytes, 4-Byte Aligned)

Caller-allocated opaque transfer state in Public RAM (stack or `.bss`).

| Byte Offset | Size | Type | Field | Description |
| :---: | :---: | :---: | :--- | :--- |
| `0x00` | 4 B | `uint32_t` | `total_size` | Declared total payload length in bytes. |
| `0x04` | 4 B | `uint32_t` | `remaining` | Payload bytes remaining to send or receive. |
| `0x08` | 2 B | `uint16_t` | `seq` | Next expected (recv) or outgoing (send) 0-based chunk sequence number (mod `65536`). |
| `0x0A` | 1 B | `uint8_t` | `dir` | Transfer direction (`0` = receive, `1` = send). |
| `0x0B` | 1 B | `uint8_t` | `state` | Internal protocol state (`ACTIVE`, `AWAIT_READY`, `DONE`, `ABORTED`). |
| `0x0C` | 4 B | `uint32_t` | `reserved` | Reserved (`0`); pads total size to a 16-byte multiple (`16` B). |

### 8.2 Error Codes

All library functions return a signed 32-bit status in `a0` (`a0 >= 0` on success, `a0 < 0` on error), reusing BIOS error codes (`include/abi/bios_abi.h`) and placing `OAXF`-specific errors starting at `-16`:

| Constant | Value | Meaning |
| :--- | :---: | :--- |
| `ERR_OK` | `0` | Success (from `bios_abi.h`). |
| `ERR_INVALID_ARG` | `-2` | NULL/unaligned `sess`, NULL buffer, invalid chunk `len` (`0`, `> 512`, or `> remaining`), or wrong session direction/state (from `bios_abi.h`). |
| `OAXF_ERR_TIMEOUT` | `-16` | Peer stopped responding before the handshake, packet, or control timeout elapsed. |
| `OAXF_ERR_CANCELLED` | `-17` | Peer aborted the transfer by sending `OAXF_CTRL_CANCEL` (`0x18`). |
| `OAXF_ERR_RETRIES` | `-18` | Exceeded maximum consecutive `OAXF_CTRL_RETRY` attempts (`5`) on the same packet. |
| `OAXF_ERR_PROTOCOL` | `-19` | Received an unexpected/invalid control byte or malformed packet exceeding buffer bounds (`len > max_len`). |

### 8.3 Calling Convention & Encapsulation

* **ABI:** Standard RISC-V `ILP32` (`a0`–`a2` arguments, `a0` primary status/count, secondary outputs in `a1` where noted; `s0`–`s11`, `sp`, `gp`, `tp` preserved; `sp` 16-byte aligned).
* **Opaque Context:** Callers allocate `OAXF_SESSION_SIZE = 16` B (4-byte aligned) and access it only through the API below.
* **Stateless:** Zero library-owned global/`.bss` state.

### 8.4 Core Library Functions

> **Handle Preconditions:** All `sess` arguments must already be initialized unless tagged **`*(out)*`**. For `*(out)*` handles, the caller supplies uninitialized storage (`OAFS`-style: `OAXF_SESSION_SIZE = 16` B, 4-byte aligned) that the function initializes on `ERR_OK` (contents are undefined on error).

#### Receiving (`Host → Oasis32` or Peer → Oasis32)

| Function | Arguments (`a0`–`a2`) | Returns (`a0`–`a1`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oaxf_recv_begin`** | `a0 = sess` *(out)* | `a0 = ERR_OK` or `< 0`<br>`a1 = total_size` | Blocks indefinitely waiting for the first byte of the 12-byte Start Packet, receives and validates the Start Packet (issuing `RETRY` up to `5` times on bad magic/CRC), and **initializes** `sess` in `AWAIT_READY` state—holding the sender paused so the caller can inspect `total_size` before accepting (`oaxf_recv_chunk`) or rejecting (`oaxf_recv_cancel`). |
| **`oaxf_recv_try_begin`** | `a0 = sess` *(out)* | `a0 = ERR_OK`, `ERR_EMPTY`, or `< 0`<br>`a1 = total_size` | Non-blocking variant of `oaxf_recv_begin`: polls `BIOS_SERIAL_TRY_READ` once for byte 0 and returns `ERR_EMPTY` (`-3`) immediately if no byte is buffered (allowing cooperative cancel/UI polling). Once byte 0 arrives, completes the Start Packet handshake identically to `oaxf_recv_begin`. |
| **`oaxf_recv_chunk`** | `a0 = sess`<br>`a1 = dst_buf`<br>`a2 = max_len` (`>= 512` recommended) | `a0 = chunk_len` (`>= 0`) or `< 0` | Transmits `READY` (`0x06`) to acknowledge the prior Start Packet or Data Packet. If `remaining == 0`, marks `sess` as `DONE` and returns `0` (transfer complete). Otherwise receives and validates the next Data Packet into `dst_buf` (issuing `RETRY` up to `5` times on bad `seq`/`crc16`), updates `remaining`/`seq`, leaves `sess` in `AWAIT_READY` (pausing the sender while the caller commits the chunk), and returns `chunk_len` (`1..512`). Fails with `OAXF_ERR_PROTOCOL` if `len > max_len`. |
| **`oaxf_recv_cancel`** | `a0 = sess` | `a0 = ERR_OK` or `< 0` | Transmits `CANCEL` (`0x18`) to abort the transfer immediately and marks `sess` as `ABORTED`. Valid immediately after `oaxf_recv_begin` or after any `oaxf_recv_chunk` (including the final chunk, before the final `READY` is sent). |

#### Sending (`Oasis32 → Host` or Oasis32 → Peer)

| Function | Arguments (`a0`–`a2`) | Returns (`a0`) | Behavior & Errors |
| :--- | :--- | :--- | :--- |
| **`oaxf_send_begin`** | `a0 = sess` *(out)*<br>`a1 = total_size` | `a0 = ERR_OK` or `< 0` | Immediately transmits the 12-byte Start Packet (`"OAXF"`, `total_size`, `flags = 0`, `crc16`) and waits for `READY` (retransmitting up to `5` times on `RETRY`, or returning `OAXF_ERR_CANCELLED` on `CANCEL`). **Initializes** `sess` (`DONE` immediately if `total_size == 0`, otherwise `ACTIVE`). |
| **`oaxf_send_chunk`** | `a0 = sess`<br>`a1 = src_buf`<br>`a2 = len` (`1..512`, `<= remaining`) | `a0 = ERR_OK` or `< 0` | Transmits one Data Packet (`seq`, `len`, `src_buf[0..len-1]`, `crc16`) and waits for the receiver's control byte (retransmitting up to `5` times on `RETRY`, or returning `OAXF_ERR_CANCELLED` on `CANCEL`). On `READY`, increments `seq`, decrements `remaining`, and marks `sess` as `DONE` once `remaining == 0`. |

---

## 9. Host Tools (`tools/`)

Because `OAXF` is used directly by developers and OasisDOS users—not just by CMake build targets—the host-side Python CLI utilities will live in a top-level **`tools/`** directory (separate from CMake-internal build scripts in `cmake/`):

* **`tools/oaxf_detect.py`** *(shared port-detection helper)*: Provides the common Oasis32 USB-serial port detection logic (CP2102N VID/PID, `$OASIS32_PORT`, or explicit `--port`) as an importable Python module for `oaxf_send.py`, `oaxf_recv.py`, and future host tools. When run directly (`__main__`), prints the detected serial port.
* **`tools/oaxf_send.py`:** Takes a local file path, locates the Oasis32 serial port via `oaxf_detect.py`, and transmits the file to Oasis32 over `OAXF` (`--chunk-size`, `--baud`, etc.). Also callable from CMake `send_*` targets once the BIOS speaks `OAXF`.
* **`tools/oaxf_recv.py`:** Takes an output file path, locates the Oasis32 serial port via `oaxf_detect.py`, and receives a file sent from Oasis32 over `OAXF`, writing the exact received payload to disk.

All three tools require Python 3 and `pyserial`.
