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
import io
import json
import os
import queue
import socket
import sys
import threading
import time
from dataclasses import dataclass, replace
from enum import Enum
from typing import Callable

from cmake_targets import (
    BuildRunner,
    CmakeRepo,
    CmakeTarget,
    CmakeTargetWatcher,
    build_clean_command,
    build_configure_command,
    build_target_command,
    discover_repos,
    ensure_file_api_query,
)
from oaxf_core import (
    BYTE_TIMEOUT_S,
    CTRL_TIMEOUT_S,
    DRAIN_IDLE_S,
    OAXF_MAX_CHUNK,
    OAXF_MAX_RETRIES,
    OAXF_MAX_SIZE,
    OAXF_START_SIZE,
    OaxfCancelledError,
    OaxfError,
    OaxfTransferStats,
    recv_payload,
    send_bytes,
    send_cancel,
    try_parse_start_packet,
)
from oaxf_detect import (
    DEFAULT_BAUD,
    DEFAULT_PROXY_HOST,
    DEFAULT_PROXY_PORT,
    detect_oasis32_port,
    import_pyserial,
    open_serial_handle,
    resolve_baud,
    resolve_proxy_port,
)

MAX_SCROLLBACK_LINES = 5000
GUI_POLL_INTERVAL_MS = 25  # 40 Hz
CMAKE_POLL_INTERVAL_MS = 2000  # passive File API stat() poll
DEFAULT_BUILD_PANEL_WIDTH = 290
RECONNECT_INTERVAL_S = 1.0
SERIAL_READ_TIMEOUT_S = 0.02
MAX_READ_CHUNK = 4096
MAX_EVENTS_PER_TICK = 64
START_DETECT_TIMEOUT_S = 0.15
MAX_RECV_RAM_BYTES = 64 * 1024 * 1024  # 64 MiB
_OAXF_MAGIC_BYTES = b"OAXF"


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
    progress_pct: int | None = None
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


def parse_drop_paths(
    raw: str,
    splitlist_fn: Callable[[str], tuple[str, ...] | list[str]] | None = None,
) -> list[str]:
    """Parse a tkinterdnd2 `<<Drop>>` payload into a list of file paths.

    Handles Tcl brace-wrapped paths containing spaces (e.g. `{C:\\My Docs\\a.txt}`).
    """
    raw = (raw or "").strip()
    if not raw:
        return []
    if splitlist_fn is not None:
        return [str(p) for p in splitlist_fn(raw) if str(p)]

    paths: list[str] = []
    i = 0
    n = len(raw)
    while i < n:
        while i < n and raw[i].isspace():
            i += 1
        if i >= n:
            break
        if raw[i] == "{":
            end = raw.find("}", i + 1)
            if end == -1:
                paths.append(raw[i + 1 :])
                break
            paths.append(raw[i + 1 : end])
            i = end + 1
        else:
            start = i
            while i < n and not raw[i].isspace():
                i += 1
            paths.append(raw[start:i])
    return [p for p in paths if p]


