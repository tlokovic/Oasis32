#!/usr/bin/env python3
"""Unit tests for tools/oasis_term.py and detect_oasis32_port in tools/oaxf_detect.py."""

from __future__ import annotations

import os
import queue
import sys
import threading
import time
import unittest
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import oaxf_detect
import oasis_term


class TestDetectPort(unittest.TestCase):
    def _fake_list_ports(self, ports):
        return SimpleNamespace(comports=lambda: list(ports))

    def test_explicit_port_takes_precedence(self) -> None:
        dev, desc, err = oaxf_detect.detect_oasis32_port(
            "COM9",
            list_ports_mod=self._fake_list_ports([]),
        )
        self.assertEqual((dev, desc, err), ("COM9", None, None))

    def test_env_port_used_when_no_explicit_port(self) -> None:
        with patch.dict(os.environ, {"OASIS32_PORT": "COM7"}, clear=False):
            dev, desc, err = oaxf_detect.detect_oasis32_port(
                None,
                list_ports_mod=self._fake_list_ports([]),
            )
        self.assertEqual((dev, desc, err), ("COM7", None, None))

    def test_auto_detect_single_cp2102n(self) -> None:
        port = SimpleNamespace(
            device="COM3",
            description="Silicon Labs CP210x USB to UART Bridge (COM3)",
            vid=oaxf_detect.CP210X_VID,
            pid=oaxf_detect.CP210X_PID,
        )
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("OASIS32_PORT", None)
            dev, desc, err = oaxf_detect.detect_oasis32_port(
                None,
                list_ports_mod=self._fake_list_ports([port]),
            )
        self.assertEqual(dev, "COM3")
        self.assertIn("CP210x", desc or "")
        self.assertIsNone(err)

    def test_no_ports_returns_error_without_exiting(self) -> None:
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("OASIS32_PORT", None)
            dev, desc, err = oaxf_detect.detect_oasis32_port(
                None,
                list_ports_mod=self._fake_list_ports([]),
            )
        self.assertIsNone(dev)
        self.assertIsNone(desc)
        self.assertIn("no serial ports", err or "")

    def test_multiple_cp210x_returns_error(self) -> None:
        p1 = SimpleNamespace(device="COM3", description="CP210x A", vid=0x10C4, pid=0xEA60)
        p2 = SimpleNamespace(device="COM4", description="CP210x B", vid=0x10C4, pid=0xEA60)
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("OASIS32_PORT", None)
            dev, _desc, err = oaxf_detect.detect_oasis32_port(
                None,
                list_ports_mod=self._fake_list_ports([p1, p2]),
            )
        self.assertIsNone(dev)
        self.assertIn("multiple CP210x", err or "")


class TestTerminalDecoder(unittest.TestCase):
    def test_cp437_box_drawing_and_ascii(self) -> None:
        dec = oasis_term.TerminalDecoder()
        ops = dec.feed(b"Hi \xda\xc4\xbf!")
        self.assertEqual(ops, [("text", "Hi ┌─┐!")])

    def test_crlf_and_split_crlf(self) -> None:
        dec = oasis_term.TerminalDecoder()
        self.assertEqual(dec.feed(b"a\r\nb\n"), [("text", "a"), ("nl", ""), ("text", "b"), ("nl", "")])

        # Split \r\n across two chunks must still emit one newline.
        self.assertEqual(dec.feed(b"hello\r"), [("text", "hello")])
        self.assertEqual(dec.feed(b"\nworld"), [("nl", ""), ("text", "world")])

    def test_bare_cr_overwrite_bs_tab_and_nul(self) -> None:
        dec = oasis_term.TerminalDecoder()
        ops = dec.feed(b"10%\r50%\x00\b\t!")
        self.assertEqual(
            ops,
            [
                ("text", "10%"),
                ("cr", ""),
                ("text", "50%"),
                ("bs", ""),
                ("tab", ""),
                ("text", "!"),
            ],
        )


class TestEncodingAndFormatting(unittest.TestCase):
    def test_encode_key_event(self) -> None:
        self.assertEqual(oasis_term.encode_key_event("Return", "\r"), b"\n")
        self.assertEqual(oasis_term.encode_key_event("KP_Enter", ""), b"\n")
        self.assertEqual(oasis_term.encode_key_event("BackSpace", "\x08"), b"\x08")
        self.assertEqual(oasis_term.encode_key_event("Tab", "\t"), b"\t")
        self.assertEqual(oasis_term.encode_key_event("Escape", "\x1b"), b"\x1b")
        self.assertEqual(oasis_term.encode_key_event("a", "a"), b"a")
        self.assertEqual(oasis_term.encode_key_event("box", "─"), b"\xc4")
        self.assertEqual(oasis_term.encode_key_event("emoji", "🚀"), b"")

    def test_encode_paste_text(self) -> None:
        self.assertEqual(
            oasis_term.encode_paste_text("line1\r\nline2\rline3\n─🚀"),
            b"line1\nline2\nline3\n\xc4",
        )

    def test_format_byte_count(self) -> None:
        self.assertEqual(oasis_term.format_byte_count(0), "0 B")
        self.assertEqual(oasis_term.format_byte_count(1023), "1023 B")
        self.assertEqual(oasis_term.format_byte_count(1024), "1.0 KiB")
        self.assertEqual(oasis_term.format_byte_count(1024 * 1024), "1.00 MiB")


