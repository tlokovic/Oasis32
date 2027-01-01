#!/usr/bin/env python3
"""Unit tests for tools/oasis_term.py and detect_oasis32_port in tools/oaxf_detect.py."""

from __future__ import annotations

import io
import os
import queue
import sys
import tempfile
import threading
import time
import unittest
from types import SimpleNamespace
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import oaxf_core
import oaxf_detect
import oaxf_send
import oasis_term
from test_oaxf_core import make_paired_serial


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

    def test_resolve_proxy_port(self) -> None:
        with patch.dict(os.environ, {}, clear=False):
            os.environ.pop("OASIS32_PROXY_PORT", None)
            self.assertEqual(oaxf_detect.resolve_proxy_port(), 15668)
            self.assertEqual(oaxf_detect.resolve_proxy_port(0), 0)
            self.assertEqual(oaxf_detect.resolve_proxy_port(19999), 19999)
        with patch.dict(os.environ, {"OASIS32_PROXY_PORT": "17777"}, clear=False):
            self.assertEqual(oaxf_detect.resolve_proxy_port(), 17777)
            self.assertEqual(oaxf_detect.resolve_proxy_port(18888), 18888)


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

    def test_parse_drop_paths(self) -> None:
        self.assertEqual(oasis_term.parse_drop_paths(""), [])
        self.assertEqual(
            oasis_term.parse_drop_paths(r"C:\tmp\foo.txt"),
            [r"C:\tmp\foo.txt"],
        )
        self.assertEqual(
            oasis_term.parse_drop_paths(r"{C:\My Docs\foo bar.txt}"),
            [r"C:\My Docs\foo bar.txt"],
        )
        self.assertEqual(
            oasis_term.parse_drop_paths(r"{C:\a b\1.bin} C:\c\2.bin"),
            [r"C:\a b\1.bin", r"C:\c\2.bin"],
        )
        self.assertEqual(
            oasis_term.parse_drop_paths("ignored", splitlist_fn=lambda _s: ("x", "y")),
            ["x", "y"],
        )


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


