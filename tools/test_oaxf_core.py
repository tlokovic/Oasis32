#!/usr/bin/env python3
"""Unit tests for tools/oaxf_core.py using stdlib unittest and in-memory mock streams."""

from __future__ import annotations

import io
import os
import struct
import sys
import threading
import time
import unittest
from collections import deque
from typing import Callable

# Ensure tools/ is importable regardless of current working directory.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import oaxf_core as oaxf


def _crc16_bitwise_ref(data: bytes, crc: int = oaxf.OAXF_CRC16_INIT) -> int:
    crc &= 0xFFFF
    for b in data:
        crc ^= b << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ oaxf.OAXF_CRC16_POLY) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc


class FakeClock:
    def __init__(self, start: float = 100.0) -> None:
        self.now = start

    def __call__(self) -> float:
        return self.now

    def advance(self, dt: float) -> None:
        self.now += dt


class ScriptedSerial:
    """Single-threaded deterministic mock serial port with a fake clock."""

    def __init__(
        self,
        rx_initial: bytes = b"",
        *,
        clock: FakeClock | None = None,
        on_write: Callable[[ScriptedSerial, bytes], None] | None = None,
    ) -> None:
        self.rx = bytearray(rx_initial)
        self.tx = bytearray()
        self.timeout: float = 0.25
        self.clock = clock or FakeClock()
        self._on_write = on_write

    def feed_rx(self, data: bytes) -> None:
        self.rx.extend(data)

    def read(self, size: int = 1) -> bytes:
        if self.rx:
            chunk = bytes(self.rx[:size])
            del self.rx[:size]
            return chunk
        # Simulate timeout elapsing with no data arriving.
        self.clock.advance(self.timeout if self.timeout and self.timeout > 0 else 0.01)
        return b""

    def write(self, data: bytes | bytearray | memoryview) -> int:
        raw = bytes(data)
        self.tx.extend(raw)
        if self._on_write is not None:
            self._on_write(self, raw)
        return len(raw)

    def flush(self) -> None:
        pass


class _HalfPipe:
    """Thread-safe byte stream for PairedSerial."""

    def __init__(self, transform: Callable[[bytes], bytes] | None = None) -> None:
        self._buf = bytearray()
        self._cond = threading.Condition()
        self._transform = transform

    def push(self, data: bytes) -> None:
        if self._transform is not None:
            data = self._transform(data)
        with self._cond:
            self._buf.extend(data)
            self._cond.notify_all()

    def pop(self, size: int, timeout: float | None) -> bytes:
        deadline = None if timeout is None else (time.monotonic() + timeout)
        with self._cond:
            while not self._buf:
                if deadline is not None:
                    rem = deadline - time.monotonic()
                    if rem <= 0:
                        return b""
                    self._cond.wait(rem)
                else:
                    self._cond.wait()
            out = bytes(self._buf[:size])
            del self._buf[:size]
            return out


class _PairedEndpoint:
    def __init__(self, rx_pipe: _HalfPipe, tx_pipe: _HalfPipe) -> None:
        self._rx = rx_pipe
        self._tx = tx_pipe
        self.timeout: float = 0.05

    def read(self, size: int = 1) -> bytes:
        return self._rx.pop(size, self.timeout)

    def write(self, data: bytes | bytearray | memoryview) -> int:
        raw = bytes(data)
        self._tx.push(raw)
        return len(raw)

    def flush(self) -> None:
        pass


def make_paired_serial(
    a_to_b: Callable[[bytes], bytes] | None = None,
    b_to_a: Callable[[bytes], bytes] | None = None,
) -> tuple[_PairedEndpoint, _PairedEndpoint]:
    pipe_ab = _HalfPipe(transform=a_to_b)
    pipe_ba = _HalfPipe(transform=b_to_a)
    return _PairedEndpoint(pipe_ba, pipe_ab), _PairedEndpoint(pipe_ab, pipe_ba)