class _MockSerial:
    def __init__(self) -> None:
        self._rx = bytearray()
        self._lock = threading.Lock()
        self.tx = bytearray()
        self.closed = False
        self.fail_next_read: Exception | None = None

    @property
    def in_waiting(self) -> int:
        with self._lock:
            return len(self._rx)

    def push_rx(self, data: bytes) -> None:
        with self._lock:
            self._rx.extend(data)

    def read(self, size: int = 1) -> bytes:
        with self._lock:
            if self.fail_next_read is not None:
                exc = self.fail_next_read
                self.fail_next_read = None
                raise exc
            if self._rx:
                out = bytes(self._rx[:size])
                del self._rx[:size]
                return out
        time.sleep(0.005)
        return b""

    def write(self, data: bytes) -> int:
        with self._lock:
            self.tx.extend(data)
        return len(data)

    def flush(self) -> None:
        pass

    def close(self) -> None:
        self.closed = True


class TestSerialWorker(unittest.TestCase):
    def _drain_until(
        self,
        ev_q: queue.Queue[tuple[str, object]],
        predicate,
        timeout: float = 2.0,
    ) -> list[tuple[str, object]]:
        seen: list[tuple[str, object]] = []
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                ev = ev_q.get(timeout=0.05)
            except queue.Empty:
                continue
            seen.append(ev)
            if predicate(seen):
                return seen
        self.fail(f"condition not met within {timeout}s; events={seen}")

    def test_connect_rx_tx_manual_disconnect_and_reconnect(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        handles: list[_MockSerial] = []

        def opener(_port, _baud, **_kwargs):
            ser = _MockSerial()
            handles.append(ser)
            return ser

        worker = oasis_term.SerialWorker(
            "COM3",
            921600,
            ev_q,
            port_detector=lambda p: (p or "COM3", "Mock CP210x", None),
            port_opener=opener,
            reconnect_interval_s=0.05,
        )
        worker.start()
        try:
            # Wait for connection
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            self.assertEqual(len(handles), 1)

            # RX + TX
            handles[0].push_rx(b"hello")
            worker.send_tx(b"ok\n")
            events = self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.rx_bytes == 5 and v.tx_bytes == 3  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            self.assertTrue(any(k == "rx" and v == b"hello" for k, v in events))
            self.assertEqual(bytes(handles[0].tx), b"ok\n")

            # Manual disconnect closes handle and pauses auto-reconnect
            worker.request_disconnect()
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats"
                    and v.state == oasis_term.WorkerState.DISCONNECTED  # type: ignore[union-attr]
                    and v.manual_disconnect  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            self.assertTrue(handles[0].closed)
            time.sleep(0.12)
            self.assertEqual(len(handles), 1, "manual disconnect must pause auto-reconnect")

            # Manual reconnect opens a fresh handle
            worker.request_reconnect()
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats"
                    and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                    and not v.manual_disconnect  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            self.assertEqual(len(handles), 2)
        finally:
            worker.stop()

    def test_auto_reconnect_after_usb_unplug(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        handles: list[_MockSerial] = []
        plugged = {"ok": True}

        def detector(p):
            if plugged["ok"]:
                return (p or "COM3", "Mock CP210x", None)
            return (None, None, "error: no serial ports detected.")

        def opener(_port, _baud, **_kwargs):
            ser = _MockSerial()
            handles.append(ser)
            return ser

        worker = oasis_term.SerialWorker(
            None,
            921600,
            ev_q,
            port_detector=detector,
            port_opener=opener,
            reconnect_interval_s=0.05,
        )
        worker.start()
        try:
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            # Simulate USB unplug
            plugged["ok"] = False
            handles[0].fail_next_read = OSError("device disconnected")
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.state == oasis_term.WorkerState.DISCONNECTED  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            self.assertTrue(handles[0].closed)

            # Simulate USB replug -> auto-reconnects without manual action
            plugged["ok"] = True
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            self.assertEqual(len(handles), 2)
        finally:
            worker.stop()


if __name__ == "__main__":
    unittest.main()
