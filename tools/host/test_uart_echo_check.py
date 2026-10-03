"""Developer checks of host failure detection; these do not simulate the RTL."""

import argparse
from concurrent.futures import ThreadPoolExecutor
import threading
import unittest
from unittest.mock import patch

import uart_echo_check as echo


class FakePort:
    def __init__(self, fault=None):
        self.fault = fault
        self.pending = bytearray(b"x" if fault == "stale" else b"")
        self.writes = bytearray()
        self.closed = False

    def read(self, size):
        if self.fault == "read_error":
            raise OSError("disconnected")
        result = bytes(self.pending[:size])
        del self.pending[:size]
        return result

    def write(self, data):
        self.writes.extend(data)
        if self.fault == "write_error":
            raise OSError("disconnected")
        if self.fault == "short":
            return 0
        if self.fault != "drop":
            self.pending.extend(bytes([data[0] ^ 1]) if self.fault == "corrupt" else data)
        if self.fault == "duplicate":
            self.pending.extend(data)
        return len(data)

    def close(self):
        self.closed = True
        if self.fault == "close_error":
            raise OSError("close failed")


class EchoChecks(unittest.TestCase):
    def check(self, port, data=None):
        return echo.check_echo(port, data or echo.payload(0, 1), 115200, 1, .25, .1,
                               sleep=lambda _: None)

    def test_payload_coverage_and_distinction(self):
        for channel in (0, 1):
            data = echo.payload(channel, 4)
            for start in range(0, len(data), 256):
                self.assertEqual(set(data[start:start + 256]), set(range(256)))
            self.assertNotEqual(data[:256], data[256:512])
        self.assertNotEqual(echo.payload(0, 4), echo.payload(1, 4))

    def test_echo_and_idle_contract(self):
        port = FakePort()
        sleeps = []
        data = echo.payload(1, 4)
        self.assertEqual(echo.check_echo(port, data, 10, 1, .25, .1, sleep=sleeps.append), 1024)
        self.assertEqual(sleeps, [2.0])
        self.assertEqual(port.writes, data)
        self.assertEqual(port.write_timeout, 1)

    def test_missing_corrupt_duplicate_short_stale(self):
        for fault, message in [("drop", "timeout"), ("corrupt", "expected"),
                               ("duplicate", "expected"), ("short", "short write"),
                               ("stale", "before first write")]:
            with self.subTest(fault=fault), self.assertRaisesRegex(echo.EchoFailure, message):
                self.check(FakePort(fault))

    def test_final_duplicate(self):
        with self.assertRaisesRegex(echo.EchoFailure, "trailing byte"):
            self.check(FakePort("duplicate"), b"a")

    def test_empty_cannot_pass(self):
        with self.assertRaises(ValueError):
            echo.check_echo(FakePort(), b"", 115200, 1, .25, .1)

    def test_result_and_cleanup_on_errors(self):
        args = argparse.Namespace(rounds=1, timeout=1, settle=.001, quiet=.001)
        for fault in (None, "read_error", "write_error", "close_error", "corrupt"):
            port = FakePort(fault)
            result = echo.run_channel(0, "fake", 115200, args, factory=lambda *a: port)
            self.assertEqual(result["status"], "PASS" if fault is None else "FAIL")
            self.assertTrue(port.closed)
        def fail_open(*args):
            raise OSError("cannot open")
        self.assertEqual(echo.run_channel(0, "fake", 115200, args, fail_open)["status"], "FAIL")

    def test_simultaneous_distinct_channels(self):
        barrier = threading.Barrier(2, timeout=2)
        ports = {}
        def factory(name, *args):
            ports[name] = FakePort()
            barrier.wait()  # fails if channel runners accidentally become serial
            return ports[name]
        args = argparse.Namespace(rounds=1, timeout=1, settle=.001, quiet=.001)
        with ThreadPoolExecutor(max_workers=2) as executor:
            jobs = [executor.submit(echo.run_channel, ch, str(ch), 115200, args, factory)
                    for ch in (0, 1)]
            self.assertEqual([job.result()["status"] for job in jobs], ["PASS", "PASS"])
        for ch in (0, 1):
            self.assertEqual(ports[str(ch)].writes, echo.payload(ch, 1))

    def test_invalid_cli_before_port_access(self):
        for argv in ([], ["--port0", "COM1", "--port1", "com1"],
                     ["--port0", "COM1", "--rounds", "0"],
                     ["--port0", "COM1", "--timeout", "nan"],
                     ["--port0", "COM1", "--quiet", "-1"]):
            with self.subTest(argv=argv), patch("sys.stderr"), self.assertRaises(SystemExit) as error:
                echo.main(argv)
            self.assertEqual(error.exception.code, 2)


if __name__ == "__main__":
    unittest.main()