class TestCrc16(unittest.TestCase):
    def test_standard_check_vector(self) -> None:
        self.assertEqual(oaxf.crc16_ccitt_false(b"123456789"), 0x29B1)

    def test_empty(self) -> None:
        self.assertEqual(oaxf.crc16_ccitt_false(b""), 0xFFFF)

    def test_incremental_chaining(self) -> None:
        full = oaxf.crc16_ccitt_false(b"123456789")
        part1 = oaxf.crc16_ccitt_false(b"1234")
        part2 = oaxf.crc16_ccitt_false(b"56789", part1)
        self.assertEqual(part2, full)

    def test_matches_bitwise_reference(self) -> None:
        all_bytes = bytes(range(256))
        self.assertEqual(
            oaxf.crc16_ccitt_false(all_bytes),
            _crc16_bitwise_ref(all_bytes),
        )
        for sample in (b"\x00", b"\xFF", b"OAXF\x00\x01\x02\x03", bytes(range(255, -1, -1))):
            self.assertEqual(oaxf.crc16_ccitt_false(sample), _crc16_bitwise_ref(sample))

    def test_masks_upper_bits_of_seed(self) -> None:
        self.assertEqual(
            oaxf.crc16_ccitt_false(b"123456789", 0xABCDFFFF),
            0x29B1,
        )


class TestPackets(unittest.TestCase):
    def test_start_packet_round_trip(self) -> None:
        for size in (0, 1, 496, 65536, 0xFFFFFFFF):
            pkt = oaxf.encode_start_packet(size)
            self.assertEqual(len(pkt), oaxf.OAXF_START_SIZE)
            self.assertEqual(oaxf.parse_start_packet(pkt), size)
            self.assertEqual(oaxf.try_parse_start_packet(pkt), size)

    def test_start_packet_invalid_cases(self) -> None:
        good = bytearray(oaxf.encode_start_packet(1024))

        # Wrong length
        with self.assertRaises(oaxf.OaxfProtocolError):
            oaxf.parse_start_packet(good[:-1])
        self.assertIsNone(oaxf.try_parse_start_packet(good[:-1]))

        # Bad magic
        bad_magic = bytearray(good)
        bad_magic[0] ^= 0x01
        with self.assertRaises(oaxf.OaxfProtocolError):
            oaxf.parse_start_packet(bad_magic)
        self.assertIsNone(oaxf.try_parse_start_packet(bad_magic))

        # Non-zero flags (even with valid CRC)
        bad_flags = oaxf.encode_start_packet(1024, flags=1)
        with self.assertRaises(oaxf.OaxfProtocolError):
            oaxf.parse_start_packet(bad_flags)
        self.assertIsNone(oaxf.try_parse_start_packet(bad_flags))

        # Corrupted CRC
        bad_crc = bytearray(good)
        bad_crc[-1] ^= 0xFF
        with self.assertRaises(oaxf.OaxfProtocolError):
            oaxf.parse_start_packet(bad_crc)
        self.assertIsNone(oaxf.try_parse_start_packet(bad_crc))

    def test_encode_validation(self) -> None:
        with self.assertRaises(ValueError):
            oaxf.encode_start_packet(-1)
        with self.assertRaises(ValueError):
            oaxf.encode_start_packet(0x100000000)
        with self.assertRaises(ValueError):
            oaxf.encode_data_packet(0, b"")
        with self.assertRaises(ValueError):
            oaxf.encode_data_packet(0, b"x" * (oaxf.OAXF_MAX_CHUNK + 1))

    def test_data_packet_layout(self) -> None:
        pkt = oaxf.encode_data_packet(0x10005, b"hello")
        seq, pkt_len = struct.unpack("<HH", pkt[:4])
        self.assertEqual(seq, 5)
        self.assertEqual(pkt_len, 5)
        self.assertEqual(pkt[4:9], b"hello")
        (pkt_crc,) = struct.unpack("<H", pkt[9:11])
        self.assertEqual(pkt_crc, oaxf.crc16_ccitt_false(pkt[:9]))


