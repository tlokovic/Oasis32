#!/usr/bin/env python3
"""Oasis32 Desktop Serial Console & OAXF Companion.

A lightweight Windows/desktop CP437 serial terminal built on stdlib `tkinter`
and `pyserial`, with automatic CP2102N port detection, auto-reconnect on USB
unplug/replug, right-click context menu, and a live status bar.

Usage:
    python oasis_term.py [--port COM3] [--baud N]
"""

from __future__ import annotations

import argparse
import queue
import sys
import threading
import time
from dataclasses import dataclass, replace
from enum import Enum
from typing import Callable

from oaxf_detect import (
    DEFAULT_BAUD,
    detect_oasis32_port,
    import_pyserial,
    open_serial_handle,
    resolve_baud,
)

MAX_SCROLLBACK_LINES = 5000
GUI_POLL_INTERVAL_MS = 25  # 40 Hz
RECONNECT_INTERVAL_S = 1.0
SERIAL_READ_TIMEOUT_S = 0.02
MAX_READ_CHUNK = 4096
MAX_EVENTS_PER_TICK = 64


class WorkerState(str, Enum):
    """High-level serial worker state shown in the status bar."""

    DISCONNECTED = "Disconnected"
    TERMINAL = "Terminal"
    SENDING = "Sending"
    RECEIVING = "Receiving"
    WAITING_TO_SAVE = "Waiting to Save"


@dataclass
class TermStats:
    """Snapshot of connection state and cumulative counters for the status bar."""

    port: str = ""
    baud: int = 0
    state: WorkerState = WorkerState.DISCONNECTED
    manual_disconnect: bool = False
    rx_bytes: int = 0
    tx_bytes: int = 0
    tx_retries: int = 0
    rx_retries: int = 0

    def copy(self) -> TermStats:
        return replace(self)


class TerminalDecoder:
    """Stateful byte-stream decoder for CP437 terminal output.

    Handles `\\r\\n`, bare `\\n`, bare `\\r` (overwrite current line), `\\t`,
    `\\b` (0x08), ignores NUL (0x00), and decodes all other bytes via Python's
    `cp437` codec. Preserves pending `\\r` across chunk boundaries so split
    `\\r\\n` pairs never produce double newlines.
    """

    def __init__(self) -> None:
        self._pending_cr = False

    def reset(self) -> None:
        self._pending_cr = False

    def feed(self, data: bytes | bytearray | memoryview) -> list[tuple[str, str]]:
        ops: list[tuple[str, str]] = []
        buf = bytearray()

        def flush_buf() -> None:
            if buf:
                ops.append(("text", bytes(buf).decode("cp437")))
                buf.clear()

        for b in data:
            if b == 0x00:
                continue

            if self._pending_cr:
                self._pending_cr = False
                if b == 0x0A:
                    flush_buf()
                    ops.append(("nl", ""))
                    continue
                flush_buf()
                ops.append(("cr", ""))

            if b == 0x0D:
                self._pending_cr = True
            elif b == 0x0A:
                flush_buf()
                ops.append(("nl", ""))
            elif b == 0x08:
                flush_buf()
                ops.append(("bs", ""))
            elif b == 0x09:
                flush_buf()
                ops.append(("tab", ""))
            else:
                buf.append(b)

        flush_buf()
        return ops


def encode_key_event(keysym: str, char: str) -> bytes:
    """Translate a Tk key event into bytes to send over serial (no local echo).

    Oasis32 standardizes on LF (`\\n`) for line endings.
    """
    if keysym in ("Return", "KP_Enter"):
        return b"\n"
    if keysym == "BackSpace":
        return b"\x08"
    if keysym == "Tab":
        return b"\t"
    if keysym == "Escape":
        return b"\x1b"
    if not char:
        return b""
    try:
        return char.encode("cp437")
    except UnicodeEncodeError:
        return b""


def encode_paste_text(text: str) -> bytes:
    """Encode pasted clipboard text as CP437 with `\\r\\n`/`\\r` normalized to `\\n`."""
    normalized = text.replace("\r\n", "\n").replace("\r", "\n")
    return normalized.encode("cp437", errors="ignore")


def format_byte_count(count: int) -> str:
    """Format cumulative byte counters compactly for the status bar."""
    if count < 1024:
        return f"{count} B"
    if count < 1024 * 1024:
        return f"{count / 1024:.1f} KiB"
    return f"{count / (1024 * 1024):.2f} MiB"


