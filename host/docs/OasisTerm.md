# Oasis32 Serial Console (`host/tools/oasis_term.py`)

`host/tools/oasis_term.py` is a host-side CP437 desktop serial terminal and OAXF v1 transfer companion for Oasis32. It provides an interactive serial console, automatic USB-serial reconnection, an integrated Build Targets panel (auto-discovered directly from `.mw` and `.cq` files with one-click build-and-send), drag-and-drop file sending, auto-detected file receiving, and a localhost TCP proxy so standalone `host/tools/oaxf_send.py` invocations can transmit without closing the terminal.

<img src="../../images/oasis_term_screenshot.jpg" title="OasisTerm screenshot">

## Requirements

- **Python 3** with standard-library `tkinter`
- **`pyserial`** (required): `pip install pyserial`
- **`tkinterdnd2`** *(optional)*: enables drag-and-drop file sending (`pip install tkinterdnd2`). Without it, `oasis_term.py` still runs and files can be sent via right-click → **Send file...**.

## Usage

```text
python host/tools/oasis_term.py [--port COM3] [--baud N] [--proxy-port 15668]
```

### Options & Environment Variables

| Option | Environment Variable | Default | Description |
| --- | --- | --- | --- |
| `--port` | `OASIS32_PORT` | Auto-detect | Serial device override. When omitted, auto-detects a single Silicon Labs CP2102N USB-to-UART bridge (VID `0x10C4`, PID `0xEA60`). |
| `--baud` | — | `921600` (`SERIAL_BAUD`) | Serial baud rate (read from `lib/bios/bios.mw`). Framing is fixed at 8N1, no flow control. |
| `--proxy-port` | `OASIS32_PROXY_PORT` | `15668` | Loopback TCP port (`127.0.0.1`) for `oaxf_send.py` delegation. Set to `0` to disable the proxy. |

## Connection & Auto-Reconnect

- On startup, `oasis_term.py` detects and opens the Oasis32 serial port automatically.
- If the USB cable is unplugged or the device resets the bridge, the worker transitions to `Disconnected`, logs a notice in the terminal, and polls every ~1 second until the port reappears.
- Right-click → **Disconnect** releases the serial port and pauses auto-reconnect (`Disconnected (Manual)`) so external serial tools can open the port directly. Right-click → **Reconnect** resumes connection.

## Terminal Behavior & Controls