class TestEndToEnd(unittest.TestCase):
    def _run_pair(
        self,
        payload: bytes,
        *,
        chunk_size: int = oaxf.OAXF_MAX_CHUNK,
        a_to_b: Callable[[bytes], bytes] | None = None,
    ) -> tuple[bytes, oaxf.OaxfTransferStats, oaxf.OaxfTransferStats, list[tuple[int, int]], list[tuple[int, int]]]:
        tx_ser, rx_ser = make_paired_serial(a_to_b=a_to_b)
        tx_progress: list[tuple[int, int]] = []
        rx_progress: list[tuple[int, int]] = []
        rx_sink = io.BytesIO()
        rx_result: list[oaxf.OaxfTransferStats] = []
        rx_exc: list[BaseException] = []

        def rx_worker() -> None:
            try:
                total, start_retries = oaxf.recv_start_packet(
                    rx_ser,
                    drain_idle_s=0.01,
                    poll_slice_s=0.01,
                )
                stats = oaxf.recv_payload(
                    rx_ser,
                    total,
                    rx_sink,
                    drain_idle_s=0.01,
                    poll_slice_s=0.01,
                    prior_retries=start_retries,
                    on_progress=lambda done, tot: rx_progress.append((done, tot)),
                )
                rx_result.append(stats)
            except BaseException as exc:  # pragma: no cover - surfaced below
                rx_exc.append(exc)

        t = threading.Thread(target=rx_worker, daemon=True)
        t.start()
        tx_stats = oaxf.send_bytes(
            tx_ser,
            payload,
            chunk_size=chunk_size,
            poll_slice_s=0.01,
            on_progress=lambda done, tot: tx_progress.append((done, tot)),
        )
        t.join(timeout=5.0)
        self.assertFalse(t.is_alive(), "receiver thread hung")
        if rx_exc:
            raise rx_exc[0]
        return rx_sink.getvalue(), tx_stats, rx_result[0], tx_progress, rx_progress

    def test_zero_byte_transfer(self) -> None:
        got, tx_stats, rx_stats, tx_prog, rx_prog = self._run_pair(b"")
        self.assertEqual(got, b"")
        self.assertEqual(tx_stats.total_bytes, 0)
        self.assertEqual(tx_stats.packets, 0)
        self.assertEqual(rx_stats.total_bytes, 0)
        self.assertEqual(rx_stats.packets, 0)
        self.assertEqual(tx_prog, [(0, 0)])
        self.assertEqual(rx_prog, [(0, 0)])

    def test_multi_chunk_exact_and_non_multiple(self) -> None:
        for size, chunk in ((1, 496), (496, 496), (992, 496), (1500, 200)):
            payload = bytes((i * 37) & 0xFF for i in range(size))
            got, tx_stats, rx_stats, tx_prog, rx_prog = self._run_pair(
                payload, chunk_size=chunk
            )
            self.assertEqual(got, payload)
            expected_pkts = (size + chunk - 1) // chunk
            self.assertEqual(tx_stats.packets, expected_pkts)
            self.assertEqual(rx_stats.packets, expected_pkts)
            self.assertEqual(tx_stats.retries, 0)
            self.assertEqual(rx_stats.retries, 0)
            self.assertEqual(tx_prog[-1], (size, size))
            self.assertEqual(rx_prog[-1], (size, size))

    def test_corrupted_start_and_data_packets_recover_via_retry(self) -> None:
        # Corrupt the 1st write (Start Packet) and 3rd write (Data Packet seq=0).
        seen = {"count": 0}

        def corrupt_wire(raw: bytes) -> bytes:
            seen["count"] += 1
            if seen["count"] in (1, 3):
                mutated = bytearray(raw)
                mutated[-1] ^= 0xFF
                return bytes(mutated)
            return raw

        payload = b"Oasis32 OAXF retry recovery test!" * 20
        got, tx_stats, rx_stats, _, _ = self._run_pair(
            payload, chunk_size=128, a_to_b=corrupt_wire
        )
        self.assertEqual(got, payload)
        self.assertEqual(tx_stats.retries, 2)
        self.assertEqual(rx_stats.retries, 2)

    def test_two_phase_pre_parsed_start_packet(self) -> None:
        """Simulates oasis_term.py detecting the Start Packet before calling recv_payload."""
        tx_ser, rx_ser = make_paired_serial()
        payload = b"Pre-parsed Start Packet payload" * 10
        rx_sink = io.BytesIO()
        rx_exc: list[BaseException] = []

        def rx_worker() -> None:
            try:
                raw_start = bytearray()
                while len(raw_start) < oaxf.OAXF_START_SIZE:
                    raw_start.extend(rx_ser.read(oaxf.OAXF_START_SIZE - len(raw_start)))
                total = oaxf.try_parse_start_packet(raw_start)
                assert total == len(payload)
                oaxf.recv_payload(rx_ser, total, rx_sink, poll_slice_s=0.01)
            except BaseException as exc:  # pragma: no cover
                rx_exc.append(exc)

        t = threading.Thread(target=rx_worker, daemon=True)
        t.start()
        oaxf.send_bytes(tx_ser, payload, chunk_size=64, poll_slice_s=0.01)
        t.join(timeout=5.0)
        self.assertFalse(t.is_alive())
        if rx_exc:
            raise rx_exc[0]
        self.assertEqual(rx_sink.getvalue(), payload)