class SerialWorker:
    """Dedicated background thread managing the serial port and worker state."""

    def __init__(
        self,
        explicit_port: str | None,
        baud: int,
        event_queue: queue.Queue[tuple[str, object]],
        *,
        port_detector: Callable[[str | None], tuple[str | None, str | None, str | None]] = detect_oasis32_port,
        port_opener: Callable[..., object] = open_serial_handle,
        reconnect_interval_s: float = RECONNECT_INTERVAL_S,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self._explicit_port = explicit_port
        self._baud = baud
        self._events = event_queue
        self._port_detector = port_detector
        self._port_opener = port_opener
        self._reconnect_interval_s = reconnect_interval_s
        self._clock = clock

        self._cmds: queue.Queue[tuple[str, object]] = queue.Queue()
        self._stats = TermStats(baud=baud)
        self._ser = None
        self._stop_requested = False
        self._last_error: str | None = None
        self._next_reconnect_at: float = 0.0
        self._thread = threading.Thread(
            target=self._run,
            name="oasis-serial-worker",
            daemon=True,
        )

    def start(self) -> None:
        self._thread.start()

    def stop(self, timeout: float = 2.0) -> None:
        self._cmds.put(("stop", None))
        if self._thread.is_alive():
            self._thread.join(timeout=timeout)

    def send_tx(self, data: bytes) -> None:
        if data:
            self._cmds.put(("tx", data))

    def request_disconnect(self) -> None:
        self._cmds.put(("disconnect", None))

    def request_reconnect(self) -> None:
        self._cmds.put(("reconnect", None))

    def _emit_stats(self) -> None:
        self._events.put(("stats", self._stats.copy()))

    def _emit_notice(self, message: str) -> None:
        self._events.put(("notice", f"[oasis_term: {message}]"))

    def _close_serial(self) -> None:
        ser = self._ser
        self._ser = None
        if ser is not None:
            try:
                ser.close()
            except Exception:
                pass

    def _handle_command(self, cmd: str, payload: object) -> None:
        if cmd == "stop":
            self._stop_requested = True
            self._close_serial()
            return

        if cmd == "disconnect":
            was_connected = self._ser is not None
            old_port = self._stats.port
            self._close_serial()
            self._stats.manual_disconnect = True
            self._stats.state = WorkerState.DISCONNECTED
            self._last_error = None
            if was_connected:
                self._emit_notice(f"disconnected from {old_port} (manual)")
            else:
                self._emit_notice("auto-reconnect paused (manual disconnect)")
            self._emit_stats()
            return

        if cmd == "reconnect":
            self._stats.manual_disconnect = False
            self._last_error = None
            self._next_reconnect_at = 0.0
            if self._ser is None:
                self._emit_notice("reconnecting...")
                self._emit_stats()
            return

        if cmd == "tx":
            if self._ser is None or self._stats.state != WorkerState.TERMINAL:
                return
            data = payload if isinstance(payload, (bytes, bytearray)) else b""
            if not data:
                return
            try:
                self._ser.write(data)
                self._ser.flush()
            except Exception as exc:
                self._handle_serial_drop(exc)
                return
            self._stats.tx_bytes += len(data)
            self._emit_stats()

    def _drain_commands(self, wait_timeout: float = 0.0) -> None:
        if wait_timeout > 0.0:
            try:
                cmd, payload = self._cmds.get(timeout=wait_timeout)
                self._handle_command(cmd, payload)
            except queue.Empty:
                return
        while not self._stop_requested:
            try:
                cmd, payload = self._cmds.get_nowait()
            except queue.Empty:
                break
            self._handle_command(cmd, payload)

    def _handle_serial_drop(self, exc: Exception) -> None:
        old_port = self._stats.port or "serial port"
        self._close_serial()
        self._stats.state = WorkerState.DISCONNECTED
        self._last_error = None
        self._next_reconnect_at = self._clock() + self._reconnect_interval_s
        self._emit_notice(f"disconnected from {old_port} ({exc}); waiting to reconnect...")
        self._emit_stats()

    def _try_connect(self) -> None:
        device, description, err = self._port_detector(self._explicit_port)
        if err is not None or device is None:
            short_err = (err or "no Oasis32 serial port found").splitlines()[0]
            if short_err != self._last_error:
                self._last_error = short_err
                self._emit_notice(f"waiting for Oasis32 port ({short_err})")
            self._next_reconnect_at = self._clock() + self._reconnect_interval_s
            return

        try:
            ser = self._port_opener(
                device,
                self._baud,
                timeout=SERIAL_READ_TIMEOUT_S,
            )
        except Exception as exc:
            err_msg = f"could not open {device}: {exc}"
            if err_msg != self._last_error:
                self._last_error = err_msg
                self._emit_notice(err_msg)
            self._next_reconnect_at = self._clock() + self._reconnect_interval_s
            return

        self._ser = ser
        self._last_error = None
        self._stats.port = device
        self._stats.state = WorkerState.TERMINAL
        desc_suffix = f" ({description})" if description else ""
        self._emit_notice(f"connected to {device}{desc_suffix} @ {self._baud} 8N1")
        self._emit_stats()

    def _run(self) -> None:
        self._emit_stats()
        while not self._stop_requested:
            if self._ser is None:
                if self._stats.manual_disconnect:
                    self._drain_commands(wait_timeout=0.1)
                    continue
                now = self._clock()
                if now >= self._next_reconnect_at:
                    self._try_connect()
                    self._drain_commands()
                else:
                    wait_s = min(0.1, max(0.01, self._next_reconnect_at - now))
                    self._drain_commands(wait_timeout=wait_s)
                continue

            self._drain_commands()
            if self._stop_requested or self._ser is None:
                continue

            if self._stats.state == WorkerState.TERMINAL:
                try:
                    waiting = getattr(self._ser, "in_waiting", 0) or 0
                    read_n = min(MAX_READ_CHUNK, max(1, int(waiting)))
                    chunk = self._ser.read(read_n)
                except Exception as exc:
                    self._handle_serial_drop(exc)
                    continue

                if chunk:
                    self._stats.rx_bytes += len(chunk)
                    self._events.put(("rx", bytes(chunk)))
                    self._emit_stats()


class OasisTermApp:
    """Tkinter CP437 serial console window."""

    BG_TERM = "#111318"
    FG_TERM = "#E6E6E6"
    FG_NOTICE = "#7AA2F7"
    BG_SELECT = "#2E3C59"
    BG_STATUS = "#1B1F27"
    FG_STATUS = "#C8CDD5"
    BORDER_STATUS = "#2C323E"

    def __init__(
        self,
        root,
        *,
        explicit_port: str | None = None,
        baud: int,
    ) -> None:
        import tkinter as tk

        self._tk = tk
        self._root = root
        self._baud = baud
        self._decoder = TerminalDecoder()
        self._cursor_col = 0
        self._events: queue.Queue[tuple[str, object]] = queue.Queue()
        self._stats = TermStats(baud=baud)

        self._root.title("Oasis32 Serial Console")
        self._root.geometry("920x600")
        self._root.minsize(480, 260)
        self._root.configure(bg=self.BG_TERM)

        self._build_widgets()
        self._build_context_menu()
        self._bind_events()

        self._worker = SerialWorker(explicit_port, baud, self._events)
        self._worker.start()

        self._root.protocol("WM_DELETE_WINDOW", self._on_close)
        self._root.after(GUI_POLL_INTERVAL_MS, self._poll_events)

    def _build_widgets(self) -> None:
        tk = self._tk

        # Main terminal frame (Text + Scrollbar)
        term_frame = tk.Frame(self._root, bg=self.BG_TERM)
        term_frame.pack(side=tk.TOP, fill=tk.BOTH, expand=True)

        self._scrollbar = tk.Scrollbar(term_frame, orient=tk.VERTICAL)
        self._scrollbar.pack(side=tk.RIGHT, fill=tk.Y)

        self._text = tk.Text(
            term_frame,
            bg=self.BG_TERM,
            fg=self.FG_TERM,
            insertbackground=self.FG_NOTICE,
            selectbackground=self.BG_SELECT,
            selectforeground=self.FG_TERM,
            font=("Consolas", 10),
            wrap=tk.CHAR,
            undo=False,
            borderwidth=0,
            highlightthickness=0,
            padx=6,
            pady=4,
            yscrollcommand=self._scrollbar.set,
            state=tk.DISABLED,
        )
        self._text.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        self._scrollbar.config(command=self._text.yview)

        self._text.tag_configure("notice", foreground=self.FG_NOTICE)

        # Thin separator above status bar
        sep = tk.Frame(self._root, bg=self.BORDER_STATUS, height=1)
        sep.pack(side=tk.TOP, fill=tk.X)

        # Bottom status bar
        status_frame = tk.Frame(self._root, bg=self.BG_STATUS, padx=8, pady=3)
        status_frame.pack(side=tk.BOTTOM, fill=tk.X)

        self._status_left = tk.Label(
            status_frame,
            text="",
            bg=self.BG_STATUS,
            fg=self.FG_STATUS,
            font=("Segoe UI", 9),
            anchor=tk.W,
        )
        self._status_left.pack(side=tk.LEFT, fill=tk.X, expand=True)

        self._status_right = tk.Label(
            status_frame,
            text="",
            bg=self.BG_STATUS,
            fg=self.FG_STATUS,
            font=("Segoe UI", 9),
            anchor=tk.E,
        )
        self._status_right.pack(side=tk.RIGHT)

        self._update_status_bar(self._stats)
        self._text.focus_set()

    def _build_context_menu(self) -> None:
        tk = self._tk
        self._menu = tk.Menu(self._root, tearoff=0)
        self._menu.add_command(label="Copy", command=self._copy_selection)
        self._menu.add_command(label="Paste", command=self._paste_clipboard)
        self._menu.add_command(label="Clear terminal", command=self._clear_terminal)
        self._menu.add_separator()
        self._menu.add_command(label="Disconnect", command=self._toggle_connection)

    def _bind_events(self) -> None:
        self._text.bind("<KeyPress>", self._on_key_press)
        self._text.bind("<Control-c>", self._on_ctrl_c)
        self._text.bind("<Control-C>", self._on_ctrl_c)
        self._text.bind("<Control-v>", self._on_ctrl_v)
        self._text.bind("<Control-V>", self._on_ctrl_v)
        self._text.bind("<Button-3>", self._on_right_click)
        self._text.bind("<Button-1>", lambda _e: self._text.focus_set())

    def _has_selection(self) -> bool:
        try:
            self._text.index("sel.first")
            return True
        except self._tk.TclError:
            return False

    def _copy_selection(self) -> None:
        if not self._has_selection():
            return
        selected = self._text.get("sel.first", "sel.last")
        self._root.clipboard_clear()
        self._root.clipboard_append(selected)

    def _paste_clipboard(self) -> None:
        try:
            clip = self._root.clipboard_get()
        except self._tk.TclError:
            return
        encoded = encode_paste_text(clip)
        if encoded:
            self._worker.send_tx(encoded)

    def _clear_terminal(self) -> None:
        tk = self._tk
        self._text.configure(state=tk.NORMAL)
        self._text.delete("1.0", tk.END)
        self._text.configure(state=tk.DISABLED)
        self._decoder.reset()
        self._cursor_col = 0

    def _toggle_connection(self) -> None:
        if self._stats.manual_disconnect:
            self._worker.request_reconnect()
        else:
            self._worker.request_disconnect()

    def _on_right_click(self, event) -> str:
        tk = self._tk
        self._menu.entryconfigure(
            "Copy",
            state=tk.NORMAL if self._has_selection() else tk.DISABLED,
        )
        toggle_label = "Reconnect" if self._stats.manual_disconnect else "Disconnect"
        self._menu.entryconfigure(4, label=toggle_label)
        try:
            self._menu.tk_popup(event.x_root, event.y_root)
        finally:
            self._menu.grab_release()
        return "break"

    def _on_ctrl_c(self, _event) -> str:
        if self._has_selection():
            self._copy_selection()
        else:
            self._worker.send_tx(b"\x03")
        return "break"

    def _on_ctrl_v(self, _event) -> str:
        self._paste_clipboard()
        return "break"

    def _on_key_press(self, event) -> str:
        # Ignore bare modifier keys and Ctrl/Alt shortcuts handled elsewhere.
        if event.keysym in (
            "Shift_L",
            "Shift_R",
            "Control_L",
            "Control_R",
            "Alt_L",
            "Alt_R",
            "Super_L",
            "Super_R",
            "Caps_Lock",
            "Num_Lock",
            "Scroll_Lock",
        ):
            return "break"
        # Allow Ctrl+A..Z control codes (e.g. Ctrl+D = 0x04) when Tk supplies char.
        encoded = encode_key_event(event.keysym, event.char)
        if encoded:
            self._worker.send_tx(encoded)
        return "break"

    def _apply_rx_ops(self, ops: list[tuple[str, str]]) -> None:
        if not ops:
            return
        for kind, val in ops:
            if kind == "nl":
                self._text.insert("end-1c", "\n")
                self._cursor_col = 0
            elif kind == "cr":
                self._cursor_col = 0
            elif kind == "bs":
                if self._cursor_col > 0:
                    self._cursor_col -= 1
            elif kind == "tab":
                spaces = 8 - (self._cursor_col % 8)
                self._write_at_cursor(" " * spaces)
            elif kind == "text":
                self._write_at_cursor(val)

    def _write_at_cursor(self, text: str) -> None:
        if not text:
            return
        last_line = int(self._text.index("end-1c").split(".")[0])
        line_end_col = int(self._text.index(f"{last_line}.end").split(".")[1])
        if self._cursor_col < line_end_col:
            overwrite_end = min(line_end_col, self._cursor_col + len(text))
            self._text.delete(
                f"{last_line}.{self._cursor_col}",
                f"{last_line}.{overwrite_end}",
            )
            self._text.insert(f"{last_line}.{self._cursor_col}", text)
        else:
            self._text.insert("end-1c", text)
        self._cursor_col += len(text)

    def _append_notice(self, message: str) -> None:
        last_line = int(self._text.index("end-1c").split(".")[0])
        line_end_col = int(self._text.index(f"{last_line}.end").split(".")[1])
        if line_end_col > 0:
            self._text.insert("end-1c", "\n")
        self._text.insert("end-1c", message + "\n", ("notice",))
        self._cursor_col = 0

    def _trim_scrollback(self) -> None:
        total_lines = int(self._text.index("end-1c").split(".")[0])
        if total_lines > MAX_SCROLLBACK_LINES:
            excess = total_lines - MAX_SCROLLBACK_LINES
            self._text.delete("1.0", f"{excess + 1}.0")

    def _update_status_bar(self, stats: TermStats) -> None:
        self._stats = stats
        port_label = stats.port if stats.port else "—"
        if stats.state == WorkerState.DISCONNECTED and stats.manual_disconnect:
            state_label = "Disconnected (Manual)"
        else:
            state_label = stats.state.value
        self._status_left.configure(
            text=f"Port: {port_label}   |   {stats.baud} 8N1   |   State: {state_label}"
        )
        self._status_right.configure(
            text=(
                f"RX: {format_byte_count(stats.rx_bytes)}   |   "
                f"TX: {format_byte_count(stats.tx_bytes)}   |   "
                f"Retries: TX {stats.tx_retries} / RX {stats.rx_retries}"
            )
        )
        if stats.port and stats.state != WorkerState.DISCONNECTED:
            self._root.title(f"Oasis32 Serial Console — {stats.port}")
        else:
            self._root.title("Oasis32 Serial Console")

    def _poll_events(self) -> None:
        tk = self._tk
        batch: list[tuple[str, object]] = []
        for _ in range(MAX_EVENTS_PER_TICK):
            try:
                batch.append(self._events.get_nowait())
            except queue.Empty:
                break

        if batch:
            text_dirty = False
            latest_stats: TermStats | None = None
            at_bottom = self._text.yview()[1] >= 0.999

            self._text.configure(state=tk.NORMAL)
            try:
                for kind, payload in batch:
                    if kind == "rx":
                        ops = self._decoder.feed(payload)  # type: ignore[arg-type]
                        self._apply_rx_ops(ops)
                        text_dirty = True
                    elif kind == "notice":
                        self._append_notice(str(payload))
                        text_dirty = True
                    elif kind == "stats":
                        latest_stats = payload  # type: ignore[assignment]
                if text_dirty:
                    self._trim_scrollback()
            finally:
                self._text.configure(state=tk.DISABLED)

            if text_dirty and at_bottom:
                self._text.see(tk.END)
            if latest_stats is not None:
                self._update_status_bar(latest_stats)

        self._root.after(GUI_POLL_INTERVAL_MS, self._poll_events)

    def _on_close(self) -> None:
        self._worker.stop()
        self._root.destroy()


def main() -> None:
    parser = argparse.ArgumentParser(
        description="Oasis32 desktop CP437 serial console & OAXF companion."
    )
    parser.add_argument(
        "--port",
        default=None,
        help="Serial port override (default: $OASIS32_PORT or auto-detect CP2102N)",
    )
    parser.add_argument(
        "--baud",
        type=int,
        default=DEFAULT_BAUD,
        help=f"Baud rate (default: {DEFAULT_BAUD})",
    )
    args = parser.parse_args()
    baud = resolve_baud(args.baud)

    # Verify pyserial upfront with a clear install hint before opening the window.
    import_pyserial()

    import tkinter as tk

    root = tk.Tk()
    OasisTermApp(root, explicit_port=args.port, baud=baud)
    root.mainloop()


if __name__ == "__main__":
    main()