class TestStartPacketDetector(unittest.TestCase):
    def test_fast_path_no_magic_byte(self) -> None:
        det = oasis_term.StartPacketDetector(timeout_s=0.15)
        term, total, leftover = det.feed(b"hello world\n", now=1.0)
        self.assertEqual(term, b"hello world\n")
        self.assertIsNone(total)
        self.assertEqual(leftover, b"")
        self.assertFalse(det.has_pending())

    def test_literal_oaxf_in_debug_text_flushes_normally(self) -> None:
        det = oasis_term.StartPacketDetector(timeout_s=0.15)
        term, total, _ = det.feed(b"msg: OAXF debug line!\n", now=1.0)
        self.assertIsNone(total)
        self.assertEqual(term, b"msg: OAXF debug line!\n")
        self.assertFalse(det.has_pending())

    def test_incomplete_oaxf_flushes_after_timeout(self) -> None:
        det = oasis_term.StartPacketDetector(timeout_s=0.15)
        term, total, _ = det.feed(b"hi OAXF", now=10.0)
        self.assertEqual(term, b"hi ")
        self.assertIsNone(total)
        self.assertTrue(det.has_pending())
        self.assertEqual(det.flush_expired(10.10), b"")
        self.assertEqual(det.flush_expired(10.16), b"OAXF")
        self.assertFalse(det.has_pending())

    def test_split_start_packet_and_overlapping_prefixes(self) -> None:
        pkt = oaxf_core.encode_start_packet(12345)
        det = oasis_term.StartPacketDetector(timeout_s=0.15)

        # Split across 3 chunks with leading 'O' overlap ("OOAXF...")
        t1, tot1, _ = det.feed(b"pre O" + pkt[:2], now=1.0)
        self.assertEqual(t1, b"pre O")
        self.assertIsNone(tot1)
        t2, tot2, _ = det.feed(pkt[2:7], now=1.02)
        self.assertEqual(t2, b"")
        self.assertIsNone(tot2)
        t3, tot3, left3 = det.feed(pkt[7:] + b"tail", now=1.04)
        self.assertEqual(t3, b"")
        self.assertEqual(tot3, 12345)
        self.assertEqual(left3, b"tail")

        # Overlapping "OAXF" immediately before a real Start Packet
        t4, tot4, left4 = det.feed(b"OAXF" + pkt, now=2.0)
        self.assertEqual(t4, b"OAXF")
        self.assertEqual(tot4, 12345)
        self.assertEqual(left4, b"")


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

    def test_send_file_success_and_retry_accounting(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        seen = {"writes": 0}

        def corrupt_first_start(raw: bytes) -> bytes:
            seen["writes"] += 1
            if seen["writes"] == 1:
                mutated = bytearray(raw)
                mutated[-1] ^= 0xFF
                return bytes(mutated)
            return raw

        host_ep, dev_ep = make_paired_serial(a_to_b=corrupt_first_start)
        host_ep.close = lambda: None  # type: ignore[attr-defined]

        payload = b"Oasis32 drag-and-drop OAXF payload!\n" * 40
        rx_sink = io.BytesIO()
        rx_exc: list[BaseException] = []

        def device_rx() -> None:
            try:
                total, _ = oaxf_core.recv_start_packet(
                    dev_ep, drain_idle_s=0.01, poll_slice_s=0.01
                )
                oaxf_core.recv_payload(
                    dev_ep, total, rx_sink, drain_idle_s=0.01, poll_slice_s=0.01
                )
            except BaseException as exc:  # pragma: no cover
                rx_exc.append(exc)

        with tempfile.NamedTemporaryFile(delete=False) as tmp:
            tmp.write(payload)
            tmp_path = tmp.name

        rx_thread = threading.Thread(target=device_rx, daemon=True)
        rx_thread.start()

        worker = oasis_term.SerialWorker(
            "COM3",
            921600,
            ev_q,
            port_detector=lambda p: (p or "COM3", "Mock CP210x", None),
            port_opener=lambda _p, _b, **_kw: host_ep,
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
            worker.request_send_file(tmp_path, chunk_size=200)
            events = self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "notice" and "OAXF Send: sent " in str(v) for k, v in evs
                ),
                timeout=5.0,
            )
            # Ensure worker returned cleanly to TERMINAL with updated counters.
            stats_events = [v for k, v in events if k == "stats"]
            final_stats = stats_events[-1]
            if final_stats.state != oasis_term.WorkerState.TERMINAL:  # type: ignore[union-attr]
                more = self._drain_until(
                    ev_q,
                    lambda evs: any(
                        k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                        for k, v in evs
                    ),
                )
                final_stats = [v for k, v in more if k == "stats"][-1]

            self.assertEqual(final_stats.state, oasis_term.WorkerState.TERMINAL)  # type: ignore[union-attr]
            self.assertEqual(final_stats.tx_bytes, len(payload))  # type: ignore[union-attr]
            self.assertEqual(final_stats.tx_retries, 1)  # type: ignore[union-attr]
        finally:
            worker.stop()
            rx_thread.join(timeout=3.0)
            os.unlink(tmp_path)

        if rx_exc:
            raise rx_exc[0]
        self.assertEqual(rx_sink.getvalue(), payload)

    def test_send_file_timeout_returns_to_terminal_without_drop(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        ser = _MockSerial()
        worker = oasis_term.SerialWorker(
            "COM3",
            921600,
            ev_q,
            port_detector=lambda p: (p or "COM3", "Mock CP210x", None),
            port_opener=lambda _p, _b, **_kw: ser,
            reconnect_interval_s=0.05,
        )
        worker._ctrl_timeout_s = 0.08
        worker.start()

        with tempfile.NamedTemporaryFile(delete=False) as tmp:
            tmp.write(b"hello")
            tmp_path = tmp.name

        try:
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            worker.request_send_file(tmp_path)
            events = self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "notice" and "OAXF Send failed: timed out" in str(v)
                    for k, v in evs
                ),
                timeout=3.0,
            )
            self.assertFalse(ser.closed)
            # Verify return to TERMINAL state
            if not any(
                k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                for k, v in events[-2:]
            ):
                self._drain_until(
                    ev_q,
                    lambda evs: any(
                        k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                        for k, v in evs
                    ),
                )
        finally:
            worker.stop()
            os.unlink(tmp_path)

    def test_send_file_local_cancel(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        ser = _MockSerial()
        worker = oasis_term.SerialWorker(
            "COM3",
            921600,
            ev_q,
            port_detector=lambda p: (p or "COM3", "Mock CP210x", None),
            port_opener=lambda _p, _b, **_kw: ser,
            reconnect_interval_s=0.05,
        )
        worker._ctrl_timeout_s = 5.0
        worker.start()

        with tempfile.NamedTemporaryFile(delete=False) as tmp:
            tmp.write(b"cancel me")
            tmp_path = tmp.name

        try:
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            worker.request_send_file(tmp_path)
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.state == oasis_term.WorkerState.SENDING  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            worker.request_cancel_transfer()
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "notice" and "cancelled locally" in str(v) for k, v in evs
                ),
                timeout=3.0,
            )
            self.assertFalse(ser.closed)
        finally:
            worker.stop()
            os.unlink(tmp_path)

    def test_auto_receive_save_after_completion_and_reject_second_while_unsaved(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        host_ep, dev_ep = make_paired_serial()
        host_ep.close = lambda: None  # type: ignore[attr-defined]

        payload = b"Oasis32 auto-received file contents!\n" * 25
        worker = oasis_term.SerialWorker(
            "COM3",
            921600,
            ev_q,
            port_detector=lambda p: (p or "COM3", "Mock CP210x", None),
            port_opener=lambda _p, _b, **_kw: host_ep,
            reconnect_interval_s=0.05,
        )
        worker._drain_idle_s = 0.01
        worker.start()

        with tempfile.TemporaryDirectory() as tmpdir:
            out_path = os.path.join(tmpdir, "saved.bin")
            try:
                self._drain_until(
                    ev_q,
                    lambda evs: any(
                        k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                        for k, v in evs
                    ),
                )

                # Device sends a file via OAXF
                tx_stats = oaxf_core.send_bytes(dev_ep, payload, chunk_size=200, poll_slice_s=0.01)
                self.assertEqual(tx_stats.total_bytes, len(payload))

                events = self._drain_until(
                    ev_q,
                    lambda evs: any(
                        k == "stats" and v.state == oasis_term.WorkerState.WAITING_TO_SAVE  # type: ignore[union-attr]
                        for k, v in evs
                    ),
                    timeout=3.0,
                )
                recv_ev = [v for k, v in events if k == "recv_started"]
                self.assertEqual(len(recv_ev), 1)
                transfer_id, total_sz = recv_ev[0]  # type: ignore[misc]
                self.assertEqual(total_sz, len(payload))

                # While in WAITING_TO_SAVE, normal terminal text still arrives...
                dev_ep.write(b"Sent ok\n")
                self._drain_until(
                    ev_q,
                    lambda evs: b"Sent ok\n" in b"".join(v for k, v in evs if k == "rx"),  # type: ignore[misc]
                )

                # ...and a second incoming OAXF Start Packet is rejected with CANCEL!
                with self.assertRaises(oaxf_core.OaxfCancelledError) as ctx:
                    oaxf_core.send_bytes(dev_ep, b"second", poll_slice_s=0.01)
                self.assertTrue(ctx.exception.by_peer)

                # Now user clicks Save in the dialog -> writes original buffer intact
                worker.submit_save_path(transfer_id, out_path)
                self._drain_until(
                    ev_q,
                    lambda evs: any(
                        k == "notice" and "OAXF Receive: wrote " in str(v) for k, v in evs
                    ),
                    timeout=3.0,
                )
                with open(out_path, "rb") as f:
                    self.assertEqual(f.read(), payload)
            finally:
                worker.stop()

    def test_auto_receive_cancel_while_streaming_sends_cancel_to_sender(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        host_ep, dev_ep = make_paired_serial()
        host_ep.close = lambda: None  # type: ignore[attr-defined]

        worker = oasis_term.SerialWorker(
            "COM3",
            921600,
            ev_q,
            port_detector=lambda p: (p or "COM3", "Mock CP210x", None),
            port_opener=lambda _p, _b, **_kw: host_ep,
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
            # Send Start Packet for 1000 bytes; worker replies READY and blocks for Data Packet 0
            dev_ep.write(oaxf_core.encode_start_packet(1000))
            self.assertEqual(dev_ep.read(1), bytes([oaxf_core.OAXF_CTRL_READY]))

            events = self._drain_until(
                ev_q,
                lambda evs: any(k == "recv_started" for k, _ in evs),
            )
            transfer_id, _ = [v for k, v in events if k == "recv_started"][0]  # type: ignore[misc]

            # User clicks Cancel while still receiving
            worker.submit_discard_receive(transfer_id)
            ctrl = b""
            deadline = time.monotonic() + 2.0
            while not ctrl and time.monotonic() < deadline:
                ctrl = dev_ep.read(1)
            self.assertEqual(ctrl, bytes([oaxf_core.OAXF_CTRL_CANCEL]))
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
        finally:
            worker.stop()

    def test_auto_receive_rejects_above_ram_cap(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        host_ep, dev_ep = make_paired_serial()
        host_ep.close = lambda: None  # type: ignore[attr-defined]

        worker = oasis_term.SerialWorker(
            "COM3",
            921600,
            ev_q,
            port_detector=lambda p: (p or "COM3", "Mock CP210x", None),
            port_opener=lambda _p, _b, **_kw: host_ep,
            reconnect_interval_s=0.05,
        )
        worker._max_recv_bytes = 1024
        worker.start()
        try:
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "stats" and v.state == oasis_term.WorkerState.TERMINAL  # type: ignore[union-attr]
                    for k, v in evs
                ),
            )
            with self.assertRaises(oaxf_core.OaxfCancelledError) as ctx:
                oaxf_core.send_bytes(dev_ep, b"x" * 2048, poll_slice_s=0.01)
            self.assertTrue(ctx.exception.by_peer)
            self._drain_until(
                ev_q,
                lambda evs: any(
                    k == "notice" and "RAM cap" in str(v) for k, v in evs
                ),
            )
        finally:
            worker.stop()


class TestProxyServer(unittest.TestCase):
    def _wait_state(
        self,
        ev_q: queue.Queue[tuple[str, object]],
        target: oasis_term.WorkerState,
        timeout: float = 2.0,
    ) -> None:
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            try:
                k, v = ev_q.get(timeout=0.05)
            except queue.Empty:
                continue
            if k == "stats" and v.state == target:  # type: ignore[union-attr]
                return
        self.fail(f"worker did not reach state {target}")

    def test_proxy_send_end_to_end_with_retry_streaming(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        seen = {"writes": 0}

        def corrupt_first(raw: bytes) -> bytes:
            seen["writes"] += 1
            if seen["writes"] == 1:
                m = bytearray(raw)
                m[-1] ^= 0xFF
                return bytes(m)
            return raw

        host_ep, dev_ep = make_paired_serial(a_to_b=corrupt_first)
        host_ep.close = lambda: None  # type: ignore[attr-defined]

        payload = b"CMake send_target via oasis_term proxy!\n" * 30
        rx_sink = io.BytesIO()
        rx_exc: list[BaseException] = []

        def device_rx() -> None:
            try:
                total, _ = oaxf_core.recv_start_packet(
                    dev_ep, drain_idle_s=0.01, poll_slice_s=0.01
                )
                oaxf_core.recv_payload(
                    dev_ep, total, rx_sink, drain_idle_s=0.01, poll_slice_s=0.01
                )
            except BaseException as exc:  # pragma: no cover
                rx_exc.append(exc)

        with tempfile.NamedTemporaryFile(delete=False) as tmp:
            tmp.write(payload)
            tmp_path = tmp.name

        rx_thread = threading.Thread(target=device_rx, daemon=True)
        rx_thread.start()

        worker = oasis_term.SerialWorker(
            "COM3",
            921600,
            ev_q,
            port_detector=lambda p: (p or "COM3", "Mock CP210x", None),
            port_opener=lambda _p, _b, **_kw: host_ep,
            reconnect_interval_s=0.05,
        )
        worker.start()
        proxy = oasis_term.OasisProxyServer(worker, port=0)
        bound_port = proxy.start()

        starts: list[tuple[str, int, int]] = []
        retries: list[tuple[str, int, str]] = []
        try:
            self._wait_state(ev_q, oasis_term.WorkerState.TERMINAL)
            handled, stats, err = oaxf_send.send_via_proxy(
                tmp_path,
                chunk_size=200,
                port=bound_port,
                on_start=lambda p, b, t: starts.append((p, b, t)),
                on_retry=lambda lbl, att, rsn: retries.append((lbl, att, rsn)),
            )
            self.assertTrue(handled)
            self.assertIsNone(err)
            assert stats is not None
            self.assertEqual(stats.total_bytes, len(payload))
            self.assertEqual(stats.retries, 1)
            self.assertEqual(starts, [("COM3", 921600, len(payload))])
            self.assertEqual(len(retries), 1)
        finally:
            proxy.stop()
            worker.stop()
            rx_thread.join(timeout=3.0)
            os.unlink(tmp_path)

        if rx_exc:
            raise rx_exc[0]
        self.assertEqual(rx_sink.getvalue(), payload)

    def test_proxy_error_and_manual_disconnect_fallback(self) -> None:
        ev_q: queue.Queue[tuple[str, object]] = queue.Queue()
        ser = _MockSerial()
        worker = oasis_term.SerialWorker(
            "COM3",
            921600,
            ev_q,
            port_detector=lambda p: (p or "COM3", "Mock CP210x", None),
            port_opener=lambda _p, _b, **_kw: ser,
            reconnect_interval_s=0.05,
        )
        worker._ctrl_timeout_s = 0.08
        worker.start()
        proxy = oasis_term.OasisProxyServer(worker, port=0)
        bound_port = proxy.start()

        with tempfile.NamedTemporaryFile(delete=False) as tmp:
            tmp.write(b"proxy test")
            tmp_path = tmp.name

        try:
            self._wait_state(ev_q, oasis_term.WorkerState.TERMINAL)

            # 1. Timeout propagates error with handled=True
            handled, stats, err = oaxf_send.send_via_proxy(tmp_path, port=bound_port)
            self.assertTrue(handled)
            self.assertIsNone(stats)
            self.assertIn("timed out", err or "")

            # 2. Manual disconnect -> proxy signals transparent fallback (handled=False)
            worker.request_disconnect()
            self._wait_state(ev_q, oasis_term.WorkerState.DISCONNECTED)
            handled, stats, err = oaxf_send.send_via_proxy(tmp_path, port=bound_port)
            self.assertFalse(handled)
            self.assertIsNone(stats)
            self.assertIsNone(err)
        finally:
            proxy.stop()
            worker.stop()
            os.unlink(tmp_path)

        # 3. Proxy stopped -> transparent fallback (handled=False)
        handled, stats, err = oaxf_send.send_via_proxy(
            __file__, port=bound_port, connect_timeout_s=0.05
        )
        self.assertFalse(handled)
        self.assertIsNone(stats)
        self.assertIsNone(err)



if __name__ == '__main__':
    unittest.main()