class TestSendEdgeCases(unittest.TestCase):
    def test_send_retries_up_to_limit_and_succeeds(self) -> None:
        responses = deque(
            [oaxf.OAXF_CTRL_RETRY] * oaxf.OAXF_MAX_RETRIES + [oaxf.OAXF_CTRL_READY]
        )
        retries_logged: list[tuple[str, int, str]] = []

        def respond(ser: ScriptedSerial, _raw: bytes) -> None:
            ser.feed_rx(bytes([responses.popleft()]))

        ser = ScriptedSerial(on_write=respond)
        stats = oaxf.send_bytes(
            ser,
            b"",
            on_retry=lambda lbl, att, rsn: retries_logged.append((lbl, att, rsn)),
            clock=ser.clock,
        )
        self.assertEqual(stats.retries, oaxf.OAXF_MAX_RETRIES)
        self.assertEqual(len(retries_logged), oaxf.OAXF_MAX_RETRIES)

    def test_send_exceeds_retry_limit(self) -> None:
        ser = ScriptedSerial(
            on_write=lambda s, _r: s.feed_rx(bytes([oaxf.OAXF_CTRL_RETRY]))
        )
        with self.assertRaises(oaxf.OaxfRetryLimitError):
            oaxf.send_bytes(ser, b"abc", max_retries=3, clock=ser.clock)

    def test_send_peer_cancel(self) -> None:
        responses = deque([oaxf.OAXF_CTRL_READY, oaxf.OAXF_CTRL_CANCEL])
        ser = ScriptedSerial(
            on_write=lambda s, _r: s.feed_rx(bytes([responses.popleft()]))
        )
        with self.assertRaises(oaxf.OaxfCancelledError) as ctx:
            oaxf.send_bytes(ser, b"abc", clock=ser.clock)
        self.assertTrue(ctx.exception.by_peer)

    def test_send_unexpected_control_byte(self) -> None:
        ser = ScriptedSerial(on_write=lambda s, _r: s.feed_rx(b"X"))
        with self.assertRaises(oaxf.OaxfProtocolError):
            oaxf.send_bytes(ser, b"abc", clock=ser.clock)

    def test_send_timeout(self) -> None:
        ser = ScriptedSerial()
        with self.assertRaises(oaxf.OaxfTimeoutError):
            oaxf.send_bytes(ser, b"abc", ctrl_timeout_s=1.0, clock=ser.clock)

    def test_send_local_cancel(self) -> None:
        calls = {"n": 0}

        def cancel_after_start() -> bool:
            calls["n"] += 1
            return calls["n"] >= 3

        ser = ScriptedSerial(
            on_write=lambda s, _r: s.feed_rx(bytes([oaxf.OAXF_CTRL_READY]))
        )
        with self.assertRaises(oaxf.OaxfCancelledError) as ctx:
            oaxf.send_bytes(ser, b"abcdef", chunk_size=2, cancel_check=cancel_after_start, clock=ser.clock)
        self.assertFalse(ctx.exception.by_peer)

    def test_send_invalid_chunk_size(self) -> None:
        ser = ScriptedSerial()
        with self.assertRaises(ValueError):
            oaxf.send_bytes(ser, b"abc", chunk_size=0)
        with self.assertRaises(ValueError):
            oaxf.send_bytes(ser, b"abc", chunk_size=oaxf.OAXF_MAX_CHUNK + 1)