class StartPacketDetector:
    """Sliding-window detector for 12-byte OAXF v1 Start Packets in an RX stream.

    Fast-paths chunks containing no `'O'` (0x4F) byte. Holds candidate `"OAXF"`
    prefixes up to 12 bytes and flushes incomplete prefixes after `timeout_s`
    so literal `"OAXF"` in debug output still renders normally in the terminal.
    """

    def __init__(self, timeout_s: float = START_DETECT_TIMEOUT_S) -> None:
        self._timeout_s = timeout_s
        self._buf = bytearray()
        self._buf_started_at: float | None = None

    def reset(self) -> None:
        self._buf.clear()
        self._buf_started_at = None

    def has_pending(self) -> bool:
        return bool(self._buf)

    def _rescan_tail(self, tail: bytes, now: float, terminal_out: bytearray) -> None:
        n = len(tail)
        for j in range(n):
            if tail[j] != 0x4F:
                continue
            rem = tail[j:]
            prefix_len = min(4, len(rem))
            if rem[:prefix_len] == _OAXF_MAGIC_BYTES[:prefix_len]:
                terminal_out.extend(tail[:j])
                self._buf.extend(rem)
                self._buf_started_at = now
                return
        terminal_out.extend(tail)

    def feed(
        self,
        data: bytes | bytearray | memoryview,
        now: float,
    ) -> tuple[bytes, int | None, bytes]:
        """Feed RX bytes; returns `(terminal_bytes, detected_total_size, leftover)`."""
        if not self._buf and 0x4F not in data:
            return bytes(data), None, b""

        terminal_out = bytearray()
        i = 0
        n = len(data)
        while i < n:
            b = data[i]
            if not self._buf:
                if b == 0x4F:
                    self._buf.append(b)
                    self._buf_started_at = now
                else:
                    terminal_out.append(b)
                i += 1
            elif len(self._buf) < 4:
                if b == _OAXF_MAGIC_BYTES[len(self._buf)]:
                    self._buf.append(b)
                    i += 1
                else:
                    terminal_out.extend(self._buf)
                    self._buf.clear()
                    self._buf_started_at = None
                    # Re-evaluate `b` (it might be 0x4F)
            else:
                self._buf.append(b)
                i += 1
                if len(self._buf) == OAXF_START_SIZE:
                    total = try_parse_start_packet(self._buf)
                    if total is not None:
                        self._buf.clear()
                        self._buf_started_at = None
                        return bytes(terminal_out), total, bytes(data[i:])
                    terminal_out.append(self._buf[0])
                    tail = bytes(self._buf[1:])
                    self._buf.clear()
                    self._buf_started_at = None
                    self._rescan_tail(tail, now, terminal_out)

        return bytes(terminal_out), None, b""

    def flush_expired(self, now: float) -> bytes:
        """Flush buffered candidate bytes if the detection timeout has elapsed."""
        if (
            self._buf
            and self._buf_started_at is not None
            and (now - self._buf_started_at) >= self._timeout_s
        ):
            out = bytes(self._buf)
            self._buf.clear()
            self._buf_started_at = None
            return out
        return b""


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
        self._cancel_transfer = threading.Event()
        self._last_error: str | None = None
        self._next_reconnect_at: float = 0.0
        self._ctrl_timeout_s: float = CTRL_TIMEOUT_S
        self._byte_timeout_s: float = BYTE_TIMEOUT_S
        self._drain_idle_s: float = DRAIN_IDLE_S
        self._max_retries: int = OAXF_MAX_RETRIES
        self._max_recv_bytes: int = MAX_RECV_RAM_BYTES
        self._start_detector = StartPacketDetector()

        self._recv_lock = threading.Lock()
        self._recv_seq: int = 0
        self._active_recv_id: int | None = None
        self._save_target_path: str | None = None
        self._discard_recv: bool = False
        self._pending_save_id: int | None = None
        self._pending_save_data: bytes | None = None
        self._pending_save_stats: OaxfTransferStats | None = None

        self._thread = threading.Thread(
            target=self._run,
            name="oasis-serial-worker",
            daemon=True,
        )

    def start(self) -> None:
        self._thread.start()

    def stop(self, timeout: float = 2.0) -> None:
        self._cancel_transfer.set()
        self._cmds.put(("stop", None))
        if self._thread.is_alive():
            self._thread.join(timeout=timeout)

    def send_tx(self, data: bytes) -> None:
        if data:
            self._cmds.put(("tx", data))

    def request_send_file(
        self,
        path: str,
        chunk_size: int = OAXF_MAX_CHUNK,
        *,
        event_sink: Callable[[dict[str, object]], None] | None = None,
    ) -> None:
        self._cmds.put(("send_file", (path, chunk_size, event_sink)))

    def request_cancel_transfer(self) -> None:
        with self._recv_lock:
            if self._active_recv_id is not None and self._pending_save_id is None:
                self._discard_recv = True
        self._cancel_transfer.set()

    def submit_save_path(self, transfer_id: int, path: str) -> None:
        with self._recv_lock:
            if self._active_recv_id == transfer_id and self._pending_save_id is None:
                self._save_target_path = path
                return
        self._cmds.put(("save_received", (transfer_id, path)))

    def submit_discard_receive(self, transfer_id: int) -> None:
        with self._recv_lock:
            if self._active_recv_id == transfer_id and self._pending_save_id is None:
                self._discard_recv = True
                self._cancel_transfer.set()
                return
        self._cmds.put(("discard_received", transfer_id))

    def request_disconnect(self) -> None:
        self._cancel_transfer.set()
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
            return

        if cmd == "send_file":
            path, chunk_size, event_sink = payload  # type: ignore[misc]
            self._handle_send_file(str(path), int(chunk_size), event_sink=event_sink)
            return

        if cmd == "save_received":
            transfer_id, path = payload  # type: ignore[misc]
            self._handle_save_received(int(transfer_id), str(path))
            return

        if cmd == "discard_received":
            self._handle_discard_received(int(payload))  # type: ignore[arg-type]
            return

    def _write_received_buffer(
        self,
        path: str,
        data: bytes,
        stats: OaxfTransferStats,
    ) -> None:
        try:
            with open(path, "wb") as f:
                f.write(data)
        except OSError as exc:
            self._emit_notice(f"OAXF Receive failed writing {path}: {exc}")
            return
        rate = (stats.total_bytes / stats.elapsed_s) if stats.elapsed_s > 0 else 0.0
        self._emit_notice(
            f"OAXF Receive: wrote {path} ({stats.total_bytes} bytes in "
            f"{stats.elapsed_s:.2f} s, {rate:.0f} B/s, {stats.retries} retries)"
        )

    def _handle_save_received(self, transfer_id: int, path: str) -> None:
        with self._recv_lock:
            if self._pending_save_id != transfer_id or self._pending_save_data is None:
                self._emit_notice("OAXF Receive: nothing to save (transfer no longer active)")
                return
            data = self._pending_save_data
            stats = self._pending_save_stats
            self._pending_save_id = None
            self._pending_save_data = None
            self._pending_save_stats = None
            self._active_recv_id = None

        assert stats is not None
        self._write_received_buffer(path, data, stats)
        self._stats.state = (
            WorkerState.TERMINAL if self._ser is not None else WorkerState.DISCONNECTED
        )
        self._stats.progress_pct = None
        self._emit_stats()

    def _handle_discard_received(self, transfer_id: int) -> None:
        with self._recv_lock:
            if self._pending_save_id != transfer_id or self._pending_save_data is None:
                return
            n = len(self._pending_save_data)
            self._pending_save_id = None
            self._pending_save_data = None
            self._pending_save_stats = None
            self._active_recv_id = None

        self._emit_notice(f"OAXF Receive: discarded {n} unsaved bytes")
        self._stats.state = (
            WorkerState.TERMINAL if self._ser is not None else WorkerState.DISCONNECTED
        )
        self._stats.progress_pct = None
        self._emit_stats()

    def _handle_incoming_start_packet(self, total_size: int) -> None:
        if self._ser is None:
            return
        if self._stats.state == WorkerState.WAITING_TO_SAVE:
            try:
                send_cancel(self._ser)
            except Exception as exc:
                self._handle_serial_drop(exc)
                return
            self._emit_notice(
                "OAXF Receive rejected: previous received file is still waiting to be saved"
            )
            return

        if total_size > self._max_recv_bytes:
            try:
                send_cancel(self._ser)
            except Exception as exc:
                self._handle_serial_drop(exc)
                return
            self._emit_notice(
                f"OAXF Receive rejected: incoming size ({total_size} bytes) "
                f"exceeds {format_byte_count(self._max_recv_bytes)} RAM cap"
            )
            return

        with self._recv_lock:
            self._recv_seq += 1
            transfer_id = self._recv_seq
            self._active_recv_id = transfer_id
            self._save_target_path = None
            self._discard_recv = False

        self._cancel_transfer.clear()
        self._stats.state = WorkerState.RECEIVING
        self._stats.progress_pct = 0
        self._emit_notice(f"OAXF Receive: incoming {total_size} bytes...")
        self._emit_stats()
        self._events.put(("recv_started", (transfer_id, total_size)))

        sink = io.BytesIO()
        last_done = 0
        last_emitted_pct = -1

        def on_progress(done: int, tot: int) -> None:
            nonlocal last_done, last_emitted_pct
            delta = done - last_done
            if delta > 0:
                self._stats.rx_bytes += delta
                last_done = done
            pct = 100 if tot == 0 else int((done * 100) / tot)
            self._stats.progress_pct = pct
            if pct != last_emitted_pct or done == tot:
                last_emitted_pct = pct
                self._emit_stats()

        def on_retry(label: str, attempt: int, reason: str) -> None:
            self._stats.rx_retries += 1
            self._emit_notice(f"OAXF Receive retry #{attempt} on {label} ({reason})")
            self._emit_stats()

        dropped = False
        stats: OaxfTransferStats | None = None
        try:
            stats = recv_payload(
                self._ser,
                total_size,
                sink,
                max_retries=self._max_retries,
                byte_timeout_s=self._byte_timeout_s,
                drain_idle_s=self._drain_idle_s,
                on_progress=on_progress,
                on_retry=on_retry,
                cancel_check=self._cancel_transfer.is_set,
                clock=self._clock,
            )
        except OaxfCancelledError:
            self._emit_notice("OAXF Receive cancelled")
        except OaxfError as exc:
            self._emit_notice(f"OAXF Receive failed: {exc}")
        except Exception as exc:
            dropped = True
            self._stats.progress_pct = None
            self._handle_serial_drop(exc)
        finally:
            self._cancel_transfer.clear()
            if not dropped and self._ser is not None:
                try:
                    self._ser.timeout = SERIAL_READ_TIMEOUT_S
                except Exception:
                    pass

        if stats is None:
            with self._recv_lock:
                self._active_recv_id = None
                self._save_target_path = None
                self._discard_recv = False
            if not dropped and self._ser is not None:
                self._stats.state = WorkerState.TERMINAL
                self._stats.progress_pct = None
                self._emit_stats()
            return

        data = sink.getvalue()
        with self._recv_lock:
            target_path = self._save_target_path
            discard = self._discard_recv
            if discard:
                self._active_recv_id = None
                self._save_target_path = None
                self._discard_recv = False
            elif target_path is not None:
                self._active_recv_id = None
                self._save_target_path = None
                self._discard_recv = False
            else:
                self._pending_save_id = transfer_id
                self._pending_save_data = data
                self._pending_save_stats = stats

        if discard:
            self._emit_notice(f"OAXF Receive: discarded {len(data)} bytes")
            self._stats.state = WorkerState.TERMINAL
            self._stats.progress_pct = None
            self._emit_stats()
        elif target_path is not None:
            self._write_received_buffer(target_path, data, stats)
            self._stats.state = WorkerState.TERMINAL
            self._stats.progress_pct = None
            self._emit_stats()
        else:
            self._stats.state = WorkerState.WAITING_TO_SAVE
            self._stats.progress_pct = None
            self._emit_notice(
                f"OAXF Receive: buffered {len(data)} bytes; waiting for Save As..."
            )
            self._emit_stats()

    def _drain_serial_rx_before_oaxf(self) -> None:
        """Discard any pending terminal RX bytes before starting an OAXF send."""
        if self._ser is None:
            return
        reset_fn = getattr(self._ser, "reset_input_buffer", None)
        if callable(reset_fn):
            reset_fn()
            return
        waiting = getattr(self._ser, "in_waiting", 0) or 0
        if waiting > 0:
            self._ser.read(int(waiting))

    @staticmethod
    def _emit_proxy(
        event_sink: Callable[[dict[str, object]], None] | None,
        msg: dict[str, object],
    ) -> None:
        if event_sink is not None:
            try:
                event_sink(msg)
            except Exception:
                pass

    def _handle_send_file(
        self,
        path: str,
        chunk_size: int,
        *,
        event_sink: Callable[[dict[str, object]], None] | None = None,
    ) -> None:
        if self._ser is None:
            self._emit_notice("cannot send file while disconnected")
            if self._stats.manual_disconnect:
                self._emit_proxy(
                    event_sink,
                    {
                        "type": "done",
                        "ok": False,
                        "fallback": True,
                        "error": "oasis_term is manually disconnected",
                    },
                )
            else:
                self._emit_proxy(
                    event_sink,
                    {
                        "type": "done",
                        "ok": False,
                        "error": "oasis_term is disconnected from Oasis32",
                    },
                )
            return
        if self._stats.state != WorkerState.TERMINAL:
            msg = f"cannot send file while {self._stats.state.value}"
            self._emit_notice(msg)
            self._emit_proxy(event_sink, {"type": "done", "ok": False, "error": msg})
            return
        if not os.path.isfile(path):
            msg = f"file not found: {path}"
            self._emit_notice(f"OAXF Send failed: {msg}")
            self._emit_proxy(event_sink, {"type": "done", "ok": False, "error": msg})
            return
        if not (1 <= chunk_size <= OAXF_MAX_CHUNK):
            msg = f"invalid chunk size {chunk_size}"
            self._emit_notice(f"OAXF Send failed: {msg}")
            self._emit_proxy(event_sink, {"type": "done", "ok": False, "error": msg})
            return

        try:
            with open(path, "rb") as f:
                data = f.read()
        except OSError as exc:
            msg = f"could not read {path}: {exc}"
            self._emit_notice(f"OAXF Send failed: {msg}")
            self._emit_proxy(event_sink, {"type": "done", "ok": False, "error": msg})
            return

        total = len(data)
        if total > OAXF_MAX_SIZE:
            msg = f"file too large ({total} bytes)"
            self._emit_notice(f"OAXF Send failed: {msg}")
            self._emit_proxy(event_sink, {"type": "done", "ok": False, "error": msg})
            return

        name = os.path.basename(path)
        self._cancel_transfer.clear()
        self._stats.state = WorkerState.SENDING
        self._stats.progress_pct = 0
        self._emit_notice(f"OAXF Send: {name} ({total} bytes)...")
        self._emit_stats()
        self._emit_proxy(
            event_sink,
            {
                "type": "start",
                "port": self._stats.port,
                "baud": self._stats.baud,
                "total_bytes": total,
            },
        )

        last_done = 0
        last_emitted_pct = -1

        def on_progress(done: int, tot: int) -> None:
            nonlocal last_done, last_emitted_pct
            delta = done - last_done
            if delta > 0:
                self._stats.tx_bytes += delta
                last_done = done
            pct = 100 if tot == 0 else int((done * 100) / tot)
            self._stats.progress_pct = pct
            if pct != last_emitted_pct or done == tot:
                last_emitted_pct = pct
                self._emit_stats()

        def on_retry(label: str, attempt: int, reason: str) -> None:
            self._stats.tx_retries += 1
            self._emit_notice(f"OAXF Send retry #{attempt} during {label}")
            self._emit_stats()
            self._emit_proxy(
                event_sink,
                {
                    "type": "retry",
                    "label": label,
                    "attempt": attempt,
                    "reason": reason,
                },
            )

        dropped = False
        try:
            self._drain_serial_rx_before_oaxf()
            stats = send_bytes(
                self._ser,
                data,
                chunk_size=chunk_size,
                max_retries=self._max_retries,
                ctrl_timeout_s=self._ctrl_timeout_s,
                on_progress=on_progress,
                on_retry=on_retry,
                cancel_check=self._cancel_transfer.is_set,
                clock=self._clock,
            )
            rate = (stats.total_bytes / stats.elapsed_s) if stats.elapsed_s > 0 else 0.0
            self._emit_notice(
                f"OAXF Send: sent {name} ({stats.total_bytes} bytes in "
                f"{stats.elapsed_s:.2f} s, {rate:.0f} B/s, {stats.retries} retries)"
            )
            self._emit_proxy(
                event_sink,
                {
                    "type": "done",
                    "ok": True,
                    "total_bytes": stats.total_bytes,
                    "elapsed_s": stats.elapsed_s,
                    "retries": stats.retries,
                },
            )
        except OaxfError as exc:
            self._emit_notice(f"OAXF Send failed: {exc}")
            self._emit_proxy(
                event_sink,
                {"type": "done", "ok": False, "error": str(exc)},
            )
        except Exception as exc:
            dropped = True
            self._stats.progress_pct = None
            self._handle_serial_drop(exc)
            self._emit_proxy(
                event_sink,
                {
                    "type": "done",
                    "ok": False,
                    "error": f"serial transfer failed: {exc}",
                },
            )
        finally:
            self._cancel_transfer.clear()
            if not dropped and self._ser is not None:
                try:
                    self._ser.timeout = SERIAL_READ_TIMEOUT_S
                except Exception:
                    pass
                self._stats.state = WorkerState.TERMINAL
                self._stats.progress_pct = None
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
        self._start_detector.reset()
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
        self._start_detector.reset()
        self._stats.port = device
        with self._recv_lock:
            has_pending_save = self._pending_save_id is not None
        self._stats.state = (
            WorkerState.WAITING_TO_SAVE if has_pending_save else WorkerState.TERMINAL
        )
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

            if self._stats.state in (WorkerState.TERMINAL, WorkerState.WAITING_TO_SAVE):
                try:
                    waiting = getattr(self._ser, "in_waiting", 0) or 0
                    read_n = min(MAX_READ_CHUNK, max(1, int(waiting)))
                    chunk = self._ser.read(read_n)
                except Exception as exc:
                    self._handle_serial_drop(exc)
                    continue

                now = self._clock()
                if chunk:
                    term_bytes, detected_total, _leftover = self._start_detector.feed(
                        chunk, now
                    )
                    if term_bytes:
                        self._stats.rx_bytes += len(term_bytes)
                        self._events.put(("rx", term_bytes))
                        self._emit_stats()
                    if detected_total is not None:
                        self._handle_incoming_start_packet(detected_total)
                        continue

                expired = self._start_detector.flush_expired(now)
                if expired:
                    self._stats.rx_bytes += len(expired)
                    self._events.put(("rx", expired))
                    self._emit_stats()