- **Encoding:** Received bytes are decoded and transmitted characters are encoded using Python's `cp437` codec (matching Oasis32's default CP437 8×8 font). No local echo is performed.
- **Control characters (RX):** `\r\n` and bare `\n` start a new line; bare `\r` returns the insertion cursor to column 0 for in-place overwrites; `\b` (`0x08`) performs a non-destructive move left by one column; `\t` advances to the next 8-column tab stop; NUL (`0x00`) is ignored.
- **Keyboard input (TX):**
  - `Enter` → `\n` (`0x0A`, matching Oasis32's LF line-ending convention)
  - `Backspace` → `\b` (`0x08`)
  - `Tab` → `\t` (`0x09`)
  - `Esc` → `0x1B`
  - `Ctrl+C` → copies selected text if a selection is active; otherwise sends `0x03` (ETX)
  - `Ctrl+V` → pastes clipboard text encoded as CP437 (`\r\n` and `\r` normalized to `\n`)
- **Scrollback & Cursor:** Retains up to 5,000 lines with a blinking block cursor at the insertion point. Scrolling up pauses auto-scroll; returning to the bottom resumes following new output.
- **Right-click context menu:** **Copy**, **Paste**, **Clear terminal**, **Send file...**, **Cancel transfer**, and **Disconnect / Reconnect**.

## Status Bar

The bottom status bar displays:

- **Left:** Active serial port (or `—`), baud rate & framing (`921600 8N1`), and current worker state:
  - `Disconnected` / `Disconnected (Manual)`
  - `Terminal`
  - `Sending (N%)`
  - `Receiving (N%)`
  - `Waiting to Save`
- **Right:** Cumulative `RX` and `TX` byte counters and cumulative OAXF retry counts (`TX` / `RX`).

## OAXF File Transfers

### Sending Files to Oasis32 (`dl` or BIOS Serial Boot)

1. Put Oasis32 in receive mode (DOS `dl <path>`, BIOS **Boot from serial**, or BIOS **Write disk from serial**).
2. Drag and drop a single file onto the `oasis_term.py` window (or use right-click → **Send file...**).
3. `oasis_term.py` switches to `Sending`, drains any pending RX bytes, streams the file via `tools/oaxf_core.py`, logs progress/summary in the terminal, and returns to `Terminal` mode without releasing the serial port.
4. If Oasis32 is not listening, the send times out cleanly after 5 seconds and returns to `Terminal` mode. Right-click → **Cancel transfer** aborts an in-flight send.

### Receiving Files from Oasis32 (`ul`)

1. While in `Terminal` mode, `oasis_term.py` watches the incoming RX stream with a 12-byte sliding-window Start Packet detector (`"OAXF"` + `total_size` + `flags == 0` + `crc16`). Literal `"OAXF"` text in normal output flushes to the terminal after a 150 ms timeout without triggering a transfer.
2. When you run `ul <file>` on Oasis32, `oasis_term.py` immediately acknowledges with `OAXF_CTRL_READY` (`0x06`), buffers the incoming payload in RAM (up to a 64 MiB safety cap) on the worker thread, and opens a native **Save As** dialog (blank initial filename; remembers the last directory used within the session).
   - Because `READY` is sent immediately, you can take as long as needed in the Save As dialog without hitting Oasis32's 5-second Start Packet timeout.
3. Clicking **Save** writes the buffer to the chosen path (immediately if already buffered, or automatically upon completion if still streaming). Clicking **Cancel** discards the buffer and sends `OAXF_CTRL_CANCEL` (`0x18`) if still receiving so Oasis32 aborts immediately.
4. While a received file is buffered and waiting to be saved (`Waiting to Save`), normal terminal output continues to display, and any second incoming OAXF Start Packet is rejected with `OAXF_CTRL_CANCEL` (`0x18`).

## Build Targets Panel & `oaxf_send.py` TCP Proxy

### Integrated Build Targets Panel

When launched inside the Oasis32 repository, `oasis_term.py` auto-discovers buildable targets via `host/tools/oasis_targets.py` (scanning `o32/` and `ws/` for `.mw` `@output` directives and `.cq` leading `# @output "<path>"` headers) and populates the left-hand **Build Targets** panel with two groups:

- **`Build & Send (N)`:** Every target whose resolved output is a sendable Oasis32 image (`.obt`, `.oex`, or `.opack`, excluding `*_kernel.obt` intermediates). Clicking a target builds it directly via `mwc.py` or `run_cq.py` (including `%`-`@incbin` precursors) and, on success, transmits the output file directly over `oasis_term.py`'s open serial connection (if disconnected or busy, the build still completes and a notice is logged).
- **`All Targets (N)`:** Every discovered `.mw` and `.cq` target (build only).
- **Toolbar:** **Refresh Targets** re-scans `o32/` and `ws/`; **Clean** deletes `o32/build/` and `ws/build/` directly in Python; **Cancel** terminates an in-flight build.

### Standalone `oaxf_send.py` Coexistence (TCP Proxy)

When `oasis_term.py` is running with the proxy enabled (default `127.0.0.1:15668`), CLI invocations of `host/tools/oaxf_send.py` automatically delegate transfers through `oasis_term.py`:

- `oaxf_send.py` connects to `127.0.0.1:15668` (150 ms connect timeout), sends the file path and chunk size as NDJSON, and streams retry notices and completion status back to the caller's stdout/stderr.
- The transfer runs over `oasis_term.py`'s already-open serial handle, so you never have to close or disconnect the terminal before running `oaxf_send.py`, and Oasis32's post-boot serial output appears immediately afterward.
- If `oasis_term.py` is not running—or is manually disconnected—`oaxf_send.py` falls back transparently to opening the serial port directly.
- Pass `--direct` (or an explicit `--port` / non-default `--baud`) to `oaxf_send.py` to bypass the proxy explicitly.

## Running Host-Side Unit Tests

```text
python host/tools/run_all_tests.py tools
```

This runs the in-memory mock-serial unit tests for `host/tools/oaxf_core.py`, `host/tools/oaxf_detect.py`, `host/tools/oaxf_send.py`, `host/tools/oasis_targets.py`, and `host/tools/oasis_term.py` without requiring Oasis32 hardware or a GUI display.

## See Also

- [`o32/helpfiles/oaxf-protocol.txt`](../../o32/helpfiles/oaxf-protocol.txt) — OAXF v1 wire protocol specification
- [`o32/helpfiles/dl.txt`](../../o32/helpfiles/dl.txt), [`o32/helpfiles/ul.txt`](../../o32/helpfiles/ul.txt) — DOS file transfer commands
- [`o32/helpfiles/serialterm.txt`](../../o32/helpfiles/serialterm.txt) — Oasis32 fullscreen serial terminal
- [`host/docs/Building.md`](Building.md) — Host build and `.cq`/CLI workflow