class TestRecvEdgeCases(unittest.TestCase):
    def test_recv_start_packet_retry_then_success(self) -> None:
        bad_start = b"NOPE" + b"\x00" * 8
        good_start = oaxf.encode_start_packet(42)
        retries: list[tuple[str, int, str]] = []

        def on_ctrl(ser: ScriptedSerial, raw: bytes) -> None:
            if raw == bytes([oaxf.OAXF_CTRL_RETRY]):
                ser.feed_rx(good_start)

        ser = ScriptedSerial(rx_initial=bad_start, on_write=on_ctrl)
        total, used = oaxf.recv_start_packet(
            ser,
            on_retry=lambda lbl, att, rsn: retries.append((lbl, att, rsn)),
            clock=ser.clock,
        )
        self.assertEqual(total, 42)
        self.assertEqual(used, 1)
        self.assertEqual(len(retries), 1)
        self.assertEqual(bytes(ser.tx), bytes([oaxf.OAXF_CTRL_RETRY]))

    def test_recv_start_packet_retry_timeout_sends_cancel(self) -> None:
        bad_start = b"NOPE" + b"\x00" * 8
        ser = ScriptedSerial(rx_initial=bad_start)
        with self.assertRaises(oaxf.OaxfTimeoutError):
            oaxf.recv_start_packet(ser, byte_timeout_s=0.5, clock=ser.clock)
        self.assertEqual(bytes(ser.tx), bytes([oaxf.OAXF_CTRL_RETRY, oaxf.OAXF_CTRL_CANCEL]))

    def test_recv_start_packet_retry_limit_sends_cancel(self) -> None:
        bad_start = b"NOPE" + b"\x00" * 8
        ser = ScriptedSerial(
            rx_initial=bad_start,
            on_write=lambda s, r: s.feed_rx(bad_start) if r == bytes([oaxf.OAXF_CTRL_RETRY]) else None,
        )
        with self.assertRaises(oaxf.OaxfRetryLimitError):
            oaxf.recv_start_packet(ser, max_retries=2, clock=ser.clock)
        self.assertEqual(
            bytes(ser.tx),
            bytes([oaxf.OAXF_CTRL_RETRY, oaxf.OAXF_CTRL_RETRY, oaxf.OAXF_CTRL_CANCEL]),
        )

    def test_recv_payload_bad_len_seq_crc_and_recover(self) -> None:
        # Feed 3 invalid packets for seq=0 (bad len, bad seq, bad crc), then valid packet.
        bad_len_hdr = struct.pack("<HH", 0, 10)  # remaining is 4
        bad_seq_pkt = oaxf.encode_data_packet(1, b"test")
        bad_crc_pkt = bytearray(oaxf.encode_data_packet(0, b"test"))
        bad_crc_pkt[-1] ^= 0x01
        good_pkt = oaxf.encode_data_packet(0, b"test")

        script = deque([bad_len_hdr, bad_seq_pkt, bytes(bad_crc_pkt), good_pkt])
        retries: list[tuple[str, int, str]] = []

        def on_ctrl(ser: ScriptedSerial, raw: bytes) -> None:
            if raw in (bytes([oaxf.OAXF_CTRL_READY]), bytes([oaxf.OAXF_CTRL_RETRY])) and script:
                ser.feed_rx(script.popleft())

        ser = ScriptedSerial(on_write=on_ctrl)
        sink = io.BytesIO()
        stats = oaxf.recv_payload(
            ser,
            4,
            sink,
            on_retry=lambda lbl, att, rsn: retries.append((lbl, att, rsn)),
            clock=ser.clock,
        )
        self.assertEqual(sink.getvalue(), b"test")
        self.assertEqual(stats.retries, 3)
        self.assertEqual(len(retries), 3)
        self.assertIn("bad len", retries[0][2])
        self.assertIn("seq mismatch", retries[1][2])
        self.assertIn("crc mismatch", retries[2][2])
        self.assertEqual(
            bytes(ser.tx),
            bytes([
                oaxf.OAXF_CTRL_READY,
                oaxf.OAXF_CTRL_RETRY,
                oaxf.OAXF_CTRL_RETRY,
                oaxf.OAXF_CTRL_RETRY,
                oaxf.OAXF_CTRL_READY,
            ]),
        )

    def test_recv_payload_exceeds_retry_limit_sends_cancel(self) -> None:
        bad_pkt = bytearray(oaxf.encode_data_packet(0, b"abcd"))
        bad_pkt[-1] ^= 0xFF

        def on_ctrl(ser: ScriptedSerial, raw: bytes) -> None:
            if raw in (bytes([oaxf.OAXF_CTRL_READY]), bytes([oaxf.OAXF_CTRL_RETRY])):
                ser.feed_rx(bytes(bad_pkt))

        ser = ScriptedSerial(on_write=on_ctrl)
        with self.assertRaises(oaxf.OaxfRetryLimitError):
            oaxf.recv_payload(ser, 4, io.BytesIO(), max_retries=2, clock=ser.clock)
        self.assertEqual(ser.tx[-1], oaxf.OAXF_CTRL_CANCEL)

    def test_recv_payload_local_cancel_sends_cancel(self) -> None:
        cancel_flag = {"stop": False}

        def on_ctrl(_ser: ScriptedSerial, raw: bytes) -> None:
            if raw == bytes([oaxf.OAXF_CTRL_READY]):
                cancel_flag["stop"] = True

        ser = ScriptedSerial(on_write=on_ctrl)
        with self.assertRaises(oaxf.OaxfCancelledError) as ctx:
            oaxf.recv_payload(
                ser,
                16,
                io.BytesIO(),
                cancel_check=lambda: cancel_flag["stop"],
                clock=ser.clock,
            )
        self.assertFalse(ctx.exception.by_peer)
        self.assertEqual(bytes(ser.tx), bytes([oaxf.OAXF_CTRL_READY, oaxf.OAXF_CTRL_CANCEL]))

    def test_recv_start_packet_idle_cancel_does_not_send_cancel(self) -> None:
        ser = ScriptedSerial()
        with self.assertRaises(oaxf.OaxfCancelledError) as ctx:
            oaxf.recv_start_packet(ser, cancel_check=lambda: True, clock=ser.clock)
        self.assertFalse(ctx.exception.by_peer)
        self.assertEqual(bytes(ser.tx), b"")

    def test_recv_payload_sink_oserror_sends_cancel(self) -> None:
        class FailingSink:
            def write(self, _data: bytes) -> int:
                raise OSError("disk full")

        pkt = oaxf.encode_data_packet(0, b"abcd")
        ser = ScriptedSerial(
            on_write=lambda s, r: s.feed_rx(pkt) if r == bytes([oaxf.OAXF_CTRL_READY]) else None
        )
        with self.assertRaises(OSError):
            oaxf.recv_payload(ser, 4, FailingSink(), clock=ser.clock)  # type: ignore[arg-type]
        self.assertEqual(bytes(ser.tx), bytes([oaxf.OAXF_CTRL_READY, oaxf.OAXF_CTRL_CANCEL]))

    def test_seq_16bit_wrap_around(self) -> None:
        """Verify 16-bit sequence number wraps cleanly from 65535 -> 0."""
        total = 65537
        # Reactive sender-side feeder: on each READY, feed the next 1-byte Data Packet.
        state = {"seq": 0, "sent": 0}

        def on_ctrl(ser: ScriptedSerial, raw: bytes) -> None:
            if raw == bytes([oaxf.OAXF_CTRL_READY]) and state["sent"] < total:
                b = bytes([state["sent"] & 0xFF])
                ser.feed_rx(oaxf.encode_data_packet(state["seq"], b))
                state["seq"] = (state["seq"] + 1) & 0xFFFF
                state["sent"] += 1

        ser = ScriptedSerial(on_write=on_ctrl)
        sink = io.BytesIO()
        stats = oaxf.recv_payload(ser, total, sink, clock=ser.clock)
        self.assertEqual(stats.total_bytes, total)
        self.assertEqual(stats.packets, total)
        self.assertEqual(stats.retries, 0)
        self.assertEqual(state["seq"], 1)  # wrapped 65535 -> 0 -> 1
        self.assertEqual(len(sink.getvalue()), total)


if __name__ == "__main__":
    unittest.main()