class OasisProxyServer:
    """Loopback TCP NDJSON server delegating `oaxf_send.py` requests to `SerialWorker`."""

    def __init__(
        self,
        worker: SerialWorker,
        *,
        host: str = DEFAULT_PROXY_HOST,
        port: int = DEFAULT_PROXY_PORT,
    ) -> None:
        self._worker = worker
        self._host = host
        self._requested_port = port
        self._sock: socket.socket | None = None
        self._stop_evt = threading.Event()
        self._thread: threading.Thread | None = None
        self.port: int = 0

    def start(self) -> int:
        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        try:
            sock.bind((self._host, self._requested_port))
            sock.listen(4)
            sock.settimeout(0.2)
        except OSError:
            sock.close()
            raise
        self._sock = sock
        self.port = int(sock.getsockname()[1])
        self._thread = threading.Thread(
            target=self._serve,
            name="oasis-proxy-server",
            daemon=True,
        )
        self._thread.start()
        return self.port

    def stop(self, timeout: float = 2.0) -> None:
        self._stop_evt.set()
        sock = self._sock
        self._sock = None
        if sock is not None:
            try:
                sock.close()
            except OSError:
                pass
        if self._thread is not None and self._thread.is_alive():
            self._thread.join(timeout=timeout)

    def _serve(self) -> None:
        while not self._stop_evt.is_set():
            sock = self._sock
            if sock is None:
                break
            try:
                conn, _addr = sock.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            with conn:
                self._handle_client(conn)

    @staticmethod
    def _send_json_line(conn: socket.socket, obj: dict[str, object]) -> bool:
        raw = (json.dumps(obj) + "\n").encode("utf-8")
        try:
            conn.sendall(raw)
            return True
        except OSError:
            return False

    def _handle_client(self, conn: socket.socket) -> None:
        conn.settimeout(2.0)
        buf = bytearray()
        while b"\n" not in buf and len(buf) < 65536:
            try:
                chunk = conn.recv(4096)
            except OSError:
                return
            if not chunk:
                return
            buf.extend(chunk)

        line = bytes(buf.split(b"\n", 1)[0])
        try:
            req = json.loads(line.decode("utf-8"))
        except Exception:
            self._send_json_line(
                conn, {"type": "done", "ok": False, "error": "invalid JSON request"}
            )
            return

        if not isinstance(req, dict) or req.get("cmd") != "send":
            self._send_json_line(
                conn, {"type": "done", "ok": False, "error": "unsupported proxy command"}
            )
            return

        path = req.get("path")
        chunk_size = req.get("chunk_size", OAXF_MAX_CHUNK)
        if not isinstance(path, str) or not isinstance(chunk_size, int):
            self._send_json_line(
                conn, {"type": "done", "ok": False, "error": "invalid send parameters"}
            )
            return

        done_evt = threading.Event()
        send_lock = threading.Lock()

        def event_sink(msg: dict[str, object]) -> None:
            with send_lock:
                ok = self._send_json_line(conn, msg)
            if not ok:
                self._worker.request_cancel_transfer()
            if msg.get("type") == "done":
                done_evt.set()

        self._worker.request_send_file(path, chunk_size, event_sink=event_sink)

        # Monitor socket for early client disconnect (e.g. Ctrl+C in oaxf_send.py).
        conn.settimeout(0.1)
        while not done_evt.is_set() and not self._stop_evt.is_set():
            try:
                peek = conn.recv(1)
                if peek == b"":
                    self._worker.request_cancel_transfer()
                    break
            except socket.timeout:
                continue
            except OSError:
                self._worker.request_cancel_transfer()
                break
        done_evt.wait(timeout=2.0)


