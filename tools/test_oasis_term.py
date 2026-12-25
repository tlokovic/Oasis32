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

import cmake_targets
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


class TestCmakeTargets(unittest.TestCase):
    @staticmethod
    def _write_file_api_reply(
        build_dir: str,
        index_name: str,
        targets: list[tuple[str, str] | dict[str, object]],
    ) -> str:
        import json

        reply_dir = os.path.join(build_dir, ".cmake", "api", "v1", "reply")
        os.makedirs(reply_dir, exist_ok=True)
        cm_targets = []
        for idx, spec in enumerate(targets):
            if isinstance(spec, dict):
                t_payload = dict(spec)
                t_name = str(t_payload["name"])
            else:
                t_name, t_type = spec
                t_payload = {"name": t_name, "type": t_type}
            t_file = f"target-{t_name}-{idx}.json"
            with open(os.path.join(reply_dir, t_file), "w", encoding="utf-8") as f:
                json.dump(t_payload, f)
            cm_targets.append({"name": t_name, "id": f"{t_name}::@", "jsonFile": t_file})

        cm_file = "codemodel-v2-test.json"
        with open(os.path.join(reply_dir, cm_file), "w", encoding="utf-8") as f:
            json.dump({"configurations": [{"name": "Debug", "targets": cm_targets}]}, f)

        index_path = os.path.join(reply_dir, index_name)
        with open(index_path, "w", encoding="utf-8") as f:
            json.dump(
                {
                    "objects": [
                        {
                            "kind": "codemodel",
                            "version": {"major": 2, "minor": 6},
                            "jsonFile": cm_file,
                        }
                    ]
                },
                f,
            )
        return index_path

    def test_discover_repos_enclosing_and_sibling_itty(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            oasis = os.path.join(tmp, "Oasis32")
            tools = os.path.join(oasis, "tools")
            os.makedirs(os.path.join(oasis, "cmake"))
            os.makedirs(tools)
            with open(os.path.join(oasis, "CMakeLists.txt"), "w", encoding="utf-8") as f:
                f.write("project(Oasis32)\n")
            with open(
                os.path.join(oasis, "cmake", "oasis32.cmake"), "w", encoding="utf-8"
            ) as f:
                f.write("# helpers\n")

            # Without sibling itty
            repos = cmake_targets.discover_repos(tools)
            self.assertEqual([r.name for r in repos], ["Oasis32"])
            self.assertEqual(repos[0].source_dir, os.path.abspath(oasis))
            self.assertEqual(repos[0].build_dir, os.path.join(os.path.abspath(oasis), "build"))

            # With sibling itty/oasis32
            itty_oasis = os.path.join(tmp, "itty", "oasis32")
            os.makedirs(itty_oasis)
            with open(os.path.join(itty_oasis, "CMakeLists.txt"), "w", encoding="utf-8") as f:
                f.write("project(itty_oasis32)\n")

            repos2 = cmake_targets.discover_repos(tools)
            self.assertEqual([r.name for r in repos2], ["Oasis32", "itty"])
            self.assertEqual(repos2[1].source_dir, os.path.abspath(itty_oasis))

            # Unrelated directory -> no repos
            other = os.path.join(tmp, "unrelated")
            os.makedirs(other)
            self.assertEqual(cmake_targets.discover_repos(other), [])

    def test_read_cmake_cache_extracts_command_and_entries(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            cache_path = os.path.join(tmp, "CMakeCache.txt")
            with open(cache_path, "w", encoding="utf-8") as f:
                f.write(
                    "# This is the CMakeCache file.\n"
                    "# It was generated by CMake: C:/tools/cmake.exe\n"
                    "//Path to ninja\n"
                    "CMAKE_MAKE_PROGRAM:FILEPATH=C:/tools/ninja.exe\n"
                    "CMAKE_BUILD_TYPE:STRING=Debug\n"
                )
            cache = cmake_targets.read_cmake_cache(tmp)
            self.assertEqual(cache["CMAKE_COMMAND"], "C:/tools/cmake.exe")
            self.assertEqual(cache["CMAKE_MAKE_PROGRAM"], "C:/tools/ninja.exe")
            self.assertEqual(cache["CMAKE_BUILD_TYPE"], "Debug")

    def test_file_api_watcher_creation_update_and_removal(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = cmake_targets.CmakeRepo(
                name="Oasis32",
                source_dir=tmp,
                build_dir=os.path.join(tmp, "build"),
            )
            watcher = cmake_targets.CmakeTargetWatcher([repo])

            # 1. Unconfigured build dir -> empty list
            changed, targets = watcher.poll()
            self.assertTrue(changed)
            self.assertEqual(targets, [])

            # Second poll with no changes -> changed=False
            changed, targets = watcher.poll()
            self.assertFalse(changed)
            self.assertEqual(targets, [])

            # 2. Configure creates reply/index-*.json -> watcher detects creation
            self._write_file_api_reply(
                repo.build_dir,
                "index-2026-01-01T00-00-01-0001.json",
                [
                    {
                        "name": "_legacy_dos_bundle-oasis32-boot",
                        "type": "UTILITY",
                        "paths": {"build": "disks/dos", "source": "disks/dos"},
                        "sources": [
                            {"path": "build/disks/dos/CMakeFiles/_legacy_dos_bundle-oasis32-boot", "isGenerated": True},
                            {"path": "build/disks/dos/CMakeFiles/_legacy_dos_bundle-oasis32-boot.rule", "isGenerated": True},
                            {"path": "build/disks/dos/_legacy_dos.oasis32-boot.rule", "isGenerated": True},
                        ],
                    },
                    {
                        "name": "_legacy_dos_kernel_only-oasis32-boot",
                        "type": "EXECUTABLE",
                        "paths": {"build": "disks/dos", "source": "disks/dos"},
                        "artifacts": [{"path": "disks/dos/_legacy_dos_kernel_only-oasis32-boot.elf"}],
                    },
                    {
                        "name": "_legacy_hello_world-oasis32-boot",
                        "type": "EXECUTABLE",
                        "paths": {"build": "disks/hello_world", "source": "disks/hello_world"},
                        "artifacts": [{"path": "disks/hello_world/_legacy_hello_world-oasis32-boot.elf"}],
                    },
                    ("_legacy_oasis32_strings", "STATIC_LIBRARY"),
                ],
            )
            changed, targets = watcher.poll()
            self.assertTrue(changed)
            self.assertEqual(
                [(t.name, t.target_type, t.is_sendable) for t in targets],
                [
                    ("_legacy_dos_bundle-oasis32-boot", "utility", True),
                    ("_legacy_dos_kernel_only-oasis32-boot", "executable", False),
                    ("_legacy_hello_world-oasis32-boot", "executable", True),
                    ("_legacy_oasis32_strings", "static library", False),
                ],
            )
            self.assertEqual(
                targets[0].send_output,
                os.path.normpath(os.path.join(repo.build_dir, "disks", "dos", "_legacy_dos.oasis32-boot")),
            )
            self.assertEqual(
                targets[2].send_output,
                os.path.normpath(
                    os.path.join(repo.build_dir, "disks", "hello_world", "_legacy_hello_world.oasis32-boot")
                ),
            )
            self.assertEqual(
                targets[0].format_label(),
                "[Oasis32] _legacy_dos_bundle-oasis32-boot (utility)",
            )

            # Unchanged poll -> changed=False
            changed, _ = watcher.poll()
            self.assertFalse(changed)

            # 3. Reconfigure writes newer index-*.json -> watcher detects update
            self._write_file_api_reply(
                repo.build_dir,
                "index-2026-01-01T00-00-02-0002.json",
                [
                    {
                        "name": "dos_bundle-oasis32-boot",
                        "type": "UTILITY",
                        "sources": [
                            {"path": "build/disks/dos/dos.oasis32-boot.rule", "isGenerated": True}
                        ],
                    },
                    {
                        "name": "new_app-oasis32-exe",
                        "type": "UTILITY",
                        "sources": [
                            {"path": "build/disks/new_app/new_app.oasis32-exe.rule", "isGenerated": True}
                        ],
                    },
                ],
            )
            changed, targets = watcher.poll()
            self.assertTrue(changed)
            self.assertEqual(
                [t.name for t in targets],
                ["dos_bundle-oasis32-boot", "new_app-oasis32-exe"],
            )

            # 4. Removing reply/ -> watcher clears targets
            import shutil

            shutil.rmtree(os.path.join(repo.build_dir, ".cmake"))
            changed, targets = watcher.poll()
            self.assertTrue(changed)
            self.assertEqual(targets, [])

    def test_sendable_output_resolution_edge_cases(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            repo = cmake_targets.CmakeRepo(
                name="Oasis32",
                source_dir=tmp,
                build_dir=os.path.join(tmp, "build"),
            )
            abs_out = os.path.join(tmp, "external_build", "itty_installer.oasis32-exe")
            self._write_file_api_reply(
                repo.build_dir,
                "index-2026-01-01T00-00-01-0001.json",
                [
                    # Midway KERNEL_ONLY utility -> excluded by _kernel.oasis32-boot
                    {
                        "name": "dos_kernel_only-oasis32-boot",
                        "type": "UTILITY",
                        "sources": [
                            {"path": "build/disks/dos/dos_kernel.oasis32-boot.rule", "isGenerated": True}
                        ],
                    },
                    # Midway bundle -> sendable
                    {
                        "name": "dos_bundle-oasis32-boot",
                        "type": "UTILITY",
                        "sources": [
                            {"path": "build/disks/dos/dos.oasis32-boot.rule", "isGenerated": True}
                        ],
                    },
                    # Midway BIOS -> .bin/.uf2 only, not sendable
                    {
                        "name": "bios",
                        "type": "UTILITY",
                        "sources": [
                            {"path": "build/internal/bios/bios.bin.rule", "isGenerated": True},
                            {"path": "build/internal/bios/bios.uf2.rule", "isGenerated": True},
                        ],
                    },
                    # Legacy BIOS executable -> not sendable
                    {
                        "name": "_legacy_bios",
                        "type": "EXECUTABLE",
                        "artifacts": [{"path": "internal/bios/_legacy_bios.elf"}],
                    },
                    # Legacy DOS executable using paths.build fallback
                    {
                        "name": "_legacy_cat-oasis32-exe",
                        "type": "EXECUTABLE",
                        "paths": {"build": "disks/dos/install/cat"},
                    },
                    # Out-of-tree absolute generated source path
                    {
                        "name": "itty_installer-oasis32-exe",
                        "type": "UTILITY",
                        "sources": [{"path": abs_out, "isGenerated": True}],
                    },
                ],
            )
            targets = cmake_targets.read_targets_from_reply(repo)
            assert targets is not None
            by_name = {t.name: t for t in targets}

            self.assertFalse(by_name["dos_kernel_only-oasis32-boot"].is_sendable)
            self.assertTrue(by_name["dos_bundle-oasis32-boot"].is_sendable)
            self.assertEqual(
                by_name["dos_bundle-oasis32-boot"].send_output,
                os.path.normpath(os.path.join(repo.build_dir, "disks", "dos", "dos.oasis32-boot")),
            )
            self.assertFalse(by_name["bios"].is_sendable)
            self.assertFalse(by_name["_legacy_bios"].is_sendable)
            self.assertTrue(by_name["_legacy_cat-oasis32-exe"].is_sendable)
            self.assertEqual(
                by_name["_legacy_cat-oasis32-exe"].send_output,
                os.path.normpath(
                    os.path.join(repo.build_dir, "disks", "dos", "install", "cat", "_legacy_cat.oasis32-exe")
                ),
            )
            self.assertTrue(by_name["itty_installer-oasis32-exe"].is_sendable)
            self.assertEqual(
                by_name["itty_installer-oasis32-exe"].send_output,
                os.path.normpath(abs_out),
            )

    def test_ensure_file_api_query(self) -> None:
        import json

        with tempfile.TemporaryDirectory() as tmp:
            q_path = cmake_targets.ensure_file_api_query(tmp)
            self.assertTrue(os.path.isfile(q_path))
            with open(q_path, "r", encoding="utf-8") as f:
                data = json.load(f)
            self.assertEqual(
                data, {"requests": [{"kind": "codemodel", "version": 2}]}
            )

    def test_build_clean_command(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            build_dir = os.path.join(tmp, "build")
            repo = cmake_targets.CmakeRepo(
                name="Oasis32",
                source_dir=tmp,
                build_dir=build_dir,
            )
            # Unconfigured repo -> returns error
            argv, err = cmake_targets.build_clean_command(repo)
            self.assertIsNone(argv)
            self.assertIn("not configured", err or "")

            # Configured repo with valid CMAKE_COMMAND -> returns --target clean argv
            os.makedirs(build_dir)
            fake_cmake = os.path.join(tmp, "cmake.exe")
            with open(fake_cmake, "w", encoding="utf-8") as f:
                f.write("")
            with open(
                os.path.join(build_dir, "CMakeCache.txt"), "w", encoding="utf-8"
            ) as f:
                f.write(f"CMAKE_COMMAND:INTERNAL={fake_cmake}\n")

            argv, err = cmake_targets.build_clean_command(repo)
            self.assertIsNone(err)
            self.assertEqual(
                argv, [fake_cmake, "--build", build_dir, "--target", "clean"]
            )

    def test_build_runner_streams_output_and_handles_exit_status(self) -> None:
        lines: list[tuple[str, bool]] = []
        done_evt = threading.Event()
        result: list[tuple[bool, bool]] = []

        def on_done(ok: bool, cancelled: bool) -> None:
            result.append((ok, cancelled))
            done_evt.set()

        runner = cmake_targets.BuildRunner(
            on_output=lambda line, is_err: lines.append((line, is_err)),
            on_done=on_done,
        )
        started = runner.start(
            [
                (
                    "step1",
                    [sys.executable, "-c", "import os; print('hello', os.environ.get('OASIS32_PROXY_PORT'))"],
                    os.getcwd(),
                )
            ],
            env_overrides={"OASIS32_PROXY_PORT": "19999"},
        )
        self.assertTrue(started)
        self.assertTrue(done_evt.wait(timeout=5.0))
        self.assertEqual(result, [(True, False)])
        self.assertTrue(any("hello 19999" in ln for ln, _ in lines))

    def test_build_runner_cancel(self) -> None:
        lines: list[tuple[str, bool]] = []
        done_evt = threading.Event()
        result: list[tuple[bool, bool]] = []

        def on_done(ok: bool, cancelled: bool) -> None:
            result.append((ok, cancelled))
            done_evt.set()

        runner = cmake_targets.BuildRunner(
            on_output=lambda line, is_err: lines.append((line, is_err)),
            on_done=on_done,
        )
        started = runner.start(
            [
                (
                    "slow",
                    [sys.executable, "-c", "import time; print('started', flush=True); time.sleep(30)"],
                    os.getcwd(),
                )
            ]
        )
        self.assertTrue(started)
        deadline = time.monotonic() + 3.0
        while not any("started" in ln for ln, _ in lines) and time.monotonic() < deadline:
            time.sleep(0.02)
        runner.cancel()
        self.assertTrue(done_evt.wait(timeout=5.0))
        self.assertEqual(result, [(False, True)])
        self.assertTrue(any("cancelled" in ln and is_err for ln, is_err in lines))


if __name__ == "__main__":
    unittest.main()