class OasisTermApp:
    """Tkinter CP437 serial console window."""

    BG_TERM = "#111318"
    FG_TERM = "#E6E6E6"
    FG_NOTICE = "#7AA2F7"
    FG_BUILD_OUT = "#A9B1D6"
    FG_BUILD_ERR = "#F7768E"
    BG_SELECT = "#2E3C59"
    BG_PANEL = "#161920"
    BG_PANEL_HDR = "#1E222B"
    FG_PANEL = "#D4D8E2"
    FG_PANEL_MUTED = "#788096"
    BG_BTN = "#252A36"
    BG_BTN_ACTIVE = "#32394A"
    BG_STATUS = "#1B1F27"
    FG_STATUS = "#C8CDD5"
    BORDER_STATUS = "#2C323E"

    def __init__(
        self,
        root,
        *,
        explicit_port: str | None = None,
        baud: int,
        dnd_files_token: str | None = None,
        proxy_port: int = DEFAULT_PROXY_PORT,
        repos: list[CmakeRepo] | None = None,
    ) -> None:
        import tkinter as tk
        from tkinter import filedialog, ttk

        self._tk = tk
        self._ttk = ttk
        self._filedialog = filedialog
        self._root = root
        self._baud = baud
        self._dnd_files_token = dnd_files_token
        self._decoder = TerminalDecoder()
        self._cursor_col = 0
        self._last_save_dir: str | None = None
        self._events: queue.Queue[tuple[str, object]] = queue.Queue()
        self._stats = TermStats(baud=baud)
        self._proxy: OasisProxyServer | None = None

        self._repos: list[CmakeRepo] = discover_repos() if repos is None else list(repos)
        self._cmake_watcher = CmakeTargetWatcher(self._repos)
        self._build_panel_visible: bool = bool(self._repos)
        self._tree_item_targets: dict[str, tuple[CmakeTarget, bool]] = {}
        self._pending_send_output: str | None = None
        self._send_group_open: bool = True
        self._all_group_open: bool = True
        self._build_runner = BuildRunner(
            on_output=lambda line, is_err: self._events.put(("build_out", (line, is_err))),
            on_done=lambda ok, cancelled: self._events.put(("build_done", (ok, cancelled))),
        )

        self._root.title("Oasis32 Serial Console")
        default_geom = "1180x620" if self._build_panel_visible else "920x600"
        self._root.geometry(default_geom)
        self._root.minsize(480, 260)
        self._root.configure(bg=self.BG_TERM)

        self._build_widgets()
        self._build_context_menu()
        self._bind_events()
        self._setup_dnd()
        self._poll_cmake_targets(force=True)

        self._worker = SerialWorker(explicit_port, baud, self._events)
        self._worker.start()

        if proxy_port > 0:
            proxy = OasisProxyServer(self._worker, port=proxy_port)
            try:
                bound_port = proxy.start()
                self._proxy = proxy
                self._events.put(
                    (
                        "notice",
                        f"[oasis_term: OAXF send proxy listening on {DEFAULT_PROXY_HOST}:{bound_port}]",
                    )
                )
            except OSError as exc:
                self._events.put(
                    (
                        "notice",
                        f"[oasis_term: OAXF send proxy disabled (port {proxy_port}: {exc})]",
                    )
                )

        self._root.protocol("WM_DELETE_WINDOW", self._on_close)
        self._root.after(GUI_POLL_INTERVAL_MS, self._poll_events)
        self._root.after(CMAKE_POLL_INTERVAL_MS, self._cmake_poll_tick)

    def _build_widgets(self) -> None:
        tk = self._tk
        ttk = self._ttk

        # Horizontal split: optional left Build Targets panel + right Terminal
        self._paned = tk.PanedWindow(
            self._root,
            orient=tk.HORIZONTAL,
            bg=self.BORDER_STATUS,
            sashwidth=4,
            sashrelief=tk.FLAT,
            bd=0,
        )
        self._paned.pack(side=tk.TOP, fill=tk.BOTH, expand=True)

        # Left panel: CMake Build Targets
        self._build_panel = tk.Frame(
            self._paned,
            bg=self.BG_PANEL,
            width=DEFAULT_BUILD_PANEL_WIDTH,
        )

        panel_hdr = tk.Frame(self._build_panel, bg=self.BG_PANEL_HDR, padx=6, pady=4)
        panel_hdr.pack(side=tk.TOP, fill=tk.X)

        tk.Label(
            panel_hdr,
            text="Build Targets",
            bg=self.BG_PANEL_HDR,
            fg=self.FG_PANEL,
            font=("Segoe UI", 9, "bold"),
            anchor=tk.W,
        ).pack(side=tk.LEFT, fill=tk.X, expand=True)

        self._btn_cancel_build = tk.Button(
            panel_hdr,
            text="Cancel",
            command=self._cancel_build,
            bg=self.BG_BTN,
            fg=self.FG_PANEL,
            activebackground=self.BG_BTN_ACTIVE,
            activeforeground=self.FG_TERM,
            disabledforeground=self.FG_PANEL_MUTED,
            font=("Segoe UI", 8),
            relief=tk.FLAT,
            padx=6,
            pady=1,
            bd=0,
            state=tk.DISABLED,
        )
        self._btn_cancel_build.pack(side=tk.RIGHT, padx=(4, 0))

        self._btn_clean = tk.Button(
            panel_hdr,
            text="Clean",
            command=self._clean_repos,
            bg=self.BG_BTN,
            fg=self.FG_PANEL,
            activebackground=self.BG_BTN_ACTIVE,
            activeforeground=self.FG_TERM,
            disabledforeground=self.FG_PANEL_MUTED,
            font=("Segoe UI", 8),
            relief=tk.FLAT,
            padx=6,
            pady=1,
            bd=0,
            state=tk.NORMAL if self._repos else tk.DISABLED,
        )
        self._btn_clean.pack(side=tk.RIGHT, padx=(4, 0))

        self._btn_configure = tk.Button(
            panel_hdr,
            text="Configure",
            command=self._configure_repos,
            bg=self.BG_BTN,
            fg=self.FG_PANEL,
            activebackground=self.BG_BTN_ACTIVE,
            activeforeground=self.FG_TERM,
            disabledforeground=self.FG_PANEL_MUTED,
            font=("Segoe UI", 8),
            relief=tk.FLAT,
            padx=6,
            pady=1,
            bd=0,
            state=tk.NORMAL if self._repos else tk.DISABLED,
        )
        self._btn_configure.pack(side=tk.RIGHT)

        tk.Frame(self._build_panel, bg=self.BORDER_STATUS, height=1).pack(
            side=tk.TOP, fill=tk.X
        )

        tree_frame = tk.Frame(self._build_panel, bg=self.BG_PANEL)
        tree_frame.pack(side=tk.TOP, fill=tk.BOTH, expand=True)

        style = ttk.Style(self._root)
        try:
            style.theme_use("clam")
        except tk.TclError:
            pass
        style.configure(
            "OasisBuild.Treeview",
            background=self.BG_PANEL,
            fieldbackground=self.BG_PANEL,
            foreground=self.FG_PANEL,
            borderwidth=0,
            relief=tk.FLAT,
            font=("Segoe UI", 9),
            rowheight=22,
        )
        style.map(
            "OasisBuild.Treeview",
            background=[("selected", self.BG_SELECT)],
            foreground=[("selected", self.FG_TERM)],
        )

        self._tree_scrollbar = tk.Scrollbar(tree_frame, orient=tk.VERTICAL)
        self._tree_scrollbar.pack(side=tk.RIGHT, fill=tk.Y)

        self._target_tree = ttk.Treeview(
            tree_frame,
            show="tree",
            selectmode="browse",
            style="OasisBuild.Treeview",
            yscrollcommand=self._tree_scrollbar.set,
        )
        self._target_tree.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        self._tree_scrollbar.config(command=self._target_tree.yview)
        self._target_tree.tag_configure(
            "group", foreground=self.FG_NOTICE, font=("Segoe UI", 9, "bold")
        )
        self._target_tree.tag_configure("placeholder", foreground=self.FG_PANEL_MUTED)
        self._target_tree.tag_configure("target", foreground=self.FG_PANEL)

        # Main terminal frame (Text + Scrollbar)
        self._term_frame = tk.Frame(self._paned, bg=self.BG_TERM)

        self._scrollbar = tk.Scrollbar(self._term_frame, orient=tk.VERTICAL)
        self._scrollbar.pack(side=tk.RIGHT, fill=tk.Y)

        self._text = tk.Text(
            self._term_frame,
            bg=self.BG_TERM,
            fg=self.FG_TERM,
            insertbackground=self.FG_TERM,
            blockcursor=True,
            insertontime=550,
            insertofftime=550,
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
            state=tk.NORMAL,
        )
        self._text.pack(side=tk.LEFT, fill=tk.BOTH, expand=True)
        self._scrollbar.config(command=self._text.yview)

        self._text.tag_configure("notice", foreground=self.FG_NOTICE)
        self._text.tag_configure("build_out", foreground=self.FG_BUILD_OUT)
        self._text.tag_configure("build_err", foreground=self.FG_BUILD_ERR)

        if self._build_panel_visible:
            self._paned.add(
                self._build_panel,
                minsize=180,
                width=DEFAULT_BUILD_PANEL_WIDTH,
                stretch="never",
            )
        self._paned.add(self._term_frame, minsize=260, stretch="always")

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
        self._menu.add_command(label="Send file...", command=self._send_file_dialog)
        self._menu.add_command(label="Cancel transfer", command=self._cancel_transfer)
        self._menu.add_separator()
        self._menu.add_command(label="Disconnect", command=self._toggle_connection)
        self._menu_toggle_idx = 7
        self._menu.add_separator()
        self._menu.add_command(
            label="Hide build targets" if self._build_panel_visible else "Show build targets",
            command=self._toggle_build_panel,
        )
        self._menu_build_panel_idx = 9

    def _setup_dnd(self) -> None:
        if self._dnd_files_token is None:
            self._events.put(
                (
                    "notice",
                    "[oasis_term: drag-and-drop unavailable (tkinterdnd2 not installed); "
                    "use right-click -> Send file...]",
                )
            )
            return
        for widget in (self._root, self._text):
            widget.drop_target_register(self._dnd_files_token)
            widget.dnd_bind("<<Drop>>", self._on_drop)

    def _bind_events(self) -> None:
        self._text.bind("<KeyPress>", self._on_key_press)
        self._text.bind("<Control-c>", self._on_ctrl_c)
        self._text.bind("<Control-C>", self._on_ctrl_c)
        self._text.bind("<Control-v>", self._on_ctrl_v)
        self._text.bind("<Control-V>", self._on_ctrl_v)
        self._text.bind("<<Paste>>", lambda _e: "break")
        self._text.bind("<<Cut>>", lambda _e: "break")
        self._text.bind("<<Clear>>", lambda _e: "break")
        self._text.bind("<Button-2>", lambda _e: "break")
        self._text.bind("<Button-3>", self._on_right_click)
        self._text.bind("<Button-1>", lambda _e: self._text.focus_set())
        self._text.bind("<ButtonRelease-1>", self._on_left_release)
        self._target_tree.bind("<ButtonRelease-1>", self._on_target_tree_click)
        self._target_tree.bind("<Button-3>", self._on_right_click)
        self._build_panel.bind("<Button-3>", self._on_right_click)

    def _sync_cursor_mark(self) -> None:
        last_line = int(self._text.index("end-1c").split(".")[0])
        self._text.mark_set(self._tk.INSERT, f"{last_line}.{self._cursor_col}")

    def _on_left_release(self, _event) -> None:
        self._root.after_idle(self._sync_cursor_mark)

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
        self._text.delete("1.0", tk.END)
        self._decoder.reset()
        self._cursor_col = 0
        self._sync_cursor_mark()

    def _toggle_connection(self) -> None:
        if self._stats.manual_disconnect:
            self._worker.request_reconnect()
        else:
            self._worker.request_disconnect()

    def _toggle_build_panel(self) -> None:
        if self._build_panel_visible:
            self._paned.forget(self._build_panel)
            self._build_panel_visible = False
        else:
            self._paned.add(
                self._build_panel,
                before=self._term_frame,
                minsize=180,
                width=DEFAULT_BUILD_PANEL_WIDTH,
                stretch="never",
            )
            self._build_panel_visible = True
            self._poll_cmake_targets(force=False)
        self._root.after_idle(self._text.focus_set)

    def _cmake_poll_tick(self) -> None:
        self._poll_cmake_targets(force=False)
        self._root.after(CMAKE_POLL_INTERVAL_MS, self._cmake_poll_tick)

    def _poll_cmake_targets(self, *, force: bool = False) -> None:
        changed, targets = self._cmake_watcher.poll(force=force)
        if changed:
            self._populate_target_tree(targets)

    def _populate_target_tree(self, targets: list[CmakeTarget]) -> None:
        tk = self._tk
        # Preserve group open/closed state across refreshes.
        existing_roots = self._target_tree.get_children("")
        if len(existing_roots) >= 2:
            self._send_group_open = bool(self._target_tree.item(existing_roots[0], "open"))
            self._all_group_open = bool(self._target_tree.item(existing_roots[1], "open"))

        self._target_tree.delete(*existing_roots)
        self._tree_item_targets.clear()

        send_targets = [t for t in targets if t.is_sendable]

        send_root = self._target_tree.insert(
            "",
            tk.END,
            text=f"Build & Send ({len(send_targets)})",
            open=self._send_group_open,
            tags=("group",),
        )
        if send_targets:
            for target in send_targets:
                iid = self._target_tree.insert(
                    send_root,
                    tk.END,
                    text=target.format_label(),
                    tags=("target",),
                )
                self._tree_item_targets[iid] = (target, True)
        else:
            placeholder = (
                "(no sendable targets)"
                if self._repos
                else "(no CMake repos detected)"
            )
            self._target_tree.insert(
                send_root, tk.END, text=placeholder, tags=("placeholder",)
            )

        all_root = self._target_tree.insert(
            "",
            tk.END,
            text=f"All Targets ({len(targets)})",
            open=self._all_group_open,
            tags=("group",),
        )
        if targets:
            for target in targets:
                iid = self._target_tree.insert(
                    all_root,
                    tk.END,
                    text=target.format_label(),
                    tags=("target",),
                )
                self._tree_item_targets[iid] = (target, False)
        else:
            placeholder = (
                "(not configured — click Configure)"
                if self._repos
                else "(no CMake repos detected)"
            )
            self._target_tree.insert(
                all_root, tk.END, text=placeholder, tags=("placeholder",)
            )

    def _build_env_overrides(self) -> dict[str, str]:
        if self._proxy is not None:
            return {"OASIS32_PROXY_PORT": str(self._proxy.port)}
        return {"OASIS32_PROXY_PORT": "0"}

    def _set_build_buttons_running(self, running: bool) -> None:
        tk = self._tk
        idle_state = tk.DISABLED if (running or not self._repos) else tk.NORMAL
        self._btn_configure.configure(state=idle_state)
        self._btn_clean.configure(state=idle_state)
        self._btn_cancel_build.configure(state=tk.NORMAL if running else tk.DISABLED)

    def _on_target_tree_click(self, event) -> None:
        region = self._target_tree.identify_region(event.x, event.y)
        if region not in ("tree", "cell"):
            return
        iid = self._target_tree.identify_row(event.y)
        if not iid:
            return
        entry = self._tree_item_targets.get(iid)
        if entry is None:
            return
        target, send_after_build = entry
        self._run_target_build(target, send_after_build=send_after_build)
        self._root.after_idle(self._text.focus_set)

    def _run_target_build(
        self,
        target: CmakeTarget,
        *,
        send_after_build: bool = False,
    ) -> None:
        if self._build_runner.is_running():
            self._events.put(("notice", "[oasis_term: a CMake operation is already running]"))
            return

        argv, err = build_target_command(target)
        if err is not None or argv is None:
            self._events.put(("build_out", (f"[cmake: {err}]", True)))
            return

        label = f"[{target.repo.name}] {target.name}"
        if self._build_runner.start(
            [(label, argv, target.repo.source_dir)],
            env_overrides=self._build_env_overrides(),
        ):
            self._pending_send_output = target.send_output if send_after_build else None
            self._set_build_buttons_running(True)

    def _configure_repos(self) -> None:
        self._root.after_idle(self._text.focus_set)
        if self._build_runner.is_running():
            self._events.put(("notice", "[oasis_term: a CMake operation is already running]"))
            return
        if not self._repos:
            self._events.put(("notice", "[oasis_term: no CMake repositories detected]"))
            return

        steps: list[tuple[str, list[str], str]] = []
        for repo in self._repos:
            try:
                ensure_file_api_query(repo.build_dir)
            except OSError as exc:
                self._events.put(
                    (
                        "build_out",
                        (f"[cmake: failed to write File API query for {repo.name}: {exc}]", True),
                    )
                )
                return
            argv, err = build_configure_command(repo)
            if err is not None or argv is None:
                self._events.put(("build_out", (f"[cmake: {repo.name}: {err}]", True)))
                return
            steps.append((f"configure {repo.name}", argv, repo.source_dir))

        if self._build_runner.start(steps, env_overrides=self._build_env_overrides()):
            self._set_build_buttons_running(True)

    def _clean_repos(self) -> None:
        self._root.after_idle(self._text.focus_set)
        if self._build_runner.is_running():
            self._events.put(("notice", "[oasis_term: a CMake operation is already running]"))
            return
        if not self._repos:
            self._events.put(("notice", "[oasis_term: no CMake repositories detected]"))
            return

        steps: list[tuple[str, list[str], str]] = []
        skipped: list[str] = []
        for repo in self._repos:
            argv, err = build_clean_command(repo)
            if err is not None or argv is None:
                skipped.append(f"{repo.name}: {err}")
                continue
            steps.append((f"clean {repo.name}", argv, repo.source_dir))

        for msg in skipped:
            self._events.put(("build_out", (f"[cmake: skipping clean — {msg}]", False)))

        if not steps:
            return

        if self._build_runner.start(steps, env_overrides=self._build_env_overrides()):
            self._set_build_buttons_running(True)

    def _cancel_build(self) -> None:
        self._build_runner.cancel()
        self._root.after_idle(self._text.focus_set)

    def _on_build_done(self, ok: bool, cancelled: bool) -> None:
        pending_send = self._pending_send_output
        self._pending_send_output = None
        self._set_build_buttons_running(False)
        self._poll_cmake_targets(force=False)
        if pending_send and ok and not cancelled:
            if not os.path.isfile(pending_send):
                self._events.put(
                    (
                        "notice",
                        f"[oasis_term: build succeeded, but output file not found: {pending_send}]",
                    )
                )
            else:
                self._worker.request_send_file(pending_send)

    def _send_file_dialog(self) -> None:
        path = self._filedialog.askopenfilename(title="Send File via OAXF")
        if path:
            self._initiate_send_file(path)

    def _prompt_save_as(self, transfer_id: int, total_size: int) -> None:
        kwargs: dict[str, object] = {
            "title": f"Save Received OAXF File ({format_byte_count(total_size)})",
            "initialfile": "",
        }
        if self._last_save_dir:
            kwargs["initialdir"] = self._last_save_dir
        path = self._filedialog.asksaveasfilename(**kwargs)
        if path:
            chosen_dir = os.path.dirname(path)
            if chosen_dir:
                self._last_save_dir = chosen_dir
            self._worker.submit_save_path(transfer_id, path)
        else:
            self._worker.submit_discard_receive(transfer_id)

    def _cancel_transfer(self) -> None:
        self._worker.request_cancel_transfer()

    def _initiate_send_file(self, path: str) -> None:
        if not os.path.isfile(path):
            self._events.put(("notice", f"[oasis_term: not a regular file: {path}]"))
            return
        self._worker.request_send_file(path)

    def _on_drop(self, event) -> str:
        paths = parse_drop_paths(getattr(event, "data", ""), self._root.tk.splitlist)
        if not paths:
            return "break"
        if len(paths) > 1:
            self._events.put(
                (
                    "notice",
                    f"[oasis_term: drop a single file at a time (got {len(paths)} items)]",
                )
            )
            return "break"
        self._initiate_send_file(paths[0])
        return "break"

    def _on_right_click(self, event) -> str:
        tk = self._tk
        self._menu.entryconfigure(
            "Copy",
            state=tk.NORMAL if self._has_selection() else tk.DISABLED,
        )
        can_send = self._stats.state == WorkerState.TERMINAL
        in_transfer = self._stats.state in (WorkerState.SENDING, WorkerState.RECEIVING)
        self._menu.entryconfigure("Send file...", state=tk.NORMAL if can_send else tk.DISABLED)
        self._menu.entryconfigure(
            "Cancel transfer",
            state=tk.NORMAL if in_transfer else tk.DISABLED,
        )
        toggle_label = "Reconnect" if self._stats.manual_disconnect else "Disconnect"
        self._menu.entryconfigure(self._menu_toggle_idx, label=toggle_label)
        panel_label = (
            "Hide build targets" if self._build_panel_visible else "Show build targets"
        )
        self._menu.entryconfigure(self._menu_build_panel_idx, label=panel_label)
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

    def _append_build_line(self, message: str, is_error: bool) -> None:
        last_line = int(self._text.index("end-1c").split(".")[0])
        line_end_col = int(self._text.index(f"{last_line}.end").split(".")[1])
        if line_end_col > 0:
            self._text.insert("end-1c", "\n")
        tag = "build_err" if is_error else "build_out"
        self._text.insert("end-1c", message + "\n", (tag,))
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
        elif (
            stats.progress_pct is not None
            and stats.state in (WorkerState.SENDING, WorkerState.RECEIVING)
        ):
            state_label = f"{stats.state.value} ({stats.progress_pct}%)"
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
            pending_save_prompts: list[tuple[int, int]] = []
            at_bottom = self._text.yview()[1] >= 0.999

            for kind, payload in batch:
                if kind == "rx":
                    ops = self._decoder.feed(payload)  # type: ignore[arg-type]
                    self._apply_rx_ops(ops)
                    text_dirty = True
                elif kind == "notice":
                    self._append_notice(str(payload))
                    text_dirty = True
                elif kind == "build_out":
                    line, is_err = payload  # type: ignore[misc]
                    self._append_build_line(str(line), bool(is_err))
                    text_dirty = True
                elif kind == "build_done":
                    ok, cancelled = payload  # type: ignore[misc]
                    self._on_build_done(bool(ok), bool(cancelled))
                elif kind == "stats":
                    latest_stats = payload  # type: ignore[assignment]
                elif kind == "recv_started":
                    tid, total_sz = payload  # type: ignore[misc]
                    pending_save_prompts.append((int(tid), int(total_sz)))
            if text_dirty:
                self._trim_scrollback()
                self._sync_cursor_mark()

            if text_dirty and at_bottom:
                self._text.see(tk.END)
            if latest_stats is not None:
                self._update_status_bar(latest_stats)

            self._root.after(GUI_POLL_INTERVAL_MS, self._poll_events)
            for tid, total_sz in pending_save_prompts:
                self._root.after(
                    1,
                    lambda t=tid, s=total_sz: self._prompt_save_as(t, s),
                )
            return

        self._root.after(GUI_POLL_INTERVAL_MS, self._poll_events)

    def _on_close(self) -> None:
        self._build_runner.stop()
        if self._proxy is not None:
            self._proxy.stop()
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
    parser.add_argument(
        "--proxy-port",
        type=int,
        default=None,
        help=(
            f"Loopback TCP port for oaxf_send.py delegation "
            f"(default: $OASIS32_PROXY_PORT or {DEFAULT_PROXY_PORT}; 0 to disable)"
        ),
    )
    args = parser.parse_args()
    baud = resolve_baud(args.baud)
    proxy_port = resolve_proxy_port(args.proxy_port)

    # Verify pyserial upfront with a clear install hint before opening the window.
    import_pyserial()

    import tkinter as tk

    dnd_files_token: str | None = None
    try:
        from tkinterdnd2 import DND_FILES, TkinterDnD  # type: ignore

        root = TkinterDnD.Tk()
        dnd_files_token = DND_FILES
    except ImportError:
        root = tk.Tk()

    OasisTermApp(
        root,
        explicit_port=args.port,
        baud=baud,
        dnd_files_token=dnd_files_token,
        proxy_port=proxy_port,
    )
    root.mainloop()


if __name__ == "__main__":
    main()
